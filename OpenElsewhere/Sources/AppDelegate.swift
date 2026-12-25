import AppKit
import Foundation
import os

/// `NSApplicationDelegate` is itself `@MainActor`-isolated in modern SDKs; the
/// explicit annotation here makes the isolation of our own methods obvious to
/// the reader and lets us call `@MainActor`-isolated `RoutingEngine` members
/// directly. Apple Events registered via `NSAppleEventManager` are delivered
/// on the main run loop, so the contract holds at runtime.
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    private let logger = Logger(subsystem: "com.openelsewhere.app", category: "AppDelegate")

    /// The `kAEGetURL` handler must be installed in `willFinishLaunching`, not
    /// `didFinishLaunching`. When OpenElsewhere is the default browser and is
    /// not already running, macOS launches it *and* delivers the URL event as
    /// part of the same launch. By `didFinishLaunching` the event has already
    /// been dispatched with no handler registered, and it is silently dropped —
    /// so the first link clicked after a reboot goes nowhere.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURL(event:reply:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
        // The default browser is also the default app for HTML files, which
        // arrive as "open documents" rather than GetURL. Without a handler,
        // double-clicking one does nothing at all.
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleOpenDocuments(event:reply:)),
            forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEOpenDocuments)
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure Sparkle starts at launch even when the menu bar panel or
        // Settings window is never opened, so scheduled checks run in the background.
        _ = Updater.shared
    }

    @objc func handleGetURL(event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        // NSAppleEventManager dispatches on the main thread; assert the
        // isolation so the `@MainActor`-isolated RoutingEngine singleton is
        // callable from this @objc entry point without an async hop.
        MainActor.assumeIsolated {
            dispatch(event: event)
        }
    }

    @objc func handleOpenDocuments(event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        MainActor.assumeIsolated {
            let files = IncomingURL.htmlFiles(in: event)
            guard !files.isEmpty else { return }
            let browser = RoutingEngine.shared.defaultBrowserBundleID
            Task { await BrowserLauncher.openFiles(files, inBrowser: browser) }
        }
    }

    private func dispatch(event: NSAppleEventDescriptor) {
        guard let urlString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue else {
            return
        }
        guard let url = IncomingURL.validated(urlString) else {
            logger.warning("Dropping rejected incoming URL: \(urlString, privacy: .private)")
            return
        }

        let senderBundleID = resolveSenderBundleID(from: event)
        let engine = RoutingEngine.shared

        // `BrowserLauncher.open` is async because `NSWorkspace.openApplication`
        // is. The Apple Event handler cannot await, so the work is handed to a
        // main-actor Task; the event returns immediately, which is correct —
        // the sender does not wait on us.
        guard engine.isEnabled else {
            let fallbackBrowser = engine.defaultBrowserBundleID
            Task { await BrowserLauncher.open(url, inBrowser: fallbackBrowser) }
            return
        }

        let destination = engine.destination(forSourceApp: senderBundleID, url: url)
        Task {
            await BrowserLauncher.open(url,
                                       inBrowser: destination.browserBundleID,
                                       profileDirectory: destination.profileDirectoryName)
        }
    }

    private func resolveSenderBundleID(from event: NSAppleEventDescriptor) -> String {
        // Primary: extract sender PID from the Apple Event.
        if let senderPIDDesc = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr)) {
            let pid = senderPIDDesc.int32Value
            if pid > 0, let app = NSRunningApplication(processIdentifier: pid_t(pid)),
               let bundleID = app.bundleIdentifier {
                return bundleID
            }
        }

        // Fallback: frontmost application.
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           let bundleID = frontmost.bundleIdentifier {
            return bundleID
        }

        return "unknown"
    }
}
