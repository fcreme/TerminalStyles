#!/usr/bin/env python3
"""Render the octopus style's background: ascii-magic-art's octopus piece,
drawn in its halftone-dots look, as a GIF.

    python3 scripts/make-octopus-gif.py OUT.gif [--check] [--still OUT.png]

The GIF goes on the gifs branch as octopus.gif, never on main. --check also
proves the loop is seamless, the frame is the window's 5:3 shape, every
colour the painter draws keeps its own entry in the GIF's palette and the
file is under the repo's image limit; --still writes frame 0 as the GIF holds
it (Terminal.app shows only that frame).

Needs Pillow, and a monospace font (Menlo, DejaVu Sans Mono or JetBrains
Mono) for the characters the dot look leaves as text: the suckers, the
bubbles, the coral, the weed and the pebbles in the sand.

The scene is a port of pieces/octopus.js from ascii-magic-art
(https://github.com/kailashsr38/ascii-magic-art). Its helpers from lib/kit.js
and its halftone-dots painter from runtime/canvas.js and runtime/glyphs.js
are ported in scripts/asciimagic.py, which this script imports and shares
with scripts/make-christmas-gif.py. That code is under the MIT License,
reproduced here as it requires:

    MIT License

    Copyright (c) 2026 ASCII Magic (ascii-magic.com)

    Permission is hereby granted, free of charge, to any person obtaining a copy
    of this software and associated documentation files (the "Software"), to deal
    in the Software without restriction, including without limitation the rights
    to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
    copies of the Software, and to permit persons to whom the Software is
    furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all
    copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
    OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
    SOFTWARE.
"""
import math, os, sys

# Under python3 -I the script's own folder is not on sys.path.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from asciimagic import (Dim, Look, LOWER_HALF, SH, Grid, clamp, dim_factor, fbm,  # noqa: E402
                        gradient, is_shade, main, noise2, rng, whole_cycles)

# ---------------------------------------------------------------- the frame
# The piece is 86 x 36. 108 columns make the frame the terminal window's 5:3
# at the piece's 0.602 cell, with reef either side of the octopus rather than
# black bars, and TOP more rows of water above it keep the octopus's crown in
# the frame when a wide window crops the top and bottom. The scene is drawn
# relative to the centre column and TOP, so everything lands where the piece
# puts it.
COLS, ROWS, TOP = 108, 39, 3
BED = 30 + TOP                        # the sand's first row
W, H = 900, 540
FPS = 10                              # see LOOK: 15 and 12 were too big
PERIOD = 12.0                         # seconds in one loop
SS = 2                                # supersampling, for round dots

# ---------------------------------------------------------------- the loop
# The piece's motion never repeats, so a GIF of it jumps where it restarts.
# Every rate below is the piece's own, moved to the nearest value that makes a
# whole number of cycles in PERIOD, so the frame at t = PERIOD is frame 0:
#   weed sway 1.3 -> 1.05 rad/s (-19%), bob 1.1 -> 1.05 (-5%),
#   side-to-side sway 0.4 -> 0.52 (+31%), breathing 2.2 -> 2.09 (-5%),
#   arm wave 2.1 -> 2.09 (-0.3%), arm curl 0.8 -> 1.05 (+31%),
#   bubble wobble 3 -> 3.14 (+5%),
#   each bubble's rise (0.15..0.35 trips/s) to a whole number of trips in
#   PERIOD, between -17% and +19% for these 14 bubbles.
# A 12 s loop keeps the largest change to a third: at 8 s the sway would run
# twice as fast, and 16 s costs a third more frames for a 9% fit.
# The water's slow noise drift (0.05/s) would move on a small circle instead
# of a line, at the same speed, but it is held still to save bytes (see
# LOOK). The light rays move too slowly to loop (a whole cycle in PERIOD is
# 2.6 times the piece's 0.2 rad/s), so they hold still too.
OMEGA = 2 * math.pi / PERIOD
WEED_RATE = whole_cycles(1.3, PERIOD)
BOB_RATE = whole_cycles(1.1, PERIOD)
SWAY_RATE = whole_cycles(0.4, PERIOD)
BREATHE_RATE = whole_cycles(2.2, PERIOD)
WAVE_RATE = whole_cycles(2.1, PERIOD)
CURL_RATE = whole_cycles(0.8, PERIOD)
WOBBLE_RATE = whole_cycles(3, PERIOD)
WATER_DRIFT = 0.0                     # 0.05 * PERIOD / (2 * pi) lets the water move
RAY_PHASE = 5.75                      # rays left and right of the octopus's head
T0 = 6.0                              # frame 0: centred, arms spread (Terminal.app shows only it)

