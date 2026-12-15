# Octopus style: design

Status: approved by the user, 2026-12-15 ("yes go ahead"). Short design (a
small change).

## Intent

A new bundled style, `octopus`: an animated ASCII-art octopus as the
background, a red octopus waving its eight arms above a reef, with weed,
coral and rising bubbles. The user found the look in ascii-magic.com's
"octopus" piece and exported it as a GIF. It is made the same way as
`christmas`, the other style drawn from that site.

## What the export taught us

The exported GIF (`octopus-1920x1080.gif`, 80 frames at 0.05 s, 4 s,
10.8 MB) cannot ship as it is:

- **It jumps where the loop restarts.** The difference between its last and
  first frames is about five times the largest step between two frames (37.3M
  against 7.2M). The piece's motion is not periodic, so no edit of those 80
  frames can make it join.
- **It is narrower than a terminal window.** The art is about 1363x949
  (about 1.44:1) inside black margins. A maximized 1920x1000 window is
  1.92:1, so `uniformToFill` would scale it up to the window's width and crop
  about 13% from the top and bottom: the octopus's crown.
- **It is big.** Far more moves than in the christmas tree: eight arms, a
  breathing mantle, bubbles, weed, and the water. About 78,000 pixels change
  per frame at 1920x1080, and about 30% of those are water only. Shrunk to
  960x540 and stored as frame differences (`gifsicle -O3`), the 4 seconds are
  still 2.95 MB. CONTRIBUTING asks for about 2 MB; four bundled backgrounds
  are already 2.7-3.1 MB (eva, umbrella, ex-machina, marquee).

## Approaches

1. Ship the exported GIF, cropped and shrunk. Jumps every 4 seconds and is
   over the size limit.
2. **Render our own seamless loop from the piece's source (chosen by the
   user, the same approach as christmas).** The piece is 104 lines of
   MIT-licensed JavaScript (`kailashsr38/ascii-magic-art`, `pieces/octopus.js`,
   "Copyright (c) 2026 ASCII Magic (ascii-magic.com)"). We port it and make
   every motion periodic.
3. Search for another GIF. Rejected for christmas for reasons that still
   hold: unclear rights, and few are landscape.

## Design

### One renderer for both pieces

`scripts/make-christmas-gif.py` already ports everything that is not the
tree: the `lib/kit.js` helpers, the grid, the halftone-dots painter, and
the render, loop check, palette, save and file check. A second copy would
drift from the first (CLAUDE.md), so those parts move into one shared
module, `scripts/asciimagic.py`.

- `make-christmas-gif.py` keeps the tree scene and its snow check.
- `make-octopus-gif.py` holds the octopus scene.
- All three files carry ascii-magic-art's MIT notice.
- **The regression bar:** after the move,
  `make-christmas-gif.py --check` must write a `christmas.gif` that is
  byte-for-byte the one on the `gifs` branch (d348c08).

### The octopus renderer: `scripts/make-octopus-gif.py`

- **A port of `pieces/octopus.js`:** the same `rng(29)` seed and palette;
  the arms with their suckers, the mantle, eyes, bubbles, coral, rocks,
  weed, sand and light rays.
- **A seamless loop.** Every `sin(t * k)` rate is rounded to a whole number of
  cycles per period:
  - the arms' wave and curl
  - the mantle's bob, breathing and side-to-side drift
  - the weed's sway
  - the bubbles' wobble

  Each bubble's rise rate is rounded to a whole number of trips per period.
  The water's slow noise drift moves on a small closed circle instead of a
  straight line. The light rays move too slowly to loop, so they hold still.
- **The period:** about 8, 12 or 16 seconds, whichever is shortest while
  keeping the largest rate change at about a third or less. A comment
  states that largest change.
- **The window's shape.** 5:3 at 960x576, as christmas is:
  - 39 rows: the piece's 36, plus 3 rows of water above it, so a wide
    window's crop does not reach the crown.
  - about 108 columns. The octopus, rocks and coral are placed relative to
    the centre column. The weed spreads across the full width.
- **Size: under 2,000,000 bytes.** The render starts at 15 fps. If the file
  is too big, the frame rate drops to 12, then to 10. If it is still too
  big, the water stops moving. The octopus keeps all of its motion.
- **Frame 0 is a good still,** because Terminal.app shows only that frame:
  the arms are spread and bubbles are in the water.
- **`--check` runs the same checks as christmas:**
  - the frame at t = period is frame 0
  - the seam is no bigger than the largest step between frames
  - the frame is 5:3
  - every colour the painter draws keeps its own palette entry
  - the file is under 2 MB

### The style: `styles/octopus/`

The six files every style has, on christmas's shape:

- **`scheme.json`:** colours from the piece's own palette.
  - Background: a near-black navy close to the render's dark.
  - Foreground: the suckers' cream.
  - ANSI colours: skin red, orange or sand gold, weed green, sea blue,
    coral magenta and bubble cyan.
  - Every chromatic colour is above 3.0:1 against the background, and the
    swatch is distinct from every other style's.
- **`theme.json`:**
  - tab title `OCTOPUS`, with a coral or skin red tab colour
  - the background at about 0.45 opacity, `uniformToFill` / `center`
  - the opacity is tuned by previewing it behind real text, over the sand
    along the bottom and over the orange mantle at the top centre
- **`profile.ps1` and `prompt.sh`:** a prompt that renders byte-identically
  in both halves. No box banner, like christmas.
- **`meta.json`:** a one-line description that fits a picker row, and a
  quote.
- **`README.md`:** what the style is and how the loop works, plus a Credits
  section. The credits name the "octopus" piece of ascii-magic-art by ASCII
  Magic (ascii-magic.com), its MIT licence and copyright line, and the script
  that renders the background.

### The rest a new style needs

- The README's theme counts (20) and a gallery cell.
- The banner (`scripts/make-banner.py`).
- `docs/index.html` (`STYLES` and `IMG`).
- A `docs/wiki/Styles.md` section.
- A CHANGELOG `### Added` entry.
- The GIF goes on the `gifs` branch as `octopus.gif`. That is a shared
  branch, so the push waits for the user's go-ahead.
- The screenshot comes from `scripts/make-preview.py`.

### Where it shows

Windows Terminal and WezTerm animate it. Terminal.app shows frame 0 in a new
window. Other terminals get the colours only.

## Non-goals and anti-goals

- Not a pixel-exact copy of the site's renderer.
- No new terminal writers. No change to christmas's look.
- **Anti-goal: a background that makes text hard to read.** If the sand or
  the mantle hurts readability at an opacity that still shows the octopus,
  dim that part in the render, the way christmas dims its ground, rather
  than hiding the whole picture.

## Left to the builder

- the exact period and frame rate, within the size rule
- the cell size
- the scheme colours, within the rules above
- the background opacity, after previewing
- any dimming of the sand or mantle
- the prompt's look
