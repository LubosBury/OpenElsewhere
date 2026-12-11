# Releasing OpenElsewhere

OpenElsewhere ships as **one** distribution artifact: a Developer ID-signed, hardened-runtime, notarized DMG built locally on a Mac and published to GitHub Releases. No signing certificates or secrets are stored in GitHub.

---

## Prerequisites

### Already configured on the owner's Mac

- **Developer ID Application** signing certificate for team `78QQBJB52G` in the login keychain.
- **`notarytool` keychain profile** named `purser-notary` (team `78QQBJB52G`).

### Remaining CLI tools

```bash
brew install xcodegen create-dmg gh
gh auth login
```

### Recreating credentials on a new Mac

1. Install the **Developer ID Application** certificate for team `78QQBJB52G` in Keychain Access (via Xcode Settings → Accounts or an exported `.p12`). Verify it is visible:

   ```bash
   security find-identity -v -p codesigning
   ```

   You should see a line containing `Developer ID Application: … (78QQBJB52G)`.

2. Store a `notarytool` keychain profile for team `78QQBJB52G`:

   ```bash
   xcrun notarytool store-credentials <profile-name> \
     --apple-id <your-apple-id> \
     --team-id 78QQBJB52G
   ```

   Use `purser-notary` as `<profile-name>` to match the default, or pass `NOTARY_PROFILE=<profile-name>` when running the scripts.

---

## Cutting a release

From a clean, up-to-date `main` branch:

```bash
./scripts/release.sh 1.1.0
```

`scripts/release.sh` runs the full release in one command:

1. **Preflight** — verifies you are on `main`, the working tree is clean and synced with `origin/main`, tag `v1.1.0` does not exist yet, `gh auth status` succeeds, the `Developer ID Application` certificate for team `78QQBJB52G` is present, and the `purser-notary` profile responds to `xcrun notarytool history`.
2. **Build, sign, notarize, staple** — invokes `scripts/build-dmg.sh 1.1.0` with `CURRENT_PROJECT_VERSION` defaulting to `git rev-list --count HEAD` (monotonically increasing on `main`). Verifies bundle ID (`com.openelsewhere.app`), version, hardened runtime, team `78QQBJB52G`, `stapler validate`, and `spctl`.
3. **Stable asset** — copies `build/OpenElsewhere-1.1.0.dmg` to `build/OpenElsewhere.dmg` so `https://github.com/LubosBury/OpenElsewhere/releases/latest/download/OpenElsewhere.dmg` always resolves to the latest release.
4. **Tag & push** — creates annotated tag `v1.1.0` and pushes it to `origin`.
5. **GitHub Release** — runs `gh release create` attaching both `build/OpenElsewhere-1.1.0.dmg` and `build/OpenElsewhere.dmg`. If this step fails after the tag is pushed, the script leaves the tag intact and prints the exact command to resume.
6. **SHA256** — prints the SHA256 for the optional Homebrew cask bump.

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

Full notarized local build (defaults to `NOTARIZE=1`, `TEAM_ID=78QQBJB52G`, `NOTARY_PROFILE=purser-notary`):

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
Verify the keychain profile works directly:
```bash
xcrun notarytool history --keychain-profile "${NOTARY_PROFILE:-purser-notary}"
```
If the app-specific password expired, re-run `xcrun notarytool store-credentials`.

**Notarization is rejected for hardened runtime.**
`ENABLE_HARDENED_RUNTIME` must be `YES` in the `base` settings of `project.yml`. Re-run `xcodegen generate` after changing `project.yml`.