# ---------------------------------------------------------------- the palette
# The piece's own palette, in its order; each name is the group's first index.
PAL = []


def _add(colours):
    at = len(PAL)
    PAL.extend(colours)
    return at


def _twin(hx):
    """hx with the lowest bit of its blue flipped: the same colour to the eye,
    a different colour to a Dim, which finds its cells by colour."""
    return hx[:5] + '%02x' % (int(hx[5:7], 16) ^ 1)


SEA = _add(gradient(['#031428', '#06223e', '#0a3456', '#104a70', '#1a6488', '#2a80a0'], 12))
SAND = _add(gradient(['#3a3424', '#5a5034', '#7a6c48', '#9a8a5e'], 6))
ROCK = _add(gradient(['#1a1e24', '#2e343c', '#464e56'], 3))
WEED = _add(gradient(['#1a4a2a', '#2a6a34', '#3e8a40'], 3))
CORAL = _add(['#e05a7a', '#f08a5a', '#c84aa0'])
SKIN = _add(gradient(['#5a0e10', '#8a1a16', '#b8301e', '#d8502a', '#ee783c', '#f8a060'], 12))
# The piece draws the mantle and the arms in the same shades. The mantle and
# its eyelids use a twin of them here, so its dim (see LOOK) can find the
# mantle wherever it bobs to without reaching the arms (check_arms).
MANTLE = _add([_twin(hx) for hx in PAL[SKIN:SKIN + 12]])
SUCK = _add(['#f4c0a0', '#ffe0cc'])
EYE = _add(['#fff4dc', '#0a0604'])
BUB = _add(['#8ad0e4', '#e0f8ff'])

# The glyphs the piece draws beyond SH, as code points so this file stays ASCII.
DEGREE = chr(0x00B0)


