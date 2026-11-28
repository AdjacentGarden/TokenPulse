#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="${ROOT_DIR}/build/TokenPulse.app"
VERSION="${1:-1.1.0}"
ARCH="$(uname -m)"
DMG_PATH="${ROOT_DIR}/build/TokenPulse-${VERSION}-macOS-${ARCH}.dmg"

if [[ ! -d "${APP_BUNDLE}" ]]; then
  echo "TokenPulse.app not found; building first..."
  "${ROOT_DIR}/scripts/build_app.sh"
fi

STAGING="$(mktemp -d)"
trap 'rm -rf "${STAGING}"' EXIT

cp -R "${APP_BUNDLE}" "${STAGING}/TokenPulse.app"
ln -s /Applications "${STAGING}/Applications"

rm -f "${DMG_PATH}"
hdiutil create -volname "TokenPulse" -srcfolder "${STAGING}" -ov -format UDZO -imagekey zlib-level=9 "${DMG_PATH}"
hdiutil verify "${DMG_PATH}"
echo "DMG ready at: ${DMG_PATH}"
