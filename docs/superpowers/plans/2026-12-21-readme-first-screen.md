# README First Screen Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rework README.md so a visitor sees the pitch, the demo, a one-line install and a light animated gallery before any caveat, with every new claim held to the code by a test.

**Architecture:** README-only change plus guards. A committed script makes light gallery copies on the `gifs` branch under `thumbs/` and writes a manifest on main (`docs/gallery-thumbs.json`), the same pattern as `scripts/make-banner.py` and `docs/banner.json`. Three new Pester files pin the gallery to `styles/` and the manifest, the capability table to `Get-TerminalCapability`, and the new layout to its design.

**Tech Stack:** Markdown/HTML (GitHub-flavoured), Python 3 stdlib + gifsicle 1.96, Pester 5 on pwsh 7 and Windows PowerShell 5.1.

**Spec:** `docs/superpowers/specs/2026-12-21-readme-first-screen-design.md`

## Global Constraints

- Test files are ASCII-only. Windows PowerShell 5.1 reads a BOM-less `.ps1` as ANSI, so a check mark or dash literal breaks parsing: build them as `[string][char]0x2713` and `[string][char]0x2014`.
- Tests run on pwsh 7 and Windows PowerShell 5.1: no `?:`, `??`, `&&`, `||` or other PS7-only syntax. README text is read only through `tests/Get-ReadmeText.ps1`, which normalises CRLF (the Windows CI legs check out CRLF).
- The `gifs` branch root holds what the runtime downloads (`Get-StyleBundledBackground`): never modify a root file. Copies go only under `thumbs/`.
- Pushing to `gifs` needs the owner's OK: stop and ask. Integration follows superpowers:finishing-a-development-branch.
- No new install route and no new claim: quick-start lines come verbatim from the current Install section, feature bullets restate current README sentences, and the capability table is read off `Get-TerminalCapability`.
- These existing tests stay green: README-Theme-Count, README-Banner, Install-Docs, Wiki-Links, README-Install-Size, Target-Defaults-Documented, Contributing-MatchesCI.
- Copy settings, exactly: `gifsicle -O3 --resize-fit-width 320 --colors 96 --lossy=60`. `--resize-fit-width` only shrinks: every source today is at least 400 px wide, and on them it writes the same bytes as `--resize-width 320` (checked on eva); a future source narrower than 320 px keeps its size instead of being enlarged.
- Commits carry no Co-Authored-By trailer (the owner's rule).
- Test runner: `~/TerminalStyles/.claude/tools/run-pester.sh "$PWD" <paths>`. Its last line is `exit=N log=PATH`; list failures with `sed 's/\x1b\[[0-9;]*m//g' PATH | grep -E '^\s*\[-\]'`.

## Review Focus

1. GitHub's renderer, not a local one: Markdown inside `<details>` renders only after a blank line following `</summary>`, and HTML tables pass through as HTML. Task 4 has a layout test for the blank line and renders the README through `gh api markdown` before committing.
2. CRLF on the Windows CI legs: every README regex goes through `Get-ReadmeText`, never a raw read (Task 2 creates it; Tasks 3 and 4 use it).
3. Merge order: the README points at `gifs/thumbs/` copies that exist only after the push. Merged first, the gallery shows broken images. The copies are pushed before the PR merges (finishing step).
4. A style added later: the manifest test fails until the script is rerun, and CONTRIBUTING names the script and the copy to push (Task 1).
5. VS Code's font arrives only after the owner says yes: the table's "once you allow it" cell is checked with the writer both on and off (Task 3).

---

### Task 1: Light gallery copies and their manifest

**Files:**
- Create: `scripts/make-gallery-thumbs.py`
- Create: `docs/gallery-thumbs.json` (written by the script, committed)
- Create: `tests/README-Gallery.Tests.ps1`
- Modify: `tests/Contributing-MatchesCI.Tests.ps1` (two lists)
- Modify: `CONTRIBUTING.md` (the by-hand theme route)
- On the `gifs` branch, in a worktree: create `thumbs/<name>.gif` for the 17 animated styles

**Interfaces:**
- Produces `docs/gallery-thumbs.json`: `{"width":320,"colors":96,"lossy":60,"gifsicle":"<version line>","styles":[{"name","source","sourceBytes","sourceSha256","thumb","thumbBytes"}]}`, styles sorted by name; `source` is the root file name on `gifs` (`eva.gif`, `gitbash.png`); `thumb` is `thumbs/<name>.gif` for a `.gif` source and `null` otherwise, with `thumbBytes` `null` beside it.
- Produces the CLI `python3 scripts/make-gallery-thumbs.py <gifs-checkout>`.

- [ ] **Step 1: Write the failing test**

```powershell
# tests/README-Gallery.Tests.ps1 (header comment: why the copies exist, why a manifest)
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    $script:Styles = @(Get-ChildItem (Join-Path $script:Root 'styles') -Directory |
        Where-Object { Test-Path (Join-Path $_.FullName 'scheme.json') } |
        ForEach-Object { $_.Name } | Sort-Object)
    $path = Join-Path $script:Root 'docs/gallery-thumbs.json'
    $script:Manifest = $null
    if (Test-Path -LiteralPath $path) { $script:Manifest = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json }
    $script:Copies = @($script:Manifest.styles | Where-Object { $_.thumb })
}
Describe 'the gallery copies' {
    It 'has a manifest' {
        $script:Manifest | Should -Not -BeNullOrEmpty -Because 'run: python3 scripts/make-gallery-thumbs.py <gifs checkout>'
    }
    It 'lists every bundled style, and only those' {
        # Sorted here too: Python writes ordinal order, Sort-Object is culture-aware,
        # and Windows PowerShell 5.1's word sort weighs hyphens differently again.
        @($script:Manifest.styles | ForEach-Object { $_.name } | Sort-Object) | Should -Be $script:Styles
    }
    It 'copies every animated background, and only those' {
        foreach ($s in $script:Manifest.styles) {
            if ($s.source -like '*.gif') { $s.thumb | Should -Be "thumbs/$($s.name).gif" -Because $s.name }
            else { $s.thumb | Should -BeNullOrEmpty -Because $s.name }
        }
    }
    It 'makes every copy lighter than its source' {
        foreach ($s in $script:Copies) { $s.thumbBytes | Should -BeLessThan $s.sourceBytes -Because $s.name }
    }
    It 'keeps the copies under a third of what they replace' {
        $sum = ($script:Copies | Measure-Object thumbBytes -Sum).Sum
        $src = ($script:Copies | Measure-Object sourceBytes -Sum).Sum
        $sum | Should -BeLessThan ($src / 3)
    }
}
```

- [ ] **Step 2: Run it to make sure it fails**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/README-Gallery.Tests.ps1`
Expected: `exit=1`; 'has a manifest' and 'lists every bundled style' among the failures.

- [ ] **Step 3: Implement `scripts/make-gallery-thumbs.py <gifs-checkout>`**

Stdlib only (`argparse`, `hashlib`, `json`, `pathlib`, `shutil`, `subprocess`). Exit 2 with a message if `gifsicle` is not on PATH. For each `styles/<name>/` holding `scheme.json` (repo root = the script's parent's parent), take the first of `<gifs>/<name>.gif`, `.png`, `.jpg`, `.jpeg` that exists; exit 1 naming the style if none does. For a `.gif`, run the Global Constraints gifsicle line with `-o <gifs>/thumbs/<name>.gif` (create `thumbs/`). Record bytes and SHA-256; write the manifest with `indent=2`, `sort_keys=True` and a trailing newline. Print one line per style and a total (`17 copies: X MB from Y MB`). Write nothing outside `<gifs>/thumbs/` and `docs/gallery-thumbs.json`. Header comment: what it makes, the settings and why (spec, "Left to the builder"), and that `thumbs/` must be pushed to `gifs`.

- [ ] **Step 4: Make a `gifs` worktree and run the script**

```bash
git -C /Users/cremerius/TerminalStyles fetch -q origin gifs
git -C /Users/cremerius/TerminalStyles worktree add -q -b gifs-thumbs /Users/cremerius/TerminalStyles/.claude/worktrees/gifs-thumbs origin/gifs
python3 -I scripts/make-gallery-thumbs.py /Users/cremerius/TerminalStyles/.claude/worktrees/gifs-thumbs
git -C /Users/cremerius/TerminalStyles/.claude/worktrees/gifs-thumbs status --porcelain
```
Expected: `17 copies: 7.9 MB from 26.3 MB` (within 0.2 MB). `status` lists only `?? thumbs/`: no root file changed.

- [ ] **Step 5: Look at three copies**

Frame 5 of `eva`, `umbrella` and `neon-rain`, source scaled to 320 px beside its copy, in one PNG in the scratchpad (Pillow from `/private/tmp/claude-501/s/199490966294/scratchpad/imgenv`). Expected: no streaks or banding visible at 210 px. If any shows, ledger a Ruling, not a silent settings change: the settings are a spec decision.

- [ ] **Step 6: Run the test to verify it passes**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/README-Gallery.Tests.ps1`
Expected: `exit=0`, 5 passed.

- [ ] **Step 7: Make CONTRIBUTING name the new step (RED then GREEN)**

In `tests/Contributing-MatchesCI.Tests.ps1` add `@{ What = 'the gallery script'; Pattern = 'scripts/make-gallery-thumbs\.py' }` to 'names the steps outside the folder' and `@{ Test = 'README-Gallery' }` to 'names <Test>, which a new theme has to pass'. Run that file: `exit=1` on exactly those two. Then add to CONTRIBUTING's by-hand theme route: add the style's cell to the README gallery, run `python3 scripts/make-gallery-thumbs.py <gifs checkout>`, commit `docs/gallery-thumbs.json`, push `thumbs/<name>.gif` to `gifs`, and name `README-Gallery.Tests.ps1` among the tests. Run again: `exit=0`.

- [ ] **Step 8: Commit both checkouts (do not push `gifs`)**

```bash
git add scripts/make-gallery-thumbs.py docs/gallery-thumbs.json tests/README-Gallery.Tests.ps1 tests/Contributing-MatchesCI.Tests.ps1 CONTRIBUTING.md
git commit -m "Make light copies of the gallery GIFs under thumbs/ on the gifs branch, with a manifest the tests read"
git -C /Users/cremerius/TerminalStyles/.claude/worktrees/gifs-thumbs add thumbs
git -C /Users/cremerius/TerminalStyles/.claude/worktrees/gifs-thumbs commit -m "Add light gallery copies under thumbs/, made by scripts/make-gallery-thumbs.py"
```

### Task 2: The README gallery shows the light copies

**Files:**
- Create: `tests/Get-ReadmeText.ps1`
- Modify: `tests/README-Gallery.Tests.ps1` (second Describe)
- Modify: `README.md:102-133` (the gallery cells)

**Interfaces:**
- Consumes: `docs/gallery-thumbs.json` (Task 1).
- Produces: `Get-ReadmeText -Root <repo>` (README text, CRLF normalised to `\n`) and `Get-ReadmeSection -Text <text> -Heading <name>` (body of `## <name>` up to the next `## ` or the end), both in `tests/Get-ReadmeText.ps1`. A cell format: `<td align="center"><b>NAME</b><br><a href="RAW/SOURCE"><img src="RAW/thumbs/NAME.gif" width="210" alt="NAME"></a></td>` with `RAW = https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/`.

- [ ] **Step 1: Write the helper and the failing test**

`tests/Get-ReadmeText.ps1` defines the two functions above; read with `[System.IO.File]::ReadAllText(path, [System.Text.UTF8Encoding]::new($false))`, then `-replace "`r`n", "`n"`. Comment: why (the CRLF trap README-Install-Size's comment records). Append to `tests/README-Gallery.Tests.ps1`:

```powershell
Describe 'the README gallery' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'Get-ReadmeText.ps1')
        $readme = Get-ReadmeText -Root $script:Root
        $script:Cells = @([regex]::Matches($readme, '(?s)<td[^>]*>\s*<b>([^<]+)</b>(.*?)</td>') |
            ForEach-Object { [pscustomobject]@{ Name = $_.Groups[1].Value; Body = $_.Groups[2].Value } })
        $script:Raw = 'https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/'
    }
    It 'shows every bundled style exactly once' {
        @($script:Cells | ForEach-Object { $_.Name } | Sort-Object) | Should -Be $script:Styles
    }
    It 'shows each animated style through its light copy, linked to the full-size file' {
        foreach ($s in $script:Copies) {
            $cell = @($script:Cells | Where-Object { $_.Name -eq $s.name })[0]
            $want = "<a href=`"$($script:Raw)$($s.source)`"><img src=`"$($script:Raw)$($s.thumb)`""
            $cell.Body | Should -Match ([regex]::Escape($want)) -Because $s.name
        }
    }
}
```

- [ ] **Step 2: Run it to make sure it fails**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/README-Gallery.Tests.ps1`
Expected: `exit=1`; 'shows every bundled style exactly once' passes (all 20 are there today), 'shows each animated style through its light copy' fails.

