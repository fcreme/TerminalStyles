# Tuner fixes: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `tstyles tune` changes only what the user changed: the style keeps its
colours, unset knobs stay unset, Esc puts back what was there, and the key
legend stays readable.

**Architecture:** The tuner's key loop needs a console, so no test reaches it.
Each decision moves into a small function in `lib/tune.ps1` that the loop calls:
whether saved adjustments still give the style's colours, what each knob holds
and shows, and one key press. The style in use gets one lookup, in
`tstyles.ps1`, shared with `tstyles show` and the hint colour.

**Tech Stack:** PowerShell 7 and Windows PowerShell 5.1, Pester 5/6.

**Spec:** `docs/superpowers/specs/2026-12-08-tuner-fixes-design.md`

## Global Constraints

- Code and tests run on Windows PowerShell 5.1: no `??`, `?.`, ternary or `&&`.
  `.ps1` string literals stay ASCII.
- Every user-facing message is a claim: true on every path that prints it.
- Never run `tstyles tune`, `delete` or `reset` against the real machine. A test
  that moves `$script:TStylesDataRoot` or `$script:TStylesModuleRoot` saves it
  in `BeforeEach` and restores it in `AfterEach`.
- No script blocks in a `-ForEach` row inside `InModuleScope`: they run in the
  module loaded at discovery, whose data root is the real one. Rows hold plain
  values, and the test's body switches on them.
- On pwsh 7 the string operators and `Should -BeExactly` ignore ESC and BEL.
  Code compares packets with `[string]::Equals($a, $b,
  [System.StringComparison]::Ordinal)`; tests with `tests/Assert-SameBytes.ps1`.
- `scheme.json` and `theme.json` are read only through `Read-StyleJson`.
- A comment that explains a rule this plan removes goes with it.
- Each task adds its entry under `## [Unreleased]`, `### Fixed` in
  `CHANGELOG.md`: the mechanism and what the user saw, in the style around it.
