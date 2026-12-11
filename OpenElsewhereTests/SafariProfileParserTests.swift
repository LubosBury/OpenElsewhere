import XCTest

final class SafariProfileParserTests: XCTestCase {

    func test_extractProfileNames_english() {
        let titles = [
            "New Personal Window",
            "New Work Window",
            "New AppBlock Window"
        ]
        XCTAssertEqual(
            SafariProfileParser.extractProfileNames(from: titles),
            ["Personal", "Work", "AppBlock"]
        )
    }

    func test_extractProfileNames_englishSharedWordsAndLetters() {
        XCTAssertEqual(
            SafariProfileParser.extractProfileNames(from: ["New Work 1 Window", "New Work 2 Window"]),
            ["Work 1", "Work 2"]
        )
        XCTAssertEqual(
            SafariProfileParser.extractProfileNames(from: ["New Alpha Window", "New Beta Window"]),
            ["Alpha", "Beta"]
        )
        XCTAssertEqual(
            SafariProfileParser.extractProfileNames(from: ["New Work Window", "New Work 2 Window"]),
            ["Work", "Work 2"]
        )
    }

    func test_extractProfileNames_czechVariants() {
        XCTAssertEqual(
            SafariProfileParser.extractProfileNames(from: [
                "Nové okno pro profil Osobní",
                "Nové okno pro profil Práce"
            ]),
            ["Osobní", "Práce"]
        )
        XCTAssertEqual(
            SafariProfileParser.extractProfileNames(from: [
                "Nové okno (Osobní)",
                "Nové okno (Práce)"
            ]),
            ["Osobní", "Práce"]
        )
        XCTAssertEqual(
            SafariProfileParser.extractProfileNames(from: [
                "Nové okno Práce",
                "Nové okno Práce 2"
            ]),
            ["Práce", "Práce 2"]
        )
    }

    func test_extractProfileNames_germanAndJapanese() {
        XCTAssertEqual(
            SafariProfileParser.extractProfileNames(from: [
                "Neues Fenster „Privat“",
                "Neues Fenster „Arbeit“"
            ]),
            ["Privat", "Arbeit"]
        )
        XCTAssertEqual(
            SafariProfileParser.extractProfileNames(from: [
                "新規個人ウインドウ",
                "新規仕事ウインドウ"
            ]),
            ["個人", "仕事"]
        )
    }

    func test_extractProfileNames_singleOrEmpty_returnsEmpty() {
        XCTAssertEqual(SafariProfileParser.extractProfileNames(from: []), [])
        XCTAssertEqual(SafariProfileParser.extractProfileNames(from: ["New Personal Window"]), [])
    }

    func test_matchingMenuItemIndex_exactAndLocaleFallback() {
        let english = ["New Personal Window", "New Work Window"]
        XCTAssertEqual(SafariProfileParser.matchingMenuItemIndex(forProfile: "Work", menuTitles: english), 1)

        let czech = ["Nové okno pro profil Personal", "Nové okno pro profil Work"]
        XCTAssertEqual(SafariProfileParser.matchingMenuItemIndex(forProfile: "Work", menuTitles: czech), 1)
    }

    func test_windowTitleMatchesProfile_rejectsPrivateWindowAndOtherProfile() {
        // True Work profile window
        XCTAssertTrue(SafariProfileParser.windowTitleMatchesProfile(
            windowTitle: "Work — GitHub",
            currentTabTitle: "GitHub",
            profileName: "Work"
        ))
        // Work profile window whose page title itself starts with "Work — "
        XCTAssertTrue(SafariProfileParser.windowTitleMatchesProfile(
            windowTitle: "Work — Work — Dashboard",
            currentTabTitle: "Work — Dashboard",
            profileName: "Work"
        ))
        // Work profile window with a Tab Group
        XCTAssertTrue(SafariProfileParser.windowTitleMatchesProfile(
            windowTitle: "Work — Research — Start Page",
            currentTabTitle: "Start Page",
            profileName: "Work"
        ))
        // Private window (no profile prefix) showing a page titled "Work — Dashboard"
        XCTAssertFalse(SafariProfileParser.windowTitleMatchesProfile(
            windowTitle: "Work — Dashboard",
            currentTabTitle: "Work — Dashboard",
            profileName: "Work"
        ))
        // Personal profile window showing a page titled "Work — Dashboard"
        XCTAssertFalse(SafariProfileParser.windowTitleMatchesProfile(
            windowTitle: "Personal — Work — Dashboard",
            currentTabTitle: "Work — Dashboard",
            profileName: "Work"
        ))
    }

    func test_windowTitleMatchesProfile_emptyTabTitle() {
        // Profile window whose active tab has an empty or missing title
        XCTAssertTrue(SafariProfileParser.windowTitleMatchesProfile(
            windowTitle: "Work",
            currentTabTitle: "",
            profileName: "Work"
        ))
        XCTAssertTrue(SafariProfileParser.windowTitleMatchesProfile(
            windowTitle: "Work",
            currentTabTitle: nil,
            profileName: "Work"
        ))
        // Profile window displaying a page whose title equals the profile name
        XCTAssertTrue(SafariProfileParser.windowTitleMatchesProfile(
            windowTitle: "Work — Work",
            currentTabTitle: "Work",
            profileName: "Work"
        ))
        // Private window displaying a page whose title happens to be "Work"
        XCTAssertFalse(SafariProfileParser.windowTitleMatchesProfile(
            windowTitle: "Work",
            currentTabTitle: "Work",
            profileName: "Work"
        ))
        // Window title equals profile name but tab has a different non-empty title
        XCTAssertFalse(SafariProfileParser.windowTitleMatchesProfile(
            windowTitle: "Work",
            currentTabTitle: "Other",
            profileName: "Work"
        ))
        // Empty profile name never matches
        XCTAssertFalse(SafariProfileParser.windowTitleMatchesProfile(
            windowTitle: "",
            currentTabTitle: "",
            profileName: ""
        ))
    }
}
