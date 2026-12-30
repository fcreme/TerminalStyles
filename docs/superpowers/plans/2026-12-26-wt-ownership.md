# Windows Terminal: reset and apply keep what is the user's (audit batch 2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make apply, reset, Esc and Enter change only what TerminalStyles wrote in Windows Terminal's settings.json, and say exactly what they changed.

**Architecture:** Seven tasks, in the spec's order T0 to T6. Task 1 resolves a typed style name to the folder's spelling at every entry point, through one helper beside `Get-ListedStyleName`. Task 2 adds one ordinal scheme-name helper set in lib/wtsettings.ps1 (`Test-WTSchemeNameEqual`, `Get-WTSchemesWithout`, `Get-WTSchemeWearer`) and moves every ownership check and scheme lookup onto it. Tasks 3 and 4 make the preview undo keep a scheme a profile wears, and find its target by guid, with Enter's commit moved into lib/picker.ps1 where tests can drive it. Tasks 5 to 7 route every background decision through one reader of the image a profile shows (`Get-WTShownBackground`) and one report the caller hands the merge, so apply, the picker and reset say what they did to an image without a marker in the user's file.

**Tech Stack:** PowerShell 7 and Windows PowerShell 5.1, Pester 5/6.

**Spec:** `docs/superpowers/specs/2026-12-26-wt-ownership-design.md`

## Global Constraints

- Test runner: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" <test files>`, each path its own argument. Its last line is `exit=N log=PATH`; `exit=0` is a pass. On a failing run N is the number of failed tests (the runner sets Pester's `Run.Exit`), so a step's "Expected: `exit=1`" means a non-zero N with the failures it lists. Where a step quotes a mismatch of two strings as "Expected exactly 'X', but got 'Y'.", Pester prints "Expected strings to be the same, but they were different." with an `Expected: 'X'` line and a `But was:  'Y'` line below it (two spaces after `But was:`, so the quotes line up), and length and index lines in between. A step that quotes such a failure on one line, as "Expected: 'X' But was: 'Y'", gives only its two values; against `$null` it prints "Expected exactly 'X', but got $null." Read failures with `sed 's/\x1b\[[0-9;]*m//g' <log> | grep -E '^\s*\[-\]|Tests Passed'`. The whole suite is `run-pester.sh "$PWD" tests`; it is green at 81dc10d.
- A test whose settings fixture holds JSONC comments also runs under `/Users/cremerius/TerminalStyles/.claude/tools/run-pester-ps51json.sh "$PWD" <files>`, which makes `ConvertFrom-Json` reject comments as Windows PowerShell 5.1 does.
- Line numbers are at 81dc10d. The spec's, from 2273793, still hold: only tests/FilePreview-CommitBackup.Tests.ps1 changed between the two. Each task moves lines that later tasks cite, so find a cited line by its text or its function, not by its number.
- From the spec's Constraints, verbatim:
  - **Engines.** Windows PowerShell 5.1 and pwsh 7.
    - BOM-less `.ps1` files stay ASCII: write `--` in strings, never a dash character.
    - No ternary, no `??`, no `?.`.
    - Settings text goes through `ConvertFrom-JsoncText`, because 5.1's `ConvertFrom-Json` rejects comments.
    - An ordinal table is `[hashtable]::new([StringComparer]::Ordinal)`, or a `Dictionary[string,object]` built with `StringComparer::Ordinal` (precedent: jsonctext.ps1:454-458).
  - **CI.** Green on all four legs: pwsh 7, Windows PowerShell 5.1, macos-latest and ubuntu-latest.
  - **Test sandboxing, as CLAUDE.md requires.**
    - `$script:TStylesDataRoot` and `$script:TStylesCurrent` sit under `$TestDrive`.
    - `Find-WTSettingsPath` is mocked to a file under `$TestDrive`.
    - `Confirm-Action` is mocked to refuse.
    - The background is either mocked (`Get-StyleBundledBackground`) or built under `$TestDrive`.
  - **Test pitfalls.**
    - No `-Skip:` that reads a flag set in `BeforeAll`.
    - Exact text is checked with `-ceq` or `BeExactly`, never with `-match`.
    - Project lists with `ForEach-Object`.
    - Assert that every mock was invoked.
    - When a sentence is reworded, every test that matches its old words moves to the new ones. A `Should -Not -Match` on words that no longer exist passes while measuring nothing.
  - **Name comparison.** Scheme names compare ordinally, through one helper. `-ceq` and `-ccontains` are culture-aware, not ordinal: they ignore a soft hyphen, and they treat precomposed and decomposed accents as equal. Test strings for these cases are built from `[char]` codes, so the test files stay ASCII.
  - **One rule in one place.**
    - `Test-ManagedBackgroundPath` (wtsettings.ps1:157) stays the only proof that an image is tstyles'. The one stated exception is reset's `tstyles create` clause (T6): a creator preview leaves the user's own picture on a profile, and reset is the documented way to clear it (applystyle.ps1:1759-1762).
    - `Test-TerminalStylesSchemeName` (applystyle.ps1:1738-1773) stays the only proof that a scheme is tstyles'.
  - **Messages are claims.** Every user-facing message changes in the commit that changes the behaviour. The CHANGELOG entry (under [Unreleased], Fixed) names the mechanism and the consequence.
- Commits carry no Co-Authored-By trailer and no other attribution (the user's standing rule).
- Each commit message has batch 1's form (`git log b9c337f..2273793 --no-merges`): the subject in the task's Step 8, a blank line, a body wrapped at 72 columns that names the mechanism and the user-visible consequence (the task's CHANGELOG entry, shortened), and a last line naming the audit findings. Those are: Task 2 `Audit s03-1.`, Tasks 3 and 4 `Audit s04-8.`, Task 5 `Audit s04-3, gap1-3-6.`, Task 6 `Audit s04-10.` and Task 7 `Audit s03-2.` Task 1 fixes no finding of its own; its body says it is the spec's decision 3, which Task 2's exact rule needs. Commit with `git commit -F <message file>` instead of Step 8's `-m`.

## Review Focus

1. `tstyles tune` with no name, on a record an older version wrote in another case (`MINE` for the folder `Mine`): the tuner opens `Mine` (Task 1, 'opens Mine when the record names it MINE'), and Overwrite saves under `Mine` as both the scheme's name and the colorScheme. No test runs that save, which sits past the console guards (tune.ps1:1112, :1131); Task 1's AST It 'reassigns $StyleName after the recorded-name default and before Get-StyleDir' pins it through the save name at tune.ps1:1612 and :1615.
2. An image the user gave with `-BackgroundImage` from outside tstyles' folders, then `tstyles reset`: the image and its opacity and stretch mode stay, and reset says so. The same kind of path under the data root's cache counts as tstyles' and goes (Task 7, the two `-BackgroundImage` Its).
3. `tstyles tune` on a style another profile also wears, with settings.json changed before Esc: the scheme the scratch preview wrote over goes back to its own palette. The wearer check covers only a scheme the preview added (Task 3; this test passes today and must still pass).
4. A hand-made style whose scheme.json has no `name`: the apply writes neither the theme's keys nor a scheme without a name, and its note says to give both the folder's name (Task 2, the apply-level It).
5. Esc after the profile was renamed while the picker was open, through `Restore-FilePreview -End`: the preview comes off the renamed profile, found by its guid (Task 4, the end-to-end It).

---

### Task 1 (T0): Typed style names resolve to the folder's spelling

This task implements the spec's "### T0", Goal 6 and decision 3. It lands before Task 2 (T1). Once scheme names compare exactly, a typed `MINE` stops matching the folder `Mine` wherever it is carried. T1's colorScheme reason also names the folder through `-StyleName`, "which T0 makes" it (spec :237). Two anti-goals apply here: no second name comparison (the rule stays in `Get-ListedStyleName`), and no message that is false afterwards. Printed names follow the folder (`tstyles delete MINE` ends "Deleted Mine."), because decision 3 resolves every typed name on entry and keeps it as typed only when no style is listed under it. The other binding constraints are the four CI legs (no test may rely on the file system ignoring case), the sandboxing rules, `-ceq`/`BeExactly`, `ForEach-Object` projection, every mock asserted with `-Times N -Exactly`, and ASCII `.ps1` files.

**Files:**
- Modify: `tstyles.ps1`. Add `Resolve-TypedStyleName` after `Get-ListedStyleName` (:992-1025). That function's body stays as it is; only its caller sentence (:1007-1008) changes, to name the new callers. The dispatcher's match (:1336) stays: it needs `$null` for "no such style", and Delete-Style.Tests.ps1:303 and :310 find it by its text.
- Modify: `lib/deletestyle.ps1`. `Get-StyleDeletePlan` resolves `$Name` before the plan object is built (:432-434). It also resolves the recorded `$current` at :485, before :532-545 turn it into `ReapplyChild`. The refusals in `Invoke-TerminalStyleDelete` (:1152, :1157, :1166, :1168, :1173, :1176) print `$plan.Name`.
- Modify: `apply.ps1`. Resolve after the `Read-Choice` block (:120-122) and before the lookup at :123, which then matches the resolved name exactly.
- Modify: `lib/tune.ps1`. Resolve between :1075 and :1076: after the recorded-name default, before `Get-StyleDir`. Resolve the Save As `$candidate` between :1631 and :1632: after `Test-StyleNameValid` (:1628), before `Get-TuneSavePlan` (:1636).
- Modify: `lib/submit.ps1`. `Invoke-TerminalStyleSubmit` resolves between the usage guard (:518-521) and `Get-StyleDir` (:522).
- Modify: `lib/applystyle.ps1`. The per-tab name in `Publish-StyleWezTermConfig` (:997-1000) comes from `Resolve-TypedStyleName`, and the comment at :993-996 is rewritten.
- Modify: `CHANGELOG.md`. One entry under [Unreleased] / Fixed, after the entry at :22.
- Create: `tests/Resolve-TypedStyleName.Tests.ps1`
- Test:
  - `tests/Apply-PromptStep.Tests.ps1`: a Describe after :323.
  - `tests/Delete-Style.Tests.ps1`: a Describe after :217, and an It after :1833.
  - `tests/Style-Submit.Tests.ps1`: three Its after :362.
  - `tests/Invoke-TerminalStyleTune.Tests.ps1`: one Describe after :63, another after :324.
  - `tests/WezTerm-PerTab.Tests.ps1:872-873`: comment only.

**Interfaces:**
- Consumes: `Get-ListedStyleName -Name <string> [-Listed <string[]>]` (tstyles.ps1:992-1025, unchanged). It returns the listed spelling: an exact match first, else the first match ignoring case, and `$null` when nothing matches.
- Produces: `Resolve-TypedStyleName -Name <string> -> [string]`, in tstyles.ps1 beside `Get-ListedStyleName`. It returns the listed spelling, or `-Name` as typed when no style is listed under it (`''` comes back as `''`). Its callers:
  - `Get-StyleDeletePlan`: the name, and the recorded `$current` before it becomes `ReapplyChild`
  - apply.ps1
  - the tuner: Overwrite, through `$StyleName`, and the Save As candidate
  - `Invoke-TerminalStyleSubmit`
  - the per-tab name in `Publish-StyleWezTermConfig`

- [ ] **Step 1: Write the failing tests**

Each test names a user style in one spelling and asks for it in another, and every assertion is placed where macOS and ubuntu give the same answer, with one exception: apply.ps1's It for two folders that differ only in case asks for one of them by its exact spelling, and runs only on Linux, whose file system can hold both. The two answers that only a case-insensitive file system gives are mocked: `Get-CurrentStyleName` returning a record as written.

`tests/Resolve-TypedStyleName.Tests.ps1` (new). Use the header of tests/Invoke-TerminalStyleTune.Tests.ps1:4-13, then one `Describe 'Resolve-TypedStyleName'` around `InModuleScope TerminalStyles`:

```powershell
It 'answers with the listed spelling for a name typed in another case' {
    Mock Get-AvailableStyles { @([pscustomobject]@{ Name = 'Mine' }, [pscustomobject]@{ Name = 'eva' }) }
    Resolve-TypedStyleName -Name 'MINE' | Should -BeExactly 'Mine'
    Should -Invoke Get-AvailableStyles -Times 1 -Exactly
}
It 'keeps a name no style is listed under as typed, and an empty one empty' {
    Mock Get-AvailableStyles { @([pscustomobject]@{ Name = 'Mine' }) }
    Resolve-TypedStyleName -Name 'Other' | Should -BeExactly 'Other'
    Resolve-TypedStyleName -Name '' | Should -BeExactly ''
    Should -Invoke Get-AvailableStyles -Times 1 -Exactly -Because 'an empty name is answered without listing'
}
It 'takes the exact spelling when two listed names differ only in case' {
    Mock Get-AvailableStyles { @([pscustomobject]@{ Name = 'Mine' }, [pscustomobject]@{ Name = 'mine' }) }
    Resolve-TypedStyleName -Name 'mine' | Should -BeExactly 'mine'
    Resolve-TypedStyleName -Name 'Mine' | Should -BeExactly 'Mine'
    Should -Invoke Get-AvailableStyles -Times 2 -Exactly
}
```

`tests/Apply-PromptStep.Tests.ps1`: add a Describe after :323. `$script:runApply` (:73-157) runs apply.ps1 in a child engine with HOME, ZDOTDIR, LOCALAPPDATA and XDG_* under `$TestDrive`, and with a settings.json there. The seed follows :306-312.

```powershell
Describe 'apply.ps1 takes a style under the name it is listed by' {
    It 'records MINE as Mine, and prints Mine' {
        $seed = {
            param($DataRoot)
            $d = Join-Path (Join-Path $DataRoot 'styles') 'Mine'
            [void][System.IO.Directory]::CreateDirectory($d)
            [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{"name":"Mine","background":"#101010","foreground":"#f0f0f0"}', $script:utf8)
            [System.IO.File]::WriteAllText((Join-Path $d 'theme.json'), '{"colorScheme":"Mine"}', $script:utf8)
        }
        $r = & $script:runApply -Case 'typed-name' -ApplyArgs @{ Style = 'MINE'; Target = 'PowerShell' } `
                -ProfileText $script:handProfile -Seed $seed

        $r.Code | Should -Be 0 -Because "the run must have reached its end: $($r.Out)"
        $record = [System.IO.File]::ReadAllText((Join-Path $r.DataRoot 'current-style.json'), $script:utf8) | ConvertFrom-Json
        $record.name | Should -BeExactly 'Mine'
        & $script:schemeOf $r 'PowerShell' | Should -BeExactly 'Mine'
        $lines = @($r.Out -split '\r?\n' | ForEach-Object { ($_ -replace "$([char]27)\[[0-9;]*m", '').TrimEnd() })
        $lines -ccontains 'Style: Mine' | Should -BeTrue -Because $r.Out
    }

    # Only a case-sensitive file system holds both folders. $IsLinux is known at discovery,
    # and is $null on Windows PowerShell 5.1, which skips the It there too. It catches a
    # reverted -eq at apply.ps1:123 when the listing puts 'Mine' before 'MINE'.
    It 'applies the folder spelled exactly as typed when two differ only in case' -Skip:(-not $IsLinux) {
        $seed = {
            param($DataRoot)
            foreach ($pair in @(@('Mine', '#101010'), @('MINE', '#202020'))) {
                $d = Join-Path (Join-Path $DataRoot 'styles') $pair[0]
                [void][System.IO.Directory]::CreateDirectory($d)
                [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), ('{"name":"' + $pair[0] + '","background":"' + $pair[1] + '","foreground":"#f0f0f0"}'), $script:utf8)
                [System.IO.File]::WriteAllText((Join-Path $d 'theme.json'), ('{"colorScheme":"' + $pair[0] + '"}'), $script:utf8)
            }
        }
        $r = & $script:runApply -Case 'two-spellings' -ApplyArgs @{ Style = 'MINE'; Target = 'PowerShell' } `
                -ProfileText $script:handProfile -Seed $seed

        $r.Code | Should -Be 0 -Because "the run must have reached its end: $($r.Out)"
        $record = [System.IO.File]::ReadAllText((Join-Path $r.DataRoot 'current-style.json'), $script:utf8) | ConvertFrom-Json
        $record.name | Should -BeExactly 'MINE'
        & $script:schemeOf $r 'PowerShell' | Should -BeExactly 'MINE'
        (@($r.Settings.schemes | Where-Object { [string]$_.name -ceq 'MINE' } | ForEach-Object { [string]$_.background }) -join ',') | Should -BeExactly '#202020'
    }
}
```

`tests/Delete-Style.Tests.ps1`: add `Describe 'delete takes a style under the name it is listed by'` after :217.
- BeforeEach and AfterEach are those of :116-129: the bootstrap layout under a fresh `$TestDrive` folder, with the manifest `styles/eva`.
- Add `$script:TStylesCurrent = Join-Path $script:root 'current-style.ps1'`, saved and restored with the other two roots.
- In that BeforeEach, `script:New-Style $script:root 'Mine' -Tuned` takes the place of :123's `script:New-Style $script:root 'mine' -Tuned`, so the root holds `eva` and `Mine` and nothing else (the helper is at :39-45). Kept beside `mine`, `Mine` lands in the folder `mine` where the file system ignores case, so after Step 3 `$plan.Name` comes back `mine`; on ubuntu it depends on which of the two is listed first.

```powershell
It 'plans MINE as the style Mine' {
    $plan = Get-StyleDeletePlan -Name 'MINE'
    $plan.Ok | Should -BeTrue
    $plan.Name | Should -BeExactly 'Mine'
    [System.IO.Path]::GetFileName($plan.Dir) | Should -BeExactly 'Mine'
    [System.IO.Path]::GetFileName($plan.TrashPath) | Should -BeLikeExactly 'Mine-*'
    $plan.Consequence | Should -BeExactly "moves 'Mine' aside; nothing else provides that name"
    $lines = @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" })
    @($lines | Where-Object { $_ -ceq "This will delete your style 'Mine':" }).Count | Should -Be 1
}
It 'refuses EVA under the name eva' {
    Mock Confirm-Action { $false }
    $lines = @(Invoke-TerminalStyleDelete -Name 'EVA' 6>&1 | ForEach-Object { "$_" })
    @($lines | Where-Object { $_ -ceq "'eva' is a bundled style -- it came with TerminalStyles, so there is nothing of yours to delete." }).Count |
        Should -Be 1
    Should -Invoke Confirm-Action -Times 0 -Exactly
}
```

In the same file, in `Describe 'deleting a style re-applies the tuned style in use that showed its background'`, add an It after the one at :1824-1833. That Describe's BeforeEach (:1803-1817) builds `mine`, and `mine-dark` tuned from it and in use, and mocks the apply.

```powershell
It 'resolves the recorded name of the style in use before it re-applies it' {
    # Where the file system ignores case, Get-CurrentStyleName answers a
    # record a pre-fix apply.ps1 wrote as MINE-DARK with that name. Mocked,
    # so every leg asks the same question.
    Mock Get-CurrentStyleName { 'MINE-DARK' }
    $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
    $plan.ReapplyChild | Should -BeExactly 'mine-dark'
    $lines = @(Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | ForEach-Object { "$_" })
    @($lines | Where-Object { $_ -ceq "  - RE-APPLY 'mine-dark' now, because it is the style in use and its background changes" }).Count |
        Should -Be 1
    Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $StyleName -ceq 'mine-dark' -and $Target -ceq 'PS' }
    Should -Invoke Get-CurrentStyleName -Times 2 -Exactly
}
```

`tests/Style-Submit.Tests.ps1`: add three Its in `Context 'Invoke-TerminalStyleSubmit'`, after :362. The fixtures they rely on:
- The Context's BeforeEach (:299-305) collects Write-Host lines in `$script:out`, catches the URL in `$script:opened`, and mocks `Get-StyleOrigin` to `'yours'`.
- The Describe's BeforeEach (:54-58) gives each It its own data root.
- `New-TestCreatedStyle` (:37-52) saves a style the way `tstyles create` does.

```powershell
It 'takes MINE as the style Mine: no name problem, and Mine.zip' {
    New-TestCreatedStyle -Name 'Mine' | Out-Null
    $answers = [System.Collections.Generic.Queue[string]]::new([string[]]@('', 'y'))
    Invoke-TerminalStyleSubmit -Name 'MINE' -ReadLine { param($p) $answers.Dequeue() } -OpenUrl $script:open
    @($script:out | Where-Object { $_ -clike '*cannot be submitted yet*' }).Count | Should -Be 0 -Because ($script:out -join "`n")
    $zip = Join-Path (Join-Path $script:TStylesDataRoot 'submissions') 'Mine.zip'
    @($script:out | Where-Object { $_ -ceq "  Packed 'Mine' into $zip" }).Count | Should -Be 1
    (@([System.IO.Directory]::GetFiles((Join-Path $script:TStylesDataRoot 'submissions')) |
        ForEach-Object { [System.IO.Path]::GetFileName($_) }) -join ',') | Should -BeExactly 'Mine.zip'
    $script:opened.Count | Should -Be 1
    $script:opened[0] | Should -BeLikeExactly '*&style-name=Mine&*'
    Should -Invoke Get-StyleOrigin -Times 1 -Exactly -ParameterFilter { $Name -ceq 'Mine' }
}
It 'lints MINE under the name Mine' {
    New-TestCreatedStyle -Name 'Mine' | Out-Null
    Mock Get-StyleSubmissionProblems { @('held') }
    Invoke-TerminalStyleSubmit -Name 'MINE' -ReadLine { throw 'asked' } -OpenUrl $script:open
    Should -Invoke Get-StyleSubmissionProblems -Times 1 -Exactly -ParameterFilter { $Name -ceq 'Mine' }
    @($script:out | Where-Object { $_ -ceq "  'Mine' cannot be submitted yet:" }).Count | Should -Be 1
    $script:opened.Count | Should -Be 0
}
It 'names Mine when it refuses MINE as <Origin>' -ForEach @(
    @{ Origin = 'bundled'; Line = "  'Mine' is already in the catalogue. Nothing was submitted." }
    @{ Origin = 'shadow';  Line = "  Your 'Mine' uses a bundled style's name, and the catalogue needs a name of its own. Make it again under a new name with: tstyles create" }
) {
    New-TestCreatedStyle -Name 'Mine' | Out-Null
    $script:origin = $Origin
    Mock Get-StyleOrigin { $script:origin }
    Invoke-TerminalStyleSubmit -Name 'MINE' -ReadLine { throw 'asked' } -OpenUrl $script:open
    @($script:out | Where-Object { $_ -ceq $Line }).Count | Should -Be 1
    Should -Invoke Get-StyleOrigin -Times 1 -Exactly -ParameterFilter { $Name -ceq 'Mine' }
    $script:opened.Count | Should -Be 0
}
```

`tests/Invoke-TerminalStyleTune.Tests.ps1`: add a Describe after :63. It drives the tuner as far as the missing settings.json, before its console guards, as :41-61 does.
- BeforeEach saves the three roots, points them under a fresh `$TestDrive` folder and restores them in AfterEach, as :73-85 does.
- It writes `styles/Mine/scheme.json` as `{"name":"Mine"}` under the data root.
- `Test-UpdateAvailable` is not mocked: it runs at :1143, after the return at :1094.

```powershell
Describe 'Invoke-TerminalStyleTune on a name typed in another case' {
    InModuleScope TerminalStyles {
        BeforeEach {
            # the three roots, as :73-85, then:
            $mine = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'Mine'
            [void][System.IO.Directory]::CreateDirectory($mine)
            [System.IO.File]::WriteAllText((Join-Path $mine 'scheme.json'), '{"name":"Mine"}', [System.Text.UTF8Encoding]::new($false))
            Mock Get-TerminalKind { 'WindowsTerminal' }
            Mock Get-StyleUnreadableFile { $null }
            Mock Find-WTSettingsPath { $null }
            Mock Write-Error { }
        }
        It 'opens Mine for tstyles tune MINE' {
            Invoke-TerminalStyleTune -StyleName 'MINE'
            Should -Invoke Get-StyleUnreadableFile -Times 1 -Exactly -ParameterFilter {
                [System.IO.Path]::GetFileName($StyleDir) -ceq 'Mine' }
            Should -Invoke Get-TerminalKind -Times 1 -Exactly
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            Should -Invoke Write-Error -Times 0 -Exactly
        }
        It 'opens Mine when the record names it MINE' {
            Mock Get-CurrentStyleName { 'MINE' }
            Invoke-TerminalStyleTune
            Should -Invoke Get-CurrentStyleName -Times 1 -Exactly
            Should -Invoke Get-StyleUnreadableFile -Times 1 -Exactly -ParameterFilter {
                [System.IO.Path]::GetFileName($StyleDir) -ceq 'Mine' }
            Should -Invoke Get-TerminalKind -Times 1 -Exactly
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            Should -Invoke Write-Error -Times 0 -Exactly
        }
    }
}
```

Add a second Describe after :324 that walks the AST the way :287-324 does. These tests pin what CI cannot run: that `$StyleName` itself is reassigned, which Overwrite reads, and where the Save As candidate is resolved.

```powershell
Describe 'the tuner carries the listed spelling into Overwrite and Save As' {
    # Both saves sit past the console guards, where CI cannot go. $StyleName is
    # reassigned before the folder lookup, so Overwrite (:1612, :1615) saves
    # under it; the Save As candidate is resolved after the name rule and
    # before the plan.
    BeforeAll {
        $script:tuneAst = InModuleScope TerminalStyles { (Get-Command Invoke-TerminalStyleTune).ScriptBlock.Ast }
        $script:tuneCalls = @($script:tuneAst.FindAll({ param($n)
            $n -is [System.Management.Automation.Language.CommandAst] }, $true))
        function script:Get-TuneCall([string]$Command) {
            @($script:tuneCalls | Where-Object { $_.GetCommandName() -ceq $Command })
        }
        function script:Get-AssignedTo($Call) {
            $a = $Call.Parent.Parent
            if ($a -is [System.Management.Automation.Language.AssignmentStatementAst]) { $a.Left.Extent.Text } else { '' }
        }
        function script:Get-Enclosing($Node, [type]$Type) {
            $p = $Node.Parent
            while ($p -and $p -isnot $Type) { $p = $p.Parent }
            $p
        }
    }
    It 'resolves twice: into $StyleName, then into $candidate' {
        (@(script:Get-TuneCall 'Resolve-TypedStyleName' | ForEach-Object { script:Get-AssignedTo $_ }) -join ',') |
            Should -BeExactly '$StyleName,$candidate'
    }
    It 'reassigns $StyleName after the recorded-name default and before Get-StyleDir' {
        $resolve  = @(script:Get-TuneCall 'Resolve-TypedStyleName')[0]
        $recorded = @(script:Get-TuneCall 'Get-CurrentStyleName')
        $lookup   = @(script:Get-TuneCall 'Get-StyleDir')
        $recorded.Count | Should -Be 1
        $lookup.Count   | Should -Be 1
        $default = script:Get-Enclosing $recorded[0] ([System.Management.Automation.Language.IfStatementAst])
        $default | Should -Not -BeNullOrEmpty
        $resolve.Extent.StartOffset | Should -BeGreaterThan $default.Extent.EndOffset -Because 'a typed name is resolved too'
        $resolve.Extent.EndOffset   | Should -BeLessThan $lookup[0].Extent.StartOffset
    }
    It 'resolves the Save As candidate after the name rule and before the plan, in the loop that asks' {
        $resolve = @(script:Get-TuneCall 'Resolve-TypedStyleName')[1]
        $rule    = @(script:Get-TuneCall 'Test-StyleNameValid')
        $plan    = @(script:Get-TuneCall 'Get-TuneSavePlan')
        $rule.Count | Should -Be 1
        $plan.Count | Should -Be 1
        $resolve.Extent.StartOffset | Should -BeGreaterThan $rule[0].Extent.EndOffset
        $resolve.Extent.EndOffset   | Should -BeLessThan $plan[0].Extent.StartOffset
        $loop = script:Get-Enclosing $plan[0] ([System.Management.Automation.Language.WhileStatementAst])
        $loop | Should -Not -BeNullOrEmpty
        [object]::ReferenceEquals((script:Get-Enclosing $resolve ([System.Management.Automation.Language.WhileStatementAst])), $loop) |
            Should -BeTrue
    }
}
```

- [ ] **Step 2: Run them and watch them fail**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Resolve-TypedStyleName.Tests.ps1 tests/Apply-PromptStep.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Style-Submit.Tests.ps1 tests/Invoke-TerminalStyleTune.Tests.ps1 2>&1 | tail -3`. Read the failures with `sed 's/\x1b\[[0-9;]*m//g' <log> | grep -E '^\s*\[-\]|Tests Passed'`.

Expected: `exit=16`, one per new It. The new Its fail as follows on macOS; ubuntu differs where noted, and the existing Its pass. The It for two folders that differ only in case is skipped off Linux; CI's ubuntu leg runs it.
- Resolve-TypedStyleName.Tests.ps1: all three Its fail with "The term 'Resolve-TypedStyleName' is not recognized".
- Apply: `$record.name` fails with "Expected exactly 'Mine', but got 'MINE'." This happens on every leg, because apply.ps1's lookup ignores case. The `schemeOf` line already passes.
- 'plans MINE as the style Mine': `$plan.Name` fails with "Expected exactly 'Mine', but got 'MINE'." On ubuntu, `$plan.Ok` fails instead (Reason `notfound`).
- 'refuses EVA under the name eva': the count is 0, because the line names `EVA`. On ubuntu it prints "Unknown style: 'EVA'".
- The re-apply It: "Expected exactly 'mine-dark', but got 'MINE-DARK'." On ubuntu, a parameter-binding error from `Get-ThemeSchemeName` at lib/deletestyle.ps1:536, because `Get-StyleDir` finds no `MINE-DARK`.
- Submit It 1: count 1, expected 0. The lint prints "  'MINE' cannot be submitted yet:" because it holds scheme.json's name and the colorScheme to `MINE`. On ubuntu the Packed line is missing instead ("No style named 'MINE'").
- Submit It 2: the filtered `Should -Invoke` counts 0, because the lint got `-Name 'MINE'`.
- Submit -ForEach rows: the lines name `MINE`.
- Tuner behaviour Its: the filtered `Get-StyleUnreadableFile` invocation counts 0, because the leaf is `MINE`. On ubuntu the error is "Style 'MINE' not found.", through the Write-Error mock.
- AST Its: "Expected exactly '$StyleName,$candidate', but got ''."; the other two fail on a `$null` `$resolve`.

- [ ] **Step 3: Implement**
  - **`Resolve-TypedStyleName`** (tstyles.ps1, after :1025):
    - Signature: `[CmdletBinding()] [OutputType([string])] param([Parameter(Mandatory)][AllowEmptyString()][AllowNull()][string]$Name)`.
    - An empty name comes back as it is, without listing. Otherwise return `Get-ListedStyleName -Name $Name`, or `$Name` when that answers `$null`. No comparison of its own, and no `-Listed`.
    - Docstring: the name to carry on with for a name as typed. Callers resolve on entry, before `Get-StyleDir`, which finds `MINE` for the folder `Mine` only where the file system ignores case. It answers with the name as typed rather than `$null`, so each caller's own "not found" still answers.
    - In `Get-ListedStyleName`'s docstring, the sentence "The dispatcher, the per-tab publish and the per-tab module writer all ask here." (from the end of :1007 through :1008; the sentence before it, which ends on :1007, stays) becomes: "The dispatcher and the per-tab module writer ask here; delete, submit, the tuner, apply.ps1 and the per-tab publish ask through Resolve-TypedStyleName."
  - **Delete** (lib/deletestyle.ps1):
    - `$Name = Resolve-TypedStyleName -Name $Name` is the first statement after the param (:432). From there the plan's `Name`, `Get-StyleDir` (:449), `Get-StyleOrigin` (:455), the trash name (:572) and the consequence (:574-578) carry the listed spelling. An empty name still reaches the noname check (:447) as `''`.
    - At :485, resolve `$current` the same way when it is not empty, before `WasActive`. Then :533's membership test, :536-537 and `ReapplyChild` (:542) carry the listed spelling. Extend the comment at :479-483 to say why: a record an older apply.ps1 or tuner save wrote as `MINE`.
    - In `Invoke-TerminalStyleDelete`, the six refusal lines print `$($plan.Name)` in place of `$Name`. The words do not change.
  - **apply.ps1**:
    - Between :122 and :123, add `$Style = Resolve-TypedStyleName -Name $Style`.
    - :123 becomes `$styleDir = ($styles | Where-Object { $_.Name -ceq $Style } | Select-Object -First 1).FullName`. The match is exact because the name is now a listed spelling: the folder found is the one the name names, even where two folders differ only in case, and the matching rule stays in one place.
    - :124-126's error, :127, :254 and :295 follow.
  - **Tuner** (lib/tune.ps1):
    - Between :1075 and :1076, add `$StyleName = Resolve-TypedStyleName -Name $StyleName`. This covers a typed name and the recorded one, and feeds `Resolve-TuneSeed` (:1149), "[1] Overwrite" (:1600) and the Overwrite save name (:1612, :1615).
    - Between :1631 and :1632, add `$candidate = Resolve-TypedStyleName -Name $candidate`. A name a listed style answers to is that style, so `Get-TuneSavePlan` asks its question about the right folder. For example, a Save As to `EVA` meets the shadow question for `eva`.
    - The docstrings of `Test-SameStyleDirectory` (:86-89) and `Get-TuneSavePlan` (:279-280) describe what those functions do with the name they are given, which does not change. They stay.
  - **Submit** (lib/submit.ps1): between :521 and :522, add `$Name = Resolve-TypedStyleName -Name $Name`. The origin (:527), the refusal lines (:529, :533, :537), the lint (:541, through :55, :75 and :258), the package (:561) and the URL (:569) follow.
  - **Per-tab publish** (lib/applystyle.ps1):
    - :999-1000 become `$tabName = Resolve-TypedStyleName -Name $StyleName`, inside `if ($perTab)`.
    - The comment at :993-996 becomes: "The listed spelling for the module's default and this tab's tag: the Lua finds a look by its exact name. Every entry point resolves a typed name before it gets here (Resolve-TypedStyleName); asked again for a door that has not."
    - lib/wezterm.ps1:1793-1796 stays: it passes `-Listed`.

