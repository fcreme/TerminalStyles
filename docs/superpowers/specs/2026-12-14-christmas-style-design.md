# Christmas style: design

Status: draft, 2026-12-14. Short design (a small change).

## Intent

A new bundled style, `christmas`: an animated ASCII-art Christmas tree as the
background, with twinkling lights, a pulsing star, gold garlands, presents and
falling snow. The user found the look they want in ascii-magic.com's
"christmas-tree" piece and exported it as a GIF.

## What the export taught us

The exported GIF (`christmas-tree-1920x1080.gif`, 60 frames at 0.07 s,
6.1 MB) cannot ship as it is:

- **It jumps where the loop restarts.** The difference between its last and
  first frames is about five times a normal step between frames: every snowflake,
  light and the star's size snap back every 4.2 seconds. The piece's motion is
  not periodic, so no edit of those 60 frames can make it join.
- **It is the wrong shape.** The art is about 1205x947 inside black margins;
  a terminal window is about 5:3.
- **It is over the repo's ~2 MB image limit.** Size alone is solvable
  (cropped to 5:3 and shrunk to 960x576 it is 0.94 MB), the jump is not.

## Approaches

1. Ship the exported GIF, cropped and shrunk. Minutes of work, exactly the
   look exported, but it jumps every 4.2 seconds behind every command.
2. **Render our own seamless loop from the piece's source (chosen by the
   user).** The piece is 121 lines of MIT-licensed JavaScript
   (`kailashsr38/ascii-magic-art`, `pieces/christmas-tree.js`, "Copyright (c)
   2026 ASCII Magic"; its NOTICE excludes only two Unsplash-based pieces, not
   this one). We port it and make every motion periodic.
3. Search for another GIF. Rejected earlier: nearly every good one is someone's
   art with unclear rights, and few are landscape.

## Design

### The renderer: `scripts/make-christmas-gif.py`

- Python 3 + Pillow, the same dependency `scripts/make-banner.py` already has.
  A maintainer tool, run by hand; CI does not run it.
- A port of `pieces/christmas-tree.js` and the helpers it uses from
  `lib/kit.js` (`rng`, `noise2`/`fbm`, `clamp`, the palette and gradients),
  plus an approximation of the site's dot look (`runtime/canvas.js`): each
  cell drawn as dots sized by its brightness in its palette colour, tall cells
  holding two dots, symbols (`*`, `◆`, `●`, the star's lines, the ribbons)
  drawn as characters. The goal is "looks like the export", not pixel
  identity; the builder compares renders against the exported frames.
- The file's header carries the MIT copyright and permission notice of
  ascii-magic-art, because it is a derivative of that code.
- **A seamless loop.** One period of about 8 seconds at 15 fps. Every
  time-dependent term in the piece is made periodic over the period: each
  flake's fall speed is rounded so it travels a whole number of screen heights;
  every `sin(t * k)` frequency (twinkle, sideways drift, star pulse, star halo)
  is rounded to a whole number of cycles; the light-colour chase and the
  garland shimmer advance a whole number of steps; the sky's slow noise drift
  moves on a closed path. The frame at t = period must equal frame 0, and the
  script checks that before writing the file.
- **The window's shape.** The grid keeps its 38 rows and widens to about 105
  columns, so the frame is 5:3 with night sky on both sides of the tree instead
  of black bars. The tree, star and presents stay centred; snow and sky span
  the full width.
- **Output** 960x576 (or the nearest size that keeps the cells crisp), under
  2 MB. Frame 0 must work as a still, because Terminal.app shows only the first
  frame: star lit, lights on.

### The style: `styles/christmas/`

The six files every style has, following snowday's shape:

- `scheme.json`: colours from the piece's own palette: a night background
  close to the image's dark (so the scaled image's edges do not show), snow
  white foreground, light colours for the ANSI colours (red, gold, blue,
  green, pink), every chromatic colour above 3.0:1 against the background,
  and a swatch distinct from every other style's.
- `theme.json`: tab title `CHRISTMAS`, the background at about 0.45 opacity
  with `uniformToFill` / `center` like the others; the opacity is tuned by
  previewing it behind real text, because the bright snow along the bottom
  sits where the prompt usually is.
- `profile.ps1` and `prompt.sh`: a prompt that renders byte-identically in
  both halves; no box banner (the tree is the show), in the vein of snowday and
  forest.
- `meta.json`: a one-line description that fits a picker row.
- `README.md`: what the style is, and a Credits section naming ascii-magic-art
  by ASCII Magic (ascii-magic.com), its MIT licence and copyright line, and the
  script that renders the background.

### The rest a new style needs

The README's theme counts, the banner (`python3 scripts/make-banner.py`), and
`docs/index.html` (`STYLES` and `IMG`), as CONTRIBUTING.md lists. The GIF goes
on the `gifs` branch as `christmas.gif`; that push is a shared branch, so it
waits for the user's go-ahead.

### Where it shows

Windows Terminal and WezTerm animate it; Terminal.app shows frame 0 in a new
window; other terminals get the colours only. Nothing about that changes.

## Non-goals and anti-goals

- Not a pixel-exact copy of the site's renderer.
- No seasonal auto-switching, no new terminal writers.
- Anti-goal: a background that makes text hard to read. If the snow band
  hurts the bottom rows at any opacity that still shows the tree, tone the
  ground down in the render rather than hiding the tree.

## Left to the builder

The exact period, cell size and output size; the dot-size curve; the exact
scheme colours within the rules above; the background opacity after previewing;
the prompt's look.
