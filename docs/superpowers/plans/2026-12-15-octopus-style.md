# Octopus Style Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship a bundled `octopus` style whose background is a seamlessly looping render of ascii-magic-art's octopus piece, drawn by a renderer it shares with christmas.

**Architecture:** The parts of `scripts/make-christmas-gif.py` that are not the tree move into `scripts/asciimagic.py`: the kit.js port, the dots painter, render, check and save. christmas must come out byte-identical. `scripts/make-octopus-gif.py` ports `pieces/octopus.js`, makes it periodic, and writes a 5:3 GIF for the `gifs` branch. The style folder follows christmas's six files, and the lists that name every style get one more entry.

**Tech Stack:** Python 3 + Pillow, PowerShell 5.1/7 style files, Pester.

**Spec:** `docs/superpowers/specs/2026-12-15-octopus-style-design.md`

Paths used below:
- `$SCRATCH` = `/private/tmp/claude-501/s/199490966294/scratchpad/octopus`. It holds the user's export as `src.gif`, and `octopus.js` and `kit.js` from ascii-magic-art.
- `$PY` = `/private/tmp/claude-501/s/199490966294/scratchpad/christmas/.venv/bin/python`. This is the Pillow environment christmas.gif was rendered with. Run it as `$PY -I -B`.

## Global Constraints

- **Source and licence:** the piece is `kailashsr38/ascii-magic-art` `pieces/octopus.js`, under MIT, "Copyright (c) 2026 ASCII Magic (ascii-magic.com)".
  - `asciimagic.py`, `make-christmas-gif.py` and `make-octopus-gif.py` each carry that copyright line and the MIT permission notice.
  - The style README credits the piece.
- **The GIF never lands on `main`** (`tests/No-Committed-Backgrounds.Tests.ps1`). It goes to the `gifs` branch root as `octopus.gif`, and only after the user says go.
- **The image:** under 2,000,000 bytes, at 960x576 (5:3). Frame 0 is a good still.
- **Python files** are ASCII-only, with glyphs written as `chr()`, as christmas's are. Under `-I` a script's own folder is not on `sys.path`, so both piece scripts add `os.path.dirname(os.path.abspath(__file__))` to it before `import asciimagic`.
- **`.ps1` files** are ASCII-only and use Windows PowerShell 5.1 syntax (no `??`, ternary or `?.`).
- **Commit messages** are plain sentences, with no prefixes and no trailers.
- **The prompt files:**
  - `profile.ps1` sets every PSReadLine colour christmas sets, with `InlinePrediction` in its own try/catch call.
  - `prompt.sh` renders the same prompt byte for byte.
- **The scheme:** every chromatic ANSI colour is above 3.0:1 against the background, and the swatch is distinct from every other style's.

## Review Focus

1. **christmas is unchanged by the move.** Anyone who re-renders christmas expects the same file. Task 1 pins this with a byte comparison.
2. **The loop seam.** Every moving part must be back where it started at t = PERIOD: the arms and their suckers, the mantle's bob, breathing and sway, the weed, the bubbles and the water drift. Task 2's `--check` pins this.
3. **Text over the sand and over the mantle.** The bottom rows sit on the sand, and long lines cross the orange mantle at the top centre. Task 4's previews pin this.
4. **Other window shapes.** In a 2:1 window the crown must survive; in a 4:3 window the arms and coral must. Task 4's previews pin this.
5. **Terminal.app's still.** Frame 0 is all a Terminal.app user sees, so it must show the whole octopus with its arms spread. Task 2 Step 5 pins this.

---

### Task 1: One shared renderer, christmas unchanged

**Files:**
- Create: `scripts/asciimagic.py`
- Modify: `scripts/make-christmas-gif.py` (keeps the tree scene, `flake_at`, `check_snow` and its constants)

**Interfaces:**
- Produces, in `scripts/asciimagic.py`:
  - from today's `make-christmas-gif.py`: `clamp`, `lerp`, `smooth`, `js_round`, `rng`, `hash2`, `noise2`, `fbm` and `gradient`, unchanged
  - `whole_cycles(rate, period) -> float`
  - `class Grid(cols, rows)` with `clear()` and `set(x, y, ch, co)`
  - `SH`, `LOWER_HALF`, `UPPER_HALF`, and the painter tables and constants: `COVER`, `LV`, `BAYER4`, `SIZES`, `DENSITY`, `DOT_SIZE`, `TONE_*` and `INK`
