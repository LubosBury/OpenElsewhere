# OpenElsewhere

> Route links from specific macOS apps to the browser you actually want to use them in.

<a href="https://buymeacoffee.com/bozka"><img src="https://img.shields.io/badge/Buy%20Me%20a%20Coffee-ffdd00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=black" alt="Buy Me a Coffee"></a>

macOS lets you pick exactly **one** default browser. OpenElsewhere sits between that choice and the apps that open links, so you can say:

- "Links from Slack → open in **Arc** (Work space)"
- "Links from Mail → open in **Chrome** (Personal profile)"
- "Everything else → open in **Safari**"

It's a small menu-bar utility written in Swift + SwiftUI. No accounts, no background services, no telemetry — it just quietly forwards URLs to the right browser.

---

## Why this exists

I use Safari for personal browsing and Arc for work. I wanted the links from Slack to open in Arc without changing my system default — but macOS doesn't have a native way to do that. Tools like Finicky and Velja exist, but I wanted something simple, free, open-source, and native to the current macOS design language. So: OpenElsewhere.

---

## Features

- 🧭 **Per-app routing rules** — pick a source app, pick a target browser.
- 🌐 **Site rules** — send links to a site (like `drive.google.com`, including everything under it) to a chosen browser, from any app or just one. The most specific rule wins: app + site, then site, then app.
- 🪟 **Opens in your existing browser window** — new links appear as tabs, not new windows, even for Arc (which normally routes external links through its "Little Arc" popup).
- 🪪 **Optional browser-profile selection** — for Chromium (Chrome, Brave, Edge, Vivaldi, Opera) and Firefox. Useful for keeping work and personal contexts separated inside the same browser.
- 📎 **Menu bar + settings window** — no dock icon, quick toggle, full rule editor.
- 🎨 **Native look** — Liquid Glass design, adapts to light/dark mode with blue accents.
- 🔒 **No network, no analytics** — your rules live in `UserDefaults` on your Mac. Nothing leaves your machine.

---

## How it works

1. OpenElsewhere registers itself as the macOS default handler for `http` / `https` in its `Info.plist` (`CFBundleURLTypes` + `CFBundleDocumentTypes` with `public.html`, `public.url`).
2. When any app opens a URL, macOS delivers it to OpenElsewhere as an Apple Event (`kAEGetURL`).
3. The event carries the **sender's PID** in `keySenderPIDAttr`. We resolve that PID to a bundle identifier via `NSRunningApplication`.
4. That bundle ID **and the link's site** are matched against your rules, most specific first (app + site → site → app → default), and the URL is forwarded to the target browser — using the best launch strategy for that specific browser:

| Browser family | Launch strategy | Why |
|---|---|---|
| **Chrome / Brave / Edge / Vivaldi / Opera** | Run the binary directly with `--profile-directory=X` | Their binaries implement an IPC singleton — a second invocation forwards its args to the existing instance over a Unix socket. Profile switching works even while the browser is running. |
| **Arc / Dia** | AppleScript: `tell front window to make new tab` | Strictly single-instance. The binary refuses to start a second time. AppleScript also bypasses Arc's "Little Arc" popup and reuses your existing window. |
| **Firefox family** | Run the binary with `-P "ProfileName" --new-tab` | Firefox handles multi-launch via its own remote protocol. |
| **Safari / unknown** | `/usr/bin/open -b <bundle>` via LaunchServices | Safari has no profile CLI; this reuses the window cleanly. |
| **Any failure** | Falls back to `/usr/bin/open`, then `NSWorkspace.open` | Links always open — worst case in the system default. |

---

## Install

OpenElsewhere is a free, open-source utility, available from the Mac App Store or as a notarized DMG through Homebrew. Both are signed by the same developer account, and neither needs a Gatekeeper workaround.

The two builds differ in two places, because the App Store requires sandboxing:

