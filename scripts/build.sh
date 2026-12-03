#!/usr/bin/env bash
#
# Builds the release binary, embeds nothing extra (the Info.plist is linked in
# by SwiftPM), and signs it with a stable identifier so macOS keeps the TCC
# grants across rebuilds.
#
# Environment:
#   CONFIG=release            build configuration
#   BUNDLE_ID=com.hejin.apple-tools
#   CODESIGN_IDENTITY=<name>  override the signing identity; "-" means ad-hoc
#   HARDENED=1                sign with hardened runtime + Apple Events entitlement
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
IDENTIFIER="${BUNDLE_ID:-com.hejin.apple-tools}"
BIN_NAME="apple-tools"
DIST="dist"

echo "==> swift build -c ${CONFIG}"
swift build -c "${CONFIG}"
BUILD_DIR="$(swift build -c "${CONFIG}" --show-bin-path)"

mkdir -p "${DIST}"
cp "${BUILD_DIR}/${BIN_NAME}" "${DIST}/${BIN_NAME}"
chmod +x "${DIST}/${BIN_NAME}"

if [[ "${CODESIGN_IDENTITY:-}" == "-" ]]; then
  IDENTITY="-"
elif [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
  IDENTITY="${CODESIGN_IDENTITY}"
else
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}' || true)"
  if [[ -z "${IDENTITY}" ]]; then
    IDENTITY="-"
    echo "!! no Apple Development identity found; falling back to ad-hoc signing." >&2
    echo "!! TCC permissions will be re-requested after every rebuild." >&2
  fi
fi

SIGN_ARGS=(--force --sign "${IDENTITY}" --identifier "${IDENTIFIER}")
if [[ "${HARDENED:-1}" == "1" ]]; then
  SIGN_ARGS+=(--options runtime --entitlements "Resources/apple-tools.entitlements")
fi

echo "==> codesign with: ${IDENTITY}"
codesign "${SIGN_ARGS[@]}" "${DIST}/${BIN_NAME}"

echo "==> verify"
codesign --verify --verbose=2 "${DIST}/${BIN_NAME}" 2>&1 | sed 's/^/    /'
if otool -l "${DIST}/${BIN_NAME}" | grep -q "__info_plist"; then
  echo "    __TEXT,__info_plist present"
else
  echo "!! Info.plist section missing; TCC permissions will not work" >&2
  exit 1
fi

echo
echo "Built ${DIST}/${BIN_NAME}"
echo "Next: ./${DIST}/${BIN_NAME} doctor"
