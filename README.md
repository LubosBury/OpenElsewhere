# OpenElsewhere

> Route links from specific macOS apps to the browser (and profile) you actually want to use them in.

<a href="https://github.com/sponsors/LubosBury"><img src="https://img.shields.io/badge/Sponsor-GitHub-ea4aaa?style=for-the-badge&logo=githubsponsors&logoColor=white" alt="Sponsor on GitHub"></a>

macOS lets you pick exactly **one** default browser. OpenElsewhere sits between that choice and the apps that open links, so you can say:

- "Links from Slack → open in **Safari · Work**"
- "Links from Mail → open in **Chrome · Personal**"
- "Links to `drive.google.com` → open in **Firefox · Work**"
- "Everything else → open in **Safari**"

It's a small menu-bar utility written in Swift + SwiftUI. No accounts, no background services, no telemetry — it just quietly forwards URLs to the right browser.

---

## Why this exists

I use Safari for personal browsing and separate profiles or browsers for work. I wanted links from Slack or specific sites to open in the right browser and profile without changing my system default — something simple, free, open-source, and native to the current macOS design language. So: OpenElsewhere.

---

## Features

- 🧭 **Per-app routing cards** — each app gets one card with its default browser ("all other links") plus any number of site-specific exceptions (for example, links from Claude to `jira.com` open in **Chrome · Work**, `github.com` in **Arc**, and all other links in **Chrome · Personal**).
- 🌐 **Site rules** — send links to a site (like `drive.google.com` or `jira.com*`, matching that host and all subdomains) to a chosen browser, for one app or any app. Site rules win over an app's other links, and any-app site rules apply when the app has none for that site.
- 🪟 **Opens in your existing browser window** — new links appear as tabs, not new windows, even for Arc and Dia (which normally route external links through a detached popup).
- 🪪 **Native browser-profile routing** — works out of the box for **Safari**, **Chromium-family browsers** (Chrome, Brave, Edge, Vivaldi, Opera, Arc, Dia), and **Firefox** — no helper scripts needed.
- 📎 **Menu bar + settings window** — no dock icon, quick toggle, full rule editor.
- 🎨 **Native look** — Liquid Glass design, adapts to light/dark mode with blue accents.
- 🔄 **Automatic in-place updates** — powered by Sparkle 2 with EdDSA signature verification; no manual DMG re-downloading.
- 🔒 **Private by default** — your rules live in `UserDefaults` on your Mac. OpenElsewhere contacts GitHub once a day to check for updates. No personal data is sent, and you can turn this off in Settings › About. No analytics, no telemetry.

---

## How it works

1. OpenElsewhere registers itself as the macOS default handler for `http` / `https` in its `Info.plist` (`CFBundleURLTypes` + `CFBundleDocumentTypes` with `public.html`, `public.url`).
2. When any app opens a URL, macOS delivers it to OpenElsewhere as an Apple Event (`kAEGetURL`).
3. The event carries the **sender's PID** in `keySenderPIDAttr`. We resolve that PID to a bundle identifier via `NSRunningApplication`.
4. That bundle ID **and the link's site** are matched against your rules, most specific first (app + site → site → app → default), and the URL is forwarded to the target browser using the best launch strategy for that browser:

| Browser family | Launch strategy | Why |
|---|---|---|
| **Chrome / Brave / Edge / Vivaldi / Opera** | `NSWorkspace.openApplication` with `--profile-directory=<dir>` | Chromium binaries implement an IPC singleton — a second invocation forwards its arguments to the existing instance so profile switching works whether the browser is running or closed. |
| **Arc / Dia** | AppleScript: `tell front window to make new tab` | Strictly single-instance. AppleScript bypasses Arc's "Little Arc" popup and reuses your existing window. |
| **Firefox family** | `NSWorkspace.openApplication` with `--profile <absolutePath> --new-tab <url>` | Uses the resolved absolute path from `profiles.ini` so Firefox opens the target profile directly without showing the profile manager dialog. |
| **Safari (with profile)** | AppleScript tab reuse + Accessibility UI scripting of `File › New Window › New <Profile> Window` | Safari has no CLI flag or AppleScript API for profiles. If a window of that profile (`"<Profile> — "` or `"<Profile>"`) is already open, OpenElsewhere adds a tab to it via AppleScript (no Accessibility needed); otherwise it presses the profile's `New Window` menu item via Accessibility and loads the URL in the new window. |
| **Safari (default) / unknown** | LaunchServices (`NSWorkspace.open`) | Reuses the default window cleanly with no extra permissions required. |
| **Any failure** | Falls back to LaunchServices (`NSWorkspace.open`) | Links always open — worst case in the browser's default profile. |

---

## Install