- Commits carry no attribution trailer (the user's standing rule).
- Test runner, from the worktree root:
  `~/TerminalStyles/.claude/tools/run-pester.sh . <test files>`. It prints
  failures and `exit=<rc> log=<path>`.

## Review Focus

1. **A style the old bug already linked wrongly:** its `tune.json` says the base,
   0 and 0, and its colours are its own. It opens on those, and Enter keeps
   them. (Task 1)
2. **A hand-made style whose `tune.json` only names a base**, to borrow its
   background: it opens on its own colours, and nothing is said. (Task 1)
3. **A machine with one monospace font, and a style that sets none:** the font
   knob moves between `(not set)` and that font's name, never its letters.
   (Task 2)
4. **A `theme.json` with a null, empty or wrong value, or a real opacity of 0:**
   the first three are not set, and 0 stays 0. (Task 2)
5. **The style in use was deleted, or its `scheme.json` broken:** Esc still puts
   the terminal back. (Task 3)

---

### Task 1: A style keeps its colours (#16)

**Files:**
- Modify: `lib/tune.ps1` (`Test-TuneBaseMoved` line 256, `Save-TunedStyle` 389,
  `Resolve-TuneSeed` 705, `Get-TuneSeedNotice` 1004, and in
  `Invoke-TerminalStyleTune` the seed at 1271-1296, the scratch `tune.json` at
  1440 and the save at 1858)
- Modify: `lib/deletestyle.ps1` (`Get-StyleTuneChild` line 240,
  `Show-StyleDeletePlan` 672-692)
- Modify: `docs/wiki/Using-tstyles.md:109-117`, `CHANGELOG.md`
- Create: `tests/Tune-OwnColours.Tests.ps1`
- Test: `tests/Resolve-TuneSeed.Tests.ps1`, `tests/Tune-SeedAndRestore.Tests.ps1`,
  `tests/Tune-LineageAndFont.Tests.ps1`, `tests/Delete-Style.Tests.ps1`

**Interfaces:**
- Produces:
  - `Test-TuneAdjustmentsHold -StyleDir <string> -BaseDir <string> -Brightness
    <int> -Saturation <int>` -> `[bool]`. It replaces `Test-TuneBaseMoved`.
  - `Resolve-TuneSeed`'s object: `BaseChanged` becomes `AdjustmentsDropped` and
    `ChangedBaseName` becomes `RecordedBase`; `LineageBaseDir` and
    `BaseColoursBaked` go. Everything else keeps its name.
  - `Get-TunePreviewBase -Seed <seed>` -> `[string]`, a style name.
  - `Save-TunedStyle` loses `-LineageBaseDir`.

**Rules:**
- Adjustments hold when the packet (`Get-SchemeOscPacket`) of the base's scheme,
  adjusted, is the packet of the style's own scheme. They also hold when either
  file cannot be read: dropping them over a locked file would lose them.
- A style is marked as having its own colours when `tune.json`'s
  `baseFingerprint` is the fingerprint of its own `scheme.json`.
- `Resolve-TuneSeed`, in this order:
  1. No `tune.json`: the style itself, at 0 and 0.
  2. One that cannot be read or names no base, or whose brightness or
     saturation is not a number: `TuneUnusable`, as today. The numbers are
     converted before anything is decided.
  3. The base resolves to another folder, the style is not marked, and the
     adjustments hold: the base and the recorded numbers, as today.
  4. The base resolves to the style itself: the style at 0 and 0.
  5. Anything else: the style at 0 and 0, with `LineageBase` the recorded base.
     Unless it is marked, also `BaseMissing` when the base does not resolve, and
     `AdjustmentsDropped` and `RecordedBase` when a recorded number is not 0.
- `Save-TunedStyle` records as `baseFingerprint` the base's when `$LineageBase`
  is `$BaseName` (`-ceq`), and otherwise that of the `scheme.json` it has just
  written: the mark.
- `Get-TunePreviewBase`: the working base when it has a background file of its
  own (`Get-BackgroundFileIn`), otherwise `LineageBase`, or `BaseName` when
  there is none. The preview's scratch `tune.json` names it, written with
  `ConvertTo-Json`.
- `Get-StyleTuneChild` asks `Resolve-TuneSeed` about every other style, and
  lists those it would open from the style being deleted with a brightness or
  saturation that is not 0. `KeepsAdjustments` is whether they hold against
  `-RevealDir`. `HasFingerprint` goes.

**Copy:**
- The notice, in place of both "has changed since" and "colours are baked in"
  (first line Warn, second Dim). The "is gone" one stays:

  ```
    This style's colours no longer match 'eva' plus its saved adjustments.
    Brightness and saturation start at 0, from the colours it has now.
  ```

- The delete prompt, Gray, in place of "re-seeds from the bundled one"; the
  line about a missing fingerprint goes:
  `  - 'eva-night' was tuned from this style and keeps its brightness and
  saturation: the bundled one has the same colours` (one line).

- [ ] **Step 1: Write the failing tests** in `tests/Tune-OwnColours.Tests.ps1`
  (header and imports as in `tests/Resolve-TuneSeed.Tests.ps1`):

```powershell
Describe 'a tuned style keeps its colours' {
    InModuleScope TerminalStyles {
        BeforeAll {
            . (Join-Path $PSScriptRoot 'Assert-SameBytes.ps1')
            $script:enc = [System.Text.UTF8Encoding]::new($false)

            function script:Set-Colours([string]$Dir, [string]$Background) {
                [void][System.IO.Directory]::CreateDirectory($Dir)
                [System.IO.File]::WriteAllText((Join-Path $Dir 'scheme.json'),
                    ('{"name":"' + (Split-Path -Leaf $Dir) + '","background":"' + $Background + '","foreground":"#ffe8e8"}'), $script:enc)
            }
            function script:Set-Tune([string]$Json) {
                [System.IO.File]::WriteAllText((Join-Path $script:night 'tune.json'), $Json, $script:enc)
            }
            # What a style paints, with the sliders where they are.
            function script:Get-Look([string]$Dir, [int]$Brightness = 0, [int]$Saturation = 0) {
                Get-SchemeOscPacket -Scheme (Get-AdjustedScheme -Brightness $Brightness -Saturation $Saturation `
                    -Scheme (Read-StyleJson -StyleDir $Dir -FileName 'scheme.json'))
            }
            # `tstyles tune <Name>`, the brightness knob moved by -Press, and a save.
            function script:Invoke-Tune([string]$Name, [int]$Press = 0, [string]$SaveAs = $Name) {
                $dir  = Get-StyleDir -StyleName $Name
                $seed = Resolve-TuneSeed -StyleName $Name -StyleDir $dir
                $b    = $seed.Brightness + $Press
                $from = Read-StyleJson -StyleDir $seed.BaseDir -FileName 'scheme.json'
                $lineage = if ($seed.LineageBase) { $seed.LineageBase } else { $seed.BaseName }
                [void](Save-TunedStyle -SaveName $SaveAs -OpenedStyleDir $dir `
                    -AdjustedScheme (Get-AdjustedScheme -Scheme $from -Brightness $b -Saturation $seed.Saturation) `
                    -BaseStyleDir $seed.BaseDir -BaseName $seed.BaseName -LineageBase $lineage `
                    -Brightness $b -Saturation $seed.Saturation -Opacity 100 -FontFace 'Menlo' -FontSize 12)
            }
        }
        BeforeEach {
            $script:savedData   = $script:TStylesDataRoot
            $script:savedModule = $script:TStylesModuleRoot
            $script:TStylesDataRoot   = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesModuleRoot = $script:TStylesDataRoot
            $script:eva   = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'eva'
            $script:night = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'eva-night'
            script:Set-Colours $script:eva '#602040'
            script:Invoke-Tune 'eva' -35 'eva-night'
        }
        AfterEach {
            $script:TStylesDataRoot   = $script:savedData
            $script:TStylesModuleRoot = $script:savedModule
        }

        It 'opens on them, and a save keeps them: <Case>' -ForEach @(
            @{ Case = 'nothing changed';                             Slider = -35; Says = $null }
            @{ Case = 'eva rewritten with the same colours';         Slider = -35; Says = $null }
            @{ Case = 'saved before fingerprints existed';           Slider = -35; Says = $null }
            @{ Case = 'eva changed';                                 Slider = 0;   Says = "no longer match 'eva'" }
            @{ Case = 'its own scheme.json edited';                  Slider = 0;   Says = "no longer match 'eva'" }
            @{ Case = 'eva gone';                                    Slider = 0;   Says = "'eva' is gone" }
            @{ Case = 'saved while eva was gone, and eva back';      Slider = 0;   Says = $null }
            @{ Case = 'saved by an older version after eva changed'; Slider = 0;   Says = $null }
            @{ Case = 'the same, with the brightness moved';         Slider = 0;   Says = "no longer match 'eva'" }
            @{ Case = 'a hand-made tune.json that only names eva';   Slider = 0;   Says = $null }
        ) {
            switch ($Case) {
                'eva rewritten with the same colours' {
                    [System.IO.File]::WriteAllText((Join-Path $script:eva 'scheme.json'),
                        '{ "foreground": "#FFE8E8", "name": "eva", "background": "#602040" }', $script:enc)
                }
                'saved before fingerprints existed' { script:Set-Tune '{"base":"eva","brightness":-35,"saturation":0}' }
                'eva changed'                       { script:Invoke-Tune 'eva' -20 }
                'its own scheme.json edited'        { script:Set-Colours $script:night '#204060' }
                'eva gone'                          { Remove-Item -LiteralPath $script:eva -Recurse -Force }
                'saved while eva was gone, and eva back' {
                    $parked = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
                    Move-Item -LiteralPath $script:eva -Destination $parked
                    script:Invoke-Tune 'eva-night' -10
                    Move-Item -LiteralPath $parked -Destination $script:eva
                }
                # The base's fingerprint, beside numbers measured from the style.
                { $_ -in 'saved by an older version after eva changed', 'the same, with the brightness moved' } {
                    script:Invoke-Tune 'eva' -20
                    $b = if ($Case -match '^the same') { -10 } else { 0 }
                    script:Set-Tune ('{"base":"eva","baseFingerprint":"' + (Get-StyleSchemeFingerprint -StyleDir $script:eva) +
                        '","brightness":' + $b + ',"saturation":0}')
                }
                'a hand-made tune.json that only names eva' {
                    script:Set-Colours $script:night '#204060'
                    script:Set-Tune '{"base":"eva"}'
                }
            }
            $own  = script:Get-Look $script:night
            $seed = Resolve-TuneSeed -StyleName 'eva-night' -StyleDir $script:night

            Assert-SameBytes -Expected $own -Because 'the tuner opens on the colours the style has' `
                -Actual (script:Get-Look $seed.BaseDir $seed.Brightness $seed.Saturation)
            $seed.Brightness | Should -Be $Slider
            $said = @(Get-TuneSeedNotice -Seed $seed | ForEach-Object { $_.Text }) -join ' '
            if ($Says) { $said | Should -Match $Says } else { $said | Should -BeNullOrEmpty }

            foreach ($n in 1, 2) {
                script:Invoke-Tune 'eva-night'
                Assert-SameBytes -Actual (script:Get-Look $script:night) -Expected $own -Because "save $n changed no knob"
            }
            $after = Resolve-TuneSeed -StyleName 'eva-night' -StyleDir $script:night
            @(Get-TuneSeedNotice -Seed $after).Count | Should -Be 0 -Because 'the save settled it'
            ([System.IO.File]::ReadAllText((Join-Path $script:night 'tune.json')) | ConvertFrom-Json).base |
                Should -Be 'eva' -Because 'its background comes through the base'
        }

        It 'keeps a change made on its own colours, and starts from 0 next time' {
            script:Invoke-Tune 'eva' -20
            $want = script:Get-Look $script:night -10
            script:Invoke-Tune 'eva-night' -10
            Assert-SameBytes -Actual (script:Get-Look $script:night) -Expected $want

            $seed = Resolve-TuneSeed -StyleName 'eva-night' -StyleDir $script:night
            Assert-SameBytes -Expected $want -Actual (script:Get-Look $seed.BaseDir $seed.Brightness $seed.Saturation)
            @(Get-TuneSeedNotice -Seed $seed).Count | Should -Be 0 -Because 'nothing was dropped: the save made the colours its own'
        }

        It 'previews the background of <From>: <Case>' -ForEach @(
            @{ Case = 'on its base''s colours';                     From = 'eva' }
            @{ Case = 'on its own colours';                         From = 'eva' }
            @{ Case = 'on its own colours, with an image of its own'; From = 'eva-night' }
        ) {
            if ($Case -match 'own colours') { script:Invoke-Tune 'eva' -20 }
            if ($Case -match 'image') { [System.IO.File]::WriteAllText((Join-Path $script:night 'background.png'), 'png') }
            Get-TunePreviewBase -Seed (Resolve-TuneSeed -StyleName 'eva-night' -StyleDir $script:night) | Should -Be $From
        }
    }
}
```

- [ ] **Step 2: Run it.** `run-pester.sh . tests/Tune-OwnColours.Tests.ps1`.
  Expected: FAIL on every row that changes something, 'nothing changed' and
  'saved before fingerprints existed' passing.

- [ ] **Step 3: Implement** the rules and the notice in `lib/tune.ps1`, leaving
  `Test-TuneBaseMoved` for Step 8, which removes its last caller. Rewrite the
  comments on `Resolve-TuneSeed`, the seed object,
  `Get-StyleSchemeFingerprint` and the tuner's seed block to say what is true
  now, and no longer than that needs.

- [ ] **Step 4: Run it again.** Expected: PASS.

- [ ] **Step 5: Change the tests that pinned the old rule.**
  - `tests/Resolve-TuneSeed.Tests.ps1`, 'seeds a tuned style from its tune.json
    deltas': the tuned `scheme.json` becomes the base's through
    `Get-AdjustedScheme` at -10 and 5.
  - `tests/Tune-SeedAndRestore.Tests.ps1`:
    - 'a tuned style does not double-apply': each `$adj` becomes eva's scheme
      through `Get-AdjustedScheme` at -35 and 20; the notice test expects `no
      longer match 'eva'`; 'keeps seeding a tune.json written before
      fingerprints existed' goes (the new file has it).
    - 'stays quiet when the base cannot be read': write `{ not json` over the
      base's `scheme.json` instead of mocking the fingerprint.
    - 'a tune.json the seeder cannot use': `mytheme`'s `scheme.json` becomes
      eva's at -35 and 10; the 'drift' row rewrites eva's `scheme.json` with
      the background `#806060`.
    - The renamed fields, everywhere.
  - `tests/Tune-LineageAndFont.Tests.ps1`: the last three tests of 'a drifted
    base does not cost the style its ancestry' go (the new file has them); the
    two before them use the renamed fields and no `-LineageBaseDir`, and the
    changed eva gets the background `#6a5066`. At -35 the two it has now are
    both black, so the adjustments hold.

- [ ] **Step 6: Write the failing delete tests** in
  `tests/Delete-Style.Tests.ps1`, in place of the one test in 'the prompt
  describes what will actually happen to a tuned child' and its
  `New-ChildTune`. In its `BeforeEach` the shadow's background becomes
  `#a08080`: darkened by 35, the greys there are all black, and black holds
  against black. Its other two `scheme.json` writes go.

```powershell
        It 'the promise matches what the next tune really does: <Case>' -ForEach @(
            @{ Case = 'the bundled one has other colours';     Bundled = '#608060'; Own = '';        Says = 'loses' }
            @{ Case = 'the bundled one has the same colours';  Bundled = '#a08080'; Own = '';        Says = 'keeps' }
            @{ Case = 'its sliders were at 0 already';         Bundled = '#608060'; Own = '#333333'; Says = 'nothing' }
        ) {
            [System.IO.File]::WriteAllText((Join-Path $script:bundledEva 'scheme.json'),
                ('{ "background":"' + $Bundled + '", "name":"eva" }'))
            $scheme = Get-AdjustedScheme -Scheme (Read-StyleJson -StyleDir $script:shadowEva -FileName 'scheme.json') -Brightness -35 -Saturation 10
            if ($Own) { $scheme.background = $Own }
            [System.IO.File]::WriteAllText((Join-Path $script:childDir 'scheme.json'), ($scheme | ConvertTo-Json))
            [System.IO.File]::WriteAllText((Join-Path $script:childDir 'tune.json'), '{"base":"eva","brightness":-35,"saturation":10}')

            $plan = Get-StyleDeletePlan -Name 'eva'
            $plan.RevealDir | Should -Not -BeNullOrEmpty
            $out = Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500
            # The delete itself, then the question the prompt was answering.
            Move-StyleDirectoryToTrash -Plan $plan
            $seed = Resolve-TuneSeed -StyleName 'eva-night' -StyleDir $script:childDir
            $sliders = "$($seed.Brightness)/$($seed.Saturation)"

            switch ($Says) {
                'loses' {
                    $out | Should -Match "'eva-night' loses the brightness -35 and saturation \+10"
                    $sliders | Should -Be '0/0'
                }
                'keeps' {
                    $out | Should -Match "'eva-night' was tuned from this style and keeps its brightness and saturation"
                    $sliders | Should -Be '-35/10'
                }
                'nothing' {
                    $out | Should -Not -Match 'eva-night'
                    $sliders | Should -Be '0/0'
                }
            }
        }
```

  And, beside 'names the styles that lose their adjustments', `'is not stopped
  by a tuned style it cannot read'`: a child whose `tune.json` is
  `{"base":"mine","brightness":"nope"}`; `Get-StyleDeletePlan -Name 'mine'` is
  `Ok` with no `Children`.

- [ ] **Step 7: Run it.** Expected: all four FAIL.

- [ ] **Step 8: Implement** the rule and the copy in `lib/deletestyle.ps1`, and
  remove `Test-TuneBaseMoved`. Run it again. Expected: PASS.

- [ ] **Step 9: The wiki.** The paragraph at `docs/wiki/Using-tstyles.md:109`
  becomes:

  > The tuner opens on the colors your theme has now. While those are still the
  > theme you tuned *from* plus the brightness and saturation you saved, the
  > sliders come back where you left them, as after a **Save as**. Otherwise they
  > start at 0: after you **Overwrite** a theme that wasn't tuned from another
  > one, because its new colors are its own and the same adjustments on top would
  > darken or saturate it twice over; and when the theme you tuned from has
  > changed or is gone, which the tuner tells you. The opacity and font you saved
  > come back either way.

- [ ] **Step 10: Run** the five test files plus `tests/Save-TunedStyle.Tests.ps1`,
  `tests/Get-TuneSavePlan.Tests.ps1`, `tests/Tune-StyleNamePaths.Tests.ps1`,
  `tests/Style-Json-One-Reader.Tests.ps1` and
  `tests/Get-StyleBundledBackground-Inherit.Tests.ps1`. Expected: PASS.

- [ ] **Step 11: CHANGELOG, then commit:** `Keep a tuned style's own colours`.

---

### Task 2: A knob nobody set stays unset (#29)

**Files:**
- Modify: `lib/tune.ps1` (`New-TunedThemeObject` line 14, `Save-TunedStyle`,
  `Resolve-TuneSeed`, and in `Invoke-TerminalStyleTune` the font list, `$bar`,
  the rows in `$drawMenu` and the Left and Right keys)
- Modify: `lib/help.ps1:187-195`, `docs/wiki/Using-tstyles.md:81-88`,
  `CHANGELOG.md`
- Create: `tests/Tune-Knobs.Tests.ps1`
- Test: `tests/Get-MonospaceFontList.Tests.ps1:124-156`

**Interfaces:**
- Consumes: Task 1's `Resolve-TuneSeed`.
- Produces:
  - `Get-StyleThemeKnobs -StyleDir <string>` -> an object with `Opacity`
    (`[int]`), `FontFace` (`[string]`) and `FontSize` (`[int]`), each `$null`
    when the style's `theme.json` does not set it. Never throws.
  - `Resolve-TuneSeed`'s `Opacity`, `FontFace` and `FontSize`: the same, `$null`
    when not set.
  - `New-TunedThemeObject` and `Save-TunedStyle` take `[Nullable[int]]$Opacity`,
    `[string]$FontFace` and `[Nullable[int]]$FontSize`.
  - `Step-TuneNumber -Value <Nullable[int]> -Step <int> -Min <int> -Max <int>
    [-Start <int>]` -> `[int]`.
  - `Get-TuneFontStop -Face <string>` -> `[string[]]`, always an array; `''` is
    "not set".
  - `Step-TuneFontFace -Face <string> -Stops <string[]> -Step <int>` ->
    `[string]`.
  - `Get-TuneKnobRow -Brightness <int> -Saturation <int> -Opacity
    <Nullable[int]> -FontFace <string> -FontSize <Nullable[int]>` -> five
    objects, top to bottom, with `Label`, `Display` and `Value`.

**Rules:**
- A value is set when it is there, is not null and is not empty; a number must
  also convert to one. `[int]$null` and `[int]''` are both 0, and 0 is a real
  opacity. The same rule reads `opacity`, `fontFace` and `fontSize` from
  `tune.json`, so a wrong one there no longer makes the file `TuneUnusable`.
- A style opened from its base takes each knob from `tune.json`, then its own
  `theme.json`, then the base's. Any other takes it from its own `theme.json`.
- A save writes `opacity`, `font.face` and `font.size` only when set. With
  neither font knob set, the base theme's `font` is left as it is, whatever it
  is; with one set, a `font` that is not an object becomes one. `tune.json`
  leaves out `opacity`, `fontFace` and `fontSize` when they are not set.
- `Step-TuneNumber`: an unset value becomes `-Start`, whichever way it is
  pressed (opacity 100, size 12); a set one moves by `-Step` and stays between
  `-Min` and `-Max`.
- `Get-TuneFontStop` is `Get-MonospaceFontList -Current $Face`, with `''` first
  when the style sets no font. The tuner calls it once, at the start. Do not
  wrap `Get-MonospaceFontList` in `@()`: it returns its list as one object, and
  `@()` nests it.

- [ ] **Step 1: Write the failing tests** in `tests/Tune-Knobs.Tests.ps1`, one
  `Describe` inside `InModuleScope`, its data root and module root moved and put
  back as in Task 1. A helper writes a style folder from the JSON it is given;
  every `scheme.json` is `{"name":"<name>"}`, so adjustments always hold.

  1. `'reads <Json>'`, `Get-StyleThemeKnobs` over rows of `theme.json`, opacity,
     face, size:

```powershell
            @{ Json = '{"opacity":85,"font":{"face":"Hack","size":14}}';          Opacity = 85;    Face = 'Hack'; Size = 14 }
            @{ Json = '{"opacity":0}';                                            Opacity = 0;     Face = $null;  Size = $null }
            @{ Json = '{"colorScheme":"mine"}';                                   Opacity = $null; Face = $null;  Size = $null }
            @{ Json = '{"opacity":null,"font":{"face":null,"size":null}}';        Opacity = $null; Face = $null;  Size = $null }
            @{ Json = '{"opacity":"","font":{"face":"","size":""}}';              Opacity = $null; Face = $null;  Size = $null }
            @{ Json = '{"opacity":"thick","font":{"face":"Hack","size":"big"}}';  Opacity = $null; Face = 'Hack'; Size = $null }
            @{ Json = '{"font":"Menlo"}';                                         Opacity = $null; Face = $null;  Size = $null }
            @{ Json = 'not json';                                                 Opacity = $null; Face = $null;  Size = $null }
```

  2. `'a tuned style takes its opacity from <From>'`, `Resolve-TuneSeed` with
     the base's `theme.json` at 80: `tune.json` (60, own 70) gives 60; its own
     `theme.json` (70, none in `tune.json`) gives 70; its base's (none in
     either) gives 80; and `nowhere` (none anywhere) gives `$null`.
  3. `'a save writes only what is set: <Case>'`, `New-TunedThemeObject
     -ColorScheme 'mine'`, its result through `ConvertTo-Json` and back. `Keys`
     is its property names, sorted and joined with commas; `Font` is
     `$round.font | ConvertTo-Json -Compress`:

