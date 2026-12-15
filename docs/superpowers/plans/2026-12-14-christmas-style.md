# Christmas Style Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship a bundled `christmas` style whose background is a seamlessly looping render of ascii-magic-art's christmas-tree piece.

**Architecture:** A maintainer script ports the MIT-licensed piece to Python + Pillow, makes every motion periodic over one loop, and writes a 5:3 GIF that goes on the `gifs` branch. The style folder follows snowday's six files; the repo-wide lists that name every style get one more entry.

**Tech Stack:** Python 3 + Pillow (as `scripts/make-banner.py`), PowerShell 5.1/7 style files, Pester.

**Spec:** `docs/superpowers/specs/2026-12-14-christmas-style-design.md`

`$SCRATCH` below is a scratch folder outside the repo (this session: `/private/tmp/claude-501/s/199490966294/scratchpad/christmas`).

## Global Constraints

- The piece's source is `kailashsr38/ascii-magic-art` `pieces/christmas-tree.js` (MIT, "Copyright (c) 2026 ASCII Magic (ascii-magic.com)"); the script's header carries that copyright line and the MIT permission notice; the style README credits it.
- The GIF never lands on `main` (`tests/No-Committed-Backgrounds.Tests.ps1`; CONTRIBUTING "main stays binary-free"); the script writes to the path it is given, and the output goes to the `gifs` branch root as `christmas.gif` only after the user says go.
- Image under ~2 MB; 5:3; frame 0 is a good still (star lit, lights on).
- `.ps1` files ASCII-only and Windows PowerShell 5.1 syntax (no `??`, ternary, `?.`).
- Commit messages: plain sentences, no prefixes, no trailers.
- The style's `profile.ps1` sets every PSReadLine colour snowday sets, `InlinePrediction` in its own try/catch call; `prompt.sh` renders the same prompt byte for byte.
- Every chromatic ANSI colour above 3.0:1 against the scheme background; swatch distinct from every other style's.

## Review Focus

1. **The loop seam:** every moving thing (snow, drift, twinkle, colour chase, garland, star pulse, halo, sky noise) is back where it started at t = period. A person watching expects no hitch, ever.
2. **Text over the snow:** the bottom rows of a full terminal sit on the brightest part of the image. Prompt and output there must stay readable at the chosen opacity.
3. **Terminal.app's still:** frame 0 is all a Terminal.app user ever sees, so it must not catch a light-off, star-small moment.
4. **Other window shapes:** `uniformToFill` crops a narrow window's sides and a wide window's top and bottom. The star (top rows) and the tree must survive a 2:1 window; the tree must survive a 4:3 one.
5. **Edges against the scheme background:** where the scaled image meets the terminal background at 0.45 opacity, no visible band.

Task 1 pins 1 and 3 in the script's own check; Task 3 pins 2, 4 and 5 with previews.

---

### Task 1: The renderer

**Files:**
- Create: `scripts/make-christmas-gif.py`

**Interfaces:**
- Produces: `python3 scripts/make-christmas-gif.py OUT.gif [--check] [--still OUT.png]`; module-level `PERIOD` (seconds), `FPS`, `COLS`, `ROWS`, `W, H` (output pixels), `GROUND_DIM` (0..1, how much the snow ground is dimmed; 0 = as the piece draws it); functions `make_scene(cols, rows) -> callable(t) -> grid`, `paint(grid) -> PIL.Image.Image`, `render() -> list[PIL.Image.Image]`.

- [ ] **Step 1: Port the piece unchanged.** Port `rng`, `noise2`, `fbm`, `clamp`, `gradient`/palette from `lib/kit.js` and the scene from `pieces/christmas-tree.js` exactly (same `rng(3)` seed, so lights and baubles land where the site puts them), with `cx = COLS // 2` instead of 40 and every x position in the piece (presents, garland span) taken relative to `cx`. Paint the dot look: each cell's brightness (glyph density x colour light) sets a dot radius; a cell taller than wide holds two dots stacked; the symbol and line glyphs (`* • · ◆ ● ▲ ▼ ◀ ▶ ─ │ ╱ ╲ ━ ┼ ▀ ▄`) are drawn as characters or simple shapes in their colour. Black paper.

- [ ] **Step 2: Write the check first.** `--check` renders frame 0 and the frame at t = PERIOD and asserts they are pixel-identical; asserts the last-to-first frame difference is no larger than the largest consecutive-frame difference; asserts `W / H == 5 / 3` within one pixel; and, after writing, asserts the file is under 2,000,000 bytes. Run `python3 scripts/make-christmas-gif.py "$SCRATCH/christmas.gif" --check` against the Step 1 port. Expected: FAIL on the seam assertion (the piece is not periodic).

- [ ] **Step 3: Make every motion periodic.** With `w = 2*pi/PERIOD`: each flake's speed `sp` rounded so `sp*2*PERIOD` is a whole multiple of `ROWS`; every `sin(t*k + ph)` frequency (twinkle `sp`, drift `0.8`, star `2.5`, halo `3`) rounded to the nearest positive multiple of `w`; the colour chase `floor(t*0.7)` and the garland `floor(t*4)` given rates that make whole cycles per period (`5*m/PERIOD` and an even `n/PERIOD`); the sky noise `t*0.02` replaced by a small circle in noise space, `(r*cos(w*t), r*sin(w*t))`. Pick `PERIOD` near 8 s so no rounded rate strays far from the original (state the largest relative change in a comment). Start time `t0` chosen so frame 0 has the star at full size and most lights on.

