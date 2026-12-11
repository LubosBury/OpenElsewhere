# Handover C — Auto-update with Sparkle (no re-downloading the DMG)

> Self-contained brief for a fresh implementation agent (Antigravity CLI).
> Background: [`00-review.md`](00-review.md) (Czech).

## 0. Ground rules

- **Bundle ID stays `com.openelsewhere.app` everywhere.** Never rename it. Sparkle keys off it, so renaming would break updates for every installed copy.
- Work on a branch `feature/sparkle-updates` and open a **pull request** against `main`. Do not merge. Claude reviews it and sends it back with fixes.
- Keep it simple: Sparkle only, no custom updater, no own server.
- **Never commit the EdDSA private key.** It lives only in the owner's login keychain (where `generate_keys` puts it) and in an offline backup. Nothing Sparkle-related goes into GitHub secrets.

## 1. Goal

Installed copies find new versions by themselves, show the standard "A new version is available" UI, and install the update in place (download, verify, replace, relaunch), with no manual DMG download.

## 2. Context

- After handover A, the app is a single non-sandboxed, Developer ID signed, hardened-runtime build. Releases are built, signed and notarized **locally** by `scripts/release.sh <version>`, which then tags and creates a GitHub release carrying `OpenElsewhere-<version>.dmg` + `OpenElsewhere.dmg`. There is no CI build. `CFBundleShortVersionString` = the version, and `CFBundleVersion` = `git rev-list --count HEAD` (strictly increasing).
- **Check before starting:** `Info.plist` must use `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)`, and `scripts/release.sh` must exist. If A hasn't landed, stop and report it. Don't re-implement A.
- **Sparkle 2** (latest stable at time of writing is 2.10.x; use the newest 2.x) is the standard updater for non-App Store Mac apps. Because the app isn't sandboxed, **none of Sparkle's sandbox XPC setup is needed.**
- The app is a menu-bar agent (`LSUIElement = true`), so update prompts can easily end up behind other windows. Sparkle's "gentle reminders" API exists for exactly this.
- The privacy promise currently says "no network". Update checks change that, so the docs must say so honestly.

## 3. Design decisions (already made — don't relitigate)

