#!/bin/bash
# Run the scene in a normal window instead of as a screensaver — the fast way to
# check the procedural artwork while iterating.
#
#   ./preview.sh                        open an interactive window
#   ./preview.sh --design posed          ...showing only designs matching a name
#   ./preview.sh --artsheet              the sprites alone, in a window
#   ./preview.sh --artsheet out.png      ...rendered to a PNG instead
#   ./preview.sh --snapshot out.png [--delay 6]
set -euo pipefail

TARGET="arm64-apple-macosx26.0"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="$ROOT/build"
BIN="$BUILD/skytoast-preview"

mkdir -p "$BUILD"

swiftc \
  -target "$TARGET" \
  -swift-version 5 \
  -module-name SkyToastPreview \
  -O -whole-module-optimization \
  -framework ScreenSaver -framework SpriteKit -framework AppKit \
  -o "$BIN" \
  "$ROOT"/Sources/*.swift "$ROOT/Tools/main.swift"

exec "$BIN" "$@"
