import Foundation

/// Pure validator for incoming `kAEGetURL` strings.
///
/// Only `http` and `https` URLs with a non-empty host are accepted. This blocks
/// scheme-less argument strings (such as `--foo=bar`) from reaching browser
/// launch arguments and prevents non-web schemes (`javascript:`, `file:`,
/// custom schemes) from being forwarded through OpenElsewhere's Apple Events
/// trust.
enum IncomingURL {

    /// Trims surrounding whitespace/newlines, parses with `URLComponents`,
    /// requires an `http` or `https` scheme and a non-empty host, and returns
    /// `components.url`. Returns `nil` for anything else.
    static func validated(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        return components.url
    }

    /// Belt-and-braces check for an already-constructed `URL` before handing
    /// it to a browser: requires `http` or `https` scheme and a non-empty host.
    static func isAllowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return false
        }
        return true
    }
}
