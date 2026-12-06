# Reset and `tstyles current` from the tool's own records: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `tstyles current` and Windows Terminal's `tstyles reset` decide from
the tool's own records:

- `current` asks the record first;
- reset accepts the record's word for a profile an older release styled;
- reset takes the prompt and the record only when they are its own;
- reset, and delete, find a style that lives on `profiles.defaults`.

**Architecture:** There are three new pure helpers, each one rule with one home:

- one byte-compare of the loaded prompt;
- "where does this target's style live";
- "is a styled PowerShell profile left".

`Test-TerminalStylesSchemeName` grows from one caller-vouched name to a list.
Reset passes the record's names and delete's names; the apply side passes
none.

**Tech Stack:** PowerShell 7 and Windows PowerShell 5.1, Pester 5/6.

**Spec:** `docs/superpowers/specs/2026-11-28-reset-from-records-design.md`

## Global Constraints

- `.ps1` string literals stay ASCII. Windows PowerShell 5.1 reads a BOM-less
  file as ANSI, so write `--`, never an em dash.
- Every user-facing message is a claim: true on every path that prints it.
- Tests sandbox both halves:
  - `$script:TStylesDataRoot`, `$script:TStylesModuleRoot` and
    `$script:TStylesCurrent` all point under `$TestDrive`;
  - `Find-WTSettingsPath`, `Get-TerminalKind`,
    `Show-UpdateNoticeIfAvailable` and `Confirm-Action` are mocked.

  Never run reset or delete against the real environment.
- One rule, one home:
  - the prompt byte-compare (Task 1);
  - ownership with caller-vouched names (Task 2);
  - the styled-PowerShell-profile question (Task 3);
  - the style holder (Task 4), which delete calls too.
- Mocks must work on Pester 5 and 6. A filtered mock always has an unfiltered
  sibling, because Pester 6 throws on a call no filter matches.
