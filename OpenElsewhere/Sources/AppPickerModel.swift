import Foundation

/// Visual section a row belongs to when the app picker is browsing without a
/// search query.
enum AppPickerSection: Equatable {
    case running
    case all
}

/// One app entry produced by `AppPickerModel.rows(apps:running:query:taken:)`.
struct AppPickerRow: Identifiable, Equatable {
    let app: AppInfo
    /// `nil` during search (flat list without section headers); `.running` or
    /// `.all` when the search query is empty.
    let section: AppPickerSection?
    /// True when the app already has another app-only rule and this rule has
    /// no sites, so picking it would create a shadowed duplicate.
    let isDisabled: Bool

    var id: String { app.bundleID }
}

/// Keyboard-navigable targets inside `AppPickerPopover`.
enum AppPickerEntry: Hashable {
    case anyApp
    case app(String)
    case chooseOther
}

/// Pure filtering, ordering, and keyboard-navigation logic for the searchable
/// app picker. Kept free of SwiftUI and `NSWorkspace` calls so every behaviour
/// can be verified directly in unit tests.
enum AppPickerModel {

    /// Builds the rows to display in the app picker.
    ///
    /// - When `query` is empty (after trimming whitespace): deduplicates `apps`
    ///   by bundle ID, splits them into `.running` (apps whose bundle ID is in
    ///   `running`) followed by `.all` (the rest), and sorts each section by
    ///   localized display name. Each app appears at most once.
    /// - When `query` is non-empty: matches case- and diacritics-insensitively
    ///   against both display name and bundle ID, returning one flat list
    ///   (`section == nil`) ordered by match quality (name prefix, word prefix,
    ///   name substring, bundle ID substring), then running-first, then name.
    /// - Rows whose bundle ID is in `taken` are marked `isDisabled = true`.
    static func rows(
        apps: [AppInfo],
        running: Set<String>,
        query: String,
        taken: Set<String>
    ) -> [AppPickerRow] {
        // Deduplicate by bundle ID while preserving the first entry seen.
        var seen = Set<String>()
        var uniqueApps: [AppInfo] = []
        uniqueApps.reserveCapacity(apps.count)
        for app in apps where seen.insert(app.bundleID).inserted {
            uniqueApps.append(app)
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            let runningApps = uniqueApps
                .filter { running.contains($0.bundleID) }
                .sorted(by: compareByName)
            let otherApps = uniqueApps
                .filter { !running.contains($0.bundleID) }
                .sorted(by: compareByName)

            let runningRows = runningApps.map {
                AppPickerRow(app: $0, section: .running, isDisabled: taken.contains($0.bundleID))
            }
            let otherRows = otherApps.map {
                AppPickerRow(app: $0, section: .all, isDisabled: taken.contains($0.bundleID))
            }
            return runningRows + otherRows
        }

        let foldedQuery = fold(trimmed)

        struct RankedMatch {
            let app: AppInfo
            let rank: Int
            let isRunning: Bool
        }

        let matches: [RankedMatch] = uniqueApps.compactMap { app in
            guard let rank = matchRank(app: app, foldedQuery: foldedQuery) else {
                return nil
            }
            return RankedMatch(app: app, rank: rank, isRunning: running.contains(app.bundleID))
        }
        .sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.isRunning != rhs.isRunning { return lhs.isRunning && !rhs.isRunning }
            return compareByName(lhs.app, rhs.app)
        }

        return matches.map {
            AppPickerRow(app: $0.app, section: nil, isDisabled: taken.contains($0.app.bundleID))
        }
    }

    /// Ordered list of enabled keyboard-selectable entries currently visible in
    /// the popover. Disabled rows are excluded so ↑/↓ automatically skips them.
    static func navigableEntries(rows: [AppPickerRow], isSearching: Bool) -> [AppPickerEntry] {
        var entries: [AppPickerEntry] = []
        if !isSearching {
            entries.append(.anyApp)
        }
        for row in rows where !row.isDisabled {
            entries.append(.app(row.app.bundleID))
        }
        entries.append(.chooseOther)
        return entries
    }

    /// Computes the next highlighted entry when pressing ↑ (`step == -1`) or
    /// ↓ (`step == 1`), clamping at the ends of `entries`.
    static func movedHighlight(
        from current: AppPickerEntry?,
        step: Int,
        in entries: [AppPickerEntry]
    ) -> AppPickerEntry? {
        guard !entries.isEmpty else { return nil }
        guard let current, let index = entries.firstIndex(of: current) else {
            return step >= 0 ? entries.first : entries.last
        }
        let next = min(max(index + step, 0), entries.count - 1)
        return entries[next]
    }

    /// Default highlight after the search query changes: the first enabled
    /// matching app during search (so typing "sla" + Return selects Slack), or
    /// the current selection when browsing with an empty query.
    static func initialHighlight(
        rows: [AppPickerRow],
        isSearching: Bool,
        selectedBundleID: String?
    ) -> AppPickerEntry? {
        if isSearching {
            return rows.first(where: { !$0.isDisabled }).map { .app($0.app.bundleID) }
        }
        if let selectedBundleID,
           rows.contains(where: { $0.app.bundleID == selectedBundleID && !$0.isDisabled }) {
            return .app(selectedBundleID)
        }
        return .anyApp
    }

    // MARK: - Private helpers

    private static func compareByName(_ lhs: AppInfo, _ rhs: AppInfo) -> Bool {
        let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        if order != .orderedSame {
            return order == .orderedAscending
        }
        return lhs.bundleID.localizedCaseInsensitiveCompare(rhs.bundleID) == .orderedAscending
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    /// Lower rank sorts earlier:
    /// 0 — app name starts with query ("sla" -> "Slack")
    /// 1 — a word in app name starts with query ("chr" -> "Google Chrome")
    /// 2 — app name contains query ("sla" -> "Translate")
    /// 3 — bundle ID contains query ("tinyspeck" -> "com.tinyspeck.slackmacgap")
    private static func matchRank(app: AppInfo, foldedQuery: String) -> Int? {
        let foldedName = fold(app.name)
        if foldedName.hasPrefix(foldedQuery) {
            return 0
        }
        let words = foldedName.split { !$0.isLetter && !$0.isNumber }
        if words.contains(where: { $0.hasPrefix(foldedQuery) }) {
            return 1
        }
        if foldedName.contains(foldedQuery) {
            return 2
        }
        let foldedBundleID = fold(app.bundleID)
        if foldedBundleID.contains(foldedQuery) {
            return 3
        }
        return nil
    }
}
