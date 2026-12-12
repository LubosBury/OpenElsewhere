import AppKit
import ApplicationServices
import Foundation
import os

/// The one-time setup work the app can ask for, and the single place that
/// decides what is still outstanding.
///
/// Two surfaces render this: the setup strip at the top of Settings, which
/// shows **one** item at a time, and first-run onboarding, which walks the
/// list. They share these conditions so a step skipped in onboarding is
/// exactly the item still waiting in Settings.
enum SetupTask: String, Identifiable, CaseIterable {
    case defaultBrowser
    case automation
    case accessibility
    /// Onboarding only — there is nothing to remediate once Settings is open,
    /// because the Rules tab is already the thing being asked for.
    case firstRule

    var id: String { rawValue }
}

/// Snapshot of everything the queue is derived from.
struct SetupConditions {
    var isHandlingLinks: Bool
    var automationPermissionDenied: Bool
    var isSafariInstalled: Bool
    var usesSafariProfiles: Bool
    var hasCachedSafariProfiles: Bool
    var accessibilityTrusted: Bool
    var accessibilityPromptDismissed: Bool
    var hasRules: Bool
}

extension SetupTask {

    /// UserDefaults key remembering that the user dismissed the optional
    /// Safari Accessibility setup strip in Settings (when no rule targets a
    /// Safari profile yet). Dismissing the strip never hides the entry point
    /// under Safari in the destination picker.
    static let accessibilityDismissedDefaultsKey = "accessibilitySetupDismissed"

    // MARK: Queues

    /// Outstanding items for the Settings strip, in priority order. The strip
    /// renders `.first`; the count drives the "n more after this" hint.
    static func settingsQueue(_ c: SetupConditions) -> [SetupTask] {
        var queue: [SetupTask] = []
        if !c.isHandlingLinks { queue.append(.defaultBrowser) }
        if c.automationPermissionDenied { queue.append(.automation) }
        let needsAccessibilityForRules = c.usesSafariProfiles && !c.accessibilityTrusted
        let offersOptionalAccessibility = c.isSafariInstalled
            && !c.accessibilityTrusted
            && !c.hasCachedSafariProfiles
            && !c.accessibilityPromptDismissed
        if needsAccessibilityForRules || offersOptionalAccessibility {
            queue.append(.accessibility)
        }
        return queue
    }

    /// Steps for first-run onboarding.
    ///
    /// The automation step is *informational* here, and only appears when a
    /// browser that needs scripting is installed. Automation permission cannot
    /// be granted in advance: macOS lists an app under Privacy & Security →
    /// Automation only once it has actually sent an Apple Event, so sending a
    /// first-run user to that pane shows them a list their app is not in. All
    /// onboarding can usefully do is tell them the request is coming.
    /// Remediation belongs to the Settings strip, which only appears after a
    /// denial has been recorded — by which point the row exists.
    static func onboardingSteps(_ c: SetupConditions) -> [SetupTask] {
        var steps: [SetupTask] = []
        if !c.isHandlingLinks { steps.append(.defaultBrowser) }
        if !BrowserLauncher.installedScriptedBrowserNames(includeSafari: true).isEmpty {
            steps.append(.automation)
        }
        if c.isSafariInstalled && !c.accessibilityTrusted {
            steps.append(.accessibility)
        }
        if !c.hasRules { steps.append(.firstRule) }
        return steps
    }

