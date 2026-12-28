#!/usr/bin/env bash
# Build a Developer ID-signed, hardened-runtime, notarized DMG of OpenElsewhere.
#
# Usage: scripts/build-dmg.sh <version> [build]
# Example: scripts/build-dmg.sh 1.1.0
#          scripts/build-dmg.sh 1.1.0 42
#
# Environment:
#   NOTARIZE          Set to 0 to skip notarization/stapling for quick local tests
#                     (default: 1 — notarizes and staples).
#   TEAM_ID           Apple Developer Team ID to sign with (default: 78QQBJB52G).
#   NOTARY_PROFILE    asc (App Store Connect CLI) profile holding the API key used
#                     for notarization (default: juice).
#
# Produces build/OpenElsewhere-<version>.dmg and prints its SHA256.

set -euo pipefail

VERSION="${1:-}"
if [[ -z "${VERSION}" ]]; then
  echo "Usage: $0 <version> [build]" >&2
  exit 2
fi

BUILD_NUMBER="${2:-$(git rev-list --count HEAD)}"
TEAM_ID="${TEAM_ID:-78QQBJB52G}"
NOTARY_PROFILE="${NOTARY_PROFILE:-juice}"
NOTARIZE="${NOTARIZE:-1}"
EXPECTED_BUNDLE_ID="com.openelsewhere.app"

SCHEME="OpenElsewhere"
BUILD_DIR="build"
ARCHIVE_PATH="${BUILD_DIR}/${SCHEME}.xcarchive"
EXPORT_DIR="${BUILD_DIR}/export"
DMG_PATH="${BUILD_DIR}/OpenElsewhere-${VERSION}.dmg"

