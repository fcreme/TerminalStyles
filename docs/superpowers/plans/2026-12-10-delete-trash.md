# Delete and Trash Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `tstyles delete` names the tuned styles that lose or change the background they show from the style being deleted, applies the style in use again when it is one of them, ends on a line that agrees with its ERASE lines, and no longer believes a trash date in the future.

**Architecture:** All code changes are in `lib/deletestyle.ps1`: one new pure function (`Get-StyleBackgroundChild`), new fields on the plan `Get-StyleDeletePlan` returns, new lines in `Show-StyleDeletePlan`, one new step after the move in `Invoke-TerminalStyleDelete`, and a `-Now` on `Get-StyleTrashTimestamp`. The background question is answered by asking the existing resolver (`Get-StyleBundledBackground -NoFetch`), never by repeating its tiers. Docs are `lib/help.ps1` (delete topic) and `CHANGELOG.md`.

**Tech Stack:** PowerShell (Windows PowerShell 5.1 and pwsh 7), Pester 5.

**Spec:** `docs/superpowers/specs/2026-12-10-delete-trash-design.md`

## Global Constraints

- Windows PowerShell 5.1 syntax: no `??`, no ternary, no `?.`. Every `.ps1` file stays ASCII.
- `return ,$x` inside a caller's `@()` nests; member access on an empty array yields one `$null` (project with `ForEach-Object`); `-Skip:` is decided at discovery; `-match` ignores case and matches substrings (`'ERASE'` matches `is erased`).
- Sandboxing (CLAUDE.md): every test sandboxes `$script:TStylesDataRoot`, `$script:TStylesModuleRoot` and `$script:TStylesCurrent` under `$TestDrive` and puts them back in `AfterEach`. A test that can reach the delete's re-apply or module rewrite mocks `Apply-StyleDirect` and `Write-WezTermTabModule`. Windows Terminal tests mock `Find-WTSettingsPath` to a `$TestDrive` file. No test reaches the network: Task 3 pins that with a mocked `Invoke-WebRequest`.
- Every new screen line is a claim, printed exactly when the thing it says happens. Copy in this plan is verbatim; `<x>` marks a value filled in.
- Colours, as `Show-StyleDeletePlan`'s header comment sets them: Yellow for actions, Red for what does not come back, Gray for what is kept.
- Tests go in `tests/Delete-Style.Tests.ps1`, inside `InModuleScope TerminalStyles`, using its helpers: `script:New-Style <root> <name> [-Tuned]` (defined in the first Describe; `-Tuned` writes `tune.json` `{"base":"eva"}`), `script:Initialize-ActiveStyleFixture` / `script:Restore-ActiveStyleFixture` (in "deleting the active style performs the reset the prompt itemised"), `script:New-TrashAged` (in "the trash can be read back, and a style put back"). Screen output is captured with `6>&1 | Out-String -Width 500`.
- Each new test fails on main (58e7b01) before its fix. Step 2 of each task confirms it.
- CHANGELOG: one entry per fix under `## [Unreleased]` / `### Fixed`, at the top of that list, in task order (Task 1's directly under `### Fixed`, each later one after the previous). Name the mechanism and what the user sees, in the surrounding prose style.
- Commit messages are plain sentences, no prefixes, no trailers.
- Run tests with `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Delete-Style.Tests.ps1` from the worktree root; the full suite with `~/TerminalStyles/.claude/tools/run-pester.sh .`. Passing means `Tests Passed: N, Failed: 0` and `exit=0`.

## Review Focus

1. **Planning a delete must never reach the network or write a marker.** `Get-StyleBundledBackground` without `-NoFetch` makes four 10-second attempts and writes a 30-day `.no-background` marker for the bundled style; a consent screen must do neither. Pinned in Task 3: "plans without fetching or writing anything".
2. **A trash stamp a few hours ahead is still believed.** A fresh stamp is local time, so a user who moved a timezone east sees today's deletions "in the future" by hours. Only more than one day ahead is unreadable. Pinned in Task 1: "still reads a stamp less than a day ahead".
3. **A failed move repaints nothing.** The re-apply belongs after the move lands, like the existing reconciliation. Pinned in Task 4: "applies nothing when the move fails".
4. **A style applied with `-KeepPrompt`, or with no prompt, does not gain one** when it is applied again. Pinned in Task 4: "applies again without a prompt when none was loaded".
5. **The WezTerm per-tab rewrite keeps the new-tab default.** `Apply-StyleDirect` would make the child the default; the module is rewritten with the record's name instead. Pinned in Task 4: "rewrites the tab module with the new-tab default unchanged".

---

### Task 1: A trash date in the future is not believed (#67)

**Files:**
- Modify: `lib/deletestyle.ps1` (`Get-StyleTrashTimestamp` ~697-745, `Get-StyleTrashEntry` ~536)
- Modify: `CHANGELOG.md`
- Test: `tests/Delete-Style.Tests.ps1`: Context `'Get-StyleTrashTimestamp'` (~418) and Context `'Get-StyleTrashEntry'` (~1705)

**Interfaces:**
- Produces: `Get-StyleTrashTimestamp -Name <string> -Fallback <datetime> [-Now <datetime>]` returns `-Fallback` for a stamp later than `$Now.AddDays(1)`. `Get-StyleTrashEntry -Now` passes its own `$Now` through, so `Get-StyleTrashSweepTarget -Now`, the listing and the plan share one clock.

- [ ] **Step 1: Write the failing tests**

In Context `'Get-StyleTrashTimestamp'`:

```powershell
It 'falls back for a stamp more than a day in the future' {
    # Releases 0.8.20-0.8.23 stamped in the current culture; th-TH writes 2569.
    $now = [datetime]::new(2026, 12, 10, 12, 0, 0)
    $fb  = [datetime]::new(2026, 11, 1)
    Get-StyleTrashTimestamp -Name 'mine-25691210-120000' -Fallback $fb -Now $now | Should -Be $fb
    Get-StyleTrashTimestamp -Name 'mine-20261212-120000' -Fallback $fb -Now $now | Should -Be $fb
}

It 'still reads a stamp less than a day ahead' {
    # Stamps are local time; a move east puts a fresh one hours ahead.
    $now = [datetime]::new(2026, 12, 10, 12, 0, 0)
    Get-StyleTrashTimestamp -Name 'mine-20261211-000000' -Fallback ([datetime]::new(2020, 1, 1)) -Now $now |
        Should -Be ([datetime]::new(2026, 12, 11, 0, 0, 0))
}
```

In Context `'Get-StyleTrashEntry'` (a helper here makes a folder with a given name and sets its LastWriteTime with `[System.IO.Directory]::SetLastWriteTime`):

```powershell
It 'dates a folder stamped in the Thai calendar by its LastWriteTime' {
    $thai = Join-Path (Get-StyleTrashRoot) 'gone-25691101-120000'
    New-Item -ItemType Directory -Path $thai -Force | Out-Null
    [System.IO.Directory]::SetLastWriteTime($thai, (Get-Date).AddDays(-30))

    $row = @(Get-StyleTrashEntry) | Where-Object Name -eq 'gone-25691101-120000'
    $row.Expired  | Should -BeTrue
    $row.DaysLeft | Should -BeLessThan 0
    @(Get-StyleTrashSweepTarget | ForEach-Object Name) | Should -Contain 'gone-25691101-120000'
}

It 'puts a newer deletion of the name first, ahead of a Thai-dated one' {
    $thai = Join-Path (Get-StyleTrashRoot) 'gone-25691101-120000'
    New-Item -ItemType Directory -Path $thai -Force | Out-Null
    [System.IO.Directory]::SetLastWriteTime($thai, (Get-Date).AddDays(-5))
    $newer = script:New-TrashAged -Name 'gone' -DaysAgo 1

    (@(Get-StyleTrashEntry | Where-Object StyleName -eq 'gone')[0]).Path | Should -Be $newer `
        -Because 'tstyles restore takes the first match, newest first'
}
```

- [ ] **Step 2: Run them and see them fail**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Delete-Style.Tests.ps1`
Expected: the first two fail with a parameter error ("A parameter cannot be found that matches parameter name 'Now'"); the two entry tests fail on `Expired` / the `Path` comparison.