OpenElsewhere is distributed as a Developer ID-signed, notarized DMG. No Gatekeeper workaround is needed.

### Option A — Direct DMG from GitHub Releases

1. Download the latest [`OpenElsewhere.dmg`](https://github.com/LubosBury/OpenElsewhere/releases/latest/download/OpenElsewhere.dmg) (or pick a specific version from [Releases](https://github.com/LubosBury/OpenElsewhere/releases)).
2. Open the DMG and drag `OpenElsewhere.app` into `/Applications`.

> **Upgrading from an older sandboxed copy?** Drag the old `OpenElsewhere.app` from `/Applications` to the Trash before installing the DMG — your saved rules and default browser migrate automatically on first launch.

### Option B — Homebrew

```bash
brew tap lubosbury/openelsewhere https://github.com/LubosBury/OpenElsewhere
brew install --cask lubosbury/openelsewhere/openelsewhere
```

The cask lives in this repository (`Casks/openelsewhere.rb`), so the tap needs the explicit URL. Homebrew 6 only loads casks from third-party taps you trust; installing by the full name (`lubosbury/openelsewhere/openelsewhere`) trusts just this cask.

Homebrew also handles upgrades (`brew upgrade --cask openelsewhere`). No `--no-quarantine` flag is needed — the app is notarized.

### Option C — Build from source

**Requirements**

- macOS 26 (Tahoe) or later
- Xcode 26.x
- [`xcodegen`](https://github.com/yonaskolb/XcodeGen) and [`create-dmg`](https://github.com/create-dmg/create-dmg) (`brew install xcodegen create-dmg`)

```bash
git clone https://github.com/LubosBury/OpenElsewhere.git
cd OpenElsewhere
xcodegen generate            # regenerates OpenElsewhere.xcodeproj from project.yml
open OpenElsewhere.xcodeproj
```

Then in Xcode: **Product → Archive** (for a release build) or **⌘R** to run the debug build.

---

## Usage

1. Launch **OpenElsewhere**. A compass icon appears in the menu bar.
2. Click the icon → **Settings…** (`⌘,`) to open the **General** tab, or **New Rule…** (`⌘N`) to jump straight to the **Rules** tab with the app picker open.
3. Click **Make it Default** to register OpenElsewhere as your default link handler. Your old default browser is remembered by macOS and can be restored any time in **System Settings → Desktop & Dock → Default web browser**.
4. Pick a **Default Browser** — the fallback when no rule matches (usually Safari).
5. In the **Rules** tab, click **+ Add app** to create a card for an app (or pick **Any app** for cross-app site rules):
   - Use **all other links open in** to choose the app's default browser/profile (or set it back to **Default browser** if you only want site exceptions for that app).
   - Click **+ Add sites** inside any card to add site-specific exceptions (for example, inside **Claude**: `jira.com` → **Chrome · Work**, `github.com` → **Arc**, all other links → **Chrome · Personal**). You can type bare hosts, paste full URLs, include wildcards like `*.jira.com` or `jira.com*`, or paste several sites separated by commas.
6. Optionally pick a **profile** from the combined destination menu (shown for Safari, Chromium browsers, and Firefox when 2+ profiles exist).

### Automatic updates

OpenElsewhere contacts GitHub once a day to check for updates. No personal data is sent. You can check manually at any time via **Check for Updates…** in the menu bar or **Settings › About**, and you can toggle **Automatically check for updates** or **Automatically download and install** in **Settings › About**.

### Permissions

- **Automation** (Arc, Dia, and Safari profile tabs): the first time a link routes into Arc, Dia, or a Safari profile, macOS asks whether OpenElsewhere may control that browser. Click **OK** so links open in the right tab or profile window.
- **Accessibility** (Safari profiles only): Safari does not expose profiles over CLI or AppleScript. OpenElsewhere uses Accessibility to discover your Safari profiles and open new profile windows from `File › New Window` (reusing an already-open profile window only needs Automation). When Safari is installed and Accessibility hasn't been granted yet, Settings shows an optional dismissible prompt at the top and a **Safari profiles: allow Accessibility** entry right under Safari in the destination picker — once granted, if Safari isn't running yet, the picker notes **Open Safari once to load its profiles**. If you don't grant Accessibility (or later revoke it), OpenElsewhere still reuses any already-open window for that Safari profile via Automation; otherwise links fall back to Safari's default profile and Settings shows a one-click prompt to re-enable it.

---

## Known limitations

- **Safari profile discovery requires Safari to be running at least once with Accessibility enabled.** OpenElsewhere caches discovered Safari profiles in `UserDefaults` (`safariProfilesCache`) so Settings can still show them while Safari is closed, and refreshes them whenever Settings opens while Safari is running.
- **Firefox 138+ toolbar profile manager (`Profile Groups`):** Firefox's newer UI profile switcher stores selectable profiles in SQLite under `~/Library/Application Support/Firefox/Profile Groups/<storeID>.sqlite` rather than `profiles.ini`. OpenElsewhere currently discovers profiles listed in `profiles.ini` (classic profiles and those managed via `about:profiles` or `firefox --ProfileManager`).
- **Profile switching on already-running Arc is not supported.** Arc is strictly single-instance and ignores command-line arguments on subsequent invocations. The URL goes to whichever Arc space is currently active.
- **Some apps open URLs via helper processes.** When that happens the sender PID resolves to the helper rather than the parent app. The fallback is to use `NSWorkspace.shared.frontmostApplication`, which is correct for most user-initiated clicks.
- **Links clicked inside a browser stay in that browser.** macOS only hands OpenElsewhere links opened from other apps, so a Drive link clicked in Gmail-in-Safari never reaches it.
- **macOS 26 (Tahoe) or later** — a deliberate choice. The interface is designed around Liquid Glass, which has no back-deployment.

---

## Project layout

```
OpenElsewhere/
├── project.yml                         # XcodeGen spec — source of truth
├── OpenElsewhere.xcodeproj/            # Generated; safe to regenerate any time
├── OpenElsewhereTests/                 # Unit tests (not hosted)
├── scripts/
│   ├── build-dmg.sh                    # Build, sign, notarize, and staple a DMG
│   └── release.sh                      # Preflight, build DMG, update appcast, tag, and release
└── OpenElsewhere/
    ├── Sources/
    │   ├── OpenElsewhereApp.swift      # @main + MenuBarExtra + Settings/Onboarding windows
    │   ├── AppDelegate.swift           # Apple Event → sender PID → route
    │   ├── Updater.swift               # Sparkle 2 controller + gentle reminders delegate
    │   ├── FeedURLOverride.swift       # Localhost-only appcast override for release testing
    │   ├── RoutingEngine.swift         # Rules, Firefox path migration, routing entry point
    │   ├── RuleGroups.swift            # Pure grouping view: flat rules → app cards + Any app
    │   ├── RuleResolver.swift          # Precedence: app + site → site → app
    │   ├── RuleStore.swift             # Two-key rule storage (older builds stay safe)
    │   ├── SandboxMigration.swift      # One-time import from legacy sandboxed container
    │   ├── SiteHost.swift              # Normalize sites, match link hosts
    │   ├── SiteListPopover.swift       # Sites chip + editor popover
    │   ├── BrowserLauncher.swift       # Per-browser launch strategies (incl. Safari profiles)
    │   ├── BrowserDiscovery.swift      # Enumerate installed browsers / apps
    │   ├── BrowserProfile.swift        # Discover Chromium, Firefox, and Safari profiles
    │   ├── FirefoxProfileParser.swift  # Pure parser for Firefox profiles.ini
    │   ├── SafariProfileParser.swift   # Pure parser/matcher for Safari profile menu & windows
    │   ├── SafariAccessibility.swift   # Direct AX bridge for Safari File › New Window
    │   ├── SetupTask.swift             # Unified setup queue for onboarding and Settings strip
    │   ├── OnboardingView.swift        # First-run walkthrough
    │   ├── MenuBarView.swift           # Menu bar UI
    │   ├── SettingsView.swift          # Settings window UI (Liquid Glass)
    │   ├── Destination.swift           # Combined browser + profile destination model
    │   ├── AppLinks.swift              # Outbound URLs and version string
    │   ├── CompassLogo.swift           # Vector compass logo
    │   └── Models.swift                # RoutingRule + AppInfo
    └── Resources/
        ├── Info.plist                  # URL-scheme handler declarations
        ├── OpenElsewhere.entitlements  # Automation entitlement (no sandbox)
        └── Assets.xcassets             # App icon and menu bar template glyph
```

Anytime you edit `project.yml` (adding files, changing settings), run `xcodegen generate` to refresh `OpenElsewhere.xcodeproj`.

---

## Contributing

Issues and PRs welcome!

Releasing a new version? See [RELEASING.md](RELEASING.md).

If you're adding a new browser, look at `BrowserCapabilities.forBundleID(_:)` in `BrowserProfile.swift` and `BrowserLauncher.swift` — most browsers slot into one of the existing families.

---

## Acknowledgements

Inspired by [Finicky](https://github.com/johnste/finicky) and [Velja](https://sindresorhus.com/velja). OpenElsewhere is narrower in scope but aims to feel right at home on modern macOS.

---

## License

[MIT](./LICENSE) — do whatever you want, no warranty.
