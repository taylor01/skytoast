#!/bin/bash
# Exercise the installed .saver: principal class, zero-size init frame, and repeated
# preview activate/deactivate cycles. Run ./build.sh first.
#
#   ./verify.sh       20 cycles
#   ./verify.sh 50    50 cycles
set -euo pipefail

TARGET="arm64-apple-macosx26.0"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="$ROOT/build/skytoast-verify"

mkdir -p "$ROOT/build"

swiftc \
  -target "$TARGET" \
  -swift-version 5 \
  -framework ScreenSaver -framework AppKit \
  -o "$BIN" \
  "$ROOT/Tools/cycletest.swift"

exec "$BIN" "$@"