# ---------------------------------------------------------------- the scene
def make_scene(cols=COLS, rows=ROWS):
    """The piece's create(): fixed layout from rng(29), then a draw for time t."""
    g = Grid(cols, rows)
    cx = cols // 2
    ox = cx - 43                      # the piece's column 0
    bed = BED
    r = rng(29)
    weeds = [(math.floor(r() * cols), 4 + math.floor(r() * 6), r() * 2 * math.pi) for _ in range(9)]
    bubbles = [(r(), 0.15 + r() * 0.2, r() * 2 * math.pi) for _ in range(14)]
    bubbles = [(bx, max(1, round(sp * PERIOD)) / PERIOD, ph) for bx, sp, ph in bubbles]

    def disc(dx0, dy0, rad, key):
        for y in range(math.floor(dy0 - rad), math.floor(dy0 + rad) + 1):
            for x in range(math.floor(dx0 - rad * 2), math.floor(dx0 + rad * 2) + 1):
                d = math.hypot((x - dx0) / 2, y - dy0) / rad
                if d <= 1:
                    g.set(x, y, SH[3] if d > 0.75 else SH[4], key(d, x, y))

    def draw(t):
        g.clear()
        # the water, with light rays from the upper left
        wx0, wy0 = WATER_DRIFT * math.cos(OMEGA * t), WATER_DRIFT * math.sin(OMEGA * t)
        for y in range(rows):
            yp = y - TOP
            for x in range(cols):
                xp = x - ox
                ray = 0.12 * (1 - y / rows) if math.sin((xp - yp * 0.6) * 0.14 + RAY_PHASE) > 0.8 else 0
                n = fbm(xp * 0.05 + wx0, yp * 0.12 + wy0, 3, 2)
                v = clamp(0.85 - (y / rows) * 0.6 + ray + (n - 0.5) * 0.3)
                g.set(x, y, SH[2] if ray else SH[2 + min(2, math.floor(n * 3))], SEA + min(11, math.floor(v * 12)))
        # the sand
        for y in range(bed, rows):
            for x in range(cols):
                n = noise2((x - ox) * 0.3, (y - TOP) * 0.7, 5)
                g.set(x, y, 'o' if n > 0.7 else SH[3] if n > 0.4 else SH[4],
                      SAND + min(5, math.floor(n * 4 + (rows - y) * 0.3)))
        # two rocks
        for rx, rw in ((10, 7), (70, 9)):
            rx += ox
            for y in range(bed - 4, bed + 1):
                for x in range(rx - rw, rx + rw + 1):
                    d = math.hypot((x - rx) / rw, (y - bed) / 4)
                    if d < 1:
                        g.set(x, y, SH[3] if d > 0.8 else SH[4],
                              ROCK + min(2, math.floor((1 - d) * 2 + (1 if y < bed - 2 else 0))))
        # three corals
        for kx, k in ((18, 0), (62, 1), (78, 2)):
            for j in range(4):
                g.text(kx + ox - 2 + (j % 2), bed - 1 - j, 'Y' if j % 2 else '\\|/', CORAL + k)
        # weed
        for wx, h, ph in weeds:
            for k in range(h):
                g.set(wx + math.sin(t * WEED_RATE + ph + k * 0.4) * k * 0.25, bed - k,
                      '(' if k % 2 else ')', WEED + min(2, k >> 1))
        # the octopus: it bobs, sways and breathes
        bob = math.sin(t * BOB_RATE) * 0.8
        mx, my = cx + math.sin(t * SWAY_RATE) * 3, 10 + TOP + bob
        breathe = 1 + math.sin(t * BREATHE_RATE) * 0.04
        arms = []
        for i in range(8):
            base = math.pi * (0.06 + 0.88 * (i / 7))
            x, y = mx + math.cos(base) * 8, my + 5 + math.sin(base) * 1.5
            pts = []
            n_pts = 24
            for s in range(n_pts):
                u = s / n_pts
                a = (base + math.sin(u * 3.2 - t * WAVE_RATE + i * 0.9) * 0.7 * u
                     + (-1 if i < 4 else 1) * u ** 3 * 2.2 * (0.6 + 0.4 * math.sin(t * CURL_RATE + i)))
                x += math.cos(a) * 1.7
                y += math.sin(a) * 0.85
                pts.append((x, y, 1.6 * (1 - u) + 0.35, a))
            arms.append((pts, i % 2 == 1))
        # the far arms first, then the near ones over them
        for far in (True, False):
            for pts, arm_far in arms:
                if arm_far != far:
                    continue
                for k in range(len(pts) - 1, -1, -1):
                    x, y, rad, a = pts[k]
                    disc(x, y, rad, lambda d, xx, yy, y=y: SKIN + max(0, min(11, math.floor(
                        (0.4 if far else 0.7) * 12 - d * 3 - (yy - y) * 0.6))))
                    if k % 2 == 0 and k < len(pts) - 3:
                        g.set(x - math.sin(a) * rad * 1.2, y + math.cos(a) * rad * 0.6, 'o',
                              SUCK + (0 if far else 1))
        # the mantle, lit from above
        for y in range(math.floor(my - 9 * breathe), math.floor(my + 6) + 1):
            for x in range(math.floor(mx - 26), math.floor(mx + 26) + 1):
                dx, dy = (x - mx) / (12 * breathe), (y - my + 1.5) / (8 * breathe)
                dd = dx * dx + dy * dy * (1.6 if dy > 0 else 1)
                if dd > 1:
                    continue
                spot = noise2((x - ox) * 0.5, (y - TOP) * 0.9, 7) > 0.72
                lit = clamp(0.8 - dy * 0.35 - dx * 0.15 + math.sqrt(1 - dd) * 0.25 - (0.25 if spot else 0))
                g.set(x, y, SH[3] if spot else SH[4], MANTLE + min(11, math.floor(lit * 12)))
        # the eyes
        for ex in (mx - 6, mx + 6):
            for dx in range(-2, 3):
                g.set(ex + dx, my + 3, SH[4], EYE)
            for dx in (-1, 0, 1):
                g.set(ex + dx, my + 3, SH[4], EYE + 1)
            g.text(ex - 2, my + 2, LOWER_HALF * 5, MANTLE + 9)
        # bubbles rising from it
        for bx, sp, ph in bubbles:
            a = (t * sp + bx) % 1
            y = my - 2 - a * (my - TOP + 2)
            g.set(mx + 13 + math.sin(t * WOBBLE_RATE + ph) + a * 6, y, 'o' if a > 0.5 else DEGREE,
                  BUB + (1 if a > 0.5 else 0))
        return g
    return draw


