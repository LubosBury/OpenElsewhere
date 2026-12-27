import XCTest

final class RuleResolverTests: XCTestCase {

    private let whatsApp = "net.whatsapp.WhatsApp"
    private let claude = "com.anthropic.claudefordesktop"

    private lazy var r1 = RoutingRule(sourceAppBundleID: whatsApp, targetBrowserBundleID: "com.apple.Safari")
    private lazy var r2 = RoutingRule(siteHosts: ["drive.google.com", "docs.google.com"],
                                      targetBrowserBundleID: "com.brave.Browser")
    private lazy var r3 = RoutingRule(sourceAppBundleID: whatsApp, siteHosts: ["github.com"],
                                      targetBrowserBundleID: "com.google.Chrome")
    private lazy var r4 = RoutingRule(siteHosts: ["google.com"], targetBrowserBundleID: "org.mozilla.firefox")
    private lazy var r5 = RoutingRule(targetBrowserBundleID: "com.microsoft.edgemac")
    private lazy var rules = [r1, r2, r3, r4, r5]

    private func resolve(_ app: String, _ link: String, in list: [RoutingRule]? = nil) -> RoutingRule? {
        RuleResolver.resolve(rules: list ?? rules, sourceApp: app, url: URL(string: link)!)
    }

    func test_appPlusSite_beatsSiteAndApp() {
        XCTAssertEqual(resolve(whatsApp, "https://github.com/x"), r3)
    }

    func test_siteOnly_beatsAppOnly() {
        XCTAssertEqual(resolve(whatsApp, "https://drive.google.com/d/1"), r2)
    }

    func test_longestSiteWins_withinTier() {
        XCTAssertEqual(resolve(claude, "https://docs.google.com/a"), r2)
        XCTAssertEqual(resolve(claude, "https://mail.google.com"), r4)
    }

    func test_appOnly_whenNoSiteMatches() {
        XCTAssertEqual(resolve(whatsApp, "https://example.com"), r1)
    }

    func test_noMatch_returnsNil() {
        XCTAssertNil(resolve(claude, "https://example.com"))
    }

    func test_inertRule_neverMatches() {
        XCTAssertNil(resolve(whatsApp, "https://drive.google.com", in: [r5]))
        XCTAssertNil(resolve(claude, "mailto:x@y.com", in: [r5]))
    }

    func test_nonWebURL_skipsSiteRules() {
        XCTAssertEqual(resolve(whatsApp, "mailto:x@drive.google.com"), r1)
        XCTAssertEqual(resolve(whatsApp, "file:///Users/x/drive.google.com.html"), r1)
        XCTAssertNil(resolve(claude, "mailto:x@drive.google.com"))
    }

    func test_tie_sameLength_earlierWins() {
        let first = RoutingRule(siteHosts: ["github.com"], targetBrowserBundleID: "com.apple.Safari")
        let second = RoutingRule(siteHosts: ["github.com"], targetBrowserBundleID: "com.google.Chrome")
        XCTAssertEqual(resolve(claude, "https://github.com", in: [first, second]), first)
    }

    func test_isShadowed() {
        let r1b = RoutingRule(sourceAppBundleID: whatsApp, targetBrowserBundleID: "com.microsoft.edgemac")
        let list = [r1, r3, r1b]
        XCTAssertTrue(RuleResolver.isShadowed(r1b, in: list))
        XCTAssertFalse(RuleResolver.isShadowed(r1, in: list))
        XCTAssertFalse(RuleResolver.isShadowed(r3, in: list))
        XCTAssertEqual(resolve(whatsApp, "https://example.com", in: [r1, r1b]), r1)
    }

    func test_perAppDefaultWithSiteException() {
        let mail = "com.apple.mail"
        let claudePersonal = RoutingRule(
            sourceAppBundleID: claude,
            targetBrowserBundleID: "com.google.Chrome",
            profileDirectoryName: "Profile 2"
        )
        let claudeJiraWork = RoutingRule(
            sourceAppBundleID: claude,
            siteHosts: ["jira.com"],
            targetBrowserBundleID: "com.google.Chrome",
            profileDirectoryName: "Profile 1"
        )
        let scenario = [claudePersonal, claudeJiraWork]

        XCTAssertEqual(resolve(claude, "https://x.jira.com/a", in: scenario), claudeJiraWork)
        XCTAssertEqual(resolve(claude, "https://example.com", in: scenario), claudePersonal)
        XCTAssertNil(resolve(mail, "https://jira.com", in: scenario))
    }

    func test_destination_withoutMatchingRule_keepsFallbackProfile() {
        let fallback = RoutingDestination(browserBundleID: "com.google.Chrome", profileDirectoryName: "Profile 1")
        func destination(_ rules: [RoutingRule]) -> RoutingDestination {
            RuleResolver.destination(rules: rules, fallback: fallback, sourceApp: whatsApp,
                                     url: URL(string: "https://github.com/x")!)
        }
        XCTAssertEqual(destination(rules).browserBundleID, r3.targetBrowserBundleID)
        // No rules is also what paused routing passes.
        XCTAssertEqual(destination([]), fallback)
    }
}
