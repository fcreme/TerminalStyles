#!/usr/bin/env python3
"""The parts of rendering an ascii-magic-art piece that are not the piece:
lib/kit.js's helpers and grid, the halftone-dots painter from
runtime/canvas.js and runtime/glyphs.js, and the loop check, palette, GIF
writer and file check. scripts/make-christmas-gif.py and
scripts/make-octopus-gif.py each hold one piece's scene and import the rest
from here, so the two backgrounds are drawn by one painter.

This is a port of code from ascii-magic-art
(https://github.com/kailashsr38/ascii-magic-art). That code is under the MIT
License, reproduced here as it requires:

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
from collections import namedtuple
from PIL import Image, ImageChops, ImageDraw, ImageFont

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



def whole_cycles(rate, period):
    """The nearest angular rate (rad/s) with a whole number of cycles in period."""
    unit = 2 * math.pi / period
    return max(1, round(rate / unit)) * unit


# ---------------------------------------------------------------- the grid
# The glyphs the piece draws, as code points so this file stays ASCII.
SH = ' ' + ''.join(map(chr, (0x2591, 0x2592, 0x2593, 0x2588)))  # space, light/medium/dark shade, full block
LOWER_HALF, UPPER_HALF = chr(0x2584), chr(0x2580)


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

    def text(self, x, y, s, co):
        for i, ch in enumerate(s):
            self.set(x + i, y, ch, co)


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

# One entry of Look.dims: a dot whose colour is in colours, on a cell row in
# [row_from, row_to), is drawn factor darker (0 = as the piece draws it), and
# so is a character there when chars is true. Characters are opt-in because a
# piece's characters are often what it wants seen over a dimmed part:
# christmas's slow snowflakes are characters in a ground colour, and dimming
# its ground must not dim them as they land. A plain 4-tuple is a Dim with
# chars false.
Dim = namedtuple('Dim', 'colours row_from row_to factor chars', defaults=(False,))


def dim_factor(look, hx, row, char=False):
    """The factor look.dims darkens a cell of colour hx on cell row row by: the
    first entry that applies to it, or 0. paint() and drawn_colours() both ask
    this, so what is drawn darker and what the palette keeps for it agree."""
    for d in look.dims:
        d = Dim(*d)
        if d.factor and hx in d.colours and d.row_from <= row < d.row_to and (d.chars or not char):
            return d.factor
    return 0


def darker(rgb, factor):
    return tuple(round(c * (1 - factor)) for c in rgb)


def hex_rgb(hx):
    return tuple(int(hx[i:i + 2], 16) for i in (1, 3, 5))


class Look:
    """Everything the painter, the loop check and the GIF writer need that is
    not the scene: the grid, the output size, the timing, the palette and the
    dimming. dims is a tuple of Dim entries (see Dim); the first that applies
    to a cell sets how much darker it is drawn. max_bytes is the --check limit
    on the written file: CONTRIBUTING's ~2 MB, unless a piece says why it
    needs more."""

    def __init__(self, cols, rows, width, height, fps, period, t0, pal, dims=(), ss=2,
                 max_bytes=2000000):
        self.cols, self.rows = cols, rows
        self.width, self.height = width, height
        self.cw, self.ch = width / cols, height / rows
        self.fps, self.period, self.t0 = fps, period, t0
        self.pal, self.dims, self.ss = pal, dims, ss
        self.max_bytes = max_bytes

    def frame_count(self):
        return js_round(self.period * self.fps)


def paint(g, font, look):
    """canvas.js paintTone: dot area follows each cell's brightness; the glyphs
    a look leaves alone are drawn as characters. Drawn at look.ss x and shrunk."""
    W, H, CW, CH, SS, PAL = look.width, look.height, look.cw, look.ch, look.ss, look.pal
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
            # A piece's dims: its colours on its rows drawn darker. Applied to the
            # dot's colour after the tone stretch: dimming the cells' values before
            # it does not work, because each frame is stretched to its own
            # brightest cells, so a darker part lifts the rest instead.
            factor = dim_factor(look, hx, ni // cols)
            if factor:
                fill = darker(fill, factor)
            layers[lvl].append((px, py, rad, fill))
    for layer in layers:                      # big dots last, so they merge
        for px, py, rad, fill in layer:
            dr.ellipse(((px - rad) * SS, (py - rad) * SS, (px + rad) * SS, (py + rad) * SS), fill=fill)
    for r, c, ch, hx in text:
        factor = dim_factor(look, hx, r, char=True)
        dr.text((c * CW * SS, (r + 0.5) * CH * SS), ch, font=font,
                fill=darker(hex_rgb(hx), factor) if factor else hx, anchor='lm')
    return im.resize((W, H), Image.LANCZOS)


# ---------------------------------------------------------------- render, check, save
def font_for(look):
    return find_font(js_round(look.cw / 0.602 * look.ss))


def render(make_scene, look):
    draw, font = make_scene(look.cols, look.rows), font_for(look)
    return [paint(draw(look.t0 + i / look.fps), font, look) for i in range(look.frame_count())]


def difference(a, b):
    return sum(i * n for i, n in enumerate(ImageChops.difference(a, b).convert('L').histogram()))


def check_loop(frames, make_scene, look):
    draw, font = make_scene(look.cols, look.rows), font_for(look)
    first, again = paint(draw(look.t0), font, look), paint(draw(look.t0 + look.period), font, look)
    steps = [difference(frames[i], frames[i + 1]) for i in range(len(frames) - 1)]
    seam = difference(frames[-1], frames[0])
    print('frames %d, largest step %d, seam %d' % (len(frames), max(steps), seam))
    assert ImageChops.difference(first, again).getbbox() is None, \
        'the frame at t = PERIOD is not frame 0: the loop jumps'
    assert seam <= max(steps), 'the last frame does not lead into the first'
    assert abs(look.width * 3 - look.height * 5) <= 3, 'the frame is not 5:3'


CLEAR = 255                                # the palette index left transparent


def quantize(frames, look):
    """One palette for every frame, so a colour never shifts between frames and
    nothing is dithered. 255 colours: index 255 stays free to mean "unchanged".
    Every colour the painter draws gets its own entry first; a median cut over
    frames across the loop fills the rest with the edges between them. Left to
    the median cut alone, rare colours merge away -- the pink lights went grey."""
    W, H = look.width, look.height
    seed = drawn_colours(look)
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


def _ceil_div(a, b):
    return -(-a // b)


def save(frames, out, look):
    q, pal = quantize(frames, look)
    # Motion touches the whole frame, so cropping to what changed saves little.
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
    # GIF delays are whole centiseconds, so each frame ends at the first whole
    # centisecond at or after its true time: 7, 7, 6 at 15 fps, 9, 8, 8 at 12.
    fps = look.fps
    durations = [10 * (_ceil_div((i + 1) * 100, fps) - _ceil_div(i * 100, fps)) for i in range(len(deltas))]
    deltas[0].save(out, save_all=True, append_images=deltas[1:], duration=durations,
                   loop=0, transparency=CLEAR, disposal=1, optimize=False)
    return q


def drawn_colours(look):
    """Every colour paint() puts down whole: each palette entry and the default
    ink as a character (as is) and as a dot (brightened), each of those at the
    shade dim_factor() darkens it to on any row, asked exactly as paint() asks,
    and the black under everything."""
    out = {(0, 0, 0)}
    for hx in look.pal + [INK]:
        out.add(hex_rgb(hx))
        out.add(brighten(hx, TONE_SAT))
        for row in range(look.rows):
            for char in (False, True):
                factor = dim_factor(look, hx, row, char)
                if factor:
                    out.add(darker(hex_rgb(hx) if char else brighten(hx, TONE_SAT), factor))
    return sorted(out)


def check_file(out, q, look):
    """Decode the written GIF: every frame is the quantized frame, every colour
    the painter draws survived quantizing, and nothing landed on the index
    that means "unchanged"."""
    gif = Image.open(out)
    flat = gif.getpalette()
    have = {tuple(flat[i:i + 3]) for i in range(0, len(flat), 3)}
    want = drawn_colours(look)
    lost = [c for c in want if c not in have]
    print('palette: %d of %d drawn colours kept' % (len(want) - len(lost), len(want)))
    assert not lost, '%d drawn colours are not in the GIF\'s palette, e.g. %s' % (len(lost), lost[:4])
    assert all(f.histogram()[CLEAR] == 0 for f in q), 'a frame uses the transparent index as a colour'
    n = 0
    for i, frame in enumerate(q):
        gif.seek(i)
        assert ImageChops.difference(gif.convert('RGB'), frame.convert('RGB')).getbbox() is None, \
            'frame %d of the written GIF is not the frame that was rendered' % i
        n += 1
    assert getattr(gif, 'n_frames', n) == len(q), 'the GIF has %d frames, not %d' % (gif.n_frames, len(q))
    assert gif.info.get('loop') == 0, 'the GIF does not loop forever'


def main(look, make_scene, description, extra_checks=()):
    """OUT.gif [--check] [--still OUT.png]. extra_checks are a piece's own
    checks, each called with a fresh scene after the loop check."""
    ap = argparse.ArgumentParser(description=description)
    ap.add_argument('out')
    ap.add_argument('--check', action='store_true')
    ap.add_argument('--still')
    args = ap.parse_args()
    frames = render(make_scene, look)
    if args.check:
        check_loop(frames, make_scene, look)
        for check in extra_checks:
            check(make_scene(look.cols, look.rows))
    q = save(frames, args.out, look)
    size = os.path.getsize(args.out)
    print('wrote %s: %d frames, %dx%d, %d bytes' % (args.out, len(frames), look.width, look.height, size))
    if args.still:
        q[0].convert('RGB').save(args.still)   # as the GIF holds it, not as painted
    if args.check:
        check_file(args.out, q, look)
        assert size < look.max_bytes, 'over the %d-byte image limit' % look.max_bytes
        print('check passed')