- [ ] **Step 3: Implement**

`Get-StyleTrashTimestamp`: add `[datetime]$Now = (Get-Date)` to `param`. After `TryParseExact` succeeds, return `-Fallback` when `$parsed -gt $Now.AddDays(1)`, else `$parsed`. Add a paragraph to the docstring: why (the culture-stamped releases, th-TH's 2569, a wrong clock), and why there is no lower bound (an early stamp only expires a folder sooner, and the delete lists every folder it erases before anyone confirms). `Get-StyleTrashEntry`: pass `-Now $Now` in its `Get-StyleTrashTimestamp` call.

- [ ] **Step 4: Run the file and see it pass**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Delete-Style.Tests.ps1`
Expected: `Failed: 0`, `exit=0`.

- [ ] **Step 5: CHANGELOG entry**, directly under `## [Unreleased]` / `### Fixed`:

```markdown
- **A trash folder dated in the future is dated by its last write instead.** Releases 0.8.20 to 0.8.23 stamped a deleted style's folder in the current culture's calendar, and under th-TH (the Thai Buddhist calendar) the year is 2569. `Get-StyleTrashTimestamp` read that stamp as a date 543 years away, so the folder never expired, `tstyles trash` gave it about 198,000 days left, and `tstyles restore` put it back ahead of a newer deletion of the same name. A stamp more than a day later than now is now unreadable, and the folder's LastWriteTime is used, as for a folder with no stamp; a clock that was set wrong is caught the same way. Less than a day ahead is still believed, since stamps are local time. `Get-StyleTrashEntry` hands its own clock to the reader, so the listing, the sweep and the delete prompt agree.
```

- [ ] **Step 6: Commit**

```bash
git add lib/deletestyle.ps1 tests/Delete-Style.Tests.ps1 CHANGELOG.md
git commit -m "Date a trash folder stamped in the future by its last write"
```

---

### Task 2: The closing line agrees with the ERASE lines (#70, first half)

**Files:**
- Modify: `lib/deletestyle.ps1` (`Get-StyleDeletePlan` ~383-390 and ~471, `Show-StyleDeletePlan` ~693)
- Modify: `CHANGELOG.md`
- Test: `tests/Delete-Style.Tests.ps1`: Context `'the delete says how to undo itself'` (~1855)

**Interfaces:**
- Consumes: `Get-StyleTrashEntry -Now`, `Get-StyleTrashSweepTarget -Now` (Task 1).
- Produces: plan field `ErasesOwnCopy` (`[bool]`, default `$false`).

- [ ] **Step 1: Write the failing tests**

```powershell
It 'says the copy being deleted now is kept when an older copy of the name is erased' {
    script:New-TrashAged -Name 'mine' -DaysAgo 30 | Out-Null
    $plan = Get-StyleDeletePlan -Name 'mine'
    $plan.ErasesOwnCopy | Should -BeTrue
    $out = Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500
    $out | Should -Match '- ERASE mine-\d{8}-\d{6}, deleted over'
    $out | Should -Match "The 'mine' you are deleting now is not erased: tstyles restore mine puts it back\."
    $out | Should -Not -Match "Nothing of 'mine' is erased"
}

It 'keeps the usual closing line when only other names are erased' {
    script:New-TrashAged -Name 'precious' -DaysAgo 30 | Out-Null
    script:New-TrashAged -Name 'mine' -DaysAgo 2 | Out-Null   # inside the window: not erased
    $plan = Get-StyleDeletePlan -Name 'mine'
    $plan.ErasesOwnCopy | Should -BeFalse
    (Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500) |
        Should -Match "Nothing of 'mine' is erased: tstyles restore mine puts it back\."
}
```

- [ ] **Step 2: Run them and see them fail**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Delete-Style.Tests.ps1`
Expected: the first fails (`ErasesOwnCopy` is `$null`). The second passes on main (`$null | Should -BeFalse` passes): it is the control that pins the unchanged screen.

- [ ] **Step 3: Implement**

In `Get-StyleDeletePlan`: add `ErasesOwnCopy = $false` to the plan object. Replace `$plan.SweepTargets = @(Get-StyleTrashSweepTarget)` with one `$now = Get-Date` passed to both reads:
- `$plan.SweepTargets = @(Get-StyleTrashSweepTarget -Now $now)`
- `$plan.ErasesOwnCopy = (@(Get-StyleTrashEntry -Now $now | Where-Object { $_.Expired -and $_.StyleName -eq $Name }).Count -gt 0)`. `-eq` is the comparison `Invoke-TerminalStyleRestore` uses (~923); no second regex, no second date rule.

In `Show-StyleDeletePlan`, the last bullet: when `$Plan.ErasesOwnCopy`, print in Gray `  - The '<name>' you are deleting now is not erased: tstyles restore <name> puts it back.`; otherwise the existing line, unchanged. Extend the comment above it with why.

- [ ] **Step 4: Run the file and see it pass**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Delete-Style.Tests.ps1`
Expected: `Failed: 0`, `exit=0`. The existing "still tells the truth about what the delete erases" still passes.

- [ ] **Step 5: CHANGELOG entry**, after Task 1's:

```markdown
- **The delete prompt no longer says nothing of a style is erased right after listing an older copy of it to erase.** `Show-StyleDeletePlan` printed `ERASE <folder>` in red for each trash folder past its 7 days, then always ended on "Nothing of '<name>' is erased: tstyles restore <name> puts it back." When one of those folders was an earlier deletion of the same name, the two lines contradicted each other. The plan now records whether a folder it will erase is a copy of this name, read from `Get-StyleTrashEntry` with the same name comparison `tstyles restore` uses, and then the last line reads "The '<name>' you are deleting now is not erased". The usual screen is unchanged.
```

- [ ] **Step 6: Commit**

```bash
git add lib/deletestyle.ps1 tests/Delete-Style.Tests.ps1 CHANGELOG.md
git commit -m "Say which copy of the name is kept when the delete erases an older one"
```

---

### Task 3: Name the tuned styles that lose or change the background they show (#18, the screen)

**Files:**
- Modify: `lib/deletestyle.ps1`: new `Get-StyleBackgroundChild` after `Get-StyleTuneChild` (~284); `Get-StyleDeletePlan` (~383-390, ~463); `Show-StyleDeletePlan` (after the `Children` loop, ~675)
- Modify: `lib/help.ps1` (delete topic, ~276-277)
- Modify: `CHANGELOG.md`
- Test: `tests/Delete-Style.Tests.ps1`: a new Describe `'the prompt names tuned styles that show this style''s background'`, placed after `'the prompt describes what will actually happen to a tuned child'`

**Interfaces:**
- Produces: `Get-StyleBackgroundChild -StyleDir <string> [-RevealDir <string>]` (RevealDir `[AllowEmptyString()][AllowNull()]`), returning unrolled `[pscustomobject]@{ Name = <string>; Change = 'loses' | 'switches' }` rows in `Get-AvailableStyles` order. Plan field `BackgroundChildren` (`@()` default). Task 4 reads both.

**The rule** (spec, Decisions 1): a style other than `-StyleDir` is affected exactly when `Get-StyleBundledBackground -StyleDir <its dir> -NoFetch` returns a path for which `Test-PathIsUnderRoot -Path <that> -Root <StyleDir>` is true. Change is `'switches'` when `-RevealDir` is given and either `Get-StyleBundledBackground -StyleDir <RevealDir> -NoInherit -NoFetch` returns a path or `Test-StyleResolved -StyleDir <RevealDir> -NoInherit` is false; else `'loses'`. Skip the style itself with `Test-SameStyleDirectory`, as `Get-StyleTuneChild` does. Pure: never fetches, never writes.

- [ ] **Step 1: Write the failing tests**

Fixture (BeforeEach): split roots like `'the prompt describes what will actually happen to a tuned child'` (`$script:dataRoot`, `$script:modRoot`, `TStylesCurrent` under the case root). Data root: `mine` (`New-Style -Tuned`, plus a `background.png` of a few bytes), `mine-dark` (`tune.json` `{"base":"mine","brightness":-20,"saturation":0}`), `mine-font` (`tune.json` `{"base":"mine"}`: font or opacity only), `mine-own` (`tune.json` `{"base":"mine"}` and its own `background.png`). Module root: `eva`. Shadow pair for the `switches` cases: bundled `eva` in the module root, the user's `eva` (`New-Style -Tuned`) with a `background.png` in the data root, child `eva-night` (`tune.json` `{"base":"eva"}`). `Mock Invoke-WebRequest { throw 'no network in tests' }`.

```powershell
It 'names every style showing an image from this folder, font-only tunes included' {
    $rows = @(Get-StyleBackgroundChild -StyleDir (Get-StyleDir -StyleName 'mine'))
    @($rows | ForEach-Object Name) | Should -Be @('mine-dark', 'mine-font')
    @($rows | ForEach-Object Change) | Should -Be @('loses', 'loses')
}

It 'says loses, and the resolver agrees once the folder is gone' {
    $plan = Get-StyleDeletePlan -Name 'mine'
    @($plan.BackgroundChildren | ForEach-Object Name) | Should -Contain 'mine-font'
    $out = Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500
    $out | Should -Match "- 'mine-font' loses the background it shows from 'mine'"
    $out | Should -Not -Match "'mine-own'"
    Move-StyleDirectoryToTrash -Plan $plan
    Get-StyleBundledBackground -StyleDir (Get-StyleDir -StyleName 'mine-font') -NoFetch | Should -BeNullOrEmpty
}

It 'says switches when the bundled style has an image, and the resolver agrees' {
    # bundled eva gets a background.png
    $plan = Get-StyleDeletePlan -Name 'eva'
    $plan.RevealDir | Should -Not -BeNullOrEmpty
    $out = Show-StyleDeletePlan -Plan $plan 6>&1 | Out-String -Width 500
    $out | Should -Match "- 'eva-night' shows the bundled 'eva' background instead of the one from your 'eva'"
    Move-StyleDirectoryToTrash -Plan $plan
    Get-StyleBundledBackground -StyleDir (Get-StyleDir -StyleName 'eva-night') -NoFetch |
        Should -BeLike (Join-Path $script:modRoot '*')
}

It 'says switches for a bundled style not downloaded yet' {
    # bundled eva has no image, no cache, no marker: Test-StyleResolved is false
    (@(Get-StyleBackgroundChild -StyleDir (Get-StyleDir -StyleName 'eva') -RevealDir (Join-Path (Join-Path $script:modRoot 'styles') 'eva'))[0]).Change |
        Should -Be 'switches'
}

It 'says loses when the bundled style is known to have no image' {
    # an in-date marker: cache/eva/.no-background = {"schemaVersion":1,"kind":"absent","at":"<UtcNow 'o'>"}
    (@(Get-StyleBackgroundChild -StyleDir (Get-StyleDir -StyleName 'eva') -RevealDir (Join-Path (Join-Path $script:modRoot 'styles') 'eva'))[0]).Change |
        Should -Be 'loses'
}

It 'plans without fetching or writing anything' {
    Get-StyleDeletePlan -Name 'eva' | Out-Null
    Should -Invoke Invoke-WebRequest -Times 0 -Exactly
    Test-Path -LiteralPath (Get-StyleCacheDir -StyleName 'eva') | Should -BeFalse
}
```

And one help assertion in the same Describe:

```powershell
It 'tstyles help delete names the background too' {
    $detail = (Get-TerminalStyleHelpData | Where-Object Name -eq 'delete').Detail -join ' '
    $detail | Should -Match 'or the background it\s+shows from this one'
}
```

- [ ] **Step 2: Run them and see them fail**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Delete-Style.Tests.ps1`
Expected: every new test but "plans without fetching" fails (`Get-StyleBackgroundChild` is not recognized; no such lines). "plans without fetching" may pass on main, since main never asks about backgrounds: it is the guard for Step 3.

- [ ] **Step 3: Implement**

- `Get-StyleBackgroundChild` per the rule above, with a docstring saying why it asks the resolver instead of repeating its tiers and why only `-NoFetch`.
- Plan: add `BackgroundChildren = @()`; after the `Children` line, `$plan.BackgroundChildren = @(Get-StyleBackgroundChild -StyleDir $dir -RevealDir $plan.RevealDir)`.
- Screen: after the `Children` loop, one Yellow line per row:
  - loses: `  - '<child>' loses the background it shows from '<name>'`
  - switches: `  - '<child>' shows the bundled '<name>' background instead of the one from your '<name>'`
- Help: lines 276-277 become

```
"confirmation says which of the two will happen, and names any style",
"tuned from this one that loses its adjustments or the background it",
"shows from this one.",
```

- [ ] **Step 4: Run the file and see it pass**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Delete-Style.Tests.ps1`
Expected: `Failed: 0`, `exit=0`.

- [ ] **Step 5: CHANGELOG entry**, after Task 2's:

```markdown
- **The delete prompt names the tuned styles that lose the background they show from the style being deleted.** A tuned style with no image of its own shows its base's, found by name, so deleting the base moved that image to the trash: if the name went, the tuned style had no background, and if it reverted to a bundled style, it showed the bundled one's. The prompt named tuned styles only for their brightness and saturation, and not at all when both were 0, as for a style tuned only for its font or opacity. `Get-StyleBackgroundChild` asks `Get-StyleBundledBackground`, without reaching the network, which styles show an image from the folder being deleted, and the prompt says of each that it "loses the background it shows from '<name>'" or "shows the bundled '<name>' background instead". `tstyles help delete` says so.
```

- [ ] **Step 6: Commit**

```bash
git add lib/deletestyle.ps1 lib/help.ps1 tests/Delete-Style.Tests.ps1 CHANGELOG.md
git commit -m "Name the tuned styles that lose the background they show from a deleted style"
```

---

### Task 4: Apply the style in use again when its background changes (#18, the re-apply)

**Files:**
- Modify: `lib/deletestyle.ps1`: `Get-StyleDeletePlan` (~383-390, ~429, after `BackgroundChildren`); `Show-StyleDeletePlan` (after the background lines); `Invoke-TerminalStyleDelete` (after the `WasActive` / `WasDefault` branches, ~1119)
- Modify: `lib/help.ps1` (delete topic)
- Modify: `CHANGELOG.md` (Task 3's entry)
- Test: `tests/Delete-Style.Tests.ps1`: a new Describe `'deleting a style re-applies the tuned style in use that showed its background'`, after Task 3's

**Interfaces:**
- Consumes: plan field `BackgroundChildren` (Task 3).
- Produces: plan fields `ReapplyChild` (`[string]` or `$null`), `ReapplyTarget` (`[string]`), `ReapplyKeepPrompt` (`[bool]`).

**Decisions** (spec, Decisions 1; copied exactly):
- "In use" is `Get-CurrentStyleName`, read once before the move. Replace the `WasActive` line with one `$current` read that sets `WasActive` (`$current -eq $Name`) as before and feeds `ReapplyChild`.
- `ReapplyChild` = `$current` when it is the `Name` of a `BackgroundChildren` row and `Get-TerminalKind` is `'WindowsTerminal'` or `'WezTerm'`. On Windows Terminal, additionally only when `Get-StyleDeleteHolder -Target $Target -StyleName <child> -ThemeScheme (Get-ThemeSchemeName -StyleDir (Get-StyleDir -StyleName <child>))` answers `'entry'` or `'defaults'`.
- `ReapplyTarget` = `'defaults'` when that holder answer is `'defaults'`, else `$Target`.
- `ReapplyKeepPrompt` = `-not [System.IO.File]::Exists($script:TStylesCurrent)`.
- Screen line, Yellow, after the background lines, only when `ReapplyChild` is set: `  - RE-APPLY '<child>' now, because it is the style in use and its background changes`; when `$Plan.PerTab`, `  - UPDATE WezTerm's tab module now, because '<child>' is this tab's style and its background changes`.
- After the move, after the existing branches, when `ReapplyChild` is set:
  - not `PerTab`: `Apply-StyleDirect -StyleName $plan.ReapplyChild -Target $plan.ReapplyTarget -KeepPrompt:$plan.ReapplyKeepPrompt`
  - `PerTab`: `$rec = Get-CurrentStyleRecord`, read here; `Write-WezTermTabModule -DefaultStyle <$rec.name, or $null with no record>`. On `'failed'`, two Yellow lines: `  Could not update WezTerm's module: <Get-WezTermModulePath>` and `  Tabs wearing '<child>' show no background until it is writable.`

- [ ] **Step 1: Write the failing tests**

Fixture: `script:Initialize-ActiveStyleFixture -ProfileScheme 'mine-dark' -Schemes @('mine-dark')`, then give `mine` a `background.png`, create `mine-dark` (`New-Style`, `tune.json` `{"base":"mine"}`, `profile.ps1` `# dark prompt`), and write `# dark prompt` to `$script:TStylesCurrent`, so the style in use is `mine-dark`. Mocks: `Get-TerminalKind { 'WindowsTerminal' }`, `Find-WTSettingsPath { $script:fakeSettings }`, `Get-CurrentWTProfileName { 'PS' }`, `Show-UpdateNoticeIfAvailable {}`, `Reset-StyleDirect {}`, `Write-WezTermTabModule { 'written' }`, `Apply-StyleDirect { $script:mineStillThere = Test-Path -LiteralPath $script:mineDir }`. `AfterEach { script:Restore-ActiveStyleFixture }`.

```powershell
It 'applies the style in use again, after the move, to the profile that wears it' {
    $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
    $plan.ReapplyChild  | Should -Be 'mine-dark'
    $plan.ReapplyTarget | Should -Be 'PS'
    $out = Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-String -Width 500
    $out | Should -Match "RE-APPLY 'mine-dark' now, because it is the style in use and its background changes"
    Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter {
        $StyleName -eq 'mine-dark' -and $Target -eq 'PS' -and -not $KeepPrompt }
    $script:mineStillThere | Should -BeFalse -Because 'the re-apply comes after the move lands'
}

It 'applies it to profiles.defaults when that is where it sits' {
    # settings.json: profiles.defaults colorScheme 'mine-dark', PS has none
    (Get-StyleDeletePlan -Name 'mine' -Target 'PS').ReapplyTarget | Should -Be 'defaults'
}

It 'applies nothing, and says nothing, when no profile wears it' {
    # settings.json: no profile and no defaults carry 'mine-dark'
    $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
    $plan.ReapplyChild | Should -BeNullOrEmpty
    $out = Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-String -Width 500
    $out | Should -Not -Match 'RE-APPLY'
    $out | Should -Match "'mine-dark' loses the background"
    Should -Invoke Apply-StyleDirect -Times 0 -Exactly
}

It 'applies again without a prompt when none was loaded' {
    # remove current-style.ps1; script:Set-OlderRecord 'mine-dark' makes it the style in use
    (Get-StyleDeletePlan -Name 'mine' -Target 'PS').ReapplyKeepPrompt | Should -BeTrue
    Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
    Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $KeepPrompt }
}

It 'applies nothing when the move fails' {
    Mock Move-StyleDirectoryToTrash { throw 'locked' }
    Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
    Should -Invoke Apply-StyleDirect -Times 0 -Exactly
}

It 'applies nothing when the style in use shows no image from this folder' {
    # mine-dark gets its own background.png, so it shows nothing from mine's folder
    (Get-StyleDeletePlan -Name 'mine' -Target 'PS').ReapplyChild | Should -BeNullOrEmpty
}

It 'applies nothing on a terminal whose settings do not name the image' {
    Mock Get-TerminalKind { 'Kitty' }
    (Get-StyleDeletePlan -Name 'mine').ReapplyChild | Should -BeNullOrEmpty
}

It 'applies it again in WezTerm outside per-tab mode' {
    Mock Get-TerminalKind { 'WezTerm' }; Mock Test-WezTermPerTab { $false }
    Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-Null
    Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $StyleName -eq 'mine-dark' }
    Should -Invoke Write-WezTermTabModule -Times 0 -Exactly
}

It 'rewrites the tab module with the new-tab default unchanged' {
    Mock Get-TerminalKind { 'WezTerm' }; Mock Test-WezTermPerTab { $true }
    Mock Get-WezTermTabRecord { 'mine-dark' }
    # record names eva: script:Set-OlderRecord 'eva' 'WezTerm'
    $out = Invoke-TerminalStyleDelete -Name 'mine' -Yes 6>&1 | Out-String -Width 500
    $out | Should -Match "UPDATE WezTerm's tab module now, because 'mine-dark' is this tab's style and its background changes"
    Should -Invoke Write-WezTermTabModule -Times 1 -Exactly -ParameterFilter { $DefaultStyle -eq 'eva' }
    Should -Invoke Apply-StyleDirect -Times 0 -Exactly
}

It 'says so when the tab module cannot be written' {
    # as above, with Mock Write-WezTermTabModule { 'failed' } and Get-WezTermModulePath under $TestDrive
    $out | Should -Match "Could not update WezTerm's module: "
    $out | Should -Match "Tabs wearing 'mine-dark' show no background until it is writable\."
}
```

Help, in the same Describe:

```powershell
It 'tstyles help delete says the style in use is applied again' {
    $detail = (Get-TerminalStyleHelpData | Where-Object Name -eq 'delete').Detail -join ' '
    $detail | Should -Match 'When the style in use was tuned from this one and its\s+background changes, it is applied again\.'
}
```

- [ ] **Step 2: Run them and see them fail**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Delete-Style.Tests.ps1`
Expected: the tests asserting a re-apply, a module rewrite or a line fail; the "applies nothing" tests may pass on main (controls). Confirm at least the first, "applies again without a prompt", the two WezTerm ones and the help one fail.

- [ ] **Step 3: Implement** per Decisions above. Add the three fields to the plan object with defaults `$null`, `$Target`, `$false`. Comment the after-move step: why after the existing branches, why the module and not `Apply-StyleDirect` in per-tab mode. Help: after "shows from this one." (Task 3), add

```
"When the style in use was tuned from this one and its background",
"changes, it is applied again.",
```

- [ ] **Step 4: Run the file and see it pass**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Delete-Style.Tests.ps1`
Expected: `Failed: 0`, `exit=0`.

- [ ] **Step 5: Run the full suite**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh .`
Expected: `Failed: 0`, `exit=0` (Splat-Variables-Defined and the help-width tests included).

- [ ] **Step 6: CHANGELOG**: append to Task 3's entry, after its last sentence:

```markdown
 When the style in use is one of them, the delete applies it again once the move has landed, so Windows Terminal and WezTerm stop naming an image that is now in the trash: on Windows Terminal only where a profile or `profiles.defaults` wears it, and without a prompt when it was applied without one. In WezTerm's per-tab mode it rewrites the tab module instead, leaving the style new tabs open in as it was.
```

- [ ] **Step 7: Commit**

```bash
git add lib/deletestyle.ps1 lib/help.ps1 tests/Delete-Style.Tests.ps1 CHANGELOG.md
git commit -m "Apply the style in use again when a delete changes its background"
```
