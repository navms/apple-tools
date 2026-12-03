#!/usr/bin/env bash
#
# Wraps the signed binary in a minimal .app bundle and registers it with
# LaunchServices. The bundle is NOT used at runtime; it exists so that
# `tccutil reset Calendar <identifier>` can resolve the identifier.
set -euo pipefail

cd "$(dirname "$0")/.."

DIST="dist"
APP="${DIST}/AppleTools.app"
IDENTIFIER="${BUNDLE_ID:-com.hejin.apple-tools}"

if [[ ! -x "${DIST}/apple-tools" ]]; then
  echo "${DIST}/apple-tools not found; run scripts/build.sh first." >&2
  exit 1
fi

rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS"
cp "${DIST}/apple-tools" "${APP}/Contents/MacOS/apple-tools"
cp "Resources/Info.plist" "${APP}/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :LSUIElement bool true" "${APP}/Contents/Info.plist" 2>/dev/null || true

if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
  IDENTITY="${CODESIGN_IDENTITY}"
else
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}' || true)"
  [[ -z "${IDENTITY}" ]] && IDENTITY="-"
fi

codesign --force --deep --sign "${IDENTITY}" --identifier "${IDENTIFIER}" \
  --options runtime --entitlements "Resources/apple-tools.entitlements" "${APP}" 2>&1 | sed 's/^/    /'

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
"${LSREGISTER}" -f "${APP}"
echo "Registered ${APP} as ${IDENTIFIER}"
