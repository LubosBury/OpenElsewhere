import AppKit
import Foundation

/// Validation helpers for routing targets and profile identifiers read from
/// `UserDefaults`.
///
/// Any unsandboxed local process can write to `com.openelsewhere.app`'s
/// preferences plist. Validating at the moment of routing (and surfacing
/// issues in Settings) ensures a tampered preference can neither redirect web
/// links to an arbitrary non-browser app nor inject command-line flags or
/// out-of-tree paths into Chromium/Firefox launches.
enum RoutingValidation {

    /// Safe fallback browser used whenever a stored target bundle ID is not a
    /// registered `https` handler or points back to OpenElsewhere itself.
    static let fallbackBrowserBundleID = "com.apple.Safari"

    /// OpenElsewhere's own bundle ID — never allowed as a target (would loop).
    static let ownBundleID = "com.openelsewhere.app"

    /// Which browser to try next after those in `failed` couldn't open a link
    /// (damaged, being updated…): the user's default browser, then Safari,
    /// then `nil` to give up.
    ///
    /// Never the system default handler. That is normally OpenElsewhere, so
    /// the link would be routed again with OpenElsewhere as its source app.
    /// Per-app rules no longer match then, but the default browser and
    /// any-app site rules do: if one of those is what failed, the link would
    /// go back to the same broken browser without end.
    static func retryBundleID(afterFailureOf failed: [String], defaultBrowserBundleID: String) -> String? {
        let failed = Set(failed.map { $0.lowercased() })
        return [defaultBrowserBundleID, fallbackBrowserBundleID]
            .first { !failed.contains($0.lowercased()) }
    }

    enum ProfileFamily {
        case chromium
        case firefox
        case safari
        case unknown
    }

    enum DestinationIssue: Equatable {
        case targetNotABrowser
        case profileNotFound

        var warningMessage: String {
            switch self {
            case .targetNotABrowser:
                return "Target app is not a browser — links will open in Safari instead."
            case .profileNotFound:
                return "Profile not found — links will open in the browser's default profile."
            }
        }
    }

    /// Returns `true` when `bundleID` resolves to an application registered as
    /// an `https` handler in LaunchServices, excluding OpenElsewhere itself.
    static func isValidTargetBrowser(
        bundleID: String,
        ownBundleID: String? = Bundle.main.bundleIdentifier,
        httpsHandlerURLs: () -> [URL] = defaultHTTPSHandlerURLs,
        appURLForBundleID: (String) -> URL? = defaultAppURL(forBundleID:)
    ) -> Bool {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let lowered = trimmed.lowercased()
        if lowered == Self.ownBundleID { return false }
        if let ownBundleID, !ownBundleID.isEmpty, lowered == ownBundleID.lowercased() {
            return false
        }

        guard let targetURL = appURLForBundleID(trimmed) else { return false }
        let standardizedTarget = targetURL.standardizedFileURL
        let resolvedTarget = standardizedTarget.resolvingSymlinksInPath()

        return httpsHandlerURLs().contains { handlerURL in
            let standardizedHandler = handlerURL.standardizedFileURL
            return standardizedHandler == standardizedTarget
                || standardizedHandler.resolvingSymlinksInPath() == resolvedTarget
        }
    }

    /// Validates a Chromium `--profile-directory` name.
    ///
    /// Allows only `^[A-Za-z0-9 _.-]{1,64}$`, not starting with `-` or `.`,
    /// no `/`, and not whitespace-only.
    static func validatedChromiumProfileDirectory(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw.count <= 64 else { return nil }
        guard !raw.hasPrefix("-"), !raw.hasPrefix(".") else { return nil }
        guard !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }

        let allAllowed = raw.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x30...0x39, // 0-9
                 0x41...0x5A, // A-Z
                 0x61...0x7A, // a-z
                 0x20,        // space
                 0x5F,        // _
                 0x2E,        // .
                 0x2D:        // -
                return true
            default:
                return false
            }
        }
        return allAllowed ? raw : nil
    }

    /// Validates a Firefox `--profile` path.
    ///
    /// Resolves `..` segments and symlinks on both the candidate and
    /// `<supportDirectory>/Profiles`, requiring the resolved path to stay
    /// strictly inside `<supportDirectory>/Profiles/`.
    static func validatedFirefoxProfilePath(
        _ raw: String?,
        supportDirectory: URL
    ) -> String? {
        guard let raw, !raw.isEmpty, raw.hasPrefix("/"), !raw.contains("\0") else {
            return nil
        }

        let profilesRoot = canonicalURL(for: supportDirectory.appendingPathComponent("Profiles"))
        let candidate = canonicalURL(for: URL(fileURLWithPath: raw))

        let rootPath = profilesRoot.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let candidatePath = candidate.path

        guard candidatePath.hasPrefix(rootPrefix),
              candidatePath.count > rootPrefix.count else {
            return nil
        }
        return candidatePath
    }

    /// Resolves `..` segments and symlinks even when trailing path components
    /// do not exist yet on disk (`URL.resolvingSymlinksInPath()` leaves
    /// intermediate symlinks unresolved if the full path does not exist).
    private static func canonicalURL(for url: URL) -> URL {
        var current = url.standardizedFileURL
        var trailing: [String] = []
        let fm = FileManager.default

        while current.path != "/" {
            if (try? fm.attributesOfItem(atPath: current.path)) != nil {
                break
            }
            trailing.append(current.lastPathComponent)
            current.deleteLastPathComponent()
        }

        if fm.fileExists(atPath: current.path) {
            current = current.resolvingSymlinksInPath().standardizedFileURL
        } else if let dest = try? fm.destinationOfSymbolicLink(atPath: current.path) {
            let targetURL = dest.hasPrefix("/")
                ? URL(fileURLWithPath: dest)
                : current.deletingLastPathComponent().appendingPathComponent(dest)
            current = targetURL.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL
        } else {
            current = current.resolvingSymlinksInPath().standardizedFileURL
        }

        for component in trailing.reversed() {
            current.appendPathComponent(component)
        }
        return current.standardizedFileURL
    }

    /// Checks a stored `(browserBundleID, profileDirectoryName)` pair for
    /// Settings warnings without mutating or deleting the stored preference.
    static func validateDestination(
        browserBundleID: String,
        profileDirectoryName: String?,
        profileFamily: ProfileFamily,
        firefoxSupportDirectory: URL,
        isTargetBrowserValid: Bool,
        knownProfileDirectories: Set<String>? = nil
    ) -> DestinationIssue? {
        guard isTargetBrowserValid else {
            return .targetNotABrowser
        }

        guard let profile = profileDirectoryName, !profile.isEmpty else {
            return nil
        }

        switch profileFamily {
        case .chromium:
            guard validatedChromiumProfileDirectory(profile) != nil else {
                return .profileNotFound
            }
            if let known = knownProfileDirectories, !known.contains(profile) {
                return .profileNotFound
            }
            return nil

        case .firefox:
            guard let resolved = validatedFirefoxProfilePath(profile,
                                                             supportDirectory: firefoxSupportDirectory) else {
                return .profileNotFound
            }
            if let known = knownProfileDirectories {
                let canonicalKnown = Set(known.compactMap {
                    validatedFirefoxProfilePath($0, supportDirectory: firefoxSupportDirectory)
                })
                if !known.contains(profile) && !canonicalKnown.contains(resolved) {
                    return .profileNotFound
                }
            }
            return nil

        case .safari:
            // Safari profile names are matched against menu items, never interpolated.
            // Only flag a missing profile when Safari profiles have actually been discovered.
            if let known = knownProfileDirectories, !known.isEmpty, !known.contains(profile) {
                return .profileNotFound
            }
            return nil

        case .unknown:
            return .profileNotFound
        }
    }

    private static func defaultHTTPSHandlerURLs() -> [URL] {
        guard let url = URL(string: "https://example.com") else { return [] }
        return NSWorkspace.shared.urlsForApplications(toOpen: url)
    }

    private static func defaultAppURL(forBundleID bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }
}
