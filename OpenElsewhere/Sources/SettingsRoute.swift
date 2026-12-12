import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, rules, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .rules: "Rules"
        case .about: "About"
        }
    }
}

/// One-shot navigation intents handed to the Settings window from outside it.
///
/// Menu bar "New Rule…" and onboarding's last step open Settings *on the Rules
/// tab* with the `+ Add app` picker open, while menu bar "Settings…" opens on
/// General. `openWindow` cannot carry that, and the window may not be mounted
/// when the request is made, so the intent is parked here and consumed by
/// `SettingsView` whenever it appears or updates.
@MainActor
final class SettingsRoute: ObservableObject {
    static let shared = SettingsRoute()

    @Published var requestedTab: SettingsTab?
    @Published var wantsNewRule = false

    private init() {}

    func requestNewRule() {
        requestedTab = .rules
        wantsNewRule = true
    }
}