- [ ] **Step 4: Run them and watch them pass**

Run: the Step 2 command. Expected: `exit=0`.

- [ ] **Step 5: Messages, help, wiki and CHANGELOG**

No message, help line or wiki page changes its words. lib/help.ps1 and docs/wiki say nothing about how a typed name is matched, and delete's refusals keep their words (Step 3). Add to CHANGELOG.md, under [Unreleased] / ### Fixed, after the entry at :22:

```markdown
- **`tstyles delete`, `tstyles submit`, the tuner and `apply.ps1 -Style` take a style under the name it is listed by, as `tstyles <name>` does.** `tstyles MINE` matches the typed name to the folder's own spelling and applies `Mine` (`Get-ListedStyleName`); the other four carried the name as typed. `apply.ps1`, which finds a style by a match that ignores case, wrote `MINE` into the record that `tstyles current` and the tuner read. Where the file system ignores case, `MINE` found the folder `Mine` for the other three as well: the tuner's Overwrite, and a Save As to `MINE`, wrote `MINE` into that folder as both the scheme's name and the `colorScheme`; delete named `MINE` on its consent screen and named the trash folder after it, so `tstyles restore` brought the style back as a folder called `MINE`; and `tstyles submit MINE` told a correct `Mine` to rename both its names to `MINE`. Where the file system does not ignore case, delete, submit and the tuner said there was no style `MINE`, and a Save As to `MINE` made a second style beside `Mine`. All four now resolve the name first, by the dispatcher's rule (`Resolve-TypedStyleName`), and carry and print the listed spelling; delete resolves the recorded name of a tuned style it re-applies the same way, so one that an older `apply.ps1` or tuner save recorded as `MINE` is applied as `Mine`. A name no style is listed under is kept as typed, so what each command says about it is unchanged.
```

- [ ] **Step 6: Existing tests**

No existing assertion moves: no test passes a name in another case to these four entry points, and an unlisted name is still carried as typed. These stay green unchanged:
- Delete-Style.Tests.ps1:131-142 still gives `noname` with no binding error, because `Resolve-TypedStyleName` allows `''` and `$null`.
- Delete-Style.Tests.ps1:150-161: `nope` and the path-like names are unlisted, so `Get-StyleDir` still refuses them.
- Delete-Style.Tests.ps1:299-311 find `$styleMatch = Get-ListedStyleName`, which stays.
- Invoke-TerminalStyleTune.Tests.ps1:34-40 and :41-61: with `Get-StyleDir` mocked, the listing holds no `nope` or `x`, so the typed name goes on to the mocked lookup.
- Tune-StyleNamePaths.Tests.ps1:110-125: `../styles/eva` is unlisted and still "not found".
- Style-Submit.Tests.ps1:344-362: `eva` is listed as `eva`, and `no-such-style` is unlisted.
- WezTerm-PerTab.Tests.ps1:871-884 still pins the publisher's listed name. Only its comment at :872-873 changes, because the tuner's save and delete's re-apply now resolve first: "Every entry point resolves a typed name first; this pins the publisher for a door that does not."

- [ ] **Step 7: Run this task's tests, then the full suite**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Resolve-TypedStyleName.Tests.ps1 tests/Apply-PromptStep.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Style-Submit.Tests.ps1 tests/Invoke-TerminalStyleTune.Tests.ps1 tests/WezTerm-PerTab.Tests.ps1 tests/Tune-StyleNamePaths.Tests.ps1 tests/Splat-Variables-Defined.Tests.ps1 2>&1 | tail -3`, then `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests 2>&1 | tail -3`.

Expected: `exit=0` for both.
- No fixture here holds JSONC comments, so run-pester-ps51json.sh is not needed.
- ubuntu is the leg where `Get-StyleDir` does not find `MINE`. These tests hold there for the same reason they hold here: every assertion is on a name resolved before any `Get-StyleDir`, and the only answers a case-insensitive file system alone would give are mocked.

- [ ] **Step 8: Commit**

```bash
git add tstyles.ps1 apply.ps1 lib/deletestyle.ps1 lib/tune.ps1 lib/submit.ps1 lib/applystyle.ps1 CHANGELOG.md tests/Resolve-TypedStyleName.Tests.ps1 tests/Apply-PromptStep.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Style-Submit.Tests.ps1 tests/Invoke-TerminalStyleTune.Tests.ps1 tests/WezTerm-PerTab.Tests.ps1
git commit -m "Resolve typed style names to the folder's spelling in delete, submit, the tuner and apply.ps1"
```

### Task 2 (T1): One exact rule for scheme names

This task implements the spec's "### T1", Goal 2, decision 2, decision 6 for the helper (the guid lookup is Task 4's) and decision 8. It lands after Task 1, which makes `-StyleName` the folder's spelling, so `'<folder>'` in the note is the folder's name.

Rules in force:
- One ordinal helper. No second name comparison and no second walk over wearers (anti-goals).
- Nothing decides ownership ignoring case, and reset gains no fallback for case variants (decision 8).
- `-ceq` is culture-aware, so the soft-hyphen and accent cases are built from `[char]` codes (Constraints).
- Every changed sentence changes in this one commit, with the tests that pin it.

Left alone:
- applystyle.ps1:2104, which Task 7 rewrites.
- A user's own scheme spelled exactly like a style's name. The apply still replaces it (Non-goals, M6).

Line numbers are at 81dc10d. Task 1 changes other lines of lib/deletestyle.ps1, lib/submit.ps1, lib/applystyle.ps1, tests/Delete-Style.Tests.ps1 and tests/Style-Submit.Tests.ps1, so find each line by its text.

**Files:**
- Modify `lib/wtsettings.ps1`:
  - `Select-StyleThemeFields` (:278-335): its help (:290-292), its param (:297) and the gate (:319-331).
  - `Write-StyleSettingsNote`: `$tail` (:379-387).
  - `Get-StyleSettingsPayload`: read scheme.json's name just before :448, and pass it at :448.
  - `Get-WTProfileShape`: the list of readers in its help (:487-490).
  - The three helpers, between `Get-WTProfileShape` (ends :557) and `Initialize-WTDefaultsEntry` (:559).
  - `Undo-WTSettingsPreview`: the name table (:1326) and the remover (:1337).
  - `Merge-StyleIntoSettings`: :1402 and the upsert (:1422-1424).
- Modify `lib/applystyle.ps1`:
  - `Test-TerminalStylesSchemeName`: :1769, :1771, :1772, and its comment (:1739-1762).
  - :1822, :1858, :1883, :1887 and :1941.
  - `Reset-StyleDirect`: the refusal (:2092-2103), the sweep (:2172-2196), :2218 and :2221.
- Modify `lib/deletestyle.ps1` (:410, :412) and `lib/submit.ps1` (:55, :258).
- Modify `docs/wiki/Creating-a-Style.md` (:35-37, :60-66).
- Modify `CHANGELOG.md`: under [Unreleased] / ### Fixed (:14), after Task 1's entry.
- Create `tests/Get-WTSchemeWearer.Tests.ps1`, which covers all three helpers.
- Test:
  - `tests/Select-StyleThemeFields.Tests.ps1`:
    - a sandbox after :20;
    - the calls at :29, :44, :63, :84 and :93;
    - the rows at :72-81;
    - :163, :197-199, and an It after :200;
    - an It after :282.
  - `tests/Merge-StyleIntoSettings.Tests.ps1`: an It after :172.
  - `tests/Undo-WTSettingsPreview.Tests.ps1`: an It after :98. Task 3 adds its own It after this one.
  - `tests/Reset-StyleDirect.Tests.ps1`: a Describe after :514.
  - `tests/Reset-FromRecords.Tests.ps1`: :132-136, an It after :137, and a Context after :177.
  - `tests/Delete-Style.Tests.ps1`: :848, :851, :988, and a Describe after :930.
  - `tests/Style-Submit.Tests.ps1`: an It after :103.

**Interfaces:**
- Consumes:
  - `Get-WTProfileShape` (wtsettings.ps1:454-557).
  - `Get-AvailableStyles` and `Get-ListedStyleName` (tstyles.ps1:952-1025), unchanged.
  - `ConvertTo-VisibleText` (lib/text.ps1:66-86) and `Read-StyleJson`.
  - From Task 1: the fact that `-StyleName` arrives at the note already spelled as the folder is.
- Produces, in lib/wtsettings.ps1 after `Get-WTProfileShape`:
  - `Test-WTSchemeNameEqual -A <string> -B <string> -> [bool]`.
    - The result is `[string]::Equals(A, B, [StringComparison]::Ordinal)`.
    - It is `$false` when either name is null or empty.
  - `Get-WTSchemesWithout -Schemes <object[]> -Name <string> [-KeepNull] -> object[]`.
    - It drops every scheme whose name passes `Test-WTSchemeNameEqual` against `-Name`.
    - It drops null entries, unless `-KeepNull` is given.
    - A null `-Schemes` counts as an empty list. A scheme with no name is kept.
    - Callers wrap the call in `@()`.
  - `Get-WTSchemeWearer -Settings <object> -Scheme <string[]> -> string[]`.
    - It returns one label per wearer, in file order: `profiles.defaults`, the profile's name, or `(unnamed profile)` (as at applystyle.ps1:1831).
    - A profile wears a scheme when its `colorScheme` or `unfocusedAppearance.colorScheme` names one of `-Scheme`. The name may be a string, or the `light` or `dark` of an object.
    - It walks all four shapes in Get-WTProfileShape's help (:460-467):
      - an object holding `defaults` and `list`;
      - a `defaults` that is null, absent or not an object;
      - the legacy flat array;
      - no `profiles`, `profiles: null`, or null settings.
    - It returns nothing for an empty `-Scheme`.
  - `Select-StyleThemeFields -Theme <object> [-SchemeName <string>]`.
    - The new parameter is `[AllowNull()][string]`, scheme.json's name.
    - Suppose the colorScheme passes the gate, but `-SchemeName` is omitted, null, or fails `Test-WTSchemeNameEqual` against it. Then every key is held back, with the new Reason `'scheme.json does not name the colorScheme'`.
- Used by later tasks:
  - Task 3 calls `Get-WTSchemeWearer` and leaves the remover's `-KeepNull` as it is.
  - Task 7 calls `Test-WTSchemeNameEqual`.

- [ ] **Step 1: Write the failing tests.** The moved assertions are written here too, so that Step 4 runs green.

`tests/Get-WTSchemeWearer.Tests.ps1` (new). Take the header and imports from tests/Undo-WTSettingsPreview.Tests.ps1:1-18. Each Describe wraps its body in `InModuleScope TerminalStyles { }`, which is left out below.

```powershell
Describe 'Test-WTSchemeNameEqual' {
    It 'answers <Want> for <Case>' -ForEach @(
        @{ Case = 'the same name'; A = 'forest'; B = 'forest'; Want = $true }
        @{ Case = 'names that differ only in case'; A = 'Forest'; B = 'forest'; Want = $false }
        @{ Case = 'two empty names'; A = ''; B = ''; Want = $false }
        @{ Case = 'a null name'; A = $null; B = 'forest'; Want = $false }
    ) { Test-WTSchemeNameEqual -A $A -B $B | Should -Be $Want }
    It 'tells ab from ab with a soft hyphen, and precomposed from decomposed' {
        $shy = 'a' + [char]0x00AD + 'b'
        ($shy -ceq 'ab') | Should -BeTrue -Because 'premise: the culture-aware comparison ignores it'
        Test-WTSchemeNameEqual -A 'ab' -B $shy | Should -BeFalse
        Test-WTSchemeNameEqual -A ([string][char]0x00E9) -B ('e' + [char]0x0301) | Should -BeFalse
    }
}
Describe 'Get-WTSchemesWithout' {
    It 'drops only the exact name, drops nulls unless -KeepNull, keeps a nameless scheme' {
        $user = [pscustomobject]@{ name = 'Forest' }; $style = [pscustomobject]@{ name = 'forest' }
        (@(Get-WTSchemesWithout -Schemes @($user, $style) -Name 'forest' | ForEach-Object { $_.name }) -join '|') | Should -BeExactly 'Forest'
        @(Get-WTSchemesWithout -Schemes @($null, $user) -Name 'forest').Count | Should -Be 1
        $kept = @(Get-WTSchemesWithout -Schemes @($null, $user) -Name 'forest' -KeepNull)
        $kept.Count | Should -Be 2; ($null -eq $kept[0]) | Should -BeTrue
        @(Get-WTSchemesWithout -Schemes $null -Name 'forest').Count | Should -Be 0
        @(Get-WTSchemesWithout -Schemes @([pscustomobject]@{ background = '#000000' }) -Name '').Count | Should -Be 1
    }
}
Describe 'Get-WTSchemeWearer' {
    It 'Ubuntu wears forest when <Form>: "<Want>"' -ForEach @(
        @{ Form = 'colorScheme is forest';           Entry = '"colorScheme":"forest"';                                  Want = 'Ubuntu' }
        @{ Form = 'colorScheme is Forest';           Entry = '"colorScheme":"Forest"';                                  Want = '' }
        @{ Form = 'its light scheme is forest';      Entry = '"colorScheme":{"light":"forest","dark":"Campbell"}';      Want = 'Ubuntu' }
        @{ Form = 'its dark scheme is forest';       Entry = '"colorScheme":{"light":"Campbell","dark":"forest"}';      Want = 'Ubuntu' }
        @{ Form = 'unfocused, it is forest';         Entry = '"unfocusedAppearance":{"colorScheme":"forest"}';          Want = 'Ubuntu' }
        @{ Form = 'unfocused, its dark is forest';   Entry = '"unfocusedAppearance":{"colorScheme":{"dark":"forest"}}'; Want = 'Ubuntu' }
        @{ Form = 'unfocusedAppearance is null';     Entry = '"unfocusedAppearance":null';                              Want = '' }
        @{ Form = 'unfocusedAppearance is a string'; Entry = '"unfocusedAppearance":"forest"';                          Want = '' }
        @{ Form = 'colorScheme is null';             Entry = '"colorScheme":null';                                      Want = '' }
    ) {
        $s = ConvertFrom-JsoncText -Json ('{"profiles":{"list":[{"name":"Ubuntu",' + $Entry + '}]}}')
        (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest') -join '|') | Should -BeExactly $Want
    }
    It 'walks profiles.defaults and every profile when <Shape>' -ForEach @(
        @{ Shape = 'profiles holds defaults and list'; Want = 'profiles.defaults|PowerShell|(unnamed profile)'
           Json = '{"profiles":{"defaults":{"colorScheme":"forest"},"list":[{"name":"PowerShell","colorScheme":"forest"},{"colorScheme":"forest"},{"name":"Ubuntu","colorScheme":"Campbell"}]}}' }
        @{ Shape = 'defaults is null';          Want = 'PowerShell'; Json = '{"profiles":{"defaults":null,"list":[{"name":"PowerShell","colorScheme":"forest"}]}}' }
        @{ Shape = 'defaults is not an object'; Want = 'PowerShell'; Json = '{"profiles":{"defaults":"forest","list":[{"name":"PowerShell","colorScheme":"forest"}]}}' }
        @{ Shape = 'profiles is the flat list'; Want = 'PowerShell'; Json = '{"profiles":[{"name":"PowerShell","colorScheme":"forest"}]}' }
        @{ Shape = 'there is no profiles key';  Want = '';           Json = '{"schemes":[{"name":"forest"}]}' }
        @{ Shape = 'profiles is null';          Want = '';           Json = '{"profiles":null}' }
    ) { (@(Get-WTSchemeWearer -Settings (ConvertFrom-JsoncText -Json $Json) -Scheme 'forest') -join '|') | Should -BeExactly $Want }
    It 'answers nothing for null settings or an empty -Scheme, and names a wearer once' {
        $s = ConvertFrom-JsoncText -Json ('{"profiles":{"list":[{"name":"PowerShell","colorScheme":"forest","unfocusedAppearance":{"colorScheme":"forest"}},' +
                                          '{"name":"Blank","colorScheme":""},{"name":"Ubuntu","colorScheme":"Campbell"}]}}')
        (@(Get-WTSchemeWearer -Settings $null -Scheme 'forest') -join '|') | Should -BeExactly ''
        (@(Get-WTSchemeWearer -Settings $s -Scheme @()) -join '|') | Should -BeExactly ''
        (@(Get-WTSchemeWearer -Settings $s -Scheme '') -join '|') | Should -BeExactly ''
        (@(Get-WTSchemeWearer -Settings $s -Scheme 'forest', 'Campbell') -join '|') | Should -BeExactly 'PowerShell|Ubuntu'
    }
}
```

`tests/Select-StyleThemeFields.Tests.ps1`:
- After :20, add `BeforeEach { $script:savedRoot = $script:TStylesDataRoot; $script:TStylesDataRoot = Join-Path $TestDrive 'no-user-styles' }` and `AfterEach { $script:TStylesDataRoot = $script:savedRoot }`. With that data root only the bundled styles are listed, so no `Eva` folder on the machine can be listed.
- The calls at :29, :44, :63 and :93 gain `-SchemeName 'eva'`. The call at :84 gains `-SchemeName 'tstyles create'`.
- Rows :73-75 keep their Name and Json, and each gains a SchemeName (the row's colorScheme, or `'eva'` where it sets none) and the old Reason. Their Held becomes the joined string the new check compares against: `'tabTitle,opacity'`, `'colorScheme,tabTitle'` and `'tabTitle'`. `Should -BeExactly` compares an array element by element, so `@('tabTitle', 'opacity')` never equals `'tabTitle,opacity'`. Three rows are added. :77 passes `-SchemeName $SchemeName`, and :79-80 become a check on the Reason column:

```powershell
    @{ Name = 'colorScheme differs from the folder name only in case'; Json = '{"colorScheme":"Eva","tabTitle":"T"}'; SchemeName = 'Eva'; Held = 'colorScheme,tabTitle'; Reason = 'tstyles reset could not tell the profile was styled' }
    @{ Name = 'scheme.json names another scheme'; Json = '{"colorScheme":"eva","tabTitle":"T"}'; SchemeName = 'Eva'; Held = 'colorScheme,tabTitle'; Reason = 'scheme.json does not name the colorScheme' }
    @{ Name = 'scheme.json has no name'; Json = '{"colorScheme":"eva","tabTitle":"T"}'; SchemeName = $null; Held = 'colorScheme,tabTitle'; Reason = 'scheme.json does not name the colorScheme' }
# :79-80:
(@($r.Skipped | Where-Object { [string]$_.Reason -ceq $Reason } | ForEach-Object { $_.Name }) -join ',') | Should -BeExactly $Held
```

- The note Describe:
  - :163 gains `$script:schemeReason = 'scheme.json does not name the colorScheme'`.
  - :197-199 become `Should -BeExactly`, with the line `"  Not applied from theme.json: tabTitle, opacity. Its colorScheme must name a style tstyles lists, spelled exactly, case included, which is how tstyles reset knows a profile is styled: set it, and the name in scheme.json, to 'mine'."` followed by `'  Nothing was written to settings.json.'`.
  - After :200, add `It 'says to make the colorScheme and the scheme.json name match'`. It is built like :195-200, with the skips `colorScheme` and `tabTitle` under `$script:schemeReason`. It expects exactly `"  Not applied from theme.json: colorScheme, tabTitle. Its colorScheme and the name in scheme.json must match, spelled exactly, case included: set both to 'mine'."` and `'  Nothing was written to settings.json.'`.
- After :282, in the Describe whose module root, data root and mocks are sandboxed (:218-247), add the test below. It is the only test that measures the payload's new read.

```powershell
It 'writes nothing when scheme.json names another scheme than colorScheme, and says so' {
    [System.IO.File]::WriteAllText((Join-Path $script:styleDir 'scheme.json'), '{"name":"Eva","background":"#000000","foreground":"#ffffff"}', $script:enc)
    script:Set-Theme '{"colorScheme":"eva","tabTitle":"EVA"}'
    $before = [System.IO.File]::ReadAllBytes($script:fakeSettings)
    $out = @(Apply-StyleDirect -StyleName 'eva' -Target 'PowerShell' 6>&1 | ForEach-Object { "$_" })
    [System.IO.File]::ReadAllBytes($script:fakeSettings) | Should -Be $before
    Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
    $out -ccontains "  Not applied from theme.json: colorScheme, tabTitle. Its colorScheme and the name in scheme.json must match, spelled exactly, case included: set both to 'eva'." | Should -BeTrue -Because ($out -join "`n")
}
```

`tests/Merge-StyleIntoSettings.Tests.ps1`, after :172. The fixture's data root is `$TestDrive`, so the `forest` folder written here is listed as a user style. The explicit no-image means the merge looks up no background (wtsettings.ps1:1431-1439).

```powershell
It 'keeps the user''s Forest beside the style''s forest over two merges' {
    $d = Join-Path (Join-Path $TestDrive 'styles') 'forest'; New-Item -ItemType Directory -Path $d -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{"name":"forest","background":"#0b1a0b"}')
    [System.IO.File]::WriteAllText((Join-Path $d 'theme.json'), '{"colorScheme":"forest","opacity":90}')
    $mine = '{"name":"Forest","background":"#123456"}'
    $s = ConvertFrom-JsoncText -Json ('{"profiles":{"list":[{"name":"PowerShell","guid":"{x}"}]},"schemes":[' + $mine + ']}')
    foreach ($i in 1, 2) { $s = Merge-StyleIntoSettings -Settings $s -StyleDir $d -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $true }
    $user = @($s.schemes | Where-Object { [string]$_.name -ceq 'Forest' })
    $user.Count | Should -Be 1
    ConvertTo-CanonicalJson $user[0] | Should -BeExactly (ConvertTo-CanonicalJson ($mine | ConvertFrom-Json))
    @($s.schemes | Where-Object { [string]$_.name -ceq 'forest' }).Count | Should -Be 1
}
```

`tests/Undo-WTSettingsPreview.Tests.ps1`, after :98. It uses the fixture's sandboxed data root and its mock of the background lookup (:22-31).

```powershell
It 'takes the style''s zed out and leaves the user''s Zed' {
    $zed = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'zed'; [void][System.IO.Directory]::CreateDirectory($zed)
    [System.IO.File]::WriteAllText((Join-Path $zed 'scheme.json'), '{"name":"zed","background":"#202020"}')
    [System.IO.File]::WriteAllText((Join-Path $zed 'theme.json'), '{"colorScheme":"zed","opacity":75}')
    $O2 = '{"profiles":{"list":[{"guid":"{a}","name":"PowerShell","colorScheme":"Campbell"}]},"schemes":[{"name":"Campbell","background":"#0C0C0C"},{"name":"Zed","background":"#123456"}]}'
    $P2 = Get-StylePreviewJson -OriginalJson $O2 -StyleDir $zed -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
    $c = $P2 | ConvertFrom-Json; $c | Add-Member -NotePropertyName copyOnSelect -NotePropertyValue $true
    $u = Undo-WTSettingsPreview -OriginalJson $O2 -PreviewJson $P2 -CurrentJson ($c | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
    $t = ConvertFrom-JsoncText -Json $u.Text
    $user = @($t.schemes | Where-Object { [string]$_.name -ceq 'Zed' })
    $user.Count | Should -Be 1
    ConvertTo-CanonicalJson $user[0] | Should -BeExactly (ConvertTo-CanonicalJson @(($O2 | ConvertFrom-Json).schemes)[1])
    @($t.schemes | Where-Object { [string]$_.name -ceq 'zed' }).Count | Should -Be 0
    (@($u.Undone) -ccontains 'schemes/zed') | Should -BeTrue
    (@($u.Undone) -ccontains 'schemes/Zed') | Should -BeFalse
}
```

`tests/Reset-StyleDirect.Tests.ps1`: a new Describe after :514. Its BeforeEach follows :17-53 and :319-329. Each test gets its own data root and settings folder, so there is no record, no user style, and no `.bak` from an earlier test (:86-92). The module root is left as it is, so the bundled `forest` is the listed style.

```powershell
Describe 'Reset-StyleDirect compares scheme names exactly' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:case = Join-Path $TestDrive ([guid]::NewGuid().ToString('n')); $script:wtDir = Join-Path $script:case 'wt'
            [void][System.IO.Directory]::CreateDirectory($script:wtDir)
            $script:TStylesDataRoot = $script:case; $script:TStylesCurrent = Join-Path $script:case 'current-style.ps1'
            $script:caseSettings = Join-Path $script:wtDir 'settings.json'
            $script:written = $null; $script:out = [System.Collections.ArrayList]::new()
            Mock Find-WTSettingsPath { $script:caseSettings }; Mock Get-TerminalKind { 'WindowsTerminal' }
            Mock Show-UpdateNoticeIfAvailable {}; Mock Confirm-Action { $false }
            Mock Write-SettingsFile { param($Path, $Settings) $script:written = $Settings }
            Mock Write-Host { [void]$script:out.Add("$Object") }
            function script:Write-CaseSettings($PsScheme, $Ubuntu, [string[]]$Schemes = @('Forest', 'Campbell')) {
                $list = @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = $PsScheme; opacity = 70; padding = '8'
                                             font = [pscustomobject]@{ face = 'Consolas' } })
                if ($Ubuntu) { $list += $Ubuntu }
                $obj = [pscustomobject]@{ schemes = @($Schemes | ForEach-Object { [pscustomobject]@{ name = $_; background = '#123456' } })
                                          profiles = [pscustomobject]@{ list = $list } }
                [System.IO.File]::WriteAllText($script:caseSettings, ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
            }
        }
        It 'refuses a profile on a scheme a listed style matches only <How>, and writes nothing' -ForEach @(
            @{ How = 'in case'; Scheme = 'Forest'; Shown = 'Forest'; Ubuntu = ''
               Line = "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, then delete the 'Forest' scheme by hand." }
            @{ How = 'in case, worn by Ubuntu too'; Scheme = 'Forest'; Shown = 'Forest'; Ubuntu = 'Forest'
               Line = "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, do the same for Ubuntu, then delete the 'Forest' scheme by hand." }
            # Shown is the module's own rendering: Windows PowerShell 5.1's \p{Cf} does not match U+00AD
            # (.NET Framework files it under DashPunctuation), so it stays raw there; pwsh 7 shows \xad.
            @{ How = 'through a soft hyphen'; Scheme = ('for' + [char]0x00AD + 'est'); Ubuntu = ''
               Shown = (ConvertTo-VisibleText -Text ('for' + [char]0x00AD + 'est') -SingleLine)
               Line = "  The style 'forest' looks like it, but is spelled differently. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, then delete the '" + (ConvertTo-VisibleText -Text ('for' + [char]0x00AD + 'est') -SingleLine) + "' scheme by hand." }
        ) {
            $u = $null; if ($Ubuntu) { $u = [pscustomobject]@{ name = 'Ubuntu'; guid = '{u}'; colorScheme = $Ubuntu } }
            script:Write-CaseSettings -PsScheme $Scheme -Ubuntu $u
            $before = [System.IO.File]::ReadAllText($script:caseSettings)
            Get-ListedStyleName -Name $Scheme | Should -BeExactly 'forest' -Because 'premise: the listing matches this name to the bundled forest'
            Reset-StyleDirect -Target 'PowerShell'
            Should -Invoke Write-SettingsFile -Times 0 -Exactly
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            [System.IO.File]::ReadAllText($script:caseSettings) | Should -BeExactly $before
            (@([System.IO.Directory]::GetFiles($script:wtDir) | ForEach-Object { [System.IO.Path]::GetFileName($_) }) -join '|') | Should -BeExactly 'settings.json'
            $script:out -ccontains "  'PowerShell' carries no TerminalStyles style that reset can recognise -- nothing was changed." | Should -BeTrue
            $script:out -ccontains "  Its colorScheme is '$Shown', which names no style tstyles lists, spelled exactly, case included." | Should -BeTrue
            $script:out -ccontains $Line | Should -BeTrue -Because ($script:out -join "`n")
            @($script:out | Where-Object { "$_".StartsWith("  The style 'forest' sets that colorScheme", [StringComparison]::Ordinal) }).Count | Should -Be 0
        }
        It 'leaves a profile with no name out of the -Target advice, and says to name it first' {
            # -Target reaches a profile by its name, or 'defaults'; a profile with no name has neither.
            script:Write-CaseSettings -PsScheme 'Forest' -Ubuntu ([pscustomobject]@{ guid = '{n}'; colorScheme = 'Forest' })
            $before = [System.IO.File]::ReadAllText($script:caseSettings)
            Reset-StyleDirect -Target 'PowerShell'
            Should -Invoke Write-SettingsFile -Times 0 -Exactly
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
            [System.IO.File]::ReadAllText($script:caseSettings) | Should -BeExactly $before
            $script:out -ccontains "  The style 'forest' differs from it only in case. If tstyles put it there, apply 'forest' with -Target 'PowerShell', reset that profile, do the same for any profile with no name (name it in settings.json first), then delete the 'Forest' scheme by hand." | Should -BeTrue -Because ($script:out -join "`n")
            @($script:out | Where-Object { "$_".Contains('(unnamed profile)') }).Count | Should -Be 0
        }
        It 'strips the same profile on forest, the bundled style''s exact name (control)' {
            script:Write-CaseSettings -PsScheme 'forest'
            Reset-StyleDirect -Target 'PowerShell'
            Should -Invoke Write-SettingsFile -Times 1 -Exactly
            $p = @($script:written.profiles.list | Where-Object { $_.name -ceq 'PowerShell' })[0]
            foreach ($f in 'colorScheme', 'opacity', 'padding', 'font') { $p.PSObject.Properties.Match($f).Count | Should -Be 0 }
        }
        It 'resetting a profile on forest leaves <UserCount> Forest and <StyleCount> forest when Ubuntu <Ubuntu>' -ForEach @(
            @{ Ubuntu = 'sets no colorScheme';         Part = @{};                                                                     UserCount = 1; StyleCount = 0 }
            @{ Ubuntu = 'wears Forest';                Part = @{ colorScheme = 'Forest' };                                             UserCount = 1; StyleCount = 0 }
            @{ Ubuntu = 'wears forest as its light';   Part = @{ colorScheme = [pscustomobject]@{ light = 'forest'; dark = 'Campbell' } }; UserCount = 1; StyleCount = 1 }
            @{ Ubuntu = 'wears forest when unfocused'; Part = @{ unfocusedAppearance = [pscustomobject]@{ colorScheme = 'forest' } };   UserCount = 1; StyleCount = 1 }
        ) {
            $u = [pscustomobject]@{ name = 'Ubuntu'; guid = '{u}' }
            foreach ($k in @($Part.Keys)) { $u | Add-Member -NotePropertyName $k -NotePropertyValue $Part[$k] }
            script:Write-CaseSettings -PsScheme 'forest' -Ubuntu $u -Schemes @('forest', 'Forest')
            Reset-StyleDirect -Target 'PowerShell'
            Should -Invoke Write-SettingsFile -Times 1 -Exactly
            @($script:written.schemes | Where-Object { [string]$_.name -ceq 'Forest' }).Count | Should -Be $UserCount
            @($script:written.schemes | Where-Object { [string]$_.name -ceq 'forest' }).Count | Should -Be $StyleCount
        }
    }
}
```

`tests/Reset-FromRecords.Tests.ps1`. This file's fixture sandboxes the module root (:28), so its bundled styles are the ones the test writes.

1. Replace :132-136 (:133 pins :2096):

```powershell
$o = @($script:out | ForEach-Object { "$_" })
$i = [array]::IndexOf($o, "  The style 'onedark' sets that colorScheme. If you chose it yourself, leave it: reset changes nothing on such a profile.")
$i | Should -BeGreaterThan -1 -Because (script:Get-Out)
($o[$i..($i + 3)] -join "`n") | Should -BeExactly (@(
    "  The style 'onedark' sets that colorScheme. If you chose it yourself, leave it: reset changes nothing on such a profile."
    "  If the style put it there, set colorScheme in its theme.json, and name in its scheme.json, to 'onedark';"
    "  apply it with -Target 'PowerShell'; then reset that profile."
    "  The 'One Dark' scheme it leaves in settings.json is then unused: delete it by hand.") -join "`n")
