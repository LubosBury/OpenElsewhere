import AppKit
import ApplicationServices
import Foundation
import os

/// Accessibility (AX) bridge for Safari profiles.
///
/// Safari has no CLI flag or AppleScript API for creating or listing profiles,
/// so discovery and new-window creation read and press Safari's
/// `File › New Window` submenu directly from OpenElsewhere's own process (never
/// via `osascript`/System Events, so macOS attributes Accessibility trust to
/// OpenElsewhere itself).
enum SafariAccessibility {
    private static let logger = Logger(subsystem: "com.openelsewhere.app", category: "SafariAccessibility")

    static let safariBundleID = "com.apple.Safari"
    static let cacheDefaultsKey = "safariProfilesCache"

    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    static var isSafariInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: safariBundleID) != nil
    }

    static var isSafariRunning: Bool {
        runningSafariApplication != nil
    }

    private static var runningSafariApplication: NSRunningApplication? {
        NSRunningApplication
            .runningApplications(withBundleIdentifier: safariBundleID)
            .first { !$0.isTerminated }
    }

    /// True once a running Safari exposes its AX File menu. Used while waiting
    /// for a freshly launched Safari instance to finish building its menu bar.
    static func hasFileMenu() -> Bool {
        switch readNewWindowSubmenu() {
        case .available: return true
        case .unavailable: return false
        }
    }

    /// Discovers Safari profiles via AX when trusted and Safari is running,
    /// caching the result in `UserDefaults` (`safariProfilesCache`) so Settings
    /// can still display profiles while Safari is closed.
    static func discoverProfiles(defaults: UserDefaults = .standard) -> [BrowserProfile] {
        guard isTrusted, isSafariRunning else {
            return cachedProfiles(defaults: defaults)
        }

        switch readNewWindowSubmenu() {
        case .available(let entries):
            let names = SafariProfileParser.extractProfileNames(from: entries.map(\.title))
            if names.isEmpty {
                // Safari's File menu was read cleanly and has no multi-profile
                // submenu — clear any stale cache so Safari behaves as single-profile.
                defaults.removeObject(forKey: cacheDefaultsKey)
                return []
            }
            defaults.set(names, forKey: cacheDefaultsKey)
            return names.map {
                BrowserProfile(browserBundleID: safariBundleID,
                               directoryName: $0,
                               displayName: $0)
            }

        case .unavailable:
            // Transient AX read failure (e.g. Safari still launching); keep cache.
            return cachedProfiles(defaults: defaults)
        }
    }

    static func cachedProfiles(defaults: UserDefaults = .standard) -> [BrowserProfile] {
        guard let names = defaults.stringArray(forKey: cacheDefaultsKey), !names.isEmpty else {
            return []
        }
        return names.map {
            BrowserProfile(browserBundleID: safariBundleID,
                           directoryName: $0,
                           displayName: $0)
        }
    }

    /// Presses the `File › New Window › New <Profile> Window` menu item in Safari.
    /// Returns `true` only if the item was found and `AXUIElementPerformAction`
    /// succeeded.
    static func pressNewWindowMenuItem(forProfile profileName: String) -> Bool {
        guard isTrusted else {
            logger.notice("Safari profile '\(profileName, privacy: .private)' requires Accessibility permission.")
            return false
        }

        guard case .available(let entries) = readNewWindowSubmenu(), !entries.isEmpty else {
            logger.warning("Safari 'File › New Window' profile submenu is unavailable.")
            return false
        }

        let titles = entries.map(\.title)
        guard let index = SafariProfileParser.matchingMenuItemIndex(forProfile: profileName,
                                                                    menuTitles: titles) else {
            let foundTitles = titles.joined(separator: ", ")
            logger.warning("No Safari profile menu item matches '\(profileName, privacy: .private)' (found: \(foundTitles, privacy: .private)).")
            return false
        }

        let target = entries[index]
        let result = AXUIElementPerformAction(target.element, kAXPressAction as CFString)
        if result != .success {
            logger.error("AXPress on Safari menu item '\(target.title, privacy: .private)' failed (AXError \(result.rawValue, privacy: .public)).")
            return false
        }
        return true
    }

    // MARK: - AX traversal

    private struct MenuItemEntry {
        let title: String
        let element: AXUIElement
    }

    private enum SubmenuReadResult {
        /// Safari's File menu was read; `entries` is empty when Safari has only
        /// one profile (no `New Window` submenu).
        case available([MenuItemEntry])
        /// Safari's AX menu bar could not be read.
        case unavailable
    }

    /// Locates Safari's File menu by position (index 2: Apple = 0, Safari = 1,
    /// File = 2 — never by English title) and returns the items of the first
    /// submenu in the top section of File (the `New Window` submenu).
    private static func readNewWindowSubmenu() -> SubmenuReadResult {
        guard let safari = runningSafariApplication else { return .unavailable }
        let axApp = AXUIElementCreateApplication(safari.processIdentifier)

        guard let menuBar: AXUIElement = copyAttribute(axApp, kAXMenuBarAttribute),
              let menuBarItems: [AXUIElement] = copyAttribute(menuBar, kAXChildrenAttribute),
              menuBarItems.count > 2 else {
            return .unavailable
        }

        // Positional lookup: [0] Apple menu, [1] App ("Safari"), [2] File menu.
        let fileBarItem = menuBarItems[2]
        guard let fileChildren: [AXUIElement] = copyAttribute(fileBarItem, kAXChildrenAttribute),
              let fileMenu = fileChildren.first,
              let fileItems: [AXUIElement] = copyAttribute(fileMenu, kAXChildrenAttribute),
              !fileItems.isEmpty else {
            return .unavailable
        }

        // Only inspect items before the first separator in File (New Window /
        // New Private Window / New Tab / Open…). If a single-profile Safari has
        // no New Window submenu, we must not accidentally pick a submenu lower
        // down in File (such as Share or Import).
        for item in fileItems {
            let itemTitle: String = copyAttribute(item, kAXTitleAttribute) ?? ""
            if itemTitle.isEmpty { break }

            guard let subChildren: [AXUIElement] = copyAttribute(item, kAXChildrenAttribute),
                  let subMenu = subChildren.first,
                  let subItems: [AXUIElement] = copyAttribute(subMenu, kAXChildrenAttribute),
                  !subItems.isEmpty else {
                continue
            }

            var entries: [MenuItemEntry] = []
            for subItem in subItems {
                let role: String = copyAttribute(subItem, kAXRoleAttribute) ?? ""
                let title: String = copyAttribute(subItem, kAXTitleAttribute) ?? ""
                if title.isEmpty { break }
                if role == kAXMenuItemRole {
                    entries.append(MenuItemEntry(title: title, element: subItem))
                }
            }
            return .available(entries)
        }

        return .available([])
    }

    private static func copyAttribute<T>(_ element: AXUIElement, _ attribute: String) -> T? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success else { return nil }
        return value as? T
    }
}
