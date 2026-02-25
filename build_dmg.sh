#!/bin/bash

set -e

echo "Building GitHub PR Menu Bar..."

# Navigate to project directory
cd "$(dirname "$0")"

# Clean previous builds
rm -rf build
rm -f GitHubPRMenuBar*.dmg

# Build the app
echo "Compiling application..."
xcodebuild -project GitHubPRMenuBar.xcodeproj \
  -scheme GitHubPRMenuBar \
  -configuration Release \
  -derivedDataPath ./build \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  clean build

echo "Build completed successfully!"

# Check if app was created
APP_PATH="./build/Build/Products/Release/GitHubPRMenuBar.app"
if [ ! -d "$APP_PATH" ]; then
    echo "Error: App not found at $APP_PATH"
    exit 1
fi

echo "Creating DMG..."

# Create a temporary directory for DMG contents
TMP_DMG_DIR="./build/dmg_temp"
mkdir -p "$TMP_DMG_DIR"

# Copy app to temp directory
cp -R "$APP_PATH" "$TMP_DMG_DIR/"

# Check if create-dmg is installed
if command -v create-dmg &> /dev/null; then
    echo "Using create-dmg to build installer..."
    create-dmg \
      --volname "GitHub PR Menu Bar" \
      --window-pos 200 120 \
      --window-size 600 400 \
      --icon-size 100 \
      --icon "GitHubPRMenuBar.app" 175 190 \
      --app-drop-link 425 190 \
      --no-internet-enable \
      "GitHubPRMenuBar-v1.0.0.dmg" \
      "$TMP_DMG_DIR"
else
    echo "create-dmg not found, using hdiutil..."
    # Create DMG using hdiutil (built-in macOS tool)
    hdiutil create -volname "GitHub PR Menu Bar" \
      -srcfolder "$TMP_DMG_DIR" \
      -ov -format UDZO \
      "GitHubPRMenuBar-v1.0.0.dmg"
fi

# Clean up
rm -rf "$TMP_DMG_DIR"

echo ""
echo "✅ Build completed successfully!"
echo "📦 DMG file: GitHubPRMenuBar-v1.0.0.dmg"
echo ""
echo "To install:"
echo "1. Open GitHubPRMenuBar-v1.0.0.dmg"
echo "2. Drag GitHubPRMenuBar.app to Applications folder"
echo "3. Right-click and select 'Open' (for first launch)"
echo "4. Enter your GitHub Personal Access Token"
echo ""