```

2. After :137, add `It 'names the other profiles on that colorScheme before the scheme is deleted by hand'`. Its setup is :121-122 and :127, with :126 also listing `[pscustomobject]@{ name = 'Ubuntu'; guid = '{u}'; colorScheme = 'One Dark' }`, and it runs `Reset-StyleDirect -Target 'PowerShell'` as :128 does. It asserts:
   - `Should -Invoke Write-SettingsFile -Times 0 -Exactly`;
   - the output `-ccontains "  Do the same for Ubuntu, then delete the 'One Dark' scheme from settings.json by hand."`;
   - the output does not contain `"  The 'One Dark' scheme it leaves in settings.json is then unused: delete it by hand."`.

3. After :177, add this Context:

```powershell
Context 'a folder Forest hides the bundled forest' {
    BeforeEach {
        $b = Join-Path (Join-Path $script:TStylesModuleRoot 'styles') 'forest'; New-Item -ItemType Directory -Path $b -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $b 'scheme.json'), '{"name":"forest"}')
        [System.IO.File]::WriteAllText((Join-Path $b 'theme.json'), '{"colorScheme":"forest"}')
        script:New-RecordStyle 'Forest' | Out-Null
        script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = 'forest'; opacity = 80 }) $null @('forest', 'Forest')
    }
    It 'refuses a profile on forest with no record, and says Forest hides it' {
        (@(Get-AvailableStyles | ForEach-Object { $_.Name }) -join '|') | Should -BeExactly 'Forest' -Because 'premise: the listing ignores case'
        Reset-StyleDirect -Target 'PowerShell'
        Should -Invoke Write-SettingsFile -Times 0 -Exactly
        $script:out -ccontains "  Your style 'Forest' hides the bundled 'forest': the two names differ only in case." | Should -BeTrue -Because (script:Get-Out)
        $script:out -ccontains "  The style 'Forest' differs from it only in case. If tstyles put it there, apply 'Forest' with -Target 'PowerShell', reset that profile, then delete the 'forest' scheme by hand." | Should -BeTrue
    }
    It 'resets it when forest was applied last, and keeps the scheme Forest' {
        Set-CurrentStyleRecord -StyleName 'forest' -Kind 'WindowsTerminal'
        Reset-StyleDirect -Target 'PowerShell'
        Should -Invoke Write-SettingsFile -Times 1 -Exactly
        (@($script:written.schemes | ForEach-Object { [string]$_.name }) -join '|') | Should -BeExactly 'Forest'
    }
}
```

`tests/Delete-Style.Tests.ps1`:
- :848 gains `-Width 500`, so that no line can wrap the words apart. :851 becomes `$out.Contains('names no style tstyles lists') | Should -BeFalse`.
- :988 becomes `$out.Contains('No style tstyles lists has that name, spelled exactly, case included, so remove colorScheme, and anything else the style set, from profiles.defaults in settings.json by hand.') | Should -BeTrue -Because $out`.
- After :930, add:

```powershell
Describe 'delete asks which profile holds the style by the exact scheme name' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedData = $script:TStylesDataRoot; $script:savedModule = $script:TStylesModuleRoot; $script:savedCurrent = $script:TStylesCurrent
            $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n')); New-Item -ItemType Directory -Path $script:root -Force | Out-Null
            $script:TStylesDataRoot = $script:root; $script:TStylesModuleRoot = $script:root
            $script:TStylesCurrent = Join-Path $script:root 'current-style.ps1'
            $script:fakeSettings = Join-Path $script:root 'settings.json'
            [System.IO.File]::WriteAllText($script:fakeSettings, '{"profiles":{"list":[{"name":"PowerShell","guid":"{p}","colorScheme":"Mine"}]},"schemes":[{"name":"Mine"}]}')
            Mock Find-WTSettingsPath { $script:fakeSettings }
        }
        AfterEach { script:Restore-ActiveStyleFixture }
        It '-StyleName <StyleName> over a profile on Mine is <Want><Note>' -ForEach @(
            @{ StyleName = 'mine'; Folder = '';     Want = 'neither'; Note = '' }
            @{ StyleName = 'Mine'; Folder = '';     Want = 'entry';   Note = ' (control)' }
            @{ StyleName = 'mine'; Folder = 'Mine'; Want = 'neither'; Note = ' though a folder Mine makes the scheme ours (:410)' }
        ) {
            if ($Folder) { script:New-Style $script:root $Folder | Out-Null }
            (Get-StyleDeleteHolder -StyleName $StyleName -ThemeScheme 'mine' -Target 'PowerShell').Holder | Should -BeExactly $Want
            Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
        }
    }
}
```

`tests/Style-Submit.Tests.ps1`, after :103:

```powershell
It 'refuses a scheme.json name and a colorScheme that only look like the style''s name' {
    $dir = New-TestCreatedStyle
    $shy = 'sun' + [char]0x00AD + 'set'
    ($shy -ceq 'sunset') | Should -BeTrue -Because 'premise: -ceq ignores a soft hyphen'
    $s = Get-Content -Raw -LiteralPath (Join-Path $dir 'scheme.json') | ConvertFrom-Json; $s.name = $shy
    [System.IO.File]::WriteAllText((Join-Path $dir 'scheme.json'), ($s | ConvertTo-Json), $script:utf8)
    $t = Get-Content -Raw -LiteralPath (Join-Path $dir 'theme.json') | ConvertFrom-Json; $t.colorScheme = $shy
    [System.IO.File]::WriteAllText((Join-Path $dir 'theme.json'), ($t | ConvertTo-Json -Depth 4), $script:utf8)
    $p = @(Get-StyleSubmissionProblems -StyleDir $dir)
    $p -ccontains "scheme.json's name must be 'sunset', the style's name." | Should -BeTrue
    $p -ccontains "theme.json's 'colorScheme' is not a value Windows Terminal takes there (it must be 'sunset')." | Should -BeTrue
}
```

Review Focus 4, at the apply level: in `tests/Select-StyleThemeFields.Tests.ps1`, in `Describe 'applying and resetting a style with keys reset cannot take back'` (:216), whose sandbox and `script:Set-Theme` it uses:

```powershell
It 'writes neither the theme nor a nameless scheme from a scheme.json with no name, and says to name it' {
    [System.IO.File]::WriteAllText((Join-Path $script:styleDir 'scheme.json'), '{"background":"#000000","foreground":"#ffffff"}', $script:enc)
    script:Set-Theme '{"colorScheme":"eva","tabTitle":"EVA"}'
    $out = @(Apply-StyleDirect -StyleName 'eva' -Target 'PowerShell' 6>&1 | ForEach-Object { "$_" })
    $s = [System.IO.File]::ReadAllText($script:fakeSettings, $script:enc) | ConvertFrom-Json
    $e = @($s.profiles.list | Where-Object { [string]$_.name -ceq 'PowerShell' })[0]
    @($e.PSObject.Properties.Match('colorScheme')).Count | Should -Be 0
    @($e.PSObject.Properties.Match('tabTitle')).Count | Should -Be 0
    @($s.schemes | Where-Object { $null -ne $_ -and -not [string]$_.name }).Count | Should -Be 0 -Because 'today the merge writes a scheme with no name'
    $out -ccontains "  Not applied from theme.json: colorScheme, tabTitle. Its colorScheme and the name in scheme.json must match, spelled exactly, case included: set both to 'eva'." | Should -BeTrue -Because ($out -join "`n")
    Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
}
```

- [ ] **Step 2: Run them and watch them fail**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Get-WTSchemeWearer.Tests.ps1 tests/Select-StyleThemeFields.Tests.ps1 tests/Merge-StyleIntoSettings.Tests.ps1 tests/Undo-WTSettingsPreview.Tests.ps1 tests/Reset-StyleDirect.Tests.ps1 tests/Reset-FromRecords.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Style-Submit.Tests.ps1 2>&1 | tail -3`. Read the failures with `sed 's/\x1b\[[0-9;]*m//g' <log> | grep -E '^\s*\[-\]|Tests Passed'`.

Expected: `exit=1`, failing as follows:
- The new file: "The term 'Test-WTSchemeNameEqual' (or 'Get-WTSchemesWithout', 'Get-WTSchemeWearer') is not recognized".
- Select-StyleThemeFields:
  - Every It that passes `-SchemeName`: "A parameter cannot be found that matches parameter name 'SchemeName'".
  - The two note Its: today's tail, or the fallback `(scheme.json does not name the colorScheme).`
  - The apply It: the settings bytes differ, because today it writes `Eva` beside a colorScheme of `eva` (M2).
  - The Review Focus 4 It: "Expected 0, but got 1." at the colorScheme count, because today the gate lets `eva` through and the merge writes the theme, plus a scheme with no name.
- Merge: `Expected 1, but got 0`. The first merge drops `Forest`.
- Undo: `Expected 1, but got 2`. That is two `Zed`.
- Reset-StyleDirect:
  - The three refusal rows: "Write-SettingsFile ... to be called 0 times exactly but was called 1 times". :1772 takes `Forest`, and the soft-hyphened name, for `forest`.
  - The It for a profile with no name: the same, for the same reason.
  - Each sweep row fails on one of the two counts.
  - The control passes.
- Reset-FromRecords:
  - The replaced :132-136, on `IndexOf`.
  - The Ubuntu It.
  - The hides It, on its first invoke check.
  - The record It: `''`, not `'Forest'`.
- Delete-Style:
  - The `mine` rows: "Expected: 'neither' But was: 'entry'".
  - :988 fails.
  - The control and :851 pass.
- Style-Submit: `Expected $true, but got $false.`

- [ ] **Step 3: Implement**

`lib/wtsettings.ps1`:
- The helpers go after :557. Each has a .SYNOPSIS saying that Windows Terminal keys schemes by exact name and that `-ceq` is culture-aware.

  ```powershell
  function Test-WTSchemeNameEqual {
      [CmdletBinding()] [OutputType([bool])]
      param([AllowNull()][string]$A, [AllowNull()][string]$B)
      if ([string]::IsNullOrEmpty($A) -or [string]::IsNullOrEmpty($B)) { return $false }
      return [string]::Equals($A, $B, [System.StringComparison]::Ordinal)
  }
  ```

  - `Get-WTSchemesWithout`:
    - `param([AllowNull()][object[]]$Schemes, [AllowNull()][string]$Name, [switch]$KeepNull)`.
    - `foreach ($s in $Schemes)` emits each entry, except a null (unless `-KeepNull`) and one whose `[string]$s.name` passes `Test-WTSchemeNameEqual` against `-Name`.
  - `Get-WTSchemeWearer`:
    - `param([AllowNull()]$Settings, [AllowNull()][string[]]$Scheme)`.
    - The names are the non-empty entries of `-Scheme`. With none, return.
    - Walk Get-WTProfileShape's `Defaults` (when not null) and then each entry of `List`.
    - An entry's values are its `colorScheme`, and the `colorScheme` of an `unfocusedAppearance` that is neither null nor a string.
    - A string value is one name. Any other non-null value contributes its `light` and `dark` where they are strings.
    - Read each property through `PSObject.Properties.Match`, as :2189 does.
    - Emit the entry's label once when any of its names matches.
- `Select-StyleThemeFields`:
  - Add the param `[AllowNull()][string]$SchemeName`.
  - Inside `if ($fields.Count -gt 0)`, after the gate's `if`, add `elseif (-not (Test-WTSchemeNameEqual -A $SchemeName -B $scheme))`. It holds every key back as the gate does, with the new Reason.
  - The help at :290-292 changes "installed" to "listed, spelled exactly, case included". It adds that scheme.json's name must be that colorScheme exactly, or the profile names a scheme nothing defines, beside an orphan.
- `Write-StyleSettingsNote`:
  - :385-386 becomes the tail that :197-199 pin.
  - Add the entry `'scheme.json does not name the colorScheme'`, with the tail the new note test pins, wrapped as :385-386 is.
- `Get-StyleSettingsPayload`: just before :448, add `$schemeName = [string](Read-StyleJson -StyleDir $StyleDir -FileName 'scheme.json').name`. `Get-StyleUnreadableFile` has already refused a file that does not parse. :448 passes `-SchemeName $schemeName`.
- :489-490 becomes "...and Get-WTSchemeWearer, which reset's sweep asks, enumerates Defaults and List."
- :1326: `$h = [hashtable]::new([StringComparer]::Ordinal)`. :1337: `$list = @(Get-WTSchemesWithout -Schemes @($c.schemes) -Name $n -KeepNull)`.
- :1402 passes `-SchemeName ([string]$scheme.name)`. :1424 becomes `$Settings.schemes = @(Get-WTSchemesWithout -Schemes $Settings.schemes -Name ([string]$scheme.name)) + $scheme`. The comment at :1422-1423 says the helper drops the null.

`lib/applystyle.ps1`:
- :1769, :1771 and :1772 go through `Test-WTSchemeNameEqual`. :1772 becomes `Where-Object { Test-WTSchemeNameEqual -A $_.Name -B $Name }`.
- The comment gains: names compare exactly, because Windows Terminal keys schemes by exact name, so the user's `Forest` is not the style `forest`.
- :1822 (`-PromptOf`), :1858 and :1887 go through `Test-WTSchemeNameEqual`. :1883 reads "the first listed style whose theme.json sets exactly this colorScheme".
- :1941: `$by = 'No style tstyles lists has that name, spelled exactly, case included, so remove colorScheme, and anything else the style set, from profiles.defaults in settings.json by hand.'`
- The refusal (:2092-2103). Every value goes in as a `-f` argument through `ConvertTo-VisibleText -SingleLine`, as at :2082-2084. :2104 stays.
  - Before `if ($owner)`, compute `$others`.
    - Start from `Get-WTSchemeWearer -Settings $settings -Scheme ([string]$schemeName)`.
    - Remove one occurrence of this entry's own label: `'profiles.defaults'` when `$resolvedTarget.IsDefaults`, else `[string]$entry.name`, else `'(unnamed profile)'`.
    - `$shownOthers` is each remaining label made visible, joined with `', '`, with `profiles.defaults` written as `defaults`: both lines tell the user to apply and reset with `-Target` for each name they list, and `-Target` takes `defaults`, never `profiles.defaults`. `-Target` cannot name a profile with no name either, so each `(unnamed profile)` label is left out, and when one or more were, `any profile with no name (name it in settings.json first)` is added once, last. The It 'leaves a profile with no name out of the -Target advice, and says to name it first' pins it.
  - :2095: `"  Nothing was changed: '{0}' has colorScheme '{1}', which names no style tstyles lists, spelled exactly, case included."`
  - :2096: `"  The style '{0}' sets that colorScheme. If you chose it yourself, leave it: reset changes nothing on such a profile."`
  - After :2098, one DarkGray line:
    - with no `$others`: `"  The '{0}' scheme it leaves in settings.json is then unused: delete it by hand."`;
    - otherwise: `"  Do the same for {0}, then delete the '{1}' scheme from settings.json by hand."`.
  - :2100: `"  '{0}' carries no TerminalStyles style that reset can recognise -- nothing was changed."`
  - :2102: `"  Its colorScheme is '{0}', which names no style tstyles lists, spelled exactly, case included."`
  - Then, inside `if ($schemeName)`, set `$listed = Get-ListedStyleName -Name ([string]$schemeName)`. When it is not null, print in DarkGray. (Here it is never the exact name: that name would be owned.)
    - First, the hides line: `"  Your style '{0}' hides the bundled '{1}': the two names differ only in case."` It prints only when both hold:
      - `$inCase = [string]::Equals($listed, [string]$schemeName, [StringComparison]::OrdinalIgnoreCase)` is true;
      - a folder directly under `Join-Path $script:TStylesModuleRoot 'styles'` passes `Test-WTSchemeNameEqual` against the colorScheme.

      Find that folder with `Get-ChildItem -Directory -Force`, as Get-AvailableStyles does (tstyles.ps1:983). `Test-Path` would answer ignoring case on macOS and Windows.
    - Then `"  The style '{0}' {1}. If tstyles put it there, apply '{0}' with -Target '{2}', reset that profile, {3} delete the '{4}' scheme by hand."`:
      - {1} is `differs from it only in case` when `$inCase`, else `looks like it, but is spelled differently`;
      - {2} is the shown target;
      - {3} is `then`, or `do the same for <shownOthers>, then` when others wear the scheme.
- The sweep:
  - Delete `$shape`, `$allProfiles` and `$isWorn` (:2183-2191).
  - :2192 becomes `$stillUsed = @(Get-WTSchemeWearer -Settings $settings -Scheme ([string]$schemeName)).Count -gt 0`.
  - :2195 becomes `$settings.schemes = @(Get-WTSchemesWithout -Schemes $settings.schemes -Name ([string]$schemeName))`.
  - :2221 becomes `-not (@(Get-WTSchemeWearer -Settings $settings -Scheme $recordedSchemes).Count -gt 0)`.
  - Rewrite the comment at :2172-2182: the walk is Get-WTSchemeWearer's, and only the exact name goes.
- :2218: `$recordVouches = @($recordedSchemes | Where-Object { Test-WTSchemeNameEqual -A $_ -B ([string]$schemeName) }).Count -gt 0`.

`lib/deletestyle.ps1`:
- :410: `$held.Holder -eq 'entry' -and @($styleNames | Where-Object { Test-WTSchemeNameEqual -A $_ -B $held.EntryScheme }).Count -gt 0`.
- :412: the same against `$held.DefaultsScheme`.

`lib/submit.ps1`:
- :55: `($v -is [string]) -and (Test-WTSchemeNameEqual -A $v -B $Name)`.
- :258: `if (-not (Test-WTSchemeNameEqual -A "$($scheme.name)" -B $Name))`.

- [ ] **Step 4: Run them and watch them pass**

Run: the Step 2 command. Expected: `exit=0`.

- [ ] **Step 5: Messages, help, wiki and CHANGELOG**

The note's tails, the refusal's lines and :1941 are in Step 3. The words of the wearer variants and of the look-alike line are this plan's, because the spec gives only the rule. No help line states the colorScheme rule, and help.ps1:276-277 stays as the spec says.

`docs/wiki/Creating-a-Style.md`, replace :35-37 with:

```markdown
If you drop in a folder with the same name as a bundled theme, spelled
exactly the same, case included (e.g. `eva/`), your version wins —
useful for tweaking a bundled theme's prompt or palette without forking
the repo. A folder whose name differs only in case (`Eva/`) hides the
bundled theme too, because the list ignores case, but `tstyles reset`
then refuses a profile the bundled theme styled, and says why, unless
the bundled theme is the style you applied last.
```

Replace :60-66 with:

```markdown
- **scheme.json** must contain a `name`.
  See [Microsoft's docs](https://learn.microsoft.com/en-us/windows/terminal/customize-settings/color-schemes).
- **theme.json**'s `colorScheme` must name a style `tstyles` lists,
  normally the folder's own name, spelled exactly, case included, and
  scheme.json's `name` must be exactly the same. A profile finds the
  scheme by it, and `tstyles reset` knows a profile is styled by it.
  Otherwise nothing from `theme.json` is written to Windows Terminal, and
  the apply says how to fix it. A copy of `eva` kept in a folder `myeva`
  with both names `eva` still applies. A style for the catalogue uses its
  folder's name for both, which `tstyles submit` checks.
```

`CHANGELOG.md`, under [Unreleased] / ### Fixed, after Task 1's entry:

```markdown
- **tstyles tells your own colour scheme from a style's when the two names differ only in case.** Windows Terminal finds a scheme by its exact name, so `Forest` and `forest` are two schemes, but tstyles compared scheme names with `-eq`, `-ne`, `-contains` and a `@{}` table, all of which ignore case. So `tstyles reset` took a profile set to your own `Forest` for one the bundled `forest` styled: it stripped the profile's colour scheme, font, opacity, padding and the rest of what a style may set, and deleted your `Forest` scheme from `settings.json` when no other profile used that name. Applying `forest` replaced your `Forest` scheme with the style's, and Esc in the picker, the tuner or the creator took the two for one scheme. Every comparison of scheme names now goes through one ordinal rule, `Test-WTSchemeNameEqual`, which also tells apart names that only look alike, such as one holding an invisible soft hyphen: the ownership test reset and the apply share (`Test-TerminalStylesSchemeName`), the apply's scheme update, reset's removal of the scheme it leaves unused, Esc's undo, delete's check of which profile holds a style, and `tstyles submit`'s check of a style's two names. Reset also keeps a scheme that a profile uses through a light-and-dark pair or `unfocusedAppearance`, which it did not see before (`Get-WTSchemeWearer`). A scheme of yours spelled exactly like a style's name is still replaced when that style is applied. The apply now writes nothing from `theme.json` unless its `colorScheme` names a style tstyles lists, spelled exactly, and `scheme.json`'s `name` is that same name exactly: a different `name` left the profile naming a scheme nothing defined, beside one nothing used. This costs three things. A style you made whose names differ from its folder's only in case writes nothing until you correct them, and the apply says how. The tuner previews nothing for such a style. And `tstyles reset` refuses a profile an earlier release styled under such a name, or one that a bundled style styled and that a folder of yours, named in another case, now hides, unless the style applied last vouches for the name; it says that case counts and how to take the style off, which leaves the old scheme for you to delete from `settings.json` by hand.
```

- [ ] **Step 6: Existing tests**

The assertions that move were moved in Step 1, each because it pins a sentence or a rule that changed:
- Select-StyleThemeFields.Tests.ps1:198, and the calls at :29, :44, :63, :77, :84 and :93. Each call now passes `-SchemeName` equal to its colorScheme, so it keeps measuring its own rule. Without it, :89-96, which asserts only an absence, would pass while measuring nothing.
- Reset-FromRecords.Tests.ps1:132-136.
- Delete-Style.Tests.ps1:848, :851 and :988.

These stay unchanged and keep measuring:
- "carries no TerminalStyles style": Preview-Recovery-Writers.Tests.ps1:70; Reset-FromRecords.Tests.ps1:328, :334, :340 and :357; Delete-Style.Tests.ps1:1268, :1281 and :1346.
- Reset-FromRecords.Tests.ps1:96 and :162, which match the unchanged openings of :2096 and :2095.
- Reset-FromRecords.Tests.ps1:144. Nothing listed differs from `Campbell` only in case or look, so no "The style" line prints there.

The fixture sweep (spec, "Left to the builder") found that every fixture that merges into Windows Terminal writes scheme.json's name equal to its colorScheme. The mismatches never merge: Reset-FromRecords.Tests.ps1:262-263, Resolve-TuneSeed.Tests.ps1:54-56, Delete-Style.Tests.ps1's `-ThemeScheme` fixtures, and :1949, where the apply is mocked. If Step 7 shows a hold-back, fix the fixture or assert the hold-back. Never loosen the gate.

- [ ] **Step 7: Run this task's tests, then the full suite**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Get-WTSchemeWearer.Tests.ps1 tests/Select-StyleThemeFields.Tests.ps1 tests/Merge-StyleIntoSettings.Tests.ps1 tests/Undo-WTSettingsPreview.Tests.ps1 tests/Reset-StyleDirect.Tests.ps1 tests/Reset-FromRecords.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Style-Submit.Tests.ps1 tests/Preview-Recovery-Writers.Tests.ps1 tests/FilePreviewSession.Tests.ps1 tests/Background-Carryover.Tests.ps1 tests/Splat-Variables-Defined.Tests.ps1 2>&1 | tail -3`

The undo changed, and these fixtures hold `// mine`, so also run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester-ps51json.sh "$PWD" tests/FilePreviewSession.Tests.ps1 tests/Creator-Preview.Tests.ps1 tests/FilePreview-CommitBackup.Tests.ps1 2>&1 | tail -3`

Then run the full suite: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests 2>&1 | tail -3`

Expected: `exit=0` for all three.

No assertion depends on the file system's case rule:
- the hides tests list folders by enumeration;
- the record test ends the same whichever folder `Get-StyleDir` resolves `forest` to.

- [ ] **Step 8: Commit**

```bash
git add lib/wtsettings.ps1 lib/applystyle.ps1 lib/deletestyle.ps1 lib/submit.ps1 docs/wiki/Creating-a-Style.md CHANGELOG.md tests/Get-WTSchemeWearer.Tests.ps1 tests/Select-StyleThemeFields.Tests.ps1 tests/Merge-StyleIntoSettings.Tests.ps1 tests/Undo-WTSettingsPreview.Tests.ps1 tests/Reset-StyleDirect.Tests.ps1 tests/Reset-FromRecords.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Style-Submit.Tests.ps1
git commit -m "Compare colour scheme names exactly, as Windows Terminal does"
```

### Task 3 (T2): Esc keeps a scheme another profile wears

**Files:**
- Modify: `lib/wtsettings.ps1`, `Undo-WTSettingsPreview`: its doc (:1238-1257), the delete branch of its schemes loop (:1336-1340), and its result (:1349-1353). These line numbers are from 81dc10d. Task 2 inserts its helpers after `Get-WTProfileShape` (:557) and edits :1326 and :1337, so these lines move down: find them by their text.
- Modify: `lib/previewsession.ps1`:
  - `Restore-FilePreview`: its doc (:249-257), `$out` (:266), and its copy of the undo's lists (:305);
  - `Show-FilePreviewResult`: the 'restore/merged' arm (:577-583) and the 'restore/left' arm (:584-590).
- Modify: `docs/wiki/Scripting-and-Recovery.md` (:135-144).
- Modify: `CHANGELOG.md`, under [Unreleased] / `### Fixed` (:14), after the entries from Tasks 1 and 2.
- Test: `tests/Undo-WTSettingsPreview.Tests.ps1`: one It after :98.
- Test: `tests/FilePreviewSession.Tests.ps1`:
  - one assertion added to :130-133 and two to :135-152;
  - two Its after :152;
  - three Its after :380, in the Show-FilePreviewResult Describe.
- Test: `tests/Creator-Preview.Tests.ps1`: one row added to :110-117.
- Sandboxing: the fixtures already put the data root and settings.json under `$TestDrive` and mock `Get-StyleBundledBackground` (Undo :22-31, FilePreviewSession :26-72). The session takes its path as a parameter, so no code path here reaches `Find-WTSettingsPath` or `Confirm-Action`.

**Interfaces:**
- Consumes (Task 2): `Get-WTSchemeWearer -Settings <object> -Scheme <string[]>`, which returns `string[]`.
- Left as Task 2 wrote them: the undo's ordinal scheme table, and its remover, `Get-WTSchemesWithout -KeepNull`.
- Produces: `Undo-WTSettingsPreview -OriginalJson -PreviewJson -CurrentJson [-TargetName]` returns `@{ Text; Undone; Kept; Worn }`.
  - `Worn = @( @{ Scheme = <string>; By = <string[]> } )`.
  - It is `@()` when no scheme was kept because a profile wears it.
- Produces: `Restore-FilePreview`'s result always carries `Worn`.
  - It defaults to `@()`.
  - On the merge arm, 'merged' and 'left' alike, it holds the undo's `Worn`.
- Unchanged: `Complete-FilePreview`'s result does not get `Worn`.

**Spec rules in force:**
- Goal 5, first half: Esc never deletes a scheme that a profile wears.
- Decision 6: the undo asks `Get-WTSchemeWearer` and does no walk of its own (Anti-goal: a second walk over wearers). The copy that stays is the preview's.
- Anti-goal, no note where nothing happened: no line for a result with no `Worn`, and none when nothing wears the scheme.
- `Worn` lives on the result hashtable, never on `$c`. `$c`'s JSON is `Text`, which ends up in the user's file.
- Texts: the line has no tool word. The scheme name and the wearer names both go through `ConvertTo-VisibleText -SingleLine`, because both come from the user's file.
- Two departures from the spec. Enter keeps a worn scheme too, although spec :289 says Enter's outcome does not change: `Complete-FilePreview`'s changed path runs this undo before its merge (previewsession.ps1:434-445), so when the chosen style is not the one last previewed, or has nothing to write, a scheme a profile wears now stays instead of being deleted; the Enter It pins this. The new line says "uses it now" for one wearer and "use it now" for several, where spec :301 gives only "use".

- [ ] **Step 1: Write the failing tests**

In `tests/Undo-WTSettingsPreview.Tests.ps1`, after :98. This It uses the fixture's sandbox and probe style (:22-31), with an O of its own: the fixture's O has only PowerShell, and `$script:withCurrent` edits that one-profile P.

```powershell
It 'keeps a scheme the preview added that another profile wears now, and names the wearer' {
    $O2 = '{"profiles":{"list":[{"guid":"{a}","name":"PowerShell","colorScheme":"Campbell","font":{"face":"Consolas","size":11}},{"guid":"{b}","name":"Ubuntu","colorScheme":"Campbell"}]},"schemes":[{"name":"Campbell","background":"#0C0C0C"}]}'
    $P2 = Get-StylePreviewJson -OriginalJson $O2 -StyleDir $script:probe -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
    $named = { param($doc, [string]$Name) @($doc.profiles.list | Where-Object { "$($_.name)" -ceq $Name })[0] }
    $probeIn = { param($doc) @($doc.schemes | Where-Object { $null -ne $_ -and "$($_.name)" -ceq 'probe' }) }
    $c = ConvertFrom-JsoncText -Json $P2
    (& $named $c 'Ubuntu').colorScheme = 'probe'
    (& $named $c 'PowerShell').colorScheme | Should -BeExactly 'probe' -Because 'control: the preview is on the target'

    $u = Undo-WTSettingsPreview -OriginalJson $O2 -PreviewJson $P2 -CurrentJson ($c | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'

    $t = ConvertFrom-JsoncText -Json $u.Text
    $left = @(& $probeIn $t)
    $left.Count | Should -Be 1
    $fromP = @(& $probeIn (ConvertFrom-JsoncText -Json $P2))[0]
    ConvertTo-CanonicalJson $left[0] | Should -BeExactly (ConvertTo-CanonicalJson $fromP)
    (& $named $t 'PowerShell').colorScheme | Should -BeExactly 'Campbell'
    (& $named $t 'Ubuntu').colorScheme | Should -BeExactly 'probe'
    ($u.Undone -ccontains 'colorScheme') | Should -BeTrue
    ($u.Undone -ccontains 'schemes/probe') | Should -BeFalse
    ($u.Kept -ccontains 'schemes/probe') | Should -BeFalse
    (@($u.Worn | ForEach-Object { [string]$_.Scheme }) -join ',') | Should -BeExactly 'probe'
    (@($u.Worn | ForEach-Object { @($_.By) -join '+' }) -join ',') | Should -BeExactly 'Ubuntu'

    # Control, C0: P plus copyOnSelect. Nothing else wears probe, so it goes.
    $c0 = ConvertFrom-JsoncText -Json $P2
    $c0 | Add-Member -NotePropertyName copyOnSelect -NotePropertyValue $true
    $u0 = Undo-WTSettingsPreview -OriginalJson $O2 -PreviewJson $P2 -CurrentJson ($c0 | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
    @(& $probeIn (ConvertFrom-JsoncText -Json $u0.Text)).Count | Should -Be 0
    ($u0.Undone -ccontains 'schemes/probe') | Should -BeTrue
    (@($u0.Worn | ForEach-Object { [string]$_.Scheme }) -join ',') | Should -BeExactly ''
    # Two calls: the BeforeEach's $script:P (:33), which Pester counts in the It's scope (its Mock plugin
    # sets up the test's mock table at EachTestSetupStart, before BeforeEach runs), and P2.
    Should -Invoke Get-StyleBundledBackground -Scope It -Times 2 -Exactly
}
```