- [ ] **Step 3: Rewrite the 17 animated cells**

Each takes the Interfaces format. The three still styles (gitbash, sober, phosphor) keep their cells exactly as they are, and the order stays.

- [ ] **Step 4: Run the gallery and README tests**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/README-Gallery.Tests.ps1 tests/README-Theme-Count.Tests.ps1 tests/README-Banner.Tests.ps1`
Expected: `exit=0`.

- [ ] **Step 5: Commit**

```bash
git add tests/Get-ReadmeText.ps1 tests/README-Gallery.Tests.ps1 README.md
git commit -m "The README gallery loads the light copies and links each to its full-size GIF"
```

### Task 3: What changes where

**Files:**
- Create: `tests/README-Capability-Table.Tests.ps1`
- Modify: `README.md` (new `## What changes where` section, placed after the gallery table)

**Interfaces:**
- Consumes: `Get-ReadmeText`, `Get-ReadmeSection` (Task 2).
- Produces: the heading `## What changes where` (Task 4 orders by it).

- [ ] **Step 1: Write the failing test**

```powershell
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
BeforeDiscovery {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    . (Join-Path $PSScriptRoot 'Get-ReadmeText.ps1')
    $section = Get-ReadmeSection -Text (Get-ReadmeText -Root $repoRoot) -Heading 'What changes where'
    $Rows = @($section -split "`n" | Where-Object { $_ -match '^\|' } | Select-Object -Skip 2 | ForEach-Object {
        $c = @($_.Trim().Trim('|') -split '\|' | ForEach-Object { $_.Trim() })
        @{ Label = $c[0]; Cells = @{ OscPalette = $c[1]; Font = $c[2]; Opacity = $c[3]; BackgroundImage = $c[4] } }
    })
}
BeforeAll {
    $repoRoot = Split-Path $PSScriptRoot -Parent
    Import-Module (Join-Path $repoRoot 'TerminalStyles.psd1') -Force -DisableNameChecking *> $null
    . (Join-Path $PSScriptRoot 'Get-ReadmeText.ps1')
    $section = Get-ReadmeSection -Text (Get-ReadmeText -Root $repoRoot) -Heading 'What changes where'
    $script:Labels = @($section -split "`n" | Where-Object { $_ -match '^\|' } | Select-Object -Skip 2 |
        ForEach-Object { ($_.Trim().Trim('|') -split '\|')[0].Trim() })
    $script:Map = @{
        'Windows Terminal'                             = @('WindowsTerminal|Windows')
        'WezTerm on macOS and Linux'                   = @('WezTerm|MacOS', 'WezTerm|Linux')
        'WezTerm on Windows'                           = @('WezTerm|Windows')
        'Terminal.app'                                 = @('AppleTerminal|MacOS')
        'VS Code terminal'                             = @('VSCode|Windows', 'VSCode|MacOS', 'VSCode|Linux')
        'iTerm2, Ghostty, kitty, Alacritty and others' = @('ITerm2|MacOS', 'Ghostty|MacOS', 'Ghostty|Linux',
            'Kitty|MacOS', 'Kitty|Linux', 'Alacritty|Windows', 'Alacritty|MacOS', 'Alacritty|Linux',
            'Unknown|Windows', 'Unknown|MacOS', 'Unknown|Linux')
    }
    $script:Yes = [string][char]0x2713
    $script:No  = [string][char]0x2014
    $script:Cap = { param($k, $p) & (Get-Module TerminalStyles) { param($k, $p) Get-TerminalCapability -Kind $k -Platform $p } $k $p }
}
Describe 'the README''s What changes where table' {
    BeforeAll {
        # One mock, switched by a variable: the runner and CI resolve Pester to the
        # newest installed (6.1 here), and re-mocking inside one It leans on which
        # definition wins, which this suite should not depend on.
        $script:WriterOn = $false
        Mock -ModuleName TerminalStyles Test-VSCodeWriterActive { $script:WriterOn }
    }
    It 'has one row per mapping, covering every kind TerminalStyles tells apart' {
        @($script:Labels | Sort-Object) | Should -Be @($script:Map.Keys | Sort-Object)
        $kinds = @($script:Map.Values | ForEach-Object { $_ } | ForEach-Object { ($_ -split '\|')[0] } | Sort-Object -Unique)
        foreach ($k in 'WindowsTerminal','AppleTerminal','ITerm2','Ghostty','WezTerm','Kitty','Alacritty','VSCode','Unknown') {
            $kinds | Should -Contain $k   # the same list Get-TerminalCapability.Tests.ps1 calls AllKinds
        }
    }
    It '<Label>: every cell says what the code delivers' -ForEach $Rows {
        foreach ($target in $script:Map[$Label]) {
            $kind, $plat = $target -split '\|'
            foreach ($flag in 'OscPalette', 'Font', 'Opacity', 'BackgroundImage') {
                $cell = $Cells[$flag]
                if ($cell -match 'once you allow it') {
                    $script:WriterOn = $true
                    (& $script:Cap $kind $plat)[$flag] | Should -BeTrue -Because "$Label on $plat, $flag, writer on"
                    $script:WriterOn = $false
                    (& $script:Cap $kind $plat)[$flag] | Should -BeFalse -Because "$Label on $plat, $flag, writer off"
                } else {
                    $script:WriterOn = $false
                    ($cell.StartsWith($script:Yes) -or $cell.StartsWith($script:No)) | Should -BeTrue -Because "a cell opens with a check or a dash, not '$cell'"
                    (& $script:Cap $kind $plat)[$flag] | Should -Be $cell.StartsWith($script:Yes) -Because "$Label on $plat, $flag, says '$cell'"
                }
            }
        }
    }
}
```

- [ ] **Step 2: Run it to make sure it fails**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/README-Capability-Table.Tests.ps1`
Expected: `exit=1`; 'has one row per mapping' fails (no section yet, so no rows).

