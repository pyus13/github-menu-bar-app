#!/bin/bash
set -euo pipefail

REPO="pyus13/github-menu-bar-app"
APP_NAME="GitHubPRMenuBar.app"
INSTALL_DIR="/Applications"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "Installing GitHub PR Menu Bar..."

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

APP_SRC=""

# 1. If GitHub CLI is authenticated, try downloading the latest release zip (works for private repos too)
if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
  if gh release download -R "$REPO" --pattern '*.zip' -D "$TMP_DIR" 2>/dev/null; then
    ZIP_FILE="$(find "$TMP_DIR" -maxdepth 1 -name '*.zip' | head -n 1)"
    if [ -n "${ZIP_FILE:-}" ]; then
      ditto -xk "$ZIP_FILE" "$TMP_DIR/extracted"
      APP_SRC="$(find "$TMP_DIR/extracted" -maxdepth 2 -name "$APP_NAME" -type d | head -n 1 || true)"
    fi
  fi
fi

# 2. Otherwise try public GitHub Releases API
if [ -z "$APP_SRC" ]; then
  LATEST_ZIP_URL="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" 2>/dev/null \
    | grep -Eo 'https://[^"]+\.zip' | head -n 1 || true)"
  if [ -n "$LATEST_ZIP_URL" ]; then
    echo "Downloading latest release from GitHub..."
    curl -fsSL "$LATEST_ZIP_URL" -o "$TMP_DIR/app.zip"
    ditto -xk "$TMP_DIR/app.zip" "$TMP_DIR/extracted"
    APP_SRC="$(find "$TMP_DIR/extracted" -maxdepth 2 -name "$APP_NAME" -type d | head -n 1 || true)"
  fi
fi

# 3. Fall back to building from local checkout or cloning via gh/git
if [ -z "$APP_SRC" ]; then
  echo "No published release archive found — building from source..."
  if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "Error: Xcode is required to build from source."
    exit 1
  fi

  if [ -d "$SCRIPT_DIR/GitHubPRMenuBar.xcodeproj" ]; then
    SRC_DIR="$SCRIPT_DIR"
  elif command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    gh repo clone "$REPO" "$TMP_DIR/repo" -- --depth 1
    SRC_DIR="$TMP_DIR/repo"
  else
    git clone --depth 1 "https://github.com/${REPO}.git" "$TMP_DIR/repo"
    SRC_DIR="$TMP_DIR/repo"
  fi

  xcodebuild \
    -project "$SRC_DIR/GitHubPRMenuBar.xcodeproj" \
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
touch "${INSTALL_DIR}/${APP_NAME}"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${INSTALL_DIR}/${APP_NAME}" 2>/dev/null || true

echo "Installed to ${INSTALL_DIR}/${APP_NAME}"
open "${INSTALL_DIR}/${APP_NAME}"
