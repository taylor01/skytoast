#!/bin/bash
# The wing artwork rendered straight to a PNG, with no SpriteKit anywhere in the path.
#
#   ./wingsheet.sh                    -> build/wingsheet.png
#   ./wingsheet.sh out.png            -> somewhere else
#   ./wingsheet.sh out.png --design rigged
#
# This is the loop for iterating on Sources/WingSkin.swift. ./preview.sh --artsheet
# captures through SKView.texture(from:), which needs a live rendering view and hangs
# without one; this builds no view at all, so it works anywhere and takes about a second.
#
# It draws the eight poses from the design sheet at the same cycle fractions, so the two
# can be laid side by side and compared pose for pose.
set -euo pipefail

TARGET="arm64-apple-macosx26.0"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="$ROOT/build/wingsheet"

mkdir -p "$ROOT/build"
# The whole of Sources/ so the manifest is read by ToasterDesign.resolveWing, exactly as
# the screensaver reads it. SpriteKit is linked but never asked to render.
swiftc -O -target "$TARGET" -swift-version 5 \
  -framework ScreenSaver -framework SpriteKit -framework AppKit \
  -o "$BIN" "$ROOT"/Sources/*.swift "$ROOT/Tools/wingsheet/main.swift"

exec "$BIN" "$@"
