#!/usr/bin/env bash
set -euo pipefail

# Creates the local self-signed "QuietNotes Local Code Signing" identity that
# build-app.sh uses to sign the .app with a stable designated requirement
# (see README.md's "Keychain access & code signing" section).
#
# This script is idempotent by design: re-running the raw openssl/security
# commands from the README unconditionally mints a brand-new key pair every
# time, which changes the certificate's leaf hash. Since the Keychain ACLs
# protecting the stored Groq/OpenAI API keys are pinned to
# `certificate leaf = H"<hash>"`, a fresh cert silently invalidates every
# previously-granted "Always Allow" — the next Keychain read prompts again,
# indistinguishable from the original ad-hoc-signing cdhash-churn bug this
# identity was introduced to fix. Running this script twice is a no-op.

SIGN_IDENTITY="QuietNotes Local Code Signing"

if security find-certificate -c "${SIGN_IDENTITY}" >/dev/null 2>&1; then
  echo "==> '${SIGN_IDENTITY}' already exists in the login Keychain — nothing to do."
  echo "    If you actually need to rotate it (e.g. it was deleted or you're on a new"
  echo "    Mac), remove the existing one first so this doesn't create a second,"
  echo "    conflicting identity with the same name:"
  echo "      security delete-certificate -c \"${SIGN_IDENTITY}\""
  echo "    Note: rotating it invalidates every previously-granted Keychain"
  echo "    'Always Allow' for the stored API keys — you'll be prompted once more"
  echo "    after the next rebuild."
  exit 0
fi

WORKDIR="$(mktemp -d)"
trap 'rm -rf "${WORKDIR}"' EXIT

echo "==> Generating a new self-signed code-signing identity: ${SIGN_IDENTITY}"
openssl req -x509 -newkey rsa:2048 -keyout "${WORKDIR}/key.pem" -out "${WORKDIR}/cert.pem" \
  -days 3650 -nodes -subj "/CN=${SIGN_IDENTITY}" -sha256 \
  -addext "basicConstraints=critical,CA:true" \
  -addext "keyUsage=critical,digitalSignature,keyCertSign" \
  -addext "extendedKeyUsage=critical,codeSigning"

openssl pkcs12 -export -legacy -out "${WORKDIR}/cert.p12" \
  -inkey "${WORKDIR}/key.pem" -in "${WORKDIR}/cert.pem" \
  -passout pass:temporary123 -name "${SIGN_IDENTITY}"

security import "${WORKDIR}/cert.p12" -k ~/Library/Keychains/login.keychain-db \
  -P temporary123 -T /usr/bin/codesign -A

echo "==> Done. '${SIGN_IDENTITY}' is now in your login Keychain."
echo "    Run scripts/build-app.sh to build and sign QuietNotes.app with it."
