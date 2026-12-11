import Foundation
import XCTest

final class FeedURLOverrideTests: XCTestCase {
    func testAcceptsLocalhostHTTPWithPortAndPath() {
        XCTAssertEqual(
            FeedURLOverride.validatedURLString("http://localhost:8000/appcast.xml"),
            "http://localhost:8000/appcast.xml"
        )
        XCTAssertEqual(
            FeedURLOverride.validatedURLString("  http://LOCALHOST/appcast.xml\n"),
            "http://LOCALHOST/appcast.xml"
        )
    }

    func testRejectsRemoteOrNonLocalhostURLs() {
        XCTAssertNil(FeedURLOverride.validatedURLString("https://example.com/appcast.xml"))
        XCTAssertNil(FeedURLOverride.validatedURLString("http://example.com/appcast.xml"))
        XCTAssertNil(FeedURLOverride.validatedURLString("http://localhost.evil.com/appcast.xml"))
        XCTAssertNil(FeedURLOverride.validatedURLString("https://localhost:8000/appcast.xml"))
        XCTAssertNil(FeedURLOverride.validatedURLString("http://127.0.0.1:8000/appcast.xml"))
        XCTAssertNil(FeedURLOverride.validatedURLString("http://user@localhost:8000/appcast.xml"))
        XCTAssertNil(FeedURLOverride.validatedURLString("http://user:pass@localhost:8000/appcast.xml"))
        XCTAssertNil(FeedURLOverride.validatedURLString("file:///tmp/appcast.xml"))
        XCTAssertNil(FeedURLOverride.validatedURLString(""))
        XCTAssertNil(FeedURLOverride.validatedURLString("   "))
    }

    func testReadsFromUserDefaults() {
        let suiteName = "com.openelsewhere.tests.feedoverride.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertNil(FeedURLOverride.urlString(from: defaults))

        defaults.set("http://localhost:8080/appcast.xml", forKey: FeedURLOverride.defaultsKey)
        XCTAssertEqual(FeedURLOverride.urlString(from: defaults), "http://localhost:8080/appcast.xml")

        defaults.set("https://evil.example/appcast.xml", forKey: FeedURLOverride.defaultsKey)
        XCTAssertNil(FeedURLOverride.urlString(from: defaults))
    }
}
