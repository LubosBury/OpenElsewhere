import XCTest

final class FirefoxProfileParserTests: XCTestCase {

    private let supportDir = URL(fileURLWithPath: "/Users/alice/Library/Application Support/Firefox")

    func test_parse_resolvesRelativeAndAbsolutePaths() {
        let ini = """
        [Install4F96D1932A9F858E]
        Default=Profiles/abcd.default-release
        Locked=1

        [Profile0]
        Name=Work
        IsRelative=1
        Path=Profiles/abcd.work

        [Profile1]
        Name=Personal
        IsRelative=0
        Path=/Volumes/Data/FirefoxProfiles/personal

        [General]
        StartWithLastProfile=1
        Version=2
        """

        let entries = FirefoxProfileParser.parse(ini, supportDirectory: supportDir)

        XCTAssertEqual(entries, [
            FirefoxProfileParser.Entry(
                path: "/Volumes/Data/FirefoxProfiles/personal",
                displayName: "Personal"
            ),
            FirefoxProfileParser.Entry(
                path: "/Users/alice/Library/Application Support/Firefox/Profiles/abcd.work",
                displayName: "Work"
            )
        ])
    }

    func test_parse_missingName_fallsBackToLastPathComponent() {
        let ini = """
        [Profile0]
        IsRelative=1
        Path=Profiles/1234.unnamed

        [Profile1]
        Name=
        IsRelative=0
        Path=/Users/alice/custom-profile
        """

        let entries = FirefoxProfileParser.parse(ini, supportDirectory: supportDir)

        XCTAssertEqual(entries, [
            FirefoxProfileParser.Entry(
                path: "/Users/alice/Library/Application Support/Firefox/Profiles/1234.unnamed",
                displayName: "1234.unnamed"
            ),
            FirefoxProfileParser.Entry(
                path: "/Users/alice/custom-profile",
                displayName: "custom-profile"
            )
        ])
    }

    func test_parse_missingPath_isSkipped_andNonProfileSectionsDoNotLeak() {
        let ini = """
        [Install123]
        Name=ShouldIgnore
        Path=Profiles/ignored

        [Profile0]
        Name=NoPathSection
        IsRelative=1

        [Profile1]
        Name=Valid
        Path=Profiles/valid.profile

        [General]
        Path=Profiles/not-a-profile
        """

        let entries = FirefoxProfileParser.parse(ini, supportDirectory: supportDir)

        XCTAssertEqual(entries, [
            FirefoxProfileParser.Entry(
                path: "/Users/alice/Library/Application Support/Firefox/Profiles/valid.profile",
                displayName: "Valid"
            )
        ])
    }

    func test_resolveStoredProfilePath_migratesRelativeAndKeepsAbsolute() {
        XCTAssertEqual(
            FirefoxProfileParser.resolveStoredProfilePath("Profiles/abcd.default-release",
                                                          supportDirectory: supportDir),
            "/Users/alice/Library/Application Support/Firefox/Profiles/abcd.default-release"
        )
        XCTAssertEqual(
            FirefoxProfileParser.resolveStoredProfilePath("/Users/alice/custom",
                                                          supportDirectory: supportDir),
            "/Users/alice/custom"
        )
        XCTAssertNil(
            FirefoxProfileParser.resolveStoredProfilePath(nil, supportDirectory: supportDir)
        )
    }
}
