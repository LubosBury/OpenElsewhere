import XCTest

final class SandboxMigrationTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "SandboxMigrationTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SandboxMigrationTests.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tempDir)
        try super.tearDownWithError()
    }

    private func writeContainerPlist(_ dict: [String: Any]) throws -> URL {
        let url = tempDir.appendingPathComponent("com.openelsewhere.app.plist")
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .binary, options: 0)
        try data.write(to: url)
        return url
    }

    func test_migratesRulesAndDefaultsOnce_withoutDeletingContainerPlist() throws {
        let rule = RoutingRule(sourceAppBundleID: "com.tinyspeck.slackmacgap",
                               siteHosts: ["github.com"],
                               targetBrowserBundleID: "com.google.Chrome",
                               profileDirectoryName: "Profile 2")
        let v2Data = try JSONEncoder().encode([rule])
        let legacyData = try JSONEncoder().encode([RoutingRule]())

        let plistURL = try writeContainerPlist([
            RuleStore.v2Key: v2Data,
            RuleStore.legacyKey: legacyData,
            SandboxMigration.defaultBrowserKey: "com.brave.Browser",
            SandboxMigration.defaultProfileKey: "Default",
            "unrelatedKey": "should-not-copy"
        ])

        let migrated = SandboxMigration.migrateIfNeeded(defaults: defaults, containerPlistURL: plistURL)

        XCTAssertTrue(migrated)
        XCTAssertTrue(defaults.bool(forKey: SandboxMigration.migratedFlagKey))
        XCTAssertEqual(RuleStore(defaults: defaults).load(), [rule])
        XCTAssertEqual(defaults.string(forKey: SandboxMigration.defaultBrowserKey), "com.brave.Browser")
        XCTAssertEqual(defaults.string(forKey: SandboxMigration.defaultProfileKey), "Default")
        XCTAssertNil(defaults.object(forKey: "unrelatedKey"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: plistURL.path), "must not delete container plist")

        // Second call is a no-op even if rules are later cleared.
        defaults.removeObject(forKey: RuleStore.v2Key)
        defaults.removeObject(forKey: RuleStore.legacyKey)
        XCTAssertFalse(SandboxMigration.migrateIfNeeded(defaults: defaults, containerPlistURL: plistURL))
        XCTAssertEqual(RuleStore(defaults: defaults).load(), [])
    }

    func test_skipsMigration_whenStandardDefaultsAlreadyContainRules() throws {
        let existingRule = RoutingRule(sourceAppBundleID: "com.apple.mail",
                                       targetBrowserBundleID: "com.apple.Safari")
        RuleStore(defaults: defaults).save([existingRule])

        let sandboxRule = RoutingRule(sourceAppBundleID: "com.tinyspeck.slackmacgap",
                                      targetBrowserBundleID: "com.google.Chrome")
        let plistURL = try writeContainerPlist([
            RuleStore.v2Key: try JSONEncoder().encode([sandboxRule]),
            SandboxMigration.defaultBrowserKey: "com.google.Chrome"
        ])

        let migrated = SandboxMigration.migrateIfNeeded(defaults: defaults, containerPlistURL: plistURL)

        XCTAssertFalse(migrated)
        XCTAssertTrue(defaults.bool(forKey: SandboxMigration.migratedFlagKey))
        XCTAssertEqual(RuleStore(defaults: defaults).load(), [existingRule])
        XCTAssertNil(defaults.string(forKey: SandboxMigration.defaultBrowserKey))
    }

    /// Checking for existing rules repairs a corrupt legacy blob. That must not
    /// leave an empty v2 list behind, which would hide the migrated rules.
    func test_corruptLegacy_stillLoadsRulesMigratedFromLegacyOnlyContainer() throws {
        defaults.set(Data("broken".utf8), forKey: RuleStore.legacyKey)
        let rule = RoutingRule(sourceAppBundleID: "com.apple.mail",
                               targetBrowserBundleID: "com.google.Chrome")
        let plistURL = try writeContainerPlist([
            RuleStore.legacyKey: try JSONEncoder().encode([rule])
        ])

        XCTAssertTrue(SandboxMigration.migrateIfNeeded(defaults: defaults, containerPlistURL: plistURL))

        XCTAssertEqual(RuleStore(defaults: defaults).load(), [rule])
    }

    func test_missingPlist_setsFlagAndContinuesCleanly() {
        let missingURL = tempDir.appendingPathComponent("does-not-exist.plist")

        let migrated = SandboxMigration.migrateIfNeeded(defaults: defaults, containerPlistURL: missingURL)

        XCTAssertFalse(migrated)
        XCTAssertTrue(defaults.bool(forKey: SandboxMigration.migratedFlagKey))
    }
}