- Commits carry no attribution trailer (the user's standing rule).
- Test runner: `~/TerminalStyles/.claude/tools/run-pester.sh . [paths]`, from
  the worktree root. It prints failures and `exit=<rc> log=<path>`.
- Names from `settings.json` or a style's files, printed in new message
  lines, go through `ConvertTo-VisibleText -SingleLine`. That includes the
  target: without `-Target` it is a profile name read from `settings.json`.
- A test that moves `$script:TStylesDataRoot`, `$script:TStylesModuleRoot` or
  `$script:TStylesCurrent` saves all three in its BeforeEach and restores them
  in an AfterEach, as `tests/Delete-Style.Tests.ps1` does.
- A test that goes through `Invoke-TerminalStyle` with the module root moved
  also has `Mock Invoke-StagedCopiesRefresh { 'skipped' }`: the real refresh
  would read the real rc files. Calling `Reset-StyleDirect` or
  `Invoke-TerminalStyleDelete` directly does not reach it.

## Review Focus

Most likely first:

1. **A recorded style whose `theme.json` does not parse.** Reset must neither
   throw nor refuse a profile carrying the record's name (Task 2 test).
2. **`settings.json` in the legacy flat-array shape** (`"profiles": [...]`, no
   defaults block). Resetting the only styled PowerShell profile removes the
   prompt and clears the record (Task 3 test).
3. **A `null` inside `profiles.list`.** The prompt rule skips it rather than
   throwing (Task 3 test).
4. **Delete when `settings.json` cannot be found while it plans.**
   `ResetTarget` is the `-Target` given, and the plan prints nothing (Task 4
   test).
5. **`current` when the recorded style resolves but ships no `profile.ps1`**
   while another style's prompt is loaded. The scan answers with the loaded
   prompt's style (Task 1 test).

---

### Task 1: `tstyles current` asks the record first (#25)

**Files:**
- Modify: `tstyles.ps1`. `Get-CurrentStyleName` (about lines 880-918) is
  rewritten, and the new helper goes directly above it.
- Modify: comments that describe the old order.
  - `lib/applystyle.ps1`: `Set-CurrentStylePrompt` .DESCRIPTION ("byte-matches
    it before the record"), and Apply-StyleDirect's comment above
    `Set-CurrentStyleRecord`.
  - `terminals.ps1`: `Get-CurrentStyleRecordPath`.
- Create: `tests/Get-CurrentStyleName-Record.Tests.ps1`.
- Modify: `CHANGELOG.md`, `[Unreleased]` / `### Fixed`.

**Interfaces:**
- Produces: `Test-CurrentStylePromptMatch -StyleDir <string>` returns
  `[bool]`. It is `$true` only when `current-style.ps1` and
  `<StyleDir>/profile.ps1` are both files with identical bytes. It does not
  throw.

- [ ] **Step 1: Write the failing tests** in
  `tests/Get-CurrentStyleName-Record.Tests.ps1`. Use the standard header
  (`#Requires` Pester 5, module import in BeforeDiscovery and BeforeAll), then:

```powershell
Describe 'Get-CurrentStyleName asks the record before the scan' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:TStylesDataRoot   = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
            $script:TStylesModuleRoot = Join-Path $script:TStylesDataRoot 'module'
            New-Item -ItemType Directory -Path $script:TStylesModuleRoot -Force | Out-Null
            $script:TStylesCurrent    = Join-Path $script:TStylesDataRoot 'current-style.ps1'
            Mock Test-WezTermPerTab { $false }
            function script:New-PromptStyle([string]$Name, [string]$Prompt) {
                $d = Join-Path (Join-Path $script:TStylesDataRoot 'styles') $Name
                New-Item -ItemType Directory -Path $d -Force | Out-Null
                [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{"name":"' + $Name + '"}')
                if ($Prompt) { [System.IO.File]::WriteAllText((Join-Path $d 'profile.ps1'), $Prompt) }
            }
            function script:Set-LoadedPrompt([string]$Text) {
                [System.IO.File]::WriteAllText($script:TStylesCurrent, $Text)
            }
        }

        It 'names the recorded style when an earlier-sorting style has the same profile.ps1' {
            script:New-PromptStyle 'aaa' 'function prompt { "p> " }'
            script:New-PromptStyle 'zzz' 'function prompt { "p> " }'
            script:Set-LoadedPrompt 'function prompt { "p> " }'
            Set-CurrentStyleRecord -StyleName 'zzz' -Kind 'WindowsTerminal'
            Get-CurrentStyleName | Should -Be 'zzz'
        }
        It 'names the recorded style when no prompt is loaded' {
            script:New-PromptStyle 'zzz' 'function prompt { "z> " }'
            Set-CurrentStyleRecord -StyleName 'zzz' -Kind 'WindowsTerminal'
            Get-CurrentStyleName | Should -Be 'zzz'
        }
        It 'names the style whose prompt is loaded when the record names another' {
            script:New-PromptStyle 'aaa' 'function prompt { "a> " }'
            script:New-PromptStyle 'zzz' 'function prompt { "z> " }'
            script:Set-LoadedPrompt 'function prompt { "a> " }'
            Set-CurrentStyleRecord -StyleName 'zzz' -Kind 'WindowsTerminal'
            Get-CurrentStyleName | Should -Be 'aaa'
        }
        It 'names the loaded prompt''s style when the recorded style ships no profile.ps1' {
            script:New-PromptStyle 'aaa' 'function prompt { "a> " }'
            script:New-PromptStyle 'zzz' $null
            script:Set-LoadedPrompt 'function prompt { "a> " }'
            Set-CurrentStyleRecord -StyleName 'zzz' -Kind 'WindowsTerminal'
            Get-CurrentStyleName | Should -Be 'aaa'
        }
        It 'does not take a prompt that differs only in case for a style''s' {
            script:New-PromptStyle 'aaa' 'function prompt { "A> " }'
            script:Set-LoadedPrompt 'function prompt { "a> " }'
            Get-CurrentStyleName | Should -BeNullOrEmpty
        }
        It 'falls back to the record when the loaded prompt matches no style' {
            script:New-PromptStyle 'zzz' 'function prompt { "z> " }'
            script:Set-LoadedPrompt '# edited by hand'
            Set-CurrentStyleRecord -StyleName 'zzz' -Kind 'WindowsTerminal'
            Get-CurrentStyleName | Should -Be 'zzz'
        }
        It 'passes over a record whose style is gone' {
            script:New-PromptStyle 'aaa' 'function prompt { "a> " }'
            script:Set-LoadedPrompt 'function prompt { "a> " }'
            Set-CurrentStyleRecord -StyleName 'gone' -Kind 'WindowsTerminal'
            Get-CurrentStyleName | Should -Be 'aaa'
        }
    }
}
```

- [ ] **Step 2: Run them and watch the right two fail.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Get-CurrentStyleName-Record.Tests.ps1`
  Expected: 2 failed, both returning `aaa`:
  - "names the recorded style when an earlier-sorting style ...";
  - "does not take a prompt that differs only in case ...".

  The other five pass today. They pin the behaviour this task keeps.
- [ ] **Step 3: Implement `Test-CurrentStylePromptMatch -StyleDir <string>`**
  in `tstyles.ps1`.
  - Read both files with `[System.IO.File]::ReadAllBytes`.
  - Unequal length means `$false`.
  - Equal length compares `[Convert]::ToBase64String` with `-ceq`, which is
    native on both engines. A PowerShell byte loop is too slow over every
    style.
- [ ] **Step 4: Rewrite `Get-CurrentStyleName`.** The per-tab block stays as
  it is. Then, in this order:
  1. The record. If it names a style that `Get-StyleDir` resolves, and
     `current-style.ps1` is absent or `Test-CurrentStylePromptMatch` holds
     for that dir, return `[string]$record.name`.
  2. The scan. If `current-style.ps1` is present, return the first
     `Get-AvailableStyles` entry for which `Test-CurrentStylePromptMatch`
     holds.
  3. The record again. If its style resolves, return its name.
  4. `$null`.

  Rewrite the function's header comment to this order, and fix the three
  comments listed under Files.
- [ ] **Step 5: Run the new file plus every caller's tests.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Get-CurrentStyleName-Record.Tests.ps1 tests/Get-CurrentStyleName-TunedDistinct.Tests.ps1 tests/Show-CurrentStyle.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/WezTerm-PerTab.Tests.ps1 tests/Invoke-TerminalStyleTune.Tests.ps1`
  Expected: `exit=0`.
- [ ] **Step 6: CHANGELOG.** One `### Fixed` entry that gives the mechanism
  and the consequence:
  - `current` read the record only after a case-insensitive scan, so a
    style copied with only its colours changed was reported as the original,
    which sorts first;
  - delete then reset the wrong style, or skipped the reset;
  - the record now answers first when the loaded prompt is its style's.
- [ ] **Step 7: Commit:** "Make tstyles current ask the record before
  scanning prompts", with the test file, `tstyles.ps1`, the comment files
  and `CHANGELOG.md`.

### Task 2: Reset takes the record's word for a profile an older release styled (#22)

**Files:**
- Modify: `lib/applystyle.ps1`:
  - `Test-TerminalStylesSchemeName`: param change and header;
  - new `Get-RecordedStyleSchemeName` and `Find-StyleBySchemeName`, beside
    it;
  - `Reset-StyleDirect`: new param, the known names, the refusal.
- Modify: `lib/deletestyle.ps1`:
  - the plan object (about line 352) gains `SchemeName`;
  - `Get-StyleDeletePlan` captures it before the move;
  - `Invoke-TerminalStyleDelete` passes it on.
- Modify: `terminals.ps1`:
  - `Set-CurrentStyleRecord` adds `schemeByFolder = $true` to the record;
  - new `Test-ThemeSchemeIsProof`, beside `Get-CurrentStyleRecord`.
- Create: `tests/Reset-FromRecords.Tests.ps1`. Tasks 3 and 4 add to it.
- Modify: `tests/Delete-Style.Tests.ps1`, one new Describe.
- Modify: `CHANGELOG.md`.

**Interfaces:**
- Produces:
  - `Test-TerminalStylesSchemeName -Name <string> [-KnownName <string[]>]`
    returns `[bool]`. It replaces `-KnownStyleName <string>`; nothing else
    passes it.
  - `Get-RecordedStyleSchemeName` returns `[string[]]`, unique and
    non-empty, possibly an empty array. It holds the record's name, plus, when
    `Test-ThemeSchemeIsProof`, the `colorScheme` of the recorded style's
    `theme.json` (`Get-ThemeSchemeName`).
  - `Test-ThemeSchemeIsProof` returns `[bool]`: `$false` when there is a record
    and its `schemeByFolder` is `$true`; otherwise `$true`. It answers "could
    the last apply have written a colorScheme that is not a style folder's
    name?". Since batch 3 it cannot, so a style whose `theme.json` says
    `Campbell` writes nothing to `settings.json` and is still recorded;
    trusting that `theme.json` would strip a profile the user set up by hand
    with Campbell. Say this in its header comment.
  - `Get-ThemeSchemeName -StyleDir <string>` returns `[string]` or `$null`: the
    `colorScheme` of that folder's `theme.json` when it is a non-empty string.
    `$null` when the file is absent or does not parse; it does not throw
    (Read-StyleJson in try/catch). `Get-RecordedStyleSchemeName`,
    `Find-StyleBySchemeName` and `Get-StyleDeletePlan` all call it.
  - `Find-StyleBySchemeName -SchemeName <string>` returns `[string]` or
    `$null`. It gives the first `Get-AvailableStyles` name whose `theme.json`
    `colorScheme -eq` the name, skipping files that do not parse.
  - `Reset-StyleDirect [-Target] [-KnownStyleName] [-KnownSchemeName]`.
    Its known names are computed once:
    `@($KnownStyleName, $KnownSchemeName) + @(Get-RecordedStyleSchemeName)`,
    non-empty. Both `Test-TerminalStylesSchemeName` calls get them.
  - The delete plan gains `.SchemeName` (`[string]` or `$null`): the style's
    `Get-ThemeSchemeName` when `Test-ThemeSchemeIsProof`, else `$null`.

- [ ] **Step 1: Write the failing tests.** `tests/Reset-FromRecords.Tests.ps1`
  holds one outer Describe, "reset answers from the tool's own records", with
  one `InModuleScope TerminalStyles` inside it. This fixture is that
  InModuleScope's `BeforeEach`, written once (with the save, and an AfterEach
  that restores). This task's and Tasks 3 and 4's Describes nest inside, each
  adding only its own setup in its own BeforeEach.

```powershell
$script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('n'))
$script:TStylesDataRoot   = $script:root
$script:TStylesModuleRoot = Join-Path $script:root 'module'
New-Item -ItemType Directory -Path $script:TStylesModuleRoot -Force | Out-Null
$script:TStylesCurrent    = Join-Path $script:root 'current-style.ps1'
$script:fakeSettings      = Join-Path $script:root 'settings.json'
$script:written           = $null
$script:out               = [System.Collections.ArrayList]::new()
Mock Find-WTSettingsPath          { $script:fakeSettings }
Mock Get-TerminalKind             { 'WindowsTerminal' }
Mock Show-UpdateNoticeIfAvailable {}
Mock Get-CurrentWTProfileName     { 'PowerShell' }
Mock Write-SettingsFile           { param($Path, $Settings) $script:written = $Settings }
Mock Write-Host                   { [void]$script:out.Add("$Object") }
Mock Confirm-Action               { $false }
Mock Test-WezTermPerTab           { $false }
function script:New-RecordStyle([string]$Name, [string]$ColorScheme = $Name) {
    $d = Join-Path (Join-Path $script:root 'styles') $Name
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $d 'scheme.json'), '{"name":"' + $ColorScheme + '"}')
    [System.IO.File]::WriteAllText((Join-Path $d 'theme.json'), '{"colorScheme":"' + $ColorScheme + '"}')
    [System.IO.File]::WriteAllText((Join-Path $d 'profile.ps1'), "# $Name prompt")
    $d
}
function script:Write-Settings([object[]]$Profiles, $Defaults, [string[]]$Schemes) {
    $p = [ordered]@{}
    if ($null -ne $Defaults) { $p.defaults = $Defaults }
    $p.list = @($Profiles)
    $obj = [pscustomobject]@{
        schemes  = @($Schemes | ForEach-Object { [pscustomobject]@{ name = $_ } })
        profiles = [pscustomobject]$p
    }
    [System.IO.File]::WriteAllText($script:fakeSettings,
        ($obj | ConvertTo-Json -Depth 32), [System.Text.UTF8Encoding]::new($false))
}
function script:Get-Out { $script:out -join "`n" }
function script:Set-OldRecord([string]$Name) {
    # A record as 0.10.0 writes it: no schemeByFolder.
    [System.IO.File]::WriteAllText((Get-CurrentStyleRecordPath),
        ('{"name":"' + $Name + '","terminal":"WindowsTerminal","appliedAt":"2026-01-01T00:00:00.0000000+00:00"}'),
        [System.Text.UTF8Encoding]::new($false))
}
```

  Then this Describe, nested in the outer one (so without its own
  InModuleScope; indent to suit):

```powershell
Describe 'reset takes the record''s word for a profile an older release styled' {
        It 'strips a profile whose colorScheme is the one the recorded style''s theme.json sets' {
            script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
            script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; colorScheme = 'One Dark'; opacity = 80 }) $null @('One Dark')
            script:Set-OldRecord 'onedark'
            Reset-StyleDirect -Target 'PowerShell'
            $script:written | Should -Not -BeNullOrEmpty
            $p = $script:written.profiles.list | Where-Object name -eq 'PowerShell'
            $p.PSObject.Properties.Match('colorScheme').Count | Should -Be 0
            $p.PSObject.Properties.Match('opacity').Count     | Should -Be 0
            @($script:written.schemes | Where-Object name -eq 'One Dark').Count | Should -Be 0
        }
        It 'leaves a hand-set scheme alone when this release recorded the style that names it' {
            script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
            script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; colorScheme = 'One Dark'; opacity = 80 }) $null @('One Dark')
            Set-CurrentStyleRecord -StyleName 'onedark' -Kind 'WindowsTerminal'
            Reset-StyleDirect -Target 'PowerShell'
            $script:written | Should -BeNullOrEmpty
            script:Get-Out | Should -Match ([regex]::Escape("The style 'onedark' sets that colorScheme"))
        }
        It 'strips a profile carrying the recorded style''s name after an update removed the style' {
            script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = 'halo'; opacity = 80 }) $null @('halo')
            Set-CurrentStyleRecord -StyleName 'halo' -Kind 'WindowsTerminal'
            Reset-StyleDirect -Target 'PowerShell'
            ($script:written.profiles.list | Where-Object name -eq 'PowerShell').PSObject.Properties.Match('colorScheme').Count | Should -Be 0
        }
        It 'still resets the record''s name when the recorded style''s theme.json does not parse' {
            $d = script:New-RecordStyle 'halo'
            [System.IO.File]::WriteAllText((Join-Path $d 'theme.json'), '{ broken')
            script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = 'halo'; opacity = 80 }) $null @('halo')
            Set-CurrentStyleRecord -StyleName 'halo' -Kind 'WindowsTerminal'
            { Reset-StyleDirect -Target 'PowerShell' } | Should -Not -Throw
            ($script:written.profiles.list | Where-Object name -eq 'PowerShell').PSObject.Properties.Match('colorScheme').Count | Should -Be 0
        }
        It 'refuses once the record has moved on, and names the style that sets that colorScheme' {
            script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
            script:New-RecordStyle 'plain' | Out-Null
            script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = 'One Dark'; opacity = 80 }) $null @('One Dark')
            Set-CurrentStyleRecord -StyleName 'plain' -Kind 'WindowsTerminal'
            Reset-StyleDirect -Target 'PowerShell'
            $script:written | Should -BeNullOrEmpty
            script:Get-Out | Should -Match ([regex]::Escape("The style 'onedark' sets that colorScheme"))
            script:Get-Out | Should -Match ([regex]::Escape("to 'onedark'; apply it; then reset"))
        }
        It 'still refuses a scheme nothing vouches for, and names no style' {
            script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
            script:Write-Settings @([pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; colorScheme = 'Campbell'; opacity = 80 }) $null @()
            Set-CurrentStyleRecord -StyleName 'onedark' -Kind 'WindowsTerminal'
            Reset-StyleDirect -Target 'PowerShell'
            $script:written | Should -BeNullOrEmpty
            script:Get-Out | Should -Not -Match 'The style '''
        }
        It 'leaves the apply side''s marker on folder names, whatever the record says' {
            script:New-RecordStyle 'onedark' 'One Dark' | Out-Null
            script:Set-OldRecord 'onedark'
            Test-TerminalStylesSchemeName -Name 'One Dark' | Should -BeFalse
        }
}
```

  In `tests/Delete-Style.Tests.ps1`, after the Describe "deleting the active
  style performs the reset the prompt itemised", add a Describe "deleting a
  style whose colorScheme is not its folder name still resets the profile".
  Its BeforeEach copies that Describe's, with three changes:
  - write `theme.json` `{"colorScheme":"Mine Scheme"}` into `mine`;
  - the profile `PS` carries `colorScheme = 'Mine Scheme'`;
  - `schemes` holds `Mine Scheme`.

  Its AfterEach is the same. Two Its. The first has no record, which is how a
  style applied before the record existed looks:

```powershell
It 'captures the colorScheme before the move and strips the profile with it' {
    $plan = Get-StyleDeletePlan -Name 'mine'
    $plan.WasActive  | Should -BeTrue -Because 'otherwise no reset runs and this measures nothing'
    $plan.SchemeName | Should -Be 'Mine Scheme'
    Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
    $after = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
    ($after.profiles.list | Where-Object name -eq 'PS').PSObject.Properties.Match('colorScheme').Count | Should -Be 0
    @($after.schemes | Where-Object name -eq 'Mine Scheme').Count | Should -Be 0
}
It 'leaves the profile alone when this release recorded the apply' {
    Set-CurrentStyleRecord -StyleName 'mine' -Kind 'WindowsTerminal'
    $plan = Get-StyleDeletePlan -Name 'mine'
    $plan.WasActive  | Should -BeTrue -Because 'otherwise no reset runs and this measures nothing'
    $plan.SchemeName | Should -BeNullOrEmpty
    Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 | Out-Null
    $after = [System.IO.File]::ReadAllText($script:fakeSettings, [System.Text.UTF8Encoding]::new($false)) | ConvertFrom-Json
    ($after.profiles.list | Where-Object name -eq 'PS').colorScheme | Should -Be 'Mine Scheme'
    ($after.profiles.list | Where-Object name -eq 'PS').opacity     | Should -Be 80
}
```

- [ ] **Step 2: Run and watch them fail.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Reset-FromRecords.Tests.ps1 tests/Delete-Style.Tests.ps1`
  Expected: 5 failed.
  - Reset-FromRecords: "strips a profile whose colorScheme ...", "leaves a
    hand-set scheme alone ..." (its message half), "strips a profile carrying
    ..." and "refuses once the record has moved on ...".
  - Delete-Style: "captures the colorScheme ...", with `SchemeName` `$null`.

  The others pass today. They pin what must not change.
