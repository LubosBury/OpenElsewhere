import AppKit
import Combine
import Foundation
import Sparkle

/// Owns the single `SPUStandardUpdaterController` and bridges its KVO state
/// and actions to SwiftUI views.
///
/// OpenElsewhere is an `LSUIElement` menu-bar agent with no Dock icon, so
/// Sparkle's update UI can otherwise open behind active apps. Adopting gentle
/// scheduled update reminders lets us bring the app forward only at the moment
/// Sparkle is about to present an update window or alert.
@MainActor
final class Updater: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    static let shared = Updater()

    private var controller: SPUStandardUpdaterController!
    private var cancellables: Set<AnyCancellable> = []

    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var allowsAutomaticUpdates = true

    @Published var automaticallyChecksForUpdates = true {
        didSet {
            guard controller != nil,
                  controller.updater.automaticallyChecksForUpdates != automaticallyChecksForUpdates else {
                return
            }
            controller.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }

    @Published var automaticallyDownloadsUpdates = false {
        didSet {
            guard controller != nil,
                  controller.updater.automaticallyDownloadsUpdates != automaticallyDownloadsUpdates else {
                return
            }
            controller.updater.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates
        }
    }

    private override init() {
        super.init()
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: self
        )
        self.controller = controller

        let updater = controller.updater
        self.canCheckForUpdates = updater.canCheckForUpdates
        self.allowsAutomaticUpdates = updater.allowsAutomaticUpdates
        self.automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
        self.automaticallyDownloadsUpdates = updater.automaticallyDownloadsUpdates

        updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                self?.canCheckForUpdates = value
            }
            .store(in: &cancellables)

        updater.publisher(for: \.allowsAutomaticUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                self?.allowsAutomaticUpdates = value
            }
            .store(in: &cancellables)

        updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                guard let self, self.automaticallyChecksForUpdates != value else { return }
                self.automaticallyChecksForUpdates = value
            }
            .store(in: &cancellables)

        updater.publisher(for: \.automaticallyDownloadsUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                guard let self, self.automaticallyDownloadsUpdates != value else { return }
                self.automaticallyDownloadsUpdates = value
            }
            .store(in: &cancellables)
    }

    func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    // MARK: - SPUUpdaterDelegate

    func feedURLString(for updater: SPUUpdater) -> String? {
        FeedURLOverride.urlString(from: .standard)
    }

    // MARK: - SPUStandardUserDriverDelegate

    nonisolated var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        true
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        guard handleShowingUpdate else { return }
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    nonisolated func standardUserDriverWillShowModalAlert() {
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
