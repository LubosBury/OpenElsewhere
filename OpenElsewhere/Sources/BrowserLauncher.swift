import AppKit
import Foundation

/// Opens URLs in specific browsers, optionally targeting a named profile.
///
/// macOS has no single correct way to hand a URL to a running browser with a
/// specific profile. Different browsers need different strategies:
///
/// - **Chrome / Brave / Edge / Vivaldi / Opera**: implement a binary-level
///   singleton protocol. Starting a second instance with `--profile-directory=X`
///   is detected by the existing instance (via a file lock in the user-data-dir),
///   the command line is forwarded over IPC, and the existing browser opens the
///   URL in the target profile.
///
/// - **Arc / Dia** (The Browser Company): strictly single-instance. When they
///   receive a URL through LaunchServices they open it in a detached popup
///   ("Little Arc") rather than a tab. A single AppleScript event asking for a
///   new tab in the front window is the only way to get the expected behaviour.
///
/// - **Firefox**: handles multi-launch gracefully via its own remote protocol.
///
/// - **Safari**: when a profile is targeted, reuses an existing window of that
///   profile via AppleScript (matching the `"<Profile> — "` window title prefix)
///   or opens a new profile window via Accessibility UI scripting of
///   `File › New Window › New <Profile> Window` and sets its tab URL. Without a
///   profile (or on any failure), falls back to LaunchServices.
///
/// - **Unknown**: defer to LaunchServices.
///
/// `@MainActor` because `NSAppleScript` must run on the main thread, and every
/// caller (the `AppDelegate` Apple Event handler) is already main-isolated.
@MainActor
enum BrowserLauncher {

    /// UserDefaults key set to `true` when macOS blocks an automation event
    /// with `errAEEventNotPermitted` (-1743). `SettingsView` observes this
    /// key to show a one-click remediation banner.
    ///
    /// `nonisolated` because `SettingsView` reads it from a stored-property
    /// initializer (`@AppStorage(BrowserLauncher.automationDeniedDefaultsKey)`),
    /// which is not main-actor isolated.
    nonisolated static let automationDeniedDefaultsKey = "automationPermissionDenied"

    /// AppleScript error code returned when the user has denied (or not yet
    /// granted) automation permission in Privacy settings.
    private static let errAEEventNotPermitted = -1743

    /// Scripting targets for the single-instance browsers we route through
    /// AppleScript. Hardcoding these defends against a malicious app that
    /// registers a conflicting bundle ID with a hostile `CFBundleName`: the
    /// name is never read from disk, only sourced from this trusted map.
    /// `nonisolated` so the setup-prompt copy, which is not main-actor bound,
    /// can read it. It is an immutable table of `Sendable` values.
    nonisolated private static let knownScriptingNames: [String: String] = [
        "company.thebrowser.Browser": "Arc",
        "company.thebrowser.dia": "Dia",
        "com.thebrowser.dia": "Dia"
    ]

    /// Hard-coded scripting target for Safari (never read from disk).
    nonisolated private static let safariScriptingName = "Safari"

    /// Display names of the scripted browsers actually installed, deduplicated
    /// and sorted. Pass `includeSafari: true` when Safari profile routing is
    /// relevant (e.g. a rule targets a Safari profile or onboarding explains
    /// upcoming automation prompts).
    nonisolated static func installedScriptedBrowserNames(includeSafari: Bool = false) -> [String] {
        var names = knownScriptingNames.compactMap { bundleID, name in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil ? name : nil
        }
        if includeSafari,
           NSWorkspace.shared.urlForApplication(withBundleIdentifier: SafariAccessibility.safariBundleID) != nil {
            names.append(safariScriptingName)
        }
        return Array(Set(names)).sorted()
    }

    static func open(_ url: URL,
                     inBrowser bundleID: String,
                     profileDirectory: String? = nil) async {
        guard let browserAppURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            NSWorkspace.shared.open(url)
            return
        }

        let caps = BrowserCapabilities.forBundleID(bundleID)

