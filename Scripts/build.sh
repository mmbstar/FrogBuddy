#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/build}"
APP_BUNDLE="$BUILD_DIR/FrogBuddy.app"
BUNDLE_ID="${BUNDLE_ID:-com.frogbuddy.app}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
KEYCHAIN_PATH="${KEYCHAIN_PATH:-}"

echo "==> Building FrogBuddy ($BUNDLE_ID) into $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [[ "$BUNDLE_ID" != "com.frogbuddy.app" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$APP_BUNDLE/Contents/Info.plist"
fi

cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/"
cp "$ROOT_DIR/Resources/frog.png" "$APP_BUNDLE/Contents/Resources/"
cp -R "$ROOT_DIR/Resources/frog_parts" "$APP_BUNDLE/Contents/Resources/frog_parts"

swiftc -O -warnings-as-errors \
  -framework AppKit \
  -framework ApplicationServices \
  -framework QuartzCore \
  -framework SceneKit \
  -framework ModelIO \
  -framework Metal \
  -framework SwiftUI \
  -framework Combine \
  "$ROOT_DIR/Sources/FrogBuddy/main.swift" \
  "$ROOT_DIR/Sources/FrogBuddy/StudioUI.swift" \
  "$ROOT_DIR/Sources/FrogBuddy/PortalFX.swift" \
  -o "$APP_BUNDLE/Contents/MacOS/FrogBuddy"

echo "==> Signing with identity: $SIGN_IDENTITY"
if [[ -n "$KEYCHAIN_PATH" ]]; then
  codesign --force --deep --keychain "$KEYCHAIN_PATH" --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
  codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
fi

codesign --verify --deep --strict "$APP_BUNDLE"
echo "==> Build & signature verification succeeded: $APP_BUNDLE"