- [ ] **Step 3: Add the section after the gallery table**

```markdown
## What changes where

| Terminal | Colors and prompt | Font | Opacity | Background |
|---|---|---|---|---|
| Windows Terminal | ✓ | ✓ | ✓ | ✓ animated |
| WezTerm on macOS and Linux | ✓ | — your own | ✓ | ✓ animated |
| WezTerm on Windows | ✓ | ✓ | ✓ | ✓ animated |
| Terminal.app | ✓ | — | — | ✓ still, in a new window |
| VS Code terminal | ✓ | ✓ once you allow it | — | — |
| iTerm2, Ghostty, kitty, Alacritty and others | ✓ | — | — | — |

The palette, the cursor color and the prompt repaint instantly on any terminal
that speaks OSC color sequences. On **Windows Terminal** the font, opacity and
animated background come with them, and on **WezTerm** the
opacity and animated background do; off Windows, WezTerm leaves the font to
your own `wezterm.lua`.
```

(The check is U+2713 and the dash U+2014, the characters the test builds. Keep
"opacity and animated background" on one line after "WezTerm": README-Theme-Count
matches that phrase with literal spaces and looks for "WezTerm" in the 160
characters before it.)

- [ ] **Step 4: Run it and the README tests**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/README-Capability-Table.Tests.ps1 tests/README-Theme-Count.Tests.ps1`
Expected: `exit=0` (7 passed in the new file: 1 + 6 rows).

- [ ] **Step 5: Mutation check, then commit**

Change one `✓` in the Windows Terminal row to `—`, run the new file: `exit=1` naming that row. Put it back, run: `exit=0`.

```bash
git add tests/README-Capability-Table.Tests.ps1 README.md
git commit -m "A What changes where table in the README, held cell by cell to Get-TerminalCapability"
```

### Task 4: First screen, quick start, features, folded details

**Files:**
- Create: `tests/README-Layout.Tests.ps1`
- Modify: `README.md` (whole-file reorder)
- Modify: `CHANGELOG.md` (`## [Unreleased]`, new `### Changed` entry)

