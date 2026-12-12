import Foundation
import XCTest

final class IncomingURLTests: XCTestCase {

    func testAcceptsValidHTTPAndHTTPSURLs() {
        XCTAssertEqual(IncomingURL.validated("https://a.com")?.absoluteString, "https://a.com")
        XCTAssertEqual(IncomingURL.validated("HTTP://A.com/x")?.absoluteString, "HTTP://A.com/x")
        XCTAssertEqual(IncomingURL.validated("  https://a.com  ")?.absoluteString, "https://a.com")
        XCTAssertEqual(
            IncomingURL.validated("https://example.com:8443/path?q=1#frag")?.absoluteString,
            "https://example.com:8443/path?q=1#frag"
        )
    }

    func testRejectsDisallowedSchemesRelativeStringsAndMissingHost() {
        XCTAssertNil(IncomingURL.validated("--foo=bar"))
        XCTAssertNil(IncomingURL.validated("--profile-directory=/tmp/evil"))
        XCTAssertNil(IncomingURL.validated("javascript:alert(1)"))
        XCTAssertNil(IncomingURL.validated("file:///etc/hosts"))
        XCTAssertNil(IncomingURL.validated("https://"))
        XCTAssertNil(IncomingURL.validated("https:///path"))
        XCTAssertNil(IncomingURL.validated("http:example.com"))
        XCTAssertNil(IncomingURL.validated("x-foo:bar"))
        XCTAssertNil(IncomingURL.validated(""))
        XCTAssertNil(IncomingURL.validated("   \n\t  "))
    }

    func testIsAllowedMatchesHTTPAndHTTPSWithHost() {
        XCTAssertTrue(IncomingURL.isAllowed(URL(string: "https://a.com")!))
        XCTAssertTrue(IncomingURL.isAllowed(URL(string: "HTTP://A.com/x")!))
        XCTAssertFalse(IncomingURL.isAllowed(URL(string: "--foo=bar")!))
        XCTAssertFalse(IncomingURL.isAllowed(URL(string: "javascript:alert(1)")!))
        XCTAssertFalse(IncomingURL.isAllowed(URL(string: "file:///etc/hosts")!))
        XCTAssertFalse(IncomingURL.isAllowed(URL(string: "x-foo:bar")!))
        XCTAssertFalse(IncomingURL.isAllowed(URL(string: "https:///path")!))
    }
}