# Text over it. At the style's 0.45 opacity, red text kept 3:1 against the
# brightest tenth of what is behind it -- christmas's bar for its ground --
# in under a third of a 1200 x 680 window's spots over the mantle and four
# fifths of those over the sand, and blue in a third of those across the top
# right, where the water is lit brightest: the mantle is a solid field of dots
# in red's own hue, and the sand's brightest grains are 'o' characters, which
# a dim of dots alone never reached. So the mantle is drawn MANTLE_DIM darker
# wherever it bobs to, the sand, characters too, SAND_DIM darker, and the
# water SEA_DIM darker at every depth, so no band shows where a dim would
# start. The arms stay as the piece draws them -- text over them keeps 3:1
# almost everywhere -- and so do the eyes, suckers and bubbles. The mantle has
# its own twin shades (MANTLE) for this: a dim of the skin's shades by rows
# reached the arms that curl up past the mantle, and drew a line across every
# arm that crossed its last row.
MANTLE_DIM, SAND_DIM, SEA_DIM = 0.45, 0.5, 0.35

# The size. Far more of this piece moves than of the christmas tree: 58% of
# the grid's cells change during the loop, most of them under the arms. At
# christmas's 960 x 576, the design's ladder to the repo's 2 MB limit was
# 15 fps (2,700,785 bytes), 12 fps (2,458,704), 10 fps (2,277,512), then the
# water held still (2,207,256): the water is 3% of the bytes, not the 30% it
# is of the site's own export. A smaller frame brought it under -- the same
# 5:3 and the same grid of dots, which the terminal scales up a little more:
# the finished background is 1,883,128 bytes at 900 x 540, against 2,136,684
# at 960 x 576 (and 2,018,524 at 900 x 540 and 12 fps). Smaller still is not
# smaller in step: 12 fps with the water moving was 2,169,790 bytes at
# 900 x 540 but 2,279,191 at 800 x 480.
LOOK = Look(COLS, ROWS, W, H, FPS, PERIOD, T0, PAL, ss=SS,
            dims=(Dim(frozenset(PAL[MANTLE:MANTLE + 12]), 0, ROWS, MANTLE_DIM),
                  Dim(frozenset(PAL[SAND:ROCK]), BED, ROWS, SAND_DIM, True),
                  Dim(frozenset(PAL[SEA:SAND]), 0, ROWS, SEA_DIM)))


def check_arms(draw):
    """The mantle's dim must not reach the arms. They share the skin's shades,
    and an arm that curls up past the mantle would keep its suckers and lose
    the arm under them. No cell in the arms' shades is drawn darker, on any
    frame."""
    arms, mantle = set(range(SKIN, SKIN + 12)), set(range(MANTLE, MANTLE + 12))
    for i in range(LOOK.frame_count()):
        t = T0 + i / FPS
        g = draw(t)
        for k, co in enumerate(g.co):
            if co in arms or co in mantle:
                row = k // g.cols
                factor = dim_factor(LOOK, PAL[co], row, not is_shade(g.ch[k]))
                assert co in mantle or not factor, \
                    'an arm cell on row %d is drawn darker at t = %.1f' % (row, t)
                assert co in arms or factor == MANTLE_DIM, \
                    'a mantle cell on row %d is not drawn MANTLE_DIM darker at t = %.1f' % (row, t)
    print('arms: no arm cell is drawn darker on any frame, and every mantle cell is')


if __name__ == '__main__':
    main(LOOK, make_scene, __doc__.split('\n\n')[0], extra_checks=(check_arms,))
