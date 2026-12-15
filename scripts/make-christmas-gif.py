#!/usr/bin/env python3
"""Render the christmas style's background: ascii-magic-art's christmas-tree
piece, drawn in its halftone-dots look, as a GIF.

    python3 scripts/make-christmas-gif.py OUT.gif [--check] [--still OUT.png]

The GIF goes on the gifs branch as christmas.gif, never on main. --check also
proves the loop is seamless, no two copies of a snow lane share a track, the
frame is the window's 5:3 shape, every colour the painter draws keeps its own
entry in the GIF's palette and the file is under the repo's image limit;
--still writes frame 0 as the GIF holds it (Terminal.app shows only that
frame).

Needs Pillow, and a monospace font with box-drawing and geometric shapes
(Menlo, DejaVu Sans Mono or JetBrains Mono) for the characters the dot look
leaves as text: the star, the lights, the snowflakes, the ribbons.

This is a port of three files of ascii-magic-art
(https://github.com/kailashsr38/ascii-magic-art): the scene from
pieces/christmas-tree.js, its helpers from lib/kit.js, and the halftone-dots
painter from runtime/canvas.js and runtime/glyphs.js. That code is under the
MIT License, reproduced here as it requires:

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
import argparse, math, os, sys
from PIL import Image, ImageChops, ImageDraw, ImageFont

# ---------------------------------------------------------------- the frame
# 38 rows as in the piece; 105 columns instead of 80, so the frame is the
# terminal window's 5:3 with night sky either side of the tree rather than
# black bars. The scene is drawn relative to its centre column, so the tree,
# star and presents land where the piece puts them.
COLS, ROWS = 105, 38
W, H = 960, 576
CW, CH = W / COLS, H / ROWS          # 9.14 x 15.16: the piece's 0.602 cell
FPS = 15
PERIOD = 8.0                          # seconds in one loop
# 0..1: how much darker the snow on the ground is drawn than the piece draws
# it (0 = as drawn). The prompt usually sits on a terminal's bottom rows, and
# those rows lie over the drifts. Applied to the dots' colour after the tone
# stretch: dimming the cells' values before it does not work, because each
# frame is stretched to its own brightest cells, so a darker ground lifts the
# whole tree instead (at 0.5 the tree came out more than twice as bright).
GROUND_DIM = 0.5
GROUND = 31                           # the piece's first row of snow
SS = 2                                # supersampling, for round dots

# ---------------------------------------------------------------- the loop
# The piece's motion never repeats, so a GIF of it jumps where it restarts.
# Every rate below is the piece's own, moved to the nearest value that makes a
# whole number of cycles in PERIOD, so the frame at t = PERIOD is frame 0:
#   star pulse 2.5 -> 2.36 rad/s (-6%), halo 3 -> 3.14 (+5%),
#   light-colour chase 0.7 -> 0.625 steps/s (-11%; 5 steps is one cycle),
#   garland shimmer 4 steps/s (already 32 per loop),
#   each light's twinkle (1..3 rad/s) to a multiple of 2*pi/PERIOD; this is
#   the largest change, up to a third for the slowest lights.
# The sky's slow noise drift (0.02/s) moves on a small circle instead of a line.
# Snow keeps the piece's fall speeds: see make_scene's flake lanes.
OMEGA = 2 * math.pi / PERIOD


def whole_cycles(rate, period=PERIOD):
    """The nearest angular rate (rad/s) with a whole number of cycles in period."""
    unit = 2 * math.pi / period
    return max(1, round(rate / unit)) * unit


STAR_RATE = whole_cycles(2.5)
HALO_RATE = whole_cycles(3)
CHASE_RATE = 5 / PERIOD
GARLAND_RATE = 4
SKY_DRIFT = 0.02 * PERIOD / (2 * math.pi)  # radius of the sky's circle
T0 = (math.pi / 2) / STAR_RATE              # frame 0: the star at full size

# ---------------------------------------------------------------- kit.js
M32 = 0xFFFFFFFF


def clamp(v, a=0.0, b=1.0):
    return a if v < a else b if v > b else v


def lerp(a, b, t):
    return a + (b - a) * t


def smooth(t):
    return t * t * (3 - 2 * t)


def js_round(v):
    return math.floor(v + 0.5)


def rng(seed=1):
    """mulberry32, bit for bit as kit.js runs it."""
    state = [seed & M32]

    def r():
        state[0] = (state[0] + 0x6D2B79F5) & M32
        t = state[0]
        t = ((t ^ (t >> 15)) * (t | 1)) & M32
        t = (t ^ ((t + (((t ^ (t >> 7)) * (t | 61)) & M32)) & M32)) & M32
        return ((t ^ (t >> 14)) & M32) / 4294967296
    return r


def hash2(x, y, s):
    h = int(x * 374761393 + y * 668265263 + s * 2147483647) & M32
    h = ((h ^ (h >> 13)) * 1274126177) & M32
    return ((h ^ (h >> 16)) & M32) / 4294967296


def noise2(x, y, seed=0):
    xi, yi = math.floor(x), math.floor(y)
    xf, yf = smooth(x - xi), smooth(y - yi)
    a, b = hash2(xi, yi, seed), hash2(xi + 1, yi, seed)
    c, d = hash2(xi, yi + 1, seed), hash2(xi + 1, yi + 1, seed)
    return lerp(lerp(a, b, xf), lerp(c, d, xf), yf)


def fbm(x, y, octaves=4, seed=0):
    v, amp, f, norm = 0.0, 0.5, 1.0, 0.0
    for i in range(octaves):
        v += amp * noise2(x * f, y * f, seed + i * 17)
        norm += amp
        amp *= 0.5
        f *= 2
    return v / norm


def gradient(stops, n=10):
    rgb = [[int(h[i:i + 2], 16) for i in (1, 3, 5)] for h in stops]
    out = []
    for i in range(n):
        t = (i / (n - 1)) * (len(rgb) - 1)
        j = min(len(rgb) - 2, math.floor(t))
        f = t - j
        c = [js_round(lerp(rgb[j][k], rgb[j + 1][k], f)) for k in range(3)]
        out.append('#%02x%02x%02x' % tuple(c))
    return out


# ---------------------------------------------------------------- the palette
SKY = gradient(['#040a18', '#0c1a36', '#1a2f5a', '#2c4a80'], 8)                         # 0..7
TREE = gradient(['#04200f', '#0b3a1a', '#145a28', '#1f7a36', '#3a9a4a', '#6cc46a'], 8)  # 8..15
SNOW = gradient(['#5a7096', '#9db2d4', '#d8e4f4', '#ffffff'], 6)                        # 16..21
NAMED = ['#ff3b3b', '#ffd23a', '#3ba0ff', '#4ae06a', '#ff6fd0',   # 22..26 lights on
         '#5a1a1a', '#5a4a14', '#163a5a', '#164a22', '#5a1a4a',   # 27..31 lights off
         '#fff4b0', '#ffe066', '#e0a020', '#5a3418', '#8a5a2a',   # 32..36 star white, star, gold, trunk dark, trunk
         '#c41e2e', '#1e5ac4', '#1e8a3a', '#ffcf4a', '#e6edf3']   # 37..41 boxes, ribbon, flake
PAL = SKY + TREE + SNOW + NAMED
SNOW_SET = set(SNOW)

# The glyphs the piece draws, as code points so this file stays ASCII.
SH = ' ' + ''.join(map(chr, (0x2591, 0x2592, 0x2593, 0x2588)))  # space, light/medium/dark shade, full block
LOWER_HALF, UPPER_HALF = chr(0x2584), chr(0x2580)
DOT_S, DOT_M, DOT_L = chr(0x00B7), chr(0x2022), chr(0x25CF)      # middle dot, bullet, black circle
DIAMOND = chr(0x25C6)
UP, DOWN, LEFT, RIGHT = chr(0x25B2), chr(0x25BC), chr(0x25C0), chr(0x25B6)
HLINE, VLINE, HEAVY_H, CROSS = chr(0x2500), chr(0x2502), chr(0x2501), chr(0x253C)
RISE, FALL = chr(0x2571), chr(0x2572)                            # the two diagonals


# ---------------------------------------------------------------- the scene
class Grid:
    def __init__(self, cols, rows):
        self.cols, self.rows = cols, rows
        self.ch = [' '] * (cols * rows)
        self.co = [None] * (cols * rows)

    def clear(self):
        self.ch = [' '] * (self.cols * self.rows)
        self.co = [None] * (self.cols * self.rows)

    def set(self, x, y, ch, co):
        x, y = math.floor(x), math.floor(y)
        if 0 <= x < self.cols and 0 <= y < self.rows:
            i = x + y * self.cols
            self.ch[i] = ch
            self.co[i] = co


def make_scene(cols=COLS, rows=ROWS):
    """The piece's create(): fixed layout from rng(3), then a draw for time t."""
    g = Grid(cols, rows)
    cx = cols // 2
    ox = cx - 40                      # the piece's own columns, for its noise
    tiers = [(7, 12, 1, 7), (10, 17, 3, 12), (15, 23, 5, 17), (21, 30, 7, 23)]

    def half_w(y):
        w = -1
        for ty, by, w0, w1 in tiers:
            if ty <= y <= by:
                w = max(w, w0 + (y - ty) / (by - ty) * (w1 - w0))
        return w

    r = rng(3)
    lights, baubles = [], []
    while len(lights) < 46:
        y = 8 + math.floor(r() * 22)
        x = cx + js_round((r() * 2 - 1) * 24)
        w = half_w(y)
        if w > 1 and abs(x - cx) < w - 0.5:
            lights.append((x, y, math.floor(r() * 5), r() * 6.28, 1 + r() * 2))
    while len(baubles) < 14:
        y = 10 + math.floor(r() * 20)
        x = cx + js_round((r() * 2 - 1) * 22)
        w = half_w(y)
        if w > 2 and abs(x - cx) < w - 1.5:
            baubles.append((x, y, 37 if r() < 0.5 else 34))
    lights = [(x, y, c, ph, whole_cycles(sp)) for x, y, c, ph, sp in lights]
    # Snow. A flake falling sp*2 rows a second comes back to where it was after
    # PERIOD only if it crosses the screen a whole number of times, which at
    # 8 s is at least 4.75 rows/s, far faster than the piece's slow flakes.
    # So each flake is a lane of copies spaced exactly one loop's fall apart:
    # at t + PERIOD copy j stands where copy j + 1 stood, and the screen is
    # the same. Sideways motion has to hand over the same way, so it repeats
    # over the lane's copies * PERIOD, not over one loop -- otherwise every
    # copy follows one track (see flake_at). Lanes are added until the screen
    # holds as many flakes as the piece's 70 in 80 columns.
    flakes, on_screen = [], 0.0
    while on_screen < 70 * cols / 80:
        x0, y0, sp, ph = r() * cols, r() * rows, 0.6 + r() * 1.4, r() * 6.28
        v = sp * 2
        gap = v * PERIOD
        copies = math.ceil(rows / gap) + 1
        # The piece sways at 0.8 rad/s, which is almost exactly one cycle a
        # loop. copies + 1 cycles over the lane is the nearest rate that puts
        # each copy 1/copies of a sway ahead of the one above it.
        drift = 2 * math.pi * (copies + 1) / (copies * PERIOD)
        flakes.append((x0, y0, sp, ph, v, gap, copies, drift))
        on_screen += rows / gap
    presents = [(cx - 21, 27, 9, 4, 37), (cx - 11, 28, 7, 3, 38),
                (cx + 10, 28, 8, 3, 39), (cx + 19, 26, 10, 5, 38)]

    def draw(t):
        g.clear()
        # sky with a halo around the star
        for y in range(GROUND):
            for x in range(cols):
                halo = math.exp(-math.hypot((x - cx) * 0.5, y - 4) / 5) * (0.8 + 0.2 * math.sin(t * HALO_RATE))
                n = fbm((x - ox) * 0.05 + SKY_DRIFT * math.cos(OMEGA * t),
                        y * 0.12 + SKY_DRIFT * math.sin(OMEGA * t), 3)
                v = clamp(0.2 + y / GROUND * 0.35 + (n - 0.5) * 0.4 + halo * 0.6)
                g.set(x, y, SH[1 + min(2, math.floor(v * 3))], min(7, math.floor(v * 8)))
        # snowy ground with drifts
        for y in range(GROUND, rows):
            for x in range(cols):
                drift = fbm((x - ox) * 0.08, y * 0.3, 3)
                v = clamp(0.35 + (y - GROUND) * 0.06 + (drift - 0.5) * 0.8)
                g.set(x, y, SH[2 + min(2, math.floor(v * 3))], 16 + min(5, math.floor(v * 6)))
        for x in range(cols):
            if fbm((x - ox) * 0.15, 3) > 0.5:
                g.set(x, GROUND - 1, LOWER_HALF, 19)
        # trunk
        for y in range(30, 33):
            for x in range(cx - 2, cx + 3):
                g.set(x, y, SH[3] if x == cx - 2 else SH[4], 35 if x == cx + 2 else 36)
        # the tree, lit from the upper left
        for y in range(7, 31):
            w = half_w(y)
            for x in range(math.ceil(cx - w), math.floor(cx + w) + 1):
                u = (x - cx) / max(1, w)
                n = fbm((x - ox) * 0.35, y * 0.7, 2)
                v = clamp(0.55 - u * 0.3 + (n - 0.5) * 0.7 - (0.1 if y % 6 == 0 else 0))
                edge = abs(x - cx) > w - 1
                g.set(x, y, SH[2] if edge else SH[2 + min(2, math.floor(v * 3))], 8 + min(7, math.floor(v * 8)))
        # snow on the tips of each tier
        for _, by, _, w1 in tiers:
            for x in range(cx - w1, cx + w1 + 1):
                if ((x - ox) * 7) % 5 < 2:
                    g.set(x, by, UPPER_HALF, 20)
        # gold bead garlands drooping across each tier
        for ty, by, _, _ in tiers[1:]:
            yy0 = ty + (by - ty) * 0.45
            for x in range(cx - 24, cx + 25):
                w = half_w(js_round(yy0))
                u = (x - cx) / w
                if abs(u) > 0.95:
                    continue
                y = js_round(yy0 + 1.6 * (1 - u * u) - u * 1.2)
                if abs(x - cx) < half_w(y) - 0.5:
                    g.set(x, y, DOT_M if (x - ox + math.floor(t * GARLAND_RATE)) % 2 else DOT_S, 34)
        for x, y, k in baubles:
            g.set(x, y, DOT_L, k)
        # twinkling lights, colours chasing
        for x, y, c, ph, sp in lights:
            s = math.sin(t * sp + ph)
            on = s > -0.2
            cc = (c + math.floor(t * CHASE_RATE)) % 5
            g.set(x, y, (DIAMOND if s > 0.7 else DOT_M) if on else DOT_S, (22 if on else 27) + cc)
        # the star
        L = 2 + js_round(1.5 + 1.5 * math.sin(t * STAR_RATE))
        g.set(cx, 3, UP, 33); g.set(cx - 1, 4, LEFT, 33); g.set(cx, 4, SH[4], 32); g.set(cx + 1, 4, RIGHT, 33)
        g.set(cx - 1, 5, RISE, 33); g.set(cx + 1, 5, FALL, 33); g.set(cx, 5, DOWN, 34)
        for i in range(2, L + 3):
            far = i > L
            g.set(cx - i, 4, DOT_S if far else HLINE, 34 if far else 33)
            g.set(cx + i, 4, DOT_S if far else HLINE, 34 if far else 33)
        if L > 2:
            g.set(cx, 2, VLINE, 33); g.set(cx - 2, 2, FALL, 34); g.set(cx + 2, 2, RISE, 34)
            g.set(cx - 2, 6, RISE, 34); g.set(cx + 2, 6, FALL, 34)
        if L > 3:
            g.set(cx, 1, DOT_S, 32)
        # presents
        for x, y, w, h, k in presents:
            for j in range(h):
                for i in range(w):
                    g.set(x + i, y + j, SH[3] if i == 0 else SH[4], k)
            mx = x + w // 2
            for j in range(h):
                g.set(mx, y + j, SH[4], 40)
            for i in range(w):
                g.set(x + i, y + 1, CROSS if i == mx - x else HEAVY_H, 40)
            g.set(mx - 1, y - 1, DIAMOND, 40); g.set(mx + 1, y - 1, DIAMOND, 40); g.set(mx, y - 1, DOT_L, 34)
        # falling snow
        for lane in flakes:
            sp = lane[2]
            for j in range(lane[6]):
                x, y = flake_at(lane, j, t, cols, rows)
                g.set(x, y, '*' if sp > 1.4 else DOT_M if sp > 1 else DOT_S, 41 if sp > 1 else 18)
        return g
    draw.flakes = flakes
    return draw


