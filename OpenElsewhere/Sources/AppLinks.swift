import Foundation

/// Outbound URLs and the version string shown in the About tab.
enum AppLinks {
    static let repository = URL(string: "https://github.com/LubosBury/OpenElsewhere")!
    static let releaseNotes = URL(string: "https://github.com/LubosBury/OpenElsewhere/releases")!
    static let privacy = URL(string: "https://github.com/LubosBury/OpenElsewhere/blob/main/PRIVACY.md")!
    static let support = URL(string: "https://github.com/LubosBury/OpenElsewhere/issues")!
    static let sponsor = URL(string: "https://github.com/sponsors/LubosBury")!

    static var versionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "OpenElsewhere \(short) (\(build))"
    }
}