    /// "Arc", "Arc and Safari", "Arc, Dia and Safari", or a fallback when none
    /// is installed. Includes Safari whenever Safari profiles are in use or
    /// Safari is being introduced during onboarding.
    static func scriptedBrowserPhrase(includeSafari: Bool) -> String {
        let names = BrowserLauncher.installedScriptedBrowserNames(includeSafari: includeSafari)
        switch names.count {
        case 0: return "some browsers"
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }

    // MARK: Presentation

    func tone(usesSafariProfiles: Bool) -> OETone {
        switch self {
        case .automation: .warn
        case .accessibility: usesSafariProfiles ? .warn : .accent
        case .defaultBrowser, .firstRule: .accent
        }
    }

    var symbol: String {
        switch self {
        case .defaultBrowser: "bolt.horizontal.circle.fill"
        case .automation: "lock.shield.fill"
        case .accessibility: "accessibility"
        case .firstRule: "arrow.triangle.branch"
        }
    }

    // MARK: Settings strip copy

    func stripTitle(usesSafariProfiles: Bool) -> String {
        switch self {
        case .defaultBrowser: "OpenElsewhere isn't handling links yet"
        case .automation: "Let it control \(Self.scriptedBrowserPhrase(includeSafari: usesSafariProfiles || !SafariAccessibility.cachedProfiles().isEmpty))"
        case .accessibility: usesSafariProfiles ? "Allow Accessibility for Safari profiles" : "Use Safari profiles?"
        case .firstRule: "Send your first link somewhere"
        }
    }

    func stripBody(usesSafariProfiles: Bool) -> String {
        switch self {
        case .defaultBrowser:
            "Set it as your default link handler so other apps send URLs through it."
        case .automation:
            "Without automation permission, links open in a fallback window instead of the right tab or Safari profile."
        case .accessibility:
            usesSafariProfiles
                ? "Allow Accessibility so links open in the right Safari profile instead of falling back to the default one."
                : "Allow Accessibility so OpenElsewhere can see your Safari profiles. Optional."
        case .firstRule:
            "Pick one app to route differently. You can change it any time."
        }
    }

    var stripCTA: String {
        switch self {
        case .defaultBrowser: "Make it Default"
        case .automation: "Open Privacy Settings"
        case .accessibility: "Open Accessibility Settings"
        case .firstRule: "Add a rule"
        }
    }

    var followUpInstruction: String? {
        switch self {
        case .defaultBrowser:
            "Confirm the change when macOS asks."
        case .accessibility:
            "Enable OpenElsewhere under Privacy & Security → Accessibility."
        case .automation, .firstRule:
            nil
        }
    }

    // MARK: Onboarding copy

    var onboardingTitle: String {
        switch self {
        case .defaultBrowser: "Make it your link handler"
        case .automation: "Allow control of your browsers"
        case .accessibility: "Allow Accessibility for Safari profiles"
        case .firstRule: "Send your first link somewhere"
        }
    }

    var onboardingBody: String {
        switch self {
        case .defaultBrowser:
            "Other apps need to send URLs here first. One click, and macOS asks you to confirm."
        case .automation:
            "The first time a link opens in \(Self.scriptedBrowserPhrase(includeSafari: true)), macOS will ask whether OpenElsewhere may control it. Say yes so links open in the right tab or Safari profile."
        case .accessibility:
            "Optional. Safari has no command-line option for profiles, so OpenElsewhere uses Accessibility solely to list profiles and choose File › New Window for the profile you picked. It never reads page content or keystrokes."
        case .firstRule:
            "Pick one app to route differently. You can change it any time."
        }
    }

    /// Mostly the strip's CTA, but the automation step has nothing to hand off
    /// to during onboarding — the permission does not exist to be granted yet.
    var onboardingCTA: String {
        self == .automation ? "Got it" : stripCTA
    }

    /// Whether the onboarding CTA sends the user to System Settings and so
    /// needs the wait-and-continue treatment.
    var onboardingHandsOff: Bool {
        self == .defaultBrowser || self == .accessibility
    }
}

// MARK: - Default-handler check

enum DefaultBrowser {

    private static let logger = Logger(subsystem: "com.openelsewhere.app", category: "DefaultBrowser")

    /// Whether macOS currently sends `https` links to OpenElsewhere.
    ///
    /// Deliberately never opens the resolved app bundle. The obvious
    /// implementation — resolve the handler URL, then read its
    /// `bundleIdentifier` — reads a bundle the App Sandbox may not be allowed
    /// to open: any copy outside `/Applications` (a build directory, a folder
    /// in the user's home) fails, `Bundle(url:)` returns nil, and the app
    /// concludes it is not the default *while being exactly that*. That is the
    /// "still asks me to set the default" report.
    ///
    /// Matching the handler URL against LaunchServices' own list of copies of
    /// our bundle ID answers the same question from the database alone, and
    /// has the useful side effect of recognising any installed copy — the one
    /// macOS registered is often not the one running.
    static var isHandlingLinks: Bool {
        guard let httpsURL = URL(string: "https://example.com"),
              let handlerURL = NSWorkspace.shared.urlForApplication(toOpen: httpsURL)
        else { return false }

        let handler = handlerURL.standardizedFileURL
        if handler == Bundle.main.bundleURL.standardizedFileURL { return true }

        guard let ownID = Bundle.main.bundleIdentifier else { return false }
        return NSWorkspace.shared
            .urlsForApplications(withBundleIdentifier: ownID)
            .contains { $0.standardizedFileURL == handler }
    }

    /// Claim the `http`/`https` handler.
    static func claim(completion: @escaping () -> Void) {
        // LaunchServices' LSSetDefaultHandlerForURLScheme is deprecated since
        // macOS 12 and may silently no-op, so use the NSWorkspace API.
        let appURL = Bundle.main.bundleURL
        let group = DispatchGroup()
        for scheme in ["http", "https"] {
            group.enter()
            NSWorkspace.shared.setDefaultApplication(at: appURL,
                                                     toOpenURLsWithScheme: scheme) { error in
                if let error {
                    Self.logger.error("setDefaultApplication(\(scheme, privacy: .public)) failed: \(error.localizedDescription, privacy: .public)")
                }
                group.leave()
            }
        }
        group.notify(queue: .main, execute: completion)
    }
}

// MARK: - System Settings deep links

enum SystemSettings {
    /// Privacy & Security → Automation. Falls back to the Privacy pane root if
    /// a future macOS renames the anchor.
    static func openAutomation() {
        let anchored = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
        let root = URL(string: "x-apple.systempreferences:com.apple.preference.security")
        if let url = anchored ?? root {
            NSWorkspace.shared.open(url)
        }
    }

    /// Prompt macOS to register OpenElsewhere in Accessibility, then deep-link
    /// to Privacy & Security → Accessibility.
    static func openAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        let anchored = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        let root = URL(string: "x-apple.systempreferences:com.apple.preference.security")
        if let url = anchored ?? root {
            NSWorkspace.shared.open(url)
        }
    }
}
