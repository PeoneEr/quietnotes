#!/usr/bin/env bash
set -euo pipefail

# Builds a Universal, Developer ID signed, Hardened Runtime QuietNotes.app
# with Sparkle.framework embedded, packages it into a DMG, notarizes and
# staples it, verifies Gatekeeper acceptance, signs the DMG with Sparkle EdDSA,
# updates site/public/appcast.xml, and emits a SHA-256 checksum file in dist/.
#
# Usage: scripts/release.sh [version]
# Env:
#   NOTARY_PROFILE   Keychain profile for `xcrun notarytool` (default: quietnotes-notary)
#   SIGN_IDENTITY    Developer ID Application identity (auto-detected if unset)

APP_NAME="QuietNotes"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INFO_PLIST="${ROOT_DIR}/Resources/Info.plist"
PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${INFO_PLIST}")"
BUILD_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${INFO_PLIST}")"
MIN_OS_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "${INFO_PLIST}")"

VERSION="${1:-${PLIST_VERSION}}"
if [[ "${VERSION}" != "${PLIST_VERSION}" ]]; then
  echo "error: requested version '${VERSION}' does not match CFBundleShortVersionString '${PLIST_VERSION}' in Resources/Info.plist" >&2
  echo "Update Resources/Info.plist first, then re-run scripts/release.sh" >&2
  exit 1
fi

NOTARY_PROFILE="${NOTARY_PROFILE:-quietnotes-notary}"
SIGN_IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n 1 || true)}"

if [[ -z "${SIGN_IDENTITY}" ]]; then
  echo "error: no valid 'Developer ID Application' identity found in Keychain." >&2
  exit 1
fi

echo "==> Releasing ${APP_NAME} v${VERSION} (build ${BUILD_VERSION})"
echo "==> Signing identity: ${SIGN_IDENTITY}"
echo "==> Notary profile:   ${NOTARY_PROFILE}"

"${ROOT_DIR}/scripts/build-app.sh" --release --universal --sign-identity "${SIGN_IDENTITY}"

APP_BUNDLE="${ROOT_DIR}/dist/${APP_NAME}.app"
DMG_NAME="${APP_NAME}-${VERSION}.dmg"
DMG_PATH="${ROOT_DIR}/dist/${DMG_NAME}"
SHA_PATH="${DMG_PATH}.sha256"

STAGING_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "${STAGING_DIR}"
}
trap cleanup EXIT

echo "==> Staging DMG contents"
ditto "${APP_BUNDLE}" "${STAGING_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGING_DIR}/Applications"

echo "==> Creating ${DMG_PATH}"
rm -f "${DMG_PATH}" "${SHA_PATH}"
hdiutil create \
  -volname "${APP_NAME}" \
  -srcfolder "${STAGING_DIR}" \
  -ov \
  -format UDZO \
  "${DMG_PATH}"

echo "==> Signing DMG"
codesign --force --timestamp --sign "${SIGN_IDENTITY}" "${DMG_PATH}"

echo "==> Submitting to Apple Notary Service (waiting for completion)"
xcrun notarytool submit "${DMG_PATH}" --keychain-profile "${NOTARY_PROFILE}" --wait

echo "==> Stapling and validating notarization ticket"
xcrun stapler staple "${DMG_PATH}"
xcrun stapler validate "${DMG_PATH}"

echo "==> Verifying Gatekeeper acceptance on DMG"
if command -v syspolicy_check >/dev/null 2>&1; then
  syspolicy_check distribution "${DMG_PATH}"
fi
spctl -a -vvv -t open --context context:primary-signature "${DMG_PATH}"

echo "==> Writing SHA-256 checksum"
(cd "${ROOT_DIR}/dist" && shasum -a 256 "${DMG_NAME}" > "${DMG_NAME}.sha256")

echo "==> Signing DMG with Sparkle EdDSA and updating appcast.xml"
SPARKLE_BIN="$("${ROOT_DIR}/scripts/ensure-sparkle-tools.sh")"
ED_SIGNATURE="$("${SPARKLE_BIN}/sign_update" -p "${DMG_PATH}")"
DMG_BYTES="$(stat -f %z "${DMG_PATH}")"
DOWNLOAD_URL="https://github.com/PeoneEr/quietnotes/releases/download/v${VERSION}/${DMG_NAME}"
NOTES_URL="https://github.com/PeoneEr/quietnotes/releases/tag/v${VERSION}"
APPCAST_PATH="${ROOT_DIR}/site/public/appcast.xml"

python3 "${ROOT_DIR}/scripts/update-appcast.py" \
  --appcast "${APPCAST_PATH}" \
  --version "${BUILD_VERSION}" \
  --short-version "${VERSION}" \
  --min-os "${MIN_OS_VERSION}" \
  --url "${DOWNLOAD_URL}" \
  --signature "${ED_SIGNATURE}" \
  --length "${DMG_BYTES}" \
  --changelog "${ROOT_DIR}/CHANGELOG.md" \
  --full-notes-url "${NOTES_URL}"

if command -v xmllint >/dev/null 2>&1; then
  xmllint --noout "${APPCAST_PATH}"
fi

echo "==> Release artifacts ready:"
ls -lh "${DMG_PATH}" "${SHA_PATH}" "${APPCAST_PATH}"
cat "${SHA_PATH}"