- [ ] **Step 3: Implement.**
  - **`Test-TerminalStylesSchemeName`.** The param becomes
    `[AllowNull()][AllowEmptyString()][string[]]$KnownName`. It is true when
    any non-empty entry `-eq` the name. Rewrite the header's
    `-KnownStyleName` paragraph to say who passes what, and why the apply
    side passes nothing.
  - **The four helpers**, per Interfaces, and `schemeByFolder` in
    `Set-CurrentStyleRecord`, with a comment saying who reads it.
  - **`Reset-StyleDirect`.** Add `-KnownSchemeName` and the known names.
    Rewrite the header and ownership comments to the new proof.
  - **The refusal.** When `Find-StyleBySchemeName` finds a style, its lines
    are:
    - Yellow: `  Nothing was changed: '<Target>' has colorScheme '<S>', which is not the name of a style folder.`
    - DarkGray: `  The style '<style>' sets that colorScheme. Reset knows a style by its folder name, so set`
    - DarkGray: `  colorScheme in its theme.json, and name in its scheme.json, to '<style>'; apply it; then reset.`

    Otherwise it keeps today's three lines. `<S>` and `<style>` go through
    `ConvertTo-VisibleText -SingleLine`.
  - **`Get-StyleDeletePlan`.** Set `SchemeName` per Interfaces, next to
    `WasActive`.
  - **`Invoke-TerminalStyleDelete`** passes `-KnownSchemeName $plan.SchemeName`.
    Rewrite its comment above the reset to match.
