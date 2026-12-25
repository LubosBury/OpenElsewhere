import Foundation

/// Resolved destination — which browser and (optionally) which profile.
struct RoutingDestination: Equatable, Sendable {
    let browserBundleID: String
    let profileDirectoryName: String?
}

/// Picks the rule a link should follow.
///
/// Precedence is fixed, most specific first — there is no user-managed order:
///
/// 1. rules for this source app **and** a site the link is on
/// 2. rules for any app and a site the link is on
/// 3. the app-only rule for this source app
///
/// Within tiers 1 and 2 the rule whose matching site is longest wins
/// (`drive.google.com` beats `google.com`); on a tie, the earlier rule. Only
/// `http`/`https` links are matched against sites. `nil` means no rule
/// applies and the default browser takes the link.
enum RuleResolver {

    /// The winning rule's browser and profile, or `fallback` — profile
    /// included — when no rule applies. Paused routing passes no rules.
    static func destination(rules: [RoutingRule],
                            fallback: RoutingDestination,
                            sourceApp: String,
                            url: URL) -> RoutingDestination {
        guard let rule = resolve(rules: rules, sourceApp: sourceApp, url: url) else { return fallback }
        return RoutingDestination(browserBundleID: rule.targetBrowserBundleID,
                                  profileDirectoryName: rule.profileDirectoryName)
    }

    static func resolve(rules: [RoutingRule], sourceApp: String, url: URL) -> RoutingRule? {
        if let host = SiteHost.host(of: url) {
            if let rule = bestSiteMatch(in: rules.filter { $0.sourceAppBundleID == sourceApp }, host: host) {
                return rule
            }
            if let rule = bestSiteMatch(in: rules.filter { $0.sourceAppBundleID == nil }, host: host) {
                return rule
            }
        }
        return rules.first { $0.isAppOnly && $0.sourceAppBundleID == sourceApp }
    }

    /// True for an app-only rule that an earlier app-only rule for the same
    /// app already covers, so it can never fire.
    static func isShadowed(_ rule: RoutingRule, in rules: [RoutingRule]) -> Bool {
        guard rule.isAppOnly, let index = rules.firstIndex(where: { $0.id == rule.id }) else { return false }
        return rules[..<index].contains { $0.isAppOnly && $0.sourceAppBundleID == rule.sourceAppBundleID }
    }

    private static func bestSiteMatch(in candidates: [RoutingRule], host: String) -> RoutingRule? {
        var best: (rule: RoutingRule, length: Int)?
        for rule in candidates where !rule.siteHosts.isEmpty {
            guard let length = SiteHost.matchLength(host: host, sites: rule.siteHosts) else { continue }
            // Strictly greater, so the earlier rule keeps a tie.
            if length > (best?.length ?? 0) { best = (rule, length) }
        }
        return best?.rule
    }
}
