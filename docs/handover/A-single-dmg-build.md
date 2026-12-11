# Handover A — One build: notarized DMG with full browser-profile support

> Self-contained brief for a fresh implementation agent (Antigravity CLI).
> Read this file end to end before touching code. Background: [`00-review.md`](00-review.md) (Czech).

## 0. Ground rules (apply to every change)

- **Bundle ID stays `com.openelsewhere.app` everywhere.** Never rename it, not even to `com.openelsewhere.OpenElsewhere`. The owner made this call deliberately.
- Work on a branch `feature/single-dmg-build` and open a **pull request** against `main`. Do not merge. Claude reviews the PR and sends it back with fixes.
- Small, reviewable commits. Each commit builds.
- `project.yml` is the source of truth. After editing it, run `xcodegen generate` and commit the regenerated `OpenElsewhere.xcodeproj`.
- Keep it simple: no new dependencies in this session. (Sparkle comes in handover C.)
- The Mac you run on needs Xcode 26.x, `xcodegen` and `create-dmg` (`brew install xcodegen create-dmg`).

## 1. Goal

Ship exactly **one** version of OpenElsewhere: Developer ID signed, hardened runtime, **not sandboxed**, notarized, distributed as a DMG. Profile routing has to work out of the box for **Safari, Chromium-family browsers and Firefox**, with no helper script.

## 2. Context

- One app target, three configs today: `Debug`, `Release` (Developer ID DMG), `ReleaseAppStore` (sandboxed, `APP_STORE` compile flag).
- `OpenElsewhere/Sources/Capabilities.swift` is the only place `#if APP_STORE` appears. All channel differences flow through its booleans.
- The sandboxed build routes profiles through `ProfileRoutingHelper` (`NSUserUnixTask` → user-installed `open.sh`). That is being removed.
- **Safari profiles were never implemented** (`BrowserFamily.safari` returns no profiles and opens via LaunchServices). Safari has no CLI or AppleScript for profiles. The workable approach is Accessibility (AX) UI scripting of `File › New Window › New <Profile> Window`, plus Safari's AppleScript dictionary for tabs. Prior art: Finicky PR #564 and the `goreckim/safari-profile` script.
- Known bugs to fix here (see review §3c): Firefox `-P` gets a path instead of a name; Dia bundle ID mismatch; hard-coded version `1.0`; the never-run CI release workflow (being replaced by a local release script); stale duplicate project in `OpenElsewhere/`.
- Existing users of the sandboxed build have their rules inside the sandbox container, so they need a one-time import.

## 3. Work items

### A1. Remove the App Store channel

Delete:
- `OpenElsewhere/Sources/TipJar.swift`, `ProfileRoutingHelper.swift`, `HelperScriptSheet.swift`
- `OpenElsewhere/Resources/OpenElsewhere-AppStore.entitlements`, `OpenElsewhere/Resources/Products.storekit`, `OpenElsewhere.storekit`
- `scripts/build-appstore.sh`, `docs/APPSTORE-SETUP.md`
- `OpenElsewhere.xcodeproj/xcshareddata/xcschemes/OpenElsewhere_appstore.xcscheme`
- Stale leftovers: `OpenElsewhere/project.yml`, `OpenElsewhere/OpenElsewhere.xcodeproj/`, `OpenElsewhere/README.md`, `OpenElsewhere/LICENSE`, `OpenElsewhere/.gitignore` (verify they are unused first: the root `project.yml` is the real one)

Edit:
- `project.yml`: drop the `ReleaseAppStore` config, the `OpenElsewhere_appstore` scheme and `storeKitConfiguration` lines. Keep the `xcodeVersion` comment and the reasoning about Developer ID signing.
- `Capabilities.swift`: delete the file and inline the constants at call sites. Every flag becomes the non-App Store value: `canSetDefaultBrowser`, `canEnumerateUserApplications`, `showsExternalDonationLink`, `canPassLaunchArguments` = true, `usesScriptBasedProfileRouting` = false. Remove the dead branches rather than keeping `if true`.
- `SetupTask.swift`: remove `.profileHelper`, plus the sandbox copy variants ("Open Desktop & Dock" and similar).
- `SettingsView.swift`, `OnboardingView.swift`: remove the tip jar, helper sheet and `profileHelperInstalled` state. The About row shows the version only (no "channel" label).
- `AppLinks.versionString`: `"OpenElsewhere \(short) (\(build))"`.
- `BrowserLauncher.launchWithProfile`: only the `NSWorkspace.openApplication` path remains. Fix the doc comment.
- `BrowserLauncher.knownScriptingNames` comment: remove the reference to the App Store entitlements file.
- `README.md`, `RELEASING.md`, `PRIVACY.md`, `Casks/openelsewhere.rb`: remove every App Store mention and the "Enabling profile routing" section. Add Safari to the profile support list.

