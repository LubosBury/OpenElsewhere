import XCTest

final class RuleGroupsTests: XCTestCase {

    private let claude = "com.anthropic.claudefordesktop"
    private let mail = "com.apple.mail"
    private let slack = "com.tinyspeck.slackmacgap"

    func test_build_emptyRules_returnsEmpty() {
        XCTAssertEqual(RuleGroups.build([]), [])
    }

    func test_build_groupsByAppInFirstAppearanceOrder_withAnyAppLast() {
        let anyDrive = RoutingRule(siteHosts: ["drive.google.com"], targetBrowserBundleID: "org.mozilla.firefox")
        let claudeJira = RoutingRule(sourceAppBundleID: claude, siteHosts: ["jira.com"],
                                     targetBrowserBundleID: "com.google.Chrome", profileDirectoryName: "Profile 1")
        let mailDefault = RoutingRule(sourceAppBundleID: mail, targetBrowserBundleID: "com.apple.Safari")
        let claudeGitHub = RoutingRule(sourceAppBundleID: claude, siteHosts: ["github.com"],
                                       targetBrowserBundleID: "company.thebrowser.Browser")
        let anyDocs = RoutingRule(siteHosts: ["docs.google.com"], targetBrowserBundleID: "com.brave.Browser")
        let claudeDefault = RoutingRule(sourceAppBundleID: claude,
                                        targetBrowserBundleID: "com.google.Chrome", profileDirectoryName: "Profile 2")

        let groups = RuleGroups.build([anyDrive, claudeJira, mailDefault, claudeGitHub, anyDocs, claudeDefault])

        XCTAssertEqual(groups.map(\.id), [claude, mail, "any"])

        // Claude appeared before Mail even though its default rule came last.
        XCTAssertEqual(groups[0].sourceAppBundleID, claude)
        XCTAssertEqual(groups[0].defaultRule, claudeDefault)
        XCTAssertEqual(groups[0].siteRules, [claudeJira, claudeGitHub])
        XCTAssertEqual(groups[0].duplicateDefaults, [])

        XCTAssertEqual(groups[1].sourceAppBundleID, mail)
        XCTAssertEqual(groups[1].defaultRule, mailDefault)
        XCTAssertEqual(groups[1].siteRules, [])
        XCTAssertEqual(groups[1].duplicateDefaults, [])

        // Any-app group is always last and preserves stored order.
        XCTAssertNil(groups[2].sourceAppBundleID)
        XCTAssertNil(groups[2].defaultRule)
        XCTAssertEqual(groups[2].siteRules, [anyDrive, anyDocs])
        XCTAssertEqual(groups[2].duplicateDefaults, [])
    }

    func test_build_omitsAnyAppGroupWhenEmpty() {
        let mailDefault = RoutingRule(sourceAppBundleID: mail, targetBrowserBundleID: "com.apple.Safari")
        let groups = RuleGroups.build([mailDefault])

        XCTAssertEqual(groups.map(\.id), [mail])
    }

    func test_build_appWithOnlySiteRules_hasNilDefaultRule() {
        let claudeJira = RoutingRule(sourceAppBundleID: claude, siteHosts: ["jira.com"],
                                     targetBrowserBundleID: "com.google.Chrome")
        let claudeGH = RoutingRule(sourceAppBundleID: claude, siteHosts: ["github.com"],
                                   targetBrowserBundleID: "company.thebrowser.Browser")

        let groups = RuleGroups.build([claudeJira, claudeGH])

        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].id, claude)
        XCTAssertNil(groups[0].defaultRule)
        XCTAssertEqual(groups[0].siteRules, [claudeJira, claudeGH])
        XCTAssertEqual(groups[0].duplicateDefaults, [])
    }

    func test_build_duplicateAppOnlyRules_landInDuplicateDefaults() {
        let first = RoutingRule(sourceAppBundleID: slack, targetBrowserBundleID: "com.apple.Safari")
        let site = RoutingRule(sourceAppBundleID: slack, siteHosts: ["github.com"],
                               targetBrowserBundleID: "company.thebrowser.Browser")
        let second = RoutingRule(sourceAppBundleID: slack, targetBrowserBundleID: "com.google.Chrome")
        let third = RoutingRule(sourceAppBundleID: slack, targetBrowserBundleID: "org.mozilla.firefox")

        let groups = RuleGroups.build([first, site, second, third])

        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].defaultRule, first)
        XCTAssertEqual(groups[0].siteRules, [site])
        XCTAssertEqual(groups[0].duplicateDefaults, [second, third])
    }

    func test_build_inertRule_landsInAnyAppGroup() {
        let inert = RoutingRule(sourceAppBundleID: nil, siteHosts: [], targetBrowserBundleID: "com.apple.Safari")
        let mailDefault = RoutingRule(sourceAppBundleID: mail, targetBrowserBundleID: "com.apple.Safari")

        let groups = RuleGroups.build([inert, mailDefault])

        XCTAssertEqual(groups.map(\.id), [mail, "any"])
        XCTAssertNil(groups[1].sourceAppBundleID)
        XCTAssertNil(groups[1].defaultRule)
        XCTAssertEqual(groups[1].siteRules, [inert])
    }

    func test_build_draftSiteRuleIDs_staysInSiteRulesBeforeSiteEntered() {
        let existingDefault = RoutingRule(sourceAppBundleID: claude, targetBrowserBundleID: "com.google.Chrome")
        let draftSite = RoutingRule(sourceAppBundleID: claude, siteHosts: [], targetBrowserBundleID: "com.google.Chrome")

        let groups = RuleGroups.build([existingDefault, draftSite], draftSiteRuleIDs: [draftSite.id])

        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].defaultRule, existingDefault)
        XCTAssertEqual(groups[0].siteRules, [draftSite])
        XCTAssertEqual(groups[0].duplicateDefaults, [])
    }

    func test_build_ruleIDInDraftSetWithEmptySites_withoutDefault_staysInSiteRules() {
        let clearedSite = RoutingRule(sourceAppBundleID: claude, siteHosts: [], targetBrowserBundleID: "com.google.Chrome")
        let otherSite = RoutingRule(sourceAppBundleID: claude, siteHosts: ["github.com"], targetBrowserBundleID: "company.thebrowser.Browser")

        let groups = RuleGroups.build([clearedSite, otherSite], draftSiteRuleIDs: [clearedSite.id])

        XCTAssertEqual(groups.count, 1)
        XCTAssertNil(groups[0].defaultRule)
        XCTAssertEqual(groups[0].siteRules, [clearedSite, otherSite])
        XCTAssertEqual(groups[0].duplicateDefaults, [])
    }

    func test_menuBarDestinationSummary() {
        XCTAssertEqual(
            RuleGroups.menuBarDestinationSummary(defaultDestination: "Chrome · Personal", siteRuleCount: 1),
            "Chrome · Personal, +1 site rule"
        )
        XCTAssertEqual(
            RuleGroups.menuBarDestinationSummary(defaultDestination: "Chrome · Personal", siteRuleCount: 2),
            "Chrome · Personal, +2 site rules"
        )
        XCTAssertEqual(
            RuleGroups.menuBarDestinationSummary(defaultDestination: "Safari", siteRuleCount: 0),
            "Safari"
        )
        XCTAssertEqual(
            RuleGroups.menuBarDestinationSummary(defaultDestination: nil, siteRuleCount: 1),
            "1 site rule"
        )
        XCTAssertEqual(
            RuleGroups.menuBarDestinationSummary(defaultDestination: nil, siteRuleCount: 3),
            "3 site rules"
        )
    }
}
