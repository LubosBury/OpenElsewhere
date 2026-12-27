import Foundation
import UniformTypeIdentifiers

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

    /// The HTML files in an "open documents" Apple Event. Anything else is
    /// left out: `Info.plist` claims only HTML, but any process can send the
    /// event, and a browser must not be handed arbitrary files.
    static func htmlFiles(in event: NSAppleEventDescriptor) -> [URL] {
        guard let direct = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)) else { return [] }
        let list = direct.coerce(toDescriptorType: typeAEList) ?? direct
        guard list.numberOfItems > 0 else { return [] }
        return (1...list.numberOfItems)
            .compactMap { list.atIndex($0)?.fileURLValue }
            .filter(isHTMLFile)
    }

    static func isHTMLFile(_ url: URL) -> Bool {
        guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .html) || type.identifier == "public.xhtml"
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
