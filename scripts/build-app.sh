#!/usr/bin/env bash
set -euo pipefail

# Packages the SwiftPM-built QuietNotes executable into a .app bundle with
# Sparkle.framework embedded and signed inside-out.
# By default, builds a fast native release binary and signs with the local
# "QuietNotes Local Code Signing" cert (falling back to ad-hoc `--sign -`).
#
# Release flags:
#   --universal              Build fat binary (arm64 + x86_64)
#   --release                Sign with Developer ID Application + Hardened Runtime
#                            + entitlements + timestamp (no ad-hoc fallback)
#   --sign-identity <name>   Override signing identity (or set SIGN_IDENTITY env)

APP_NAME="QuietNotes"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="release"

UNIVERSAL=false
RELEASE=false
SIGN_IDENTITY="${SIGN_IDENTITY:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --universal)
      UNIVERSAL=true
      shift
      ;;
    --release)
      RELEASE=true
      shift
      ;;
    --sign-identity)
      [[ $# -ge 2 ]] || { echo "error: --sign-identity requires a value" >&2; exit 1; }
      SIGN_IDENTITY="$2"
      shift 2
      ;;
    --sign-identity=*)
      SIGN_IDENTITY="${1#*=}"
      shift
      ;;
    -h|--help)
      sed -n '4,14p' "$0"
      exit 0
      ;;
    *)
      echo "error: unknown option: $1" >&2
      exit 1
      ;;
  esac
done

echo "==> Building ${APP_NAME} (${CONFIGURATION}, universal=${UNIVERSAL})"
if [[ "${UNIVERSAL}" == true ]]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
  swift build -c "${CONFIGURATION}" "${ARCH_FLAGS[@]}" --package-path "${ROOT_DIR}"
  BIN_DIR="$(swift build -c "${CONFIGURATION}" "${ARCH_FLAGS[@]}" --show-bin-path --package-path "${ROOT_DIR}")"
  BIN_PATH="${BIN_DIR}/${APP_NAME}"
else
  swift build --build-system native -c "${CONFIGURATION}" --package-path "${ROOT_DIR}"
  BIN_PATH="${ROOT_DIR}/.build/release/${APP_NAME}"
fi

if [[ ! -f "${BIN_PATH}" ]]; then
  echo "error: built binary not found at ${BIN_PATH}" >&2
  exit 1
fi

SPARKLE_SRC="$(find "${ROOT_DIR}/.build/artifacts" -path "*/macos-*/Sparkle.framework" -type d | head -n 1 || true)"
if [[ -z "${SPARKLE_SRC}" || ! -d "${SPARKLE_SRC}" ]]; then
  echo "error: Sparkle.framework not found under ${ROOT_DIR}/.build/artifacts" >&2
  exit 1
fi

APP_BUNDLE="${ROOT_DIR}/dist/${APP_NAME}.app"
FRAMEWORKS_DIR="${APP_BUNDLE}/Contents/Frameworks"
SPARKLE_DEST="${FRAMEWORKS_DIR}/Sparkle.framework"

echo "==> Assembling ${APP_BUNDLE}"
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"
mkdir -p "${FRAMEWORKS_DIR}"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
cp "${ROOT_DIR}/Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
ditto "${SPARKLE_SRC}" "${SPARKLE_DEST}"

if ! otool -l "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" | grep -Fq '@executable_path/../Frameworks'; then
  install_name_tool -add_rpath @executable_path/../Frameworks "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
fi

