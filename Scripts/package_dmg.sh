#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/build}"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
APP_BUNDLE="$BUILD_DIR/FrogBuddy.app"
DMG_OUT="${DMG_OUT:-$DIST_DIR/FrogBuddy.dmg}"

if [[ ! -d "$APP_BUNDLE" ]]; then
  "$ROOT_DIR/Scripts/build.sh"
fi

mkdir -p "$DIST_DIR"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

cp -R "$APP_BUNDLE" "$STAGE_DIR/FrogBuddy.app"
ln -s /Applications "$STAGE_DIR/Applications"
cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$STAGE_DIR/.VolumeIcon.icns"

rm -f "$DMG_OUT"
hdiutil create -volname "FrogBuddy" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_OUT" >/dev/null
echo "==> Created DMG installer: $DMG_OUT ($(du -h "$DMG_OUT" | awk '{print $1}'))"
