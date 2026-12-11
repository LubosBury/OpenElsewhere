import Foundation
import SwiftUI

/// Resolved destination — which browser and (optionally) which profile.
struct RoutingDestination: Sendable {
    let browserBundleID: String
    let profileDirectoryName: String?
}

/// `@MainActor`-isolated so `@Published` reads/writes can't race. All callers
/// (SwiftUI views, the AppDelegate `@objc` handler) already run on the main
/// thread; the annotation just makes that contract explicit to the compiler.
@MainActor
class RoutingEngine: ObservableObject {
    static let shared = RoutingEngine()

    // UserDefaults keys — kept in one place so corruption-recovery and tests
    // can reference them symbolically.
    private enum Keys {
        static let isEnabled = "isEnabled"
        static let defaultBrowserBundleID = "defaultBrowserBundleID"
        static let defaultProfileDirectoryName = "defaultProfileDirectoryName"
        // Routing-rule keys live in `RuleStore`.
    }

    /// Two-key rule storage that older builds can still read — see `RuleStore`.
    private let store = RuleStore(defaults: .standard)

    @Published var rules: [RoutingRule] {
        didSet { store.save(rules) }
    }

    @Published var defaultBrowserBundleID: String {
        didSet { UserDefaults.standard.set(defaultBrowserBundleID, forKey: Keys.defaultBrowserBundleID) }
    }

    @Published var defaultProfileDirectoryName: String? {
        didSet {
            UserDefaults.standard.set(defaultProfileDirectoryName, forKey: Keys.defaultProfileDirectoryName)
        }
    }

    /// True when saved site rules couldn't be read at launch and only app
    /// rules were recovered — Settings says so until the user dismisses it.
    @Published private(set) var showsUnreadableSiteRulesNotice = false

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Keys.isEnabled) }
    }

    private init() {
        let defaults = UserDefaults.standard
        SandboxMigration.migrateIfNeeded(defaults: defaults)
        let loadedDefaultBrowser = defaults.string(forKey: Keys.defaultBrowserBundleID) ?? "com.apple.Safari"
        var loadedDefaultProfile = defaults.string(forKey: Keys.defaultProfileDirectoryName)
        let firefoxSupportDir = ProfileDiscovery.firefoxSupportDirectory

        if BrowserCapabilities.forBundleID(loadedDefaultBrowser).family == .firefox {
            let migrated = FirefoxProfileParser.resolveStoredProfilePath(loadedDefaultProfile,
                                                                         supportDirectory: firefoxSupportDir)
            if migrated != loadedDefaultProfile {
                loadedDefaultProfile = migrated
                defaults.set(migrated, forKey: Keys.defaultProfileDirectoryName)
            }
        }

        var loadedRules = store.load()
        var rulesMigrated = false
        for i in loadedRules.indices {
            guard BrowserCapabilities.forBundleID(loadedRules[i].targetBrowserBundleID).family == .firefox else {
                continue
            }
            let migrated = FirefoxProfileParser.resolveStoredProfilePath(loadedRules[i].profileDirectoryName,
                                                                         supportDirectory: firefoxSupportDir)
            if migrated != loadedRules[i].profileDirectoryName {
                loadedRules[i].profileDirectoryName = migrated
                rulesMigrated = true
            }
        }
        if rulesMigrated {
            store.save(loadedRules)
        }

        self.isEnabled = defaults.object(forKey: Keys.isEnabled) as? Bool ?? true
        self.defaultBrowserBundleID = loadedDefaultBrowser
        self.defaultProfileDirectoryName = loadedDefaultProfile
        self.rules = loadedRules
        self.showsUnreadableSiteRulesNotice = store.unreadableSiteRulesBackupKey != nil
    }

    func dismissUnreadableSiteRulesNotice() {
        store.dismissUnreadableSiteRulesNotice()
        showsUnreadableSiteRulesNotice = false
    }

    /// Where a link from `bundleID` should open — the winning rule by the
    /// fixed precedence in `RuleResolver`, or the default browser.
    func destination(forSourceApp bundleID: String, url: URL) -> RoutingDestination {
        if let rule = RuleResolver.resolve(rules: rules, sourceApp: bundleID, url: url) {
            return RoutingDestination(
                browserBundleID: rule.targetBrowserBundleID,
                profileDirectoryName: rule.profileDirectoryName
            )
        }
        return RoutingDestination(
            browserBundleID: defaultBrowserBundleID,
            profileDirectoryName: defaultProfileDirectoryName
        )
    }

    /// Appends a rule and returns its id. Never removes anything: one app can
    /// have several app + site rules, and a duplicate app-only rule is shown
    /// as shadowed in Settings rather than silently deleted.
    @discardableResult
    func addRule(sourceAppBundleID: String?,
                 siteHosts: [String] = [],
                 targetBrowserBundleID: String,
                 profileDirectoryName: String?) -> UUID {
        let rule = RoutingRule(sourceAppBundleID: sourceAppBundleID,
                               siteHosts: siteHosts,
                               targetBrowserBundleID: targetBrowserBundleID,
                               profileDirectoryName: profileDirectoryName)
        rules.append(rule)
        return rule.id
    }

    func removeRule(id: UUID) {
        rules.removeAll { $0.id == id }
    }

}
