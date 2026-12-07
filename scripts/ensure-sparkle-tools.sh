#!/usr/bin/env bash
set -euo pipefail

# Downloads Sparkle 2 CLI utilities (`generate_keys`, `sign_update`,
# `generate_appcast`) into `.build/sparkle-tools/bin` if missing.

SPARKLE_VERSION="${SPARKLE_VERSION:-2.10.1}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLS_DIR="${ROOT_DIR}/.build/sparkle-tools"
BIN_DIR="${TOOLS_DIR}/bin"

if [[ -x "${BIN_DIR}/sign_update" && -x "${BIN_DIR}/generate_keys" && -x "${BIN_DIR}/generate_appcast" ]]; then
  echo "${BIN_DIR}"
  exit 0
fi

ARCHIVE_URL="https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

echo "==> Downloading Sparkle ${SPARKLE_VERSION} CLI tools" >&2
curl -fsSL -o "${TMP_DIR}/sparkle.tar.xz" "${ARCHIVE_URL}"

mkdir -p "${TOOLS_DIR}"
tar -xf "${TMP_DIR}/sparkle.tar.xz" -C "${TOOLS_DIR}" ./bin 2>/dev/null || \
  tar -xf "${TMP_DIR}/sparkle.tar.xz" -C "${TOOLS_DIR}" bin

if [[ ! -x "${BIN_DIR}/sign_update" ]]; then
  echo "error: Sparkle CLI tools not found in ${BIN_DIR} after extraction" >&2
  exit 1
fi

echo "${BIN_DIR}"