WANDER = 5                                # columns a lane's copies spread either side


def flake_at(lane, j, t, cols=COLS, rows=ROWS):
    """Where copy j of a snow lane is at time t. Everything here depends on
    j + t / PERIOD, taken over the lane's copies: at t + PERIOD copy j is where
    copy j + 1 was, and the last copy is where the first was. The sway is the
    piece's; the wander is a slow wind that spreads the copies apart."""
    x0, y0, sp, ph, v, gap, copies, drift = lane
    span = copies * gap                       # one lane, above the screen and on it
    y = (y0 + j * gap + v * t) % span - (span - rows)
    lap = 2 * math.pi * (j + t / PERIOD) / copies
    x = (x0 + math.sin(drift * t + ph + j * drift * PERIOD) * 1.5
         + math.sin(lap + ph) * WANDER + cols) % cols
    return x, y


def check_snow(draw):
    """Copies of a lane are one loop apart in time, so nothing forces them onto
    one track -- but if their sideways motion repeats every loop, they fall in
    the same column in step, and the snow reads as stacks of twins."""
    closest = None
    for lane in draw.flakes:
        for j in range(lane[6]):
            for k in range(j + 1, lane[6]):
                sep = 0.0
                for i in range(frame_count()):
                    d = abs(flake_at(lane, j, T0 + i / FPS)[0] - flake_at(lane, k, T0 + i / FPS)[0])
                    sep += min(d, COLS - d)
                sep /= frame_count()
                closest = sep if closest is None else min(closest, sep)
    print('snow: the closest two copies of a lane are %.2f columns apart on average' % closest)
    assert closest >= 1.0, 'copies of a snow lane fall down the same track'