| | App Store | Homebrew / DMG |
|---|---|---|
| Routing links to a chosen browser | ✅ | ✅ |
| Routing to a specific browser **profile** | after a [one-time setup](#enabling-profile-routing-app-store-build) | ✅ works immediately |
| Setting itself as default browser | opens System Settings for you | one click |
| Apps in `~/Applications` as rule sources | only while they're running | always |

### Option A — Mac App Store

Search for **OpenElsewhere**, or install it directly from its App Store page. Updates arrive automatically.

### Option B — Homebrew

```bash
brew tap lubosbury/openelsewhere
brew install --cask openelsewhere
```

Homebrew also handles upgrades for you (`brew upgrade --cask openelsewhere`). No `--no-quarantine` flag is needed — the app is notarized.

### Option C — Direct DMG from GitHub Releases

1. Grab the latest `.dmg` from [Releases](https://github.com/LubosBury/OpenElsewhere/releases).
2. Open it and drag `OpenElsewhere.app` into `/Applications`.

### Option D — Build from source

**Requirements**

- macOS 26 (Tahoe) or later
- Xcode 16 or later
- [`xcodegen`](https://github.com/yonsm/XcodeGen) (install with `brew install xcodegen`)

```bash
git clone https://github.com/LubosBury/OpenElsewhere.git
cd OpenElsewhere
xcodegen generate            # regenerates OpenElsewhere.xcodeproj from project.yml
open OpenElsewhere.xcodeproj
```

Then in Xcode: **Product → Archive** (for a release build) or **⌘R** to run the debug build. Drag the resulting `OpenElsewhere.app` to `/Applications`.

---

## Enabling profile routing (App Store build)

Skip this if you installed via Homebrew — profile routing works out of the box there.

The App Store build is sandboxed, and macOS does not let a sandboxed app pass command-line arguments to another program. Since that is exactly how browsers are told which profile to use, profile routing needs a small helper script that you install once. Links still route to the right *browser* without it; they just land in that browser's default profile.

Open **Settings** in OpenElsewhere and use the **Enable profile routing** card:

1. Click **Open Folder**. Finder shows the `com.openelsewhere.app` folder selected, and its path is copied to your clipboard. To get inside it, choose **Go → Go to Folder…** (⇧⌘G) in Finder and paste `~/Library/Application Scripts/com.openelsewhere.app/`. Double-clicking the folder, or opening it any other way, gives a "damaged or incomplete" error or does nothing.
   *Why: the folder is named after the app's bundle ID, which ends in `.app`, so macOS treats it as an app.*
2. Click **Copy Script**. Do this after opening the folder, because Open Folder replaces whatever is on the clipboard with the folder path.
3. Save the script in that folder as `open.sh`.
4. Make it executable:
   ```bash
   chmod +x ~/Library/Application\ Scripts/com.openelsewhere.app/open.sh
   ```

Switch back to OpenElsewhere and the card disappears. The script only ever runs programs OpenElsewhere hands it — it contains a single `exec "$@"` line, and you can read it before installing.

---

## Usage

1. Launch **OpenElsewhere**. A compass icon appears in the menu bar.
2. Click the icon → **Settings…**
3. Click **Make it Default** to register OpenElsewhere as your default link handler. (On the App Store build this button reads **Open System Settings** instead, because sandboxed apps aren't allowed to change the default handler themselves — pick OpenElsewhere under **Default web browser**.) Your old default browser is remembered by macOS and can be restored any time in **System Settings → Desktop & Dock → Default web browser**.
4. Pick a **Default Browser** — the fallback when no rule matches (usually Safari).
5. Click **+ Add Rule** to create app-to-browser mappings. Use the **to** chip to limit a rule to sites, or pick **Any app** to send a site's links to one browser whatever app they come from. You can paste several sites at once, separated by commas.
6. Optionally pick a **profile** next to each rule (shown only for browsers that support them).

The first time a rule routes a link into Arc or Dia, macOS will ask:

> "OpenElsewhere" wants access to control "Arc".

Click **OK**. This lets OpenElsewhere tell Arc to open the URL as a new tab in your existing window.

---

## Known limitations

- **Profile switching on already-running Arc is not supported.** Arc is strictly single-instance and ignores command-line arguments on subsequent invocations. The URL goes to whichever Arc space is currently active. If you need hard "Slack → Arc Work space" routing, keep the Work space active, or use Chrome for that rule.
- **Some apps open URLs via helper processes.** When that happens the sender PID resolves to the helper rather than the parent app. The fallback is to use `NSWorkspace.shared.frontmostApplication`, which is correct for most user-initiated clicks.
- **Links clicked inside a browser stay in that browser.** macOS only hands OpenElsewhere links opened from other apps, so a Drive link clicked in Gmail-in-Safari never reaches it.
- **macOS 26 (Tahoe) or later** — a deliberate choice. The app compiles cleanly back to macOS 13, but the interface is being designed around Liquid Glass, which has no back-deployment.
- **The App Store build cannot set itself as your default browser.** Apple doesn't allow sandboxed apps to change default handlers, so it opens System Settings for you instead. The Homebrew build does it in one click.
- **The App Store build needs a one-time script install for profile routing.** See [Enabling profile routing](#enabling-profile-routing-app-store-build). The sandbox silently discards launch arguments, which is how browsers are told which profile to use.
- **The App Store build only lists apps in `~/Applications` while they're running.** The sandbox hides that directory; running apps are still discoverable. The Homebrew build sees everything.

---

## Project layout

```
OpenElsewhere/
├── project.yml                         # XcodeGen spec — source of truth
├── OpenElsewhere.xcodeproj/            # Generated; safe to regenerate any time
├── OpenElsewhereTests/                 # Unit tests for the routing logic (not hosted)
└── OpenElsewhere/
    ├── Sources/
    │   ├── OpenElsewhereApp.swift       # @main + MenuBarExtra + Settings window
    │   ├── AppDelegate.swift            # Apple Event → sender PID → route
    │   ├── RoutingEngine.swift          # Rules + routing entry point
    │   ├── RuleResolver.swift           # Precedence: app + site → site → app
    │   ├── RuleStore.swift              # Two-key rule storage (older builds stay safe)
    │   ├── SiteHost.swift               # Normalize sites, match link hosts
    │   ├── SiteListPopover.swift        # Sites chip + editor popover
    │   ├── BrowserLauncher.swift        # Per-browser launch strategies
    │   ├── BrowserDiscovery.swift       # Enumerate installed browsers / apps
    │   ├── BrowserProfile.swift         # Discover Chromium + Firefox profiles
    │   ├── MenuBarView.swift            # Menu bar UI
    │   ├── SettingsView.swift           # Settings window UI (Liquid Glass)
    │   ├── CompassLogo.swift            # Vector compass logo
    │   └── Models.swift                 # RoutingRule + AppInfo
    └── Resources/
        ├── Info.plist                   # URL-scheme handler declarations
        ├── OpenElsewhere.entitlements   # Automation entitlement
        └── Assets.xcassets              # App icon (compass, split blue tones)
```

Anytime you edit `project.yml` (adding files, changing settings), run `xcodegen generate` to refresh `OpenElsewhere.xcodeproj`.

---

## Contributing

Issues and PRs welcome! A few ideas that would be useful:

- Notarized release builds (requires a paid Apple Developer ID — happy to accept a signing sponsor)
- Launch-at-login toggle (via `SMAppService`)
- Proper handling of Electron-style helper processes (walk up the process tree to the parent app)
- Icon and design polish

Releasing a new version? See [RELEASING.md](RELEASING.md).

If you're adding a new browser, look at `BrowserCapabilities.forBundleID(_:)` in `BrowserProfile.swift` and `BrowserLauncher.swift` — most browsers slot into one of the existing families.

---

## Acknowledgements

Inspired by [Finicky](https://github.com/johnste/finicky) and [Velja](https://sindresorhus.com/velja). OpenElsewhere is narrower in scope (no config language, no URL patterns yet) but aims to feel more at home on modern macOS.

---

## License

[MIT](./LICENSE) — do whatever you want, no warranty.
