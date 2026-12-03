#!/usr/bin/env bash
#
# Installs the signed binary onto PATH. Prefers ~/.local/bin so no sudo is
# needed; pass PREFIX=/usr/local/bin to install system-wide.
set -euo pipefail

cd "$(dirname "$0")/.."

PREFIX="${PREFIX:-$HOME/.local/bin}"
BIN_NAME="apple-tools"

if [[ ! -x "dist/${BIN_NAME}" ]]; then
  echo "dist/${BIN_NAME} not found; run scripts/build.sh first." >&2
  exit 1
fi

mkdir -p "${PREFIX}"
# cp keeps the code signature intact; do not strip or modify the binary.
cp "dist/${BIN_NAME}" "${PREFIX}/${BIN_NAME}"
chmod +x "${PREFIX}/${BIN_NAME}"

echo "Installed to ${PREFIX}/${BIN_NAME}"
case ":${PATH}:" in
  *":${PREFIX}:"*) ;;
  *) echo "Note: ${PREFIX} is not on PATH. Add it in your shell profile." ;;
esac

# macOS records the TCC grant against the executable path, so a copy in a new
# location starts unapproved even though the bytes and signature are identical.
if status="$("${PREFIX}/${BIN_NAME}" permissions status --format json 2>/dev/null)"; then
  case "${status}" in
    *'"calendar":"full_access"'*) ;;
    *)
      echo
      echo "This copy has no Calendar/Reminders grant yet. Approve it once with:"
      echo "  ${PREFIX}/${BIN_NAME} permissions request"
      ;;
  esac
fi
