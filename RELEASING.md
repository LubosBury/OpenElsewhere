# Releasing OpenElsewhere

OpenElsewhere ships as **one** distribution artifact: a Developer ID-signed, hardened-runtime, notarized DMG built locally on a Mac and published to GitHub Releases alongside a Sparkle `appcast.xml` for in-place automatic updates. No signing certificates or secrets are stored in GitHub.

---

## Prerequisites

### Already configured on the owner's Mac

- **Developer ID Application** signing certificate for team `78QQBJB52G` in the login keychain.
- **`asc` profile** named `juice`: an App Store Connect API key of team `78QQBJB52G`, kept in the login keychain by the [App Store Connect CLI](https://github.com/rorkai/App-Store-Connect-CLI). Used for notarization; unlike an app-specific password, it survives Apple Account password changes.

### Remaining CLI tools

```bash
brew install xcodegen create-dmg gh asc
gh auth login
```

### Recreating credentials on a new Mac

1. Install the **Developer ID Application** certificate for team `78QQBJB52G` in Keychain Access (via Xcode Settings → Accounts or an exported `.p12`). Verify it is visible:

   ```bash
   security find-identity -v -p codesigning
   ```

   You should see a line containing `Developer ID Application: … (78QQBJB52G)`.

2. Create an API key in [App Store Connect](https://appstoreconnect.apple.com/access/integrations/api) (team `78QQBJB52G`), download its `.p8` file and store it:

   ```bash
   asc auth login --name juice --key-id <KEY_ID> --issuer-id <ISSUER_ID> --private-key <path-to-AuthKey.p8>
   asc --profile juice notarization list
   ```

   To use a differently named profile, pass `NOTARY_PROFILE=<profile-name>` when running the scripts.

---

## Cutting a release

From a clean, up-to-date `main` branch:

```bash
./scripts/release.sh 1.1.0
```

`scripts/release.sh` runs the full release in one command:

1. **Preflight** — verifies you are on `main`, the working tree is clean and synced with `origin/main`, tag `v1.1.0` does not exist yet, `gh auth status` succeeds, the `Developer ID Application` certificate for team `78QQBJB52G` is present, Apple accepts the `juice` profile (`asc notarization list`), `SUPublicEDKey` in `project.yml` is no longer the placeholder, and the Sparkle version pinned in `OpenElsewhere.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` matches `SPARKLE_VERSION`.
2. **Build, sign, notarize, staple** — invokes `scripts/build-dmg.sh 1.1.0 <build>` with `CURRENT_PROJECT_VERSION` set to `git rev-list --count HEAD` (monotonically increasing on `main`). Verifies bundle ID (`com.openelsewhere.app`), version, hardened runtime, team `78QQBJB52G`, shipped entitlements (`com.apple.security.automation.apple-events` only), `stapler validate`, and `spctl`.
3. **Stable asset** — copies `build/OpenElsewhere-1.1.0.dmg` to `build/OpenElsewhere.dmg` so `https://github.com/LubosBury/OpenElsewhere/releases/latest/download/OpenElsewhere.dmg` always resolves to the latest release.
4. **Sparkle appcast** — downloads Sparkle's CLI tools into `build/sparkle/` (cached, gitignored), verifies the tarball SHA-256 against `SPARKLE_SHA256` before extraction (and re-checks `build/sparkle/.sha256` on cache hits), fetches the previous `appcast.xml` from `releases/latest/download/appcast.xml` if one exists, copies the versioned DMG into `build/updates/`, and runs `generate_appcast` using the EdDSA private key in the login keychain. Validates that `build/updates/appcast.xml` contains the new `sparkle:version` (`CFBundleVersion`) and a `sparkle:edSignature` before tagging anything.
5. **Tag & push** — creates annotated tag `v1.1.0` and pushes it to `origin`.
6. **GitHub Release** — runs `gh release create` attaching `build/OpenElsewhere-1.1.0.dmg`, `build/OpenElsewhere.dmg`, and `build/updates/appcast.xml`. If this step fails after the tag is pushed, the script leaves the tag intact and prints the exact command to resume.
7. **SHA256** — prints the SHA256 for the optional Homebrew cask bump.

---

## Sparkle auto-updates & EdDSA signing

Installed copies check `https://github.com/LubosBury/OpenElsewhere/releases/latest/download/appcast.xml` once every 24 hours (`SUScheduledCheckInterval = 86400`), verify each DMG's EdDSA signature against `SUPublicEDKey` in `Info.plist`, and install updates in place.

### One-time EdDSA key setup

1. Download Sparkle's release tarball (matching `SPARKLE_VERSION` in `scripts/release.sh`) or let `scripts/release.sh` cache it in `build/sparkle/`, then run:

   ```bash
   ./build/sparkle/bin/generate_keys
   ```

   `generate_keys` creates an Ed25519 key pair, stores the **private key** in your macOS login keychain (account `ed25519`), and prints the **public key** (`SUPublicEDKey`). If a key already exists in the login keychain, it prints that existing public key.
2. **Back up the private key offline** in your password manager, then delete the temporary export file:

   ```bash
   ./build/sparkle/bin/generate_keys -x sparkle_private_key.txt
   # Store sparkle_private_key.txt in your password manager, then delete it:
   rm -P sparkle_private_key.txt
   ```

   **Never commit the private key or add it to GitHub Secrets.** Losing the private key means existing installations can no longer verify future updates and users would have to manually download a new DMG.
3. Paste the printed public key into `SUPublicEDKey` in `project.yml` and run `xcodegen generate`.

To restore the key on a new Mac, run `./build/sparkle/bin/generate_keys -f sparkle_private_key.txt` and delete the file again afterwards.

### Versioning rules & recovering from a bad release

- **Never reuse or lower `CFBundleVersion` (`sparkle:version`).** Sparkle decides whether an update is newer strictly by comparing `CFBundleVersion` (`git rev-list --count HEAD` on `main`). Reusing or lowering it breaks updates for installed copies.
- **Recovering from a bad release:** do not delete or overwrite an already-published tag/DMG in place to fix a bug. Commit the fix to `main` (which advances `git rev-list --count HEAD`) and publish a higher version (for example, `1.1.1` after a broken `1.1.0`) via `./scripts/release.sh 1.1.1`. Existing copies on both `1.0.x` and `1.1.0` will pick up `1.1.1` automatically from `releases/latest/download/appcast.xml`.

### Verifying updates locally before a release

You can test the full Sparkle update flow locally without creating a GitHub tag or release:

```bash
# 1. Build version N and install it to /Applications
NOTARIZE=0 ./scripts/build-dmg.sh 1.1.0 100

# 2. Build version N+1 and generate a local signed appcast
NOTARIZE=0 ./scripts/build-dmg.sh 1.1.1 101
mkdir -p /tmp/oe-local-feed
cp build/OpenElsewhere-1.1.1.dmg /tmp/oe-local-feed/
./build/sparkle/bin/generate_appcast \
  --download-url-prefix "http://localhost:8000/" \
  --maximum-deltas 0 \
  /tmp/oe-local-feed/

# 3. Serve the local feed and point OpenElsewhere at it (localhost HTTP only)
python3 -m http.server 8000 --directory /tmp/oe-local-feed
defaults write com.openelsewhere.app OE_FEED_URL_OVERRIDE http://localhost:8000/appcast.xml

# 4. Run "Check for Updates…" from the menu bar or Settings › About, then clean up:
defaults delete com.openelsewhere.app OE_FEED_URL_OVERRIDE
```

`OE_FEED_URL_OVERRIDE` only accepts `http://localhost` URLs; any other value is ignored so production builds always fall back to `SUFeedURL`.

### Upgrading Sparkle

Both the embedded SwiftPM framework (`project.yml` + `Package.resolved`) and the CLI tools downloaded by `scripts/release.sh` are pinned to the same exact version, and `scripts/release.sh` verifies the tarball's SHA-256 before extracting or running `generate_appcast`. Update all of them together in one commit:

```bash
NEW_VER=2.10.2  # example
curl -fL "https://github.com/sparkle-project/Sparkle/releases/download/${NEW_VER}/Sparkle-${NEW_VER}.tar.xz" \
  -o "/tmp/Sparkle-${NEW_VER}.tar.xz"
shasum -a 256 "/tmp/Sparkle-${NEW_VER}.tar.xz"
rm -f "/tmp/Sparkle-${NEW_VER}.tar.xz"
```

1. Update `DEFAULT_SPARKLE_VERSION` and `DEFAULT_SPARKLE_SHA256` in `scripts/release.sh`.
2. Update `exactVersion` under `packages.Sparkle` in `project.yml`.
3. Regenerate the Xcode project and update the tracked lockfile:
   ```bash
   xcodegen generate && xcodebuild -project OpenElsewhere.xcodeproj -resolvePackageDependencies
   ```
4. Commit `scripts/release.sh`, `project.yml`, `OpenElsewhere.xcodeproj/project.pbxproj`, and `OpenElsewhere.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` together.

If you temporarily override `SPARKLE_VERSION` via environment variable, you must also supply a matching `SPARKLE_SHA256` (otherwise `release.sh` aborts instead of skipping checksum verification).

---

## Optional: bump the Homebrew cask

Copy the `version` and `sha256` lines printed by `release.sh` into `Casks/openelsewhere.rb` (and your `homebrew-openelsewhere` tap repo):

```ruby
version "1.1.0"
sha256 "<from release.sh output>"
```

Smoke-test the cask:

```bash
brew uninstall --cask openelsewhere 2>/dev/null || true
brew untap lubosbury/openelsewhere 2>/dev/null || true

brew tap lubosbury/openelsewhere
brew install --cask openelsewhere
open /Applications/OpenElsewhere.app
```

No `--no-quarantine` flag is needed — the DMG is notarized and stapled.

---

## Building a DMG locally without releasing

Quick local build (signed with team `78QQBJB52G`, skips notarization):

```bash
NOTARIZE=0 ./scripts/build-dmg.sh 1.1.0 42
```

Full notarized local build (defaults to `NOTARIZE=1`, `TEAM_ID=78QQBJB52G`, `NOTARY_PROFILE=juice`):

```bash
./scripts/build-dmg.sh 1.1.0 42
```

---

## Troubleshooting

**`xcodebuild` says it requires Xcode.**
`xcode-select` points at the Command Line Tools. Either run `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`, or rely on the scripts, which set `DEVELOPER_DIR` automatically.

**Preflight fails: no `Developer ID Application` identity for team `78QQBJB52G`.**
Make sure the personal team's Developer ID Application certificate is installed and unlocked in your login keychain. The scripts intentionally pin `TEAM_ID=78QQBJB52G` so a build is never signed with another team's certificate.

**Notarization fails with authentication error.**
Verify the `asc` profile works directly:
```bash
asc --profile "${NOTARY_PROFILE:-juice}" notarization list
```
If the API key was revoked, create a new one and re-run `asc auth login` (see "Recreating credentials on a new Mac").

**Notarization is rejected for hardened runtime.**
`ENABLE_HARDENED_RUNTIME` must be `YES` in the `base` settings of `project.yml`. Re-run `xcodegen generate` after changing `project.yml`.
