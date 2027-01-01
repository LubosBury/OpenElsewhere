import XCTest

final class RuleStoreTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "RuleStoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private let whatsApp = "net.whatsapp.WhatsApp"
    private let claude = "com.anthropic.claudefordesktop"

    /// Exactly what today's (pre-site-rules) build writes under `routingRules`.
    private let legacyFixture = """
    [{"id":"0D7A6B5C-1111-4D2E-9F00-000000000001","sourceAppBundleID":"net.whatsapp.WhatsApp",\
    "targetBrowserBundleID":"com.apple.Safari"},
    {"id":"0D7A6B5C-1111-4D2E-9F00-000000000002","sourceAppBundleID":"com.anthropic.claudefordesktop",\
    "targetBrowserBundleID":"com.google.Chrome","profileDirectoryName":"Profile 1"}]
    """

    private func backupKeys() -> [String] {
        defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(RuleStore.backupPrefix) }
    }

    func test_legacyBlob_decodesAsAppOnlyRules() {
        defaults.set(Data(legacyFixture.utf8), forKey: RuleStore.legacyKey)

        let rules = RuleStore(defaults: defaults).load()

        XCTAssertEqual(rules.count, 2)
        XCTAssertTrue(rules.allSatisfy { $0.siteHosts.isEmpty && $0.isAppOnly })
        XCTAssertEqual(rules[0].id, UUID(uuidString: "0D7A6B5C-1111-4D2E-9F00-000000000001"))
        XCTAssertEqual(rules[0].sourceAppBundleID, whatsApp)
        XCTAssertEqual(rules[0].targetBrowserBundleID, "com.apple.Safari")
        XCTAssertNil(rules[0].profileDirectoryName)
        XCTAssertEqual(rules[1].sourceAppBundleID, claude)
        XCTAssertEqual(rules[1].targetBrowserBundleID, "com.google.Chrome")
        XCTAssertEqual(rules[1].profileDirectoryName, "Profile 1")
    }

    func test_save_v2RoundTripsAll_legacyGetsOnlyAppOnly() throws {
        let appOnly = RoutingRule(sourceAppBundleID: whatsApp, targetBrowserBundleID: "com.apple.Safari")
        let anyApp = RoutingRule(siteHosts: ["drive.google.com", "docs.google.com"],
                                 targetBrowserBundleID: "com.brave.Browser",
                                 profileDirectoryName: "Profile 2")
        let appAndSite = RoutingRule(sourceAppBundleID: whatsApp, siteHosts: ["github.com"],
                                     targetBrowserBundleID: "com.google.Chrome")
        let store = RuleStore(defaults: defaults)

        store.save([appOnly, anyApp, appAndSite])

        XCTAssertEqual(store.load(), [appOnly, anyApp, appAndSite])

        let legacyData = try XCTUnwrap(defaults.data(forKey: RuleStore.legacyKey))
        XCTAssertEqual(try JSONDecoder().decode([RoutingRule].self, from: legacyData), [appOnly])

        let v2Data = try XCTUnwrap(defaults.data(forKey: RuleStore.v2Key))
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: v2Data) as? [[String: Any]])
        XCTAssertNil(raw[1]["sourceAppBundleID"], "any app is an absent key, not null or \"\"")
    }

    /// The pre-site-rules `RoutingRule`, field for field (git 9dd4731) — with
    /// the synthesized `Codable` an older build decodes the legacy key with.
    private struct OldBuildRule: Codable, Equatable {
        var id: UUID
        var sourceAppBundleID: String
        var targetBrowserBundleID: String
        var profileDirectoryName: String?
    }

    /// The compatibility promise itself: what this build writes to the legacy
    /// key decodes in an older build, and holds exactly the app-only rules.
    func test_legacyKey_decodesWithTheOldBuildsStruct() throws {
        let appOnly = RoutingRule(sourceAppBundleID: whatsApp, targetBrowserBundleID: "com.apple.Safari",
                                  profileDirectoryName: "Profile 1")
        let anyApp = RoutingRule(siteHosts: ["drive.google.com"], targetBrowserBundleID: "com.brave.Browser")
        let appAndSite = RoutingRule(sourceAppBundleID: claude, siteHosts: ["github.com"],
                                     targetBrowserBundleID: "com.google.Chrome")
        RuleStore(defaults: defaults).save([appOnly, anyApp, appAndSite])

        let legacy = try XCTUnwrap(defaults.data(forKey: RuleStore.legacyKey))
        let decoded = try JSONDecoder().decode([OldBuildRule].self, from: legacy)

        XCTAssertEqual(decoded, [OldBuildRule(id: appOnly.id, sourceAppBundleID: whatsApp,
                                              targetBrowserBundleID: "com.apple.Safari",
                                              profileDirectoryName: "Profile 1")])
    }

    func test_missingV2_fallsBackToLegacy() {
        defaults.set(Data(legacyFixture.utf8), forKey: RuleStore.legacyKey)

        XCTAssertEqual(RuleStore(defaults: defaults).load().map(\.sourceAppBundleID), [whatsApp, claude])
    }

    func test_corruptV2_backsUpAndFallsBackToLegacy() {
        defaults.set(Data("nope".utf8), forKey: RuleStore.v2Key)
        defaults.set(Data(legacyFixture.utf8), forKey: RuleStore.legacyKey)

        let rules = RuleStore(defaults: defaults).load()

        XCTAssertEqual(rules.map(\.sourceAppBundleID), [whatsApp, claude])
        let backups = backupKeys()
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(defaults.data(forKey: backups[0]), Data("nope".utf8))
    }

    /// Site rules that couldn't be read must not vanish silently, and the
    /// broken copy must not be backed up again on every launch.
    func test_corruptV2_raisesNotice_rewritesV2_andBacksUpOnlyOnce() throws {
        defaults.set(Data("nope".utf8), forKey: RuleStore.v2Key)
        defaults.set(Data(legacyFixture.utf8), forKey: RuleStore.legacyKey)
        let store = RuleStore(defaults: defaults)

        let first = store.load()

        let backup = try XCTUnwrap(backupKeys().first)
        XCTAssertEqual(store.unreadableSiteRulesBackupKey, backup)
        let v2 = try XCTUnwrap(defaults.data(forKey: RuleStore.v2Key))
        XCTAssertEqual(try JSONDecoder().decode([RoutingRule].self, from: v2), first)

        XCTAssertEqual(store.load(), first)
        XCTAssertEqual(backupKeys().count, 1, "a second launch must not back up again")

        store.dismissUnreadableSiteRulesNotice()
        XCTAssertNil(store.unreadableSiteRulesBackupKey)
    }

    func test_healthyLoad_raisesNoNotice() {
        defaults.set(Data(legacyFixture.utf8), forKey: RuleStore.legacyKey)
        let store = RuleStore(defaults: defaults)
        _ = store.load()
        XCTAssertNil(store.unreadableSiteRulesBackupKey)
    }

    func test_corruptLegacy_noV2_backsUpAndReturnsEmpty() {
        defaults.set(Data("broken".utf8), forKey: RuleStore.legacyKey)

        XCTAssertEqual(RuleStore(defaults: defaults).load(), [])
        XCTAssertEqual(backupKeys().count, 1)
    }

    /// Like a corrupt v2 blob, a corrupt legacy blob must be backed up once,
    /// not again on every launch.
    func test_corruptLegacy_noV2_backsUpOnlyOnce() throws {
        defaults.set(Data("broken".utf8), forKey: RuleStore.legacyKey)
        let store = RuleStore(defaults: defaults)

        _ = store.load()
        let backup = try XCTUnwrap(backupKeys().first)
        XCTAssertEqual(defaults.data(forKey: backup), Data("broken".utf8))
        // Backup keys are per-second; clear it so a second backup in the same
        // second would still be caught.
        defaults.removeObject(forKey: backup)

        XCTAssertEqual(store.load(), [])
        XCTAssertEqual(backupKeys().count, 0, "a second launch must not back up again")
    }
}
