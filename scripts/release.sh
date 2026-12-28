#!/usr/bin/env bash
# Cut a notarized OpenElsewhere release locally and publish it to GitHub Releases.
#
# Usage: scripts/release.sh <version>
# Example: scripts/release.sh 1.1.0
#
# Environment:
#   TEAM_ID           Apple Developer Team ID to sign with (default: 78QQBJB52G).
#   NOTARY_PROFILE    asc (App Store Connect CLI) profile holding the API key used
#                     for notarization (default: juice).
#
# What it does:
#   1. Preflight checks (on main, clean tree, up to date with origin/main,
#      tag v<version> unused, gh auth ok, Developer ID identity present,
#      asc notarization profile accepted by Apple, SUPublicEDKey configured).
#   2. Builds, signs, notarizes, and staples build/OpenElsewhere-<version>.dmg.
#   3. Copies the DMG to build/OpenElsewhere.dmg (stable landing-page asset).
#   4. Downloads Sparkle CLI tools (cached in build/sparkle/), fetches the
#      previous appcast.xml if one exists, updates & signs build/updates/appcast.xml
#      with the login keychain EdDSA key, and validates the new entry.
#   5. Creates and pushes annotated tag v<version>.
#   6. Creates the GitHub Release attaching both DMGs and appcast.xml.
#   7. Prints the SHA256 for the optional Homebrew cask bump.

set -euo pipefail

VERSION="${1:-}"
if [[ -z "${VERSION}" ]]; then
  echo "Usage: $0 <version>" >&2
  echo "Example: $0 1.1.0" >&2
  exit 2
fi

if [[ "${VERSION}" == v* ]]; then
  echo "FAIL: pass the version without a leading 'v' (e.g. '${VERSION#v}')." >&2
  exit 2
fi

TAG="v${VERSION}"
TEAM_ID="${TEAM_ID:-78QQBJB52G}"
NOTARY_PROFILE="${NOTARY_PROFILE:-juice}"
DEFAULT_SPARKLE_VERSION="2.10.1"
DEFAULT_SPARKLE_SHA256="1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27"
SPARKLE_VERSION="${SPARKLE_VERSION:-${DEFAULT_SPARKLE_VERSION}}"
if [[ -z "${SPARKLE_SHA256:-}" ]]; then
  if [[ "${SPARKLE_VERSION}" == "${DEFAULT_SPARKLE_VERSION}" ]]; then
    SPARKLE_SHA256="${DEFAULT_SPARKLE_SHA256}"
  else
    echo "FAIL: SPARKLE_VERSION was overridden to '${SPARKLE_VERSION}' without setting SPARKLE_SHA256." >&2
    exit 1
  fi
fi
SPARKLE_SHA256="$(printf '%s' "${SPARKLE_SHA256}" | tr '[:upper:]' '[:lower:]')"
SPARKLE_DIR="build/sparkle"
SPARKLE_GENERATE_APPCAST="${SPARKLE_DIR}/bin/generate_appcast"
UPDATES_DIR="build/updates"
APPCAST_PATH="${UPDATES_DIR}/appcast.xml"
APPCAST_LATEST_URL="https://github.com/LubosBury/OpenElsewhere/releases/latest/download/appcast.xml"
VERSIONED_DMG="build/OpenElsewhere-${VERSION}.dmg"
STABLE_DMG="build/OpenElsewhere.dmg"

echo "==> Preflight checks for ${TAG}"

for tool in git gh asc xcodegen create-dmg xcodebuild xcrun security curl tar shasum python3; do
  command -v "${tool}" >/dev/null || {
    echo "FAIL: missing dependency '${tool}'." >&2
    echo "  brew install xcodegen create-dmg gh asc" >&2
    exit 1
  }
done

CURRENT_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [[ "${CURRENT_BRANCH}" != "main" ]]; then
  echo "FAIL: releases must be cut from 'main' (currently on '${CURRENT_BRANCH}')." >&2
  exit 1
fi

if [[ -n "$(git status --porcelain)" ]]; then
  echo "FAIL: working tree is not clean. Commit or stash changes first." >&2
  git status --short >&2
  exit 1
fi

echo "    checking sync with origin/main"
git fetch origin main --tags
LOCAL_HEAD="$(git rev-parse HEAD)"
REMOTE_HEAD="$(git rev-parse origin/main)"
if [[ "${LOCAL_HEAD}" != "${REMOTE_HEAD}" ]]; then
  echo "FAIL: local main (${LOCAL_HEAD}) does not match origin/main (${REMOTE_HEAD})." >&2
  exit 1
fi

if git rev-parse --verify --quiet "refs/tags/${TAG}" >/dev/null; then
  echo "FAIL: tag '${TAG}' already exists locally." >&2
  exit 1
