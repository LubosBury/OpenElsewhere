import Foundation

/// Pure parsing and matching helpers for Safari profile UI scripting.
///
/// Kept free of AppKit and ApplicationServices so `OpenElsewhereTests` can
/// exercise locale edge cases without launching Safari or touching Accessibility.
///
/// Design choice: we strip the localized wrapper from Safari's `File › New Window`
/// submenu items (e.g. `"New Work Window"` → `"Work"`, `"Nové okno pro profil Práce"` →
/// `"Práce"`) and store the resulting profile display name as `BrowserProfile.directoryName`.
/// Why: Safari exposes no stable profile UUID without Full Disk Access, and Safari
/// prefixes every profile window's AppleScript `name` with `"<ProfileName> — "`
/// (em dash U+2014). Storing the stripped profile name lets the same identifier both
/// label the UI and match existing Safari windows across locales.
enum SafariProfileParser {

    /// The separator Safari inserts between a profile name and the active tab's
    /// page title in window names (U+2014 EM DASH flanked by ASCII spaces).
    static let windowTitleSeparator = " \u{2014} "

    /// Extracts profile display names from the titles of Safari's
    /// `File › New Window` submenu items.
    ///
    /// Returns `[]` when fewer than 2 items are present (Safari only shows the
    /// submenu when at least 2 profiles exist).
    static func extractProfileNames(from menuTitles: [String]) -> [String] {
        let cleaned = menuTitles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard cleaned.count >= 2 else { return [] }

        // Fast path for English Safari ("New <Profile> Window"): avoids over-stripping
        // when all profile names happen to share a leading/trailing word (e.g. "Work 1"
        // and "Work 2").
        let englishPrefix = "New "
        let englishSuffix = " Window"
        if cleaned.allSatisfy({
            $0.hasPrefix(englishPrefix)
                && $0.hasSuffix(englishSuffix)
                && $0.count > englishPrefix.count + englishSuffix.count
        }) {
            let names = cleaned.map { title -> String in
                let start = title.index(title.startIndex, offsetBy: englishPrefix.count)
                let end = title.index(title.endIndex, offsetBy: -englishSuffix.count)
                return String(title[start..<end]).trimmingCharacters(in: .whitespaces)
            }
            if names.allSatisfy({ !$0.isEmpty }) {
                return names
            }
        }

        // Locale-independent path: strip the longest common prefix and suffix
        // across all submenu items, snapped to word/delimiter boundaries so
        // shared letters at the start/end of profile names (e.g. "Alpha" and
        // "Beta") are never clipped.
        var prefix = longestCommonPrefix(cleaned)
        prefix = snapPrefixToBoundary(prefix, in: cleaned)

        let afterPrefix = cleaned.map { String($0.dropFirst(prefix.count)) }
        var suffix = longestCommonSuffix(afterPrefix)
        suffix = snapSuffixToBoundary(suffix, in: afterPrefix)

        // If the common prefix or suffix swallowed an entire profile name
        // (e.g. "Nové okno Práce" vs "Nové okno Práce 2"), shrink back by one
        // word at a time until every profile remains non-empty.
        while hasEmptyRemainder(titles: cleaned, prefix: prefix, suffix: suffix) {
            if let shorter = shrinkPrefixByOneWord(prefix) {
                prefix = shorter
            } else if let shorter = shrinkSuffixByOneWord(suffix) {
                suffix = shorter
            } else {
                break
            }
        }

        let extracted = cleaned.map { title -> String in
            guard title.count > prefix.count + suffix.count else { return title }
            let start = title.index(title.startIndex, offsetBy: prefix.count)
            let end = title.index(title.endIndex, offsetBy: -suffix.count)
            let trimmed = String(title[start..<end]).trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? title : trimmed
        }

        return extracted
    }

    /// Finds the index in `menuTitles` corresponding to `profileName`.
    /// Matches against the extracted profile names first, then falls back to
    /// checking whether a raw menu title contains `profileName` at word/delimiter
    /// boundaries (resilient if macOS language changed since the rule was saved).
    static func matchingMenuItemIndex(forProfile profileName: String,
                                      menuTitles: [String]) -> Int? {
        let extracted = extractProfileNames(from: menuTitles)
        if let idx = extracted.firstIndex(of: profileName) {
            return idx
        }
        // Fallback: exact raw title match
        if let idx = menuTitles.firstIndex(of: profileName) {
            return idx
        }
        // Fallback: bounded substring match (handles language switches)
        return menuTitles.firstIndex { title in
            containsBounded(title, profileName)
        }
    }

    /// Returns true if a Safari window with `windowTitle` and active tab title
    /// `currentTabTitle` belongs to `profileName`.
    ///
    /// Safari prefixes every profiled window's title with `"<Profile> — "`
    /// (U+2014 em dash), or shows just `"<Profile>"` when the active tab has an
    /// empty title. Comparing against `currentTabTitle` eliminates false
    /// positives where a Private Browsing window (which has no profile prefix)
    /// happens to be displaying a web page titled `"<Profile>"` or starting
    /// with `"<Profile> — "`: in those cases `windowTitle == currentTabTitle`.
    static func windowTitleMatchesProfile(windowTitle: String,
                                          currentTabTitle: String?,
                                          profileName: String) -> Bool {
        guard !profileName.isEmpty else { return false }
        let tabTitle = currentTabTitle ?? ""
        if windowTitle == profileName {
            return tabTitle.isEmpty
        }
        let prefix = profileName + windowTitleSeparator
        guard windowTitle.hasPrefix(prefix) else { return false }
        if !tabTitle.isEmpty, windowTitle == tabTitle {
            return false
        }
        return true
    }