| Topic | Decision | Why |
|---|---|---|
| Updater | Sparkle 2 via Swift Package Manager | De facto standard, signed updates, handles replace + relaunch |
| Appcast hosting | **Release asset**: `SUFeedURL = https://github.com/LubosBury/OpenElsewhere/releases/latest/download/appcast.xml` | No extra hosting, no commits to `main` per release, independent of the landing page. GitHub redirects to the latest release's asset, and Sparkle follows redirects. |
| Update archive | The versioned DMG already produced by A | Sparkle supports DMG. No second artifact format. |
| Signing | EdDSA (`SUPublicEDKey` in Info.plist, private key in the owner's login keychain, signing done locally) | Required by Sparkle 2. On top of Apple code signing. |
| Delta updates | No | The app is small. Not worth the complexity. |
| Check frequency | Automatic checks on, every 24 h (`SUScheduledCheckInterval = 86400`); automatic download off by default, user can enable it | Polite default for a utility |
| Pre-releases / channels | Not in scope | YAGNI |

## 4. Work items

### C1. Integrate Sparkle

- `project.yml`: add the package `Sparkle` (`url: https://github.com/sparkle-project/Sparkle`, `from: "2.10.0"` or the newest 2.x) and link product `Sparkle` to the `OpenElsewhere` target. Run `xcodegen generate`.
- Info.plist (via `project.yml` `info.properties`): `SUFeedURL`, `SUPublicEDKey` (placeholder `REPLACE_WITH_PUBLIC_KEY` until the owner provides it; see C4), `SUEnableAutomaticChecks = true`, `SUScheduledCheckInterval = 86400`.
- New `OpenElsewhere/Sources/Updater.swift`: own one `SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)`. Implement `SPUStandardUserDriverDelegate` with `supportsGentleScheduledUpdateReminders = true`. When a scheduled update is found, bring the app forward (`NSApp.activate`) only when Sparkle asks to show the UI. Expose `checkForUpdates()` and `canCheckForUpdates` (KVO-published) for SwiftUI.
- UI:
  - Menu bar panel (`MenuBarView.swift`): "Check for Updates…" item, disabled while `!canCheckForUpdates`.
  - Settings › About (`SettingsView.swift`): "Check for Updates…" button, an "Automatically check for updates" toggle bound to `updater.automaticallyChecksForUpdates`, and an "Automatically download and install" toggle bound to `updater.automaticallyDownloadsUpdates`.
- Don't add sandbox/XPC keys. Don't add `com.apple.security.network.client` (it only matters under sandbox).
- Make sure the embedded `Sparkle.framework` (including `Autoupdate`, `Updater.app`, and any XPC services that ship in the framework) is signed with Developer ID + hardened runtime by the normal archive step. Verify with `codesign --verify --deep --strict` (already in `build-dmg.sh`) **and** that notarization still passes.

### C2. Release script (local)

Extend `scripts/release.sh` so that between "DMG built and stapled" and "create the GitHub release" it:
1. Locates Sparkle's tools: download the Sparkle release tarball that matches the SPM version once into `build/sparkle/` (cached, gitignored) and use `build/sparkle/bin/generate_appcast`.
2. Fetches the previous appcast: `curl -fL https://github.com/LubosBury/OpenElsewhere/releases/latest/download/appcast.xml -o build/updates/appcast.xml || true` (no previous appcast on the first release is fine).
3. Copies the new versioned DMG into `build/updates/` and runs
   `generate_appcast --download-url-prefix "https://github.com/LubosBury/OpenElsewhere/releases/download/v${VERSION}/" --full-release-notes-url "https://github.com/LubosBury/OpenElsewhere/releases/tag/v${VERSION}" --maximum-versions 10 build/updates/`
   With no `--ed-key-file`, `generate_appcast` reads the private key from the login keychain. macOS may ask for keychain access the first time, which is expected.
4. Sanity check: the appcast contains the new `sparkle:version` (= `CFBundleVersion`) and a `sparkle:edSignature`. Abort before tagging if not.
5. Adds `build/updates/appcast.xml` as a third asset to `gh release create`, so `latest/download/appcast.xml` then points to it.
6. Order: do the appcast steps **before** the tag push, so a failure leaves nothing published.

### C3. Docs

- `RELEASING.md`: the Sparkle section (key generation, where the key lives, what `release.sh` does, how to recover from a bad release by publishing a higher version, and **never reuse or lower `CFBundleVersion`**).
- `PRIVACY.md` + README: "OpenElsewhere contacts GitHub once a day to check for updates. No personal data is sent. You can turn this off in Settings › About." Sparkle's anonymous system profiling stays **off** (`SUEnableSystemProfiling` absent/false).
- `Casks/openelsewhere.rb`: add `auto_updates true`.

### C4. One-time owner steps (write them in the PR description as a checklist)

1. On the Mac: run `./bin/generate_keys` from the Sparkle distribution. It stores the private key in the login keychain and prints the public key.
2. Back up the key: `./bin/generate_keys -x sparkle_private_key.txt`, store the file in the password manager, then delete it. Losing the key means no more updates for installed copies.
3. Paste the public key into `SUPublicEDKey` (a follow-up commit on the PR is fine).

## 5. Acceptance criteria

- [ ] App builds, signs and notarizes with Sparkle embedded. `spctl -a -vv /Applications/OpenElsewhere.app` says "accepted, source=Notarized Developer ID".
- [ ] Menu bar and About both have "Check for Updates…", and it works.
- [ ] End-to-end: install version N from DMG, release N+1 via tag, then "Check for Updates…" in N offers N+1, installs it, relaunches, and About shows N+1. User rules are preserved.
- [ ] A scheduled check finds the update without the user opening any window (gentle reminder visible).
- [ ] A tampered DMG (wrong signature) is rejected by Sparkle. Test locally with a modified appcast pointing to an unsigned file.
- [ ] No private key in the repo (`git log -p | grep -i "private"` sanity check) and no Sparkle secret in GitHub.
- [ ] PRIVACY/README updated. Bundle ID unchanged.

## 6. How to verify locally (before a real release)

1. Build N: `./scripts/build-dmg.sh 1.1.0 100`, then install.
2. Build N+1: `./scripts/build-dmg.sh 1.1.1 101`. Generate an appcast into a local folder with your key, and serve it with `python3 -m http.server`.
3. Point the installed app at it. Sparkle 2 discourages the old `defaults write … SUFeedURL` override, so implement `SPUUpdaterDelegate.feedURLString(for:)` to return the value of a `OE_FEED_URL_OVERRIDE` user default when present, and only in `#if DEBUG`, or behind a check that the URL is `http://localhost`. Then `defaults write com.openelsewhere.app OE_FEED_URL_OVERRIDE http://localhost:8000/appcast.xml`, run "Check for Updates…", and delete the key afterwards. Plain-HTTP localhost may need a temporary ATS exception in a Debug build only. Never ship one.
4. Record the update flow (screen recording) for the PR.

## 7. Order and dependencies

- **Requires handover A** merged (single build, versioning from the tag, local `scripts/release.sh` with stable assets).
- Independent of **handover B** (the appcast is a release asset, not a Pages file).
- When done, open the PR and stop. Claude reviews it.