- Also produces `class Look(cols, rows, width, height, fps, period, t0, pal, dims=(), ss=2)`:
  - attributes `cw = width / cols` and `ch = height / rows`, and `frame_count()`
  - `dims` is a tuple of `(colours: frozenset of hex, row_from: int, row_to: int, factor: float)`
- Also produces these functions:
  - `find_font(size)`
  - `paint(g, font, look) -> PIL.Image.Image`
  - `render(make_scene, look) -> list[Image]`
  - `difference(a, b) -> int`
  - `check_loop(frames, make_scene, look)`
  - `quantize(frames, look)`
  - `save(frames, out, look) -> list[Image]`, returning the quantized frames
  - `drawn_colours(look) -> list[tuple]`
  - `check_file(out, q, look)`
  - `main(look, make_scene, description, extra_checks=())`. `extra_checks` are callables run on `make_scene(look.cols, look.rows)` after `check_loop`.

- [ ] **Step 1: Record the baseline.**
  - Run: `git show origin/gifs:christmas.gif > "$SCRATCH/christmas-published.gif"`
  - Then: `$PY -I -B scripts/make-christmas-gif.py "$SCRATCH/christmas-before.gif" --check`
  - Then: `cmp "$SCRATCH/christmas-before.gif" "$SCRATCH/christmas-published.gif"`
  - Expected: `check passed`, and `cmp` prints nothing. If the files differ, `christmas-before.gif` is the bar; ledger a ruling.

- [ ] **Step 2: Move the shared parts.** Nothing changes except where the code lives.
  - In `paint`, each global becomes a `look` attribute: `W`, `H`, `CW`, `CH`, `SS` and `PAL`.
  - christmas's ground dimming becomes `dims=((frozenset(SNOW), GROUND - 1, ROWS, GROUND_DIM),)`. The first matching entry applies `tuple(round(c * (1 - factor)) for c in fill)`, the same expression as today.
  - `drawn_colours` adds the dimmed variant of every colour in every non-zero `dims` entry.
  - `save` computes frame delays in milliseconds with integer arithmetic, as `10 * (ceil((i+1)*100/fps) - ceil(i*100/fps))`. At 15 fps that gives 70, 70, 60, as today.
  - The font size stays `js_round(look.cw / 0.602 * look.ss)`.
  - `main` keeps today's arguments and checks, including `size < 2000000`.

- [ ] **Step 3: Prove christmas is unchanged.**
  - Run: `$PY -I -B scripts/make-christmas-gif.py "$SCRATCH/christmas-after.gif" --check`
  - Then: `cmp "$SCRATCH/christmas-after.gif" "$SCRATCH/christmas-before.gif"`
  - Expected: `check passed` with the same frames, step, seam and snow numbers as Step 1, and `cmp` prints nothing.

- [ ] **Step 4: Commit** `scripts/asciimagic.py` and `scripts/make-christmas-gif.py` with the message "Move the christmas renderer's painter, loop check and GIF writer into a module the next piece can share".

### Task 2: The octopus renderer

**Files:**
- Create: `scripts/make-octopus-gif.py`
- Modify: `scripts/asciimagic.py`, to add `Grid.text`

**Interfaces:**
- Consumes: everything Task 1 produces.
- Produces:
  - `$PY -I -B scripts/make-octopus-gif.py OUT.gif [--check] [--still OUT.png]`
  - module-level `COLS = 108`, `ROWS = 39`, `TOP = 3`, `W, H = 960, 576`, `PERIOD`, `FPS`, `WATER_DRIFT`
  - `PAL`, in the piece's order: `SEA + SAND + ROCK + WEED + CORAL + SKIN + SUCK + EYE + BUB`, with named offsets for each group
  - `make_scene(cols, rows) -> callable(t) -> Grid`
  - `LOOK`, an `asciimagic.Look`
- Adds `Grid.text(x, y, s, co)`, kit.js's: `set(x + i, y, s[i], co)` for each character.

