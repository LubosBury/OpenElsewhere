import XCTest

final class RoutingRuleTests: XCTestCase {

    private let a = RoutingRule(siteHosts: ["a.com"], targetBrowserBundleID: "com.apple.Safari")
    private let b = RoutingRule(siteHosts: ["b.com"], targetBrowserBundleID: "com.google.Chrome")

    func test_setSiteHosts_changesOnlyTheRuleWithThatID() {
        var rules = [a, b]
        rules.setSiteHosts(["github.com"], ofRule: b.id)
        XCTAssertEqual(rules[0].siteHosts, ["a.com"])
        XCTAssertEqual(rules[1].siteHosts, ["github.com"])
        XCTAssertEqual(rules.siteHosts(ofRule: b.id), ["github.com"])
    }

    /// A popover closing after its rule was deleted must not write into the
    /// rule that now sits at the same position, nor crash.
    func test_setSiteHosts_forDeletedRule_isANoOp() {
        var rules = [a, b]
        rules.removeAll { $0.id == a.id }
        rules.setSiteHosts(["github.com"], ofRule: a.id)
        XCTAssertEqual(rules, [b])
        XCTAssertEqual(rules.siteHosts(ofRule: a.id), [])
    }
}
