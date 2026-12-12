import Foundation

/// Sites for site rules: turning whatever the user typed into a bare host,
/// and deciding whether a link's host belongs to one of those sites.
///
/// A site matches itself and every subdomain under it, so `google.com`
/// covers `drive.google.com` but never `evilgoogle.com`.
enum SiteHost {

    /// Normalize user input into a bare, lowercased host, or `nil` if it
    /// cannot be one.
    ///
    /// Accepts a pasted URL (`https://drive.google.com/drive/u/0`), a host
    /// with port, userinfo, a leading `*.` or `www.`, trailing `*` globs
    /// (`jira.com*`), or a trailing dot — all reduce to the bare host. Rejects
    /// empty input, anything with whitespace inside, and single labels like
    /// `localhost`.
    static func normalize(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var host: String
        if let url = URL(string: trimmed), url.scheme != nil,
           let parsed = url.host(percentEncoded: false), !parsed.isEmpty {
            host = parsed
        } else {
            host = trimmed
            if let schemeEnd = host.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://",
                                          options: .regularExpression) {
                host.removeSubrange(schemeEnd)
            }
            if let cut = host.firstIndex(where: { "/?#".contains($0) }) {
                host = String(host[..<cut])
            }
            if let at = host.lastIndex(of: "@") {
                host = String(host[host.index(after: at)...])
            }
            if let colon = host.lastIndex(of: ":") {
                host = String(host[..<colon])
            }
        }

        host = host.lowercased()
        if host.hasPrefix("*.") { host.removeFirst(2) }
        // ".google.com" is cookie-domain notation for "google.com and below",
        // which is what every site already means.
        while host.hasPrefix(".") { host.removeFirst() }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        while host.hasSuffix("*") { host.removeLast() }
        while host.hasSuffix(".") { host.removeLast() }

        // Only a well-formed hostname can ever equal a link's host; anything
        // else (stray punctuation, empty labels, a pasted list, non-ASCII
        // typed by hand) would be stored and then silently never match.
        guard host.range(of: hostnamePattern, options: .regularExpression) != nil else { return nil }
        return host
    }

    /// ASCII labels of letters, digits, `-` and `_` (not at a label's edges),
    /// at least two of them. Internationalized names pass only in the
    /// punycode form links arrive in — pasting a full URL produces it.
    private static let hostnamePattern =
        #"^[a-z0-9_]([a-z0-9_-]*[a-z0-9_])?(\.[a-z0-9_]([a-z0-9_-]*[a-z0-9_])?)+$"#

    /// Normalize a pasted list — sites separated by commas, semicolons or line
    /// breaks — into hosts, in order and without duplicates, plus the parts
    /// that aren't sites. Spaces don't separate: "drive google.com" is a
    /// typo, and splitting it would quietly yield a rule for google.com.
    static func normalizeList(_ input: String) -> (hosts: [String], rejected: [String]) {
        var hosts: [String] = []
        var rejected: [String] = []
        for part in input.components(separatedBy: CharacterSet(charactersIn: ",;").union(.newlines)) {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if let host = normalize(trimmed) {
                if !hosts.contains(host) { hosts.append(host) }
            } else {
                rejected.append(trimmed)
            }
        }
        return (hosts, rejected)
    }

    /// The host of a web link, lowercased and without a trailing dot.
    /// `nil` for anything that is not `http`/`https` or has no host — such
    /// links are never matched against sites.
    static func host(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              var host = url.host(percentEncoded: false)?.lowercased(),
              !host.isEmpty
        else { return nil }
        while host.hasSuffix(".") { host.removeLast() }
        return host.isEmpty ? nil : host
    }

    /// Length of the longest site in `sites` that `host` falls under, or
    /// `nil` if none does. The length is how routing picks the most specific
    /// rule when several match.
    static func matchLength(host: String, sites: [String]) -> Int? {
        sites
            .filter { host == $0 || host.hasSuffix("." + $0) }
            .map(\.count)
            .max()
    }

    /// One-line label for a site list: `nil` for none, the host for one,
    /// `"first +N"` for several.
    static func summary(_ sites: [String]) -> String? {
        guard let first = sites.first else { return nil }
        return sites.count == 1 ? first : "\(first) +\(sites.count - 1)"
    }
}
