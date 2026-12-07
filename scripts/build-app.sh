#!/usr/bin/env bash
set -euo pipefail

# Packages the SwiftPM-built QuietNotes executable into a .app bundle.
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
      sed -n '4,13p' "$0"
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

APP_BUNDLE="${ROOT_DIR}/dist/${APP_NAME}.app"
echo "==> Assembling ${APP_BUNDLE}"
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
cp "${ROOT_DIR}/Resources/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"

if [[ "${UNIVERSAL}" == true ]]; then
  LIPO_INFO="$(lipo -info "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}")"
  echo "==> Architectures: ${LIPO_INFO}"
  if [[ "${LIPO_INFO}" != *"arm64"* ]] || [[ "${LIPO_INFO}" != *"x86_64"* ]]; then
    echo "error: expected universal binary (arm64 + x86_64), got: ${LIPO_INFO}" >&2
    exit 1
  fi
fi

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

  echo "==> Code signing (Hardened Runtime) with: ${SIGN_IDENTITY}"
  codesign --force --deep --options runtime --timestamp \
    --entitlements "${ENTITLEMENTS_PATH}" \
    --sign "${SIGN_IDENTITY}" "${APP_BUNDLE}"
else
  LOCAL_IDENTITY="${SIGN_IDENTITY:-QuietNotes Local Code Signing}"

  # Ad-hoc signing (`--sign -`) binds the Keychain ACL that protects the
  # Groq/OpenAI API keys to the built binary's own content hash (cdhash) --
  # every rebuild produces different bytes, so every rebuild is treated as a
  # *different app* and loses access to previously-saved keys. Signing with
  # a stable local identity instead binds the designated requirement to this
  # certificate, which doesn't change across rebuilds -- see the "Keychain
  # access & code signing" section in README.md.
  if security find-certificate -c "${LOCAL_IDENTITY}" >/dev/null 2>&1 \
     && codesign --force --deep --sign "${LOCAL_IDENTITY}" "${APP_BUNDLE}" 2>/tmp/qn-codesign-err.log; then
    echo "==> Code signed with stable local identity: ${LOCAL_IDENTITY}"
  else
    echo "==> WARNING: local signing identity '${LOCAL_IDENTITY}' not usable -- falling back to ad-hoc signing."
    echo "    Keychain-stored API keys will need to be re-entered after every rebuild until this is set up."
    echo "    See the 'Keychain access & code signing' section in README.md."
    codesign --force --deep --sign - "${APP_BUNDLE}"
  fi
  rm -f /tmp/qn-codesign-err.log
fi

echo "==> Verifying signature"
codesign --verify --deep --strict --verbose=2 "${APP_BUNDLE}"

echo "==> Done: ${APP_BUNDLE}"
echo "Run it with: open \"${APP_BUNDLE}\""