**Interfaces:**
- Consumes: `Get-ReadmeText`, `Get-ReadmeSection` (Task 2); the gallery table (Task 2); `## What changes where` (Task 3).

- [ ] **Step 1: Write the failing test**

```powershell
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }
BeforeAll {
    $script:Root = Split-Path $PSScriptRoot -Parent
    . (Join-Path $PSScriptRoot 'Get-ReadmeText.ps1')
    $script:Readme = Get-ReadmeText -Root $script:Root
}
Describe 'the README shows the tool before it explains it' {
    It 'puts the pitch, the demo, the quick start and the gallery before any detail' {
        $marks = 'docs/banner.png', 'arrow through', 'picker-demo.gif', '## Quick start', '## Themes',
                 '## What changes where', '## Features', '<details>'
        $at = @($marks | ForEach-Object { $script:Readme.IndexOf($_) })
        $at | Should -Not -Contain -1
        for ($i = 1; $i -lt $at.Count; $i++) {
            $at[$i] | Should -BeGreaterThan $at[$i - 1] -Because "'$($marks[$i])' comes after '$($marks[$i - 1])'"
        }
    }
    It 'gives in the quick start only commands the full install guide gives' {
        $quick = Get-ReadmeSection -Text $script:Readme -Heading 'Quick start'
        $lines = @([regex]::Matches($quick, '(?s)```\w*\n(.*?)```') |
            ForEach-Object { $_.Groups[1].Value -split "`n" } | Where-Object { $_.Trim() })
        $lines.Count | Should -BeGreaterThan 2
        $guide = [regex]::Match($script:Readme, '(?s)<summary><b>All install options</b></summary>(.*?)</details>').Groups[1].Value
        foreach ($l in $lines) { $guide | Should -Match ([regex]::Escape($l.Trim())) -Because "'$l' must be a documented route" }
    }
    It 'leaves a blank line after every summary, so GitHub renders what is folded' {
        $n = [regex]::Matches($script:Readme, '</summary>').Count
        $n | Should -BeGreaterThan 1
        [regex]::Matches($script:Readme, '</summary>\n\n').Count | Should -Be $n
    }
    It 'folds the WezTerm note and the install guide instead of dropping them' {
        $folded = @([regex]::Matches($script:Readme, '(?s)<details>(.*?)</details>') | ForEach-Object { $_.Groups[1].Value }) -join "`n"
        $folded | Should -Match 'allow-passthrough'
        $folded | Should -Match 'tstyles register'
    }
}
```

- [ ] **Step 2: Run it to make sure it fails**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/README-Layout.Tests.ps1`
Expected: `exit=1`; the order, quick-start and summary tests fail.