```powershell
            @{ Case = 'nothing';                    Theme = '{"colorScheme":"mine"}';                Set = @{};                    Keys = 'colorScheme';         Font = $null }
            @{ Case = 'the opacity';                Theme = '{"colorScheme":"mine"}';                Set = @{ Opacity = 0 };       Keys = 'colorScheme,opacity'; Font = $null }
            @{ Case = 'the font face';              Theme = '{"colorScheme":"mine"}';                Set = @{ FontFace = 'Hack' }; Keys = 'colorScheme,font';    Font = '{"face":"Hack"}' }
            @{ Case = 'the font size';              Theme = '{"colorScheme":"mine"}';                Set = @{ FontSize = 14 };     Keys = 'colorScheme,font';    Font = '{"size":14}' }
            @{ Case = 'nothing, over an odd font';  Theme = '{"colorScheme":"mine","font":"Menlo"}'; Set = @{};                    Keys = 'colorScheme,font';    Font = '"Menlo"' }
            @{ Case = 'the face, over an odd font'; Theme = '{"colorScheme":"mine","font":"Menlo"}'; Set = @{ FontFace = 'Hack' }; Keys = 'colorScheme,font';    Font = '{"face":"Hack"}' }
```

  4. `'a style that sets none still sets none after a save'`: a style whose
     `theme.json` is `{"colorScheme":"mine"}`, seeded, then saved over itself
     with the seed's values. `tune.json` has none of `opacity`, `fontFace` and
     `fontSize`; seeding again gives three `$null`s; and, with
     `Get-StyleBundledBackground` mocked to `$null`, `Merge-StyleIntoSettings`
     into a profile with opacity 60 and font Hack 15 leaves those three alone
     and sets `colorScheme` to `mine`.
  5. `'<Value> moved by <Step> is <Want>'`, `Step-TuneNumber -Min 0 -Max 100
     -Start 100`: 50 by -5 is 45; 0 by -5 is 0; 98 by 5 is 100; `$null` by 5 is
     100; `$null` by -5 is 100; 0 by 5 is 5.
  6. `'the font knob goes from <Face> to <Want>'`, `Step-TuneFontFace -Stops
     @('', 'Menlo', 'Hack')`: `''` by 1 is Menlo; `''` by -1 is Hack; Hack by 1
     is `''`.
  7. The machine with one font:

```powershell
        It 'on a machine with one font, the knob moves between not set and its name' {
            Mock Get-InstalledFontFamily { 'Cascadia Code' }
            $stops = Get-TuneFontStop -Face ''
            $one = Step-TuneFontFace -Face '' -Stops $stops -Step 1
            $one | Should -BeExactly 'Cascadia Code'
            Step-TuneFontFace -Face $one -Stops $stops -Step 1 | Should -BeExactly ''
            Step-TuneFontFace -Face $one -Stops (Get-TuneFontStop -Face $one) -Step 1 | Should -BeExactly 'Cascadia Code'
        }
```

  8. The rows:

```powershell
        It 'shows each knob: <Case>' -ForEach @(
            @{ Case = 'not set'; Knobs = @{ Opacity = $null; FontFace = ''; FontSize = $null }
               Want = 'Opacity|(not set)|', 'Font face|< (not set) >|', 'Font size|(not set)|' }
            @{ Case = 'set';     Knobs = @{ Opacity = 0; FontFace = 'Hack'; FontSize = 14 }
               Want = 'Opacity|[o---------]|0%', 'Font face|< Hack >|', 'Font size|[--o-------]|14' }
        ) {
            $shown = @(Get-TuneKnobRow -Brightness -35 -Saturation 10 @Knobs | ForEach-Object { "$($_.Label)|$($_.Display)|$($_.Value)" })
            $shown | Should -Be (@('Brightness|[---o------]|-35', 'Saturation|[-----o----]|+10') + $Want)
        }
```

  9. `'the tuner sets <_> only from the style and the keys'` `-ForEach
     'opacity', 'fontFace', 'fontSize'`, over `Invoke-TerminalStyleTune`'s AST:
     three assignments to that variable, whose right sides all match
     `^(\$seed\.|Step-Tune)`. And `'the tuner draws its rows from
     Get-TuneKnobRow'`: one call to it, inside `$drawMenu`.

  In `tests/Get-MonospaceFontList.Tests.ps1`, the last two tests of 'always
  hands back an array' ('the tuner must NOT wrap the call' and 'the tuner call
  site yields font names') go: test 7 measures what they stood in for.