- [ ] **Step 4: Run them green, plus the reset and delete suites.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Reset-FromRecords.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Reset-StyleDirect.Tests.ps1 tests/Select-StyleThemeFields.Tests.ps1`
  Expected: `exit=0`.
- [ ] **Step 5: CHANGELOG.** One `### Fixed` entry:
  - **Mechanism:** reset recognised a styled profile only by an installed
    folder's name. A profile styled by an older release whose scheme name
    differed from its folder ("One Dark" in `onedark`), or by a style an
    update removed, could never be reset or deleted.
  - **Now:** the record's name, and, for a style an older release applied,
    the colorScheme its `theme.json` sets, also count, and so does what delete
    reads before it moves the folder.
  - **When the record has moved on:** the refusal names the style and the
    fix.
- [ ] **Step 6: Commit:** "Let reset take the record's word for a profile an
  older release styled".

### Task 3: Reset takes the prompt and the record only when they are its own (#24)

**Files:**
- Modify: `lib/applystyle.ps1`:
  - new `Get-WTStyledPromptProfile`, beside `Test-TerminalStylesSchemeName`;
  - `Reset-StyleDirect`: the tail after the write, and the header comment.
- Modify: `lib/help.ps1` (reset topic, the "restores your own prompt"
  sentence) and `docs/wiki/Using-tstyles.md` (the same sentence, under
  "Resetting a profile").