### A2. Versioning from the git tag

- `Info.plist`: `CFBundleShortVersionString` = `$(MARKETING_VERSION)`, `CFBundleVersion` = `$(CURRENT_PROJECT_VERSION)`.
- `project.yml` base settings: `MARKETING_VERSION: "1.0.0"`, `CURRENT_PROJECT_VERSION: "1"` as defaults.
- `scripts/build-dmg.sh <version> [build]`: pass `MARKETING_VERSION=<version>` and `CURRENT_PROJECT_VERSION=<build>` to `xcodebuild archive`. The build defaults to `git rev-list --count HEAD` (releases are always cut from `main`, so this only grows). **CFBundleVersion must strictly increase between releases**, because Sparkle (handover C) compares it.
- After archiving, assert that the built app's `CFBundleShortVersionString` equals `<version>`, and fail otherwise.

### A3. Fix existing profile bugs

- **Firefox:** store the profile's absolute path (resolve `IsRelative=1` against the Firefox support dir) and launch with `--profile <absolutePath> --new-tab <url>`. Keep the display name from `Name=`. Migrate stored rules: if a stored Firefox `profileDirectoryName` is a relative `Path` value, resolve it to the absolute path on load. Make sure the profile list also works with Firefox's newer profile manager (check whether `profiles.ini` still lists all profiles on a current Firefox; if not, document the gap).
- **Dia:** map `company.thebrowser.dia` (verify the real ID on the Mac: `osascript -e 'id of app "Dia"'`) to `.chromium` with `userDataPath: "Dia/User Data"`. Keep both IDs if both exist in the wild.
- Add unit tests for the Firefox `profiles.ini` parser (relative and absolute paths, missing `Name`) to `OpenElsewhereTests`. Move the parser into a pure function so the test target can compile it without AppKit side effects.

### A4. Safari profile routing (new)

**Discovery** (`ProfileDiscovery.profiles(forBrowser: "com.apple.Safari")`):
- Requires Accessibility trust (`AXIsProcessTrusted()`) and Safari to be running.
- Find Safari's AX menu bar, then the **File** menu by position (second menu after the app menu, *not* by English title), then the first item that has a submenu (the "New Window" submenu). The profile entries are that submenu's items. Strip the localized "New "/" Window" wording by comparing against the item's title minus a common prefix/suffix across all items, or keep the full title as the display name and use the item index plus title as the identifier. Pick whichever is more robust and document why.
- A single profile means no submenu. Return `[]`; Safari behaves as today.
- Cache the last discovered list in `UserDefaults` (`safariProfilesCache`), so Settings can show profiles when Safari isn't running. Refresh whenever Settings opens and Safari is running.
- `BrowserProfile.directoryName` for Safari = profile display name (Safari has no stable directory we can read without Full Disk Access).

**Launch** (`BrowserLauncher`, new `case .safari` branch when `profileDirectory != nil`):
1. Safari running? If not, launch it (`NSWorkspace.openApplication`) and wait until its AX menu is available (timeout ~5 s).
2. Look for an existing window of that profile via Safari AppleScript: window names start with `"<Profile> — "` (em dash U+2014). If found: `make new tab` in that window with the URL, `set current tab`, `set index of window to 1`, `activate`. Done.
3. Otherwise: AX-press the matching `New <Profile> Window` menu item, wait for the window count to increase (poll ≤ 3 s, and check the `AXUIElementPerformAction` result), then `set URL of current tab of front window` via AppleScript.
4. Any failure → fall back to today's `openURL` (default profile) and log why. Links must always open.
- Reuse `sanitizeForAppleScriptLiteral` for every string embedded in AppleScript, and hard-code the scripting target name `"Safari"`.
- Run the AX press from the app process itself, not via `osascript`/System Events, so the permission is checked against OpenElsewhere.
- No profile chosen → behave exactly as today.

