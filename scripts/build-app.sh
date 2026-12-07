#!/bin/bash
# Builds dist/Gleam.app. Usage: scripts/build-app.sh [release|debug]
# JOBS limits parallel compile jobs to keep memory use low (default 2).
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
JOBS="${JOBS:-2}"

if [ ! -f Resources/AppIcon.icns ]; then
  swift scripts/make-icon.swift Resources/AppIcon.iconset
  iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns
  rm -rf Resources/AppIcon.iconset
fi

swift build -c "$CONFIG" -j "$JOBS"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Gleam"

APP=dist/Gleam.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Gleam"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# A stable identity keeps macOS permissions (Full Disk Access) across rebuilds.
# Create it once with scripts/make-signing-cert.sh; otherwise fall back to ad-hoc.
IDENTITY="Gleam Local Signing"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
  codesign --force --sign "$IDENTITY" "$APP" >/dev/null
else
  echo "warning: no \"$IDENTITY\" certificate; signing ad-hoc. macOS will forget permissions on every rebuild." >&2
  echo "         Run scripts/make-signing-cert.sh once to fix that." >&2
  codesign --force --sign - "$APP" >/dev/null
fi
echo "Built $APP"
