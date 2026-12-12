import Foundation

/// A visual group of routing rules belonging to one source app, or to "Any app".
///
/// Grouping is purely a view over the existing flat `[RoutingRule]` list —
/// storage format (`RuleStore`) and resolution (`RuleResolver`) remain unchanged.
struct RuleGroup: Identifiable, Equatable {
    /// The app's bundle ID, or `"any"` for the any-app group.
    let id: String
    /// `nil` = any app.
    let sourceAppBundleID: String?
    /// App-only rule (first one; extra app-only rules land in `duplicateDefaults`).
    var defaultRule: RoutingRule?
    /// App + site rules (or any-app site/inert rules), in stored order.
    var siteRules: [RoutingRule]
    /// Extra app-only rules for the same app (legacy data that never fires).
    var duplicateDefaults: [RoutingRule]
}

enum RuleGroups {
    static let anyAppID = "any"

    /// Groups a flat rule list into per-app cards followed by an optional
    /// "Any app" card at the end.
    ///
    /// - One group per distinct `sourceAppBundleID`, ordered by the first
    ///   appearance of any of its rules (stable while editing).
    /// - The any-app group (`sourceAppBundleID == nil`) is always last and
    ///   omitted when empty. Inert rules (no app, no sites) land in its
    ///   `siteRules` so the existing inert warning still shows.
    /// - Rules whose IDs are in `draftSiteRuleIDs` (newly created via
    ///   `+ Add sites`, or an existing site rule whose site popover is open)
    ///   stay in `siteRules` even while their `siteHosts` list is empty.
    static func build(_ rules: [RoutingRule], draftSiteRuleIDs: Set<UUID> = []) -> [RuleGroup] {
        var appGroups: [RuleGroup] = []
        var appIndexByBundleID: [String: Int] = [:]
        var anyAppRules: [RoutingRule] = []

        for rule in rules {
            guard let bundleID = rule.sourceAppBundleID else {
                anyAppRules.append(rule)
                continue
            }

            let groupIndex: Int
            if let existing = appIndexByBundleID[bundleID] {
                groupIndex = existing
            } else {
                groupIndex = appGroups.count
                appIndexByBundleID[bundleID] = groupIndex
                appGroups.append(RuleGroup(
                    id: bundleID,
                    sourceAppBundleID: bundleID,
                    defaultRule: nil,
                    siteRules: [],
                    duplicateDefaults: []
                ))
            }

            if rule.isAppOnly && !draftSiteRuleIDs.contains(rule.id) {
                if appGroups[groupIndex].defaultRule == nil {
                    appGroups[groupIndex].defaultRule = rule
                } else {
                    appGroups[groupIndex].duplicateDefaults.append(rule)
                }
            } else {
                appGroups[groupIndex].siteRules.append(rule)
            }
        }

        if !anyAppRules.isEmpty {
            appGroups.append(RuleGroup(
                id: anyAppID,
                sourceAppBundleID: nil,
                defaultRule: nil,
                siteRules: anyAppRules,
                duplicateDefaults: []
            ))
        }

        return appGroups
    }

    /// Formats the trailing destination summary for an app group row in the
    /// menu bar (e.g., `"Chrome · Personal, +1 site rule"`, `"Safari"`, or
    /// `"2 site rules"` when the app has no default rule).
    static func menuBarDestinationSummary(defaultDestination: String?, siteRuleCount: Int) -> String {
        let sitePart: String? = switch siteRuleCount {
        case ...0: nil
        case 1: "1 site rule"
        default: "\(siteRuleCount) site rules"
        }
        switch (defaultDestination, sitePart) {
        case let (dest?, sites?):
            return "\(dest), +\(sites)"
        case let (dest?, nil):
            return dest
        case let (nil, sites?):
            return sites
        case (nil, nil):
            return ""
        }
    }
}