**Permissions UX:**
- New `SetupTask.accessibility`, shown in the Settings strip only when at least one rule (or the default destination) targets a Safari profile and `AXIsProcessTrusted()` is false. CTA "Open Accessibility Settings" calls `AXIsProcessTrustedWithOptions` with prompt, then deep-links `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`.
- Safari AppleScript needs Automation permission. Extend the existing `automationDeniedDefaultsKey` handling (error -1743) to Safari, and make `scriptedBrowserPhrase` include Safari when relevant.
- Add `NSAccessibilityUsageDescription`-style wording to onboarding copy explaining why (macOS has no Info.plist key for AX; the explanation lives in UI copy).
- Entitlements: `OpenElsewhere.entitlements` keeps `com.apple.security.automation.apple-events`. No sandbox key.

**Edge cases to handle and document:** Safari in another Space or full screen; a private window being front; a page title that itself starts with `Profile — `; menu titles in Czech/English (test both by switching Safari language: `defaults write com.apple.Safari AppleLanguages '(cs)'`).

### A5. Migrate rules from the sandboxed build

On launch, once (flag `didMigrateFromSandboxContainer`): if the standard defaults contain no rules **and** `~/Library/Containers/com.openelsewhere.app/Data/Library/Preferences/com.openelsewhere.app.plist` exists, read it and copy over the rule keys (both the legacy and the v2 key from `RuleStore`), plus the default browser and profile keys. Don't delete the container. If macOS blocks the read (App Data protection), log it and continue. Also add a one-line note to the README on how to delete the old App Store copy.

### A6. Release pipeline — local build, GitHub only for tag + release

The owner's decision: **build, sign and notarize locally on the Mac**. GitHub is used only for the tag and to host the release assets. **No signing secrets in GitHub, no CI build.**

- Delete `.github/workflows/release.yml`.
- `scripts/build-dmg.sh`: notarize with a **notarytool keychain profile** instead of API-key env vars: `xcrun notarytool submit "$DMG" --keychain-profile "${NOTARY_PROFILE:-purser-notary}" --wait`. Notarization becomes the default; `NOTARIZE=0` skips it for quick local tests. Keep the existing codesign / hardened-runtime / Developer ID checks, staple, and `stapler validate`, then add `spctl -a -t open --context context:primary-signature -v "$DMG"`.
- **Signing team is pinned.** The owner's Mac is signed into two Apple teams. Only the personal team `78QQBJB52G` (already `DEVELOPMENT_TEAM` in `project.yml`) may sign. Never the other team (MobileSoft). `build-dmg.sh` and `release.sh` define `TEAM_ID="${TEAM_ID:-78QQBJB52G}"`, pass `DEVELOPMENT_TEAM="$TEAM_ID"` and `CODE_SIGN_IDENTITY="Developer ID Application"` explicitly to `xcodebuild`, and after archiving **fail** unless `codesign -dv` reports `TeamIdentifier=$TEAM_ID` and the `Authority=Developer ID Application: … ($TEAM_ID)` line. Preflight also fails if `security find-identity -v -p codesigning` has no `Developer ID Application` identity ending in `($TEAM_ID)`.
- Notary keychain profile: the owner **already has** one named **`purser-notary`** (same team `78QQBJB52G`, shared with another app). Default `NOTARY_PROFILE` to `purser-notary`, overridable via env. Don't create a new profile.
- New `scripts/release.sh <version>`, the one command for a release:
  1. Preflight: on `main`, clean working tree, up to date with `origin/main`, tag `v<version>` doesn't exist yet, `gh auth status` ok, Developer ID identity present, notary profile works (`xcrun notarytool history --keychain-profile … >/dev/null`).
  2. `scripts/build-dmg.sh <version>` (build = `git rev-list --count HEAD`).
  3. Copy the DMG to `build/OpenElsewhere.dmg` (the stable name).
  4. `git tag -a v<version> -m "OpenElsewhere <version>" && git push origin v<version>`.
  5. `gh release create v<version> build/OpenElsewhere-<version>.dmg build/OpenElsewhere.dmg --title "OpenElsewhere <version>" --generate-notes --verify-tag`.
  6. Print the SHA256 for the optional Homebrew cask bump.
  If any step after the tag push fails, print the exact command to resume, and don't delete the tag automatically.