- [ ] **Step 3: Rewrite README.md in this order**

Line numbers are README.md at BASE (origin/main 46884d0).

1. Banner `<p>` (lines 2-4), unchanged.
2. Badges `<p>` (lines 6-10), adding after the PSGallery badge:
   `<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT"></a>` and
   `<img src="https://img.shields.io/badge/platform-Windows%20%7C%20macOS%20%7C%20Linux-lightgrey" alt="Platforms: Windows, macOS, Linux">`.
3. The pitch, replacing lines 12-18:
   `**Switch terminal themes live.** Run `tstyles` and arrow through 20 themes, each previewing *in your current tab*. **Enter** keeps one; **Esc** puts back exactly how it looked before.`
4. The demo `<p>` (lines 20-22), unchanged.
5. This section:

   ````markdown
   ## Quick start

   **Windows**, in PowerShell (Windows PowerShell 5.1, which comes with Windows, or PowerShell 7):

   ```powershell
   iwr -useb https://raw.githubusercontent.com/fcreme/TerminalStyles/main/install.ps1 | iex
   tstyles
   ```

   **macOS or Linux**, with Homebrew, which brings PowerShell along:

   ```sh
   brew install fcreme/terminalstyles/terminalstyles
   pwsh -NoProfile -Command 'Import-Module "$(brew --prefix)/opt/terminalstyles/libexec/TerminalStyles.psd1" -DisableNameChecking; tstyles register'
   ```

   The second line asks before it adds TerminalStyles to your PowerShell
   `$PROFILE`. Then open a new PowerShell tab (`pwsh`) and run `tstyles`. To
   style zsh and bash too, run `tstyles shell-init` once. Every other way to install is under
   **All install options** below and in the [Install](https://github.com/fcreme/TerminalStyles/wiki/Install) guide.
   ````

6. `## Themes`, then the gallery table (Task 2's cells).
7. `## What changes where` (Task 3), unchanged.
8. This section, restating lines 24-27 and 43-48:

   ```markdown
   ## Features

   - **Esc means undo.** Every theme previews in the tab you are in, and Esc puts back exactly how it looked before. All in one command, all non-destructive.
   - **Works where you are:** Windows Terminal, macOS Terminal.app, iTerm2 and any terminal that speaks OSC color sequences; in zsh and bash, not just PowerShell; on PowerShell 7 and Windows PowerShell 5.1.
   - **Keeps your prompt.** `tstyles <name> -KeepPrompt` leaves Oh My Posh or Starship in charge.
   - **Make your own.** `tstyles create` builds a style from any picture on your computer: it pulls a palette from the image, lets you change any colour, pick a font, a cursor and a prompt, and previews every step live in the tab you are in. Esc puts everything back. The creator needs Windows Terminal for now.
   - **Share it.** `tstyles submit <name>` packs a style up and opens a GitHub form if you'd like it in the bundled set.
   - **WezTerm styles one tab at a time** on macOS and Linux; the details are below.
   ```

9. `<details>`, `<summary><b>WezTerm styles one tab at a time</b></summary>`, a blank line, lines 29-41 verbatim, a blank line, `</details>`.
10. `<details>`, `<summary><b>All install options</b></summary>`, a blank line, lines 52-100 verbatim, a blank line, `</details>`. (`## Install` at line 50 goes; nothing links to it.)
11. `## Documentation`, `## Contributing`, `## License` (lines 135-162), unchanged.

- [ ] **Step 4: Run every README test**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/README-Layout.Tests.ps1 tests/README-Gallery.Tests.ps1 tests/README-Capability-Table.Tests.ps1 tests/README-Theme-Count.Tests.ps1 tests/README-Banner.Tests.ps1 tests/README-Install-Size.Tests.ps1 tests/Install-Docs.Tests.ps1 tests/Wiki-Links.Tests.ps1 tests/Target-Defaults-Documented.Tests.ps1 tests/Contributing-MatchesCI.Tests.ps1`
Expected: `exit=0`.

- [ ] **Step 5: Render it the way GitHub does**

Run: `jq -n --rawfile t README.md '{text: $t, mode: "gfm", context: "fcreme/TerminalStyles"}' | gh api markdown --input - > /private/tmp/claude-501/s/199490966294/scratchpad/readme.html`
Expected: the HTML holds two `<details>` with `<p>` inside each (rendered Markdown, not literal `**`), one `<table>` for the capability table with 6 body rows, and no line starting `| Terminal`.

- [ ] **Step 6: CHANGELOG entry**

Under `## [Unreleased]`, add `### Changed` with one entry in the file's voice, naming the mechanism and the effect: the README now leads with the pitch, the demo, a quick start and the gallery, with the WezTerm note and the full install options folded below. The gallery loads light copies (7.9 MB against 26.3 MB, made by `scripts/make-gallery-thumbs.py` under `thumbs/` on `gifs`), and a capability table is held to `Get-TerminalCapability`. Name the three new tests.

- [ ] **Step 7: Full suite, then commit**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh "$PWD"`
Expected: `exit=0`, 0 failed.

```bash
git add README.md CHANGELOG.md tests/README-Layout.Tests.ps1
git commit -m "README leads with the pitch, the demo, a quick start and the gallery, and folds the details below"
```