- [ ] **Step 2: Run it.** Expected: FAIL, the functions are not recognized, and
  4 and 9 fail on the values.

- [ ] **Step 3: Implement** in `lib/tune.ps1`. The two readers of `theme.json` in
  `Resolve-TuneSeed` become `Get-StyleThemeKnobs`. `$fontList`, `$fontIdx` and
  the line that picks the first font go.

- [ ] **Step 4: Say so.**
  - `lib/help.ps1`, tune topic, after "brightness, saturation, opacity, font
    face, and font size.": `A knob the style does not set shows (not set), and`
    / `a save leaves it out unless you change it.`
  - `docs/wiki/Using-tstyles.md`, a paragraph after the font face one: "A theme
    that sets no opacity or font shows `(not set)` on that knob, and a save
    leaves it out unless you change it."

- [ ] **Step 5: Run** `tests/Tune-Knobs.Tests.ps1`,
  `tests/Get-MonospaceFontList.Tests.ps1`, `tests/Tune-OwnColours.Tests.ps1`,
  `tests/Tune-SeedAndRestore.Tests.ps1`, `tests/Tune-LineageAndFont.Tests.ps1`,
  `tests/Resolve-TuneSeed.Tests.ps1`, `tests/Save-TunedStyle.Tests.ps1`,
  `tests/Save-TunedStyle-Encoding.Tests.ps1`,
  `tests/Tune-SaveReplacesAndChrome.Tests.ps1`,
  `tests/Invoke-TerminalStyleTune.Tests.ps1`,
  `tests/Show-TerminalStyleHelp.Tests.ps1` and `tests/Wiki-Links.Tests.ps1`.
  Expected: PASS.

