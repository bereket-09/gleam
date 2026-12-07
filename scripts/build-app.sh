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
codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"