- [ ] **Step 1: Port the piece unchanged.** Port `$SCRATCH/octopus.js` line for line, keeping its rates as they are, so there is no loop yet.
  - Keep the same `rng(29)` draw order.
  - Columns: `cx = COLS // 2` and `ox = cx - 43`. The mantle's `mx` becomes `cx + sin(...) * 3`. The rocks (10, 70) and coral (18, 62, 78) become `x + ox`.
  - The water, ray and sand noise is read at `x - ox`. Weed x is `floor(r() * COLS)`.
  - Rows: every y the piece computes is `+ TOP`, so `bed = 30 + TOP` and `my = 10 + TOP + bob`. The sea gradient's `y / rows` uses `ROWS`.
  - Glyphs are written as `chr()`.

- [ ] **Step 2: Run the check against the unchanged port.**
  - Run: `$PY -I -B scripts/make-octopus-gif.py "$SCRATCH/octopus.gif" --check`
  - Expected: FAIL with `the frame at t = PERIOD is not frame 0: the loop jumps`.

- [ ] **Step 3: Make every motion periodic,** with `PERIOD = 12`. The largest change is +31%, in the sway and the arms' curl. At 8 s the sway would run twice as fast, and 16 s costs a third more frames.
  - These rates go through `whole_cycles(rate, PERIOD)`: weed `1.3`, bob `1.1`, sway `0.4`, breathing `2.2`, arm wave `2.1`, arm curl `0.8` and bubble wobble `3`.
  - Each bubble's `sp` becomes `max(1, round(sp * PERIOD)) / PERIOD`.
  - The water's `x*0.05 + t*0.05` becomes a circle: `+ WATER_DRIFT * cos(OMEGA*t)` on x and `+ WATER_DRIFT * sin(OMEGA*t)` on y, with `WATER_DRIFT = 0.05 * PERIOD / (2*pi)`.
  - The rays' `t*0.2` becomes a constant `RAY_PHASE`, chosen so a ray crosses the upper water.
  - A comment lists every rate before and after.
  - `T0` is chosen for Step 5.

- [ ] **Step 4: Fit the size.**
  - Run Step 2's command with `FPS = 15`, then `12`, then `10`, stopping at the first file under 2,000,000 bytes.
  - If 10 fps is still over, set `WATER_DRIFT = 0`.
  - Comment each try's size in the script.
  - Expected: `check passed` and `palette: N of N drawn colours kept`.

- [ ] **Step 5: Look at it.**
  - Render `--still "$SCRATCH/still.png"`. Put it beside frame 0 of `$SCRATCH/src.gif` in one PNG and look at both.
  - The octopus, arms, suckers, coral, weed and sand should read as the same piece, and frame 0 should show the whole octopus with its arms spread.
  - Adjust `T0`, or the glyph drawing for `o`, `°`, `Y` and `\|/`, until they do. Step 4's check must still pass.

- [ ] **Step 6: Commit** `scripts/make-octopus-gif.py` and `scripts/asciimagic.py` with the message "Add a script that renders the octopus style's background as a seamless loop of ascii-magic-art's octopus piece".

### Task 3: The style and the lists that name every style

**Files:**
- Create: `styles/octopus/scheme.json`, `theme.json`, `profile.ps1`, `prompt.sh`, `meta.json` and `README.md`
- Modify:
  - `README.md`: the theme count, 19 to 20, in every place, and a gallery cell after christmas's
  - `docs/banner.png` and `docs/banner.json`, regenerated
  - `docs/index.html`: `STYLES` and `IMG`
  - `docs/wiki/Styles.md`: a section
  - `CHANGELOG.md`: `### Added` under `[Unreleased]`

**Interfaces:**
- Consumes: Task 2's palette hexes, as the colour source.

