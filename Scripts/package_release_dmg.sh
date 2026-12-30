#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="MCPPing"
VERSION="1.0.0"

DIST_DIR="$ROOT_DIR/dist"
BUILD_DIR="$ROOT_DIR/.build/xcode"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
STAGING_DIR="$DIST_DIR/dmg_staging"
DMG_OUT="$ROOT_DIR/$APP_NAME.dmg"

echo "==> Compiling $APP_NAME.app via Xcode (xcodebuild Release Universal)..."
xcodebuild \
    -project "$ROOT_DIR/MCPPing.xcodeproj" \
    -scheme "$APP_NAME" \
    -configuration Release \
    -derivedDataPath "$BUILD_DIR" \
    ARCHS="arm64 x86_64" \
    ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=YES \
    clean build

XCODE_BUILT_APP="$BUILD_DIR/Build/Products/Release/$APP_NAME.app"
if [[ ! -d "$XCODE_BUILT_APP" ]]; then
    echo "ERROR: Xcode build output not found at $XCODE_BUILT_APP" >&2
    exit 1
fi

rm -rf "$APP_BUNDLE" "$STAGING_DIR"
mkdir -p "$DIST_DIR"
cp -R "$XCODE_BUILT_APP" "$APP_BUNDLE"

echo "==> Verifying code signature on $APP_NAME.app..."
codesign --force --deep --options runtime --sign - "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "==> Staging DMG installer..."
mkdir -p "$STAGING_DIR"
cp -R "$APP_BUNDLE" "$STAGING_DIR/$APP_NAME.app"
ln -s /Applications "$STAGING_DIR/Applications"

if [[ -f "$ROOT_DIR/Assets/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Assets/AppIcon.icns" "$STAGING_DIR/.VolumeIcon.icns"
    SetFile -a C "$STAGING_DIR" 2>/dev/null || true
fi

rm -f "$DMG_OUT" "$DIST_DIR/$APP_NAME-$VERSION.dmg"

hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_OUT"

cp "$DMG_OUT" "$DIST_DIR/$APP_NAME-$VERSION.dmg"
rm -rf "$STAGING_DIR"

echo "==> Packaging complete!"
echo "    Xcode App Bundle : $APP_BUNDLE"
echo "    Installer DMG    : $DMG_OUT"
