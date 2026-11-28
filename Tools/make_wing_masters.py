#!/usr/bin/env python3
"""Generates the foreground and rear wing master SVGs.

Written to be a drop-in replacement for the artwork in the SpriteKit production
handoff: same 512x384 canvas, same shared pivot at (92,292), same group ids and
nesting, so `scripts/run_pipeline.sh` exports it unchanged and the rig needs no edit.

These are cartoon wings, not anatomical ones. The target is a single chunky white
mass with a few big scallops on its trailing edge — the shape reads instantly at 40
points, where a fanned set of feathers just closes up into a pale wedge.

So the "feathers" are deliberately fat, round-tipped lobes with bases packed close
together and heavy overlap: adjacent lobes merge into one silhouette and only their
tips show as scallops. Everything is geometry and gradients — no filters, no baked
shadows, no hidden guides.

    python3 Tools/make_wing_masters.py <outputDir>
"""
from __future__ import annotations
import math, sys
from pathlib import Path

CANVAS = (512, 384)
PIVOT = (92.0, 292.0)          # shared by every layer, per config/wing-rig.json


def feather(base, tip, base_w, mid_w, tip_r, bow=0.0):
    """A broad feather: wide through the middle, rounded at the tip.

    `bow` bends it sideways, which is what makes the primaries curve outward instead
    of radiating like spokes.
    """
    bx, by = base
    tx, ty = tip
    dx, dy = tx - bx, ty - by
    length = math.hypot(dx, dy) or 1.0
    dx, dy = dx / length, dy / length
    nx, ny = -dy, dx                                     # left-hand normal

    def at(t, off):
        return (bx + dx * length * t + nx * off + nx * bow * math.sin(math.pi * t),
                by + dy * length * t + ny * off + ny * bow * math.sin(math.pi * t))

    p_start = at(0.0, base_w)
    c1 = at(0.34, mid_w)
    c2 = at(0.80, mid_w * 0.74)
    tip_upper = at(0.97, tip_r * 0.52)
    tip_out = (tx + dx * tip_r * 0.85, ty + dy * tip_r * 0.85)
    tip_lower = at(0.97, -tip_r * 0.52)
    c3 = at(0.80, -mid_w * 0.62)
    c4 = at(0.34, -base_w * 0.92)
    p_end = at(0.0, -base_w * 0.85)

    return (f"M{p_start[0]:.1f} {p_start[1]:.1f} "
            f"C{c1[0]:.1f} {c1[1]:.1f},{c2[0]:.1f} {c2[1]:.1f},{tip_upper[0]:.1f} {tip_upper[1]:.1f} "
            f"Q{tip_out[0]:.1f} {tip_out[1]:.1f},{tip_lower[0]:.1f} {tip_lower[1]:.1f} "
            f"C{c3[0]:.1f} {c3[1]:.1f},{c4[0]:.1f} {c4[1]:.1f},{p_end[0]:.1f} {p_end[1]:.1f} Z")


def lerp(a, b, t):
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)


def fan(count, base_from, base_to, tip_from, tip_to, base_w, mid_w, tip_r, bow):
    out = []
    for i in range(count):
        t = 0.0 if count == 1 else i / (count - 1)
        out.append(feather(lerp(base_from, base_to, t), lerp(tip_from, tip_to, t),
                           base_w, mid_w, tip_r, bow))
    return out


_TOKEN = __import__("re").compile(r"[A-Za-z]|-?\d+(?:\.\d+)?")


def shifted(paths, dx, dy, scale=1.0):
    """The same shapes nudged out from under the topside, so the underside reads as
    a separate surface rather than a halo.

    Commands are lexed separately from numbers — in this path syntax the letter is
    glued to its first coordinate, so splitting on whitespace desynchronises the pairs.
    Every command used here (M, C, Q) takes coordinate pairs, and Z takes none.
    """
    moved = []
    for d in paths:
        out, pending = [], []
        for token in _TOKEN.findall(d):
            if token.isalpha():
                out.append(token)
                continue
            pending.append(float(token))
            if len(pending) == 2:
                x = (pending[0] - PIVOT[0]) * scale + PIVOT[0] + dx
                y = (pending[1] - PIVOT[1]) * scale + PIVOT[1] + dy
                out.append(f"{x:.1f} {y:.1f}")
                pending = []
        moved.append(" ".join(out))
    return moved


