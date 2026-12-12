# Handover G — Security hardening (audit 2026-12-11)

> Self-contained brief for a fresh implementation agent (Antigravity CLI).
> Source: security audit of `main` at `f46d393` (after handover F).

## 0. Ground rules

- **Bundle ID stays `com.openelsewhere.app` everywhere.** Never rename it.
- Work on branch `fix/security-hardening`, open a **pull request** against `main`. Do not merge. Do not release.
- Don't add entitlements, don't disable hardened runtime or library validation, don't add new dependencies.
- Each item below has acceptance criteria. If an item turns out impossible or wrong, skip it and explain why in the PR instead of improvising.
- Add unit tests for pure logic (G1, G4 validators) in `OpenElsewhereTests/` and list any new source files under the test target in `project.yml`.

## 1. Summary of findings

No critical or high-severity issue was found. The design is already tight: hardened runtime, a single entitlement (`com.apple.security.automation.apple-events`), no `disable-library-validation`, Accessibility used only to read Safari's `File › New Window` submenu and press one item (from OpenElsewhere's own process, never System Events), AppleScript target names from a hard-coded allowlist, URL strings escaped before going into AppleScript, profile names never interpolated into AppleScript, EdDSA + Developer ID double signing for updates, HTTPS feed, host matching that can't be fooled by `evilgoogle.com`, and no signing secrets in GitHub.

What remains is defense in depth:

| # | Severity | Area | Item |
|---|---|---|---|
| G1 | Medium | URL intake | Accept only `http`/`https` URLs with a host from the GetURL Apple Event |
| G2 | Medium | Release supply chain | Verify SHA-256 of the Sparkle tools tarball before running it |
| G3 | Medium | Build supply chain | Pin the Sparkle SPM version and commit `Package.resolved` |
| G4 | Medium | Stored settings | Validate routing targets and profile strings read from UserDefaults |
| G5 | Low | Sparkle | Turn on `SUVerifyUpdateBeforeExtraction` (and later `SURequireSignedFeed`) |
| G6 | Low | Build checks | Assert the shipped entitlements in `build-dmg.sh` |
| G7 | Low | Logging | Replace `print` with `os.Logger`, URLs marked private |
| G8 | Info | AppleScript | Optional: pass URLs as Apple Event parameters instead of source interpolation |
| G9 | Info | Sparkle feed override | Keep as is (EdDSA still required); documented reasoning |

## 2. Work items

### G1. Validate URLs from the GetURL Apple Event (Medium)

