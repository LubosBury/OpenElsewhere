import AppKit
import Foundation
import os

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

    private static let logger = Logger(subsystem: "com.openelsewhere.app", category: "BrowserLauncher")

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
        if includeSafari, SafariAccessibility.isSafariInstalled {
            names.append(safariScriptingName)
        }
        return Array(Set(names)).sorted()
    }

    static func open(_ url: URL,
                     inBrowser bundleID: String,
                     profileDirectory: String? = nil,
                     afterFailureOf alreadyFailed: [String] = []) async {
        guard IncomingURL.isAllowed(url) else {
            logger.warning("Refusing to open URL with disallowed scheme or missing host: \(url.absoluteString, privacy: .private)")
            return
        }

        let effectiveBundleID: String
        let effectiveProfile: String?
        if RoutingValidation.isValidTargetBrowser(bundleID: bundleID) {
            effectiveBundleID = bundleID
            effectiveProfile = profileDirectory
        } else {
            logger.warning("Target bundle ID '\(bundleID, privacy: .public)' is not a registered HTTPS browser; falling back to Safari without profile.")
            effectiveBundleID = RoutingValidation.fallbackBrowserBundleID
            effectiveProfile = nil
        }

        guard let browserAppURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: effectiveBundleID) else {
            logger.error("Could not locate target browser '\(effectiveBundleID, privacy: .public)'; dropping URL.")
            return
        }

        let caps = BrowserCapabilities.forBundleID(effectiveBundleID)
        // Both IDs: a stored target that isn't a browser was tried as Safari.
        let attempted = alreadyFailed + [bundleID, effectiveBundleID]

        switch caps.family {
        case .chromium where isStrictSingleInstance(bundleID: effectiveBundleID, appURL: browserAppURL):
            // Arc, Dia — a second instance is refused outright, so AppleScript
            // is the only route to tab behaviour. Fall back to a plain open,
            // which yields the popup but at least delivers the URL.
            if launchViaAppleScript(url: url, bundleID: effectiveBundleID) { return }
            await openURL(url, inAppAt: browserAppURL, attempted: attempted)

        case .chromium:
            let profileArgs = chromiumProfileArgs(effectiveProfile)
            if !profileArgs.isEmpty,
               await launchWithProfile(appURL: browserAppURL,
                                       arguments: profileArgs + [url.absoluteString]) {
                return
            }
            await openURL(url, inAppAt: browserAppURL, attempted: attempted)

        case .firefox:
            let profileArgs = firefoxProfileArgs(effectiveProfile)
            if !profileArgs.isEmpty,
               await launchWithProfile(appURL: browserAppURL,
                                       arguments: profileArgs + ["--new-tab", url.absoluteString]) {
                return
            }
            await openURL(url, inAppAt: browserAppURL, attempted: attempted)

        case .safari:
            if let effectiveProfile, !effectiveProfile.isEmpty,
               await launchSafariWithProfile(url: url, appURL: browserAppURL, profileName: effectiveProfile) {
                return
            }
            await openURL(url, inAppAt: browserAppURL, attempted: attempted)

        case .unknown:
            await openURL(url, inAppAt: browserAppURL, attempted: attempted)
        }
    }

    /// Opens local HTML files in `bundleID`, or in Safari if that isn't a
    /// browser. Plain LaunchServices open: files take no part in rules,
    /// profiles or scripting. On failure it only logs — asking the system
    /// default would send the files straight back here.
    static func openFiles(_ files: [URL], inBrowser bundleID: String) async {
        let target = RoutingValidation.isValidTargetBrowser(bundleID: bundleID)
            ? bundleID : RoutingValidation.fallbackBrowserBundleID
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target) else {
            logger.error("Could not locate target browser '\(target, privacy: .public)'; dropping files.")
            return
        }
        do {
            _ = try await NSWorkspace.shared.open(files, withApplicationAt: appURL,
                                                  configuration: NSWorkspace.OpenConfiguration())
        } catch {
            logger.error("Opening HTML files in \(appURL.lastPathComponent, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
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
        guard let validated = RoutingValidation.validatedChromiumProfileDirectory(profile) else {
            logger.warning("Dropping invalid Chromium profile directory '\(profile, privacy: .private)'; opening without profile.")
            return []
        }
        return ["--profile-directory=\(validated)"]
    }

    private static func firefoxProfileArgs(_ profile: String?) -> [String] {
        guard let profile, !profile.isEmpty else { return [] }
        guard let validated = RoutingValidation.validatedFirefoxProfilePath(
            profile,
            supportDirectory: ProfileDiscovery.firefoxSupportDirectory
        ) else {
            logger.warning("Dropping invalid Firefox profile path '\(profile, privacy: .private)'; opening without profile.")
            return []
        }
        return ["--profile", validated]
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
            logger.error("openApplication(\(appURL.lastPathComponent, privacy: .public)) failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Hand the URL to LaunchServices for the given app. This is the universal
    /// fallback: no profile targeting. If the app can't open it, the default
    /// browser and then Safari are tried (see `RoutingValidation.retryBundleID`).
    private static func openURL(_ url: URL, inAppAt appURL: URL, attempted: [String]) async {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true

        do {
            _ = try await NSWorkspace.shared.open([url],
                                                  withApplicationAt: appURL,
                                                  configuration: configuration)
        } catch {
            logger.error("open(\(url.absoluteString, privacy: .private)) in \(appURL.lastPathComponent, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            let engine = RoutingEngine.shared
            let defaultBrowser = engine.defaultBrowserBundleID
            guard let next = RoutingValidation.retryBundleID(afterFailureOf: attempted,
                                                             defaultBrowserBundleID: defaultBrowser) else { return }
            await open(url,
                       inBrowser: next,
                       profileDirectory: next == defaultBrowser ? engine.defaultProfileDirectoryName : nil,
                       afterFailureOf: attempted)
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
            logger.error("AppleScript for \(targetName, privacy: .public) failed (\(code, privacy: .public)): \(String(describing: info), privacy: .private)")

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
    /// - **Existing window without Accessibility**: Step 1 runs via AppleScript
    ///   before checking `AXIsProcessTrusted()`, so reusing an already-open
    ///   profile window only requires Automation permission.
    /// - **Safari closed**: launches Safari and polls up to 5 s for its AX File
    ///   menu, then re-checks existing windows in case Safari restored one for
    ///   `profileName`.
    /// - **Safari in another Space or full screen**: `every window` enumerates windows
    ///   across Spaces; `set index to 1` is wrapped in `try` so full-screen windows
    ///   never abort after creating the tab, and `activate` switches to Safari.
    /// - **Private window frontmost / page title starting with `"<Profile> — "` or
    ///   empty tab title (`windowTitle == profileName`)**: existing-window matching
    ///   fetches window IDs, names, and current tab titles from AppleScript and
    ///   matches in Swift via `SafariProfileParser.windowTitleMatchesProfile`.
    ///   New-window creation tracks Safari window IDs before/after AX press and
    ///   targets the newly created window by ID rather than assuming `front window`.
    /// - **Localized menus (e.g. Czech/English)**: File menu is located by position
    ///   and profile names are matched via `SafariProfileParser`.
    ///
    /// Returns `false` on any failure (after logging why) so the caller falls
    /// back to `openURL` in Safari's default profile.
    private static func launchSafariWithProfile(url: URL,
                                                appURL: URL,
                                                profileName: String) async -> Bool {
        // Step 1: If Safari is already running, try reusing an existing window
        // belonging to `profileName` via AppleScript first. Reusing an existing
        // window only needs Automation permission, not Accessibility.
        if SafariAccessibility.isSafariRunning {
            switch openTabInExistingSafariProfileWindow(url: url, profileName: profileName) {
            case .opened:
                return true
            case .error:
                return false
            case .notFound:
                break
            }
        }

        // Creating a new profile window (or waiting for Safari's AX File menu
        // after a cold launch) requires Accessibility permission.
        guard SafariAccessibility.isTrusted else {
            logger.notice("Safari profile '\(profileName, privacy: .private)' requires Accessibility permission to open a new profile window; falling back to default profile.")
            return false
        }

        if !SafariAccessibility.isSafariRunning {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            do {
                _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
            } catch {
                logger.error("Failed to launch Safari for profile '\(profileName, privacy: .private)': \(error.localizedDescription, privacy: .public)")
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
                logger.warning("Safari launched but AX File menu did not become ready within 5 s; falling back.")
                return false
            }

            // Safari may have restored a window for `profileName` on launch.
            switch openTabInExistingSafariProfileWindow(url: url, profileName: profileName) {
            case .opened:
                return true
            case .error:
                return false
            case .notFound:
                break
            }
        }

        // Step 2: no existing window for this profile — snapshot window IDs,
        // AX-press `File › New Window › New <Profile> Window`, wait up to 3 s
        // for the new window to appear, then load `url` into it.
        guard let existingWindowIDs = fetchSafariWindowIDs() else {
            logger.warning("Could not read Safari window IDs before creating profile window; falling back.")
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
            logger.warning("Pressed Safari menu for '\(profileName, privacy: .private)' but no new window appeared within 3 s; falling back.")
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
            logger.error("Failed to set URL in new Safari '\(profileName, privacy: .private)' window; falling back.")
            return false
        }
        return true
    }

    private struct SafariWindowInfo {
        let id: Int
        let name: String
        let currentTabName: String
    }

    private enum ExistingSafariWindowResult {
        case opened
        case notFound
        case error
    }

    private static func fetchSafariWindows() -> [SafariWindowInfo]? {
        let source = """
        tell application "\(safariScriptingName)"
            set windowInfos to {}
            repeat with w in every window
                try
                    if (exists current tab of w) then
                        set wID to id of w
                        set wName to ""
                        try
                            set wName to name of w
                            if wName is missing value then set wName to ""
                        end try
                        set tName to ""
                        try
                            set tName to name of current tab of w
                            if tName is missing value then set tName to ""
                        end try
                        set end of windowInfos to {wID, wName, tName}
                    end if
                end try
            end repeat
            return windowInfos
        end tell
        """

        guard let descriptor = runAppleScript(source, targetName: safariScriptingName) else {
            return nil
        }

        guard descriptor.descriptorType == typeAEList else {
            return []
        }

        var windows: [SafariWindowInfo] = []
        let count = descriptor.numberOfItems
        if count > 0 {
            for index in 1...count {
                guard let entry = descriptor.atIndex(index),
                      entry.descriptorType == typeAEList,
                      entry.numberOfItems >= 3,
                      let idItem = entry.atIndex(1),
                      let windowID = integerValue(from: idItem) else {
                    continue
                }
                let windowName = entry.atIndex(2)?.stringValue ?? ""
                let tabName = entry.atIndex(3)?.stringValue ?? ""
                windows.append(SafariWindowInfo(id: windowID,
                                                name: windowName,
                                                currentTabName: tabName))
            }
        }
        return windows
    }

    private static func openTabInExistingSafariProfileWindow(url: URL,
                                                             profileName: String) -> ExistingSafariWindowResult {
        guard let windows = fetchSafariWindows() else {
            return .error
        }

        guard let matched = windows.first(where: {
            SafariProfileParser.windowTitleMatchesProfile(windowTitle: $0.name,
                                                          currentTabTitle: $0.currentTabName,
                                                          profileName: profileName)
        }) else {
            return .notFound
        }

        let escapedURL = sanitizeForAppleScriptLiteral(url.absoluteString)
        let addTabSource = """
        tell application "\(safariScriptingName)"
            tell window id \(matched.id)
                set newTab to (make new tab with properties {URL:"\(escapedURL)"})
                set current tab to newTab
                try
                    set index to 1
                end try
            end tell
            activate
        end tell
        """

        guard runAppleScript(addTabSource, targetName: safariScriptingName) != nil else {
            return .error
        }
        return .opened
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
                    if let item = descriptor.atIndex(index),
                       let id = integerValue(from: item) {
                        ids.insert(id)
                    }
                }
            }
        } else if let id = integerValue(from: descriptor) {
            ids.insert(id)
        }
        return ids
    }

    /// Extracts an integer from an AppleScript descriptor, returning `nil` for
    /// null, `missing value` (`typeType`), or non-numeric descriptors instead of
    /// silently yielding `0`.
    private static func integerValue(from descriptor: NSAppleEventDescriptor) -> Int? {
        guard descriptor.descriptorType != typeNull,
              descriptor.descriptorType != typeType else {
            return nil
        }
        if descriptor.descriptorType == typeSInt32 {
            return Int(descriptor.int32Value)
        }
        guard let coerced = descriptor.coerce(toDescriptorType: typeSInt32) else {
            return nil
        }
        return Int(coerced.int32Value)
    }
}
