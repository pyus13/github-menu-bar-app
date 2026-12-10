#!/bin/bash
set -euo pipefail

VERSION="${1:-2.0.0}"
BUILD_NUMBER="${2:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$PROJECT_DIR"

echo "Building GitHub PR Menu Bar v${VERSION} (${BUILD_NUMBER})..."

rm -rf build
rm -f GitHubPRMenuBar*.dmg

xcodebuild \
  -project GitHubPRMenuBar.xcodeproj \
  -scheme GitHubPRMenuBar \
  -configuration Release \
  -derivedDataPath ./build \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="${VERSION}" \
  CURRENT_PROJECT_VERSION="${BUILD_NUMBER}" \
  CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:--}" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=YES \
  clean build

APP_PATH="./build/Build/Products/Release/GitHubPRMenuBar.app"
if [ ! -d "$APP_PATH" ]; then
  echo "Error: App not found at $APP_PATH"
  exit 1
fi

DMG_NAME="GitHubPRMenuBar-v${VERSION}.dmg"
TMP_DMG_DIR="./build/dmg_temp"
mkdir -p "$TMP_DMG_DIR"
cp -R "$APP_PATH" "$TMP_DMG_DIR/"

if command -v create-dmg >/dev/null 2>&1; then
  create-dmg \
    --volname "GitHub PR Menu Bar" \
    --window-pos 200 120 \
    --window-size 600 400 \
    --icon-size 100 \
    --icon "GitHubPRMenuBar.app" 175 190 \
    --app-drop-link 425 190 \
    --no-internet-enable \
    "$DMG_NAME" \
    "$TMP_DMG_DIR"
else
  ln -s /Applications "$TMP_DMG_DIR/Applications"
  hdiutil create \
    -volname "GitHub PR Menu Bar" \
    -srcfolder "$TMP_DMG_DIR" \
    -ov -format UDZO \
    "$DMG_NAME"
fi

rm -rf "$TMP_DMG_DIR"

echo ""
echo "Build complete: $DMG_NAME"
echo "Install locally: cp -R \"$APP_PATH\" /Applications/"