# ---------------------------------------------------------------- the dots look
# runtime/glyphs.js: each glyph's ink coverage, 0..100, measured in Menlo.
_PACKED = ('0L1@2C3D4E5E6H7?8J9H!9":#I$G%F&H\'5(<)<*@+<,7-7.5/<:8;:<===>=?=@NAFBKCADIEFFCGFHHIBJ@KHL?MMNNOHPEQJRISET@'
           'UFVDWLXEY@ZE[=\\<]>^:_7`2aDbGc=dGeCf@gIhDi>j@kDl=mFnAoBpGqFr;s@t?uAv?wDx@yCz?{@|=}@~:')
COVER = {' ': 0.0}
for _i in range(0, len(_PACKED), 2):
    COVER[_PACKED[_i]] = (ord(_PACKED[_i + 1]) - 48) / 0.74
COVER.update({UPPER_HALF: (ord('V') - 48) / 0.74, LOWER_HALF: (ord('V') - 48) / 0.74,
              SH[1]: 25.0, SH[2]: 50.0, SH[3]: 75.0, SH[4]: 100.0})
LV = {LOWER_HALF: 0.51, SH[4]: 1.0}        # canvas.js: blocks at their nominal level


def is_shade(ch):
    return 0x2580 <= ord(ch) <= 0x259F


