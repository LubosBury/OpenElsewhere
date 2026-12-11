import Foundation

/// Resolves an optional localhost-only Sparkle appcast override from UserDefaults
/// so release builds can be verified against a local HTTP feed before tagging a
/// GitHub release, without allowing arbitrary remote feed redirection.
enum FeedURLOverride {
    static let defaultsKey = "OE_FEED_URL_OVERRIDE"

    /// Returns the override URL string when `OE_FEED_URL_OVERRIDE` points to
    /// `http://localhost` (with optional port and path, and no credentials).
    /// Returns `nil` when unset or invalid so Sparkle falls back to `SUFeedURL`.
    static func urlString(from defaults: UserDefaults = .standard) -> String? {
        guard let raw = defaults.string(forKey: defaultsKey) else { return nil }
        return validatedURLString(raw)
    }

    static func validatedURLString(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "http",
              components.host?.lowercased() == "localhost",
              components.user == nil,
              components.password == nil,
              let url = components.url else {
            return nil
        }
        return url.absoluteString
    }
}