fi
if [[ -n "$(git ls-remote --tags origin "refs/tags/${TAG}")" ]]; then
  echo "FAIL: tag '${TAG}' already exists on origin." >&2
  exit 1
fi

echo "    checking GitHub CLI auth"
gh auth status >/dev/null

echo "    checking Developer ID Application identity for team ${TEAM_ID}"
IDENTITIES="$(security find-identity -v -p codesigning 2>&1 || true)"
if ! printf '%s\n' "${IDENTITIES}" | grep -q "Developer ID Application:.*(${TEAM_ID})"; then
  echo "FAIL: no valid 'Developer ID Application' identity for team ${TEAM_ID}." >&2
  exit 1
fi

echo "    checking asc notarization profile '${NOTARY_PROFILE}'"
asc --profile "${NOTARY_PROFILE}" notarization list >/dev/null

echo "    checking SUPublicEDKey in project.yml"
if grep -q "REPLACE_WITH_PUBLIC_KEY" project.yml; then
  echo "FAIL: SUPublicEDKey is still set to REPLACE_WITH_PUBLIC_KEY in project.yml." >&2
  echo "  Generate your EdDSA key with Sparkle's generate_keys and paste the public key into project.yml (see RELEASING.md)." >&2
  exit 1
fi

PACKAGE_RESOLVED="OpenElsewhere.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
echo "    checking Sparkle version in ${PACKAGE_RESOLVED} matches SPARKLE_VERSION (${SPARKLE_VERSION})"
if [[ ! -f "${PACKAGE_RESOLVED}" ]]; then
  echo "FAIL: ${PACKAGE_RESOLVED} is missing. Run 'xcodegen generate && xcodebuild -resolvePackageDependencies' and commit it." >&2
  exit 1
fi
RESOLVED_SPARKLE_VERSION="$(python3 - "${PACKAGE_RESOLVED}" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as fh:
    data = json.load(fh)

for pin in data.get("pins", []):
    if pin.get("identity", "").lower() == "sparkle":
        version = pin.get("state", {}).get("version", "")
        if version:
            print(version)
            sys.exit(0)

sys.exit("FAIL: Sparkle pin with version not found in Package.resolved.")
PY
)"
if [[ "${RESOLVED_SPARKLE_VERSION}" != "${SPARKLE_VERSION}" ]]; then
  echo "FAIL: ${PACKAGE_RESOLVED} pins Sparkle ${RESOLVED_SPARKLE_VERSION}, but SPARKLE_VERSION is ${SPARKLE_VERSION}." >&2
  echo "  Update project.yml, Package.resolved, SPARKLE_VERSION, and SPARKLE_SHA256 together (see RELEASING.md)." >&2
  exit 1
fi

BUILD_NUMBER="$(git rev-list --count HEAD)"

echo "==> Building, signing, and notarizing ${VERSION} (build ${BUILD_NUMBER})"
TEAM_ID="${TEAM_ID}" NOTARY_PROFILE="${NOTARY_PROFILE}" NOTARIZE=1 \
  scripts/build-dmg.sh "${VERSION}" "${BUILD_NUMBER}"

echo "==> Copying stable asset ${STABLE_DMG}"
cp "${VERSIONED_DMG}" "${STABLE_DMG}"

echo "==> Ensuring Sparkle ${SPARKLE_VERSION} CLI tools in ${SPARKLE_DIR}"
CACHED_SPARKLE_VERSION="$(cat "${SPARKLE_DIR}/.version" 2>/dev/null || true)"
CACHED_SPARKLE_SHA256="$(cat "${SPARKLE_DIR}/.sha256" 2>/dev/null || true)"
if [[ ! -x "${SPARKLE_GENERATE_APPCAST}" ]] \
  || [[ "${CACHED_SPARKLE_VERSION}" != "${SPARKLE_VERSION}" ]] \
  || [[ "${CACHED_SPARKLE_SHA256}" != "${SPARKLE_SHA256}" ]]; then
  rm -rf "${SPARKLE_DIR}"
  mkdir -p "${SPARKLE_DIR}"
  SPARKLE_TARBALL="${SPARKLE_DIR}/Sparkle-${SPARKLE_VERSION}.tar.xz"
  curl -fL "https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz" \
    -o "${SPARKLE_TARBALL}"
  ACTUAL_SPARKLE_SHA256="$(shasum -a 256 "${SPARKLE_TARBALL}" | awk '{print $1}')"
  if [[ "${ACTUAL_SPARKLE_SHA256}" != "${SPARKLE_SHA256}" ]]; then
    rm -f "${SPARKLE_TARBALL}"
    echo "FAIL: SHA-256 mismatch for Sparkle-${SPARKLE_VERSION}.tar.xz." >&2
    echo "  expected: ${SPARKLE_SHA256}" >&2
    echo "  actual:   ${ACTUAL_SPARKLE_SHA256}" >&2
    exit 1
  fi
  tar -xf "${SPARKLE_TARBALL}" -C "${SPARKLE_DIR}"
  rm -f "${SPARKLE_TARBALL}"
  printf '%s\n' "${SPARKLE_VERSION}" > "${SPARKLE_DIR}/.version"
  printf '%s\n' "${SPARKLE_SHA256}" > "${SPARKLE_DIR}/.sha256"
