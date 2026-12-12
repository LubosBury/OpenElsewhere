import XCTest

/// `SiteHost.swift` is compiled straight into this bundle (see project.yml),
/// so no `@testable import` is needed.
final class SiteHostTests: XCTestCase {

    // MARK: - normalize

    func test_normalize_accepts() {
        let toDrive = [
            "https://drive.google.com/drive/u/0/my-drive",
            "www.drive.google.com",
            "*.drive.google.com",
            "  Drive.Google.COM  ",
            "drive.google.com:443",
            "drive.google.com.",
            "drive.google.com\u{200B}",  // invisible trailing character from a paste
        ]
        for input in toDrive {
            XCTAssertEqual(SiteHost.normalize(input), "drive.google.com", "input: \(input)")
        }
        XCTAssertEqual(SiteHost.normalize("github.com/foo?x=1#y"), "github.com")
        XCTAssertEqual(SiteHost.normalize("http://u:p@docs.google.com/"), "docs.google.com")
        XCTAssertEqual(SiteHost.normalize("192.168.1.10:8080"), "192.168.1.10")
        // Cookie-domain style "all subdomains" notation.
        XCTAssertEqual(SiteHost.normalize(".google.com"), "google.com")
        // Trailing glob wildcards.
        XCTAssertEqual(SiteHost.normalize("jira.com*"), "jira.com")
        XCTAssertEqual(SiteHost.normalize("*.jira.com*"), "jira.com")
        XCTAssertEqual(SiteHost.normalize("https://jira.com/*"), "jira.com")
    }

    /// Inputs that look host-like but could never match a link — storing them
    /// would leave a rule that silently never fires.
    func test_normalize_rejectsHostsThatCanNeverMatch() {
        let junk = [
            ".com", "foo..com", "-.com", "google.com,docs.google.com", "\"drive.google.com\"",
            "<drive.google.com>", "drive.google.com;", "*.*.google.com", "bücher.de",
        ]
        for input in junk {
            XCTAssertNil(SiteHost.normalize(input), "input: \(input)")
        }
    }

    func test_normalize_rejects() {
        for input in ["", "   ", "https://", "localhost", "drive google.com", "*.", "*"] {
            XCTAssertNil(SiteHost.normalize(input), "input: \(input)")
        }
    }

    // MARK: - normalizeList

    func test_normalizeList_splitsPastedLists() {
        let result = SiteHost.normalizeList("drive.google.com, https://docs.google.com/x;\ncalendar.google.com")
        XCTAssertEqual(result.hosts, ["drive.google.com", "docs.google.com", "calendar.google.com"])
        XCTAssertEqual(result.rejected, [])
    }

    func test_normalizeList_keepsRejectedPartsAndDropsDuplicates() {
        let result = SiteHost.normalizeList("github.com, foo..com\ngithub.com; localhost")
        XCTAssertEqual(result.hosts, ["github.com"])
        XCTAssertEqual(result.rejected, ["foo..com", "localhost"])
    }

    /// Spaces are not separators: "drive google.com" is a typo, and splitting
    /// it would quietly create a rule for all of google.com.
    func test_normalizeList_doesNotSplitOnSpaces() {
        let result = SiteHost.normalizeList("drive google.com")
        XCTAssertEqual(result.hosts, [])
        XCTAssertEqual(result.rejected, ["drive google.com"])
    }

    func test_normalizeList_emptyInput() {
        let result = SiteHost.normalizeList("  ,; ")
        XCTAssertEqual(result.hosts, [])
        XCTAssertEqual(result.rejected, [])
    }

    // MARK: - host(of:)

    func test_host_ofURL_normalizesShape() {
        XCTAssertEqual(SiteHost.host(of: URL(string: "https://DRIVE.Google.com./x")!), "drive.google.com")
        XCTAssertEqual(SiteHost.host(of: URL(string: "https://drive.google.com:443/x")!), "drive.google.com")
        XCTAssertEqual(SiteHost.host(of: URL(string: "https://u@drive.google.com/")!), "drive.google.com")
        XCTAssertNil(SiteHost.host(of: URL(string: "mailto:a@b.com")!))
        XCTAssertNil(SiteHost.host(of: URL(string: "file:///tmp/a.html")!))
    }

    // MARK: - matchLength

    func test_matchLength_subdomainsAndLongest() {
        XCTAssertEqual(SiteHost.matchLength(host: "drive.google.com",
                                            sites: ["google.com", "drive.google.com"]), 16)
        XCTAssertEqual(SiteHost.matchLength(host: "a.b.drive.google.com",
                                            sites: ["drive.google.com"]), 16)
        XCTAssertNil(SiteHost.matchLength(host: "docs.google.com", sites: ["drive.google.com"]))
    }

    func test_matchLength_rejectsLookalikes() {
        XCTAssertNil(SiteHost.matchLength(host: "evilgoogle.com", sites: ["google.com"]))
        XCTAssertNil(SiteHost.matchLength(host: "google.com.evil.net", sites: ["google.com"]))
        XCTAssertNil(SiteHost.matchLength(host: "mydrive.google.com", sites: ["drive.google.com"]))
    }

    // MARK: - summary

    func test_summary() {
        XCTAssertNil(SiteHost.summary([]))
        XCTAssertEqual(SiteHost.summary(["a.com"]), "a.com")
        XCTAssertEqual(SiteHost.summary(["a.com", "b.com", "c.com"]), "a.com +2")
    }
}
