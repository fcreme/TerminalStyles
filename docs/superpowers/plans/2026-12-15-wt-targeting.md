# Audit batch 11: Windows Terminal targeting, and gitbash's keyword colour

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Four audit fixes: `tstyles <style> <profile>` and `random <profile>` style the named profile (#57, with #38's note), auto-detect reads the legacy flat `profiles` array (#56), `tstyles show` hands a Windows Terminal tab back to its profile (#60), and gitbash's PSReadLine blue is read as a colour, not a palette index (#37).

**Architecture:** Each fix routes through one place that answers its question: `Resolve-ProfileArgument` and `Get-WTOnlyArgumentNote` (new, `tstyles.ps1`) for the dispatcher's three profile-taking arms; `Get-WTProfileShape` (exists) for auto-detect; `Test-RevertHandsBackToConfig` (new, `lib/picker.ps1`) for every revert packet; a values-reading test for PSReadLine colours.

**Tech Stack:** PowerShell 5.1 and 7, Pester 5.

**Spec:** `docs/superpowers/specs/2026-12-15-wt-targeting-design.md`

## Global Constraints

- Runs on Windows PowerShell 5.1 (.NET Framework) and pwsh 7: no `?:`, `??`, `?.`, or other 7-only syntax.
- Every `.ps1` string literal is ASCII. Write `isn't` with the ASCII apostrophe.
- User-facing copy is verbatim from the spec:
  - refusal, through `Write-Error`: `'<positional>' and -Target '<target>' name two different profiles. Give just one.`
  - ignored name, `Write-Host -ForegroundColor Yellow`: `Ignored '<name>': it names a Windows Terminal profile, and this isn't Windows Terminal.`
  - ignored image, `Write-Host -ForegroundColor Yellow`: `Ignored -BackgroundImage: it sets a Windows Terminal profile's background, and this isn't Windows Terminal.`
- Tests never touch the real `settings.json`, `$PROFILE` or data root: mock `Find-WTSettingsPath`, `Get-TerminalKind` and the apply/reset functions they route to, as the existing dispatch tests do.
- `-match` is case-insensitive and matches substrings: assert copy with `-eq` / `-ceq`, and packets with `Assert-SameBytes`.
- CHANGELOG: entries under `## [Unreleased]` → `### Fixed`, each naming the mechanism and what the user saw, in the file's own prose.
- Test runner: `~/TerminalStyles/.claude/tools/run-pester.sh . [paths]`; its last line is `exit=N log=PATH`.

## Review Focus

1. A second word that is also a style or subcommand name (`tstyles eva lain`) is a profile name: eva goes to the profile `lain` (Windows Terminal then reports no such profile), never to the current tab. Pinned in Task 4.
2. An explicit `-Target ''` with a second word counts as no `-Target`: the second word is the profile. Pinned in Task 4.
3. The same profile in two cases (`ubuntu` / `-Target Ubuntu`) is one profile: no refusal. Pinned in Task 4.
4. `tstyles random -Target X` outside Windows Terminal prints the ignored-name line exactly once, across the dispatcher and `Invoke-RandomStyle`/`Apply-StyleDirect`. Pinned in Task 4.
5. A `settings.json` whose `profiles` is missing or `null`, or which parsed to nothing, auto-detects nothing and throws nothing. Pinned in Task 2.

Pre-flight: no shared interfaces. Tasks 1, 2 and 4 each add an entry under the same CHANGELOG heading; Task 1 creates `### Fixed`.

---

### Task 1: gitbash's Parameter and Keyword colour (#37)

**Files:**
- Modify: `tests/Style-PSReadLine-Colours.Tests.ps1`
- Modify: `styles/gitbash/profile.ps1:73`, `:80`
- Modify: `CHANGELOG.md`

**Interfaces:** none.

- [ ] **Step 1: Write the failing test.** Next to `script:Get-PSReadLineColorCalls`, add `script:Get-PSReadLineColorValues -Path <profile.ps1>`: the same runspace recorder, returning every VALUE the profile passes in `-Colors`, as strings. Then:

```powershell
It '<Style> gives PSReadLine no colour it reads as a palette index' -ForEach $styleCases {
    # PSReadLine reads '#RRGGBB' below 256 -- any '#0000xx' -- as a 256-colour
    # palette index: '#0000BB' becomes ESC[38;5;187m, a pale khaki. Measured
    # on PSReadLine 2.4.5; '#000100' and '#010000' stay true colour.
    $values = @(Get-PSReadLineColorValues -Path $Profile)
    $values.Count | Should -BeGreaterThan 0 -Because 'an empty list would assert nothing'
    @($values | Where-Object { $_ -match '^#0000[0-9A-Fa-f]{2}$' }) | Should -BeNullOrEmpty
}
```

- [ ] **Step 2: Run it.** `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Style-PSReadLine-Colours.Tests.ps1`
  Expected: FAIL for `gitbash` only, naming `#0000BB`; the other 19 styles pass.

- [ ] **Step 3: Fix gitbash.** Lines 73 and 80: `'#0000BB'` → `'#0101BB'`, with a one-line comment that PSReadLine reads `#0000xx` as a palette index.

- [ ] **Step 4: Run it again.** Same command. Expected: PASS, every style.

- [ ] **Step 5: CHANGELOG.** Under `## [Unreleased]`, add `### Fixed` and an entry: gitbash's parameters and keywords were near-invisible (1.48:1 on white) because PSReadLine reads `#0000BB` as palette colour 187; now `#0101BB`; a copy tuned from gitbash before this release keeps `#0000BB` in its own `profile.ps1`.

- [ ] **Step 6: Commit.** `git add` the three files; message names the fix and #37.

### Task 2: auto-detect reads both shapes of `profiles` (#56)

**Files:**
- Modify: `tstyles.ps1:548-554` (`Get-CurrentWTProfileName`)
- Create: `tests/Get-CurrentWTProfileName.Tests.ps1`
- Modify: `CHANGELOG.md`

**Interfaces:**
- Consumes: `Get-WTProfileShape -Settings <object|$null>` → `.List` (`lib/wtsettings.ps1:454`), unchanged.
- Produces: `Get-CurrentWTProfileName -Settings` keeps its signature and its `$null` when nothing matches.

- [ ] **Step 1: Write the failing tests.** New file, `InModuleScope TerminalStyles`, importing the module as `tests/Invoke-TerminalStyle-ResetDispatch.Tests.ps1` does. Every test saves `$env:WT_PROFILE_ID` and restores it in a `finally`, as `tests/Duplicate-ProfileNames.Tests.ps1:177-181` does.
  - `It 'finds the session''s profile in the legacy flat profiles array'`: settings `'{"profiles":[{"guid":"{aaaaaaaa-0000-0000-0000-000000000001}","name":"Legacy"}]}' | ConvertFrom-Json`, `WT_PROFILE_ID` that guid → `Should -Be 'Legacy'`.
  - `It 'still finds it in profiles.list'`: the same profile under `{"profiles":{"list":[...]}}` → `'Legacy'`.
  - `It 'detects nothing, and throws nothing, when profiles is <Case>' -ForEach` cases `missing` (`'{}'`), `null` (`'{"profiles":null}'`) and `a parse of nothing` (`$null` settings) → `{ $r = Get-CurrentWTProfileName -Settings $s; $r | Should -BeNullOrEmpty } | Should -Not -Throw`.

- [ ] **Step 2: Run them.** `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Get-CurrentWTProfileName.Tests.ps1`
  Expected: the flat-array test FAILS (returns `$null`); the rest pass. They pin behaviour the fix must keep.

- [ ] **Step 3: Implement.** In `Get-CurrentWTProfileName`, take the entries from `@((Get-WTProfileShape -Settings $Settings).List)` instead of `$Settings.profiles.list`. Nothing else changes.

- [ ] **Step 4: Run them again.** Same command. Expected: PASS. Then `tests/Duplicate-ProfileNames.Tests.ps1` and `tests/Reset-StyleDirect.Tests.ps1`: PASS.

- [ ] **Step 5: CHANGELOG** entry: with the legacy flat `profiles` array, auto-detect read only `profiles.list`, so apply, reset and font said they could not auto-detect a profile, the picker asked for one and `tstyles tune` refused; it now reads both shapes through `Get-WTProfileShape`.

- [ ] **Step 6: Commit.**

### Task 3: every revert asks one rule; `show` hands a Windows Terminal tab back (#60)

**Files:**
- Modify: `lib/picker.ps1` (new function beside `Get-RevertOscPacket`, ~line 379; `Invoke-TerminalStyleShow` ~1182 and ~1195)
- Modify: `tstyles.ps1` (~1425, beside `$wezPerTab`; `$restoreOriginalLook` ~2247)
- Modify: `lib/tune.ps1` (`Restore-TuneBaseLook` ~990-1024; its call ~1471)
- Modify: `lib/creator.ps1:431`
- Modify: `tests/Style-Show.Tests.ps1`, `tests/Get-RevertOscPacket.Tests.ps1`
- Modify: `CHANGELOG.md`

**Interfaces:**
- Produces: `Test-RevertHandsBackToConfig -Kind <string>` → `[bool]`: `($Kind -eq 'WindowsTerminal') -or (($Kind -eq 'WezTerm') -and (Test-WezTermPerTab -Kind $Kind))`. Pure apart from `Test-WezTermPerTab`.
- Produces: `Restore-TuneBaseLook` gains `[Parameter(Mandatory)][string]$Kind`. Its packet asks `Test-RevertHandsBackToConfig -Kind $Kind`; `-UseSettingsFile` still gates only the `settings.json` put-back.

- [ ] **Step 1: Write the failing tests.**
  - `tests/Style-Show.Tests.ps1`: the `BeforeEach` also pins `Mock -CommandName Get-TerminalKind -MockWith { 'WezTerm' }`, so the existing cases stop depending on the machine's terminal, and the per-tab case still means per-tab WezTerm. New case:

```powershell
It 'hands this Windows Terminal tab back to its own profile' {
    # The tab's colours are its profile's, in settings.json: re-emitting the
    # recorded style would paint eva over a profile that may carry another
    # style, or none, until Windows Terminal reloads its settings.
    Mock -CommandName Get-CurrentStyleName -MockWith { 'eva' }
    Mock -CommandName Get-TerminalKind -MockWith { 'WindowsTerminal' }
    $painted = [System.Collections.Generic.List[string]]::new()
    Invoke-TerminalStyleShow -Name 'koholint' -Interactive $true `
        -ReadKey { } -Write { param($l) $painted.Add($l) }.GetNewClosure()
    Assert-SameBytes -Actual $painted[-1] -Expected (Get-OscResetPacket) `
        -Because 'on Windows Terminal the restore is the reset'
    @($painted | Where-Object { $_ -match [regex]::Escape($script:Osc) }).Count | Should -Be 1
}
```

  - `tests/Get-RevertOscPacket.Tests.ps1`, new `Describe 'Test-RevertHandsBackToConfig'` (in module scope): `WindowsTerminal` → `$true`; `WezTerm` with `Test-WezTermPerTab` mocked `$true` → `$true`, mocked `$false` → `$false`; `AppleTerminal` with it mocked `$true` → `$false`.
  - Same file, `Describe 'Restore-TuneBaseLook'`: `Mock Write-HostOscPacket { param($Packet) $script:sent = $Packet }`, `$State = @{ Reverted = $false; SettingsRestoreError = $null; SettingsRestoreUnchecked = $false; SettingsRestore = $null }`, a starting scheme read from `styles/eva/scheme.json`:
    - `-Kind 'WindowsTerminal'` without `-UseSettingsFile` → `$script:sent` is `Get-OscResetPacket`, by bytes;
    - `-Kind 'AppleTerminal'` → it is `Get-SchemeOscPacket -Scheme` of that scheme.

- [ ] **Step 2: Run them.** `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Style-Show.Tests.ps1 tests/Get-RevertOscPacket.Tests.ps1`
  Expected:
  - the new `show` case FAILS: the last packet re-emits eva;
  - the helper cases FAIL: the command is not found;
  - the `Restore-TuneBaseLook` cases FAIL: no parameter `Kind`;
  - every existing case passes.

- [ ] **Step 3: Implement.**
  - `lib/picker.ps1`: add `Test-RevertHandsBackToConfig` beside `Get-RevertOscPacket`. Its comment says it is the one statement of the rule and names its three callers.
  - In `Invoke-TerminalStyleShow`, `$perTab = Test-WezTermPerTab -Kind $kind` becomes `$revertToConfig = Test-RevertHandsBackToConfig -Kind $kind`. It is still asked before the `try`; the `finally` passes it as `-UseSettingsFile`. Update the comment above it.
  - `tstyles.ps1`: beside `$wezPerTab` (~1425), set `$revertToConfig = Test-RevertHandsBackToConfig -Kind $termKind`. `$restoreOriginalLook` passes `-UseSettingsFile:$revertToConfig` in place of `($useSettingsFile -or $wezPerTab)`. Leave `$useSettingsFile` and `$wezPerTab` alone: other code reads them.
  - `lib/tune.ps1`:
    - `Restore-TuneBaseLook` takes `-Kind`. Its `Get-RevertOscPacket -UseSettingsFile:` asks `Test-RevertHandsBackToConfig -Kind $Kind`.
    - The tuner's call passes `-Kind $tuneKind`.
  - `lib/creator.ps1:431`: pass `-Kind $kind`, the variable `Invoke-TerminalStyleCreate` sets from `Get-TerminalKind` (~line 340). Create refuses outside Windows Terminal, so that is `'WindowsTerminal'` there.

- [ ] **Step 4: Run them again.** Same command, plus `tests/Invoke-TerminalStyleCreate.Tests.ps1`, `tests/Creator-Preview.Tests.ps1` and every `tests/*Tune*.Tests.ps1`. Expected: PASS.

- [ ] **Step 5: CHANGELOG** entry: on Windows Terminal, `tstyles show` put back the colours by re-emitting the recorded style rather than handing the tab back to its profile, as the picker and tuner do, so a tab whose profile carried another style, or none, stayed in the recorded style until Windows Terminal reloaded; all three now ask `Test-RevertHandsBackToConfig`.

- [ ] **Step 6: Commit.**

### Task 4: the second word names the profile (#57), and the ignored-name note (#38)

**Files:**
- Modify: `tstyles.ps1` (two new functions beside `Get-CurrentWTProfileName`; the `random`, `reset` and style arms, ~1166-1233)
- Modify: `lib/help.ps1` (the apply topic's `-Target` paragraph, ~70-80; the `reset` topic's `Examples`, ~184)
- Create: `tests/Invoke-TerminalStyle-ProfileArgument.Tests.ps1`
- Modify: `tests/Help-ApplyTopic.Tests.ps1`
- Modify: `CHANGELOG.md`

**Interfaces:**
- Produces: `Resolve-ProfileArgument -Target <string> -Positional <string>` → `[pscustomobject]@{ Target = <string>; Error = <string or $null> }`. Target is `-Target` if non-empty, else `-Positional`. When both are non-empty and differ under `-ne` (case-insensitive), Target is `$null` and Error is the refusal copy.
- Produces: `Get-WTOnlyArgumentNote -Kind <string> -Target <string> -BackgroundImageProvided <bool>` → `[string[]]`, zero to two lines. Empty when `$Kind -eq 'WindowsTerminal'`. Otherwise the ignored-name line when `$Target`, then the ignored-image line when `$BackgroundImageProvided`.

- [ ] **Step 1: Write the failing tests.** New file, `InModuleScope TerminalStyles`; every dispatch case mocks `Show-UpdateNoticeIfAvailable`.
  - `Resolve-ProfileArgument`, one `-ForEach` table of `Target`, `Positional` → expected `Target`, `Error`:
    - `''`, `''` → `''`, `$null`
    - `''`, `'Ubuntu'` → `'Ubuntu'`, `$null`
    - `'Ubuntu'`, `''` → `'Ubuntu'`, `$null`
    - `'Ubuntu'`, `'ubuntu'` → `'Ubuntu'`, `$null`
    - `'Debian'`, `'Ubuntu'` → `$null`, `'''Ubuntu'' and -Target ''Debian'' name two different profiles. Give just one.'` (asserted with `-ceq`)
  - `Get-WTOnlyArgumentNote`:
    - `WindowsTerminal` with both given → empty;
    - `WezTerm` with `-Target 'Ubuntu'` → exactly the ignored-name line;
    - `WezTerm` with `-BackgroundImageProvided $true` → exactly the ignored-image line;
    - both → those two, in that order;
    - neither → empty.
  - Dispatch on Windows Terminal (`Mock Get-TerminalKind { 'WindowsTerminal' }`, the arms' targets mocked):
    - `Invoke-TerminalStyle -Arg 'eva' -SubArg 'Ubuntu'` → `Should -Invoke Apply-StyleDirect -Times 1 -Exactly -ParameterFilter { $StyleName -eq 'eva' -and $Target -eq 'Ubuntu' }`;
    - `-Arg 'random' -SubArg 'Ubuntu'` → `Invoke-RandomStyle` with `$Target -eq 'Ubuntu'`;
    - `-Arg 'reset' -SubArg 'Ubuntu'` → `Reset-StyleDirect` with `$Target -eq 'Ubuntu'`; this pins today's behaviour;
    - `-Arg 'eva' -SubArg 'Ubuntu' -Target 'Debian' -ErrorVariable err -ErrorAction SilentlyContinue` → `Apply-StyleDirect` invoked 0 times; `$err[0].Exception.Message` `-ceq` the refusal;
    - the same for `-Arg 'reset'`;
    - `-Arg 'eva' -SubArg 'ubuntu' -Target 'Ubuntu'` → `Apply-StyleDirect` with `$Target -eq 'Ubuntu'` (Review Focus 3);
    - `-Arg 'eva' -SubArg 'Ubuntu' -Target ''` → `$Target -eq 'Ubuntu'` (Review Focus 2);
    - `-Arg 'eva' -SubArg 'lain'` → `Apply-StyleDirect` with `$StyleName -eq 'eva' -and $Target -eq 'lain'` (Review Focus 1);
    - `-Arg 'eva' -Target 'Ubuntu'` → no `Write-Host` whose `"$Object"` starts with `Ignored`.
  - Dispatch outside Windows Terminal (`Mock Get-TerminalKind { 'WezTerm' }`, `Mock Write-Host {}`):
    - `-Arg 'eva' -SubArg 'Ubuntu'` → `Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { "$Object" -ceq <ignored-name line for Ubuntu> -and $ForegroundColor -eq 'Yellow' }`, and `Apply-StyleDirect` still invoked;
    - `-Arg 'eva' -BackgroundImage ''` → the ignored-image line, once;
    - `-Arg 'reset' -SubArg 'Ubuntu'` → the ignored-name line, once, and `Reset-StyleDirect` invoked;
    - `-Arg 'random' -Target 'Ubuntu'`, with `Apply-StyleDirect` mocked and `Invoke-RandomStyle` real → the ignored-name line exactly once (Review Focus 4);
    - `-Arg 'eva'` alone → no `Write-Host` starting `Ignored`.
  - `tests/Help-ApplyTopic.Tests.ps1`: the rendered apply help contains `tstyles eva 'Ubuntu'` (`[regex]::Escape`), and the `reset` topic's `Examples` contains `"tstyles reset 'Ubuntu'"`.

- [ ] **Step 2: Run them.** `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Invoke-TerminalStyle-ProfileArgument.Tests.ps1 tests/Help-ApplyTopic.Tests.ps1`
  Expected:
  - the helper cases FAIL: the commands are not found;
  - these dispatch cases FAIL: `eva Ubuntu`, `random Ubuntu`, both refusals, `-Target ''`, `eva lain`, and the off-Windows-Terminal lines;
  - the help cases FAIL;
  - these pins pass: `reset Ubuntu`, the case-only pair, `eva -Target`, and `eva` alone.

- [ ] **Step 3: Implement.**
  - The two functions in `tstyles.ps1`.
  - In each of the three arms, before handing off:
    1. call `Resolve-ProfileArgument -Target $Target -Positional $SubArg`;
    2. on `Error`, `Write-Error` it and `return`;
    3. assign `.Target` back to `$Target`;
    4. only when `$Target` or `$bgProvided`, write each line of `Get-WTOnlyArgumentNote -Kind (Get-TerminalKind) -Target $Target -BackgroundImageProvided $bgProvided` with `Write-Host -ForegroundColor Yellow`. `reset` passes `$false` for `-BackgroundImageProvided`.
  - Keep forwarding `-Target $Target`: `tests/Help-ApplyTopic.Tests.ps1` reads the forwarded variables. Replace reset's `$resetTarget` and its comment.
  - Help, at the end of the `-Target` paragraph, keeping the 27-space indent:
    - `"                           The profile can also come second, here and",`
    - `"                           for random and reset: tstyles eva 'Ubuntu'.",`
  - Help: add `"tstyles reset 'Ubuntu'"` to `reset`'s `Examples`.

- [ ] **Step 4: Run them again.** Same command, plus `tests/Invoke-TerminalStyle-ResetDispatch.Tests.ps1` and every `tests/Help-*.Tests.ps1`. Expected: PASS.

- [ ] **Step 5: CHANGELOG** entries:
  - the second word was dropped by the style and `random` arms, which styled the current tab, said "Style applied" and rolled `settings.json.bak`; one rule now serves all three arms, and two different names are refused, where `-Target` used to win silently for `reset`;
  - outside Windows Terminal, a profile name and `-BackgroundImage` were ignored silently; they are now named as ignored.

- [ ] **Step 6: Run the full suite.** `~/TerminalStyles/.claude/tools/run-pester.sh .` Expected: `exit=0`, 0 failed.

- [ ] **Step 7: Commit.**