fi

echo "==> Preparing Sparkle appcast in ${UPDATES_DIR}"
rm -rf "${UPDATES_DIR}"
mkdir -p "${UPDATES_DIR}"

echo "    fetching previous appcast (ok if this is the first release)"
if ! curl -fL "${APPCAST_LATEST_URL}" -o "${APPCAST_PATH}"; then
  rm -f "${APPCAST_PATH}"
fi

cp "${VERSIONED_DMG}" "${UPDATES_DIR}/"

echo "    running generate_appcast (reads EdDSA private key from login keychain)"
"${SPARKLE_GENERATE_APPCAST}" \
  --download-url-prefix "https://github.com/LubosBury/OpenElsewhere/releases/download/${TAG}/" \
  --full-release-notes-url "https://github.com/LubosBury/OpenElsewhere/releases/tag/${TAG}" \
  --maximum-versions 10 \
  --maximum-deltas 0 \
  "${UPDATES_DIR}"

echo "    validating generated ${APPCAST_PATH}"
python3 - "${APPCAST_PATH}" "${BUILD_NUMBER}" "OpenElsewhere-${VERSION}.dmg" <<'PY'
import sys
import xml.etree.ElementTree as ET

appcast_path, expected_build, expected_dmg = sys.argv[1:4]
ns = {"sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"}

tree = ET.parse(appcast_path)
root = tree.getroot()
matched = False

for item in root.findall("./channel/item"):
    enclosure = item.find("enclosure")
    if enclosure is None:
        continue
    version_el = item.find("sparkle:version", ns)
    version = (
        version_el.text.strip()
        if version_el is not None and version_el.text
        else enclosure.attrib.get(f"{{{ns['sparkle']}}}version", "").strip()
    )
    if version != expected_build:
        continue
    sig = enclosure.attrib.get(f"{{{ns['sparkle']}}}edSignature", "").strip()
    url = enclosure.attrib.get("url", "")
    if not sig:
        sys.exit(f"FAIL: appcast item for build {expected_build} has no sparkle:edSignature.")
    if not url.endswith(f"/{expected_dmg}"):
        sys.exit(f"FAIL: appcast item URL '{url}' does not end with '/{expected_dmg}'.")
    matched = True
    break

if not matched:
    sys.exit(f"FAIL: appcast {appcast_path} does not contain sparkle:version '{expected_build}'.")
PY
echo "    appcast validated: sparkle:version=${BUILD_NUMBER} with sparkle:edSignature"

echo "==> Creating and pushing tag ${TAG}"
git tag -a "${TAG}" -m "OpenElsewhere ${VERSION}"
git push origin "${TAG}"

RELEASE_CMD="gh release create \"${TAG}\" \"${VERSIONED_DMG}\" \"${STABLE_DMG}\" \"${APPCAST_PATH}\" --title \"OpenElsewhere ${VERSION}\" --generate-notes --verify-tag"

echo "==> Creating GitHub release ${TAG}"
if ! gh release create "${TAG}" \
  "${VERSIONED_DMG}" \
  "${STABLE_DMG}" \
  "${APPCAST_PATH}" \
  --title "OpenElsewhere ${VERSION}" \
  --generate-notes \
  --verify-tag; then
  echo "" >&2
  echo "FAIL: tag ${TAG} was already pushed, but creating the GitHub release failed." >&2
  echo "The tag has NOT been deleted. Resume with:" >&2
  echo "  ${RELEASE_CMD}" >&2
  exit 1
fi

SHA256="$(shasum -a 256 "${VERSIONED_DMG}" | awk '{print $1}')"

echo ""
echo "==> Release ${TAG} published"
echo "    Versioned DMG: ${VERSIONED_DMG}"
echo "    Stable DMG:    ${STABLE_DMG}"
echo "    Appcast:       ${APPCAST_PATH}"
echo "    SHA256:        ${SHA256}"
echo ""
echo "Optional Homebrew cask bump (Casks/openelsewhere.rb):"
echo "  version \"${VERSION}\""
echo "  sha256 \"${SHA256}\""
