#!/bin/bash
# The wingbeat rig as a bare wireframe — joint chain only, no artwork — so the motion
# can be judged before any wing is drawn on top of it.
#
#   ./wingframe.sh                 live window (space pause, arrows speed, f fold, s sweep)
#   ./wingframe.sh out.png         static strip across one cycle + the wingtip trace
#
# Either way it prints the four checks from the spec: extended at the top of the
# stroke, elbow and wrist still through the downstroke, a fold-and-recover on the
# upstroke that takes less time than the downstroke, and a wingtip path that is a
# loop rather than a flat arc.
set -euo pipefail

TARGET="arm64-apple-macosx26.0"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="$ROOT/build/wingframe"

mkdir -p "$ROOT/build"
swiftc -O -target "$TARGET" -swift-version 5 \
  -framework SpriteKit -framework AppKit \
  -o "$BIN" "$ROOT/Sources/WingSkeleton.swift" "$ROOT/Tools/wingframe/main.swift"

exec "$BIN" "$@"
