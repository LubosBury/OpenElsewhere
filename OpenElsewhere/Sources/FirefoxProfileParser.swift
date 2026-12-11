import Foundation

/// Pure parser for Firefox's `profiles.ini` file.
///
/// Kept free of AppKit so the unhosted `OpenElsewhereTests` target can test it
/// directly.
///
/// Note on Firefox 138+ profile manager: Firefox's newer toolbar-based
/// "Profiles" UI stores selectable profiles in SQLite databases under
/// `~/Library/Application Support/Firefox/Profile Groups/<storeID>.sqlite`
/// rather than adding `[ProfileN]` entries to `profiles.ini`. Only profiles
/// registered in `profiles.ini` (classic profiles and those managed via
/// `about:profiles` or `--ProfileManager`) are discovered here.
enum FirefoxProfileParser {

    struct Entry: Equatable, Hashable {
        /// Absolute filesystem path to the profile directory (passed to `--profile`).
        let path: String
        /// Human-readable profile name from `Name=`, falling back to the
        /// directory's last path component when `Name=` is absent or empty.
        let displayName: String
    }

    /// Parses the contents of `profiles.ini`, resolving `IsRelative=1` entries
    /// against `supportDirectory` (typically `~/Library/Application Support/Firefox`).
    static func parse(_ contents: String, supportDirectory: URL) -> [Entry] {
        var result: [Entry] = []
        var inProfileSection = false
        var currentName: String?
        var currentPath: String?
        var currentIsRelative: Bool?

        func flushCurrent() {
            guard inProfileSection,
                  let rawPath = currentPath?.trimmingCharacters(in: .whitespaces),
                  !rawPath.isEmpty else {
                return
            }

            let resolvedPath = resolvePath(rawPath,
                                           isRelative: currentIsRelative,
                                           supportDirectory: supportDirectory)
            let trimmedName = currentName?.trimmingCharacters(in: .whitespaces)
            let displayName: String
            if let trimmedName, !trimmedName.isEmpty {
                displayName = trimmedName
            } else {
                displayName = URL(fileURLWithPath: resolvedPath).lastPathComponent
            }

            result.append(Entry(path: resolvedPath, displayName: displayName))
        }

        for rawLine in contents.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") || line.hasPrefix("#") {
                continue
            }

            if line.hasPrefix("[") && line.hasSuffix("]") {
                flushCurrent()
                inProfileSection = line.hasPrefix("[Profile")
                currentName = nil
                currentPath = nil
                currentIsRelative = nil
                continue
            }

            guard inProfileSection, let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)

            switch key {
            case "Name":
                currentName = value
            case "Path":
                currentPath = value
            case "IsRelative":
                currentIsRelative = (value == "1")
            default:
                break
            }
        }

        flushCurrent()

        return result.sorted {
            $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    /// Migrates a previously stored Firefox `profileDirectoryName`.
    /// Older builds stored the raw `Path` value from `profiles.ini` (such as
    /// `Profiles/abcd.default-release`). Relative values are resolved against
    /// `supportDirectory`; already-absolute paths and `nil`/empty values pass
    /// through unchanged.
    static func resolveStoredProfilePath(_ storedPath: String?,
                                         supportDirectory: URL) -> String? {
        guard let storedPath, !storedPath.isEmpty else { return storedPath }
        if storedPath.hasPrefix("/") { return storedPath }
        return supportDirectory.appendingPathComponent(storedPath).standardizedFileURL.path
    }

    private static func resolvePath(_ rawPath: String,
                                    isRelative: Bool?,
                                    supportDirectory: URL) -> String {
        let treatAsAbsolute = (isRelative == false) || rawPath.hasPrefix("/")
        if treatAsAbsolute {
            return URL(fileURLWithPath: rawPath).standardizedFileURL.path
        }
        return supportDirectory.appendingPathComponent(rawPath).standardizedFileURL.path
    }
}