        switch caps.family {
        case .chromium where isStrictSingleInstance(bundleID: bundleID, appURL: browserAppURL):
            // Arc, Dia — a second instance is refused outright, so AppleScript
            // is the only route to tab behaviour. Fall back to a plain open,
            // which yields the popup but at least delivers the URL.
            if launchViaAppleScript(url: url, bundleID: bundleID) { return }
            await openURL(url, inAppAt: browserAppURL)

        case .chromium:
            let profileArgs = chromiumProfileArgs(profileDirectory)
            if !profileArgs.isEmpty,
               await launchWithProfile(appURL: browserAppURL,
                                       arguments: profileArgs + [url.absoluteString]) {
                return
            }
            await openURL(url, inAppAt: browserAppURL)

        case .firefox:
            let profileArgs = firefoxProfileArgs(profileDirectory)
            if !profileArgs.isEmpty,
               await launchWithProfile(appURL: browserAppURL,
                                       arguments: profileArgs + ["--new-tab", url.absoluteString]) {
                return
            }
            await openURL(url, inAppAt: browserAppURL)

        case .safari:
            if let profileDirectory, !profileDirectory.isEmpty,
               await launchSafariWithProfile(url: url, appURL: browserAppURL, profileName: profileDirectory) {
                return
            }
            await openURL(url, inAppAt: browserAppURL)

        case .unknown:
            await openURL(url, inAppAt: browserAppURL)
        }
    }

    // MARK: - Detection

    /// Browsers we know enforce a single-instance policy at the binary level.
    /// Detected either via `LSMultipleInstancesProhibited` in Info.plist or
    /// via an explicit allow-list for apps that do the check in their own
    /// startup code (like Arc).
    private static func isStrictSingleInstance(bundleID: String, appURL: URL) -> Bool {
        if knownScriptingNames[bundleID] != nil { return true }

        if let bundle = Bundle(url: appURL),
           let prohibit = bundle.object(forInfoDictionaryKey: "LSMultipleInstancesProhibited") as? Bool,
           prohibit {
            return true
        }
        return false
    }

    // MARK: - Profile arg helpers

    private static func chromiumProfileArgs(_ profile: String?) -> [String] {
        guard let profile, !profile.isEmpty else { return [] }
        return ["--profile-directory=\(profile)"]
    }

    private static func firefoxProfileArgs(_ profile: String?) -> [String] {
        guard let profile, !profile.isEmpty else { return [] }
        return ["--profile", profile]
    }

    // MARK: - AppleScript helpers

    /// Strip ASCII control characters (C0 + DEL) from a string before
    /// embedding it in an AppleScript literal. Foundation will percent-encode
    /// control chars in a normal `URL`, but we filter defensively in case a
    /// malformed URL reaches us or a future code path passes untrusted text.
    /// After filtering, we escape the two AppleScript string-literal
    /// metacharacters: backslash and double-quote.
    private static func sanitizeForAppleScriptLiteral(_ value: String) -> String {
        let filtered = String(value.unicodeScalars.filter { scalar in
            let v = scalar.value
            return v >= 0x20 && v != 0x7F
        })
        return filtered
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    // MARK: - Launch strategies

    /// Deliver a URL together with profile-selection arguments.
    ///
    /// Chromium and Firefox treat a second launch carrying arguments as
    /// "forward these to the running instance over IPC", which is how profile
    /// targeting works. Invoked via `NSWorkspace.openApplication` with
    /// `createsNewApplicationInstance`.
    ///
    /// Returns `false` if launching fails, so the caller can degrade to a plain
    /// open.
    private static func launchWithProfile(appURL: URL, arguments: [String]) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = true
        configuration.arguments = arguments

        do {
            _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
            return true
        } catch {
            print("OpenElsewhere: openApplication(\(appURL.lastPathComponent)) failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Hand the URL to LaunchServices for the given app. This is the universal
    /// fallback: no profile targeting, but it always delivers the URL.
    private static func openURL(_ url: URL, inAppAt appURL: URL) async {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true

        do {
            _ = try await NSWorkspace.shared.open([url],
                                                  withApplicationAt: appURL,
                                                  configuration: configuration)
        } catch {
            print("OpenElsewhere: open(\(url.absoluteString)) in \(appURL.lastPathComponent) failed: \(error.localizedDescription)")
            NSWorkspace.shared.open(url)
        }
    }

    /// For strictly single-instance Chromium browsers (Arc, Dia), send the
    /// URL directly to the front window via AppleScript. Returns `true` on
    /// success; the caller falls back to a plain open on `false`.
    private static func launchViaAppleScript(url: URL, bundleID: String) -> Bool {
        // Only run if the target app is actually running — otherwise the
        // AppleEvent would force-launch it with no window, and `front window`
        // would fail. Let the caller's fallback cold-start it instead.
        let isRunning = NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleID)
            .contains { !$0.isTerminated }
        guard isRunning else { return false }

        // `scriptingName` is sourced from our trusted allow-list, never from
        // an on-disk bundle's `CFBundleName`. A malicious app that registers
        // a conflicting bundle ID cannot poison the AppleScript target.
        guard let scriptingName = knownScriptingNames[bundleID] else { return false }

        let escapedURL = sanitizeForAppleScriptLiteral(url.absoluteString)

        let source = """
        tell application "\(scriptingName)"
            activate
            if (count of windows) is 0 then
                make new window
            end if
            tell front window
                make new tab with properties {URL:"\(escapedURL)"}
            end tell
        end tell
        """

        return runAppleScript(source, targetName: scriptingName) != nil
    }

    /// Executes `source` via `NSAppleScript`, updating `automationDeniedDefaultsKey`
    /// on `errAEEventNotPermitted` (-1743) and clearing it on success.
    @discardableResult
    private static func runAppleScript(_ source: String, targetName: String) -> NSAppleEventDescriptor? {
        guard let script = NSAppleScript(source: source) else { return nil }

        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)

        if let info = errorInfo {
            let code = (info[NSAppleScript.errorNumber] as? Int) ?? 0
            print("OpenElsewhere: AppleScript for \(targetName) failed (\(code)): \(info)")

            if code == errAEEventNotPermitted {
                UserDefaults.standard.set(true, forKey: automationDeniedDefaultsKey)
            }
            return nil
        }

        if UserDefaults.standard.bool(forKey: automationDeniedDefaultsKey) {
            UserDefaults.standard.set(false, forKey: automationDeniedDefaultsKey)
        }
        return descriptor
    }

    // MARK: - Safari profile routing

    /// Opens `url` in a specific Safari profile by reusing an existing window of
    /// that profile (AppleScript) or creating a new one via Accessibility UI
    /// scripting of `File › New Window › New <Profile> Window`.
    ///
    /// Edge cases handled:
    /// - **Safari closed**: launches Safari and polls up to 5 s for its AX File menu.
    /// - **Safari in another Space or full screen**: `every window` enumerates windows
    ///   across Spaces; `set index to 1` is wrapped in `try` so full-screen windows
    ///   never abort after creating the tab, and `activate` switches to Safari.
    /// - **Private window frontmost / page title starting with `"<Profile> — "`**:
    ///   existing-window matching verifies `windowName != currentTabName` (Private
    ///   windows carry no profile prefix, so their window title equals their tab
    ///   title). New-window creation tracks Safari window IDs before/after AX press
    ///   and targets the newly created window by ID rather than assuming `front window`.
    /// - **Localized menus (e.g. Czech/English)**: File menu is located by position
    ///   and profile names are matched via `SafariProfileParser`.
    ///
    /// Returns `false` on any failure (after logging why) so the caller falls
    /// back to `openURL` in Safari's default profile.
    private static func launchSafariWithProfile(url: URL,
                                                appURL: URL,
                                                profileName: String) async -> Bool {
        guard SafariAccessibility.isTrusted else {
            print("OpenElsewhere: Safari profile '\(profileName)' requires Accessibility permission; falling back to default profile.")
            return false
        }

        if !SafariAccessibility.isSafariRunning {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            do {
                _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
            } catch {
                print("OpenElsewhere: failed to launch Safari for profile '\(profileName)': \(error.localizedDescription)")
                return false
            }

            // Wait up to 5 s for Safari's AX menu bar to become available.
            var menuReady = false
            for _ in 0..<50 {
                if SafariAccessibility.hasFileMenu() {
                    menuReady = true
                    break
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            guard menuReady else {
                print("OpenElsewhere: Safari launched but AX File menu did not become ready within 5 s; falling back.")
                return false
            }
        }

        // Step 1: reuse an existing window belonging to `profileName` if one exists.
        switch openTabInExistingSafariProfileWindow(url: url, profileName: profileName) {
        case .opened:
            return true
        case .error:
            return false
        case .notFound:
            break
        }

        // Step 2: no existing window for this profile — snapshot window IDs,
        // AX-press `File › New Window › New <Profile> Window`, wait up to 3 s
        // for the new window to appear, then load `url` into it.
        guard let existingWindowIDs = fetchSafariWindowIDs() else {
            print("OpenElsewhere: could not read Safari window IDs before creating profile window; falling back.")
            return false
        }

        guard SafariAccessibility.pressNewWindowMenuItem(forProfile: profileName) else {
            return false
        }

        var newWindowID: Int?
        for _ in 0..<30 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if let currentIDs = fetchSafariWindowIDs(),
               let created = currentIDs.first(where: { !existingWindowIDs.contains($0) }) {
                newWindowID = created
                break
            }
        }

        guard let targetWindowID = newWindowID else {
            print("OpenElsewhere: pressed Safari menu for '\(profileName)' but no new window appeared within 3 s; falling back.")
            return false
        }

        let escapedURL = sanitizeForAppleScriptLiteral(url.absoluteString)
        let loadScript = """
        tell application "\(safariScriptingName)"
            tell window id \(targetWindowID)
                if not (exists current tab) then
                    make new tab with properties {URL:"\(escapedURL)"}
                else
                    set URL of current tab to "\(escapedURL)"
                end if
                try
                    set index to 1
                end try
            end tell
            activate
        end tell
        """
        guard runAppleScript(loadScript, targetName: safariScriptingName) != nil else {
            print("OpenElsewhere: failed to set URL in new Safari '\(profileName)' window; falling back.")
            return false
        }
        return true
    }

    private enum ExistingSafariWindowResult {
        case opened
        case notFound
        case error
    }

    private static func openTabInExistingSafariProfileWindow(url: URL,
                                                             profileName: String) -> ExistingSafariWindowResult {
        let escapedPrefix = sanitizeForAppleScriptLiteral(profileName + SafariProfileParser.windowTitleSeparator)
        let escapedURL = sanitizeForAppleScriptLiteral(url.absoluteString)

        let source = """
        tell application "\(safariScriptingName)"
            set matchedWindow to missing value
            considering case
                repeat with w in every window
                    try
                        if (exists current tab of w) then
                            set wName to name of w
                            set tName to ""
                            try
                                set tName to name of current tab of w
                            end try
                            if wName starts with "\(escapedPrefix)" and wName is not equal to tName then
                                set matchedWindow to w
                                exit repeat
                            end if
                        end if
                    end try
                end repeat
            end considering
            if matchedWindow is not missing value then
                tell matchedWindow
                    set newTab to (make new tab with properties {URL:"\(escapedURL)"})
                    set current tab to newTab
                    try
                        set index to 1
                    end try
                end tell
                activate
                return true
            end if
            return false
        end tell
        """

        guard let result = runAppleScript(source, targetName: safariScriptingName) else {
            return .error
        }
        return result.booleanValue ? .opened : .notFound
    }

    private static func fetchSafariWindowIDs() -> Set<Int>? {
        let source = """
        tell application "\(safariScriptingName)"
            get id of every window
        end tell
        """
        guard let descriptor = runAppleScript(source, targetName: safariScriptingName) else {
            return nil
        }

        var ids = Set<Int>()
        if descriptor.descriptorType == typeAEList {
            let count = descriptor.numberOfItems
            if count > 0 {
                for index in 1...count {
                    if let item = descriptor.atIndex(index) {
                        ids.insert(Int(item.int32Value))
                    }
                }
            }
        } else {
            ids.insert(Int(descriptor.int32Value))
        }
        return ids
    }
}
