# Handover C — Auto-update with Sparkle (no re-downloading the DMG)

> Self-contained brief for a fresh implementation agent (Antigravity CLI).
> Background: [`00-review.md`](00-review.md) (Czech).

## 0. Ground rules

- **Bundle ID stays `com.openelsewhere.app` everywhere.** Never rename it. Sparkle keys off it, so renaming would break updates for every installed copy.
- Work on a branch `feature/sparkle-updates` and open a **pull request** against `main`. Do not merge. Claude reviews it and sends it back with fixes.
- Keep it simple: Sparkle only, no custom updater, no own server.
- **Never commit the EdDSA private key.** It lives only in a GitHub secret and in the owner's offline backup.

## 1. Goal

Installed copies find new versions by themselves, show the standard "A new version is available" UI, and install the update in place (download, verify, replace, relaunch), with no manual DMG download.

## 2. Context

- After handover A, the app is a single non-sandboxed, Developer ID signed, hardened-runtime build. Releases are created by `.github/workflows/release.yml` on a `v*` tag and carry `OpenElsewhere-<version>.dmg` + `OpenElsewhere.dmg`. `CFBundleShortVersionString` comes from the tag, and `CFBundleVersion` from `github.run_number` (strictly increasing).
- **Check before starting:** `Info.plist` must use `$(MARKETING_VERSION)` / `$(CURRENT_PROJECT_VERSION)`, and the release workflow must pass them. If A hasn't landed, stop and report it. Don't re-implement A.
- **Sparkle 2** (latest stable at time of writing is 2.10.x; use the newest 2.x) is the standard updater for non-App Store Mac apps. Because the app isn't sandboxed, **none of Sparkle's sandbox XPC setup is needed.**
- The app is a menu-bar agent (`LSUIElement = true`), so update prompts can easily end up behind other windows. Sparkle's "gentle reminders" API exists for exactly this.
- The privacy promise currently says "no network". Update checks change that, so the docs must say so honestly.

## 3. Design decisions (already made — don't relitigate)

| Topic | Decision | Why |
|---|---|---|
| Updater | Sparkle 2 via Swift Package Manager | De facto standard, signed updates, handles replace + relaunch |
| Appcast hosting | **Release asset**: `SUFeedURL = https://github.com/LubosBury/OpenElsewhere/releases/latest/download/appcast.xml` | No extra hosting, no CI commits to `main`, independent of the landing page. GitHub redirects to the latest release's asset, and Sparkle follows redirects. |
| Update archive | The versioned DMG already produced by A | Sparkle supports DMG. No second artifact format. |
| Signing | EdDSA (`SUPublicEDKey` in Info.plist, private key in secret `SPARKLE_ED_PRIVATE_KEY`) | Required by Sparkle 2. On top of Apple code signing. |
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

### C2. Release pipeline

Extend `.github/workflows/release.yml` (after the DMG is built, notarized and stapled):
1. Download Sparkle's release tarball matching the SPM version and use its `bin/generate_appcast`. (Or `sign_update` + a small template. Prefer `generate_appcast`.)
2. Fetch the previous appcast: `curl -fL https://github.com/LubosBury/OpenElsewhere/releases/latest/download/appcast.xml -o updates/appcast.xml || true` (no previous appcast on the first run is fine).
3. Put the new versioned DMG into `updates/`, write the private key from `secrets.SPARKLE_ED_PRIVATE_KEY` to a temp file, and run:
   `generate_appcast --ed-key-file "$KEY" --download-url-prefix "https://github.com/LubosBury/OpenElsewhere/releases/download/v${VERSION}/" --maximum-versions 10 updates/`
   Release notes: pass the GitHub release body as HTML or a link (`--full-release-notes-url https://github.com/LubosBury/OpenElsewhere/releases/tag/v${VERSION}`), whichever is simplest and renders.
4. Upload `updates/appcast.xml` as a release asset of the **new** release, so `latest/download/appcast.xml` then points to it. Order matters: the release must be created (not draft) before step 2 of the *next* run can see it.
5. Delete the key temp file in the `always()` cleanup step.
6. Sanity check in CI: the appcast contains the new `sparkle:version` (= `CFBundleVersion`) and an `sparkle:edSignature`.

### C3. Docs

- `RELEASING.md`: the Sparkle section (key generation, secret name, what the workflow does, how to recover from a bad release by publishing a higher version, and **never reuse or lower `CFBundleVersion`**).
- `PRIVACY.md` + README: "OpenElsewhere contacts GitHub once a day to check for updates. No personal data is sent. You can turn this off in Settings › About." Sparkle's anonymous system profiling stays **off** (`SUEnableSystemProfiling` absent/false).
- `Casks/openelsewhere.rb`: add `auto_updates true`.

### C4. One-time owner steps (write them in the PR description as a checklist)

1. On the Mac: run `./bin/generate_keys` from the Sparkle distribution. It stores the private key in the login keychain and prints the public key.
2. `./bin/generate_keys -x sparkle_private_key.txt` → add the file's content as GitHub secret `SPARKLE_ED_PRIVATE_KEY`, store a copy in the password manager, then delete the file.
3. Paste the public key into `SUPublicEDKey` (a follow-up commit on the PR is fine).

## 5. Acceptance criteria

- [ ] App builds, signs and notarizes with Sparkle embedded. `spctl -a -vv /Applications/OpenElsewhere.app` says "accepted, source=Notarized Developer ID".
- [ ] Menu bar and About both have "Check for Updates…", and it works.
- [ ] End-to-end: install version N from DMG, release N+1 via tag, then "Check for Updates…" in N offers N+1, installs it, relaunches, and About shows N+1. User rules are preserved.
- [ ] A scheduled check finds the update without the user opening any window (gentle reminder visible).
- [ ] A tampered DMG (wrong signature) is rejected by Sparkle. Test locally with a modified appcast pointing to an unsigned file.
- [ ] No private key in the repo or in workflow logs (`git log -p | grep -i "private"` sanity check; secrets masked).
- [ ] PRIVACY/README updated. Bundle ID unchanged.

## 6. How to verify locally (before a real release)

1. Build N: `./scripts/build-dmg.sh 1.1.0 100`, then install.
2. Build N+1: `./scripts/build-dmg.sh 1.1.1 101`. Generate an appcast into a local folder with your key, and serve it with `python3 -m http.server`.
3. Point the installed app at it. Sparkle 2 discourages the old `defaults write … SUFeedURL` override, so implement `SPUUpdaterDelegate.feedURLString(for:)` to return the value of a `OE_FEED_URL_OVERRIDE` user default when present, and only in `#if DEBUG`, or behind a check that the URL is `http://localhost`. Then `defaults write com.openelsewhere.app OE_FEED_URL_OVERRIDE http://localhost:8000/appcast.xml`, run "Check for Updates…", and delete the key afterwards. Plain-HTTP localhost may need a temporary ATS exception in a Debug build only. Never ship one.
4. Record the update flow (screen recording) for the PR.

## 7. Order and dependencies

- **Requires handover A** merged (single build, versioning from the tag, release workflow with stable assets).
- Independent of **handover B** (the appcast is a release asset, not a Pages file).
- When done, open the PR and stop. Claude reviews it.