`Worn` is always checked by projecting it, never with `@($u.Worn).Count`. Today `Worn` is absent, and `@($null).Count` is 1.

In `tests/FilePreviewSession.Tests.ps1`:
- Add to :130-133: `(Restore-FilePreview -Session $null -End).ContainsKey('Worn') | Should -BeTrue`.
- Add to :135-152, which has no wearer and is now the control at the session level: `$r.ContainsKey('Worn') | Should -BeTrue` and `$r.Worn.Count | Should -Be 0`.
- After :152, two Its. Both open with these lines, written inline in each:

```powershell
$s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
# Meanwhile, by hand: a profile set to the previewed scheme.
$o = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:p))
$o.profiles.list = @($o.profiles.list) + [pscustomobject]@{ guid = '{u}'; name = 'Ubuntu'; colorScheme = 'probe' }
[System.IO.File]::WriteAllText($script:p, ($o | ConvertTo-Json -Depth 100), $script:enc)
```

```powershell
It 'Esc keeps a scheme the preview added that another profile wears now, and says who' {
    Mock Write-Host {}
    # ...the opening above...
    $r = Restore-FilePreview -Session $s -End
    $r.Status | Should -BeExactly 'merged'
    (@($r.Worn | ForEach-Object { [string]$_.Scheme }) -join ',') | Should -BeExactly 'probe'
    (@($r.Worn | ForEach-Object { @($_.By) -join '+' }) -join ',') | Should -BeExactly 'Ubuntu'
    $f = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:p))
    @($f.schemes | Where-Object { "$($_.name)" -ceq 'probe' }).Count | Should -Be 1
    (& $script:ps $f).colorScheme | Should -BeExactly 'Campbell'
    [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
    Show-FilePreviewResult -Result $r
    Should -Invoke Write-Host -Scope It -Times 1 -Exactly -ParameterFilter {
        [string]$Object -ceq "  Kept the colour scheme 'probe' the preview added: Ubuntu uses it now." -and $ForegroundColor -eq 'DarkGray' }
    Should -Invoke Get-StyleBundledBackground -Scope It -Times 1 -Exactly
}

It 'Enter on another style keeps the scheme the preview added that another profile wears now' {
    # ...the opening above...
    $p2 = $script:probe2
    $r = Complete-FilePreview -Session $s -Merge {
        param($b) Get-StylePreviewJson -OriginalJson $b -StyleDir $p2 -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false }
    $r.Status | Should -BeExactly 'merged'
    $f = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:p))
    ((@($f.schemes | ForEach-Object { [string]$_.name }) | Sort-Object) -join ',') | Should -BeExactly 'Campbell,probe,probe2'
    @($f.profiles.list | Where-Object { "$($_.name)" -ceq 'Ubuntu' })[0].colorScheme | Should -BeExactly 'probe'
    (& $script:ps $f).colorScheme | Should -BeExactly 'probe2'
    Should -Invoke Get-StyleBundledBackground -Scope It -Times 2 -Exactly
}
```

In the `Show-FilePreviewResult` Describe, whose BeforeEach mocks Write-Host (:367), after :380:

```powershell
It 'names each scheme Esc kept, and who wears it: <label>' -ForEach @(
    @{ label = 'one wearer'; worn = @(@{ Scheme = 'probe'; By = @('Ubuntu') })
       line = "  Kept the colour scheme 'probe' the preview added: Ubuntu uses it now." }
    @{ label = 'two wearers'; worn = @(@{ Scheme = 'probe'; By = @('profiles.defaults', 'Ubuntu') })
       line = "  Kept the colour scheme 'probe' the preview added: profiles.defaults, Ubuntu use it now." }
    @{ label = 'a name holding an escape'; worn = @(@{ Scheme = 'probe'; By = @('Ub' + [char]27 + '[31mu') })
       line = "  Kept the colour scheme 'probe' the preview added: Ub\x1b[31mu uses it now." }
) {
    Show-FilePreviewResult -Result @{ Event = 'restore'; Status = 'merged'; Kind = 'WindowsTerminal'; By = 'picker'; Kept = @(); Worn = $worn }
    Should -Invoke Write-Host -Scope It -Times 1 -Exactly -ParameterFilter { [string]$Object -ceq $line -and $ForegroundColor -eq 'DarkGray' }
    Should -Invoke Write-Host -Scope It -Times 3 -Exactly   # the two Yellow lines, and this one
}

It 'prints no kept-scheme line when Esc kept none: <label>' -ForEach @(
    @{ label = 'no Worn key';   r = @{ Event = 'restore'; Status = 'merged'; Kind = 'WindowsTerminal'; By = 'picker'; Kept = @('opacity') } }
    @{ label = 'an empty Worn'; r = @{ Event = 'restore'; Status = 'merged'; Kind = 'WindowsTerminal'; By = 'picker'; Kept = @('opacity'); Worn = @() } }
) {
    Show-FilePreviewResult -Result $r
    Should -Invoke Write-Host -Scope It -Times 3 -Exactly   # the two Yellow lines and the Kept line
    Should -Invoke Write-Host -Scope It -Times 0 -Exactly -ParameterFilter { ([string]$Object).Contains('Kept the colour scheme') }
}

It 'names the scheme Esc kept when the restore left the file as it is' {
    Show-FilePreviewResult -Result @{ Event = 'restore'; Status = 'left'; Kind = 'WindowsTerminal'; By = 'picker'; Kept = @(); Worn = @(@{ Scheme = 'probe'; By = @('Ubuntu') }) }
    Should -Invoke Write-Host -Scope It -Times 1 -Exactly -ParameterFilter { [string]$Object -ceq "  Kept the colour scheme 'probe' the preview added: Ubuntu uses it now." -and $ForegroundColor -eq 'DarkGray' }
    Should -Invoke Write-Host -Scope It -Times 2 -Exactly   # the 'left' line, and this one
}
```

In `tests/Creator-Preview.Tests.ps1`, add this row to :110-117. The existing "no 'picker'" check (:120) then covers the new line:

```powershell
@{ label = 'a scheme kept on Esc'; r = @{ Event = 'restore'; Status = 'merged'; Kind = 'WindowsTerminal'; By = 'creator'; Worn = @(@{ Scheme = 'tstyles create'; By = @('Ubuntu') }) }; text = "  Kept the colour scheme 'tstyles create' the preview added: Ubuntu uses it now." }
```

Review Focus 3, in `tests/Undo-WTSettingsPreview.Tests.ps1`, after "puts back the base scheme the tuner's scratch preview wrote over" (:83-98). It passes today and must still pass after this task: the wearer check covers only a scheme the preview added, never one it wrote over.

```powershell
It "puts back the base scheme the tuner's scratch preview wrote over, while another profile wears it" {
    $O2 = '{"profiles":{"list":[{"guid":"{a}","name":"PowerShell","colorScheme":"eva"},{"guid":"{b}","name":"Ubuntu","colorScheme":"eva"}]},"schemes":[{"name":"eva","background":"#000000"}]}'
    $scratch = Join-Path $script:TStylesDataRoot 'scratch/eva'
    [void][System.IO.Directory]::CreateDirectory($scratch)
    [System.IO.File]::WriteAllText((Join-Path $scratch 'scheme.json'), '{"name":"eva","background":"#222222"}')
    [System.IO.File]::WriteAllText((Join-Path $scratch 'theme.json'), '{"colorScheme":"eva","opacity":70}')
    $P2 = Get-StylePreviewJson -OriginalJson $O2 -StyleDir $scratch -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
    $o = $P2 | ConvertFrom-Json; $o | Add-Member -NotePropertyName copyOnSelect -NotePropertyValue $true
    $u = Undo-WTSettingsPreview -OriginalJson $O2 -PreviewJson $P2 -CurrentJson ($o | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
    $eva = @(($u.Text | ConvertFrom-Json).schemes | Where-Object { [string]$_.name -ceq 'eva' })
    $eva.Count | Should -Be 1
    ConvertTo-CanonicalJson $eva[0] | Should -BeExactly (ConvertTo-CanonicalJson @(($O2 | ConvertFrom-Json).schemes)[0])
    ($u.Undone -ccontains 'schemes/eva') | Should -BeTrue
    (@($u.Worn | ForEach-Object { [string]$_.Scheme }) -join ',') | Should -BeExactly ''
}
```

