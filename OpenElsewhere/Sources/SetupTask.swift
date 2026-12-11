import AppKit
import Foundation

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
    /// Onboarding only — there is nothing to remediate once Settings is open,
    /// because the Rules tab is already the thing being asked for.
    case firstRule

    var id: String { rawValue }
}

/// Snapshot of everything the queue is derived from.
struct SetupConditions {
    var isHandlingLinks: Bool
    var automationPermissionDenied: Bool
    var hasRules: Bool
}

extension SetupTask {

    // MARK: Queues

    /// Outstanding items for the Settings strip, in priority order. The strip
    /// renders `.first`; the count drives the "n more after this" hint.
    static func settingsQueue(_ c: SetupConditions) -> [SetupTask] {
        var queue: [SetupTask] = []
        if !c.isHandlingLinks { queue.append(.defaultBrowser) }
        if c.automationPermissionDenied { queue.append(.automation) }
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
        if !BrowserLauncher.installedScriptedBrowserNames.isEmpty {
            steps.append(.automation)
        }
        if !c.hasRules { steps.append(.firstRule) }
        return steps
    }

    /// "Arc", "Arc and Dia", or a fallback when none is installed.
    static var scriptedBrowserPhrase: String {
        let names = BrowserLauncher.installedScriptedBrowserNames
        switch names.count {
        case 0: return "some browsers"
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }

    // MARK: Presentation

    var tone: OETone {
        self == .automation ? .warn : .accent
    }

    var symbol: String {
        switch self {
        case .defaultBrowser: "bolt.horizontal.circle.fill"
        case .automation: "lock.shield.fill"
        case .firstRule: "arrow.triangle.branch"
        }
    }

    // MARK: Settings strip copy

    var stripTitle: String {
        switch self {
        case .defaultBrowser: "OpenElsewhere isn't handling links yet"
        case .automation: "Let it control \(Self.scriptedBrowserPhrase)"
        case .firstRule: "Send your first link somewhere"
        }
    }

    var stripBody: String {
        switch self {
        case .defaultBrowser:
            "Set it as your default link handler so other apps send URLs through it."
        case .automation:
            "Without automation permission, links open a new popup window instead of a tab in the window you already have."
        case .firstRule:
            "Pick one app to route differently. You can change it any time."
        }
    }

    var stripCTA: String {
        switch self {
        case .defaultBrowser: "Make it Default"
        case .automation: "Open Privacy Settings"
        case .firstRule: "Add a rule"
        }
    }

    var followUpInstruction: String? {
        switch self {
        case .defaultBrowser:
            "Confirm the change when macOS asks."
        case .automation, .firstRule:
            nil
        }
    }

    // MARK: Onboarding copy

    var onboardingTitle: String {
        switch self {
        case .defaultBrowser: "Make it your link handler"
        case .automation: "Allow control of your browsers"
        case .firstRule: "Send your first link somewhere"
        }
    }

    var onboardingBody: String {
        switch self {
        case .defaultBrowser:
            "Other apps need to send URLs here first. One click, and macOS asks you to confirm."
        case .automation:
            "The first time a link opens in \(Self.scriptedBrowserPhrase), macOS will ask whether OpenElsewhere may control it. Say yes and the link becomes a tab in the window you already have, not another popup."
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
        self == .defaultBrowser
    }
}

// MARK: - Default-handler check

enum DefaultBrowser {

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
                    print("OpenElsewhere: setDefaultApplication(\(scheme)) failed: \(error.localizedDescription)")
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
}