- Modify: `tests/Reset-FromRecords.Tests.ps1`, one new Describe, and
  `tests/Delete-Style.Tests.ps1`, two new Its.
- Modify: `CHANGELOG.md`.

**Interfaces:**
- Consumes (Task 2): the known names, `Get-RecordedStyleSchemeName`, and
  `Test-TerminalStylesSchemeName -KnownName`.
- Produces: `Get-WTStyledPromptProfile -Settings <object> [-KnownName <string[]>]`
  returns `[string]` or `$null`. Through `Get-WTProfileShape`, in order:
  - `'profiles.defaults'` when the defaults block carries an owned
    colorScheme;
  - otherwise the `name` of the first non-null list profile that both runs
    PowerShell (`Test-WTProfileRunsPowerShell`) and carries an owned
    colorScheme;
  - otherwise `$null`.

  "Owned" means `Test-TerminalStylesSchemeName -KnownName`.

- [ ] **Step 1: Write the failing tests.** Add a Describe "reset takes the
  prompt and the record only when they are its own" to
  `tests/Reset-FromRecords.Tests.ps1`. Its BeforeEach is the shared fixture,
  then:

```powershell
script:New-RecordStyle 'eva'  | Out-Null
script:New-RecordStyle 'rain' | Out-Null
[System.IO.File]::WriteAllText($script:TStylesCurrent, '# eva prompt')
$script:pwshProfile   = [pscustomobject]@{ name = 'PowerShell'; guid = '{p}'; commandline = 'pwsh.exe'; colorScheme = 'eva' }
$script:ubuntuProfile = [pscustomobject]@{ name = 'Ubuntu'; guid = '{u}'; source = 'Windows.Terminal.Wsl'; colorScheme = 'rain' }
script:Write-Settings @($script:pwshProfile, $script:ubuntuProfile) $null @('eva', 'rain')
```

  Each It, with its setup, call and assertions:

| It | Setup | Call | Assert |
|---|---|---|---|
| keeps the PowerShell prompt when it resets a profile that does not run PowerShell | (fixture) | `-Target 'Ubuntu'` | prompt file exists; output matches `The PowerShell prompt stays: 'PowerShell'`; output does not match `restore your default prompt` |
| removes the prompt once no styled profile runs PowerShell | (fixture) | `-Target 'PowerShell'` | prompt file gone; output matches `Open a new tab to restore your default prompt` |
| keeps the prompt while profiles.defaults carries a style | rewrite settings: defaults `@{ colorScheme = 'eva' }`, PowerShell `colorScheme = 'rain'` | `-Target 'PowerShell'` | prompt file exists; output matches `The PowerShell prompt stays: 'profiles\.defaults'` |
| says nothing about a prompt when none is loaded | delete the prompt file | `-Target 'PowerShell'` | output matches neither `restore your default prompt` nor `prompt stays` |
| says so when the prompt cannot be removed | `Mock Remove-Item {}`, plus `Mock Remove-Item { throw 'access denied' } -ParameterFilter { $LiteralPath -eq $script:TStylesCurrent }` | `-Target 'PowerShell'` | output matches `current-style\.ps1 could not be removed: access denied` and `New PowerShell tabs still load`; does not match `Open a new tab to restore` |
| keeps the record when another profile still wears its style | both profiles `colorScheme = 'eva'`; record `eva` | `-Target 'Ubuntu'` | `(Get-CurrentStyleRecord).name` is `eva` |
| keeps the record when it names a different style | record `eva` | `-Target 'Ubuntu'` | `(Get-CurrentStyleRecord).name` is `eva` |
| clears the record when it names the stripped style and nothing else wears it | record `rain` | `-Target 'Ubuntu'` | `Get-CurrentStyleRecord` is null or empty |
| leaves tstyles current naming the style PowerShell wears after Ubuntu is reset | record `rain` | `-Target 'Ubuntu'` | `Get-CurrentStyleName` is `eva` |
| reads a legacy flat-array settings.json | file is `{"schemes":[{"name":"eva"}],"profiles":[{"name":"PowerShell","guid":"{p}","commandline":"pwsh.exe","colorScheme":"eva"}]}`; record `eva` | `-Target 'PowerShell'` | prompt file gone; `Get-CurrentStyleRecord` is null or empty |
| skips a null in profiles.list | `"list"` holds `null`, then PowerShell (`eva`) and Ubuntu (`rain`) | `-Target 'Ubuntu'` | no throw; prompt file exists |

  In `tests/Delete-Style.Tests.ps1`:

  - In the Describe "deleting the active style performs the reset the prompt
    itemised", an It "takes the deleted style's prompt though another
    PowerShell profile wears a style": rewrite the settings so the list also
    holds a profile `Other` with `commandline = 'pwsh.exe'` and
    `colorScheme = 'eva'`; after the delete, the prompt file is gone, `Other`
    still has `colorScheme` `eva`, and the output does not match
    `prompt stays`.
  - In Task 2's Describe, an It "clears the record of the style it deleted":
    write an older release's record for `mine` (no `schemeByFolder`); after
    the delete, `Get-CurrentStyleRecord` is null or empty.

  For the null-in-list row, write the JSON text directly:
  `Write-Settings` cannot hold a `$null` element through `ConvertTo-Json` on
  both engines.

- [ ] **Step 2: Run and watch them fail.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Reset-FromRecords.Tests.ps1`
  Expected failures (Task 2's Describe stays green):
  - keeps the PowerShell prompt;
  - keeps the prompt while profiles.defaults;
  - says nothing about a prompt;
  - says so when the prompt cannot be removed;
  - both "keeps the record" rows;
  - leaves tstyles current naming;
  - skips a null.

  The others pass today, and so do both Delete-Style Its. They pin what must
  not change: run them again after Step 3.
- [ ] **Step 3: Implement `Get-WTStyledPromptProfile`**, then the tail of
  `Reset-StyleDirect`:
  - **`$stillUsed`.** Compute it on every reset, not only when `schemes`
    exists, and reuse it for the scheme sweep.
  - **The record.** Clear it only when
    the record vouches for `$schemeName` and `-not $stillUsed`. It vouches
    when `@(Get-RecordedStyleSchemeName)` (read once, before the strip)
    contains it, or when the record's name is `$KnownStyleName` and
    `$schemeName` is `$KnownSchemeName`: delete has moved the style, so its
    `theme.json` can no longer be read.
  - **The prompt.** When `-KnownStyleName` was passed (delete: the loaded
    prompt is the style it just removed), or `Get-WTStyledPromptProfile`
    returns `$null`, and the file exists, remove it with `-ErrorAction Stop`
    inside try/catch. The
    outcome is one of `removed`, `failed` (with the reason), `none` or
    `kept`. Do not collapse it to a boolean.
  - **The sign-off.** It replaces the unconditional prompt line:
    - `removed`: DarkGray `  Open a new tab to restore your default prompt.`
    - `failed`: Yellow `  current-style.ps1 could not be removed: <reason>`,
      then Yellow `  New PowerShell tabs still load the style's prompt.`
    - `kept`, with the file present: DarkGray
      `  The PowerShell prompt stays: '<holder>' still wears a style, and every PowerShell tab shares one prompt.`
    - Otherwise nothing.
  - **The header.** It said "clear current-style.ps1" unconditionally. Say
    when.