if [[ -z "${DEVELOPER_DIR:-}" ]] && [[ -d /Applications/Xcode.app ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

for tool in xcodegen create-dmg xcodebuild codesign spctl security xcrun python3; do
  command -v "${tool}" >/dev/null || {
    echo "Missing dependency: ${tool}" >&2
    echo "  brew install xcodegen create-dmg" >&2
    exit 1
  }
done
if [[ "${NOTARIZE}" == "1" ]] && ! command -v asc >/dev/null; then
  echo "Missing dependency: asc (needed to notarize; NOTARIZE=0 skips it)" >&2
  echo "  brew install asc" >&2
  exit 1
fi

echo "==> Preflight: checking Developer ID Application identity for team ${TEAM_ID}"
IDENTITIES="$(security find-identity -v -p codesigning 2>&1 || true)"
SIGN_IDENTITY="$(printf '%s\n' "${IDENTITIES}" | sed -n "s/.*\"\(Developer ID Application:.*(${TEAM_ID})\)\".*/\1/p" | head -n 1)"
if [[ -z "${SIGN_IDENTITY}" ]]; then
  echo "FAIL: no valid 'Developer ID Application' signing identity found for team ${TEAM_ID}." >&2
  echo "Found identities:" >&2
  printf '%s\n' "${IDENTITIES}" >&2
  exit 1
fi
echo "    found ${SIGN_IDENTITY}"

echo "==> Regenerating Xcode project from project.yml"
xcodegen generate

echo "==> Archiving ${SCHEME} ${VERSION} (${BUILD_NUMBER}) (Release, team ${TEAM_ID})"
rm -rf "${ARCHIVE_PATH}"
xcodebuild \
  -project "${SCHEME}.xcodeproj" \
  -scheme "${SCHEME}" \
  -configuration Release \
  -archivePath "${ARCHIVE_PATH}" \
  DEVELOPMENT_TEAM="${TEAM_ID}" \
  CODE_SIGN_IDENTITY="Developer ID Application" \
  MARKETING_VERSION="${VERSION}" \
  CURRENT_PROJECT_VERSION="${BUILD_NUMBER}" \
  archive

echo "==> Exporting .app from archive"
rm -rf "${EXPORT_DIR}"
mkdir -p "${EXPORT_DIR}"
cp -R "${ARCHIVE_PATH}/Products/Applications/${SCHEME}.app" "${EXPORT_DIR}/"

APP_PATH="${EXPORT_DIR}/${SCHEME}.app"

BUILT_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${APP_PATH}/Contents/Info.plist")"
BUILT_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${APP_PATH}/Contents/Info.plist")"
BUILT_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${APP_PATH}/Contents/Info.plist")"

if [[ "${BUILT_BUNDLE_ID}" != "${EXPECTED_BUNDLE_ID}" ]]; then
  echo "FAIL: built app CFBundleIdentifier is '${BUILT_BUNDLE_ID}', expected '${EXPECTED_BUNDLE_ID}'." >&2
  exit 1
fi
if [[ "${BUILT_VERSION}" != "${VERSION}" ]]; then
  echo "FAIL: built app CFBundleShortVersionString is '${BUILT_VERSION}', expected '${VERSION}'." >&2
  exit 1
fi
if [[ "${BUILT_BUILD}" != "${BUILD_NUMBER}" ]]; then
  echo "FAIL: built app CFBundleVersion is '${BUILT_BUILD}', expected '${BUILD_NUMBER}'." >&2
  exit 1
fi
echo "    bundle ID ${BUILT_BUNDLE_ID}, version ${BUILT_VERSION} (${BUILT_BUILD}) confirmed"

echo "==> Re-signing embedded Sparkle.framework components inside-out"
SPARKLE_FW="${APP_PATH}/Contents/Frameworks/Sparkle.framework"
if [[ -d "${SPARKLE_FW}" ]]; then
  SPARKLE_CURRENT="${SPARKLE_FW}/Versions/Current"
  for xpc in "${SPARKLE_CURRENT}"/XPCServices/*.xpc; do
    [[ -d "${xpc}" ]] || continue
    codesign --force --sign "${SIGN_IDENTITY}" --options runtime --timestamp "${xpc}"
  done
  codesign --force --sign "${SIGN_IDENTITY}" --options runtime --timestamp "${SPARKLE_CURRENT}/Autoupdate"
  codesign --force --sign "${SIGN_IDENTITY}" --options runtime --timestamp "${SPARKLE_CURRENT}/Updater.app"
  codesign --force --sign "${SIGN_IDENTITY}" --options runtime --timestamp "${SPARKLE_FW}"
  codesign --force --sign "${SIGN_IDENTITY}" --options runtime --timestamp \
    --entitlements "OpenElsewhere/Resources/OpenElsewhere.entitlements" \
    "${APP_PATH}"
fi

echo "==> Verifying the signature, team, and hardened runtime"
codesign --verify --deep --strict --verbose=2 "${APP_PATH}"

verify_signed_binary() {
  local target="$1"
  # Capture first, then match. Piping straight into `grep -q` under `pipefail`
  # fails spuriously: grep exits on the first match, closes the pipe, and
  # codesign dies of SIGPIPE, which pipefail then reports as pipeline failure.
  local info
  info="$(codesign -dv --verbose=4 "${target}" 2>&1 || true)"
  if ! printf '%s\n' "${info}" | grep -q "flags=.*runtime"; then
    echo "FAIL: hardened runtime is not enabled on ${target}; notarization would be rejected." >&2
    exit 1
  fi
  if ! printf '%s\n' "${info}" | grep -q "^TeamIdentifier=${TEAM_ID}$"; then
    echo "FAIL: ${target} signed with unexpected team (expected TeamIdentifier=${TEAM_ID})." >&2
    printf '%s\n' "${info}" | grep -E "TeamIdentifier|Authority" >&2 || true
    exit 1
  fi
  if ! printf '%s\n' "${info}" | grep -q "^Authority=Developer ID Application:.*(${TEAM_ID})$"; then
    echo "FAIL: ${target} not signed with a Developer ID Application certificate for team ${TEAM_ID}." >&2
    printf '%s\n' "${info}" | grep -E "TeamIdentifier|Authority" >&2 || true
    exit 1
  fi
}

verify_signed_binary "${APP_PATH}"
if [[ -d "${SPARKLE_FW}" ]]; then
  SPARKLE_CURRENT="${SPARKLE_FW}/Versions/Current"
  for xpc in "${SPARKLE_CURRENT}"/XPCServices/*.xpc; do
    [[ -d "${xpc}" ]] || continue
    verify_signed_binary "${xpc}"
  done
  verify_signed_binary "${SPARKLE_CURRENT}/Autoupdate"
  verify_signed_binary "${SPARKLE_CURRENT}/Updater.app"
  verify_signed_binary "${SPARKLE_FW}"
fi
echo "    hardened runtime and Developer ID Application (${TEAM_ID}) confirmed on app and embedded Sparkle"

echo "==> Verifying shipped entitlements on ${APP_PATH}"
ENTITLEMENTS_XML="$(codesign -d --entitlements - --xml "${APP_PATH}" 2>/dev/null)"
printf '%s\n' "${ENTITLEMENTS_XML}"
python3 - "${ENTITLEMENTS_XML}" <<'PY'
import plistlib
import sys

raw = sys.argv[1].encode("utf-8")
if not raw.strip():
    sys.exit("FAIL: codesign returned empty entitlements XML.")

entitlements = plistlib.loads(raw)
expected = {"com.apple.security.automation.apple-events": True}
if entitlements != expected:
    sys.exit(
        "FAIL: shipped entitlements do not match the expected allowlist.\n"
        f"  expected: {expected}\n"
        f"  actual:   {entitlements}"
    )
PY
echo "    entitlements verified: com.apple.security.automation.apple-events only"

echo "==> Building DMG"
rm -f "${DMG_PATH}"
create-dmg \
  --volname "${SCHEME}" \
  --window-size 540 340 \
  --icon-size 100 \
  --icon "${SCHEME}.app" 140 170 \
  --hide-extension "${SCHEME}.app" \
  --app-drop-link 400 170 \
  "${DMG_PATH}" \
  "${EXPORT_DIR}/${SCHEME}.app"

echo "==> Signing DMG with ${SIGN_IDENTITY}"
codesign --force --sign "${SIGN_IDENTITY}" --timestamp "${DMG_PATH}"
codesign --verify --verbose=2 "${DMG_PATH}"

if [[ "${NOTARIZE}" == "1" ]]; then
  echo "==> Submitting to Apple notary service using asc profile '${NOTARY_PROFILE}'"
  # Exits non-zero if Apple rejects the DMG; stapling below fails too in that case.
  asc --profile "${NOTARY_PROFILE}" notarization submit --file "${DMG_PATH}" --wait

  echo "==> Stapling and validating notarization ticket"
  xcrun stapler staple "${DMG_PATH}"
  xcrun stapler validate "${DMG_PATH}"

  echo "==> Checking Gatekeeper assessment (spctl)"
  spctl -a -t open --context context:primary-signature -v "${DMG_PATH}"
else
  echo "==> Skipping notarization (NOTARIZE=${NOTARIZE})"
fi

echo ""
echo "==> Done"
echo "    DMG:    ${DMG_PATH}"
echo -n "    SHA256: "
shasum -a 256 "${DMG_PATH}" | awk '{print $1}'
