# Contributing to TerminalStyles

Thanks for helping out. There are two ways to contribute: a **theme**
(a small folder of JSON + an optional prompt script — no PowerShell
internals needed) or **code** (the picker, tuner, apply logic, tests).
This page covers both.

Quick links:

- **Found a bug? Want a feature?** [Open an issue](https://github.com/fcreme/TerminalStyles/issues/new/choose) —
  there are templates for bug reports, feature requests, and theme ideas.
- **Want to start somewhere easy?** Look for the
  [`good first issue`](https://github.com/fcreme/TerminalStyles/labels/good%20first%20issue) label.
- **Have a theme in mind?** Open a
  [theme idea issue](https://github.com/fcreme/TerminalStyles/issues/new/choose) first
  to get a quick yes/no before doing the work (see [Curation model](#curation-model)).

## Where the code lives

```
TerminalStyles.psm1   loads tstyles.ps1 and nothing else
tstyles.ps1           platform + paths + style discovery, and the `tstyles`
                      dispatcher (Invoke-TerminalStyle)
terminals.ps1         which terminal is hosting this session, what it can
                      show, OSC output, zsh/bash staging, Terminal.app profiles
lib/                  the rest of the library, one file per subsystem:
  background.ps1        resolving a style's image + the negative cache
  wtsettings.ps1        Windows Terminal settings.json: JSONC, merge, write
  color.ps1             HSL maths and the OSC packets built from it
  fonts.ps1             the font catalogue, detection, download, install
  applystyle.ps1        apply / reset, and list / current / random
  deletestyle.ps1       style deletion, and the bundled-vs-yours question
  tune.ps1              `tstyles tune` and the style it saves
  picker.ps1            the picker's testable pieces
  previewsession.ps1    whole-file previews recorded on disk: the picker's and
                        tuner's settings.json, the picker's WezTerm module
  help.ps1              `tstyles help`
  update.ps1            install kind, update check, register / uninstall
  vscode.ps1            VS Code's settings.json as text: merge, undo, which editor
  vscodewriter.ps1      VS Code's file I/O: consent, undo records, the picker session
```

Everything under `lib/` is **dot-sourced** into one shared scope, so a function
behaves the same wherever it sits and tests reach it with `InModuleScope
TerminalStyles`. `tstyles.ps1` loads `lib/*.ps1` by enumeration and the publish
allowlist has a single `lib` entry, so **a new file there needs registering
nowhere** — just commit it.

Almost nothing is exported: `Invoke-TerminalStyle` and
`Invoke-TerminalStylesUpdate`, plus the `tstyles` alias. That is why the tests
use `InModuleScope` to reach the internals.

## Contributing a theme

When adding a bundled theme or changing its colors, metadata or preview, run
`python3 scripts/build-theme-pages.py` from the repository root with PowerShell 7
on your path. Commit the generated pages, palette SVGs, sitemap and homepage
links alongside the theme. The generator reads the image URLs in `docs/index.html`.

### The easy way: `tstyles submit`

Made a style with `tstyles create`? Run

```powershell
tstyles submit <name>
```

It checks the style against the catalogue's rules, most of the ones the CI
checks below enforce, and lists any problem it finds. It then
packs it into a zip and opens the **Style submission** issue form in your
browser. Drag the zip into the form and press Submit; no fork, no git, and
no `gifs` branch. The maintainer reviews it with
`scripts/review-submission.ps1`, which opens the PRs that add it, so merging
them is the approval. The rest of this section is the by-hand route, for
themes written in an editor.

A theme is a folder under `styles/<name>/`:

```
styles/<name>/
├── scheme.json    # Windows Terminal color scheme (required)
├── theme.json     # profile-level overrides (optional)
├── profile.ps1    # PowerShell prompt/banner (optional)
├── prompt.sh      # the same prompt for zsh/bash (REQUIRED by CI)
├── meta.json      # one-line description and quote for the picker (REQUIRED by CI)
└── README.md      # description (optional)
```

`meta.json` holds `"description"` (one line, what the picker shows beside
the name, at most 90 characters) and an optional `"quote"`; copy one from
any bundled style. Plain text only: control characters and invisible
formatting characters are refused.

> **`prompt.sh` is not optional in practice.** The module treats it as
> optional, but `tests/Shell-Prompt.Tests.ps1` walks every folder under
> `styles/` and asserts each one has a `prompt.sh` beside its
> `profile.ps1` — then renders it in real zsh **and** bash and checks
> every escape sequence is marked non-printing. A theme without one turns
> the Linux and macOS CI legs red on your first push. Copy the closest
> existing style's `prompt.sh` and adapt it; `styles/sober/prompt.sh` is
> the smallest, `styles/gitbash/prompt.sh` shows git-branch detection.

To develop one, iterate locally first: drop the folder into the `styles`
folder of your data folder (`%LOCALAPPDATA%\TerminalStyles\styles\<name>\`
on Windows, `~/Library/Application Support/TerminalStyles/styles/<name>/`
on macOS, `~/.local/share/TerminalStyles/styles/<name>/` on Linux) and
`tstyles` picks it up on next module load (see
[Creating a Style](docs/wiki/Creating-a-Style.md)).

### scheme.json rules

- `name` must be **unique** across all bundled themes — schemes are
  deduplicated by name, so a duplicate would shadow another theme.
- Include the **full Windows Terminal key set**: `name`, `background`,
  `foreground`, `cursorColor`, `selectionBackground`, plus the 16 ANSI
  slots (`black`, `red`, `green`, `yellow`, `blue`, `purple`, `cyan`,
  `white` and their `bright*` variants). `styles/gitbash/scheme.json`
  shows the complete set.
- Colors must be **6-digit hex** (`#rrggbb`). Shorthand like `#fff`
  silently breaks the picker's swatch rendering.

### theme.json and the background placeholder

`theme.json` holds profile-level overrides (color scheme name, font,
opacity, cursor, padding, background fields). For the background image
field, use the literal string `"{{BACKGROUND_IMAGE}}"`:

```json
"backgroundImage": "{{BACKGROUND_IMAGE}}"
```

`tstyles` substitutes the fetched background (or the user's
`-BackgroundImage` flag) and strips the field if neither is available.
See `styles/umbrella/theme.json` for a full example.

### The two-branch submission flow

Code and images live on different branches — `main` stays binary-free:

1. **Code on `main`:** fork the repo, add the code-only folder
   (`scheme.json` / `theme.json` / `profile.ps1` / `prompt.sh` /
   `meta.json` / `README.md` — **no background image**) under
   `styles/<name>/`, plus the changes below the folder needs, and open
   a PR against `main`.
2. **Image on `gifs`:** if your theme ships a background, put the file
   at the **root** of the [`gifs` branch](https://github.com/fcreme/TerminalStyles/tree/gifs)
   named `<name>.<ext>` (flat naming, no subfolder). `tstyles`
   lazy-fetches it on first use of your style.

Image rules:

- Keep it under **~2 MB**.
- Only submit images you have the **right to redistribute**.
- If multiple formats exist, the priority order is
  `.gif > .png > .jpg > .jpeg`.

### What else a new theme changes

The folder is not the whole change: CI holds the rest of the repo to the
styles that exist, so the same PR updates:

- **The README's theme count.** The README says how many themes ship, in
  digits or in words, in more than one place, and every one must equal the
  number of folders under `styles/` (`tests/README-Theme-Count.Tests.ps1`).
- **The banner.** It states the count and paints one swatch per style. Run
  `python3 scripts/make-banner.py`: it rewrites `docs/banner.png` and
  `docs/banner.json`, the record `tests/README-Banner.Tests.ps1` compares
  with `styles/`.
- **The docs site.** `docs/index.html` lists every style in `const STYLES`
  and its image in `const IMG`, and both must name exactly the folders under
  `styles/` (`tests/Style-Meta.Tests.ps1`).
- **The README gallery.** Add the style's cell to the gallery table in
  `README.md`, in the same form as its neighbours. A cell loads a light
  copy of the background, kept in `thumbs/` on the `gifs` branch and
  linked to the full-size file. With your image in a checkout of `gifs`,
  run `python3 scripts/make-gallery-thumbs.py <that checkout>` (it needs
  `gifsicle`): it writes `thumbs/<name>.gif` there and rewrites
  `docs/gallery-thumbs.json`, the record `tests/README-Gallery.Tests.ps1`
  holds `styles/` and the README to. The record goes in your PR against
  `main`, and `thumbs/<name>.gif` goes to `gifs` with your image. A still
  image gets no copy: its cell shows the file itself, as gitbash's does.

### CI checks on theme PRs

Every PR runs the full Pester suite on pwsh 7, Windows PowerShell 5.1,
macOS and Linux. The files that check a new theme, beyond the four above,
are:

- `tests/Style-Meta.Tests.ps1`: a `meta.json` with a description that fits
  a picker row.
- `tests/Get-SchemeSwatch.Tests.ps1`: a swatch distinct from every other
  style's, so your scheme cannot be a copy.
- `tests/Style-PromptParity.Tests.ps1`: `profile.ps1` and `prompt.sh`
  render the same prompt, byte for byte.
- `tests/Style-PSReadLine-Colours.Tests.ps1`: `profile.ps1` sets every
  PSReadLine colour the other styles set.
- `tests/Style-Submit.Tests.ps1`: the style passes the checks
  `tstyles submit` runs, which are never stricter than the catalogue.

And these, described in more detail:

- **Contrast floor** (`tests/Scheme-Contrast.Tests.ps1`): every
  chromatic ANSI color (`red`, `green`, `yellow`, `blue`, `purple`,
  `cyan` and their `bright*` variants) must be **above 3.0:1 contrast**
  against your scheme's `background`. Black/white are exempt by design.
  If a color is intentionally below the floor and you can argue why,
  add a documented entry to the `$allow` table inside that test file —
  the only current exception is `umbrella/red`, the theme's signature
  blood red at 2.99:1. Tip: light backgrounds make this harder;
  saturated yellows and cyans usually need darkening.
- **No backgrounds on `main`** (`tests/No-Committed-Backgrounds.Tests.ps1`):
  fails if git tracks any `styles/*/background.*` file. Background
  images belong on the `gifs` branch.
- **Your README describes the folder beside it**
  (`tests/Style-README-Accuracy.Tests.ps1`): a `README.md` is optional,
  but if yours carries an `## Includes` section that list is read as a
  claim and checked **both ways** — it must name every file you ship,
  and must not name one you do not. "No `theme.json`" is how you say a
  file is absent; that is a denial rather than a claim and stays legal.
  The same file also fails a README that denies a file it ships, and any
  `#rrggbb` it quotes that sits in no slot of your `scheme.json`.

Run everything locally before pushing:

```powershell
Invoke-Pester -Path .\tests                            # full suite
Invoke-Pester -Path .\tests\Scheme-Contrast.Tests.ps1  # just the contrast guard
```

### Screenshots

After adding a theme, add its entry to [docs/wiki/Styles.md](docs/wiki/Styles.md)
and regenerate the screenshot gallery. Note that
this overwrites **every** screenshot, including the ones that are renders
rather than captures (each says so in its style README) — stage only the
file you meant to change, and redraw a render with
`python3 scripts/make-preview.py <style>`:

```powershell
# Must be run from inside a Windows Terminal tab
pwsh -File .\scripts\capture-screenshots.ps1
git add docs/screenshots/
git commit -m "Refresh theme screenshots"
```

The script applies each theme, captures one PNG of the WT window to
`docs/screenshots/<name>.png`, then restores your original theme. If
you can't run it (no Windows Terminal access), say so in the PR — the
maintainer can do this step for you.

### Curation model

Anyone may submit a theme, through `tstyles submit` or by hand. A style
saved by `tstyles tune` builds on the style it was tuned from, so
`tstyles submit` refuses it; make a style whole with `tstyles create`
instead. **Inclusion in the bundled catalog is at the maintainer's
discretion.** A theme is accepted when:

- it passes the CI checks above,
- it's visually distinct from the existing bundled themes,
- redistribution rights for any image are confirmed, and
- the maintainer likes it.

That last point is subjective by design — the catalog is curated, not
exhaustive. Opening a **theme idea** issue first is encouraged: you get
a yes/no before doing the work. A theme that isn't accepted for
bundling still works perfectly as a local user style and can be shared
from your own fork.

## Contributing code

### Dev setup

```powershell
git clone https://github.com/fcreme/TerminalStyles.git
cd TerminalStyles
Import-Module .\TerminalStyles.psd1 -Force -DisableNameChecking
```

`-DisableNameChecking` is required — the module ships an unapproved
verb (`Apply-StyleDirect`). Tests need Pester 5:

```powershell
# pwsh 7
Install-PSResource -Name Pester -Version '[5.0.0,)' -TrustRepository

# Windows PowerShell 5.1 (ships Pester 3 in-box, which won't work)
Install-Module -Name Pester -MinimumVersion 5.0.0 -Force -SkipPublisherCheck -Scope CurrentUser
```

Then run the suite:

```powershell
Invoke-Pester -Path .\tests
```

CI (`.github/workflows/test.yml`) runs this exact suite on Windows under
**both** pwsh 7 and Windows PowerShell 5.1, and under pwsh on macOS and
Linux. It mocks the PowerShell Gallery throughout. The published module is
installed, updated and uninstalled for real only by
`.github/workflows/live-gallery.yml`, which runs on each `v*` tag and on a
pull request that changes it.

### PowerShell 5.1 compatibility

The whole codebase targets `#Requires -Version 5.1` and must run on
both engines. That means **no**:

- ternary `?:`
- null-coalescing `??` / null-conditional `?.`
- `&&` / `||` pipeline chain operators
- .NET-Core-only APIs

If you only develop in pwsh 7, the 5.1 CI leg will catch slips — but
testing locally in `powershell.exe` saves a round trip.

### Test conventions

- One concern per file, named `<FunctionName>.Tests.ps1`, with a
  `-<Scenario>` suffix for variants (e.g.
  `Apply-StyleDirect-KeepPrompt.Tests.ps1`).
- Use `InModuleScope TerminalStyles { ... }` to reach internal
  (non-exported) functions — see
  `tests/Invoke-TerminalStyle-TuneDispatch.Tests.ps1` for the
  dispatch/mock pattern.
- Use `$TestDrive` for scratch files; never touch the real
  `settings.json` or `%LOCALAPPDATA%` state. The user's own files count
  too: bind `-HomeDir` / `-ZDotDir` / `-Targets` for anything that
  resolves an rc file or a `$PROFILE`, and override
  `$script:TStylesDataRoot` **as well** for anything that reaches
  `Sync-ShellRuntime` or the style cache — the data root is derived from
  the live `$HOME`, so `-HomeDir` alone does not contain it.
  `tests/Zz-RealStateUntouched.Tests.ps1` fails the run if a test got
  this wrong, and names the paths it changed.
- Pin the console; never inherit it. CI runs every leg with stdin and
  stdout redirected, so every console check in the module answers
  "nobody is there", and every picker, prompt and one-time question
  returns before it starts. Run from your terminal, the same checks
  answer yes, and a test that has not pinned them opens the real picker
  or asks the real question. Every caller of `Test-InteractiveConsole`
  is one of those checks — search for the name to list them; install.ps1
  carries a copy of its own. They include the welcome and the WezTerm
  offer at the start of `tstyles` with no style name (`-Target` alone
  included), the font prompt, `tstyles font` with no name, `tstyles
  show`, VS Code consent, `Confirm-Action` and apply.ps1's prompts. A
  test that reaches one mocks `Test-InteractiveConsole` — to `$false`,
  unless that question is what it tests — or binds the seam the
  function has for it (`Invoke-TerminalStyleShow -Interactive`). A test
  that reaches `Confirm-Action` without `-Yes` mocks it instead of
  relying on the console check: to refuse, unless what follows a yes is
  what it tests, and then it is sandboxed as the bullet above says. The
  picker and the tuner also read `[Console]` directly, which nothing can
  mock: a test that gets past those reads skips at run time when a
  console is attached, with `Set-ItResult -Skipped` inside the `It` (a
  `-Skip:` condition is decided at discovery). That is why a run from
  your terminal reports a few tests as skipped that CI runs.
- Anything that starts, drives or installs an application goes through
  a function of its own, and a test that could reach one mocks it:
  today `Install-WezTermViaBrew` (brew), `Open-AppleTerminalProfile`
  (`open`) and `Invoke-AppleTerminalScript` (osascript, which drives
  Terminal.app). `Mock brew` is no substitute: it throws wherever brew
  is not on PATH, the Windows CI legs among them.
- Write JSON fixtures BOM-less:
  `[System.IO.File]::WriteAllText($path, $json, [System.Text.UTF8Encoding]::new($false))`
  — see `tests/Find-WTSettingsPath.Tests.ps1`.

### Repo gotchas

- **Exports are locked** in `TerminalStyles.psd1`: only
  `Invoke-TerminalStyle`, `Invoke-TerminalStylesUpdate`, and the
  `tstyles` alias are exported. New public surface means editing
  `FunctionsToExport` / `AliasesToExport` deliberately.
- **Shipped files are allowlisted** in `scripts/publish.ps1`
  (`$allowlist`). A new file that must ship in the PSGallery package
  has to be added there, or it silently won't be published.
- **Shared field constants:** `$script:TStylesBgFields` and
  `$script:TStylesThemeFields` near the top of `tstyles.ps1` define
  which profile fields a style owns. Merge and reset both consume
  them — touch the constants, not the call sites.
- **`apply.ps1` does NOT duplicate the library.** It used to carry
  copy-pasted forks of six functions, each with a `keep in sync` note;
  two drifted anyway and lost user data. Since 0.8.7 it dot-sources
  `lib/` like everything else, and the comment at the top of the file
  records which forks went wrong and how. Do not reintroduce one.

## Documentation

The README is the short version: what the tool is, how to install it, and
the gallery. Everything else is the wiki, whose pages live in
[`docs/wiki/`](docs/wiki) and are published to the GitHub wiki by
`.github/workflows/wiki.yml` on every push to main. Edit them here, in the
same pull request as the change they describe; an edit made on the wiki
itself is overwritten by the next sync.

The tests read the documentation as the code's claims about itself.
`tests/Get-DocsText.ps1` hands them the README and the wiki pages together,
so a section can move between the two and stay checked.
`tests/Wiki-Links.Tests.ps1` fails a link to a page or heading that does not
exist, and a relative link to a repository file, which resolves against the
wiki and 404s there: link those with a full `https://github.com/...` URL.
Link one page to another as `Page.md`; the sync drops the extension.

## Pull request expectations

- CI must pass on **both** engines (pwsh 7 and Windows PowerShell 5.1).
  Running the suite locally on at least one engine before pushing is
  expected.
- Behavior changes come with tests.
- Keep PRs small and focused — one theme or one fix per PR. Small PRs
  get reviewed fast; sprawling ones stall.

## Releases

Releases are maintainer-driven — contributors never publish to the
PowerShell Gallery. Version bumps, tagging, and publishing follow
[docs/RELEASING.md](docs/RELEASING.md). Your merged change ships with
the next release.
