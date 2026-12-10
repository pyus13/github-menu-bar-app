#!/bin/bash
set -euo pipefail

REPO="pyus13/github-menu-bar-app"
APP_NAME="GitHubPRMenuBar.app"
INSTALL_DIR="/Applications"

echo "Installing GitHub PR Menu Bar..."

# Prefer latest GitHub Release zip if published; otherwise build from source.
LATEST_ZIP_URL="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" 2>/dev/null \
  | grep -Eo 'https://[^"]+\.zip' | head -n 1 || true)"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

if [ -n "$LATEST_ZIP_URL" ]; then
  echo "Downloading latest release from GitHub..."
  curl -fsSL "$LATEST_ZIP_URL" -o "$TMP_DIR/app.zip"
  ditto -xk "$TMP_DIR/app.zip" "$TMP_DIR/extracted"
  APP_SRC="$(find "$TMP_DIR/extracted" -maxdepth 2 -name "$APP_NAME" -type d | head -n 1)"
else
  echo "No published release archive found — building from source..."
  if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "Error: Xcode Command Line Tools / Xcode are required to build from source."
    exit 1
  fi
  git clone --depth 1 "https://github.com/${REPO}.git" "$TMP_DIR/repo"
  xcodebuild \
    -project "$TMP_DIR/repo/GitHubPRMenuBar.xcodeproj" \
    -scheme GitHubPRMenuBar \
    -configuration Release \
    -derivedDataPath "$TMP_DIR/build" \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=YES \
    build
  APP_SRC="$TMP_DIR/build/Build/Products/Release/$APP_NAME"
fi

if [ -z "${APP_SRC:-}" ] || [ ! -d "$APP_SRC" ]; then
  echo "Error: Failed to locate $APP_NAME."
  exit 1
fi

pkill -x GitHubPRMenuBar 2>/dev/null || true
rm -rf "${INSTALL_DIR}/${APP_NAME}"
cp -R "$APP_SRC" "${INSTALL_DIR}/${APP_NAME}"
xattr -dr com.apple.quarantine "${INSTALL_DIR}/${APP_NAME}" 2>/dev/null || true

echo "Installed to ${INSTALL_DIR}/${APP_NAME}"
open "${INSTALL_DIR}/${APP_NAME}"