def luminance(hx):
    r, g, b = (int(hx[i:i + 2], 16) / 255 for i in (1, 3, 5))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def brighten(hx, k):
    v = [int(hx[i:i + 2], 16) for i in (1, 3, 5)]
    f = (255 / max(max(v), 1)) * k + (1 - k)
    return tuple(js_round(min(255, c * f)) for c in v)


def find_font(size):
    for path in ('/System/Library/Fonts/Menlo.ttc',
                 '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
                 os.path.expanduser('~/Library/Fonts/JetBrainsMono-Regular.ttf'),
                 '/Library/Fonts/JetBrainsMono-Regular.ttf'):
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    sys.exit('no monospace font with box drawing found (Menlo, DejaVu Sans Mono, JetBrains Mono)')


BAYER4 = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
SIZES = [0.2, 0.5, 0.85, 1.32]
DENSITY, DOT_SIZE = 1.31, 0.51 / 0.85
TONE_LO, TONE_HI, TONE_GAMMA, TONE_SAT = 0.04, 0.985, 1.1, 0.85
INK = '#e4e4e7'


def paint(g, font):
    """canvas.js paintTone: dot area follows each cell's brightness; the glyphs
    a look leaves alone are drawn as characters. Drawn at SS x and shrunk."""
    cols, rows = g.cols, g.rows
    vals, keys, text = [-1.0] * (cols * rows), [None] * (cols * rows), []
    for i, ch in enumerate(g.ch):
        if ch == ' ':
            continue
        hx = PAL[g.co[i]] if g.co[i] is not None else None
        if not is_shade(ch):
            text.append((i // cols, i % cols, ch, hx or INK))
            continue
        vals[i] = LV.get(ch, COVER.get(ch, 30.0) / 100) * (luminance(hx) if hx else 0.88)
        keys[i] = hx or INK
    vmax = max(vals) if vals else 0
    hist, n = [0] * 512, 0
    for v in vals:
        if v >= 0:
            hist[min(511, math.floor(v / (vmax or 1) * 512))] += 1
            n += 1

    def pct(q):
        acc, want = 0, q * n
        for k in range(512):
            acc += hist[k]
            if acc >= want:
                return (k + 0.5) / 512 * vmax
        return vmax
    a = pct(TONE_LO)
    b = max(pct(TONE_HI), a + 1e-4)

    im = Image.new('RGB', (W * SS, H * SS), (0, 0, 0))
    dr = ImageDraw.Draw(im)
    unit = min(CW, CH)
    step = unit / DENSITY
    gx, gy = max(1, js_round(W / step)), max(1, js_round(H / step))
    sx, sy = W / gx, H / gy
    layers = [[] for _ in SIZES]

    def val(i):
        return 0.0 if vals[i] < 0 else vals[i]
    for j in range(gy):
        for i in range(gx):
            px, py = (i + 0.5) * sx, (j + 0.5) * sy
            fx, fy = px / CW - 0.5, py / CH - 0.5
            c0 = min(cols - 1, max(0, math.floor(fx)))
            r0 = min(rows - 1, max(0, math.floor(fy)))
            c1, r1 = min(cols - 1, c0 + 1), min(rows - 1, r0 + 1)
            tx, ty = min(1, max(0, fx - c0)), min(1, max(0, fy - r0))
            v = (val(r0 * cols + c0) * (1 - tx) * (1 - ty) + val(r0 * cols + c1) * tx * (1 - ty)
                 + val(r1 * cols + c0) * (1 - tx) * ty + val(r1 * cols + c1) * tx * ty)
            ni = min(rows - 1, js_round(fy)) * cols + min(cols - 1, js_round(fx))
            hx = keys[ni] or keys[r0 * cols + c0]
            if (vals[ni] < 0 and vals[r0 * cols + c0] < 0) or not hx:
                continue
            t = clamp((v - a) / (b - a)) ** TONE_GAMMA
            lvl = math.floor(t * len(SIZES) - 0.5)
            frac = t * len(SIZES) - 0.5 - lvl
            if frac > (BAYER4[(j & 3) * 4 + (i & 3)] + 0.5) / 16:
                lvl += 1
            if lvl < 0:
                continue
            lvl = min(len(SIZES) - 1, lvl)
            rad = 0.5 * unit * DOT_SIZE * SIZES[lvl]
            if rad < 0.3:
                continue
            fill = brighten(hx, TONE_SAT)
            # Snow on the ground and on the drift tops (the row above it, which
            # the lowest tier's snow shares) is drawn GROUND_DIM darker.
            if GROUND_DIM and hx in SNOW_SET and ni // cols >= GROUND - 1:
                fill = tuple(round(ch * (1 - GROUND_DIM)) for ch in fill)
            layers[lvl].append((px, py, rad, fill))
    for layer in layers:                      # big dots last, so they merge
        for px, py, rad, fill in layer:
            dr.ellipse(((px - rad) * SS, (py - rad) * SS, (px + rad) * SS, (py + rad) * SS), fill=fill)
    for r, c, ch, hx in text:
        dr.text((c * CW * SS, (r + 0.5) * CH * SS), ch, font=font, fill=hx, anchor='lm')
    return im.resize((W, H), Image.LANCZOS)


# ---------------------------------------------------------------- render, check, save
def frame_count():
    return js_round(PERIOD * FPS)


def render():
    draw, font = make_scene(), find_font(js_round(CW / 0.602 * SS))
    return [paint(draw(T0 + i / FPS), font) for i in range(frame_count())]


def difference(a, b):
    return sum(i * n for i, n in enumerate(ImageChops.difference(a, b).convert('L').histogram()))


def check_loop(frames):
    draw, font = make_scene(), find_font(js_round(CW / 0.602 * SS))
    first, again = paint(draw(T0), font), paint(draw(T0 + PERIOD), font)
    steps = [difference(frames[i], frames[i + 1]) for i in range(len(frames) - 1)]
    seam = difference(frames[-1], frames[0])
    print('frames %d, largest step %d, seam %d' % (len(frames), max(steps), seam))
    assert ImageChops.difference(first, again).getbbox() is None, \
        'the frame at t = PERIOD is not frame 0: the loop jumps'
    assert seam <= max(steps), 'the last frame does not lead into the first'
    assert abs(W * 3 - H * 5) <= 3, 'the frame is not 5:3'
    check_snow(draw)


CLEAR = 255                                # the palette index left transparent


def quantize(frames):
    """One palette for every frame, so a colour never shifts between frames and
    nothing is dithered. 255 colours: index 255 stays free to mean "unchanged".
    Every colour the painter draws gets its own entry first; a median cut over
    frames across the loop fills the rest with the edges between them. Left to
    the median cut alone, rare colours merge away -- the pink lights went grey."""
    seed = drawn_colours()
    room = 255 - len(seed)
    sample = Image.new('RGB', (W, H * 4))
    for k in range(4):
        sample.paste(frames[k * len(frames) // 4], (0, H * k))
    flat = sample.quantize(colors=room, method=Image.Quantize.MEDIANCUT).getpalette()[:3 * room]
    kept = set(seed)
    colours = seed + [c for c in (tuple(flat[i:i + 3]) for i in range(0, len(flat), 3)) if c not in kept]
    colours += [colours[0]] * (255 - len(colours))
    pal = Image.new('P', (1, 1))
    pal.putpalette([v for c in colours[:255] for v in c])
    return [f.quantize(palette=pal, dither=Image.Dither.NONE) for f in frames], pal


def save(frames, out):
    q, pal = quantize(frames)
    # Snow touches the whole frame, so cropping to what changed saves nothing.
    # Instead every pixel that did not change is the transparent index and
    # frames are never cleared, which LZW packs into almost nothing.
    deltas = [q[0]]
    for prev, cur in zip(q, q[1:]):
        p = Image.frombytes('L', cur.size, prev.tobytes())
        c = Image.frombytes('L', cur.size, cur.tobytes())
        changed = ImageChops.difference(c, p).point(lambda v: 255 if v else 0)
        d = Image.new('L', cur.size, CLEAR)
        d.paste(c, mask=changed)
        d = Image.frombytes('P', cur.size, d.tobytes())
        d.putpalette(pal.getpalette())
        deltas.append(d)
    # GIF delays are centiseconds: 7, 7, 6 is exactly 15 frames a second.
    durations = [(70, 70, 60)[i % 3] for i in range(len(deltas))]
    deltas[0].save(out, save_all=True, append_images=deltas[1:], duration=durations,
                   loop=0, transparency=CLEAR, disposal=1, optimize=False)
    return q


def drawn_colours():
    """Every colour paint() puts down whole: each palette entry and the default
    ink as a character (as is) and as a dot (brightened), the snow on the
    ground at its dimmed shade, and the black under everything."""
    out = {(0, 0, 0)}
    for hx in PAL + [INK]:
        out.add(tuple(int(hx[i:i + 2], 16) for i in (1, 3, 5)))
        out.add(brighten(hx, TONE_SAT))
    for hx in SNOW:
        out.add(tuple(round(c * (1 - GROUND_DIM)) for c in brighten(hx, TONE_SAT)))
    return sorted(out)


def check_file(out, q):
    """Decode the written GIF: every frame is the quantized frame, every colour
    the painter draws survived quantizing, and nothing landed on the index
    that means "unchanged"."""
    gif = Image.open(out)
    flat = gif.getpalette()
    have = {tuple(flat[i:i + 3]) for i in range(0, len(flat), 3)}
    lost = [c for c in drawn_colours() if c not in have]
    print('palette: %d of %d drawn colours kept' % (len(drawn_colours()) - len(lost), len(drawn_colours())))
    assert not lost, '%d drawn colours are not in the GIF\'s palette, e.g. %s' % (len(lost), lost[:4])
    assert all(f.histogram()[CLEAR] == 0 for f in q), 'a frame uses the transparent index as a colour'
    n = 0
    for i, want in enumerate(q):
        gif.seek(i)
        assert ImageChops.difference(gif.convert('RGB'), want.convert('RGB')).getbbox() is None, \
            'frame %d of the written GIF is not the frame that was rendered' % i
        n += 1
    assert getattr(gif, 'n_frames', n) == len(q), 'the GIF has %d frames, not %d' % (gif.n_frames, len(q))
    assert gif.info.get('loop') == 0, 'the GIF does not loop forever'


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('out')
    ap.add_argument('--check', action='store_true')
    ap.add_argument('--still')
    args = ap.parse_args()
    frames = render()
    if args.check:
        check_loop(frames)
    q = save(frames, args.out)
    size = os.path.getsize(args.out)
    print('wrote %s: %d frames, %dx%d, %d bytes' % (args.out, len(frames), W, H, size))
    if args.still:
        q[0].convert('RGB').save(args.still)   # as the GIF holds it, not as painted
    if args.check:
        check_file(args.out, q)
        assert size < 2000000, 'over the repo\'s ~2 MB image limit'
        print('check passed')


if __name__ == '__main__':
    main()
