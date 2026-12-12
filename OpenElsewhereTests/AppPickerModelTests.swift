import XCTest

/// `AppPickerModel.swift` and `Models.swift` are compiled straight into this
/// bundle (see project.yml), so no `@testable import` is needed.
final class AppPickerModelTests: XCTestCase {

    private func app(_ bundleID: String, _ name: String) -> AppInfo {
        AppInfo(bundleID: bundleID, name: name, icon: nil)
    }

    // MARK: - Browsing (empty query)

    func test_rows_emptyQuery_splitsRunningBeforeAllAndSortsEachByName() {
        let apps = [
            app("com.zoom.xos", "Zoom"),
            app("com.apple.mail", "Mail"),
            app("com.tinyspeck.slackmacgap", "Slack"),
            app("com.figma.Desktop", "Figma"),
            app("com.apple.Notes", "Notes"),
        ]
        let running: Set<String> = ["com.tinyspeck.slackmacgap", "com.figma.Desktop", "com.missing.app"]

        let rows = AppPickerModel.rows(apps: apps, running: running, query: "", hasRule: [])

        XCTAssertEqual(rows.map(\.app.name), ["Figma", "Slack", "Mail", "Notes", "Zoom"])
        XCTAssertEqual(rows.map(\.section), [.running, .running, .all, .all, .all])
    }

    func test_rows_whitespaceOnlyQuery_behavesLikeEmptyQuery() {
        let apps = [
            app("com.tinyspeck.slackmacgap", "Slack"),
            app("com.apple.mail", "Mail"),
        ]

        let rows = AppPickerModel.rows(
            apps: apps,
            running: ["com.tinyspeck.slackmacgap"],
            query: "   \t ",
            hasRule: []
        )

        XCTAssertEqual(rows.map(\.app.name), ["Slack", "Mail"])
        XCTAssertEqual(rows.map(\.section), [.running, .all])
    }

    // MARK: - De-duplication

    func test_rows_deduplicatesByBundleID_andNeverRepeatsRunningAppInAll() {
        let apps = [
            app("com.tinyspeck.slackmacgap", "Slack"),
            app("com.tinyspeck.slackmacgap", "Slack (Duplicate)"),
            app("com.apple.mail", "Mail"),
            app("com.apple.mail", "Mail Copy"),
        ]

        let rows = AppPickerModel.rows(
            apps: apps,
            running: ["com.tinyspeck.slackmacgap"],
            query: "",
            hasRule: []
        )

        XCTAssertEqual(rows.map(\.app.bundleID), ["com.tinyspeck.slackmacgap", "com.apple.mail"])
        XCTAssertEqual(rows.map(\.app.name), ["Slack", "Mail"])
        XCTAssertEqual(rows.map(\.section), [.running, .all])
    }

    // MARK: - Search: diacritics, bundle ID, ranking, flat list

    func test_rows_search_matchesCaseAndDiacriticsInsensitively() {
        let apps = [
            app("cz.example.cas", "Čas"),
            app("com.apple.mail", "Mail"),
            app("com.example.uber", "Über"),
        ]

        let casRows = AppPickerModel.rows(apps: apps, running: [], query: "cas", hasRule: [])
        XCTAssertEqual(casRows.map(\.app.name), ["Čas"])
        XCTAssertEqual(casRows.map(\.section), [nil])

        let uberRows = AppPickerModel.rows(apps: apps, running: [], query: "UBER", hasRule: [])
        XCTAssertEqual(uberRows.map(\.app.name), ["Über"])
    }

    func test_rows_search_matchesBundleID() {
        let apps = [
            app("com.tinyspeck.slackmacgap", "Slack"),
            app("com.apple.mail", "Mail"),
        ]

        let rows = AppPickerModel.rows(apps: apps, running: [], query: "tinyspeck", hasRule: [])

        XCTAssertEqual(rows.map(\.app.bundleID), ["com.tinyspeck.slackmacgap"])
        XCTAssertEqual(rows.map(\.section), [nil])
    }

    func test_rows_search_sla_ranksSlackFirstOverSubstringMatches() {
        let apps = [
            app("com.example.itranslate", "iTranslate"),
            app("com.apple.Translate", "Translate"),
            app("com.tinyspeck.slackmacgap", "Slack"),
            app("com.example.bundle", "Other App"),
            app("com.sla.tool", "Alpha Tool"),
        ]

        let rows = AppPickerModel.rows(apps: apps, running: [], query: "sla", hasRule: [])

        XCTAssertEqual(rows.first?.app.name, "Slack")
        XCTAssertEqual(rows.map(\.app.name), ["Slack", "iTranslate", "Translate", "Alpha Tool"])
        XCTAssertTrue(rows.allSatisfy { $0.section == nil })
    }

    func test_rows_search_noMatchReturnsEmpty() {
        let apps = [
            app("com.tinyspeck.slackmacgap", "Slack"),
            app("com.apple.mail", "Mail"),
        ]

        let rows = AppPickerModel.rows(apps: apps, running: [], query: "xyz", hasRule: [])
        XCTAssertTrue(rows.isEmpty)
    }

    // MARK: - hasRule hint & keyboard navigation

    func test_rows_marksExistingAppsWithHasRule_andKeepsThemNavigable() {
        let apps = [
            app("com.tinyspeck.slackmacgap", "Slack"),
            app("com.apple.mail", "Mail"),
            app("com.apple.Notes", "Notes"),
        ]
        let existing: Set<String> = ["com.tinyspeck.slackmacgap", "com.apple.mail"]

        let browseRows = AppPickerModel.rows(
            apps: apps,
            running: ["com.tinyspeck.slackmacgap"],
            query: "",
            hasRule: existing
        )
        XCTAssertEqual(browseRows.map(\.app.bundleID), [
            "com.tinyspeck.slackmacgap",
            "com.apple.mail",
            "com.apple.Notes",
        ])
        XCTAssertEqual(browseRows.map(\.hasRule), [true, true, false])

        // Every row remains in navigableEntries so picking an existing app
        // scrolls to and highlights its card.
        let entries = AppPickerModel.navigableEntries(rows: browseRows, isSearching: false)
        XCTAssertEqual(entries, [
            .anyApp,
            .app("com.tinyspeck.slackmacgap"),
            .app("com.apple.mail"),
            .app("com.apple.Notes"),
            .chooseOther,
        ])

        let down1 = AppPickerModel.movedHighlight(from: .anyApp, step: 1, in: entries)
        XCTAssertEqual(down1, .app("com.tinyspeck.slackmacgap"))

        let down2 = AppPickerModel.movedHighlight(from: down1, step: 1, in: entries)
        XCTAssertEqual(down2, .app("com.apple.mail"))

        let up1 = AppPickerModel.movedHighlight(from: down2, step: -1, in: entries)
        XCTAssertEqual(up1, .app("com.tinyspeck.slackmacgap"))

        let searchRows = AppPickerModel.rows(
            apps: apps,
            running: ["com.tinyspeck.slackmacgap"],
            query: "sla",
            hasRule: existing
        )
        XCTAssertEqual(searchRows.map(\.hasRule), [true])
        XCTAssertEqual(
            AppPickerModel.navigableEntries(rows: searchRows, isSearching: true),
            [.app("com.tinyspeck.slackmacgap"), .chooseOther]
        )
        let initial = AppPickerModel.initialHighlight(
            rows: searchRows,
            isSearching: true,
            selectedBundleID: "com.apple.Notes"
        )
        XCTAssertEqual(initial, .app("com.tinyspeck.slackmacgap"))
    }
}
