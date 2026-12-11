#!/usr/bin/env bash
# Cut a notarized OpenElsewhere release locally and publish it to GitHub Releases.
#
# Usage: scripts/release.sh <version>
# Example: scripts/release.sh 1.1.0
#
# Environment:
#   TEAM_ID           Apple Developer Team ID to sign with (default: 78QQBJB52G).
#   NOTARY_PROFILE    notarytool keychain profile name (default: purser-notary).
#
# What it does:
#   1. Preflight checks (on main, clean tree, up to date with origin/main,
#      tag v<version> unused, gh auth ok, Developer ID identity present,
#      notarytool keychain profile reachable).
#   2. Builds, signs, notarizes, and staples build/OpenElsewhere-<version>.dmg.
#   3. Copies the DMG to build/OpenElsewhere.dmg (stable landing-page asset).
#   4. Creates and pushes annotated tag v<version>.
#   5. Creates the GitHub Release attaching both DMGs.
#   6. Prints the SHA256 for the optional Homebrew cask bump.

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
NOTARY_PROFILE="${NOTARY_PROFILE:-purser-notary}"
VERSIONED_DMG="build/OpenElsewhere-${VERSION}.dmg"
STABLE_DMG="build/OpenElsewhere.dmg"

echo "==> Preflight checks for ${TAG}"

for tool in git gh xcodegen create-dmg xcodebuild xcrun security; do
  command -v "${tool}" >/dev/null || {
    echo "FAIL: missing dependency '${tool}'." >&2
    echo "  brew install xcodegen create-dmg gh" >&2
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

echo "    checking notarytool keychain profile '${NOTARY_PROFILE}'"
xcrun notarytool history --keychain-profile "${NOTARY_PROFILE}" >/dev/null

echo "==> Building, signing, and notarizing ${VERSION}"
TEAM_ID="${TEAM_ID}" NOTARY_PROFILE="${NOTARY_PROFILE}" NOTARIZE=1 \
  scripts/build-dmg.sh "${VERSION}"

echo "==> Copying stable asset ${STABLE_DMG}"
cp "${VERSIONED_DMG}" "${STABLE_DMG}"

echo "==> Creating and pushing tag ${TAG}"
git tag -a "${TAG}" -m "OpenElsewhere ${VERSION}"
git push origin "${TAG}"

RELEASE_CMD="gh release create \"${TAG}\" \"${VERSIONED_DMG}\" \"${STABLE_DMG}\" --title \"OpenElsewhere ${VERSION}\" --generate-notes --verify-tag"

echo "==> Creating GitHub release ${TAG}"
if ! gh release create "${TAG}" \
  "${VERSIONED_DMG}" \
  "${STABLE_DMG}" \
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
echo "    SHA256:        ${SHA256}"
echo ""
echo "Optional Homebrew cask bump (Casks/openelsewhere.rb):"
echo "  version \"${VERSION}\""
echo "  sha256 \"${SHA256}\""
