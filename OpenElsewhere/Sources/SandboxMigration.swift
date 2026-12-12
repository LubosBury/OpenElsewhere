import Foundation
import os

/// One-time migration of preferences from the retired sandboxed App Store build
/// (`~/Library/Containers/com.openelsewhere.app/Data/Library/Preferences/com.openelsewhere.app.plist`)
/// into the unsandboxed `UserDefaults.standard` domain.
///
/// The sandbox container is never deleted. If macOS denies read access (App Data
/// protection), the failure is logged and launch proceeds normally.
enum SandboxMigration {

    private static let logger = Logger(subsystem: "com.openelsewhere.app", category: "SandboxMigration")

    static let migratedFlagKey = "didMigrateFromSandboxContainer"
    static let defaultBrowserKey = "defaultBrowserBundleID"
    static let defaultProfileKey = "defaultProfileDirectoryName"

    static var defaultContainerPlistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.openelsewhere.app/Data/Library/Preferences/com.openelsewhere.app.plist")
    }

    /// Runs once per defaults store. Copies rule keys (`routingRules.v2` and
    /// `routingRules`) plus default browser/profile keys when `defaults`
    /// currently has no rules and `containerPlistURL` exists and is readable.
    ///
    /// Returns `true` if values were migrated.
    @discardableResult
    static func migrateIfNeeded(defaults: UserDefaults = .standard,
                                containerPlistURL: URL = defaultContainerPlistURL) -> Bool {
        guard !defaults.bool(forKey: migratedFlagKey) else { return false }
        defer { defaults.set(true, forKey: migratedFlagKey) }

        guard RuleStore(defaults: defaults).load().isEmpty else {
            return false
        }

        guard FileManager.default.fileExists(atPath: containerPlistURL.path) else {
            return false
        }

        let plistDict: [String: Any]
        do {
            let data = try Data(contentsOf: containerPlistURL)
            guard let parsed = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
                logger.warning("Sandbox container plist at \(containerPlistURL.path, privacy: .private) had unexpected format; skipping migration.")
                return false
            }
            plistDict = parsed
        } catch {
            logger.error("Unable to read sandbox container preferences (\(error.localizedDescription, privacy: .public)); continuing without migration.")
            return false
        }

        var copiedAny = false
        if let v2Data = plistDict[RuleStore.v2Key] as? Data {
            defaults.set(v2Data, forKey: RuleStore.v2Key)
            copiedAny = true
        }
        if let legacyData = plistDict[RuleStore.legacyKey] as? Data {
            defaults.set(legacyData, forKey: RuleStore.legacyKey)
            copiedAny = true
        }
        if let defaultBrowser = plistDict[defaultBrowserKey] as? String {
            defaults.set(defaultBrowser, forKey: defaultBrowserKey)
            copiedAny = true
        }
        if let defaultProfile = plistDict[defaultProfileKey] as? String {
            defaults.set(defaultProfile, forKey: defaultProfileKey)
            copiedAny = true
        }

        if copiedAny {
            logger.info("Migrated rules and defaults from sandbox container.")
        }
        return copiedAny
    }
}