- [ ] **Step 6: CHANGELOG, then commit:** `Leave a font and opacity nobody set
  out of a tuned style`.

---

### Task 3: Esc puts back what was there, under a legend you can read (#30, #69)

**Files:**
- Modify: `tstyles.ps1` (after `Get-CurrentStyleName`, line 960)
- Modify: `lib/tune.ps1` (`Resolve-TuneOpenedScheme`, `Restore-TuneBaseLook`,
  and in `Invoke-TerminalStyleTune` `$openedScheme`, `$hint`, the comment above
  `$chrome`, the legend in `$drawMenu` and `$restoreBaseLook`)
- Modify: `lib/picker.ps1` (`Invoke-TerminalStyleShow` 1170-1180; the comment on
  `Get-RevertOscPacket`'s `$StartingScheme`), `lib/color.ps1` (`Get-HintEscape`)
- Modify: `CHANGELOG.md`
- Test: `tests/Restore-TuneBaseLook.Tests.ps1`,
  `tests/Get-RevertOscPacket.Tests.ps1`, `tests/Tune-SeedAndRestore.Tests.ps1`,
  `tests/Tune-SaveReplacesAndChrome.Tests.ps1`,
  `tests/Invoke-TerminalStyleTune.Tests.ps1`

**Interfaces:**
- Produces:
  - `Get-CurrentStyleScheme` -> the parsed `scheme.json` of the style in use, or
    `$null` when there is none, it is gone, or it cannot be read. Never throws.
  - `Restore-TuneBaseLook`'s `-OpenedScheme` becomes `-StartingScheme`.
- `Resolve-TuneOpenedScheme` goes, and so does `Get-HintEscape`'s `-Scheme`,
  which only the tuner passed.

**Rules:**
- The tuner reads `$startingScheme = Get-CurrentStyleScheme` once, where
  `$openedScheme` was, before anything is painted. A save that fails part way
  must not change what goes back.
- `Invoke-TerminalStyleShow` and `Get-HintEscape` use the same function in place
  of their own lookups.
- The legend is drawn in `$ui.Dim`, the colour fitted on every redraw.

- [ ] **Step 1: Write the failing tests.**
  - `tests/Restore-TuneBaseLook.Tests.ps1`, in the first `Describe` (rename
    `-OpenedScheme` throughout the file):

```powershell
        It 'puts back <Want> when the style in use is <InUse>' -ForEach @(
            @{ InUse = 'rain';           Want = 'rain' }
            @{ InUse = 'none';           Want = 'the terminal''s own colours' }
            @{ InUse = 'gone';           Want = 'the terminal''s own colours' }
            @{ InUse = 'broken';         Want = 'the terminal''s own colours' }
        ) {
            $styles = Join-Path $script:TStylesDataRoot 'styles'
            foreach ($s in @{ rain = '{"name":"rain","background":"#102030"}'; broken = '{ not json' }.GetEnumerator()) {
                [void][System.IO.Directory]::CreateDirectory((Join-Path $styles $s.Key))
                [System.IO.File]::WriteAllText((Join-Path (Join-Path $styles $s.Key) 'scheme.json'), $s.Value)
            }
            $script:inUse = if ($InUse -eq 'none') { $null } else { $InUse }
            Mock Get-CurrentStyleName { $script:inUse }
            Mock Test-WezTermPerTab { $false }
            $script:oscSent = [System.Collections.Generic.List[string]]::new()
            Mock Write-HostOscPacket { $script:oscSent.Add($Packet); $true }

            Restore-TuneBaseLook -State $script:tuneState -StartingScheme (Get-CurrentStyleScheme) | Should -Be 'reverted'

            $expected = if ($Want -eq 'rain') { Get-SchemeOscPacket -Scheme ([pscustomobject]@{ background = '#102030' }) } else { Get-OscResetPacket }
            $script:oscSent.Count | Should -Be 1
            Assert-SameBytes -Actual $script:oscSent[0] -Expected $expected
        }
```

  - `tests/Get-RevertOscPacket.Tests.ps1`: the last test becomes 'the tuner puts
    back the style in use, not the one it is tuning'. In the tuner's AST,
    `$startingScheme` is assigned once, from `Get-CurrentStyleScheme`, before
    the first `[Console]::Out.Write`; the `Restore-TuneBaseLook` call matches
    `-StartingScheme \$startingScheme`. In `Restore-TuneBaseLook`'s, the
    `Get-RevertOscPacket` call matches `\$StartingScheme`.
  - `tests/Tune-SaveReplacesAndChrome.Tests.ps1`, in 'the tuner menu stays
    legible at every brightness': `'fits the key legend to the previewed
    background too'`. In the tuner's AST, the one string holding `Esc cancel`
    starts with `"$($ui.Dim)`, and nothing calls `Get-HintEscape`.
  - `tests/Invoke-TerminalStyleTune.Tests.ps1`: rename `-OpenedScheme`.
  - `tests/Tune-SeedAndRestore.Tests.ps1`: the Describe 'Esc restores the style
    the tuner was opened on' goes, and so do the lines on
    `Resolve-TuneOpenedScheme` in 'the one-hop guards' and the bullet on Esc in
    the file's header.

- [ ] **Step 2: Run the five.** Expected: the new tests FAIL, and so does every
  call that passes `-StartingScheme`.

- [ ] **Step 3: Implement.** Correct the comments that say Esc puts back the
  style the tuner was opened on, and the one above `$chrome` that says the hint
  line has always been fitted.

- [ ] **Step 4: Run** the five plus `tests/Style-Show.Tests.ps1`,
  `tests/Picker-HintContrast.Tests.ps1`, `tests/Tune-Knobs.Tests.ps1` and
  `tests/Preview-Wiring.Tests.ps1`. Expected: PASS.

- [ ] **Step 5: CHANGELOG** (one entry for Esc, one for the legend), **then
  commit:** `Put back the style in use when a tune is cancelled`.