- [ ] **Step 1: Add the folder,** six files on christmas's shape.
  - `scheme.json`:
    - `name` is `octopus`.
    - The background is a near-black navy close to the render's dark, and the foreground is the suckers' cream.
    - The ANSI colours come from the skin red, orange or sand gold, weed green, sea blue, coral magenta and bubble cyan. Brighten them where 3.0:1 needs it, and add bright variants.
  - `theme.json`:
    - tab title `OCTOPUS`, with a skin red tab colour
    - `{{BACKGROUND_IMAGE}}` at 0.45 opacity (Task 4 tunes it), `uniformToFill`, `center`
  - `profile.ps1` and `prompt.sh` follow christmas's pattern, with the title `OCTOPUS`.
  - `meta.json` has a description that fits a picker row, and a quote.
  - `README.md` describes the style and the loop, and has a Credits section as christmas's does: the octopus piece, MIT, the copyright line, the script, and any dimming the render does.

- [ ] **Step 2: Run the suites that list every style.**
  - Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/README-Theme-Count.Tests.ps1 tests/README-Banner.Tests.ps1 tests/Style-Meta.Tests.ps1`
  - Expected: FAIL. The README says 19, and the banner and docs site lack `octopus`.

- [ ] **Step 3: Update the lists.**
  - the README counts, set to 20, and the gallery cell, which loads `gifs/octopus.gif`
  - `$PY -I -B scripts/make-banner.py`
  - in `docs/index.html`, a `STYLES` entry built from the style's own files, and an `IMG` entry
  - a `docs/wiki/Styles.md` section in alphabetical order
  - one CHANGELOG `### Added` entry naming the style, its script, the seamless loop, the credit, and that christmas's script now shares its painter with no change to christmas

- [ ] **Step 4: Run the style suites.**
  - Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/README-Theme-Count.Tests.ps1 tests/README-Banner.Tests.ps1 tests/Style-Meta.Tests.ps1 tests/Get-SchemeSwatch.Tests.ps1 tests/Style-PromptParity.Tests.ps1 tests/Style-PSReadLine-Colours.Tests.ps1 tests/Style-Submit.Tests.ps1 tests/Scheme-Contrast.Tests.ps1 tests/Style-README-Accuracy.Tests.ps1 tests/Style-BackgroundFit.Tests.ps1 tests/No-Committed-Backgrounds.Tests.ps1`
  - Expected: all pass.
  - Then run the full suite: `~/TerminalStyles/.claude/tools/run-pester.sh .`
  - Expected: `Failed: 0`.

- [ ] **Step 5: Commit** the folder and the list changes with the message "Add the octopus style".

### Task 4: Tune it behind real text

**Files:**
- Modify: `styles/octopus/theme.json` (the opacity)
- Modify: `scripts/make-octopus-gif.py` (`LOOK.dims`), only if needed

- [ ] **Step 1: Preview.**
  - In scratch, run a copy of `scripts/make-preview.py` with its URL pointed at the local GIF.
  - Also composite frame 0 at 2:1 and 4:3 window shapes with `uniformToFill` / `center`.
  - Look at each.

- [ ] **Step 2: Judge against Review Focus 3 and 4,** and check that there is no band where the image meets the scheme background.
  - If the sand hurts readability, add a `dims` entry for the SAND colours from `bed` down.
  - If the mantle hurts it, add one for the SKIN colours above the arms.
  - Re-render with Task 2's `--check`, which must still pass, before lowering the opacity.
  - The style README's credit names any dimming.

- [ ] **Step 3: Commit** any change with the message "Tune the octopus background so text stays readable over the sand and the mantle".

### Task 5: Publish the image and the screenshot

**Files:**
- `gifs` branch: add `octopus.gif` at the root
- Create: `docs/screenshots/octopus.png`
- Modify: `styles/octopus/README.md` (say the screenshot is a render), `docs/wiki/Styles.md` (the screenshot link)

- [ ] **Step 1: Ask the user** before pushing to `gifs`. Then commit `octopus.gif` at the branch root in a separate worktree of `gifs`, and push.

- [ ] **Step 2: Render the screenshot.**
  - Run: `$PY -I -B scripts/make-preview.py octopus`
  - Expected: `docs/screenshots/octopus.png`, with the background drawn (not "no background").

- [ ] **Step 3: Disclose and test.**
  - The style README says the screenshot is a render, as christmas's does.
  - Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Screenshot-Provenance.Tests.ps1 tests/Style-README-Accuracy.Tests.ps1`, then the full suite.
  - Expected: `Failed: 0`.

- [ ] **Step 4: Commit** with the message "Add the octopus screenshot".