- [ ] **Step 4: Docs.**
  - `tstyles help reset`: "and restores your own prompt" becomes a sentence
    saying the prompt comes back once no profile that runs PowerShell is
    still styled, because every PowerShell tab shares one prompt.
  - The wiki: the same in "Resetting a profile".
  - Keep the help Detail lines under the width its neighbours use.
- [ ] **Step 5: Run green, plus every reset and help suite.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Reset-FromRecords.Tests.ps1 tests/Reset-StyleDirect.Tests.ps1 tests/Delete-Style.Tests.ps1 tests/Duplicate-ProfileNames.Tests.ps1 tests/Invoke-TerminalStyle-ResetDispatch.Tests.ps1`,
  plus any help test that `grep -l "help" tests/*.ps1` shows asserting
  topic text.
  Expected: `exit=0`.
- [ ] **Step 6: CHANGELOG.** One `### Fixed` entry:
  - **Mechanism:** `tstyles reset -Target <profile>` deleted
    `current-style.ps1` and the record on any target. So resetting Ubuntu took
    eva's prompt out of every new PowerShell tab, while PowerShell kept eva's
    colours, and `current` reported nothing.
  - **Now:** the prompt goes once no styled profile runs PowerShell, and the
    record goes only when it names the stripped style and nothing else
    wears it.
  - The "open a new tab" line is printed only when the prompt went.
- [ ] **Step 7: Commit:** "Make reset take the prompt and the record only
  when they are its own".

### Task 4: Reset, and delete, find a style that lives on profiles.defaults (#23)

**Files:**
- Modify: `lib/applystyle.ps1`:
  - new `Get-WTStyleHolder`;
  - `Reset-StyleDirect`: the refusal branch, and the post-strip inherited
    check.
- Modify: `lib/deletestyle.ps1`:
  - new `Test-StyleDeleteReachesDefaults`;
  - `Get-StyleDeletePlan` takes `-Target` and sets `ResetsDefaults` and
    `ResetTarget`;
  - the `Show-StyleDeletePlan` WasActive lines;
  - `Invoke-TerminalStyleDelete`.
- Modify: `lib/help.ps1`. If the delete topic says which profile the reset
  reaches, add `profiles.defaults`.
- Modify: `tests/Reset-FromRecords.Tests.ps1` and
  `tests/Delete-Style.Tests.ps1`.
- Modify: `CHANGELOG.md`.

**Interfaces:**
- Consumes (Task 2): the known names; `-KnownSchemeName`; the plan's
  `SchemeName`.
- Produces:
  - `Get-WTStyleHolder -Settings <object> -ResolvedTarget <object> [-KnownName <string[]>]`
    returns `[pscustomobject]@{ Holder; EntryScheme; DefaultsScheme }`:
    - `EntryScheme` is the entry's own colorScheme, or `$null`.
    - `DefaultsScheme` is `profiles.defaults`' colorScheme, only when it is
      owned and the target is not defaults itself; else `$null`.
    - `Holder` is `'entry'` when `EntryScheme` is owned; `'defaults'` when
      the entry sets no colorScheme and `DefaultsScheme` is set; else
      `$null`.
  - `Test-StyleDeleteReachesDefaults -Target <string> -StyleName <string> [-SchemeName <string>]`
    returns `[bool]`: does the style being deleted sit on `profiles.defaults`,
    as this target sees it?
    - `$true` when `settings.json` reads, and `Get-WTStyleHolder` for the
      resolved target (`-Target`, else `Get-CurrentWTProfileName`; known names:
      the style's name and scheme name) gives either:
      - `Holder` `'defaults'`, with a `DefaultsScheme` that is one of those
        names; or
      - `Holder` `'entry'` with an `EntryScheme` that is one of those names,
        when the target is `defaults` itself.
    - Otherwise `$false`.
    - It never throws and prints nothing. `Find-WTSettingsPath` runs with
      `-ErrorAction SilentlyContinue`.
  - The delete plan gains two members:
    - `.ResetsDefaults` (`[bool]`): `WasActive`, not per-tab, the terminal kind
      is `WindowsTerminal`, and `Test-StyleDeleteReachesDefaults`.
    - `.ResetTarget`: `'defaults'` when `ResetsDefaults`, else the `-Target`
      given.

    Two members, because the consent screen must not read "the target is
    `defaults`" as "the style is there": `-Target defaults` can be typed on a
    terminal with no `profiles.defaults`, or for a style that sits on one
    profile.

- [ ] **Step 1: Write the failing tests.** In
  `tests/Reset-FromRecords.Tests.ps1`, a Describe "reset finds a style
  inherited from profiles.defaults". Its BeforeEach is the shared fixture,
  plus `script:New-RecordStyle 'eva'`.

| It | Settings | Assert after `Reset-StyleDirect -Target 'PowerShell'` |
|---|---|---|
| points at -Target defaults when the profile takes its style from profiles.defaults | PowerShell with no colorScheme and `opacity = 60`; defaults `@{ colorScheme = 'eva'; opacity = 80 }`; schemes `eva` | written is null or empty; no `"$script:fakeSettings.bak"`; output matches `takes its style from profiles\.defaults, which sets colorScheme 'eva'` and `tstyles reset -Target defaults`; does not match `carries no TerminalStyles style` |
| adds the defaults pointer when the profile's own colorScheme is not ours | PowerShell `colorScheme = 'Campbell'`; defaults as above | written is null or empty; output matches `carries no TerminalStyles style` and `tstyles reset -Target defaults` |
| gives no pointer when profiles.defaults carries no style | PowerShell with no colorScheme; defaults `@{ opacity = 80 }` | output does not match `reset -Target defaults` |

  In `tests/Delete-Style.Tests.ps1`, a Describe "deleting the active style
  that lives on profiles.defaults resets profiles.defaults". Its BeforeEach
  is the "deleting the active style performs the reset" one, except that
  `PS` has no colorScheme and `profiles.defaults` is
  `@{ colorScheme = 'mine'; opacity = 80 }`.

| It | Assert |
|---|---|
| plans the reset for profiles.defaults | `Get-StyleDeletePlan -Name 'mine' -Target 'PS'` has `WasActive` true and `ResetTarget` `defaults` |
| says so on the consent screen | `Show-StyleDeletePlan -Plan $plan 6>&1 \| Out-String` matches `RESET profiles\.defaults` |
| strips profiles.defaults when the delete runs | after `Invoke-TerminalStyleDelete -Name 'mine' -Target 'PS' -Yes 6>&1 \| Out-Null`, the file's defaults has no `colorScheme` and no `opacity`, and `schemes` has no `mine` |
| does not name profiles.defaults off Windows Terminal | with `Mock Get-TerminalKind { 'AppleTerminal' }`, `Get-StyleDeletePlan -Name 'mine' -Target 'defaults'` has `ResetsDefaults` false, and `Show-StyleDeletePlan` on it does not match `profiles\.defaults` |
| does not name profiles.defaults when the style sits on one profile | rewrite the settings so `PS` has `colorScheme = 'mine'` and there is no defaults block; `-Target 'defaults'` gives `ResetsDefaults` false, and `Show-StyleDeletePlan` does not match `profiles\.defaults` |
| plans the profile itself when settings.json cannot be found | with `Mock Find-WTSettingsPath { $null }`, `ResetTarget` is `PS`, and `Get-StyleDeletePlan ... 6>&1 \| Out-String` is empty of `settings` |

- [ ] **Step 2: Run and watch them fail.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Reset-FromRecords.Tests.ps1 tests/Delete-Style.Tests.ps1`
  Expected failures:
  - Reset-FromRecords: "points at -Target defaults ..." and "adds the
    defaults pointer ...".
  - Delete-Style: all six. `ResetTarget` and `ResetsDefaults` are missing. In
    the two "does not name ..." rows, assert that the plan has a
    `ResetsDefaults` member as well as that it is false, or they pass on
    `$null`.

  "gives no pointer" passes today.
- [ ] **Step 3: Implement.**
  - **`Get-WTStyleHolder`.** `Reset-StyleDirect` calls it once, right after
    `$schemeName`, with `$resolvedTarget` and the known names.
  - **`Holder` `'defaults'`.** Print the lines below and return before the
    backup:
    - Yellow: `  '<Target>' takes its style from profiles.defaults, which sets colorScheme '<D>' -- nothing was changed.`
    - Yellow: `  Clear it for every profile with:`
    - Cyan: `    tstyles reset -Target defaults`
  - **`Holder` `$null`.** The Task 2 refusal. When `DefaultsScheme` is set,
    it adds:
    - Yellow: `  profiles.defaults sets colorScheme '<D>', a TerminalStyles style. Clear it for every profile with:`
    - Cyan: `    tstyles reset -Target defaults`
  - **The post-strip check.** `$inheritedScheme = $holder.DefaultsScheme`
    replaces the second ownership call. Its value cannot have changed: the
    strip touches neither defaults' colorScheme nor its key.
  - **Delete.**
    - `Test-StyleDeleteReachesDefaults` per Interfaces.
    - `Get-StyleDeletePlan -Name -Target` sets `ResetsDefaults` and
      `ResetTarget`.
    - `Show-StyleDeletePlan` checks `ResetsDefaults` first in its WasActive
      block:
      - `  - RE-APPLY the bundled '<name>' to profiles.defaults now, because yours is the active style there`,
        when RevealDir is set;
      - otherwise
        `  - RESET profiles.defaults to its unstyled default, because '<name>' is active there -- every profile inheriting it loses the style`.
    - `Invoke-TerminalStyleDelete` passes `-Target $Target` to the plan, and
      gives `$plan.ResetTarget` to both `Apply-StyleDirect` and
      `Reset-StyleDirect`.
- [ ] **Step 4: Run green, then the whole suite.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh .`
  Expected: `exit=0`, 0 failed.
- [ ] **Step 5: CHANGELOG.** One `### Fixed` entry:
  - **Mechanism:** reset asked only the profile's own colorScheme, and
    returned before its inherited-defaults notice. After README's own
    `tstyles eva -Target defaults`, `tstyles reset` said the eva-styled
    profile carried no style, and delete's promised reset did nothing.
  - **Now:** reset names the inherited scheme and gives
    `tstyles reset -Target defaults`. Delete resets `profiles.defaults` when
    that is where the style lives, and says so before asking.
- [ ] **Step 6: Commit:** "Make reset and delete find a style that lives on
  profiles.defaults".
