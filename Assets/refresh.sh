#!/bin/bash
# Rebuilds Assets/classic-olive from the delivered artwork pack.
#
# Two distinct problems get fixed here, and mixing them up damages the artwork:
#
#   cleanassets  removes an opaque backing rectangle. The wing cutouts have one; the
#                body does NOT. Run it on the body and the flood walks through the
#                chrome oval and the lid and hollows them out.
#   fillholes    closes transparent holes punched inside the artwork. The body needs
#                it — its lever, lever groove and slot interiors were keyed out with
#                the background, so stars showed through the toaster.
#   closecracks  closes thin transparent SEAMS between panels — the outline of the
#                chrome side plate, and the join under the lid. fillholes cannot see
#                these: they run out to the silhouette, so the background flood
#                reaches down them and they never count as enclosed.
#
# Usage: Assets/refresh.sh /path/to/flying_toaster_pack
set -euo pipefail

PACK="${1:?usage: refresh.sh /path/to/flying_toaster_pack}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/Assets/classic-olive"
BIN="$ROOT/build"

mkdir -p "$OUT" "$BIN"
swiftc -O -o "$BIN/cleanassets" "$ROOT/Tools/cleanassets.swift"
swiftc -O -o "$BIN/fillholes" "$ROOT/Tools/fillholes.swift"
swiftc -O -o "$BIN/closecracks" "$ROOT/Tools/closecracks.swift"

# Wings: strip the backing block, then close any holes the strip exposed.
for side in near far; do
  "$BIN/cleanassets" "$PACK/assets/wings/angel_$side.png" "$BIN/wing-$side.tmp.png"
  "$BIN/fillholes" "$BIN/wing-$side.tmp.png" "$BIN/wing-$side.holes.png"
  "$BIN/closecracks" "$BIN/wing-$side.holes.png" "$OUT/wing-$side.png"
  rm -f "$BIN/wing-$side.holes.png"
  rm -f "$BIN/wing-$side.tmp.png"
done

# Body: already cut correctly, so only the interior transparency needs closing —
# first the enclosed holes, then the seams between panels that fillholes leaves behind.
"$BIN/fillholes" "$PACK/assets/bodies/classic_olive.png" "$BIN/body.tmp.png"
"$BIN/closecracks" "$BIN/body.tmp.png" "$OUT/body.png"
rm -f "$BIN/body.tmp.png"

echo "refreshed $OUT"