- [ ] **Step 2: Run them and watch them fail**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Undo-WTSettingsPreview.Tests.ps1 tests/FilePreviewSession.Tests.ps1 tests/Creator-Preview.Tests.ps1 2>&1 | tail -3`, then `sed 's/\x1b\[[0-9;]*m//g' <log> | grep -E '^\s*\[-\]|Tests Passed'`.

Expected: `exit=1`. These fail:
- The Undo It, at `$left.Count` ("Expected 1, but got 0"): the undo deletes probe.
- The Esc It, at the Worn projection: '' where 'probe' is expected.
- :130-133 and :135-152, at `ContainsKey('Worn')` ("Expected $true, but got $false").
- The Enter It: the schemes are 'Campbell,probe2'.
- The three rows of 'names each scheme...', and the creator row: Write-Host with that line was called 0 times.
- The 'restore/left' It: Write-Host with that line was called 0 times.

The two guard rows pass today, and so does every existing It. The guard rows are there so that the `@($null)` of a result with no Worn cannot print a blank line later.

- [ ] **Step 3: Implement**
- **`Undo-WTSettingsPreview`.**
  - Add `$worn = [System.Collections.Generic.List[object]]::new()` beside `$undone` and `$kept` (:1270-1271).
  - Return `Worn = $worn.ToArray()`, using ToArray for the pwsh 7.7 reason at wtsettings.ps1:332-333.
  - The target pass (:1305-1310) and the defaults pass (:1312-1323) already run before the schemes (:1325). So "first puts the target and defaults back" needs no reordering: the wearer question goes to `$c` as those passes left it, and the target's own colorScheme, already put back, does not count.
  - Guard only the case of a scheme the preview added. A scheme the original had still goes back to the original. Inside `if ($cv -ceq $pv) {`, before Task 2's remover:

    ```powershell
    if (-not $so.ContainsKey($n)) {
        $by = @(Get-WTSchemeWearer -Settings $c -Scheme $n)
        if ($by.Count -gt 0) { $worn.Add(@{ Scheme = $n; By = [string[]]$by }); continue }
    }
    ```

    A worn scheme goes in neither Undone nor Kept. Kept's line says "they changed after the preview wrote them", which is false here.
  - Doc: the SYNOPSIS ends "Returns @{ Text; Undone; Kept; Worn }." Before "Values compare through ConvertTo-CanonicalJson." add: "Schemes come last, so the file they are judged in already has the target and profiles.defaults put back. A scheme the preview added, which the file still holds as the preview wrote it, goes only when Get-WTSchemeWearer finds nothing there wearing it. Otherwise it stays as the preview wrote it, in neither Undone nor Kept, and Worn names it and its wearers, @{ Scheme; By }. Deleting it left a profile set to it meanwhile naming a scheme that was gone, which Windows Terminal showed in its default colours."
- **`Restore-FilePreview`.**
  - Add `Worn = @()` to `$out` (:266).
  - Add `$out.Worn = @($u.Worn)` beside `$out.Kept` (:305), so that 'left' carries it too.
  - Doc, the 'merged' entry (:252-253): "...taken out of it as it is now; Kept names a key changed again, and Worn a scheme the preview added that a profile wears now, which stayed. Worn is on every result, @() unless the undo kept a scheme."
- **`Show-FilePreviewResult`, 'restore/merged' and 'restore/left'.** After the Kept line in 'restore/merged', and after the settings.json line in 'restore/left' (WezTerm's result carries no Worn), with the existing lines unchanged:

  ```powershell
  # A result without Worn gives @($null): filtered.
  foreach ($w in @($Result.Worn | Where-Object { $null -ne $_ })) {
      $wearers = @($w.By | ForEach-Object { ConvertTo-VisibleText -Text ([string]$_) -SingleLine })
      $verb = if ($wearers.Count -eq 1) { 'uses' } else { 'use' }
      Write-Host ("  Kept the colour scheme '" + (ConvertTo-VisibleText -Text ([string]$w.Scheme) -SingleLine) +
                  "' the preview added: " + ($wearers -join ', ') + ' ' + $verb + ' it now.') -ForegroundColor DarkGray
  }
  ```

- `Complete-FilePreview` does not change. Its undo (:436-440) gets the new rule, and its merge then re-adds a scheme the chosen style writes (the upsert at wtsettings.ps1:1424 removes and appends). Its 'commit/merged' sentence (:601-603) is true once a worn scheme stays.

- [ ] **Step 4: Run them and watch them pass**

Run: the Step 2 command.
Expected: `exit=0`.

- [ ] **Step 5: Messages, wiki and CHANGELOG**
- The Esc line is the one in Step 3. The picker's Esc, the tuner's and the creator's Esc and saves (tune.ps1:1711, creator.ps1:584), and the picker's mid-session put-back print it through the same two arms.
- `docs/wiki/Scripting-and-Recovery.md`: in :135-144, after "is left as it is, and named." (:142), insert the sentence below, and rewrap the lines after it: "A colour scheme the preview added stays if a profile uses it by then, such as one you set to it by hand meanwhile, so that profile keeps its colours; Esc names the profiles that use it."
- `CHANGELOG.md`, under [Unreleased] / `### Fixed`:

  "- **Esc no longer deletes a colour scheme another profile has started to use.** When `settings.json` changed while the picker, the tuner or the creator was open, Esc took the preview back out of the file as it is now (`Undo-WTSettingsPreview`). It removed the colour scheme the preview had added whenever the file still held it as the preview wrote it, without asking whether anything used it. A profile set to that scheme meanwhile, by hand or by another tool, was left naming a scheme that was gone, and Windows Terminal showed it in its default colours, under "The change is kept." Enter takes the preview out the same way before it merges the chosen style, so it lost the scheme too when the chosen style was not the one last previewed. That happens whenever the highlight moved after the file changed, because no preview is written into a file that changed. It also happened when the chosen style had nothing to write to `settings.json`. The undo now removes such a scheme only when `Get-WTSchemeWearer`, the walk reset's sweep uses, finds nothing wearing it once the target profile and `profiles.defaults` are put back. Otherwise the preview's copy stays, and Esc, and the tuner's and the creator's saves, say which profiles use it (`Kept the colour scheme 'eva' the preview added: Ubuntu uses it now.`)."

- [ ] **Step 6: Move the existing tests that pin what changed**

None needs to move. No test pins a sentence this task changes: the 'restore/merged' arm keeps its two Yellow lines and its Kept line word for word, and the 'restore/left' arm its one line. No existing assertion meets the changed behaviour either:
- FilePreviewSession.Tests.ps1:135-152 adds a profile with no scheme, so probe still goes and the schemes end as 'Campbell'.
- :168-182 (Enter on probe2, nothing on probe) still ends 'Campbell,probe2'.
- :208-220 changed probe, so probe is in Kept, as before.
- Undo-WTSettingsPreview.Tests.ps1:44-59 (nothing else on probe) and :83-98 (a scheme O had, so the put-back branch) are unchanged.
- FilePreview-CommitBackup.Tests.ps1:197-219 still finds no "The change is kept" on a 'done' commit.
- The result rows without Worn, at FilePreviewSession.Tests.ps1:373 and Creator-Preview.Tests.ps1:113, print no new line, which the guard It pins.

The audit trace says the same (batch-02-understand.json, s04-8 testsToChange: "None fails").

- [ ] **Step 7: Run this task's tests, then the whole suite**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Undo-WTSettingsPreview.Tests.ps1 tests/FilePreviewSession.Tests.ps1 tests/Creator-Preview.Tests.ps1 tests/FilePreview-CommitBackup.Tests.ps1 tests/Restore-TuneBaseLook.Tests.ps1 tests/Preview-Recovery-Writers.Tests.ps1 tests/Get-WTSchemeWearer.Tests.ps1 tests/WTSettings-KeptCopy-Docs.Tests.ps1 2>&1 | tail -3`

Then, because the FilePreviewSession, Creator-Preview and FilePreview-CommitBackup fixtures hold `// mine`: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester-ps51json.sh "$PWD" tests/FilePreviewSession.Tests.ps1 tests/Creator-Preview.Tests.ps1 tests/FilePreview-CommitBackup.Tests.ps1 2>&1 | tail -3`

Then: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests 2>&1 | tail -3`

Expected: `exit=0` for all three.

- [ ] **Step 8: Commit**

```bash
git add lib/wtsettings.ps1 lib/previewsession.ps1 docs/wiki/Scripting-and-Recovery.md CHANGELOG.md tests/Undo-WTSettingsPreview.Tests.ps1 tests/FilePreviewSession.Tests.ps1 tests/Creator-Preview.Tests.ps1
git commit -m "Keep the colour scheme a preview added when Esc finds another profile wearing it"
```

### Task 4 (T3): The undo and Enter find a renamed profile by guid

**Files:**
- Modify: `lib/wtsettings.ps1`:
  - add `Find-WTProfileAgain` after `Resolve-WTProfileTarget` (:634-752), before `Get-WTTargetNotFoundMessage` (:754);
  - in `Undo-WTSettingsPreview`, change its doc (:1246-1247) and its target lookup (:1308-1309).
  These line numbers are from 81dc10d. Tasks 2 and 3 insert lines above the undo, so find these by their text.
- Modify: `lib/picker.ps1`: add `Complete-PickerSettingsCommit` after `Get-StylePreviewJson` (:300-351).
- Modify: `tstyles.ps1`: Enter's commit, its comment and its call (:2472-2482).
  - `$pickedDir` (:2477) stays, because :2501 reads it.
  - The failed branch (:2484-2497) is reused as it is.
- Modify: `docs/wiki/Scripting-and-Recovery.md` (:135-144).
- Modify: `CHANGELOG.md`, under [Unreleased] / `### Fixed` (:14), after the entries of Tasks 1-3.
- Test: `tests/Undo-WTSettingsPreview.Tests.ps1`:
  - two Its and a Context after the last It (:100-106), inside the Describe's InModuleScope;
  - a new Describe 'Find-WTProfileAgain' at the end of the file.
- Test: `tests/Preview-KeptCopy-Wiring.Tests.ps1`: replace :125-132.
- Test: `tests/FilePreviewSession.Tests.ps1`: one It in `Describe 'a Windows Terminal preview session'`, after the two Its Task 3 adds after :152 (Review Focus 5).
- Sandboxing:
  - The Undo fixture (:22-42) points the data root, and with it the preview records, at `$TestDrive`, and mocks `Get-StyleBundledBackground`.
  - The settings file is a path under that root, handed to the session as a parameter, so nothing reaches `Find-WTSettingsPath` or `Confirm-Action`.
  - Each block that sets `$env:WT_PROFILE_ID` saves it in BeforeEach and restores it in AfterEach.

**Interfaces:**
- Consumes:
  - `Resolve-WTProfileTarget`, `Get-WTProfileShape`, `Complete-FilePreview -Session -Merge -BeforeChange`, `Get-StylePreviewJson`, `ConvertFrom-JsoncText` and `ConvertTo-VisibleText -SingleLine`;
  - from Task 3: the undo keeps a scheme that a profile still wears, and names it in `Worn`.
- Produces: `Find-WTProfileAgain -Original <object> -Current <object> -TargetName <string>`. It returns `Resolve-WTProfileTarget`'s shape, `{ Ok; Entry; IsDefaults; Available; DefaultsNotObject; Ambiguous; TieBreak }`, for the profile in `-Current`.
- Produces: `Complete-PickerSettingsCommit -Session <object> -BeforeChange <scriptblock> -StyleDir <string> -TargetName <string> -BackgroundImage <string> -BackgroundImageProvided <bool>`. It returns `Complete-FilePreview`'s result.
  - `-BeforeChange` is a `[scriptblock]`, where spec :341 says `<string>`: `Complete-FilePreview` declares `[scriptblock]$BeforeChange` (previewsession.ps1:390) and calls it (:416), and the picker passes the scriptblock `$backupFoundFile` (tstyles.ps1:2006-2009), so a string would fail to bind there, outside its try, and every Enter would throw.
  - Task 5 adds `.Report` to its result, the hashtable its merge filled; it adds no `-Report` parameter.
- Unchanged:
  - `Resolve-WTProfileTarget` still matches names ignoring case (:710; Non-goal).
  - `Merge-StyleIntoSettings` keeps its own lookup, which is still the only one that decides where a style goes.
  - The late commit (:2754-2758) has no -Merge, so it gets no check.

**Spec rules in force:**
- Goal 5 (second half) and Decision 6:
  - the target is found by the original entry's guid when it has one, and then never by its name;
  - a target with no guid is found by name;
  - Enter does the same, or refuses.
- Anti-goals:
  - one lookup, which both the undo and Enter call;
  - no "Style applied" when nothing was styled;
  - each reason is true wherever it prints: spec :344's one reason ("the profile '<name>' was renamed or removed while the picker was open") is false when the profile kept its name and a namesake now wins the tie-break, so Enter has three reasons, A, B and C in Step 3, one per case.
- A guid that `-Original` already gives to two profiles counts as no guid, so the target is found by name as today, where spec :339 would return `Ok = $false`: `Complete-FilePreview`'s unchanged path runs `-Merge` over the file as it was found (previewsession.ps1:421-426), so under the spec's rule every Enter on such a file would fail.

- [ ] **Step 1: Write the failing tests**

In `tests/Undo-WTSettingsPreview.Tests.ps1`, after the It at :100-106 (Task 3's It moves it down):

```powershell
It 'puts a profile renamed since the preview back by its guid, and drops the scheme nothing wears now' {
    $c = ConvertFrom-JsoncText -Json $script:P
    @($c.profiles.list)[0].name = 'PS7'
    @($c.profiles.list)[0].colorScheme | Should -BeExactly 'probe' -Because 'control: the preview is on PS7'
    $u = Undo-WTSettingsPreview -OriginalJson $script:O -PreviewJson $script:P -CurrentJson ($c | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
    $t = ConvertFrom-JsoncText -Json $u.Text
    (@($t.profiles.list | ForEach-Object { [string]$_.name }) -join ',') | Should -BeExactly 'PS7'
    $e = @($t.profiles.list)[0]
    $e.colorScheme | Should -BeExactly 'Campbell'
    @($e.PSObject.Properties.Match('opacity')).Count | Should -Be 0
    $e.font.face | Should -BeExactly 'Consolas'
    ($u.Undone -ccontains 'colorScheme') | Should -BeTrue
    (@($t.schemes | ForEach-Object { [string]$_.name }) -join ',') | Should -BeExactly 'Campbell'
    Should -Invoke Get-StyleBundledBackground -Scope It -Times 1 -Exactly   # the BeforeEach's $script:P
}

It 'finds a profile with no guid by its name, and only by its name' {
    $O3 = $script:O.Replace('"guid":"{a}",', '')
    $P3 = Get-StylePreviewJson -OriginalJson $O3 -StyleDir $script:probe -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
    $c = ConvertFrom-JsoncText -Json $P3
    $c | Add-Member -NotePropertyName copyOnSelect -NotePropertyValue $true
    $u = Undo-WTSettingsPreview -OriginalJson $O3 -PreviewJson $P3 -CurrentJson ($c | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
    @((ConvertFrom-JsoncText -Json $u.Text).profiles.list)[0].colorScheme | Should -BeExactly 'Campbell'
    ($u.Undone -ccontains 'colorScheme') | Should -BeTrue
    # Renamed, it cannot be told from a new profile: it is left as it is, and the scheme it wears stays (Task 3).
    $c2 = ConvertFrom-JsoncText -Json $P3
    @($c2.profiles.list)[0].name = 'PS7'
    $u2 = Undo-WTSettingsPreview -OriginalJson $O3 -PreviewJson $P3 -CurrentJson ($c2 | ConvertTo-Json -Depth 100) -TargetName 'PowerShell'
    @((ConvertFrom-JsoncText -Json $u2.Text).profiles.list)[0].colorScheme | Should -BeExactly 'probe'
    (@($u2.Worn | ForEach-Object { @($_.By) -join '+' }) -join ',') | Should -BeExactly 'PS7'
    Should -Invoke Get-StyleBundledBackground -Scope It -Times 2 -Exactly
}
```

Then the Context, in the same InModuleScope. It inherits the fixture: the sandbox, `$script:probe`, the mock, and `$script:P`, which the Its count as one call. Its file holds `// mine`, for the ps51json run:

```powershell
Context "the picker's Enter after its profile changed (Complete-PickerSettingsCommit)" {
    $ps   = '{"guid":"{a}","name":"PowerShell","colorScheme":"Campbell"}'   # row data, read at discovery
    $pwsh = '{"guid":"{b}","name":"pwsh","colorScheme":"Campbell"}'
    BeforeEach {
        $script:savedWtId = $env:WT_PROFILE_ID
        $env:WT_PROFILE_ID = '{z}'   # names no profile, so the file order breaks a tie
        $script:f = Join-Path $script:TStylesDataRoot 'settings.json'
        $script:probe2 = Join-Path (Join-Path $script:TStylesDataRoot 'styles') 'probe2'
        [void][System.IO.Directory]::CreateDirectory($script:probe2)
        [System.IO.File]::WriteAllText((Join-Path $script:probe2 'scheme.json'), '{"name":"probe2","background":"#202020"}')
        [System.IO.File]::WriteAllText((Join-Path $script:probe2 'theme.json'), '{"colorScheme":"probe2","opacity":70}')
        $script:handed = [System.Collections.Generic.List[string]]::new()
        # The session opens on the file, previews probe on PowerShell, then another program edits the file.
        $script:openAndEdit = {
            param([string]$List, [scriptblock]$Edit)
            [System.IO.File]::WriteAllText($script:f, "{`n  // mine`n" + '"profiles":{"list":[' + $List + ']},"schemes":[{"name":"Campbell","background":"#0C0C0C"}]}')
            $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:f -By picker -TargetName 'PowerShell'
            $pv = Get-StylePreviewJson -OriginalJson $s.OriginalText -StyleDir $script:probe -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
            Write-FilePreview -Session $s -Text $pv | Should -BeExactly 'written'
            $d = ConvertFrom-JsoncText -Json $pv
            & $Edit $d
            [System.IO.File]::WriteAllText($script:f, ($d | ConvertTo-Json -Depth 100))
            $s
        }
        $script:enter = {
            param($s)
            Complete-PickerSettingsCommit -Session $s -BeforeChange { param($From, $Report) $script:handed.Add([string]$From) } `
                -StyleDir $script:probe2 -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
        }
    }
    AfterEach { $env:WT_PROFILE_ID = $script:savedWtId }

    It 'styles the profile under the name it has now: <Case>' -ForEach @(
        @{ Case = 'renamed'; List = $ps; Edit = { param($d) @($d.profiles.list)[0].name = 'PS7' }; Names = 'PS7'; Schemes = 'probe2' }
        @{ Case = 'renamed to the name of a profile after it, ignoring case'; List = "$ps,$pwsh"
           Edit = { param($d) @($d.profiles.list)[0].name = 'PWSH' }; Names = 'PWSH,pwsh'; Schemes = 'probe2,Campbell' }
    ) {
        $s = & $script:openAndEdit $List $Edit
        $r = & $script:enter $s
        $r.Status | Should -BeExactly 'merged'
        $t = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:f))
        (@($t.profiles.list | ForEach-Object { [string]$_.name }) -join ',') | Should -BeExactly $Names
        (@($t.profiles.list | ForEach-Object { [string]$_.colorScheme }) -join ',') | Should -BeExactly $Schemes
        ((@($t.schemes | ForEach-Object { [string]$_.name }) | Sort-Object) -join ',') | Should -BeExactly 'Campbell,probe2'
        ($script:handed -join ',') | Should -BeExactly (Get-FilePreviewRecordPath -Kind WindowsTerminal -Path $script:f).Original
        Should -Invoke Get-StyleBundledBackground -Scope It -Times 3 -Exactly   # $script:P, the preview, Enter's merge
    }

    It 'writes nothing, and says why, when <Case>' -ForEach @(
        @{ Case = 'it was renamed to the name of a profile before it, ignoring case'; List = "$pwsh,$ps"
           Edit = { param($d) @($d.profiles.list)[1].name = 'PWSH' }
           Reason = "the profile 'PowerShell' is named 'PWSH' now, and a style applied by that name would land on another profile" }
        @{ Case = 'it was removed and a new profile took its name'; List = $ps
           Edit = { param($d) $d.profiles.list = @([pscustomobject]@{ guid = '{c}'; name = 'PowerShell'; colorScheme = 'Campbell' }) }
           Reason = "the profile 'PowerShell' was renamed or removed while the picker was open, or another profile now has its guid" }
        @{ Case = 'another profile was given its guid'; List = $ps
           Edit = { param($d) $d.profiles.list = @(@($d.profiles.list)[0], [pscustomobject]@{ guid = '{a}'; name = 'Copy'; colorScheme = 'Campbell' }) }
           Reason = "the profile 'PowerShell' was renamed or removed while the picker was open, or another profile now has its guid" }
        @{ Case = 'a profile of the same name moved ahead of it'; List = $ps + ',' + $ps.Replace('{a}', '{b}')
           Edit = { param($d) $d.profiles.list = @(@($d.profiles.list)[1], @($d.profiles.list)[0]) }
           Reason = "a style applied by the name 'PowerShell' would land on another profile now" }
    ) {
        $s = & $script:openAndEdit $List $Edit
        $edited = [System.IO.File]::ReadAllText($script:f)
        $r = & $script:enter $s
        $r.Status | Should -BeExactly 'failed'
        $r.Reason | Should -BeExactly $Reason
        [System.IO.File]::ReadAllText($script:f) | Should -BeExactly $edited
        $script:handed.Count | Should -Be 0
        # The picker's failed branch (tstyles.ps1:2484-2497) prints this, then "Nothing was applied."
        Mock Write-Host {}
        $r.Style = 'probe2'
        Show-FilePreviewResult -Result $r
        Should -Invoke Write-Host -Scope It -Times 1 -Exactly -ParameterFilter {
            [string]$Object -ceq ("  Could not write 'probe2' into " + $script:f + ': ' + $Reason) -and $ForegroundColor -eq 'Yellow' }
        Should -Invoke Write-Host -Scope It -Times 1 -Exactly
        # That branch's put-back uses the same lookup to find the profile the preview was written to.
        # Where another profile now carries its guid, that lookup finds neither: the put-back leaves
        # PowerShell as the preview wrote it, Task 3 keeps probe because PowerShell wears it, and
        # nothing is undone, so the restore says 'left'.
        $dup = [int]($Case -ceq 'another profile was given its guid')
        (Restore-FilePreview -Session $s -End).Status | Should -BeExactly (@('merged', 'left')[$dup])
        $t = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:f))
        ((@($t.profiles.list | ForEach-Object { [string]$_.colorScheme }) | Sort-Object -Unique) -join ',') | Should -BeExactly (@('Campbell', 'Campbell,probe')[$dup])
        Should -Invoke Get-StyleBundledBackground -Scope It -Times 2 -Exactly   # Enter's block threw before any merge
    }
}
```

At the end of the file:

```powershell
Describe 'Find-WTProfileAgain' {
    InModuleScope TerminalStyles {
        BeforeEach { $script:savedWtId = $env:WT_PROFILE_ID }
        AfterEach  { $env:WT_PROFILE_ID = $script:savedWtId }

        It '<Case>' -ForEach @(
            @{ Case = 'follows a rename by guid'; Session = ''; Was = '{"guid":"{a}","name":"PowerShell"}'; Now = '{"guid":"{a}","name":"PS7"}'; Found = '{"guid":"{a}","name":"PS7"}' }
            @{ Case = 'compares guids ignoring case'; Session = ''; Was = '{"guid":"{a}","name":"PowerShell"}'; Now = '{"guid":"{A}","name":"PS7"}'; Found = '{"guid":"{A}","name":"PS7"}' }
            @{ Case = 'never takes a profile that only shares the name'; Session = ''; Was = '{"guid":"{a}","name":"PowerShell"}'; Now = '{"guid":"{c}","name":"PowerShell"}'; Found = 'null' }
            @{ Case = 'refuses a guid two profiles carry now'; Session = ''; Was = '{"guid":"{a}","name":"PowerShell"}'; Now = '{"guid":"{a}","name":"PowerShell"},{"guid":"{a}","name":"PS7"}'; Found = 'null' }
            @{ Case = 'finds a profile with no guid by its name, ignoring case as today'; Session = ''; Was = '{"name":"PowerShell"}'; Now = '{"name":"POWERSHELL","x":1}'; Found = '{"name":"POWERSHELL","x":1}' }
            @{ Case = 'loses a profile with no guid once it is renamed'; Session = ''; Was = '{"name":"PowerShell"}'; Now = '{"name":"PS7"}'; Found = 'null' }
            @{ Case = 'follows the profile the session tie-break chose in -Original'; Session = '{b}'
               Was = '{"guid":"{a}","name":"PowerShell"},{"guid":"{b}","name":"PowerShell"}'; Now = '{"guid":"{a}","name":"PowerShell"},{"guid":"{b}","name":"Mine"}'; Found = '{"guid":"{b}","name":"Mine"}' }
            @{ Case = 'goes by name for a guid -Original already gave to two profiles'; Session = ''
               Was = '{"guid":"{a}","name":"PowerShell"},{"guid":"{a}","name":"Copy"}'; Now = '{"guid":"{a}","name":"PowerShell","x":1},{"guid":"{a}","name":"Copy"}'; Found = '{"guid":"{a}","name":"PowerShell","x":1}' }
        ) {
            $env:WT_PROFILE_ID = $Session
            $doc = { param([string]$List) ConvertFrom-JsoncText -Json ('{"profiles":{"list":[' + $List + ']}}') }
            $r = Find-WTProfileAgain -Original (& $doc $Was) -Current (& $doc $Now) -TargetName 'PowerShell'
            ConvertTo-CanonicalJson $r.Entry | Should -BeExactly $Found
            $r.Ok | Should -Be ($Found -cne 'null')
            $r.IsDefaults | Should -BeFalse
        }

        It 'follows a rename in the legacy flat profiles array' {
            $r = Find-WTProfileAgain -Original (ConvertFrom-JsoncText -Json '{"profiles":[{"guid":"{a}","name":"PowerShell"}]}') `
                -Current (ConvertFrom-JsoncText -Json '{"profiles":[{"guid":"{a}","name":"PS7"}]}') -TargetName 'PowerShell'
            ConvertTo-CanonicalJson $r.Entry | Should -BeExactly '{"guid":"{a}","name":"PS7"}'
        }

        It 'answers defaults with the defaults block of -Current' {
            $r = Find-WTProfileAgain -Original (ConvertFrom-JsoncText -Json '{"profiles":{"defaults":{"x":1},"list":[]}}') `
                -Current (ConvertFrom-JsoncText -Json '{"profiles":{"defaults":{"x":2},"list":[]}}') -TargetName 'defaults'
            ($r.Ok -and $r.IsDefaults) | Should -BeTrue
            ConvertTo-CanonicalJson $r.Entry | Should -BeExactly '{"x":2}'
        }
    }
}
```

In `tests/Preview-KeptCopy-Wiring.Tests.ps1`, replace :125-132. Enter's call moves into the lib function, so the picker keeps one `Complete-FilePreview` call on `$settingsSession`: the late commit, which :209-224 still finds.

```powershell
It 'both commits of its settings.json session are handed the hook' {
    $enter = @(& $script:callsTo $script:pickerAst 'Complete-PickerSettingsCommit' | Where-Object {
        $s = & $script:argOf $_ 'Session'; $s -and $s.Extent.Text -eq '$settingsSession' })
    $enter.Count | Should -Be 1 -Because 'Enter commits through the lib function its tests drive'
    $script:sessionCommits.Count | Should -Be 1 -Because 'the finally after an error between Enter and the commit'
    foreach ($c in @($script:sessionCommits) + $enter) {
        $hook = & $script:argOf $c 'BeforeChange'
        $hook | Should -Not -BeNullOrEmpty -Because $c.Extent.Text
        $hook.Extent.Text | Should -BeExactly '$backupFoundFile' -Because $c.Extent.Text
    }
    $want = [ordered]@{ StyleDir = '$pickedDir'; TargetName = '$Target'; BackgroundImage = '$BackgroundImage'; BackgroundImageProvided = '$bgProvided' }
    foreach ($k in $want.Keys) { (& $script:argOf $enter[0] $k).Extent.Text | Should -BeExactly $want[$k] -Because $k }
}
```

Review Focus 5, end to end: in `tests/FilePreviewSession.Tests.ps1`, in `Describe 'a Windows Terminal preview session'`, after the two Its Task 3 adds after :152, on that Describe's sandbox (:26-72). In the Step 2 run, with Task 3 built, it fails at `$r.Status`: 'left' where 'merged' is expected. The undo looks for 'PowerShell' by name and does not find it, so it puts nothing back on PS7, and Task 3 keeps probe because PS7 wears it: nothing is undone.

```powershell
It 'Esc takes the preview off a profile renamed while the session was open, found by its guid' {
    $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
    Write-FilePreview -Session $s -Text (& $script:previewOf $s.OriginalText $script:probe) | Should -Be 'written'
    $o = & $script:read
    @($o.profiles.list)[0].name = 'PS7'
    @($o.profiles.list)[0].colorScheme | Should -BeExactly 'probe' -Because 'the premise: the preview is on the profile now named PS7'
    [System.IO.File]::WriteAllText($script:p, ($o | ConvertTo-Json -Depth 100), $script:enc)

    $r = Restore-FilePreview -Session $s -End

    $r.Status | Should -BeExactly 'merged'
    $t = & $script:read
    $e = @($t.profiles.list | Where-Object { [string]$_.guid -ceq '{a}' })
    $e.Count | Should -Be 1
    $e[0].name | Should -BeExactly 'PS7'
    $e[0].colorScheme | Should -BeExactly 'Campbell'
    $e[0].font.face | Should -BeExactly 'Consolas'
    @($e[0].PSObject.Properties.Match('opacity')).Count | Should -Be 0
    (@($t.schemes | ForEach-Object { [string]$_.name }) -join ',') | Should -BeExactly 'Campbell'
    [System.IO.File]::Exists($script:paths.Record) | Should -BeFalse
}
```

- [ ] **Step 2: Run them and watch them fail**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Undo-WTSettingsPreview.Tests.ps1 tests/Preview-KeptCopy-Wiring.Tests.ps1 tests/FilePreviewSession.Tests.ps1 2>&1 | tail -3`, then `sed 's/\x1b\[[0-9;]*m//g' <log> | grep -E '^\s*\[-\]|Tests Passed'`.

Expected: `exit=1`, with these failures:
- 'puts a profile renamed...' fails at `$e.colorScheme`: it is 'probe' where 'Campbell' is expected. The undo looks for 'PowerShell' in the current text, finds nothing, and leaves PS7 as the preview wrote it.
- The six Context rows and the ten Find-WTProfileAgain tests fail with CommandNotFoundException: 'Complete-PickerSettingsCommit' or 'Find-WTProfileAgain' "is not recognized".
- The Review Focus 5 It in FilePreviewSession.Tests.ps1 fails at `$r.Status`: 'left' where 'merged' is expected, as the paragraph above its code explains.
- The wiring It fails with "Expected 1, but got 0."

'finds a profile with no guid...' passes today. It guards the branch that must keep today's name lookup. Every existing It passes.

- [ ] **Step 3: Implement**

- **`Find-WTProfileAgain`** goes in lib/wtsettings.ps1, after :752.
  - Parameters: `[Parameter(Mandatory)][AllowNull()]` on `$Original` and on `$Current`; `[Parameter(Mandatory)][AllowEmptyString()][string]$TargetName`.
  - `'defaults'` (compared with `-eq`, as the resolver compares it): return `Resolve-WTProfileTarget -Settings $Current -TargetName 'defaults'`.
  - Otherwise set `$guid = [string](Resolve-WTProfileTarget -Settings $Original -TargetName $TargetName).Entry.guid`. This uses the same ambient `$env:WT_PROFILE_ID` tie-break as the preview's merge.
  - If `$guid` is empty, or more than one profile in `(Get-WTProfileShape -Settings $Original).List` carries it (a duplicated guid counts as no guid, as Spec rules in force says), return `Resolve-WTProfileTarget -Settings $Current -TargetName $TargetName`. That is today's rule, tie-break included.
  - Otherwise collect the carriers in `-Current`'s `.List` with `[string]$_.guid -eq $guid`, which ignores case as :730 does. Return:
    - `[pscustomobject]@{ Ok = (exactly one carrier); Entry = that carrier, else $null; IsDefaults = $false; Available; DefaultsNotObject; Ambiguous = $false; TieBreak = $null }`;
    - Available and DefaultsNotObject come from `-Current`'s shape;
    - Ambiguous stays $false because its doc ties it to a tie broken by name (:656-659, :747-748).
  - Doc: a rename keeps the guid, so the guid is how the undo and Enter find the profile the preview was written to, and a namesake never stands in for it.
- **`Undo-WTSettingsPreview`.**
  - :1308-1309 become `$rp = Find-WTProfileAgain -Original $o -Current $p -TargetName $target` and the same with `-Current $c` for `$rc`. `$ro` (:1307) stays.
  - When the target is not found again, `$rc.Entry` is $null, and `$undoObject` already leaves it alone (:1279).
  - Doc (:1246-1247): "the target entry (resolved in the original as the merge resolves it, then found in the preview and in the file as it is now by Find-WTProfileAgain: by its guid, so a profile renamed meanwhile is still found and a namesake never is; a target not found again is left as it is)".
- **`Complete-PickerSettingsCommit`** goes in lib/picker.ps1, after :351.
  - Parameters: `[AllowNull()]$Session`, `[scriptblock]$BeforeChange`, `[Parameter(Mandatory)][string]` on `$StyleDir` and `$TargetName`, `[AllowEmptyString()][string]$BackgroundImage`, `[bool]$BackgroundImageProvided`.
  - It makes one call, `Complete-FilePreview -Session $Session -BeforeChange $BeforeChange -Merge { param($b) ... }`. For a target other than 'defaults', the block:
    1. parses `$Session.OriginalText` and `$b` with `ConvertFrom-JsoncText`. The text as found may hold comments; the ps51json run pins this.
    2. runs `Find-WTProfileAgain -Original <found> -Current <now> -TargetName $TargetName`, and throws A when the result is not Ok.
    3. sets `$name = [string]$again.Entry.name`. If the entry has a guid and `Resolve-WTProfileTarget -Settings <now> -TargetName $name` picks an entry whose guid is not `-eq` that guid, it throws B when `$name -cne $TargetName`, and C otherwise.
    4. returns `Get-StylePreviewJson -OriginalJson $b -StyleDir $StyleDir -TargetName $name -BackgroundImage $BackgroundImage -BackgroundImageProvided $BackgroundImageProvided`. 'defaults' goes straight to this step.
  - The block runs inside Complete-FilePreview's scope, where `$now`, `$base`, `$m` and `$out` are taken. Name its locals `$asFound`, `$asNow`, `$again` and `$name`.
  - Complete-FilePreview's catch (:456-459) turns the throw into Status 'failed', with Reason set to the message. Nothing is written, the record stays, and the hook is not called, because it runs after the merge (:446).
  - Doc: this is Enter's commit, carved out because the picker body cannot be driven by a test (tstyles.ps1:1686, :2407). The merge resolves by name, so after a rename the old name reached nothing and the new one could reach a namesake.
  - The reasons. Each name goes through `ConvertTo-VisibleText -Text ... -SingleLine`, because the names come from the user's file:

    ```powershell
    "the profile '$was' was renamed or removed while the picker was open, or another profile now has its guid"   # A
    "the profile '$was' is named '$is' now, and a style applied by that name would land on another profile"   # B
    "a style applied by the name '$was' would land on another profile now"                                    # C
    ```

- **tstyles.ps1.** :2478-2482 become:

  ```powershell
  $pickerState.SettingsCommit = Complete-PickerSettingsCommit -Session $settingsSession -BeforeChange $backupFoundFile `
      -StyleDir $pickedDir -TargetName $Target -BackgroundImage $BackgroundImage -BackgroundImageProvided $bgProvided
  ```

  The comment (:2472-2476) ends: "...and the chosen style merged in, as `tstyles <name>` would, on the profile the preview was written to, found again by its guid (Complete-PickerSettingsCommit). One that cannot be written, or whose profile is gone, shares its guid with another profile, or cannot be reached by its name, applies nothing -- no record, no prompt, no "Style applied"."
- **`Get-CurrentWTProfileName`** (:548-558) stays; the spec makes moving it optional. It answers which profile this session runs in, from `$env:WT_PROFILE_ID`, as the picker opens, before anything can be renamed.

- [ ] **Step 4: Run them and watch them pass**

Run: the Step 2 command, then `/Users/cremerius/TerminalStyles/.claude/tools/run-pester-ps51json.sh "$PWD" tests/Undo-WTSettingsPreview.Tests.ps1 tests/FilePreviewSession.Tests.ps1 2>&1 | tail -3`.
Expected: `exit=0` for both. Under ps51json, a `ConvertFrom-Json` on `$Session.OriginalText` fails the 'merged' rows.

- [ ] **Step 5: Messages, wiki and CHANGELOG**

- The three reasons are in Step 3. They print after "  Could not write '<style>' into <path>: " (previewsession.ps1:606), and then the picker prints "  Nothing was applied." (tstyles.ps1:2493). Neither line changes.
- `docs/wiki/Scripting-and-Recovery.md`, :135-144: after Task 3's sentence ("...Esc names the profiles that use it."), insert the text below, then rewrap: "A profile renamed meanwhile is still found by its guid: Esc takes the preview off it under its new name, and Enter styles it under that name. One with no guid is found by its name only. If Enter cannot find the profile, or a style applied by its name would now land on another profile, it applies nothing and says why."
- `CHANGELOG.md`, under [Unreleased] / `### Fixed`:

  "- **A profile renamed while the picker, the tuner or the creator is open is followed by its guid.** When `settings.json` changed during a session, Esc, and the tuner's and the creator's saves, took the preview back out of the file as it is now (`Undo-WTSettingsPreview`), looking for the target profile by the name the session opened with. A profile renamed meanwhile, in Windows Terminal's Settings UI say, was not found: the undo left every value the preview had set on it and removed the colour scheme they named, so the profile fell back to Windows Terminal's default colours, under a line saying the preview had been taken back out. The picker's Enter took that same text, merged the chosen style by the old name into no profile at all, wrote the file and printed "Style applied". The undo now finds the target by the guid it had when the session opened (`Find-WTProfileAgain`), and by name only for a profile with no guid. Enter (`Complete-PickerSettingsCommit`) hands the merge the profile's new name once `Resolve-WTProfileTarget`, the resolver the merge uses, reaches the same profile by it. When the profile is gone, another profile now has its guid, or its name would now reach another profile, Enter applies nothing and says why, under "Nothing was applied." It then takes the preview out. The one exception is a guid two profiles now carry: the put-back cannot tell them apart either, so it leaves the file as it is, says so, and names the profile still on the previewed scheme."

- [ ] **Step 6: Move the existing tests that pin what changed**

- `tests/Preview-KeptCopy-Wiring.Tests.ps1:125-132` counted two `Complete-FilePreview` calls on `$settingsSession` in the picker. Step 1 replaces it.
- No other test moves:
  - Preview-KeptCopy-Wiring.Tests.ps1:134-207 drives `$backupFoundFile` (tstyles.ps1:2006-2009, unchanged) through `Complete-FilePreview` directly.
  - Preview-KeptCopy-Wiring.Tests.ps1:209-224 still finds the late commit as the one call with no -Merge.
  - Picker-SettingsPayload.Tests.ps1:236-297 walks `Merge-StyleIntoSettings` call sites, and the new function calls `Get-StylePreviewJson`. :299-309 still finds that call in the picker (:2049, :2314, :2399).
  - The fixtures of FilePreviewSession, FilePreview-CommitBackup, Creator-Preview, Restore-TuneBaseLook and Preview-Recovery-Writers give each profile its own guid and rename none, so the guid finds what the name found. Undo-WTSettingsPreview.Tests.ps1:44-106 has one profile, `{a}`.
  - Duplicate-ProfileNames and Get-CurrentWTProfileName test functions this task leaves unchanged.
  - The picker Its of Show-SettingsRestoreFailure.Tests.ps1 (:105, :123, :131) read the failed branch, which stays in the picker.

- [ ] **Step 7: Run this task's tests, then the whole suite**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Undo-WTSettingsPreview.Tests.ps1 tests/Preview-KeptCopy-Wiring.Tests.ps1 tests/FilePreviewSession.Tests.ps1 tests/FilePreview-CommitBackup.Tests.ps1 tests/Creator-Preview.Tests.ps1 tests/Restore-TuneBaseLook.Tests.ps1 tests/Preview-Recovery-Writers.Tests.ps1 tests/Picker-SettingsPayload.Tests.ps1 tests/Duplicate-ProfileNames.Tests.ps1 tests/Get-CurrentWTProfileName.Tests.ps1 tests/Show-SettingsRestoreFailure.Tests.ps1 tests/Splat-Variables-Defined.Tests.ps1 2>&1 | tail -3`

Then run the files whose fixtures hold comments: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester-ps51json.sh "$PWD" tests/Undo-WTSettingsPreview.Tests.ps1 tests/FilePreviewSession.Tests.ps1 tests/Creator-Preview.Tests.ps1 tests/FilePreview-CommitBackup.Tests.ps1 tests/Preview-Recovery-Writers.Tests.ps1 tests/Preview-KeptCopy-Wiring.Tests.ps1 2>&1 | tail -3`

Then: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests 2>&1 | tail -3`

Expected: `exit=0` for all three.

- [ ] **Step 8: Commit**

```bash
git add lib/wtsettings.ps1 lib/picker.ps1 tstyles.ps1 docs/wiki/Scripting-and-Recovery.md CHANGELOG.md tests/Undo-WTSettingsPreview.Tests.ps1 tests/Preview-KeptCopy-Wiring.Tests.ps1 tests/FilePreviewSession.Tests.ps1
git commit -m "Find a profile renamed during a preview by its guid, on Esc and on Enter"
```

### Task 5 (T4): An offered image goes only where theme.json takes one

An image is offered when the style has a `background.*` or when `-BackgroundImage <path>` is given. Today the merge then chooses 'apply' (wtsettings.ps1:1480-1484), strips the entry's four background keys (:1510-1515) and writes back only those theme.json declares: a theme.json with no `backgroundImage` deletes the user's image and puts nothing in its place (s04-3). After this task 'apply' needs a `backgroundImage` that survived the selection, removal is judged on the image the profile shows, and a report the caller owns names an offered image left unwritten, which all three committing doors print.

**Files** (lines at 81dc10d; Tasks 1-4 insert above some, so find them by their text):
- Modify `lib/wtsettings.ps1`: `Select-StyleThemeFields` (:278-335, Returns line :294); `Write-StyleSettingsNote` (params :359-362, after the reasons loop :390-396, .DESCRIPTION :350); `Get-StyleSettingsPayload` (results :436, :440, :443, :450-451); new `Get-WTBackgroundPromptHint` after `Get-StyleSettingsPayload`; new `Get-WTShownBackground` directly above `Merge-StyleIntoSettings`, taking over :1465-1478; `Merge-StyleIntoSettings` params (:1357-1363), after :1439, :1465-1496, the guard at :1529, :1549, comments :1426-1430, :1441-1464, :1498-1509, :1516-1528.
- Modify `lib/picker.ps1`: `Get-StylePreviewJson` (:333-339, :344-346), `Complete-PickerSettingsCommit` (Task 4), new `Write-PickerCommitSettingsNote` directly after it. `tstyles.ps1:2645-2651`, inside `if ($settingsPayload)` (:2644, :2652), which stays. `lib/applystyle.ps1:1481-1495`.
- Modify `apply.ps1`: :214-229 moves above :173; comments :174-178, :252-253; :191; :194-195; :210; :231; :244-246; :254.
- Modify `lib/help.ps1:83-87`; `docs/wiki/Creating-a-Style.md:67-70`, `:83-85`; `docs/wiki/Background-Images.md:21-25` (Task 7's :27-30 moves down); `CHANGELOG.md` [Unreleased] / `### Fixed` (:14), after Tasks 1-4's entries.
- Test: `tests/Background-Carryover.Tests.ps1` (a Context after :465, inside `InModuleScope`; a Describe after :467; the comment at :301-308); `tests/Select-StyleThemeFields.Tests.ps1` (an It after :212); `tests/Picker-SettingsPayload.Tests.ps1` (the It at :325-352; a Describe after :367); `tests/Apply-PromptStep.Tests.ps1` (a Describe after Task 1's, which follows :323); `tests/Apply-UsesTheLibrary.Tests.ps1` (an It after :126).
- Sandboxing: Background-Carryover's BeforeEach (:29-84) roots the module and the data under `$TestDrive` and builds every `background.gif` there, so `Get-StyleBundledBackground` runs for real from tier 1 and fetches nothing. The new Describes make their own roots under `$TestDrive`; only the Apply-StyleDirect one reaches `Find-WTSettingsPath`, and it mocks that and `Confirm-Action`. apply.ps1 runs only in Task 1's child-engine harness (Apply-PromptStep.Tests.ps1:73-157).

**Interfaces:**
- Consumes (Task 2): `Select-StyleThemeFields -Theme <object> -SchemeName <string>`; `TakesImage` is computed after its hold-back.
- Consumes (Task 4): `Complete-PickerSettingsCommit -Session <object> -BeforeChange <scriptblock> -StyleDir <string> -TargetName <string> -BackgroundImage <string> -BackgroundImageProvided <bool>` -> `Complete-FilePreview`'s result. `-BeforeChange` stays a `[scriptblock]`, as Task 4 rules, although spec :341 says `<string>`.
- Produces:
  - `Select-StyleThemeFields`' result gains `TakesImage [bool]`: `backgroundImage` survived and is `-ceq '{{BACKGROUND_IMAGE}}'`. `Get-StyleSettingsPayload`'s four results gain `TakesImage`, `$false` when not Ok.
  - `Get-WTShownBackground -Settings <object> -ResolvedTarget <object>` -> `@{ Path; From = 'entry'|'defaults'|'none'; Managed; Defaults; DefaultsManaged }`, `-ResolvedTarget` untyped. `Defaults` is the image inherited from `profiles.defaults` (`$null` when none, and always for the defaults target); `Managed` and `DefaultsManaged` are `Test-ManagedBackgroundPath` of `Path` and `Defaults`; spec :392 names these two fields without defining them, so this definition is the ruling.
  - `Merge-StyleIntoSettings ... [-Report <hashtable>]` sets `$Report.BackgroundNotWritten = <offered path>`; `Get-StylePreviewJson ... [-Report <hashtable>]` forwards it.
  - `Write-StyleSettingsNote -StyleName <string> -Payload <object> [-BackgroundNotWritten <string>]`, `[AllowNull()]`.
  - `Complete-PickerSettingsCommit`'s result gains `.Report`, the hashtable its merge filled (`@{}` when nothing was left out).
  - `Write-PickerCommitSettingsNote -StyleName <string> -Payload <object> -Report <hashtable>`; Task 6 adds its defaults line here.
  - A function the spec does not name: `Get-WTBackgroundPromptHint -BundledImage <string>` -> `[string]`. It words apply.ps1's hint (spec :372, gap1-3-6) in the library, because no test reaches the prompt where it lives: apply.ps1:191 asks only at an interactive console, and the harness always binds `-BackgroundImage` (Apply-PromptStep.Tests.ps1:128). The Context pins its two strings, and Apply-UsesTheLibrary pins its one call.

**Spec rules in force:**
- Goal 3, Decision 4: only `{{BACKGROUND_IMAGE}}` takes an offered image. A literal local path is written in its place as today, and dropped silently otherwise (Non-goal: s02-7 is batch 24's). Removal is judged on the image the profile shows, own or inherited, which keeps :420 and :441.
- Decision 7 and the Anti-goals: a caller-owned `-Report`, the idiom of `Save-SettingsBackup -Report` (wtsettings.ps1:1094, :1103); nothing is added to `$Settings`, which `Write-SettingsFile` serialises whole. Ownership stays `Test-ManagedBackgroundPath`'s, asked through `Get-WTShownBackground`. The line is worded only in `Write-StyleSettingsNote`. No line for an image the placeholder took or for `''`. In case C3, `profiles.defaults` and the report's other keys stay as they were.
- Non-goal: the picker's late commit (tstyles.ps1:2754-2758) gets no report. Texts: the path and the style name go through `ConvertTo-VisibleText -SingleLine`, joined with `+`, never `-f` (the placeholder's braces).

- [ ] **Step 1: Write the failing tests**

`tests/Background-Carryover.Tests.ps1`, a Context after :465. It uses `New-PartialStyle` (:70-79), `New-Settings`, `GetProfile`, `GetDefaults`, `BgFieldCount` (:86-111) and `$script:withBgDir`.

```powershell
Context 'an image offered to a theme.json that does not take one' {
    BeforeEach {
        $script:usersBg = 'C:\Users\someone\Pictures\me.png'
        $script:own = script:New-PartialStyle -Name 'own' -ThemeJson '{"colorScheme":"own","backgroundImageOpacity":0.3,"backgroundImageStretchMode":"fill"}'
        $script:ownGif = Join-Path $script:own 'background.gif'
        $script:users = @{ backgroundImage = $script:usersBg; backgroundImageOpacity = 0.6; backgroundImageStretchMode = 'none'; backgroundImageAlignment = 'topLeft' }
        $script:r = @{}
        $script:run = { param($S, [string]$Dir, [string]$Target = 'PowerShell', [string]$Image = '', [bool]$Provided = $false)
            Merge-StyleIntoSettings -Settings $S -StyleDir $Dir -TargetName $Target -BackgroundImage $Image -BackgroundImageProvided $Provided -Report $script:r }
    }
    It "keeps the user's image and its settings, writes the scheme, and reports the bundled GIF" {
        Test-ManagedBackgroundPath -Path $script:usersBg | Should -BeFalse -Because "premise: the image is the user's"
        Get-StyleBundledBackground -StyleDir $script:own | Should -BeExactly $script:ownGif -Because 'premise: an image is offered'
        $p = script:GetProfile (& $script:run (script:New-Settings -ProfileProps $script:users) $script:own)
        $p.backgroundImage | Should -BeExactly $script:usersBg
        $p.backgroundImageOpacity | Should -Be 0.6
        $p.backgroundImageStretchMode | Should -BeExactly 'none'
        $p.backgroundImageAlignment | Should -BeExactly 'topLeft'
        $p.colorScheme | Should -BeExactly 'own'
        $script:r['BackgroundNotWritten'] | Should -BeExactly $script:ownGif
    }
    It 'keeps both images when the entry shows its own over one of ours on defaults (C3)' {
        $ours = Join-Path $script:withBgDir 'background.gif'
        $out = & $script:run (script:New-Settings -ProfileProps @{ backgroundImage = $script:usersBg } -Defaults @{ backgroundImage = $ours }) $script:own
        (script:GetProfile $out).backgroundImage | Should -BeExactly $script:usersBg
        (script:GetDefaults $out).backgroundImage | Should -BeExactly $ours
        (@($script:r.Keys) -join ',') | Should -BeExactly 'BackgroundNotWritten' -Because 'defaults was left alone, so no note may say otherwise'
    }
    It "Get-WTShownBackground reads the entry's own key, then the inherited one; defaults inherits nothing" {
        $ours = Join-Path $script:withBgDir 'background.gif'
        $inh = script:New-Settings -Defaults @{ backgroundImage = $ours }
        $say = { param($S, [string]$T) $x = Get-WTShownBackground -Settings $S -ResolvedTarget (Resolve-WTProfileTarget -Settings $S -TargetName $T)
                 @($x.From, $x.Path, $x.Managed, $x.Defaults, $x.DefaultsManaged) -join '|' }
        & $say (script:New-Settings -ProfileProps @{ backgroundImage = $script:usersBg } -Defaults @{ backgroundImage = $ours }) 'PowerShell' |
            Should -BeExactly ('entry|' + $script:usersBg + '|False|' + $ours + '|True')
        & $say $inh 'PowerShell' | Should -BeExactly ('defaults|' + $ours + '|True|' + $ours + '|True')
        & $say $inh 'defaults' | Should -BeExactly ('entry|' + $ours + '|True||False')
        & $say (script:New-Settings) 'PowerShell' | Should -BeExactly 'none||False||False'
    }
    It "apply.ps1's prompt says what blank and 'none' do" {
        $none = "'none' = remove this profile's own image, and one tstyles put on profiles.defaults"
        Get-WTBackgroundPromptHint -BundledImage $script:ownGif | Should -BeExactly ("blank = use bundled 'background.gif'; " + $none)
        Get-WTBackgroundPromptHint -BundledImage $null | Should -BeExactly ('blank = no new image: keep one you set, clear one tstyles installed; ' + $none)
    }
}
```

Five more Its in that Context. Each runs `$x = & $script:run <args>`, sets `$p = script:GetProfile $x`, and asserts exactly what is listed:
- "keeps the user's image against a -BackgroundImage path, and reports the path": args `(script:New-Settings -ProfileProps $script:users) $script:own -Image 'C:\pics\wanted.png' -Provided $true`; `$p.backgroundImage | Should -BeExactly $script:usersBg`; `$script:r['BackgroundNotWritten'] | Should -BeExactly 'C:\pics\wanted.png'`.
- "still removes it for -BackgroundImage '', and reports nothing": the same args with `-Provided $true` only; `script:BgFieldCount $p | Should -Be 0`; `$script:r.Count | Should -Be 0`.
- "keeps a user's image on profiles.defaults when defaults is the target": args `(script:New-Settings -Defaults $script:users) $script:own -Target 'defaults'`; `(script:GetDefaults $x).backgroundImage | Should -BeExactly $script:usersBg`; `(script:GetDefaults $x).colorScheme | Should -BeExactly 'own'`; `$script:r['BackgroundNotWritten'] | Should -BeExactly $script:ownGif`.
- "reports nothing when {{BACKGROUND_IMAGE}} took the image": args `(script:New-Settings -ProfileProps $script:users) $script:withBgDir`; `$p.backgroundImage | Should -BeExactly (Join-Path $script:withBgDir 'background.gif')`; `$script:r.Count | Should -Be 0`.
- "writes a literal local backgroundImage over the user's, as before, and reports the GIF it displaced": first `$lit = script:New-PartialStyle -Name 'literal' -ThemeJson '{"colorScheme":"literal","backgroundImage":"C:\\pics\\literal.png"}'` (`Test-LocalImagePath` keeps it on every leg), then args `(script:New-Settings -ProfileProps $script:users) $lit`; `$p.backgroundImage | Should -BeExactly 'C:\pics\literal.png' -Because "premise: today's behaviour"`; `$script:r['BackgroundNotWritten'] | Should -BeExactly (Join-Path $lit 'background.gif')`.

`tests/Select-StyleThemeFields.Tests.ps1`, after :212, with the Describe's `$script:payload`, `$script:skip` and `$script:resetReason` (:147-164):

```powershell
It 'names an offered image theme.json did not take, in one yellow line after the skipped keys, shown not sent' {
    $note = { param([object[]]$Skipped, $Image)
        @(Write-StyleSettingsNote -StyleName 'mine' -Payload (& $script:payload $true $null $false $Skipped) -BackgroundNotWritten $Image 6>&1) }
    $tail = " -- the theme.json of 'mine' has no backgroundImage of {{BACKGROUND_IMAGE}} to carry it."
    $rec = & $note @() 'C:\pics\wanted.png'
    (@($rec | ForEach-Object { "$_" }) -join '|') | Should -BeExactly ('  Background image not applied: C:\pics\wanted.png' + $tail)
    [string]$rec[0].MessageData.ForegroundColor | Should -BeExactly 'Yellow'
    $two = @(& $note @(& $script:skip 'commandline' $script:resetReason) 'C:\pics\wanted.png' | ForEach-Object { "$_" })
    $two.Count | Should -Be 2
    $two[1] | Should -BeExactly ('  Background image not applied: C:\pics\wanted.png' + $tail)
    $evil = 'C:\pics\x' + [char]27 + ']0;PWNED' + [char]7 + '.png'
    (@(& $note @() $evil | ForEach-Object { "$_" }) -join '|') | Should -BeExactly ('  Background image not applied: C:\pics\x\x1b]0;PWNED\x07.png' + $tail)
    (@(& $note @() $null) + @(& $note @() '')).Count | Should -Be 0
}
```

`tests/Background-Carryover.Tests.ps1`, after :467: `Describe 'Apply-StyleDirect with a style whose theme.json takes no image'`, around `InModuleScope TerminalStyles`. Its BeforeEach is Select-StyleThemeFields.Tests.ps1:218-248 with three changes. The style folder is `mine`: scheme.json `{"name":"mine","background":"#000000","foreground":"#ffffff"}`, theme.json `{"colorScheme":"mine","opacity":90}`, and `background.gif` holding `GIFDATA`. `$script:fakeSettings` holds `{"profiles":{"list":[{"name":"PowerShell","guid":"{x}","backgroundImage":"C:\\Users\\someone\\Pictures\\me.png","backgroundImageOpacity":0.6}]}}`, with no commandline, so the prompt step is not reached. It mocks `Find-WTSettingsPath`, `Get-TerminalKind`, `Show-UpdateNoticeIfAvailable` and `Confirm-Action { $false }`, and not `Get-StyleBundledBackground`, `Get-CurrentWTProfileName` (the target is passed) or `Get-TerminalStylesInstallKind` (only the prompt step reaches it).

```powershell
It "keeps the user's image, writes the rest, and names <label>" -ForEach @(
    @{ label = 'the bundled GIF'; image = ''; provided = $false }
    @{ label = 'the -BackgroundImage path'; image = 'C:\pics\wanted.png'; provided = $true }
) {
    $want = if ($provided) { $image } else { Join-Path $script:styleDir 'background.gif' }
    $said = @(Apply-StyleDirect -StyleName 'mine' -Target 'PowerShell' -BackgroundImage $image -BackgroundImageProvided $provided 6>&1 | ForEach-Object { "$_" })
    @($said | Where-Object { $_ -ceq ('  Background image not applied: ' + $want + " -- the theme.json of 'mine' has no backgroundImage of {{BACKGROUND_IMAGE}} to carry it.") }).Count | Should -Be 1
    $e = @((ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:fakeSettings, $script:enc))).profiles.list)[0]
    $e.backgroundImage | Should -BeExactly 'C:\Users\someone\Pictures\me.png'
    $e.opacity | Should -Be 90
    Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
    Should -Invoke Get-TerminalKind -Times 1 -Exactly
    Should -Invoke Show-UpdateNoticeIfAvailable -Times 1 -Exactly
    Should -Invoke Confirm-Action -Times 0 -Exactly
}
```

`tests/Picker-SettingsPayload.Tests.ps1`, after :367: `Describe 'the picker''s Enter names an offered image the theme.json does not take'`, around `InModuleScope TerminalStyles`. Its BeforeEach is FilePreviewSession.Tests.ps1:27-32, with its AfterEach (:73). `$script:p` holds `{"profiles":{"list":[{"guid":"{a}","name":"PowerShell","backgroundImage":"C:\\Users\\someone\\Pictures\\me.png"}]},"schemes":[]}`, with no comment. `$script:mine` is a style under the data root's `styles`, built as at :46-49: scheme.json `{"name":"mine","background":"#101010","foreground":"#f0f0f0"}`, theme.json `{"colorScheme":"mine","opacity":90}`, and `background.gif`. No mock: nothing here reaches `Find-WTSettingsPath`, `Confirm-Action` or the network.

```powershell
It "commits the style, keeps the user's image, and prints the image it did not write, once" {
    $gif = Join-Path $script:mine 'background.gif'
    $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
    $r = Complete-PickerSettingsCommit -Session $s -BeforeChange { param($From, $Result) } -StyleDir $script:mine `
            -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
    $r.Status | Should -BeExactly 'done'
    $r.Report['BackgroundNotWritten'] | Should -BeExactly $gif
    $e = @((ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:p, $script:enc))).profiles.list)[0]
    $e.backgroundImage | Should -BeExactly 'C:\Users\someone\Pictures\me.png'
    $e.opacity | Should -Be 90
    $payload = Get-StyleSettingsPayload -StyleDir $script:mine
    $said = @(Write-PickerCommitSettingsNote -StyleName 'mine' -Payload $payload -Report $r.Report 6>&1 | ForEach-Object { "$_" })
    ($said -join '|') | Should -BeExactly ('  Background image not applied: ' + $gif + " -- the theme.json of 'mine' has no backgroundImage of {{BACKGROUND_IMAGE}} to carry it.|")
    @(Write-PickerCommitSettingsNote -StyleName 'mine' -Payload $payload -Report @{} 6>&1).Count | Should -Be 0
}
```

In the same file, the It at :325-352 keeps its AST walk and gets new rows, which pin that the picker body calls the two functions (spec :427). The old rows would fail: 'the picker' requires `Write-StyleSettingsNote` in the picker body (:344), and this task moves that call into `Write-PickerCommitSettingsNote`. Task 6 leaves these rows as they are and pins its printer in a sibling It (its (f)), not in these rows as spec :470 says. Its rows become `@{ Name = 'the picker'; Calls = @('Complete-PickerSettingsCommit', 'Write-PickerCommitSettingsNote') }`, `@{ Name = 'Write-PickerCommitSettingsNote'; Calls = @('Write-StyleSettingsNote') }`, `@{ Name = 'Apply-StyleDirect'; Calls = @('Write-StyleSettingsNote') }` and `@{ Name = 'apply.ps1'; Calls = @('Write-StyleSettingsNote') }`; the switch gains `'Write-PickerCommitSettingsNote' { (Get-Command Write-PickerCommitSettingsNote).ScriptBlock.Ast }`; :344 becomes `foreach ($c in $Calls) { $called | Should -Contain $c }`; :349's pattern gains `|Background image not applied`.

`tests/Apply-PromptStep.Tests.ps1`, a Describe after Task 1's, using `$script:runApply` (:73-157). The harness writes settings.json (:110-123) before the seed runs (:125), so the seed writes it again; the harness always binds `-BackgroundImage`, so this Describe passes a path of its own: with the harness's default `''` (Apply-PromptStep.Tests.ps1:128) no image is offered, and a bound `-BackgroundImage` never lets the style's bundled image be offered.

```powershell
Describe 'apply.ps1 writes an offered image only where theme.json takes one' {
    It '<label>' -ForEach @(
        @{ label = "keeps the user's image for a theme.json that takes none, and says so"; case = 'bg-not-taken'; theme = '{"colorScheme":"mine","opacity":90}'; want = 'C:\Users\someone\Pictures\me.png'; counts = '1/0' }
        @{ label = 'control: writes the image, and warns it is missing, where theme.json takes one'; case = 'bg-taken'; theme = '{"colorScheme":"mine","opacity":90,"backgroundImage":"{{BACKGROUND_IMAGE}}"}'; want = 'C:\pics\wanted.png'; counts = '0/1' }
    ) {
        $seed = { param($DataRoot)
            $d = Join-Path (Join-Path $DataRoot 'styles') 'mine'
            [void][System.IO.Directory]::CreateDirectory($d)
            [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{"name":"mine","background":"#101010","foreground":"#f0f0f0"}', $script:utf8)
            [System.IO.File]::WriteAllText((Join-Path $d 'theme.json'), $theme, $script:utf8)
            [System.IO.File]::WriteAllText((Join-Path (Join-Path $TestDrive $case) 'settings.json'), ('{"profiles":{"defaults":{},"list":[{"guid":"{a}","name":"PowerShell",' +
                '"source":"Windows.Terminal.PowershellCore","backgroundImage":"C:\\Users\\someone\\Pictures\\me.png","backgroundImageOpacity":0.6}]},"schemes":[]}'), $script:utf8) }
        $r = & $script:runApply -Case $case -ApplyArgs @{ Style = 'mine'; Target = 'PowerShell'; BackgroundImage = 'C:\pics\wanted.png' } -ProfileText $script:handProfile -Seed $seed
        $r.Code | Should -Be 0 -Because "the run must have reached its end: $($r.Out)"
        $lines = @($r.Out -split '\r?\n' | ForEach-Object { ($_ -replace "$([char]27)\[[0-9;]*m", '').TrimEnd() })
        $said = @($lines | Where-Object { $_ -ceq "  Background image not applied: C:\pics\wanted.png -- the theme.json of 'mine' has no backgroundImage of {{BACKGROUND_IMAGE}} to carry it." }).Count
        # By its end: the engine puts its own "WARNING: " in front.
        $warned = @($lines | Where-Object { $_.EndsWith("Background image path doesn't exist: C:\pics\wanted.png (will still apply the setting)", [StringComparison]::Ordinal) }).Count
        "$said/$warned" | Should -BeExactly $counts -Because $r.Out
        $ps = @($r.Settings.profiles.list | Where-Object { "$($_.name)" -ceq 'PowerShell' })[0]
        $ps.backgroundImage | Should -BeExactly $want
        $ps.opacity | Should -Be 90
    }
}
```

`tests/Apply-UsesTheLibrary.Tests.ps1`, after :126:

```powershell
It 'asks the library what its background prompt says' {
    # gap1-3-6: the hint said "blank = no background" while a blank answer kept the user's image.
    @($script:applyAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-WTBackgroundPromptHint' }, $true)).Count | Should -Be 1
}
```

- [ ] **Step 2: Run them and watch them fail**

  Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Background-Carryover.Tests.ps1 tests/Select-StyleThemeFields.Tests.ps1 tests/Picker-SettingsPayload.Tests.ps1 tests/Apply-PromptStep.Tests.ps1 tests/Apply-UsesTheLibrary.Tests.ps1 2>&1 | tail -3`, failures read with `sed 's/\x1b\[[0-9;]*m//g' <log> | grep -E '^\s*\[-\]|Tests Passed'`.
  Expected: `exit=1`, with:
  - the Context's merge Its fail on today's behaviour, not on `-Report`. `Merge-StyleIntoSettings` has no `[CmdletBinding()]` (wtsettings.ps1:1356-1363), so an unknown `-Report` lands in `$args` with no error. Four fail with `Expected exactly 'C:\Users\someone\Pictures\me.png', but got $null.` (the image is stripped). The literal It fails at `BackgroundNotWritten` (`but got $null`) after its premise passes. "still removes it for -BackgroundImage ''" and "reports nothing when {{BACKGROUND_IMAGE}} took the image" pass today, as guards: they fail an implementation that keeps the image for `''`, reports `''`, or reports an image the placeholder took. The Context's two helper Its fail with `The term 'Get-WTShownBackground' is not recognized ...` (and `Get-WTBackgroundPromptHint`); the note It: `... parameter name 'BackgroundNotWritten'.`;
  - both Apply-StyleDirect rows: `Expected 1, but got 0.` (the user's image is stripped in silence); the picker door: `Cannot index into a null array.` at `$r.Report[...]`; the AST rows 'the picker' (`Write-PickerCommitSettingsNote` not found in the collection) and 'Write-PickerCommitSettingsNote' (`Get-Command` finds no such function);
  - apply.ps1's first row: expected `'1/0'`, but was `'0/1'` (no line, and a warning for an image it never writes; the control row passes today); Apply-UsesTheLibrary: `Expected 1, but got 0.`

- [ ] **Step 3: Implement**

  `lib/wtsettings.ps1`:
  - `Select-StyleThemeFields`: last, after every hold-back (Task 2's too), the result gains `TakesImage = ($fields.Contains('backgroundImage') -and ([string]$fields['backgroundImage'] -ceq '{{BACKGROUND_IMAGE}}'))`. The Returns line (:294) names it: a literal local path is kept but takes no offered image.
  - `Get-StyleSettingsPayload`: `TakesImage = $false` at :436, :440, :443, and `[bool]$picked.TakesImage` at :450-451. All four carry it, because apply.ps1 reads it under whatever strict mode a `$PROFILE` set (gap1-3-3).
  - `Write-StyleSettingsNote`: `[AllowNull()][string]$BackgroundNotWritten`. After the reasons loop (:396), when it is not empty, one Yellow line: `'  Background image not applied: ' + (ConvertTo-VisibleText -Text $BackgroundNotWritten -SingleLine) + " -- the theme.json of '" + $name + "' has no backgroundImage of {{BACKGROUND_IMAGE}} to carry it."`. The .DESCRIPTION's :350 becomes "Silent when the whole theme.json was written and no offered image was left out", and one sentence names the parameter as the merge's report.
  - `Get-WTBackgroundPromptHint` returns the two strings its test pins, naming a bundled image by `[System.IO.Path]::GetFileName`.
  - `Get-WTShownBackground` takes over :1465-1478. Unless `$ResolvedTarget.IsDefaults`, the inherited image comes from `(Resolve-WTProfileTarget -Settings $Settings -TargetName 'defaults').Entry`. The entry's own `backgroundImage` key, when present (even `''`), shadows it: `Path`/`From` are the entry's and 'entry', else the inherited one and 'defaults', else `$null` and 'none'. A `$null` entry, or no defaults block, reads as no image.
  - `Merge-StyleIntoSettings`: `[hashtable]$Report` after `$BackgroundImageProvided`. After :1439, `$offered = $applyBg -and -not [string]::IsNullOrEmpty($effectiveBg)`. :1465-1496 become this block, with `$bgFields` (:1486) and `$themeBgNames` (:1492) moved above it unchanged:
    ```powershell
    $shownFor = if ($TargetName -eq 'defaults') { Resolve-WTProfileTarget -Settings $Settings -TargetName 'defaults' } else { $resolved }
    $shown = Get-WTShownBackground -Settings $Settings -ResolvedTarget $shownFor
    $bgAction = if ($offered -and ($themeBgNames -contains 'backgroundImage')) { 'apply' }
                elseif ($BackgroundImageProvided -and [string]::IsNullOrEmpty($BackgroundImage)) { 'remove' }
                elseif ($shown.Managed) { 'remove' }
                else { 'skip' }
    $entryWillShadow = ($bgAction -eq 'apply')
    if ($null -ne $Report -and $offered -and -not $picked.TakesImage) { $Report.BackgroundNotWritten = $effectiveBg }
    ```
    `$resolved` is read only for a named target (:1382), so a strict-mode `$PROFILE` under apply.ps1 does not trip on it; the defaults target is asked after `Initialize-WTDefaultsEntry` made the block (:1416). The defaults clear (:1529) is guarded by `$shown.DefaultsManaged -and (-not $entryWillShadow)`, the same truth value as before, and still looks up the defaults entry for the object it strips; `$inheritedBg` and `$existingBg` go. :1549 becomes `$name -ceq 'backgroundImage' -and $value -ceq '{{BACKGROUND_IMAGE}}'`, the test `TakesImage` makes. Comments: :1426-1430 and :1441-1464 give the new order (the account of why the inherited image counts moves with the code); :1498-1509 stops counting a theme.json "naming no background key at all" under 'apply'; :1516-1528's "an apply whose theme.json never names backgroundImage" is now a 'remove'.

  `lib/picker.ps1`: `Get-StylePreviewJson` takes `[hashtable]$Report` and passes it to the merge. `Complete-PickerSettingsCommit` sets `$report = @{}` before `Complete-FilePreview`, passes `-Report $report` to the `Get-StylePreviewJson` in its `-Merge` block, and puts `.Report = $report` on the result. The block finds `$report` by dynamic scope, as it finds `-StyleDir`, so it must not share a name with a local or parameter of `Complete-FilePreview` (previewsession.ps1:388-447: `$out`, `$m`, `$final`, ...), which would be found first. `Write-PickerCommitSettingsNote` (`[Parameter(Mandatory)][string]$StyleName`, `[Parameter(Mandatory)]$Payload`, `[AllowNull()][hashtable]$Report`) is tstyles.ps1:2647-2651 moved, adding `-BackgroundNotWritten` (`$Report['BackgroundNotWritten']`, `$null` when `-Report` is `$null`): capture with `6>&1`, replay with `Write-HostRecord`, then `Write-Host ""` when anything printed. In `tstyles.ps1`, :2645-2651 become `Write-PickerCommitSettingsNote -StyleName $selectedStyle.Name -Payload $settingsPayload -Report $pickerState.SettingsCommit.Report`.

  `lib/applystyle.ps1`: `$bgReport = @{}` beside `$merged = $null` (:1481), `-Report $bgReport` on the merge (:1483-1485), `-BackgroundNotWritten $bgReport['BackgroundNotWritten']` at :1495, and the comment at :1493-1494 names the image too.

  `apply.ps1`: :214-229 (the payload and its two throws) move to just above `# --- Background image ---` (:173). :191 and :210 put `$payload.Ok -and $payload.TakesImage -and` in front of their conditions. :194-195 become `$hint = Get-WTBackgroundPromptHint -BundledImage $bundledBg`. `$bgReport = @{}` before :231; the merge (:244-246) gets `-Report $bgReport` after `-BackgroundImageProvided $bgProvided`, keeping the pair for Apply-UsesTheLibrary.Tests.ps1:124; :254 gets `-BackgroundNotWritten $bgReport['BackgroundNotWritten']`, in index syntax because a strict-mode `$PROFILE` reaches this script. The comments at :174-178 and :252-253 say the prompt and the warning are only for a style whose theme.json takes an image, and that the note names one left out.

- [ ] **Step 4: Run them and watch them pass**

  Run: the command in Step 2. Expected: `exit=0`.

- [ ] **Step 5: Messages, help, wiki and CHANGELOG**

  The note's line and the hint are pinned in Step 1. **`lib/help.ps1:83-87`** become, each with the file's 23-space source indent:
  ```
  "  -BackgroundImage <path>  Use this image instead of the style's,",
  "                           where the style's theme.json takes an",
  "                           image. An empty string ('') removes the",
  "                           profile's own image, and one tstyles put",
  "                           on profiles.defaults; an image you set",
  "                           on profiles.defaults still shows. With",
  "                           -Target defaults it removes the image",
  "                           there, whoever set it. Both are Windows",
  "                           Terminal only -- it is the only host",
  "                           whose background this tool writes as a",
  "                           setting.",
  ```
  **`docs/wiki/Creating-a-Style.md:67-70`**, from the bullet's start through "if neither is available." (the sentence beginning "Only the keys `tstyles reset`" stays, for Task 7): "**theme.json** uses the literal string `"{{BACKGROUND_IMAGE}}"` for the background image field; `tstyles` substitutes the bundled `background.*` (or the user's `-BackgroundImage` flag if passed). On Windows Terminal only that placeholder takes either: a theme.json without it gets neither written, and the apply names the one it left out. With neither available no image is written: one tstyles installed is cleared, and one the user set stays."
  **`:83-85`**, scoped to Windows Terminal where spec :406 is not, because Terminal.app (applystyle.ps1:870-873) and WezTerm (wezterm.ps1:1233-1263) use `background.*` whatever theme.json says: "**background.gif / .png / .jpg / .jpeg** is applied when the style is selected. On Windows Terminal that needs theme.json's `backgroundImage` to be `"{{BACKGROUND_IMAGE}}"`; without it the image is not written there, and the apply says so. Priority order if multiple exist: `.gif > .png > .jpg > .jpeg`. Only contribute images you have the right to redistribute." Wrap both as the page does.
  **`docs/wiki/Background-Images.md:21-25`**: line 21 becomes "To remove the background instead:", and after the code block: "The empty string removes the profile's own image, and one TerminalStyles put on `profiles.defaults`; an image you set on `profiles.defaults` still shows. With `-Target defaults` it removes the image there, whoever set it."
  **`CHANGELOG.md`, `[Unreleased]` / `### Fixed`:** "- **A style whose theme.json takes no image no longer deletes yours.** An image is offered when the style has a `background.*` or when `-BackgroundImage <path>` is given, and the merge chose 'apply' whenever one was. It stripped the profile's four background keys, then wrote back only the background keys theme.json declares. So with no `backgroundImage` in theme.json, your own image went, with its opacity, stretch mode and alignment, and nothing replaced it. A declared opacity or stretch mode was written over yours, and an image tstyles had put on `profiles.defaults` was cleared for every profile as well. `Merge-StyleIntoSettings` now applies an offered image only where theme.json has a `backgroundImage` to put it in, matching `{{BACKGROUND_IMAGE}}` case-sensitively, as theme.json's keys are. Otherwise it decides on the image the profile shows, its own or else the inherited one (`Get-WTShownBackground`), removing it when tstyles installed it or `-BackgroundImage ''` asked, and keeping it otherwise. An offered image that was not written is named after the apply, as `Background image not applied: <path> -- the theme.json of '<style>' has no backgroundImage of {{BACKGROUND_IMAGE}} to carry it.` `tstyles <name>`, `tstyles random`, the re-apply `tstyles delete` runs, the tuner's and the creator's saves, the picker's Enter and `apply.ps1` all print it, from a report the merge fills (`-Report`). `apply.ps1` asks for an image, and warns that its path is missing, only for a style whose theme.json takes one. Where the style had no image to give, its prompt said "blank = no background". It now says a blank answer keeps an image you set and clears one tstyles installed, and says what 'none' removes."

- [ ] **Step 6: Move every test that pins a changed sentence or behaviour**
  - Picker-SettingsPayload.Tests.ps1:325-352 moved in Step 1.
  - Background-Carryover.Tests.ps1:301-308 explains its It by `$applyBg` making `$bgAction` 'apply'. It now says the style ships a GIF that its theme.json has no `backgroundImage` to take, so nothing of it is written, and the old image still goes ('remove') because it is tstyles' and the profile shows it. The assertions stay.
  - Green unchanged: Background-Carryover.Tests.ps1:273, :300, :333, :420, :441; Creator-Preview.Tests.ps1:63 (the created theme carries the placeholder, createstyle.ps1:28); Apply-UsesTheLibrary.Tests.ps1:124-125; Help-ApplyTopic.Tests.ps1:143.
  - No test pins the old help lines, hint or wiki sentences: a grep of tests/ for "turns the background", "blank = " and "auto-applied" finds none.

- [ ] **Step 7: Run this task's tests, then the whole suite**

  Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Background-Carryover.Tests.ps1 tests/Select-StyleThemeFields.Tests.ps1 tests/Picker-SettingsPayload.Tests.ps1 tests/Apply-PromptStep.Tests.ps1 tests/Apply-UsesTheLibrary.Tests.ps1 tests/Merge-StyleIntoSettings.Tests.ps1 tests/FilePreviewSession.Tests.ps1 tests/Creator-Preview.Tests.ps1 tests/Help-ApplyTopic.Tests.ps1 tests/Target-Defaults-Documented.Tests.ps1 tests/Wiki-Links.Tests.ps1 tests/NoRun-Guards-StrictMode.Tests.ps1 tests/Splat-Variables-Defined.Tests.ps1 2>&1 | tail -3`, then `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests 2>&1 | tail -3`.
  Expected: `exit=0` for both. No fixture here holds a JSONC comment, so the 5.1 JSON runner is not needed.

- [ ] **Step 8: Commit**

```bash
git add lib/wtsettings.ps1 lib/picker.ps1 lib/applystyle.ps1 tstyles.ps1 apply.ps1 lib/help.ps1 docs/wiki/Creating-a-Style.md docs/wiki/Background-Images.md CHANGELOG.md tests/Background-Carryover.Tests.ps1 tests/Select-StyleThemeFields.Tests.ps1 tests/Picker-SettingsPayload.Tests.ps1 tests/Apply-PromptStep.Tests.ps1 tests/Apply-UsesTheLibrary.Tests.ps1
git commit -m "Write an offered background only where theme.json takes one, and name the one it did not"
```

### Task 6 (T5): Every committing apply says it cleared the defaults image

The merge clears the background image tstyles put on `profiles.defaults` when the profile it styles would otherwise go on showing it (wtsettings.ps1:1529-1535). It now reports that on its `-Report` hashtable as `DefaultsBackgroundCleared`, not as a marker on the result, which would land in settings.json (Decision 7). One printer, `Write-WTDefaultsBackgroundClearedNote`, says so at each committing door:
- Apply-StyleDirect, and so `tstyles <name>`, random, delete's re-apply, and the tuner's and the creator's saves;
- the picker's Enter, through `Write-PickerCommitSettingsNote`;
- apply.ps1;
- reset, whose own two lines it replaces.

Delete's consent listing names the clear before it happens (Goal 4, Decision 5). Two cases print nothing extra:
- An apply to `defaults` itself changes that block's image as its direct effect.
- The picker's late commit (tstyles.ps1:2754-2758) is the one stated exception (Non-goals).

Anti-goals: no second defaults sentence, and no line where `profiles.defaults` was left alone (case C3).

**Files:**
- Modify: `lib/wtsettings.ps1`: the clear block (1529-1535), and a new printer directly after `Write-StyleSettingsNote` (which ends at 400).
- Modify: `lib/applystyle.ps1`: `Apply-StyleDirect` after "Style applied" (1532-1534), and reset's note (2269-2275).
- Modify: `apply.ps1`, after line 250.
- Modify: `lib/picker.ps1`: `Write-PickerCommitSettingsNote` (Task 5).
- Modify: `lib/deletestyle.ps1`:
  - `Get-StyleDeleteHolder`'s two results (397, 417);
  - `Get-StyleDeletePlan`'s object (434-443), its Windows Terminal block (509-515) and its child block (535-540);
  - `Show-StyleDeletePlan` lines 735 and 777.
- Modify: `lib/help.ps1` (77-80), `docs/wiki/Using-tstyles.md` (192-195), and `CHANGELOG.md` (`[Unreleased]` / `### Fixed`, at the end of the list).
- Create: `tests/WTDefaultsBackgroundCleared.Tests.ps1`.
- Test: `tests/Reset-StyleDirect.Tests.ps1` (379, 435-446).
- Test: `tests/Background-Carryover.Tests.ps1` (100-104, 335-336, 404-405, and a new It after 464).
- Test: `tests/Picker-SettingsPayload.Tests.ps1` (a new It after 352).
- Test: `tests/Apply-PromptStep.Tests.ps1` (a Describe after Task 1's, which follows 323).
- Test: `tests/Delete-Style.Tests.ps1` (an It after 1103, and one after 1833).

These line numbers are at 81dc10d. Tasks 1-5 move them, so find each place by its text.

**Interfaces:**
- Consumes:
  - From Task 5: `Merge-StyleIntoSettings ... -Report <hashtable>` and `Get-StylePreviewJson -Report`, with the report hashtable Task 5 passes in Apply-StyleDirect and apply.ps1.
  - From Tasks 4 and 5: `Complete-PickerSettingsCommit -Session <object> -BeforeChange <scriptblock> -StyleDir <string> -TargetName <string> -BackgroundImage <string> -BackgroundImageProvided <bool>`, whose result carries `.Report`. The spec (:341) types `-BeforeChange` as `<string>`; it stays a scriptblock, as in Task 4's Interfaces, because it carries the picker's `$backupFoundFile` hook (tstyles.ps1:2006-2009) into Complete-FilePreview's `[scriptblock]$BeforeChange` (previewsession.ps1:390).
  - From Task 5: `Write-PickerCommitSettingsNote -StyleName <string> -Payload <object> -Report <hashtable>`.
  - From Task 5: `Get-WTShownBackground -Settings <object> -ResolvedTarget <object>` -> `@{ Path; From; Managed; Defaults; DefaultsManaged }`.
  - From Task 2: `Select-StyleThemeFields -SchemeName`. Every fixture's theme.json colorScheme equals its scheme.json name, case included.
- Produces:
  - `$Report.DefaultsBackgroundCleared = $true`, set by `Merge-StyleIntoSettings` only where it clears the inherited image. The key is absent otherwise.
  - `Write-WTDefaultsBackgroundClearedNote`, which takes no parameters. Apply-StyleDirect, apply.ps1, `Write-PickerCommitSettingsNote` and `Reset-StyleDirect` call it.
  - `Get-StyleDeletePlan`'s `ReapplyMayClearDefaultsImage` [bool], default `$false`.
  - Internal: `Get-StyleDeleteHolder`'s result gains `Settings` and `Resolved`, both `$null` on 'unknown'. These are Task 7's names, so Task 7 finds them in place.

- [ ] **Step 1: Write the failing tests**

  **(a) `tests/WTDefaultsBackgroundCleared.Tests.ps1`**, with the imports of Reset-StyleDirect.Tests.ps1:4-13 (its `#Requires` line, `BeforeDiscovery` and `BeforeAll`) under a comment of its own; that file's lines 1-2 describe Reset-StyleDirect. Every Describe wraps its body in `InModuleScope TerminalStyles`.
  ```powershell
  Describe 'Write-WTDefaultsBackgroundClearedNote' {
      InModuleScope TerminalStyles {
          It 'prints its two lines in DarkGray' {
              $r = @(Write-WTDefaultsBackgroundClearedNote 6>&1)
              (@($r | ForEach-Object { "$_" }) -join "`n") | Should -BeExactly (
                  "  A background image tstyles put on profiles.defaults was cleared too, or this profile would`n" +
                  '  now show it -- every profile inheriting it loses the image.')
              (@($r | ForEach-Object { [string]$_.MessageData.ForegroundColor }) -join ',') | Should -BeExactly 'DarkGray,DarkGray'
          }
      }
  }
  ```
  **`Describe 'Apply-StyleDirect says when it cleared the image tstyles put on profiles.defaults'`.** Its BeforeEach follows Select-StyleThemeFields.Tests.ps1:218-242, not the Reset-StyleDirect.Tests.ps1:304-330 sandbox spec :461 names, because that one keeps the real module root, so the styles built below under `<mod>/styles` would land in the repository, and its `Write-SettingsFile` mock writes nothing, so the written defaults block could not be read back:
  - Roots: save the three roots and restore them in AfterEach. `$sand` is a fresh `Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))`. The module root is `$sand/mod`, the data root is `$sand/data` (created), `$script:TStylesCurrent` is `$sand/data/current-style.ps1`, and `$script:fakeSettings` is `$sand/data/settings.json`.
  - Styles in `<mod>/styles`, each with scheme.json `{"name":"<name>"}`:
    - `nobg`: Background-Carryover.Tests.ps1:35-42's placeholder theme, plus the dated marker that file writes at :59-62;
    - `withbg`: the same theme, plus a `background.gif`;
    - `quiet`: theme `{"colorScheme":"quiet"}`, plus a `background.gif`.
  - Paths, which are path math only:
    - `$script:ours = Join-Path $script:TStylesModuleRoot 'styles/eva/background.gif'`;
    - `$script:theirs`, as at Reset-StyleDirect.Tests.ps1:417-419;
    - `$script:paths = @{ ours = $script:ours; theirs = $script:theirs }`.
  - Helpers:
    - `script:Write-Fixture [-Entry <hashtable>] [-Defaults <hashtable>]` writes `$script:fakeSettings` with profile `PowerShell` (guid `{x}`, no commandline) plus `-Entry`'s keys, `profiles.defaults` = `-Defaults`, and `schemes = @()`;
    - `script:Read-Fixture` reads it back through `ConvertFrom-JsoncText -Json`.
  - Mocks: `Find-WTSettingsPath { $script:fakeSettings }`, `Get-TerminalKind { 'WindowsTerminal' }`, `Show-UpdateNoticeIfAvailable {}`, `Confirm-Action { $false }`. `Get-StyleBundledBackground` stays real; everything it can answer is built here, so nothing is fetched.
  - `$script:note = @(Write-WTDefaultsBackgroundClearedNote 6>&1 | ForEach-Object { "$_" })`.
  ```powershell
  It 'says once, after "Style applied", that it cleared the image tstyles put on profiles.defaults' {
      $script:note.Count | Should -Be 2 -Because 'control: the printer this compares against'
      script:Write-Fixture -Defaults @{ backgroundImage = $script:ours; backgroundImageOpacity = 0.35
                                        backgroundImageStretchMode = 'uniformToFill'; backgroundImageAlignment = 'center' }
      $lines = @(Apply-StyleDirect -StyleName 'nobg' -Target 'PowerShell' 6>&1 | ForEach-Object { "$_" })
      $s = script:Read-Fixture
      @($s.profiles.list)[0].colorScheme | Should -BeExactly 'nobg'
      @($script:TStylesBgFields | Where-Object { $s.profiles.defaults.PSObject.Properties.Match($_).Count -gt 0 }).Count | Should -Be 0
      (@($lines | Where-Object { $script:note -ccontains $_ }) -join "`n") | Should -BeExactly ($script:note -join "`n")
      $applied = [array]::IndexOf($lines, '  Style applied: ')
      $applied | Should -BeGreaterOrEqual 0
      [array]::IndexOf($lines, $script:note[0]) | Should -BeGreaterThan $applied
      Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
      Should -Invoke Get-TerminalKind -Times 1 -Exactly
      Should -Invoke Show-UpdateNoticeIfAvailable -Times 1 -Exactly
      Should -Invoke Confirm-Action -Times 0 -Exactly
  }
  It 'says nothing of profiles.defaults when <Name>' -ForEach @(
      @{ Name = 'the image on it is the user''s';       Style = 'nobg';   T = 'PowerShell'; Own = $null;    Inh = 'theirs'; Left = 'theirs' }
      @{ Name = 'the style writes its own image';       Style = 'withbg'; T = 'PowerShell'; Own = $null;    Inh = 'ours';   Left = 'ours' }
      @{ Name = 'it is the target';                     Style = 'nobg';   T = 'defaults';   Own = $null;    Inh = 'ours';   Left = $null }
      @{ Name = 'the profile keeps its own image (C3)'; Style = 'quiet';  T = 'PowerShell'; Own = 'theirs'; Inh = 'ours';   Left = 'ours' }
  ) {
      $entry = @{}; if ($Own) { $entry.backgroundImage = $script:paths[$Own] }
      script:Write-Fixture -Entry $entry -Defaults @{ backgroundImage = $script:paths[$Inh]; backgroundImageOpacity = 0.35 }
      $lines = @(Apply-StyleDirect -StyleName $Style -Target $T 6>&1 | ForEach-Object { "$_" })
      $s = script:Read-Fixture
      $styled = if ($T -ceq 'defaults') { $s.profiles.defaults } else { @($s.profiles.list)[0] }
      $styled.colorScheme | Should -BeExactly $Style -Because 'the premise: the file was written'
      $lines -ccontains '  Style applied: ' | Should -BeTrue
      if ($Left) { $s.profiles.defaults.backgroundImage | Should -BeExactly $script:paths[$Left] }
      else { $s.profiles.defaults.PSObject.Properties.Match('backgroundImage').Count | Should -Be 0 }
      if ($Own) { @($s.profiles.list)[0].backgroundImage | Should -BeExactly $script:paths[$Own] }
      @($lines | Where-Object { $script:note -ccontains $_ }).Count | Should -Be 0
      Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
  }
  ```
  **`Describe 'the picker''s Enter says when it cleared the image tstyles put on profiles.defaults'`.** BeforeEach:
  - Data root: as FilePreviewSession.Tests.ps1:27-31, a fresh data root under a GUID folder of `$TestDrive`, saved and restored.
  - Style `nobg` in `<data>/styles/nobg`, its path in `$script:nobg` (the It's `-StyleDir`): scheme `{"name":"nobg","background":"#101010","foreground":"#f0f0f0"}`, theme `{"colorScheme":"nobg","opacity":85}`.
  - `$script:p = <sand>/settings.json`.
  - `$script:paths`: `ours` is `Join-Path $script:TStylesDataRoot 'cache/eva/background.gif'`; `theirs` is as above.
  - Mocks: `Get-StyleBundledBackground { $null }` and `Confirm-Action { $false }`.
  - `$script:note`, as above.
  ```powershell
  It '<Name>' -ForEach @(
      @{ Name = 'says once that Enter cleared the image tstyles put on profiles.defaults'; Inh = 'ours';   Cleared = $true }
      @{ Name = 'says nothing of profiles.defaults when the image there is the user''s';  Inh = 'theirs'; Cleared = $false }
  ) {
      [System.IO.File]::WriteAllText($script:p, ([pscustomobject]@{ schemes = @(); profiles = [pscustomobject]@{
          defaults = [pscustomobject]@{ backgroundImage = $script:paths[$Inh]; backgroundImageOpacity = 0.35 }
          list     = @([pscustomobject]@{ guid = '{a}'; name = 'PowerShell' }) } } | ConvertTo-Json -Depth 10), $script:enc)
      $s = New-FilePreviewSession -Kind WindowsTerminal -Path $script:p -By picker -TargetName 'PowerShell'
      $c = Complete-PickerSettingsCommit -Session $s -BeforeChange { param($From, $Report) } -StyleDir $script:nobg `
               -TargetName 'PowerShell' -BackgroundImage '' -BackgroundImageProvided $false
      $c.Status | Should -BeExactly 'done'
      [bool]$c.Report.DefaultsBackgroundCleared | Should -Be $Cleared
      $d = (ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:p, $script:enc))).profiles.defaults
      $d.PSObject.Properties.Match('backgroundImage').Count | Should -Be ([int](-not $Cleared))
      $lines = @(Write-PickerCommitSettingsNote -StyleName 'nobg' -Payload (Get-StyleSettingsPayload -StyleDir $script:nobg) `
                     -Report $c.Report 6>&1 | ForEach-Object { "$_" })
      (@($lines | Where-Object { $script:note -ccontains $_ }) -join "`n") | Should -BeExactly (@($script:note | Where-Object { $Cleared }) -join "`n")
      if ($Cleared) { $lines[-1] | Should -BeExactly '' -Because 'the closing blank line covers the note' }
      Should -Invoke Get-StyleBundledBackground -Times 1 -Exactly -Because 'the merge runs once per commit'
      Should -Invoke Confirm-Action -Times 0 -Exactly
  }
  ```
  **(b) `tests/Apply-PromptStep.Tests.ps1`**, after Task 1's Describe, in T0's harness (`$script:runApply`, :73-157). The harness writes settings.json before `-Seed` runs (:110-125). It always passes `BackgroundImage = ''` (:128), which removes the image.
  ```powershell
  Describe 'apply.ps1 says it cleared the image tstyles put on profiles.defaults' {
      It 'prints the two lines once, after settings.json updated.' {
          $seed = {
              param($DataRoot)
              $d = Join-Path (Join-Path $DataRoot 'styles') 'nobg'
              [void][System.IO.Directory]::CreateDirectory($d)
              [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{"name":"nobg","background":"#101010","foreground":"#f0f0f0"}', $script:utf8)
              [System.IO.File]::WriteAllText((Join-Path $d 'theme.json'), '{"colorScheme":"nobg"}', $script:utf8)
              $s = [ordered]@{ schemes = @(); profiles = [ordered]@{
                  defaults = [ordered]@{ backgroundImage = (Join-Path $DataRoot 'cache/eva/background.gif') }
                  list     = @([ordered]@{ guid = '{a}'; name = 'PowerShell'; source = 'Windows.Terminal.PowershellCore' }) } }
              [System.IO.File]::WriteAllText((Join-Path (Join-Path $TestDrive 'defaults-clear') 'settings.json'), ($s | ConvertTo-Json -Depth 10), $script:utf8)
          }
          $r = & $script:runApply -Case 'defaults-clear' -ApplyArgs @{ Style = 'nobg'; Target = 'PowerShell' } `
                  -ProfileText $script:handProfile -Seed $seed
          $r.Code | Should -Be 0 -Because "the run must have reached its end: $($r.Out)"
          $r.Settings.profiles.defaults.PSObject.Properties.Match('backgroundImage').Count | Should -Be 0 -Because 'the premise: the merge cleared it'
          $lines = @($r.Out -split '\r?\n' | ForEach-Object { ($_ -replace "$([char]27)\[[0-9;]*m", '').TrimEnd() })
          $first = '  A background image tstyles put on profiles.defaults was cleared too, or this profile would'
          @($lines | Where-Object { $_ -ceq $first }).Count | Should -Be 1
          @($lines | Where-Object { $_ -ceq '  now show it -- every profile inheriting it loses the image.' }).Count | Should -Be 1
          $lines -ccontains 'settings.json updated.' | Should -BeTrue
          [array]::IndexOf($lines, $first) | Should -BeGreaterThan ([array]::IndexOf($lines, 'settings.json updated.'))
      }
  }
  ```
  **(c) `tests/Delete-Style.Tests.ps1`.** In both Its below:
  - `$clauseText` is the literal `'; if it writes no image of its own, the background image tstyles put on profiles.defaults is cleared too, and every profile inheriting it loses it'`, assigned first in each It. Not `$clause`: PowerShell names ignore case, so `$clause` is each row's `-ForEach` key `Clause`, and assigning it would overwrite the row's flag.
  - `$theirs` is built as at Reset-StyleDirect.Tests.ps1:417-419.

  The first It goes in the Describe at 1057, after 1103. That Describe has split roots, and eva is active.
  ```powershell
  It '<Name>' -ForEach @(
      @{ Name = 'says the bundled re-apply may clear the image tstyles put on profiles.defaults'; Own = $false; Clause = $true }
      @{ Name = 'says nothing of profiles.defaults over an image of the user''s own';             Own = $true;  Clause = $false }
  ) {
      $ps = [ordered]@{ name = 'PS'; guid = '{x}'; colorScheme = 'eva' }
      if ($Own) { $ps.backgroundImage = $theirs }
      $defaults = [pscustomobject]@{ backgroundImage = (Join-Path $script:TStylesModuleRoot 'styles/eva/background.gif') }
      [System.IO.File]::WriteAllText($script:fakeSettings, ([pscustomobject]@{ schemes = @([pscustomobject]@{ name = 'eva' })
          profiles = [pscustomobject]@{ defaults = $defaults; list = @([pscustomobject]$ps) } } | ConvertTo-Json -Depth 10),
          [System.Text.UTF8Encoding]::new($false))
      $plan = Get-StyleDeletePlan -Name 'eva' -Target 'PS'
      $plan.StyleHolder | Should -BeExactly 'entry' -Because 'the RE-APPLY line at 735, not the one to profiles.defaults'
      $plan.ReapplyMayClearDefaultsImage | Should -Be $Clause
      $line = "  - RE-APPLY the bundled 'eva' now, because yours is the active style" + @('', $clauseText)[[int]$Clause]
      @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" } | Where-Object { $_ -ceq $line }).Count | Should -Be 1
      Should -Invoke Find-WTSettingsPath -Times 1 -Exactly -Because 'the plan parses settings.json once, in Get-StyleDeleteHolder'
  }
  ```
  The second It goes in the Describe at 1787, after 1833. There mine-dark is in use and wears PS:
  ```powershell
  It 'says the re-apply of the style in use may clear the image tstyles put on profiles.defaults when <Name>' -ForEach @(
      @{ Name = 'the profile shows that image';                  Own = $null;    Clause = $true }
      @{ Name = 'the profile shows its own image, from mine';    Own = 'mine';   Clause = $true }
      @{ Name = 'the profile shows an image of the user''s own'; Own = 'theirs'; Clause = $false }
  ) {
      $enc = [System.Text.UTF8Encoding]::new($false)
      $s = ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:fakeSettings, $enc))
      $s.profiles | Add-Member -NotePropertyName defaults -NotePropertyValue ([pscustomobject]@{ backgroundImage = (Join-Path $script:root 'styles/eva/background.gif') })
      $imageOf = @{ mine = (Join-Path $script:mineDir 'background.png'); theirs = $theirs }
      if ($Own) { @($s.profiles.list)[0] | Add-Member -NotePropertyName backgroundImage -NotePropertyValue $imageOf[$Own] }
      [System.IO.File]::WriteAllText($script:fakeSettings, ($s | ConvertTo-Json -Depth 32), $enc)
      $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
      $plan.ReapplyChild | Should -BeExactly 'mine-dark' -Because 'otherwise no RE-APPLY line is printed and this measures nothing'
      $plan.ReapplyMayClearDefaultsImage | Should -Be $Clause
      $line = "  - RE-APPLY 'mine-dark' now, because it is the style in use and its background changes" + @('', $clauseText)[[int]$Clause]
      @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" } | Where-Object { $_ -ceq $line }).Count | Should -Be 1
      Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
  }
  ```
  **(d) `tests/Reset-StyleDirect.Tests.ps1`.** This is done here, not in Step 6, because Step 4 runs this file.

  Rename line 379 to `'clears a TerminalStyles background off profiles.defaults, which the profile would show once its own is gone'`. Its fixture gives the entry rain's image, so "which is what the profile was showing" was false.

  Lines 435-446 become:
  ```powershell
  It 'says it cleared the image off profiles.defaults in the words every apply uses' {
      Write-WTDefaultsBackgroundClearedNote
      $note = @($script:out | ForEach-Object { $_ }); $script:out.Clear()
      $note.Count | Should -Be 2 -Because 'control: the printer this compares against'
      script:Write-InheritFixture -DefaultsBackground $script:ourEvaBg
      Reset-StyleDirect -Target 'PowerShell'
      (@($script:out | Where-Object { $note -ccontains $_ }) -join "`n") | Should -BeExactly ($note -join "`n")
      @($script:out | Where-Object { $_.Contains('it was showing') }).Count | Should -Be 0
      Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
      Should -Invoke Write-SettingsFile -Times 1 -Exactly
  }
  ```
  **(e) `tests/Background-Carryover.Tests.ps1`: the oracle.** `script:Merge` (100-104) becomes:
  ```powershell
  function script:Merge {
      param($Settings, [string]$StyleDir, [string]$TargetName = 'PowerShell',
            [string]$BackgroundImage = '', [bool]$BackgroundImageProvided = $false, [hashtable]$Report = @{})
      # The DefaultsBackgroundCleared oracle, on every merge in this file: a
      # before/after comparison of profiles.defaults, not a second predicate.
      $before = ConvertTo-CanonicalJson -Value (script:GetDefaults $Settings)
      $out = Merge-StyleIntoSettings -Settings $Settings -StyleDir $StyleDir -TargetName $TargetName `
          -BackgroundImage $BackgroundImage -BackgroundImageProvided $BackgroundImageProvided -Report $Report
      $changed = ($TargetName -cne 'defaults') -and ((ConvertTo-CanonicalJson -Value (script:GetDefaults $out)) -cne $before)
      [bool]$Report.DefaultsBackgroundCleared | Should -Be $changed `
          -Because 'it is set exactly when profiles.defaults changed, and never for an apply to defaults itself'
      $out
  }
  ```
  Route through it:
  - the direct calls at 335-336 (`-BackgroundImage 'C:\pics\chosen.png' -BackgroundImageProvided $true`);
  - the direct calls at 404-405 (`''`, `$true`);
  - every direct `Merge-StyleIntoSettings` call Task 5 added to this file, passing its `-Report $r` on.

  Then add this It after 464:
  ```powershell
  It 'reports that it cleared our image off defaults, and not the user''s' {
      $r = @{}
      $null = script:Merge -Settings (script:New-Settings -Defaults @{ backgroundImage = $script:managedBg }) -StyleDir $script:noBgDir -Report $r
      $r.DefaultsBackgroundCleared | Should -BeTrue
      $r = @{}
      $null = script:Merge -Settings (script:New-Settings -Defaults @{ backgroundImage = $script:usersBg }) -StyleDir $script:noBgDir -Report $r
      [bool]$r.DefaultsBackgroundCleared | Should -BeFalse
  }
  ```
  **(f) `tests/Picker-SettingsPayload.Tests.ps1`**: a sibling of the It that ends at 352, in the Describe at 312.
  ```powershell
  It '<Name> says it cleared the image on profiles.defaults through the one printer, and words none of it itself' -ForEach @(
      @{ Name = 'Write-PickerCommitSettingsNote' }, @{ Name = 'Apply-StyleDirect' }, @{ Name = 'apply.ps1' }, @{ Name = 'Reset-StyleDirect' }
  ) {
      $ast = if ($Name -ceq 'apply.ps1') {
          [System.Management.Automation.Language.Parser]::ParseFile(
              (Join-Path (Get-Module TerminalStyles).ModuleBase 'apply.ps1'), [ref]$null, [ref]$null)
      } else { (Get-Command $Name).ScriptBlock.Ast }
      $ast | Should -Not -BeNullOrEmpty
      @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and
          $n.GetCommandName() -ceq 'Write-WTDefaultsBackgroundClearedNote' }, $true)).Count | Should -Be 1
      @($ast.FindAll({ param($n) ($n -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
          $n -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) -and
          $n.Value.Contains('inheriting it loses the image') }, $true)).Count | Should -Be 0 -Because 'the wording lives in the printer alone'
  }
  ```
  No fixture holds a JSONC comment, so `run-pester-ps51json.sh` is not needed.

- [ ] **Step 2: Run them and watch them fail**

  Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/WTDefaultsBackgroundCleared.Tests.ps1 tests/Apply-PromptStep.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Reset-StyleDirect.Tests.ps1 tests/Background-Carryover.Tests.ps1 tests/Picker-SettingsPayload.Tests.ps1 2>&1 | tail -3`. Then read the failures with `sed 's/\x1b\[[0-9;]*m//g' <log> | grep -E '^\s*\[-\]|Tests Passed'`.

  Expected: `exit=1`.
  - (a) and (d)'s rewrite fail with "The term 'Write-WTDefaultsBackgroundClearedNote' is not recognized". In two Describes of (a) it is the BeforeEach that fails.
  - (b) passes its premise, then fails with "Expected 1, but got 0.".
  - (c) fails at `ReapplyMayClearDefaultsImage`: "Expected $true, but got $null." on the clause rows, and "Expected $false, but got $null." on the others.
  - (e) fails inside `script:Merge` with "Expected $true, because it is set exactly when profiles.defaults changed, and never for an apply to defaults itself, but got $false." on the merges that clear (356, 390, 399, 420, and the new It). The other merges pass.
  - (f) fails all four rows with "Expected 1, but got 0.".
  - Reset's renamed test passes.

- [ ] **Step 3: Implement**

  **Merge (lib/wtsettings.ps1).** Set `if ($Report) { $Report.DefaultsBackgroundCleared = $true }` inside the block that removes the four background keys from the `profiles.defaults` entry (1529-1535), under the guard Task 5 gave it, `$shown.DefaultsManaged -and (-not $entryWillShadow)`.
  - Set it only there, and never initialise the key.
  - The guard needs a managed `backgroundImage` on that entry, and the loop removes it. So the flag means `profiles.defaults` changed, which (e) holds it to.

  **Printer (lib/wtsettings.ps1)**, directly after `Write-StyleSettingsNote`:
  ```powershell
  function Write-WTDefaultsBackgroundClearedNote {
      # One printer for the clear of tstyles' image on profiles.defaults, for every
      # committing apply and for reset. True wherever it is printed: the clear runs
      # only when the profile is left with no image of its own.
      [CmdletBinding()]
      param()
      Write-Host '  A background image tstyles put on profiles.defaults was cleared too, or this profile would' -ForegroundColor DarkGray
      Write-Host '  now show it -- every profile inheriting it loses the image.' -ForegroundColor DarkGray
  }
  ```
  **Apply-StyleDirect.**
  - Task 5's report hashtable is `$bgReport`, which Task 5 assigns beside `$merged = $null` (1481), inside the `else` arm. Move that `$bgReport = @{}` up to just before `if (-not $payload.Ok)` (1447), so both arms have it.
  - Directly after `Write-Host $StyleName -ForegroundColor Green` (1534), before the prompt note, add `if ($bgReport['DefaultsBackgroundCleared']) { Write-WTDefaultsBackgroundClearedNote }`. Use index syntax, because the apply.ps1 copy of this line runs under whatever strict mode a `$PROFILE` set (Task 5).

  **apply.ps1.** Add the same line after `Write-Host "settings.json updated." -ForegroundColor Green` (250), inside `if ($payload.Ok)`. It reads the hashtable Task 5 passes after `-BackgroundImageProvided $bgProvided`.

  **`Write-PickerCommitSettingsNote`.** When `$Report.DefaultsBackgroundCleared` is set, add `@(Write-WTDefaultsBackgroundClearedNote 6>&1)` to the captured records, after the settings note's and before the count check. The one closing `Write-Host ""` then covers it. `Complete-PickerSettingsCommit` is not changed, because it already returns the report (Task 5).

  **Reset (2269-2275).** Keep `if ($clearedDefaultsBg)`, and replace lines 2273-2274 with `Write-WTDefaultsBackgroundClearedNote`. Task 7 narrows the guard.

  **Delete (lib/deletestyle.ps1).**
  - `Get-StyleDeleteHolder`: `$unknown` (397) gains `Settings = $null; Resolved = $null`. The result at 417 gains `Settings = $settings; Resolved = $resolved`.
  - The plan object gains `ReapplyMayClearDefaultsImage = $false`.
  - One local scriptblock decides the flag for a holder result. It is `$false` when `Resolved` is missing, not `Ok`, or `IsDefaults`. Otherwise it is `[bool]($shown.Managed -and $shown.DefaultsManaged)` over `Get-WTShownBackground -Settings $Held.Settings -ResolvedTarget $Held.Resolved`.
  - Where the flag is set:
    - in the block at 509-515, from `$held`, when `$plan.RevealDir -and $plan.StyleHolder -ne 'defaults'`. That is the case that prints line 735; holder 'defaults' prints line 718, an apply to defaults itself;
    - in the child block at 535-540, from `$childHeld`, when its holder is `'entry'`.
  - WasActive and ReapplyChild never both hold, so one flag serves both lines.
  - `Show-StyleDeletePlan`:
    - add a local `$clearsDefaultsImage = 'the background image tstyles put on profiles.defaults is cleared too, and every profile inheriting it loses it'`;
    - when the flag is set, lines 735 and 777 append `'; if it writes no image of its own, ' + $clearsDefaultsImage`;
    - Task 7's RESET clause is `'; ' + $clearsDefaultsImage`.

- [ ] **Step 4: Run them and watch them pass**

  Run the Step 2 command. Expected: `exit=0`.

- [ ] **Step 5: Messages, help, wiki and CHANGELOG**

  **`lib/help.ps1:77-80`** become these ten lines, each in the file's form `"                           <text>",`:
  ```
  there styles all of them. A later style
  that writes no image (it has none, it
  could not be fetched, or its theme.json
  takes none), applied to defaults, clears
  the image tstyles put there. Applied
  to a profile that is not showing an image
  you set yourself, it clears the image
  tstyles put on defaults too: every
  profile inheriting it loses it, and the
  apply says so.
  ```
  **`docs/wiki/Using-tstyles.md:192-195`.** The text from "That is also" through "loses that image too." becomes the following, wrapped at the paragraph's width: "A later style that writes no background image (it has none, it could not be fetched, or its theme.json has no `{{BACKGROUND_IMAGE}}` to take it) clears the image TerminalStyles put on `defaults` when it is applied there. Applied to a profile that is not showing an image you set yourself, it clears that image from `defaults` too: every profile inheriting it loses it, and the apply says so."

  **`CHANGELOG.md`, `[Unreleased]` / `### Fixed`:**
  "- **An apply that clears the background image tstyles put on `profiles.defaults` now says so.** When a style that writes no image of its own is applied to a profile showing an image tstyles installed, `Merge-StyleIntoSettings` also clears the one tstyles put on `profiles.defaults`, or the profile would go on showing it. That has been deliberate since 0.8.26, but the merge had no way to tell its caller. So `tstyles <name>`, `tstyles random`, the re-apply `tstyles delete` runs, the tuner's and the creator's saves, the picker's Enter and `apply.ps1` took the image off every profile inheriting it without a word. The merge now reports the clear (`-Report`'s `DefaultsBackgroundCleared`), and each of them prints the two lines `tstyles reset` prints, from one printer, `Write-WTDefaultsBackgroundClearedNote`. Reset's own lines said the image was the one the profile "was showing", which was false when the profile had an image of its own. `tstyles delete`'s listing says so before it asks. When the profile shows an image tstyles installed and `profiles.defaults` holds one, its RE-APPLY line adds that a style writing no image of its own clears that one too. The picker's late commit, which runs only after an error, still says nothing."

  **Comments:**
  - Merge (1516-1528): add that the clear is reported on `-Report`, so that every caller can say it.
  - Reset (2270-2272): "One printer for this sentence (Write-WTDefaultsBackgroundClearedNote), so reset and every apply say it alike. It is true here because the profile's own background was stripped above."

- [ ] **Step 6: Move every test that pins a changed sentence or behaviour**
  - `tests/Reset-StyleDirect.Tests.ps1:379` and `:435-446` were moved in Step 1.
  - These need no change:
    - `tests/Delete-Style.Tests.ps1:1086`, `:1099` and `:1829` use `Should -Match` on the start of the line, and their fixtures hold no image on profiles.defaults, so no clause is appended.
    - `tests/Target-Defaults-Documented.Tests.ps1:94-95` still pass, because help keeps "profiles.defaults" (74) and "inherit".
  - No test pins reset's old words ("it was showing", "lived on profiles.defaults"). A grep of tests/ finds only the comment at Reset-StyleDirect.Tests.ps1:436, which Step 1 replaces.

- [ ] **Step 7: Run this task's tests, then the whole suite**

  Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/WTDefaultsBackgroundCleared.Tests.ps1 tests/Apply-PromptStep.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Reset-StyleDirect.Tests.ps1 tests/Background-Carryover.Tests.ps1 tests/Picker-SettingsPayload.Tests.ps1 tests/FilePreviewSession.Tests.ps1 tests/Select-StyleThemeFields.Tests.ps1 tests/Apply-UsesTheLibrary.Tests.ps1 tests/Show-TerminalStyleHelp.Tests.ps1 tests/Get-TerminalStyleHelpData.Tests.ps1 tests/Target-Defaults-Documented.Tests.ps1 tests/Splat-Variables-Defined.Tests.ps1 2>&1 | tail -3`. Then run `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests 2>&1 | tail -3`.

  Expected: `exit=0` for both.

- [ ] **Step 8: Commit**

```bash
git add lib/wtsettings.ps1 lib/applystyle.ps1 apply.ps1 lib/picker.ps1 lib/deletestyle.ps1 lib/help.ps1 docs/wiki/Using-tstyles.md CHANGELOG.md tests/WTDefaultsBackgroundCleared.Tests.ps1 tests/Apply-PromptStep.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Reset-StyleDirect.Tests.ps1 tests/Background-Carryover.Tests.ps1 tests/Picker-SettingsPayload.Tests.ps1
git commit -m "Say when an apply clears the image tstyles put on profiles.defaults"
```

### Task 7 (T6): Reset keeps an image that is not tstyles', and says what it removes

Reset strips the four background keys only when `Get-WTResetBackgroundAction` says `Strip`. That happens when the image the profile shows is tstyles' (`Test-ManagedBackgroundPath`, reached through Task 5's `Get-WTShownBackground`), when no image is shown, or when the colorScheme is `tstyles create`. The last case is the one stated exception: creator.ps1:249-250 previews the user's own picture. The nine other keys are stripped as today. The image tstyles put on `profiles.defaults` is cleared with the profile only when the profile is left with no image of its own. Delete's listing asks the same helper, so the rule exists once.

This task must not leave a second image-ownership test (reset's inline one goes), and it must not leave a sentence saying "your own settings are left alone" (Anti-goals). Every reset claim names what reset removes and where a replaced value may still be found (Goal 1).

**Files:**
- Modify: `lib/wtsettings.ps1`. Add `Get-WTResetBackgroundAction` directly after `Get-WTShownBackground` (Task 5). Change the note's tail at lines 380-381 and the docstring sentence at 285-287 that says an apply writes nothing "a reset cannot take back".
- Modify: `lib/applystyle.ps1`, `Reset-StyleDirect`:
  - the header comment (1948-1955);
  - the refusal line (2104);
  - the strip (2120-2127), with the helper called just above it;
  - the defaults clear (2129-2170): its comment, and the guard, whose inline ownership test at 2158-2162 goes;
  - the sign-off (2259-2268).
  The write condition (2203-2205) stays as it is.
- Modify: `lib/deletestyle.ps1`: `Get-StyleDeletePlan`'s object (434-443) and its Windows Terminal block (509-515); `Show-StyleDeletePlan`'s RESET lines (720, 737).
- Modify: `lib/help.ps1` (146-148, 178-180), `docs/wiki/Using-tstyles.md` (37, 204, 212-214, 219-220, 238-239, 244-247), `docs/index.html` (344), `docs/wiki/Scripting-and-Recovery.md` (111-116), `docs/wiki/Background-Images.md` (27-30), `docs/wiki/Creating-a-Style.md` (70-71), and `CHANGELOG.md` (`[Unreleased]` / `### Fixed`, at the end of the list, after line 22 today).
- Test: `tests/Reset-StyleDirect.Tests.ps1`: the fixture's image at line 37, and two new Describes after line 514.
- Test: `tests/Delete-Style.Tests.ps1`: a new Describe after line 930.
- Test: `tests/Select-StyleThemeFields.Tests.ps1`: lines 179 and 191, which pin the note's tail.

These line numbers are at 81dc10d. Tasks 1-6 move them, so find each place by its text. Task 6 already swapped reset's lines 2269-2275 for `Write-WTDefaultsBackgroundClearedNote`; this task only narrows the guard that feeds it.

**Interfaces:**
- Consumes:
  - `Test-WTSchemeNameEqual -A <string> -B <string>` -> `[bool]` (Task 2).
  - `Get-WTShownBackground -Settings <object> -ResolvedTarget <object>` -> `@{ Path; From = 'entry'|'defaults'|'none'; Managed; Defaults; DefaultsManaged }` (Task 5).
  - `Write-WTDefaultsBackgroundClearedNote` (Task 6). Reset prints it through the `$clearedDefaultsBg` guard, and the tests compare against its output.
- Produces:
  - `Get-WTResetBackgroundAction -Settings <object> -ResolvedTarget <object>` -> `@{ Strip = [bool]; Kept = <string or $null>; ClearDefaults = [bool] }`. It is pure, it never throws, and `-ResolvedTarget` is untyped, as on `Get-WTStyleHolder`.
  - `Get-StyleDeletePlan` gains `ResetKeepsBackground` (the helper's `Kept`, default `$null`) and `ResetClearsDefaultsImage` (its `ClearDefaults`, default `$false`). Both are set only where the listing prints a Windows Terminal RESET line.
  - Consumed, not added here: `Get-StyleDeleteHolder`'s `Settings` and `Resolved` (Task 6), the parse and the `Resolve-WTProfileTarget` result it already computes, both `$null` on 'unknown'.

- [ ] **Step 1: Write the failing tests**

  **(a) Fixture move.** In `tests/Reset-StyleDirect.Tests.ps1:37`, `backgroundImage = 'C:\bg.gif'` becomes `backgroundImage = (Join-Path $script:TStylesModuleRoot 'styles/eva/background.gif')`. `C:\bg.gif` is not tstyles' on any leg, so after Step 3 reset would keep it and the strip test at 55-61 would fail. On a managed path that test keeps measuring the strip. It passes before and after the change. It is done here, not in Step 6, because Step 4 runs this file.

  **(b) New `Describe 'Get-WTResetBackgroundAction'`**, in `InModuleScope`, after line 514.

  BeforeEach:
  - Save the three roots, and set `$script:TStylesModuleRoot` and `$script:TStylesDataRoot` to `Join-Path $TestDrive 'mod'` and `'data'`. This is path math only; nothing is written. AfterEach restores the roots, as Delete-Style.Tests.ps1:774-776 and 813-817 do.
  - `$script:theirs` as at 417-419.
  - `$script:ours = Join-Path $script:TStylesModuleRoot 'styles/eva/background.gif'`.

  Each row builds settings text, parsed with `ConvertFrom-JsoncText -Json`, with one list profile `PowerShell` (guid `{x}`, colorScheme `<Scheme>`) and a `defaults` block:
  - `<Own>` goes on the target's own entry: the profile for `PowerShell`, the defaults block for `defaults`. It is `backgroundImage = <path>` plus `backgroundImageOpacity = 0.3`, or, for `keys`, `backgroundImageOpacity = 0.3` alone.
  - `<Inh>` goes on the defaults block as `backgroundImage = <path>` plus `backgroundImageOpacity = 0.35`.
  - `$paths = @{ theirs = $script:theirs; ours = $script:ours }`.
  ```powershell
  It '<Name>' -ForEach @(
      @{ Name = 'keeps an image of the user''s own';                     T = 'PowerShell'; Scheme = 'eva';            Own = 'theirs'; Inh = $null;    Strip = $false; Kept = 'theirs'; Clear = $false }
      @{ Name = 'strips an image tstyles installed';                    T = 'PowerShell'; Scheme = 'eva';            Own = 'ours';   Inh = $null;    Strip = $true;  Kept = $null;    Clear = $false }
      @{ Name = 'strips companion keys when no image is shown';         T = 'PowerShell'; Scheme = 'eva';            Own = 'keys';   Inh = $null;    Strip = $true;  Kept = $null;    Clear = $false }
      @{ Name = 'strips the user''s image a tstyles create preview left'; T = 'PowerShell'; Scheme = 'tstyles create'; Own = 'theirs'; Inh = $null;    Strip = $true;  Kept = $null;    Clear = $false }
      @{ Name = 'clears tstyles'' image on defaults off a profile left with none'; T = 'PowerShell'; Scheme = 'eva'; Own = $null;    Inh = 'ours';   Strip = $true;  Kept = $null;    Clear = $true }
      @{ Name = 'leaves tstyles'' image on defaults when the profile keeps its own'; T = 'PowerShell'; Scheme = 'eva'; Own = 'theirs'; Inh = 'ours';   Strip = $false; Kept = 'theirs'; Clear = $false }
      @{ Name = 'keeps companion keys over the user''s image on defaults, naming it'; T = 'PowerShell'; Scheme = 'eva'; Own = 'keys';   Inh = 'theirs'; Strip = $false; Kept = 'theirs'; Clear = $false }
      @{ Name = 'names nothing for a profile holding none of the four'; T = 'PowerShell'; Scheme = 'eva';            Own = $null;    Inh = 'theirs'; Strip = $false; Kept = $null;    Clear = $false }
      @{ Name = 'keeps the user''s image on defaults itself';           T = 'defaults';   Scheme = 'eva';            Own = 'theirs'; Inh = $null;    Strip = $false; Kept = 'theirs'; Clear = $false }
      @{ Name = 'strips tstyles'' image on defaults itself';            T = 'defaults';   Scheme = 'eva';            Own = 'ours';   Inh = $null;    Strip = $true;  Kept = $null;    Clear = $false }
  ) {
      # build $s as described above
      $r = Get-WTResetBackgroundAction -Settings $s -ResolvedTarget (Resolve-WTProfileTarget -Settings $s -TargetName $T)
      $r.Strip | Should -Be $Strip
      if ($Kept) { $r.Kept | Should -BeExactly $paths[$Kept] } else { $r.Kept | Should -BeNullOrEmpty }
      $r.ClearDefaults | Should -Be $Clear
  }
  ```

  **(c) New `Describe 'Reset-StyleDirect keeps a background tstyles did not install'`**, in `InModuleScope`, after (b).

  BeforeEach:
  - Use the sandbox of `tests/Select-StyleThemeFields.Tests.ps1:219-247`: fresh module and data roots under `$TestDrive`, a style `eva` in that module root, the real `Write-SettingsFile` writing under `$TestDrive`, and the six mocks there (`Find-WTSettingsPath`, `Get-TerminalKind`, `Get-CurrentWTProfileName` 'PowerShell', `Get-TerminalStylesInstallKind`, `Show-UpdateNoticeIfAvailable`, `Get-StyleBundledBackground { $null }`). Save and restore the three roots as in (b).
  - Do not use the sandbox at 304-330. Its `Write-SettingsFile` mock writes nothing to disk, so a reset after an apply would read the file as it was before the apply, and refuse it.
  - eva's theme.json is `{"colorScheme":"eva","opacity":90,"backgroundImage":"{{BACKGROUND_IMAGE}}","backgroundImageOpacity":0.5,"backgroundImageStretchMode":"uniformToFill"}`.
  - `$script:theirs` and `$script:ours` as in (b). `$script:out = [System.Collections.ArrayList]::new()`, `Mock Write-Host { [void]$script:out.Add("$Object") }`, and `Mock Confirm-Action { $false }`.
  - `script:Write-BgFixture -Entry <dictionary> [-Defaults <dictionary>]` writes `$script:fakeSettings` with schemes `eva` and `tstyles create`, and profile `PowerShell` (guid `{x}`) plus `-Entry`'s keys. In this Describe `$script:fakeSettings` is `Join-Path $script:TStylesDataRoot 'bg-settings.json'`. It replaces the sandbox's `fake-settings.json`, and the `pwsh.exe` fixture at Select-StyleThemeFields.Tests.ps1:233-235 is not written. `Find-WTSettingsPath` returns this file, and the refusal It reads its bytes. `script:Get-BgSettings` reads that file back with `ConvertFrom-JsoncText -Json`, and `script:Get-BgEntry` returns its `PowerShell` profile.

  The finding's scenario:
  ```powershell
  It 'keeps <Name>, which tstyles did not install, with its opacity and stretch mode' -ForEach @(
      @{ Name = 'an image of the user''s own'; Keyword = $false }, @{ Name = 'desktopWallpaper'; Keyword = $true }
  ) {
      $image = if ($Keyword) { 'desktopWallpaper' } else { $script:theirs }
      script:Write-BgFixture -Entry ([ordered]@{ backgroundImage = $image; backgroundImageOpacity = 0.3; backgroundImageStretchMode = 'fill' })
      Apply-StyleDirect -StyleName 'eva' -Target 'PowerShell'
      $e = script:Get-BgEntry
      $e.colorScheme | Should -BeExactly 'eva' -Because 'the premise: the apply styled the profile'
      $e.backgroundImage | Should -BeExactly $image -Because 'the premise: an apply offering no image leaves the user''s'
      $e.backgroundImageOpacity | Should -Be 0.3
      $e.backgroundImageStretchMode | Should -BeExactly 'fill'
      $script:out.Clear()

      Reset-StyleDirect -Target 'PowerShell'

      $e = script:Get-BgEntry
      $e.backgroundImage | Should -BeExactly $image
      $e.backgroundImageOpacity | Should -Be 0.3
      $e.backgroundImageStretchMode | Should -BeExactly 'fill'
      $e.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
      $e.PSObject.Properties.Match('opacity').Count | Should -Be 0 -Because 'the nine other keys go as before'
      @($script:out | Where-Object { $_ -ceq "  Took the style off 'PowerShell'." }).Count | Should -Be 1
      @($script:out | Where-Object { $_ -ceq ('  Left its background as it is: the image it shows, ' + $image + ', is not one tstyles installed.') }).Count | Should -Be 1
      @($script:out | Where-Object { $_ -ceq "  Reset 'PowerShell' to its unstyled default." -or $_ -ceq "  Stripped every TerminalStyles field from 'PowerShell'." }).Count | Should -Be 0
      Should -Invoke Find-WTSettingsPath -Times 2 -Exactly
      Should -Invoke Get-StyleBundledBackground -Times 1 -Exactly
      Should -Invoke Confirm-Action -Times 0 -Exactly
  }
  ```
  These tests pass today, and guard the strip that stays:
  ```powershell
  It 'strips the background when <Name>' -ForEach @(
      @{ Name = 'the image it shows is one tstyles installed';        Scheme = 'eva';            Image = 'ours' }
      @{ Name = 'it shows no image';                                   Scheme = 'eva';            Image = $null }
      @{ Name = 'a tstyles create preview left the user''s image';     Scheme = 'tstyles create'; Image = 'theirs' }
  ) {
      $entry = [ordered]@{ colorScheme = $Scheme; backgroundImageOpacity = 0.3; backgroundImageStretchMode = 'fill' }
      if ($Image) { $entry.backgroundImage = @{ ours = $script:ours; theirs = $script:theirs }[$Image] }
      script:Write-BgFixture -Entry $entry
      Reset-StyleDirect -Target 'PowerShell'
      $e = script:Get-BgEntry
      @($script:TStylesBgFields | Where-Object { $e.PSObject.Properties.Match($_).Count -gt 0 }).Count | Should -Be 0
      $e.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
      @($script:out | Where-Object { $_ -ceq "  Reset 'PowerShell' to its unstyled default." }).Count | Should -Be 1
      @($script:out | Where-Object { $_ -ceq "  Took the style off 'PowerShell'." }).Count | Should -Be 0
      Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
      Should -Invoke Get-StyleBundledBackground -Times 0 -Exactly
  }
  ```
  ```powershell
  It 'leaves the image tstyles put on profiles.defaults, and says nothing of it, when the profile keeps its own' {
      Write-WTDefaultsBackgroundClearedNote
      $note = @($script:out | ForEach-Object { $_ }); $script:out.Clear()
      $note.Count | Should -Be 2 -Because 'control: the printer this compares against'
      script:Write-BgFixture -Entry ([ordered]@{ colorScheme = 'eva'; backgroundImage = $script:theirs; backgroundImageOpacity = 0.3 }) `
          -Defaults ([ordered]@{ backgroundImage = $script:ours; backgroundImageOpacity = 0.35
                                 backgroundImageStretchMode = 'uniformToFill'; backgroundImageAlignment = 'center' })
      Reset-StyleDirect -Target 'PowerShell'
      $s = script:Get-BgSettings
      $s.profiles.defaults.backgroundImage | Should -BeExactly $script:ours
      @($script:TStylesBgFields | Where-Object { $s.profiles.defaults.PSObject.Properties.Match($_).Count -gt 0 }).Count | Should -Be 4
      (script:Get-BgEntry).backgroundImage | Should -BeExactly $script:theirs
      (script:Get-BgEntry).PSObject.Properties.Match('colorScheme').Count | Should -Be 0 -Because 'the premise: the reset ran; a refused one passes every other line here'
      @($script:out | Where-Object { $_ -ceq "  Took the style off 'PowerShell'." }).Count | Should -Be 1
      @($script:out | Where-Object { $note -ccontains $_ }).Count | Should -Be 0
      Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
  }
  It 'says a profile it refuses was not touched, and promises nothing about the user''s settings' {
      script:Write-BgFixture -Entry ([ordered]@{ colorScheme = 'someone-elses'; backgroundImage = $script:theirs; opacity = 60 })
      $before = [System.IO.File]::ReadAllBytes($script:fakeSettings)
      Reset-StyleDirect -Target 'PowerShell'
      ([System.IO.File]::ReadAllBytes($script:fakeSettings) -join ',') | Should -BeExactly ($before -join ',')
      @($script:out | Where-Object { $_ -ceq '  Reset changes a profile only when its colorScheme shows a style put it there; nothing here was touched.' }).Count | Should -Be 1
      @($script:out | Where-Object { $_.Contains('left alone') }).Count | Should -Be 0
      Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
  }
  ```

  **(d) New `Describe 'the delete listing says what the reset keeps of a background, and what it clears'`** in `tests/Delete-Style.Tests.ps1`, after line 930.

  BeforeEach:
  - `script:Initialize-ActiveStyleFixture` (772-806) and the four mocks of 819-826, plus `Mock Confirm-Action { $false }`. AfterEach: `script:Restore-ActiveStyleFixture`.
  - `$script:theirs` as at Reset-StyleDirect.Tests.ps1:417-419.
  - `$script:ours = Join-Path $script:root 'styles/eva/background.gif'`. The fixture's root is both the module root and the data root.
  - `script:Set-PSBackground([string]$Image, [string]$DefaultsImage)` reads `$script:fakeSettings` with `ConvertFrom-JsoncText -Json`. When `$Image` is given, it adds `backgroundImage = $Image`, `backgroundImageOpacity = 0.3` and `backgroundImageStretchMode = 'fill'` to profile `PS`. When `$DefaultsImage` is given, it adds `profiles.defaults = @{ backgroundImage = $DefaultsImage; backgroundImageOpacity = 0.35 }`. Then it writes the file back.
  ```powershell
  It 'plans to keep an image tstyles did not install, and its RESET line says it stays' {
      script:Set-PSBackground -Image $script:theirs -DefaultsImage $script:ours
      $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
      $plan.WasActive | Should -BeTrue -Because 'otherwise no RESET line is printed and this measures nothing'
      $plan.StyleHolder | Should -BeExactly 'entry'
      $plan.ResetKeepsBackground | Should -BeExactly $script:theirs
      $plan.ResetClearsDefaultsImage | Should -BeFalse
      $lines = @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" })
      @($lines | Where-Object { $_ -ceq "  - RESET the terminal to take the style off it, because 'mine' is active; its background image stays: tstyles did not install it" }).Count | Should -Be 1
      @($lines | Where-Object { $_ -ceq "  - RESET the terminal to its unstyled default, because 'mine' is active" }).Count | Should -Be 0
      Should -Invoke Find-WTSettingsPath -Times 1 -Exactly -Because 'the plan parses settings.json once, in Get-StyleDeleteHolder'
  }
  It 'plans to clear the image tstyles put on profiles.defaults off a profile left with none, and says so' {
      script:Set-PSBackground -DefaultsImage $script:ours
      $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
      $plan.StyleHolder | Should -BeExactly 'entry'
      $plan.ResetClearsDefaultsImage | Should -BeTrue
      $plan.ResetKeepsBackground | Should -BeNullOrEmpty
      @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" } | Where-Object { $_ -ceq "  - RESET the terminal to its unstyled default, because 'mine' is active; the background image tstyles put on profiles.defaults is cleared too, and every profile inheriting it loses it" }).Count | Should -Be 1
      Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
  }
  It 'then keeps that image when the delete runs, as its listing said' {
      script:Set-PSBackground -Image $script:theirs
      Mock Confirm-Action { $true }
      Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' 6>&1 | Out-Null
      $ps = @((ConvertFrom-JsoncText -Json ([System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)))).profiles.list)[0]
      $ps.backgroundImage | Should -BeExactly $script:theirs
      $ps.backgroundImageOpacity | Should -Be 0.3
      $ps.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
      $ps.PSObject.Properties.Match('opacity').Count | Should -Be 0
      Should -Invoke Confirm-Action -Times 1 -Exactly
      Should -Invoke Find-WTSettingsPath -Times 2 -Exactly
  }
  It 'plans to keep an image the user set on profiles.defaults, and its RESET profiles.defaults line says it stays' {
      $obj = [pscustomobject]@{
          schemes  = @([pscustomobject]@{ name = 'mine' })
          profiles = [pscustomobject]@{
              defaults = [pscustomobject]@{ colorScheme = 'mine'; backgroundImage = $script:theirs; backgroundImageOpacity = 0.3 }
              list     = @([pscustomobject]@{ name = 'PS'; guid = '{x}' })
          }
      }
      [System.IO.File]::WriteAllText($script:fakeSettings, ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
      $plan = Get-StyleDeletePlan -Name 'mine' -Target 'PS'
      $plan.WasActive | Should -BeTrue -Because 'otherwise no RESET line is printed and this measures nothing'
      $plan.StyleHolder | Should -BeExactly 'defaults'
      $plan.ResetKeepsBackground | Should -BeExactly $script:theirs
      $plan.ResetClearsDefaultsImage | Should -BeFalse
      $lines = @(Show-StyleDeletePlan -Plan $plan 6>&1 | ForEach-Object { "$_" })
      @($lines | Where-Object { $_ -ceq "  - RESET profiles.defaults to take the style off it, because 'mine' is active there -- every profile inheriting it loses the style; its background image stays: tstyles did not install it" }).Count | Should -Be 1
      Should -Invoke Find-WTSettingsPath -Times 1 -Exactly
      Should -Invoke Confirm-Action -Times 0 -Exactly -Because 'a delete plan only lists; it never asks'
  }
  ```
  No fixture here holds a JSONC comment, so `run-pester-ps51json.sh` is not needed.

Review Focus 2, in Describe (c), on its sandbox (approach (b)'s promise and its converse). The image paths are built with nested `Join-Path`, so Windows gets one kind of separator:

```powershell
It 'after an apply with -BackgroundImage outside tstyles'' folders, reset keeps that image' {
    $image = Join-Path (Join-Path $TestDrive ('pics-' + [guid]::NewGuid().ToString('n'))) 'mine.png'
    [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $image))
    [System.IO.File]::WriteAllBytes($image, [byte[]](0x89, 0x50, 0x4E, 0x47))
    script:Write-BgFixture -Entry ([ordered]@{})
    Apply-StyleDirect -StyleName 'eva' -Target 'PowerShell' -BackgroundImage $image -BackgroundImageProvided $true
    (script:Get-BgEntry).backgroundImage | Should -BeExactly $image -Because 'the premise: the apply wrote the image it was given'
    $script:out.Clear()

    Reset-StyleDirect -Target 'PowerShell'

    $e = script:Get-BgEntry
    $e.backgroundImage | Should -BeExactly $image
    $e.backgroundImageOpacity | Should -Be 0.5
    $e.backgroundImageStretchMode | Should -BeExactly 'uniformToFill'
    $e.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
    @($script:out | Where-Object { $_ -ceq "  Took the style off 'PowerShell'." }).Count | Should -Be 1
    @($script:out | Where-Object { $_ -ceq ('  Left its background as it is: the image it shows, ' + $image + ', is not one tstyles installed.') }).Count | Should -Be 1
    Should -Invoke Find-WTSettingsPath -Times 2 -Exactly
}
It 'after an apply with -BackgroundImage under the data root''s cache, reset removes that image' {
    $image = Join-Path (Join-Path (Join-Path $script:TStylesDataRoot 'cache') 'eva') 'background.gif'
    [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $image))
    [System.IO.File]::WriteAllBytes($image, [byte[]](0x47, 0x49, 0x46))
    script:Write-BgFixture -Entry ([ordered]@{})
    Apply-StyleDirect -StyleName 'eva' -Target 'PowerShell' -BackgroundImage $image -BackgroundImageProvided $true
    (script:Get-BgEntry).backgroundImage | Should -BeExactly $image -Because 'the premise: the apply wrote the image it was given'
    $script:out.Clear()

    Reset-StyleDirect -Target 'PowerShell'

    $e = script:Get-BgEntry
    foreach ($k in 'backgroundImage', 'backgroundImageOpacity', 'backgroundImageStretchMode', 'colorScheme') {
        $e.PSObject.Properties.Match($k).Count | Should -Be 0 -Because $k
    }
    @($script:out | Where-Object { $_ -ceq "  Reset 'PowerShell' to its unstyled default." }).Count | Should -Be 1
    Should -Invoke Find-WTSettingsPath -Times 2 -Exactly
}
```

- [ ] **Step 2: Run them and watch them fail**

  Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Reset-StyleDirect.Tests.ps1 tests/Delete-Style.Tests.ps1 2>&1 | tail -3`, then read the failures with `sed 's/\x1b\[[0-9;]*m//g' <log> | grep -E '^\s*\[-\]|Tests Passed'`.

  Expected: `exit=1`.
  - Every row of (b) fails: "The term 'Get-WTResetBackgroundAction' is not recognized".
  - Both rows of 'keeps <Name>' fail at the first assertion after the reset (got `$null`), because applystyle.ps1:2120-2127 strips the image.
  - 'leaves the image tstyles put on profiles.defaults' fails at its first assertion after the reset, "Expected exactly '<ours>', but got $null.", because the guard at 2162 clears all four keys off `profiles.defaults` whatever the entry holds.
  - The refusal It fails with "Expected 1, but got 0.".
  - In (d), `ResetKeepsBackground` and `ResetClearsDefaultsImage` come back `$null`, and the delete run strips the image.
  - The three 'strips the background' rows and the 55-61 test pass.
  - Review Focus 2: the 'outside tstyles' folders' It fails at the first assertion after the reset (got `$null`), as 'keeps <Name>' does. The 'under the data root's cache' It passes, today and after: it is the converse guard, and it fails an implementation that keeps every image `-BackgroundImage` gave.

- [ ] **Step 3: Implement**

  **`Get-WTResetBackgroundAction`** (lib/wtsettings.ps1), with `param([AllowNull()]$Settings, [Parameter(Mandatory)]$ResolvedTarget)`:
  - `$shown = Get-WTShownBackground ...`. `$own` is the `$script:TStylesBgFields` present on `$ResolvedTarget.Entry`. `$creator` is true when the entry's own colorScheme passes `Test-WTSchemeNameEqual` against `$script:CreatorPreviewName`.
  - `Strip = $shown.Managed -or [string]::IsNullOrWhiteSpace([string]$shown.Path) -or $creator`. "No image is shown" is judged on the path, not on `From`, so an entry whose own key is `''` counts as showing none.
  - `Kept = [string]$shown.Path` when `-not Strip` and `$own` is not empty, else `$null`. It names the image on screen: the entry's own image, or the inherited one when the entry carries only companion keys.
  - `ClearDefaults = (-not $ResolvedTarget.IsDefaults) -and $shown.DefaultsManaged -and (Strip -or -not ($own -ccontains 'backgroundImage'))`. In words: the entry is left with no image of its own.
  - The docstring says that `Test-ManagedBackgroundPath` stays the only proof that an image is tstyles', with this creator clause as its one stated exception (applystyle.ps1:1759-1762, creator.ps1:249-250). It also says that reset and the delete plan both call this helper.

  **`Reset-StyleDirect`:**
  - After the refusal block returns and before the strip, call `$bgAction = Get-WTResetBackgroundAction -Settings $settings -ResolvedTarget $resolvedTarget`.
  - The strip loop skips `$script:TStylesBgFields` when `-not $bgAction.Strip`.
  - The defaults clear is guarded by `$bgAction.ClearDefaults`. It keeps the lookup of the inherited entry, for the object it strips, and loses `$inheritedBg` and the inline `Test-ManagedBackgroundPath` at 2158-2162.
  - Sign-off: when `$bgAction.Kept` is set, print `("  Took the style off '{0}'." -f $shownTarget)` in Green, then `("  Left its background as it is: the image it shows, {0}, is not one tstyles installed." -f (ConvertTo-VisibleText -Text $bgAction.Kept -SingleLine))` in DarkGray. Otherwise print today's three sentences. The inherited-scheme, defaults and prompt lines follow as before.
  - Line 2104 becomes `Write-Host "  Reset changes a profile only when its colorScheme shows a style put it there; nothing here was touched." -ForegroundColor DarkGray`.

  **Delete (lib/deletestyle.ps1):**
  - The plan reads `Settings` and `Resolved` from `Get-StyleDeleteHolder`'s result, where Task 6 put them, so settings.json is still parsed once.
  - The plan object gains `ResetKeepsBackground = $null; ResetClearsDefaultsImage = $false`.
  - At the end of the block at 509-515, when `-not $plan.RevealDir -and $plan.StyleHolder -in @('entry', 'defaults')`, run the helper on `$held.Settings`. Its target is `Resolve-WTProfileTarget -Settings $held.Settings -TargetName 'defaults'` for 'defaults', else `$held.Resolved`. `$held.Resolved` is `StyleTarget`, which is also the profile `Reset-StyleDirect`'s auto-detect picks when `ResetTarget` is empty.
  - `Show-StyleDeletePlan` line 720, when `ResetKeepsBackground` is set: `"  - RESET profiles.defaults to take the style off it, because '$($Plan.Name)' is active there -- every profile inheriting it loses the style; its background image stays: tstyles did not install it"`.
  - Line 737, when `ResetKeepsBackground` is set: `"  - RESET the terminal to take the style off it, because '$($Plan.Name)' is active; its background image stays: tstyles did not install it"`. Else, when `ResetClearsDefaultsImage` is set: `"  - RESET the terminal to its unstyled default, because '$($Plan.Name)' is active; the background image tstyles put on profiles.defaults is cleared too, and every profile inheriting it loses it"`. Keep that tail word for word the same as the tail of Task 6's RE-APPLY clause; one local string can serve both lines.
  - Both lines keep today's text otherwise. `Kept` and `ClearDefaults` cannot both hold, because a clear needs `Strip`.

- [ ] **Step 4: Run them and watch them pass**

  Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Reset-StyleDirect.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Background-Carryover.Tests.ps1 tests/Reset-FromRecords.Tests.ps1 tests/Duplicate-ProfileNames.Tests.ps1 tests/Preview-Recovery-Writers.Tests.ps1 2>&1 | tail -3`
  Expected: `exit=0`.

- [ ] **Step 5: Messages, help, wiki and CHANGELOG**

  **`lib/wtsettings.ps1:381`, the note's tail:** `'. A style sets only the keys tstyles reset knows on a profile: it removes them again, except a background image tstyles did not install.'` The docstring at 285-287 says the same thing.

  **`lib/help.ps1:146`:** `Summary = 'Take a style off a profile'`.

  **`lib/help.ps1:147-148`** become these seven lines:
  ```
  "Takes a style off the target profile. On Windows Terminal it removes",
  "the colour scheme, tab title, tab colour, cursor, acrylic, opacity,",
  "retro effect, font and padding keys whatever their value, a face set",
  "with 'tstyles font' included, and the background only when tstyles",
  "installed that image, no image shows, or a 'tstyles create' preview",
  "left it there. It does not bring back what a style replaced: the",
  "first copy, settings.json.bak-<timestamp>, may still have it.",
  ```

  **`lib/help.ps1:179-180`** become:
  ```
  "this tool put THERE is cleared along with the profile only when the",
  "profile is left with no image of its own -- which removes it from",
  "every profile inheriting it, so the command says so.",
  ```
  Show-TerminalStyleHelp.Tests.ps1:104 still passes, because "Elsewhere there is no settings.json" stays in the text.

  **`docs/wiki/Using-tstyles.md`:**
  - Line 37: `tstyles reset                     # Take the style off the active profile`.
  - Line 204: `To take a style off a profile:`.
  - Lines 212-214, up to "(open a new tab to see it).": "This removes the colour scheme, tab title, tab colour, cursor, acrylic, opacity, retro effect, font and padding keys whatever their value — a face set with `tstyles font` included — and the background only when TerminalStyles installed that image, no image shows, or a `tstyles create` preview left it there. It also removes the now-unused color scheme, and restores your own prompt (open a new tab to see it)."
  - Lines 219-220: "It writes a `settings.json.bak` first, on Windows Terminal only." This replaces the sentence with "the inverse of applying a style".
  - Lines 238-239, only the sentence "Fields you set on the profile by hand are left alone." (line 238 starts with "as it leaves VS Code's `settings.json`.", the end of the sentence before it, which stays), becomes: "On a Windows Terminal profile, keys other than those thirteen — colour scheme, tab title, tab colour, cursor, acrylic, opacity, retro effect, font, padding and the four background-image keys — are left alone. A value a style replaced does not come back: the first copy tstyles kept, `settings.json.bak-<timestamp>`, may still have it (see [Recovering from a bad write to `settings.json`](Scripting-and-Recovery.md#recovering-from-a-bad-write-to-settingsjson)). A background image you set yourself stays, unless a `tstyles create` preview left it there."
  - Lines 244-247: "A background image on `profiles.defaults` that TerminalStyles put there is cleared with the profile only when the profile would be left showing it, with no image of its own after the reset, and the command says so, because that clears it for every profile inheriting it."

  **`docs/index.html:344`:** `<span>Take the style off a profile</span>`.

  **`docs/wiki/Scripting-and-Recovery.md:111-116`:** "`tstyles reset` is not a substitute: it removes the keys a style may set, a value you set yourself for one of them included, and it cannot put back what the style overwrote — your own `colorScheme`, your `font.face`, or the JSONC comments a successful apply drops when it re-serializes the file. It keeps a background image TerminalStyles did not install, unless a `tstyles create` preview left it there. The two copies are the route back to the rest: the `.bak` until the next command that writes the file, and the first copy for as long as you keep it."

  **`docs/wiki/Background-Images.md:27-30`:** keep the first sentence, then: "A style that writes an image of its own replaces yours while it is applied, and `tstyles reset` does not bring yours back; the first copy of `settings.json` tstyles kept, `settings.json.bak-<timestamp>`, may still have it (see [Recovering from a bad write to `settings.json`](Scripting-and-Recovery.md#recovering-from-a-bad-write-to-settingsjson)). A style that writes no image leaves an image **you** set — your own picture, or Windows Terminal's `desktopWallpaper` — where it is. So does `tstyles reset`, unless a `tstyles create` preview left it there. An image you give with `-BackgroundImage <path>` from outside TerminalStyles' own folders counts as yours: reset keeps it, with the opacity, stretch mode and alignment the style wrote, and names it. One under those folders, such as the GIF a style downloads into TerminalStyles' cache or a style's own `background.*`, counts as TerminalStyles', and reset removes it."

  **`docs/wiki/Creating-a-Style.md:70-71`:** "Only the keys `tstyles reset` takes back off a Windows Terminal profile are applied:" becomes "Only the keys `tstyles reset` knows on a Windows Terminal profile are applied:". After "spelled exactly so." add: "Reset removes them again, except a background image TerminalStyles did not install, which it keeps." Task 5 rewords the start of this bullet; edit the sentence wherever it now sits.

  **`CHANGELOG.md`, `[Unreleased]` / `### Fixed`:**
  "- **`tstyles reset` keeps a background image tstyles did not install, and says what it removes.** Reset removed every key in `$script:TStylesThemeFields` from the profile whatever its value. So your own photo or Windows Terminal's `desktopWallpaper` went, with its opacity, stretch mode and alignment, an image you gave a style with `-BackgroundImage <path>` included, while `tstyles help reset`, the wiki and reset's own refusal said your own settings were left alone. The four background keys now follow `Test-ManagedBackgroundPath`, judged on the image the profile shows: its own, or else the one it inherits from `profiles.defaults` (`Get-WTResetBackgroundAction`, which `tstyles delete`'s listing asks too). Reset removes them when that image is one tstyles installed, when no image is shown, or when a `tstyles create` preview left it there. Otherwise it keeps them, prints `Took the style off '<name>'.` and names the image. The image tstyles put on `profiles.defaults` is cleared with the profile only when the profile is left with no image of its own. The nine other keys (colour scheme, tab title, tab colour, cursor, acrylic, opacity, retro effect, font and padding) are still removed whatever their value, a face set with `tstyles font` included, and a value a style replaced does not come back. The help, the wiki and the delete listing now say so, and point at the first copy, `settings.json.bak-<timestamp>`, which may still have it."

  **Comments:** the header at applystyle.ps1:1948-1955 ("revert ... to its unstyled default", "Inverse of Apply-StyleDirect"), the strip comment at 2120, and the defaults-clear comment at 2144-2147 describe the new rules.

- [ ] **Step 6: Move every test that pins a changed sentence or behaviour**
  - `tests/Select-StyleThemeFields.Tests.ps1:179` becomes `'  Not applied from theme.json: commandline, elevate. A style sets only the keys tstyles reset knows on a profile: it removes them again, except a background image tstyles did not install.'`, and `:191` becomes the same sentence with `commandline.`.
  - `tests/Reset-StyleDirect.Tests.ps1:37` was moved in Step 1.
  - These keep measuring and need no change, because their fixtures carry no background image:
    - Reset-StyleDirect.Tests.ps1:482 and :495;
    - Delete-Style.Tests.ps1:1271, :1331, :1345, :1374, :1375, :1384 and :2465. The RESET base text stays word for word; the clear clause is appended after `; `.
  - No test pins the old words at 2104 ("left alone", "own profile settings"); a grep of tests/ finds none.

- [ ] **Step 7: Run this task's tests, then the whole suite**

  Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Reset-StyleDirect.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Select-StyleThemeFields.Tests.ps1 tests/Show-TerminalStyleHelp.Tests.ps1 tests/Get-TerminalStyleHelpData.Tests.ps1 tests/Target-Defaults-Documented.Tests.ps1 tests/WTSettings-KeptCopy-Docs.Tests.ps1 tests/Wiki-Links.Tests.ps1 tests/Background-Carryover.Tests.ps1 tests/Splat-Variables-Defined.Tests.ps1 2>&1 | tail -3`, then `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests 2>&1 | tail -3`.
  Expected: `exit=0` for both.

- [ ] **Step 8: Commit**

```bash
git add lib/wtsettings.ps1 lib/applystyle.ps1 lib/deletestyle.ps1 lib/help.ps1 docs/wiki/Using-tstyles.md docs/wiki/Scripting-and-Recovery.md docs/wiki/Background-Images.md docs/wiki/Creating-a-Style.md docs/index.html CHANGELOG.md tests/Reset-StyleDirect.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Select-StyleThemeFields.Tests.ps1
git commit -m "Keep a background tstyles did not install on reset, and say what reset removes"
```
