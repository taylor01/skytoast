#!/bin/bash
# Build, sign and install the SkyToast screensaver.
#
# After a rebuild macOS may still be running the previous copy: the .saver binary is
# mmap'd by legacyScreenSaver, so the last step kills those processes. If a change
# still doesn't show up, toggle the selection in System Settings > Wallpaper away
# from SkyToast and back.
set -euo pipefail

NAME="SkyToast"
TARGET="arm64-apple-macosx26.0"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="$ROOT/build"
SAVER="$BUILD/$NAME.saver"
INSTALL_DIR="$HOME/Library/Screen Savers"

rm -rf "$SAVER"
mkdir -p "$SAVER/Contents/MacOS" "$SAVER/Contents/Resources"

# The bundle's "executable" is a dylib loaded by the screensaver host via dlopen.
swiftc \
  -target "$TARGET" \
  -swift-version 5 \
  -module-name "$NAME" \
  -emit-library \
  -O -whole-module-optimization \
  -framework ScreenSaver -framework SpriteKit -framework AppKit \
  -o "$SAVER/Contents/MacOS/$NAME" \
  "$ROOT"/Sources/*.swift

cp "$ROOT/Info.plist" "$SAVER/Contents/Info.plist"

# Toaster designs are discovered at runtime from Resources/Assets, so a new body is
# a folder drop rather than a code change.
cp -R "$ROOT/Assets" "$SAVER/Contents/Resources/Assets"

codesign --force --deep --sign - "$SAVER"

mkdir -p "$INSTALL_DIR"
rm -rf "$INSTALL_DIR/$NAME.saver"
cp -R "$SAVER" "$INSTALL_DIR/"

killall legacyScreenSaver 2>/dev/null || true
killall ScreenSaverEngine 2>/dev/null || true

echo "Installed $INSTALL_DIR/$NAME.saver"
