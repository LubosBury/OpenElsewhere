import Foundation
import XCTest

final class RoutingValidationTests: XCTestCase {

    // MARK: - Chromium profile directory

    func testChromiumProfileAcceptsValidDirectoryNames() {
        XCTAssertEqual(RoutingValidation.validatedChromiumProfileDirectory("Default"), "Default")
        XCTAssertEqual(RoutingValidation.validatedChromiumProfileDirectory("Profile 1"), "Profile 1")
        XCTAssertEqual(RoutingValidation.validatedChromiumProfileDirectory("Work"), "Work")
        XCTAssertEqual(RoutingValidation.validatedChromiumProfileDirectory("User_1.2-beta"), "User_1.2-beta")
        let maxLen = String(repeating: "a", count: 64)
        XCTAssertEqual(RoutingValidation.validatedChromiumProfileDirectory(maxLen), maxLen)
    }

    func testChromiumProfileRejectsInvalidDirectoryNames() {
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory(nil))
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory(""))
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory("   "))
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory("--foo"))
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory("-p"))
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory("."))
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory(".."))
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory("../x"))
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory(".hidden"))
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory("a/b"))
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory("a\\b"))
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory("Profile\n1"))
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory("Profile;id"))
        XCTAssertNil(RoutingValidation.validatedChromiumProfileDirectory(String(repeating: "a", count: 65)))
    }

    // MARK: - Firefox profile path

    func testFirefoxProfileAcceptsPathInsideProfilesFolder() {
        let supportDir = URL(fileURLWithPath: "/Users/alice/Library/Application Support/Firefox")
        let valid = "/Users/alice/Library/Application Support/Firefox/Profiles/abcd.default-release"
        XCTAssertEqual(
            RoutingValidation.validatedFirefoxProfilePath(valid, supportDirectory: supportDir),
            valid
        )
    }

    func testFirefoxProfileRejectsTraversalRelativeAndOutsidePaths() {
        let supportDir = URL(fileURLWithPath: "/Users/alice/Library/Application Support/Firefox")
        let root = supportDir.appendingPathComponent("Profiles").path

        XCTAssertNil(RoutingValidation.validatedFirefoxProfilePath(nil, supportDirectory: supportDir))
        XCTAssertNil(RoutingValidation.validatedFirefoxProfilePath("", supportDirectory: supportDir))
        XCTAssertNil(RoutingValidation.validatedFirefoxProfilePath("--foo", supportDirectory: supportDir))
        XCTAssertNil(RoutingValidation.validatedFirefoxProfilePath("Profiles/abcd.work", supportDirectory: supportDir))
        XCTAssertNil(RoutingValidation.validatedFirefoxProfilePath("../x", supportDirectory: supportDir))
        XCTAssertNil(RoutingValidation.validatedFirefoxProfilePath(root, supportDirectory: supportDir))
        XCTAssertNil(RoutingValidation.validatedFirefoxProfilePath("\(root)/..", supportDirectory: supportDir))
        XCTAssertNil(RoutingValidation.validatedFirefoxProfilePath("\(root)/../profiles.ini", supportDirectory: supportDir))
        XCTAssertNil(RoutingValidation.validatedFirefoxProfilePath("\(root)/sub/../../outside", supportDirectory: supportDir))
        XCTAssertNil(RoutingValidation.validatedFirefoxProfilePath("\(root)Evil/abcd.work", supportDirectory: supportDir))
        XCTAssertNil(RoutingValidation.validatedFirefoxProfilePath("/tmp/evil-profile", supportDirectory: supportDir))
    }

    func testFirefoxProfileRejectsSymlinkEscapingProfilesFolder() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("oe-ff-test-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempRoot) }

        let supportDir = tempRoot.appendingPathComponent("Firefox")
        let profilesDir = supportDir.appendingPathComponent("Profiles")
        let realProfile = profilesDir.appendingPathComponent("abcd.work")
        let outsideDir = tempRoot.appendingPathComponent("outside")

        try fm.createDirectory(at: realProfile, withIntermediateDirectories: true)
        try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)

        let escapeSymlink = profilesDir.appendingPathComponent("escape")
        try fm.createSymbolicLink(at: escapeSymlink, withDestinationURL: outsideDir)

        // Real profile inside Profiles/ is accepted.
        let validatedReal = RoutingValidation.validatedFirefoxProfilePath(
            realProfile.path,
            supportDirectory: supportDir
        )
        XCTAssertEqual(
            validatedReal,
            realProfile.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL.path
        )

        // Symlink inside Profiles/ pointing outside is rejected.
        XCTAssertNil(
            RoutingValidation.validatedFirefoxProfilePath(escapeSymlink.path, supportDirectory: supportDir)
        )
        XCTAssertNil(
            RoutingValidation.validatedFirefoxProfilePath(
                escapeSymlink.appendingPathComponent("nested").path,
                supportDirectory: supportDir
            )
        )
    }

    // MARK: - Target app validation

    func testTargetBrowserAcceptsRegisteredHTTPSHandlerAndRejectsOthers() {
        let safariURL = URL(fileURLWithPath: "/Applications/Safari.app")
        let chromeURL = URL(fileURLWithPath: "/Applications/Google Chrome.app")
        let textEditURL = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        let ownURL = URL(fileURLWithPath: "/Applications/OpenElsewhere.app")

        let handlers = [safariURL, chromeURL, ownURL]
        let lookup: [String: URL] = [
            "com.apple.Safari": safariURL,
            "com.google.Chrome": chromeURL,
            "com.apple.TextEdit": textEditURL,
            "com.openelsewhere.app": ownURL
        ]

        func check(_ bundleID: String) -> Bool {
            RoutingValidation.isValidTargetBrowser(
                bundleID: bundleID,
                ownBundleID: "com.openelsewhere.app",
                httpsHandlerURLs: { handlers },
                appURLForBundleID: { lookup[$0] }
            )
        }

        XCTAssertTrue(check("com.apple.Safari"))
        XCTAssertTrue(check("com.google.Chrome"))
        XCTAssertFalse(check("com.apple.TextEdit"))
        XCTAssertFalse(check("com.openelsewhere.app"))
        XCTAssertFalse(check("COM.OPENELSEWHERE.APP"))
        XCTAssertFalse(check("com.nonexistent.browser"))
        XCTAssertFalse(check(""))
    }

    // MARK: - Combined destination validation (for Settings warnings)

    func testValidateDestinationReportsIssuesWithoutDeletingRules() {
        let supportDir = URL(fileURLWithPath: "/Users/alice/Library/Application Support/Firefox")

        // Non-browser target
        XCTAssertEqual(
            RoutingValidation.validateDestination(
                browserBundleID: "com.apple.TextEdit",
                profileDirectoryName: nil,
                profileFamily: .unknown,
                firefoxSupportDirectory: supportDir,
                isTargetBrowserValid: false
            ),
            .targetNotABrowser
        )

        // Valid browser, invalid Chromium profile string
        XCTAssertEqual(
            RoutingValidation.validateDestination(
                browserBundleID: "com.google.Chrome",
                profileDirectoryName: "--evil",
                profileFamily: .chromium,
                firefoxSupportDirectory: supportDir,
                isTargetBrowserValid: true,
                knownProfileDirectories: ["Default", "Profile 1"]
            ),
            .profileNotFound
        )

        // Valid browser, Chromium profile missing from discovered set
        XCTAssertEqual(
            RoutingValidation.validateDestination(
                browserBundleID: "com.google.Chrome",
                profileDirectoryName: "Profile 9",
                profileFamily: .chromium,
                firefoxSupportDirectory: supportDir,
                isTargetBrowserValid: true,
                knownProfileDirectories: ["Default", "Profile 1"]
            ),
            .profileNotFound
        )

        // Valid browser and Chromium profile
        XCTAssertNil(
            RoutingValidation.validateDestination(
                browserBundleID: "com.google.Chrome",
                profileDirectoryName: "Profile 1",
                profileFamily: .chromium,
                firefoxSupportDirectory: supportDir,
                isTargetBrowserValid: true,
                knownProfileDirectories: ["Default", "Profile 1"]
            )
        )

        // Valid browser, Firefox profile outside Profiles/
        XCTAssertEqual(
            RoutingValidation.validateDestination(
                browserBundleID: "org.mozilla.firefox",
                profileDirectoryName: "/tmp/evil",
                profileFamily: .firefox,
                firefoxSupportDirectory: supportDir,
                isTargetBrowserValid: true
            ),
            .profileNotFound
        )

        // Safari with empty known profiles (Accessibility not yet granted) does not false-warn
        XCTAssertNil(
            RoutingValidation.validateDestination(
                browserBundleID: "com.apple.Safari",
                profileDirectoryName: "Work",
                profileFamily: .safari,
                firefoxSupportDirectory: supportDir,
                isTargetBrowserValid: true,
                knownProfileDirectories: []
            )
        )

        // Safari with discovered profiles flags missing profile
        XCTAssertEqual(
            RoutingValidation.validateDestination(
                browserBundleID: "com.apple.Safari",
                profileDirectoryName: "Deleted",
                profileFamily: .safari,
                firefoxSupportDirectory: supportDir,
                isTargetBrowserValid: true,
                knownProfileDirectories: ["Personal", "Work"]
            ),
            .profileNotFound
        )
    }

    private func retry(_ failed: [String], default browser: String) -> String? {
        RoutingValidation.retryBundleID(afterFailureOf: failed, defaultBrowserBundleID: browser)
    }

    func testRetryAfterRuleTargetFailedUsesDefaultBrowserThenSafari() {
        let chrome = "com.google.Chrome", firefox = "org.mozilla.firefox", safari = "com.apple.Safari"
        XCTAssertEqual(retry([chrome], default: firefox), firefox)
        XCTAssertEqual(retry([chrome, firefox], default: firefox), safari)
        XCTAssertNil(retry([chrome, firefox, safari], default: firefox))
    }

    func testRetryAfterDefaultBrowserFailedUsesSafariOnceThenStops() {
        let chrome = "com.google.Chrome", safari = "com.apple.Safari"
        XCTAssertEqual(retry([chrome], default: chrome), safari)
        XCTAssertEqual(retry(["com.google.chrome"], default: chrome), safari)
        XCTAssertNil(retry([chrome, safari], default: chrome))
        XCTAssertNil(retry([safari], default: safari))
    }
}
