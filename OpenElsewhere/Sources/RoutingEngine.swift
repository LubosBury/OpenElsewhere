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

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Keys.isEnabled) }
    }

    private init() {
        let defaults = UserDefaults.standard
        self.isEnabled = defaults.object(forKey: Keys.isEnabled) as? Bool ?? true
        self.defaultBrowserBundleID = defaults.string(forKey: Keys.defaultBrowserBundleID) ?? "com.apple.Safari"
        self.defaultProfileDirectoryName = defaults.string(forKey: Keys.defaultProfileDirectoryName)
        self.rules = store.load()
    }

    func destination(forSourceApp bundleID: String) -> RoutingDestination {
        if let rule = rules.first(where: { $0.sourceAppBundleID == bundleID }) {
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

    func addRule(sourceAppBundleID: String, targetBrowserBundleID: String, profileDirectoryName: String? = nil) {
        rules.removeAll { $0.sourceAppBundleID == sourceAppBundleID }
        rules.append(RoutingRule(
            sourceAppBundleID: sourceAppBundleID,
            targetBrowserBundleID: targetBrowserBundleID,
            profileDirectoryName: profileDirectoryName
        ))
    }

    func removeRule(id: UUID) {
        rules.removeAll { $0.id == id }
    }

}
