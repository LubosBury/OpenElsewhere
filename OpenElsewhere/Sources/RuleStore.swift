import Foundation

/// Persists routing rules in `UserDefaults` so that older builds of the app
/// can still read them.
///
/// The Debug build and the Developer ID release share one bundle ID and are
/// both unsandboxed, so on a developer's Mac they share this store — an
/// older build reading newer data is a normal event, not a corner case.
/// Two keys keep that safe:
///
/// - `routingRules.v2` holds every rule, sites included.
/// - `routingRules` (the original key) holds only the app-only rules, in the
///   original shape. An older build decodes it cleanly — so its corruption
///   recovery never fires and wipes anything — and never sees a site rule
///   it would misread as "all links from this app".
struct RuleStore {
    static let v2Key = "routingRules.v2"
    static let legacyKey = "routingRules"
    /// Prefix for corruption-recovery backups of blobs that failed to decode.
    static let backupPrefix = "routingRules.invalid."

    let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The v2 list if present; otherwise the legacy list, which migrates to
    /// rules without sites. A blob that fails to decode is preserved under a
    /// timestamped backup key so it can be inspected or restored; a corrupt
    /// v2 blob falls back to the legacy key, so app rules survive it.
    func load() -> [RoutingRule] {
        if let data = defaults.data(forKey: Self.v2Key) {
            if let rules = decode(data, key: Self.v2Key) { return rules }
        }
        guard let data = defaults.data(forKey: Self.legacyKey) else { return [] }
        return decode(data, key: Self.legacyKey) ?? []
    }

    func save(_ rules: [RoutingRule]) {
        do {
            let encoder = JSONEncoder()
            defaults.set(try encoder.encode(rules), forKey: Self.v2Key)
            defaults.set(try encoder.encode(rules.filter(\.isAppOnly)), forKey: Self.legacyKey)
        } catch {
            // Encoding our own Codable shouldn't fail, but if it does we'd
            // rather log than silently lose state.
            print("OpenElsewhere: failed to encode routing rules — \(error.localizedDescription)")
        }
    }

    private func decode(_ data: Data, key: String) -> [RoutingRule]? {
        do {
            return try JSONDecoder().decode([RoutingRule].self, from: data)
        } catch {
            // The source key is part of the name so a corrupt v2 blob and a
            // corrupt legacy blob in the same second don't overwrite each other.
            let backupKey = Self.backupPrefix + String(Int(Date().timeIntervalSince1970)) + "." + key
            defaults.set(data, forKey: backupKey)
            print("""
                  OpenElsewhere: failed to decode \(key) — \(error.localizedDescription). \
                  Corrupted blob preserved under UserDefaults key \(backupKey).
                  """)
            return nil
        }
    }
}