if [[ "${UNIVERSAL}" == true ]]; then
  LIPO_INFO="$(lipo -info "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}")"
  echo "==> Architectures (app):     ${LIPO_INFO}"
  if [[ "${LIPO_INFO}" != *"arm64"* ]] || [[ "${LIPO_INFO}" != *"x86_64"* ]]; then
    echo "error: expected universal binary (arm64 + x86_64), got: ${LIPO_INFO}" >&2
    exit 1
  fi
  SPARKLE_LIPO="$(lipo -info "${SPARKLE_DEST}/Versions/Current/Sparkle")"
  echo "==> Architectures (Sparkle): ${SPARKLE_LIPO}"
  if [[ "${SPARKLE_LIPO}" != *"arm64"* ]] || [[ "${SPARKLE_LIPO}" != *"x86_64"* ]]; then
    echo "error: expected universal Sparkle.framework, got: ${SPARKLE_LIPO}" >&2
    exit 1
  fi
fi

sign_inside_out() {
  local entitlements="${1:-}"
  shift
  local sign_args=("$@")

  local sparkle_ver="${SPARKLE_DEST}/Versions/B"
  if [[ ! -d "${sparkle_ver}" ]]; then
    sparkle_ver="${SPARKLE_DEST}/Versions/Current"
  fi

  if [[ -d "${sparkle_ver}/XPCServices" ]]; then
    for xpc in "${sparkle_ver}/XPCServices"/*.xpc; do
      [[ -e "${xpc}" ]] || continue
      codesign "${sign_args[@]}" "${xpc}"
    done
  fi
  if [[ -e "${sparkle_ver}/Autoupdate" ]]; then
    codesign "${sign_args[@]}" "${sparkle_ver}/Autoupdate"
  fi
  if [[ -d "${sparkle_ver}/Updater.app" ]]; then
    codesign "${sign_args[@]}" "${sparkle_ver}/Updater.app"
  fi
  codesign "${sign_args[@]}" "${SPARKLE_DEST}"

  if [[ -n "${entitlements}" ]]; then
    codesign "${sign_args[@]}" --entitlements "${entitlements}" "${APP_BUNDLE}"
  else
    codesign "${sign_args[@]}" "${APP_BUNDLE}"
  fi
}

if [[ "${RELEASE}" == true ]]; then
  ENTITLEMENTS_PATH="${ROOT_DIR}/Resources/QuietNotes.entitlements"
  if [[ ! -f "${ENTITLEMENTS_PATH}" ]]; then
    echo "error: entitlements file not found at ${ENTITLEMENTS_PATH}" >&2
    exit 1
  fi

  if [[ -z "${SIGN_IDENTITY}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n 1 || true)"
  fi

  if [[ -z "${SIGN_IDENTITY}" ]]; then
    echo "error: no valid 'Developer ID Application' identity found in Keychain." >&2
    echo "Install your Developer ID Application certificate or pass --sign-identity <name>." >&2
    exit 1
  fi

  echo "==> Code signing inside-out (Hardened Runtime) with: ${SIGN_IDENTITY}"
  sign_inside_out "${ENTITLEMENTS_PATH}" --force --options runtime --timestamp --sign "${SIGN_IDENTITY}"
else
  LOCAL_IDENTITY="${SIGN_IDENTITY:-QuietNotes Local Code Signing}"

  if security find-certificate -c "${LOCAL_IDENTITY}" >/dev/null 2>&1 \
     && sign_inside_out "" --force --sign "${LOCAL_IDENTITY}" 2>/tmp/qn-codesign-err.log; then
    echo "==> Code signed inside-out with local identity: ${LOCAL_IDENTITY}"
  else
    echo "==> WARNING: local signing identity '${LOCAL_IDENTITY}' not usable -- falling back to ad-hoc signing."
    echo "    Keychain-stored API keys will need to be re-entered after every rebuild until this is set up."
    echo "    See the 'Keychain access & code signing' section in README.md."
    sign_inside_out "" --force --sign -
  fi
  rm -f /tmp/qn-codesign-err.log
fi

echo "==> Verifying signature"
codesign --verify --deep --strict --verbose=2 "${APP_BUNDLE}"

echo "==> Done: ${APP_BUNDLE}"
echo "Run it with: open \"${APP_BUNDLE}\""