    // MARK: - Private helpers

    private static let openingDelimiters: Set<Character> = ["(", "[", "„", "“", "«", "「", "『", ":", "–", "—"]
    private static let closingDelimiters: Set<Character> = [")", "]", "”", "“", "»", "」", "』"]

    private static func isWordCharacter(_ c: Character) -> Bool {
        c.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) }
    }

    private static func isPrefixBoundary(_ c: Character) -> Bool {
        c.isWhitespace || openingDelimiters.contains(c)
    }

    private static func isSuffixBoundary(_ c: Character) -> Bool {
        c.isWhitespace || closingDelimiters.contains(c)
    }

    private static func longestCommonPrefix(_ strings: [String]) -> String {
        guard var prefix = strings.first else { return "" }
        for s in strings.dropFirst() {
            while !s.hasPrefix(prefix) {
                prefix.removeLast()
                if prefix.isEmpty { return "" }
            }
        }
        return prefix
    }

    private static func longestCommonSuffix(_ strings: [String]) -> String {
        guard var suffix = strings.first else { return "" }
        for s in strings.dropFirst() {
            while !s.hasSuffix(suffix) {
                suffix.removeFirst()
                if suffix.isEmpty { return "" }
            }
        }
        return suffix
    }

    /// If `prefix` ends mid-word (e.g. `"New A"` for `"New Alpha"` / `"New AppBlock"`),
    /// backtracks to the last whitespace or opening delimiter — only when a
    /// boundary exists in `prefix` (so space-free CJK scripts like `"新規"` stay intact).
    private static func snapPrefixToBoundary(_ prefix: String, in titles: [String]) -> String {
        guard let lastChar = prefix.last, isWordCharacter(lastChar) else { return prefix }
        let splitsWord = titles.contains { title in
            guard title.count > prefix.count else { return false }
            let nextChar = title[title.index(title.startIndex, offsetBy: prefix.count)]
            return isWordCharacter(nextChar)
        }
        guard splitsWord else { return prefix }
        if let lastBoundary = prefix.lastIndex(where: isPrefixBoundary) {
            return String(prefix[...lastBoundary])
        }
        return prefix
    }

    /// If `suffix` starts mid-word (e.g. `"a Window"` for `"Alpha Window"` / `"Beta Window"`),
    /// advances to the first whitespace or closing delimiter — only when a
    /// boundary exists in `suffix` (preserving space-free CJK suffixes like `"ウインドウ"`).
    private static func snapSuffixToBoundary(_ suffix: String, in titles: [String]) -> String {
        guard let firstChar = suffix.first, isWordCharacter(firstChar) else { return suffix }
        let splitsWord = titles.contains { title in
            guard title.count > suffix.count else { return false }
            let prevChar = title[title.index(title.endIndex, offsetBy: -(suffix.count + 1))]
            return isWordCharacter(prevChar)
        }
        guard splitsWord else { return suffix }
        if let firstBoundary = suffix.firstIndex(where: isSuffixBoundary) {
            return String(suffix[firstBoundary...])
        }
        return suffix
    }

    private static func hasEmptyRemainder(titles: [String], prefix: String, suffix: String) -> Bool {
        titles.contains { title in
            guard title.count > prefix.count + suffix.count else { return true }
            let start = title.index(title.startIndex, offsetBy: prefix.count)
            let end = title.index(title.endIndex, offsetBy: -suffix.count)
            return title[start..<end].trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private static func shrinkPrefixByOneWord(_ prefix: String) -> String? {
        guard !prefix.isEmpty else { return nil }
        // Drop trailing boundaries, then drop one word up to the preceding boundary.
        var trimmed = prefix
        while let last = trimmed.last, isPrefixBoundary(last) {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { return nil }
        if let boundary = trimmed.lastIndex(where: isPrefixBoundary) {
            return String(trimmed[...boundary])
        }
        return ""
    }

    private static func shrinkSuffixByOneWord(_ suffix: String) -> String? {
        guard !suffix.isEmpty else { return nil }
        var trimmed = suffix
        while let first = trimmed.first, isSuffixBoundary(first) {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }
        if let boundary = trimmed.firstIndex(where: isSuffixBoundary) {
            return String(trimmed[boundary...])
        }
        return ""
    }

    private static func containsBounded(_ haystack: String, _ needle: String) -> Bool {
        guard !needle.isEmpty, let range = haystack.range(of: needle) else { return false }
        let leftOK: Bool = {
            if range.lowerBound == haystack.startIndex { return true }
            let prev = haystack[haystack.index(before: range.lowerBound)]
            return !isWordCharacter(prev)
        }()
        let rightOK: Bool = {
            if range.upperBound == haystack.endIndex { return true }
            let next = haystack[range.upperBound]
            return !isWordCharacter(next)
        }()
        return leftOK && rightOK
    }
}
