import Foundation
import os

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
    private static let logger = Logger(subsystem: "com.openelsewhere.app", category: "RuleStore")

    static let v2Key = "routingRules.v2"
    static let legacyKey = "routingRules"
    /// Prefix for corruption-recovery backups of blobs that failed to decode.
    static let backupPrefix = "routingRules.invalid."
    /// Set when the v2 list couldn't be read and only app rules were
    /// recovered; holds the backup key. Settings shows a notice until the
    /// user dismisses it.
    static let unreadableNoticeKey = "routingRules.v2.unreadableBackupKey"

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
            switch decode(data, key: Self.v2Key) {
            case .success(let rules):
                return rules
            case .failure(let backup):
                // Site rules are lost (their blob is in the backup). Say so in
                // Settings, and write v2 again from what survived so the next
                // launch doesn't back up the same broken blob once more.
                let recovered = loadLegacy()
                defaults.set(backup.key, forKey: Self.unreadableNoticeKey)
                save(recovered)
                return recovered
            }
        }
        guard let data = defaults.data(forKey: Self.legacyKey) else { return [] }
        switch decode(data, key: Self.legacyKey) {
        case .success(let rules):
            return rules
        case .failure:
            // The broken blob is in the backup. Write an empty list so the
            // next launch doesn't back up the same blob once more.
            save([])
            return []
        }
    }

    /// The backup key of site rules that couldn't be read, while the user
    /// hasn't dismissed the notice about them.
    var unreadableSiteRulesBackupKey: String? {
        defaults.string(forKey: Self.unreadableNoticeKey)
    }

    func dismissUnreadableSiteRulesNotice() {
        defaults.removeObject(forKey: Self.unreadableNoticeKey)
    }

    private func loadLegacy() -> [RoutingRule] {
        guard let data = defaults.data(forKey: Self.legacyKey) else { return [] }
        return (try? decode(data, key: Self.legacyKey).get()) ?? []
    }

    func save(_ rules: [RoutingRule]) {
        do {
            let encoder = JSONEncoder()
            defaults.set(try encoder.encode(rules), forKey: Self.v2Key)
            defaults.set(try encoder.encode(rules.filter(\.isAppOnly)), forKey: Self.legacyKey)
        } catch {
            // Encoding our own Codable shouldn't fail, but if it does we'd
            // rather log than silently lose state.
            Self.logger.error("Failed to encode routing rules — \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The key a blob that failed to decode was backed up under.
    private struct BackedUp: Error { let key: String }

    private func decode(_ data: Data, key: String) -> Result<[RoutingRule], BackedUp> {
        do {
            return .success(try JSONDecoder().decode([RoutingRule].self, from: data))
        } catch {
            // The source key is part of the name so a corrupt v2 blob and a
            // corrupt legacy blob in the same second don't overwrite each other.
            let backupKey = Self.backupPrefix + String(Int(Date().timeIntervalSince1970)) + "." + key
            defaults.set(data, forKey: backupKey)
            Self.logger.error("Failed to decode \(key, privacy: .public) — \(error.localizedDescription, privacy: .public). Corrupted blob preserved under UserDefaults key \(backupKey, privacy: .public).")
            return .failure(BackedUp(key: backupKey))
        }
    }
}
