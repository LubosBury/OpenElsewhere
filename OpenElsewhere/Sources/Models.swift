import AppKit
import Foundation

/// One routing rule: links from an app, to a set of sites, or both, open in a
/// browser (and optionally one of its profiles).
///
/// Either condition may be open — `sourceAppBundleID == nil` means any app,
/// an empty `siteHosts` means any site — but not both: that rule would just
/// be the default browser, so it is *inert* and never matches.
struct RoutingRule: Codable, Identifiable, Equatable {
    var id: UUID
    /// `nil` = any app.
    var sourceAppBundleID: String?
    /// Normalized hosts (see `SiteHost.normalize`); empty = any site.
    var siteHosts: [String]
    var targetBrowserBundleID: String
    /// Optional: directory name of the profile to open in (for Chromium/Firefox).
    var profileDirectoryName: String?

    init(id: UUID = UUID(),
         sourceAppBundleID: String? = nil,
         siteHosts: [String] = [],
         targetBrowserBundleID: String,
         profileDirectoryName: String? = nil) {
        self.id = id
        self.sourceAppBundleID = sourceAppBundleID
        self.siteHosts = siteHosts
        self.targetBrowserBundleID = targetBrowserBundleID
        self.profileDirectoryName = profileDirectoryName
    }

    /// A rule for one app and any site — the only kind older builds know.
    var isAppOnly: Bool { sourceAppBundleID != nil && siteHosts.isEmpty }

    /// Any app and any site: matches nothing until one of them is set.
    var isInert: Bool { sourceAppBundleID == nil && siteHosts.isEmpty }

    private enum CodingKeys: String, CodingKey {
        case id, sourceAppBundleID, siteHosts, targetBrowserBundleID, profileDirectoryName
    }

    /// Hand-written so that rules saved before site rules existed (no
    /// `siteHosts` key) decode unchanged. An empty `sourceAppBundleID` is read
    /// as "any app" too, defensively — nothing writes one.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        let app = try c.decodeIfPresent(String.self, forKey: .sourceAppBundleID)
        sourceAppBundleID = (app?.isEmpty ?? true) ? nil : app
        siteHosts = try c.decodeIfPresent([String].self, forKey: .siteHosts) ?? []
        targetBrowserBundleID = try c.decode(String.self, forKey: .targetBrowserBundleID)
        profileDirectoryName = try c.decodeIfPresent(String.self, forKey: .profileDirectoryName)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(sourceAppBundleID, forKey: .sourceAppBundleID)
        try c.encode(siteHosts, forKey: .siteHosts)
        try c.encode(targetBrowserBundleID, forKey: .targetBrowserBundleID)
        try c.encodeIfPresent(profileDirectoryName, forKey: .profileDirectoryName)
    }
}

struct AppInfo: Identifiable, Hashable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let icon: NSImage?

    func hash(into hasher: inout Hasher) {
        hasher.combine(bundleID)
    }

    static func == (lhs: AppInfo, rhs: AppInfo) -> Bool {
        lhs.bundleID == rhs.bundleID
    }

    /// Finder's display name for an app bundle, minus the extension.
    ///
    /// `FileManager.displayName` honours "Show all filename extensions", so
    /// for users who have that switched on it returns "Slack.app" — which
    /// then reads as "Links from Slack.app open in Arc.app". Nothing calls an
    /// app that, so drop the suffix while keeping the localized name.
    static func displayName(at url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}

/// Site edits keyed by rule id, not by position. A SwiftUI binding into the
/// rules array is positional, so a write that lands after its rule was
/// deleted (a popover committing on close) would hit whichever rule moved
/// into that slot — or crash past the end. Keyed by id, it is a no-op.
extension Array where Element == RoutingRule {
    func siteHosts(ofRule id: UUID) -> [String] {
        first { $0.id == id }?.siteHosts ?? []
    }

    mutating func setSiteHosts(_ hosts: [String], ofRule id: UUID) {
        guard let index = firstIndex(where: { $0.id == id }) else { return }
        self[index].siteHosts = hosts
    }
}