- Both assets are required: the landing page links to `https://github.com/LubosBury/OpenElsewhere/releases/latest/download/OpenElsewhere.dmg`, so that URL must keep working forever.
- `RELEASING.md`: rewrite around `scripts/release.sh`. Prerequisites: the Developer ID Application certificate (team `78QQBJB52G`) and the `purser-notary` notarytool profile **already exist** on the owner's Mac. Document how to recreate them on a new Mac (`xcrun notarytool store-credentials <name> --apple-id <id> --team-id 78QQBJB52G`, then set `NOTARY_PROFILE`). Remaining setup: `brew install xcodegen create-dmg gh`, `gh auth login`.

## 4. Acceptance criteria

- [ ] `grep -rn "APP_STORE\|ReleaseAppStore\|StoreKit\|TipJar\|ProfileRoutingHelper\|Application Scripts" --exclude-dir=docs .` returns nothing outside history docs.
- [ ] `project.yml` has configs `Debug` and `Release` only. `xcodegen generate` produces no diff after commit.
- [ ] Bundle ID is `com.openelsewhere.app` in the built app (`defaults read …/Info.plist CFBundleIdentifier`).
- [ ] `./scripts/build-dmg.sh 1.1.0 42` produces a DMG whose app reports version 1.1.0 (42), and the signature/runtime checks pass.
- [ ] Chrome (2+ profiles): a rule to profile B opens the link in profile B, while Chrome is running and when it's closed.
- [ ] Firefox (2+ profiles): same, with no profile manager dialog.
- [ ] Safari (2+ profiles): Settings lists the profiles. A rule to profile "Work" opens the link in a Work window (reusing an existing Work window as a new tab; creating one when none exists). Works with Safari closed, too.
- [ ] Without Accessibility permission, a Safari-profile rule still opens the link (default profile), and the Settings strip offers the Accessibility task.
- [ ] Arc/Dia still open as a tab in the front window.
- [ ] An install over the old sandboxed build keeps the user's rules.
- [ ] Unit tests pass: `xcodebuild test -scheme OpenElsewhere -destination 'platform=macOS'`.
- [ ] `.github/workflows/release.yml` is gone, and no signing material or secrets are referenced anywhere in `.github/`.
- [ ] `NOTARIZE=0 ./scripts/build-dmg.sh 1.1.0` works for a quick local build. A full `./scripts/release.sh 1.1.0` (or a dry run of it on a throwaway tag, deleted afterwards) produces a notarized, stapled DMG and a GitHub release with both assets.
- [ ] README, RELEASING, PRIVACY updated. No App Store wording left.

## 5. How to verify (manual script for the PR description)

1. `xcodegen generate && xcodebuild test -scheme OpenElsewhere -destination 'platform=macOS'`
2. `./scripts/build-dmg.sh 1.1.0 42`, then mount the DMG, drag to `/Applications`, launch, and click **Make it Default**.
3. In Safari, create profiles "Personal" and "Work". In Chrome, two profiles. In Firefox, two profiles.
4. Add rules: Terminal → Safari·Work, Notes → Chrome·Profile 2, TextEdit → Firefox·other.
5. From Terminal: `open https://example.com`. (The sender app is resolved by PID; to test other apps click links in Notes/TextEdit.) Check the right window/profile.
6. Repeat with each browser quit.
7. Revoke Accessibility in System Settings and repeat the Safari case. The link opens and the setup strip appears.
8. Paste the results (and short screen recordings if possible) into the PR.

## 6. Order and dependencies

- **This is session A. It goes first.** Handover B (landing page) needs the stable DMG URL from A6. Handover C (auto-update) needs A2 versioning and the A6 release script.
- When done, open the PR and stop. Claude reviews it.