**Problem.** `AppDelegate.dispatch(event:)` does `URL(string: urlString)` with no scheme check. LaunchServices only sends `http`/`https` (that's what Info.plist registers), but any local process can send a `kAEGetURL` event straight to OpenElsewhere (e.g. `open -a OpenElsewhere 'x-foo:…'`) with any string. Two consequences:

1. `URL(string:)` accepts scheme-less relative strings such as `--some-switch=/tmp/x`. For Chromium and Firefox rules with a profile, that string is appended to `NSWorkspace.OpenConfiguration.arguments` (`BrowserLauncher.open` → `launchWithProfile`), i.e. it becomes a **command-line switch** of a newly launched browser instance. That's argument injection into a browser launch.
2. Non-web schemes (`javascript:`, `file:`, custom schemes) get forwarded to browsers through OpenElsewhere's Apple Events trust (Arc/Dia/Safari `make new tab with properties {URL:…}`) or to LaunchServices.

Exploitation needs local code execution today, so impact is limited, but the fix is a few lines and closes the whole class.

**Fix.**
- New pure helper, e.g. `IncomingURL.validated(_ raw: String) -> URL?` in a new file `OpenElsewhere/Sources/IncomingURL.swift`:
  - trims whitespace, parses with `URLComponents`,
  - requires `scheme` (lowercased) ∈ {`http`, `https`},
  - requires a non-empty `host`,
  - returns `components.url`.
- `AppDelegate.dispatch` uses it; on `nil`, drop the event (log via G7, URL marked private). Don't forward rejected URLs anywhere.
- Belt and braces in `BrowserLauncher.open`: early `guard` that `url.scheme` is `http`/`https`, otherwise return without opening.

**Acceptance.**
- Unit tests: `https://a.com` ✓, `HTTP://A.com/x` ✓, `--foo=bar` ✗, `javascript:alert(1)` ✗, `file:///etc/hosts` ✗, `https://` (no host) ✗, `x-foo:bar` ✗, `  https://a.com  ` ✓.
- Manual: clicking normal links in Slack/Mail still routes exactly as before (app rules, site rules, Safari profiles).

### G2. Verify the Sparkle tools tarball in `release.sh` (Medium)

**Problem.** `scripts/release.sh` downloads `Sparkle-${SPARKLE_VERSION}.tar.xz` from GitHub and runs `generate_appcast` from it **with access to the EdDSA private key in the login keychain**. There is no checksum, so a tampered release asset (or a poisoned `build/sparkle/` cache) could read or misuse the update-signing key, which would let an attacker ship "valid" updates to every installed copy.

**Fix.**
- Add `SPARKLE_SHA256` next to `SPARKLE_VERSION`. Value for 2.10.1 (computed 2026-12-11 from the official release asset):
  `1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27`
- After `curl`, verify with `shasum -a 256` before `tar -xf`; on mismatch delete the file and `exit 1` with a clear message.
- If `SPARKLE_VERSION` is overridden via env without a matching `SPARKLE_SHA256`, fail (don't skip the check).
- Also re-verify when using the cache: store the verified hash in `build/sparkle/.sha256` and require it to equal `SPARKLE_SHA256`, otherwise re-download.
- Document in `RELEASING.md` how to bump: download the new tarball, `shasum -a 256`, update both values in one commit (and G3's pinned version at the same time).

**Acceptance.** Running the download block with a wrong hash aborts before extraction; with the right hash it proceeds. No change to the rest of the release flow.

### G3. Pin Sparkle exactly (Medium)

**Problem.** `project.yml` uses `from: "2.10.1"` and `.gitignore` ignores `Package.resolved`, so each local release build resolves whatever Sparkle 2.x is newest that day. The framework that ships inside the app (and runs the installer) isn't reproducible or reviewed, and it can drift from the CLI tools version in G2.

**Fix.**
- `project.yml`: `exactVersion: "2.10.1"` instead of `from:`.
- Commit `OpenElsewhere.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`: add a negation line to `.gitignore` after the `Package.resolved` rule.
- `release.sh` preflight: read the Sparkle version from `Package.resolved` and fail if it differs from `SPARKLE_VERSION`.

**Acceptance.** `xcodegen generate && xcodebuild -resolvePackageDependencies` produces a `Package.resolved` with Sparkle 2.10.1 that is tracked by git. Release preflight fails if versions disagree.

### G4. Validate routing targets and profiles read from UserDefaults (Medium)

**Problem.** Rules, the default browser and profile names live in `~/Library/Preferences/com.openelsewhere.app.plist`. Any unsandboxed process running as the user can `defaults write` them. Since OpenElsewhere is the system default browser, that lets such a process **silently send every link (including login magic links and OAuth redirects) to an arbitrary app**, bypassing the confirmation dialog macOS shows when the default browser changes. Profile strings flow into `--profile-directory=<x>` (Chromium) and `--profile <path>` (Firefox).

**Fix.** Validate at the moment of routing (not only at load), in a pure, testable helper where possible:
- **Target app**: the target bundle ID must resolve to an app that is a registered handler for `https` — `NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!)` contains `NSWorkspace.shared.urlForApplication(withBundleIdentifier:)`. Exclude OpenElsewhere's own bundle ID (loop). If invalid → use Safari (`com.apple.Safari`), no profile.
- **Chromium profile directory**: allow only `^[A-Za-z0-9 _.-]{1,64}$`, not starting with `-` or `.`, no `/`. Otherwise drop the profile (open without it).
- **Firefox profile path**: resolve with `URL(fileURLWithPath:).standardizedFileURL.resolvingSymlinksInPath()` and require it to be inside `ProfileDiscovery.firefoxSupportDirectory`'s `Profiles` folder (or whatever `FirefoxProfileParser` already treats as the root). Otherwise drop it.
- **Safari profile name**: already only used for menu matching, not interpolated; no change.
- Settings: if a stored rule fails validation, show it with a small warning ("Target app is not a browser" / "Profile not found") rather than deleting it.

**Acceptance.**
- Unit tests for the profile validators (good: `Default`, `Profile 1`, `Work`; bad: `--foo`, `../x`, `a/b`, empty, 65+ chars).
- Manual: `defaults write com.openelsewhere.app defaultBrowserBundleID com.apple.TextEdit` → links open in Safari, Settings shows the warning.

### G5. Sparkle hardening keys (Low)

Updates are already protected by EdDSA + Apple code signing. These keys close remaining gaps:
- `SUVerifyUpdateBeforeExtraction = YES` (Sparkle ≥ 2.7.3): verify the EdDSA signature **before** the DMG is extracted, so archive-parsing bugs can't be reached with unsigned input. Add to `project.yml` `info.properties`.
- `SURequireSignedFeed = YES` (Sparkle ≥ 2.9, requires the key above): Sparkle also verifies that the appcast and release notes are signed. **Do this in the same PR only if** the appcast produced by `generate_appcast` 2.10.1 is signed (check Sparkle's "Publishing an update" docs and inspect `build/updates/appcast.xml` from a dry run). If unsure, leave it out and note it in the PR; it can be enabled in a later release once a signed appcast is live.
- Leave `SUEnableJavaScript` unset (default NO).

**Acceptance.** Built app's Info.plist contains the key(s). A local feed test per `RELEASING.md` (localhost override) still installs an update.

### G6. Assert shipped entitlements in `build-dmg.sh` (Low)

After signing, dump `codesign -d --entitlements - --xml "${APP_PATH}"` and fail unless it contains exactly `com.apple.security.automation.apple-events` and nothing else — in particular no `com.apple.security.get-task-allow`, no `cs.disable-library-validation`, no `cs.allow-dyld-environment-variables`. This keeps the Accessibility-trusted process from becoming injectable by a future project change.

**Acceptance.** Script prints the entitlements and passes on the current build; adding a dummy entitlement makes it fail.

### G7. Logging via `os.Logger`, URLs private (Low)

`print()` currently writes full URLs and AppleScript error dictionaries (`BrowserLauncher.swift`, `SandboxMigration.swift`, `SafariAccessibility.swift`). For a GUI app stdout isn't persisted, so nothing leaks today, but it's also useless for debugging. Replace with `Logger(subsystem: "com.openelsewhere.app", category: …)`; interpolate URLs and profile names with `privacy: .private`, error codes `.public`. No behaviour change.

### G8. (Optional) AppleScript parameters instead of string interpolation (Info)

Escaping in `sanitizeForAppleScriptLiteral` is correct today, and after G1 only ASCII `http(s)` URLs reach it. If touching this code anyway, compile each script once as a handler (`on openTab(theURL, winID)`) and call it with `NSAppleScript.executeAppleEvent` + `NSAppleEventDescriptor` parameters, so URLs are never part of script source. Skip if it adds risk to the Safari profile flow.

### G9. Localhost feed override — no change (Info)

`OE_FEED_URL_OVERRIDE` only accepts `http://localhost`. Even if a local process set it (or Sparkle's own deprecated `SUFeedURL` default), Sparkle still requires the EdDSA signature, never offers a lower `sparkle:version`, and checks the Developer ID signature, so it can't install foreign code. Keep it for the release dry-run workflow. No work.

## 3. Owner-side (not for the agent)

- Back up the EdDSA private key offline (`generate_keys -x <file>` from Sparkle's `bin/`, store in a password manager), so losing the Mac doesn't break updates for every installed copy.
- Keep Accessibility/Automation prompts explained in onboarding (already done).

## 4. PR checklist

- [ ] G1–G7 done (or skipped with a reason), G8 optional
- [ ] Unit tests pass (`xcodebuild test -scheme OpenElsewhere`)
- [ ] `scripts/build-dmg.sh <ver>` with `NOTARIZE=0` passes including the new entitlement check
- [ ] Manual routing smoke test: app rule, site rule, Chrome profile, Firefox profile, Safari profile, Arc
- [ ] No release, no tag