def build(kind: str) -> str:
    rear = kind == "rear"
    s = 0.88 if rear else 1.0            # slightly smaller; the mirror does the rest

    def P(x, y):
        """Scales about the pivot, so both wings hinge at the same point."""
        return (PIVOT[0] + (x - PIVOT[0]) * s, PIVOT[1] + (y - PIVOT[1]) * s)

    ink = "#3a4046" if rear else "#2c3035"
    edge = 6.0 if rear else 7.5
    lead = 8.0 if rear else 10.5                          # thicker leading edge

    # Three big lobes read as scallops; five read as a comb and vanish when small.
    primaries = fan(3 if rear else 3,
                    P(176, 252), P(222, 226), P(348, 152), P(424, 246),
                    34 * s, 52 * s, 44 * s, 16 * s)
    secondaries = fan(2 if rear else 3,
                      P(124, 286), P(170, 258), P(224, 218), P(286, 280),
                      30 * s, 46 * s, 38 * s, 10 * s)

    prim_under = shifted(primaries, 6 * s, 13 * s, 0.94)
    sec_under = shifted(secondaries, 5 * s, 10 * s, 0.94)

    def group(gid, body):
        return f'    <g id="{gid}">\n{body}\n    </g>\n'

    def paths(ds, fill, stroke_width):
        return "\n".join(
            f'      <path d="{d}" fill="{fill}" stroke="{ink}" '
            f'stroke-width="{stroke_width:.1f}" stroke-linejoin="round"/>' for d in ds)

    sx, sy = PIVOT
    # A big rounded shoulder, sat squarely on the pivot so it never looks detached.
    rx, ry = 44 * s, 40 * s
    shoulder = (f"M{sx - rx * 0.75:.1f} {sy + ry * 0.55:.1f} "
                f"C{sx - rx:.1f} {sy - ry * 0.35:.1f},{sx - rx * 0.35:.1f} {sy - ry:.1f},"
                f"{sx + rx * 0.45:.1f} {sy - ry * 0.92:.1f} "
                f"C{sx + rx * 1.25:.1f} {sy - ry * 0.8:.1f},{sx + rx * 1.45:.1f} {sy - ry * 0.05:.1f},"
                f"{sx + rx * 0.95:.1f} {sy + ry * 0.5:.1f} "
                f"C{sx + rx * 0.5:.1f} {sy + ry:.1f},{sx - rx * 0.2:.1f} {sy + ry * 1.02:.1f},"
                f"{sx - rx * 0.75:.1f} {sy + ry * 0.55:.1f} Z")

    a0 = P(102, 278)
    arm = (f"M{a0[0]:.1f} {a0[1]:.1f} "
           f"C{P(132, 250)[0]:.1f} {P(132, 250)[1]:.1f},{P(168, 230)[0]:.1f} {P(168, 230)[1]:.1f},"
           f"{P(202, 220)[0]:.1f} {P(202, 220)[1]:.1f} "
           f"C{P(216, 216)[0]:.1f} {P(216, 216)[1]:.1f},{P(218, 234)[0]:.1f} {P(218, 234)[1]:.1f},"
           f"{P(200, 240)[0]:.1f} {P(200, 240)[1]:.1f} "
           f"C{P(168, 252)[0]:.1f} {P(168, 252)[1]:.1f},{P(136, 270)[0]:.1f} {P(136, 270)[1]:.1f},"
           f"{P(116, 286)[0]:.1f} {P(116, 286)[1]:.1f} Z")

    # One smooth covert sheet over the joints, no internal lines.
    covert = (f"M{P(84, 302)[0]:.1f} {P(84, 302)[1]:.1f} "
              f"C{P(88, 242)[0]:.1f} {P(88, 242)[1]:.1f},{P(140, 206)[0]:.1f} {P(140, 206)[1]:.1f},"
              f"{P(208, 200)[0]:.1f} {P(208, 200)[1]:.1f} "
              f"C{P(254, 196)[0]:.1f} {P(254, 196)[1]:.1f},{P(264, 244)[0]:.1f} {P(264, 244)[1]:.1f},"
              f"{P(220, 260)[0]:.1f} {P(220, 260)[1]:.1f} "
              f"C{P(168, 278)[0]:.1f} {P(168, 278)[1]:.1f},{P(126, 292)[0]:.1f} {P(126, 292)[1]:.1f},"
              f"{P(108, 308)[0]:.1f} {P(108, 308)[1]:.1f} "
              f"C{P(96, 320)[0]:.1f} {P(96, 320)[1]:.1f},{P(80, 318)[0]:.1f} {P(80, 318)[1]:.1f},"
              f"{P(84, 302)[0]:.1f} {P(84, 302)[1]:.1f} Z")

    top = "featherTopRear" if rear else "featherTop"
    under = "featherUnderRear" if rear else "featherUnder"
    root = "rootFillRear" if rear else "rootFill"

    body = ""
    body += group("wing-root",
                  f'      <path d="{shoulder}" fill="url(#{root})" stroke="{ink}" '
                  f'stroke-width="{lead:.1f}" stroke-linejoin="round"/>')
    body += group("upper-arm",
                  f'      <path d="{arm}" fill="url(#{top})" stroke="{ink}" '
                  f'stroke-width="{lead:.1f}" stroke-linejoin="round"/>')
    body += group("secondary-underside", paths(sec_under, f"url(#{under})", edge))
    body += group("secondary-feathers", paths(secondaries, f"url(#{top})", edge))
    body += group("primary-underside", paths(prim_under, f"url(#{under})", edge))
    body += group("primary-feathers", paths(primaries, f"url(#{top})", edge))
    body += group("coverts",
                  f'      <path d="{covert}" fill="url(#{top})" stroke="{ink}" '
                  f'stroke-width="{edge:.1f}" stroke-linejoin="round"/>')

    # Rear sits darker so it reads as the far side without a separate palette in code.
    tops = ("#e8ecef", "#cdd4da", "#8e979f") if rear else ("#ffffff", "#f4f7f9", "#b9c1c9")
    unders = ("#98a0a8", "#5f676f") if rear else ("#b9c0c7", "#767e86")
    roots = ("#eef1f4", "#969fa7") if rear else ("#ffffff", "#a7afb7")

    # Mirror about the pivot for the far wing; the pivot itself is unmoved, so both
    # wings still hinge on exactly the same point.
    master_transform = f"translate({PIVOT[0] * 2:.0f} 0) scale(-1 1)" if rear else ""

    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{CANVAS[0]}" height="{CANVAS[1]}" viewBox="0 0 {CANVAS[0]} {CANVAS[1]}">
  <title>{'Rear' if rear else 'Foreground'} Wing Master</title>
  <desc>Broad cartoon angel wing. Shared pivot {PIVOT[0]:.0f},{PIVOT[1]:.0f}. Geometry and gradients only.</desc>
  <defs>
    <linearGradient id="{top}" x1="0.1" y1="0" x2="0.7" y2="1">
      <stop offset="0" stop-color="{tops[0]}"/>
      <stop offset="0.58" stop-color="{tops[1]}"/>
      <stop offset="1" stop-color="{tops[2]}"/>
    </linearGradient>
    <linearGradient id="{under}" x1="0.1" y1="0" x2="0.6" y2="1">
      <stop offset="0" stop-color="{unders[0]}"/>
      <stop offset="1" stop-color="{unders[1]}"/>
    </linearGradient>
    <linearGradient id="{root}" x1="0.15" y1="0" x2="0.85" y2="1">
      <stop offset="0" stop-color="{roots[0]}"/>
      <stop offset="1" stop-color="{roots[1]}"/>
    </linearGradient>
  </defs>

  <g id="wing-master" transform="{master_transform}">
{body}  </g>
</svg>
"""


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    out.mkdir(parents=True, exist_ok=True)
    for kind, name in (("foreground", "foreground-wing-master.svg"),
                       ("rear", "rear-wing-master.svg")):
        (out / name).write_text(build(kind))
        print(f"  wrote {out / name}")


if __name__ == "__main__":
    main()