- [ ] **Step 4: Run the check.** Run: `python3 scripts/make-christmas-gif.py "$SCRATCH/christmas.gif" --check`. Expected: every assertion passes; prints frame count, size in bytes, and the seam vs largest-step numbers.

- [ ] **Step 5: Compare with the export.** Render `--still` and put it beside a frame of the user's export (scratch copy) in one PNG; look at it. The tree, lights, presents and snow should read as the same piece; adjust dot size and glyph drawing until they do.

- [ ] **Step 6: Commit** `scripts/make-christmas-gif.py`: "Add a script that renders the christmas style's background as a seamless loop of ascii-magic-art's christmas-tree piece".

### Task 2: The style and the lists that name every style

**Files:**
- Create: `styles/christmas/scheme.json`, `theme.json`, `profile.ps1`, `prompt.sh`, `meta.json`, `README.md`
- Modify: `README.md` (theme count in every place; gallery table cell), `docs/banner.png` + `docs/banner.json` (regenerated), `docs/index.html` (`STYLES`, `IMG`), `docs/wiki/Styles.md` (a section), `CHANGELOG.md` (`### Added` under `[Unreleased]`)
- Test: existing per-style suites, no new test files

**Interfaces:**
- Consumes: Task 1's palette hexes (`SKY`, `TREE`, `SNOW`, `NAMED`) as the colour source.

- [ ] **Step 1: Add the folder.** Six files on snowday's shape. `scheme.json` `name` `christmas`, background a near-black night close to the render's dark, foreground snow white, ANSI colours from the light colours (red, gold for yellow, blue, green, pink for purple, ice for cyan) with bright variants. `theme.json` tab title `CHRISTMAS`, `backgroundImage` `{{BACKGROUND_IMAGE}}`, `backgroundImageOpacity` 0.45 (Task 3 tunes it), `uniformToFill`, `center`. `profile.ps1` / `prompt.sh` on snowday's pattern with title `CHRISTMAS`. `meta.json` description and quote. README describes the folder (its Includes list matches the files) and has a Credits section per the Global Constraints.

- [ ] **Step 2: Run the suites that enumerate styles.** Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/README-Theme-Count.Tests.ps1 tests/README-Banner.Tests.ps1 tests/Style-Meta.Tests.ps1`. Expected: FAIL (README says 18, banner and docs site lack `christmas`).

- [ ] **Step 3: Update the lists.** README counts to 19 and a gallery cell; `python3 scripts/make-banner.py`; `docs/index.html` `STYLES` entry built from the style's own files and `IMG` pointing at `gifs/christmas.gif`; a `docs/wiki/Styles.md` section; one CHANGELOG `### Added` entry naming the style, the script, the seamless loop and the credit.

- [ ] **Step 4: Run the style suites.** Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/README-Theme-Count.Tests.ps1 tests/README-Banner.Tests.ps1 tests/Style-Meta.Tests.ps1 tests/Get-SchemeSwatch.Tests.ps1 tests/Style-PromptParity.Tests.ps1 tests/Style-PSReadLine-Colours.Tests.ps1 tests/Style-Submit.Tests.ps1 tests/Scheme-Contrast.Tests.ps1 tests/Style-README-Accuracy.Tests.ps1 tests/No-Committed-Backgrounds.Tests.ps1`. Expected: all pass. Then the full suite: `~/TerminalStyles/.claude/tools/run-pester.sh .`, expected `Failed: 0`.

- [ ] **Step 5: Commit** the folder and list changes: "Add the christmas style".

### Task 3: Tune it behind real text

**Files:**
- Modify: `styles/christmas/theme.json` (opacity), `scripts/make-christmas-gif.py` (`GROUND_DIM`, only if needed)

- [ ] **Step 1: Preview.** In scratch, run a copy of `scripts/make-preview.py` with its URL pointed at the local GIF, for the 5:3 canvas it uses; also composite frame 0 at 2:1 and 4:3 window shapes with `uniformToFill` / `center`. Look at each.

- [ ] **Step 2: Judge against Review Focus 2, 4, 5.** Bottom rows readable over the snow; star and tree survive 2:1 and 4:3; no band where the image meets the scheme background. If the snow hurts readability, raise `GROUND_DIM` and re-render (Task 1's `--check` must still pass) before lowering opacity.

- [ ] **Step 3: Commit** any change: "Tune the christmas background's opacity and ground so text stays readable over the snow".

### Task 4: Publish the image and the screenshot

**Files:**
- `gifs` branch: add `christmas.gif` at the root
- Create: `docs/screenshots/christmas.png`
- Modify: `styles/christmas/README.md` (screenshot is a render), `docs/wiki/Styles.md` (screenshot link)

- [ ] **Step 1: Ask the user** before pushing to `gifs`. Then commit `christmas.gif` at the branch root in a separate worktree of `gifs` and push.

- [ ] **Step 2: Render the screenshot.** Run: `python3 scripts/make-preview.py christmas`. Expected: `docs/screenshots/christmas.png` with the background drawn (not "no background").

- [ ] **Step 3: Disclose and test.** The style README says the screenshot is a render, as koholint's does. Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Screenshot-Provenance.Tests.ps1 tests/Style-README-Accuracy.Tests.ps1`, then the full suite. Expected: `Failed: 0`.

- [ ] **Step 4: Commit:** "Add the christmas screenshot".
