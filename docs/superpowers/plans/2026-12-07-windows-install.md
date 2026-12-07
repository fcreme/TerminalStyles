# Windows install fixes: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Someone on Windows who follows the install steps ends up with a
working TerminalStyles, or a message saying what is left to do.

**Architecture:** One launch helper starts a PowerShell engine with the
environment a new window would have. It lives in `tstyles.ps1` and, as a
token-identical twin, in `install.ps1`. `Resolve-PowerShellProfileTarget` uses
it to ask each engine two more questions and records what would stop a new
window loading TerminalStyles; register skips those. Downloads reuse the
existing `Enable-Tls12` / `Restore-SecurityProtocol` pair.

**Tech Stack:** PowerShell 7 and Windows PowerShell 5.1, Pester 5/6, plain HTML
and Markdown.

**Spec:** `docs/superpowers/specs/2026-12-07-windows-install-design.md`

## Global Constraints

- Code and tests run on Windows PowerShell 5.1: no `??`, `?.`, ternary or `&&`.
  `.ps1` string literals stay ASCII (`--`, never an em dash).
- Every user-facing message is a claim: true on every path that prints it.
- Never run register, uninstall or the installer against the real machine.
  Register tests pass `-Targets`, or mock `Get-PowerShellEngineCandidate` to
  return stand-in `.ps1` engines under `$TestDrive`. A real engine may be
  launched only to ask it a question. Never run `Set-ExecutionPolicy` for real.
- A test that changes `$env:PSExecutionPolicyPreference`, `$env:PSModulePath`
  or `[Net.ServicePointManager]::SecurityProtocol` saves it in `BeforeEach` and
  restores it in `AfterEach`. One that moves `$script:TStylesDataRoot` does the
  same.
- Output captured for matching goes through `Out-String -Width 500`: 5.1 wraps
  at 120 columns.
- `-Skip:` is evaluated at discovery. Use only `$env:OS` or `$PSVersionTable`
  in it. A filtered mock has an unfiltered sibling (Pester 6 throws without).
- Functions named the same in `install.ps1` and `tstyles.ps1` must be
  token-identical; `tests/Bootstrap-ModuleSync.Tests.ps1` compares them.
- Each task adds its entry under `## [Unreleased]`, `### Fixed` in
  `CHANGELOG.md`: the mechanism and what the user saw, in the style around it.
- Commits carry no attribution trailer (the user's standing rule).
- Test runner, from the worktree root:
  `~/TerminalStyles/.claude/tools/run-pester.sh . <test files>`. It prints
  failures and `exit=<rc> log=<path>`.

## Review Focus

1. **The people this bug already hit:** 5.1's profile has our line from an
   older register, and 5.1 still cannot load it. They hear that, not "Already
   registered". (Task 2)
2. **PowerShell 7 started by typing `pwsh` inside Windows PowerShell:** it finds
   TerminalStyles only through 5.1's folders, so a new PowerShell 7 window will
   not. Register must not set it up. (Task 1's real-engine test)
3. **`$ErrorActionPreference = 'Stop'` in the user's session**, and an engine
   that writes to stderr: 5.1 turns that into an error that ends the command.
   Register and the installer carry on. (Task 1)
4. **No PowerShell passes the check:** nothing is asked or written, and the
   output says neither "Nothing to do" nor "will auto-load". (Task 2)
5. **Every recommended font is already installed:** the offer still ends on
   "Done". (Task 3)

---

### Task 1: Ask what a new window would find (#42, #87)

**Files:**
- Modify: `tstyles.ps1` (after `Get-PowerShellEngineCandidate`, line 28)
- Modify: `install.ps1` (`Get-PowerShellEngineCandidate` line 26,
  `Get-ShellInfo` line 353, `Resolve-ExecutionPolicy` line 1183)
- Modify: `lib/update.ps1` (`Resolve-PowerShellProfileTarget`, line 992)
- Modify: `tests/Bootstrap-ModuleSync.Tests.ps1:158-168`
- Create: `tests/Invoke-FreshPowerShell.Tests.ps1`
- Test: `tests/Install-Hardening.Tests.ps1`

**Interfaces:**
- Produces, in both `tstyles.ps1` and `install.ps1`:
  - `Resolve-PowerShellEnginePath -Exe <string>` -> the program's full path, or
    nothing.
  - `Invoke-FreshPowerShell -Path <string> -Command <string> [-Platform <string>]`
    -> the child's output lines. Callers add `2>$null` where they want it quiet.
  - `Test-PolicyResolved -Policy <string>` -> `[bool]` (already in
    `install.ps1`; `tstyles.ps1` gets the twin).

- [ ] **Step 1: Write the failing tests** in
  `tests/Invoke-FreshPowerShell.Tests.ps1` (file header and imports as in
  `tests/Get-PowerShellEngineCandidate.Tests.ps1`):

```powershell
Describe 'Invoke-FreshPowerShell' {
    InModuleScope TerminalStyles {
        BeforeEach {
            $script:savedPref = $env:PSExecutionPolicyPreference
            $script:savedMods = $env:PSModulePath
            # A stand-in engine that says what it was started with.
            $script:engine = Join-Path $TestDrive ([guid]::NewGuid().ToString('n') + '.ps1')
            [System.IO.File]::WriteAllText($script:engine, @'
param([switch]$NoProfile, [switch]$NonInteractive, [string]$Command)
"PREF=[$env:PSExecutionPolicyPreference]"
"MODS=[$env:PSModulePath]"
if ($Command -eq 'fail') { throw 'the engine failed' }
'@)
            $env:PSExecutionPolicyPreference = 'Bypass'
            $env:PSModulePath = 'session-only' + [System.IO.Path]::PathSeparator + $script:savedMods
        }
        AfterEach {
            $env:PSExecutionPolicyPreference = $script:savedPref
            $env:PSModulePath = $script:savedMods
        }

        It 'hides a policy set for this session only, and puts it back' {
            $out = @(Invoke-FreshPowerShell -Path $script:engine -Command 'x')
            $out | Should -Contain 'PREF=[]'
            $env:PSExecutionPolicyPreference | Should -Be 'Bypass'
        }

        It 'gives a Windows engine the module folders of a new window, and puts these back' {
            $before = $env:PSModulePath
            $out = @(Invoke-FreshPowerShell -Path $script:engine -Command 'x' -Platform 'Windows') -join ' '
            $out | Should -Match 'MODS=\['
            $out | Should -Not -Match 'session-only'
            $env:PSModulePath | Should -Be $before
        }

        It 'leaves the module folders alone on <_>' -ForEach @('MacOS', 'Linux') {
            $out = @(Invoke-FreshPowerShell -Path $script:engine -Command 'x' -Platform $_) -join ' '
            $out | Should -Match 'session-only'
        }

        It 'puts both back when the engine fails' {
            $before = $env:PSModulePath
            { Invoke-FreshPowerShell -Path $script:engine -Command 'fail' -Platform 'Windows' } | Should -Throw
            $env:PSExecutionPolicyPreference | Should -Be 'Bypass'
            $env:PSModulePath | Should -Be $before
        }

        It 'lets a real engine complain on stderr without ending the caller, under Stop' {
            # Only Windows PowerShell 5.1 can fail this one.
            $ErrorActionPreference = 'Stop'
            $exe = (Get-Process -Id $PID).Path
            Invoke-FreshPowerShell -Path $exe -Command '[Console]::Error.WriteLine(''noise''); Write-Output ok' 2>$null |
                Should -Be 'ok'
        }

        It 'a module only this session can find does not count, in <_>' -Skip:($env:OS -ne 'Windows_NT') -ForEach @('pwsh.exe', 'powershell.exe') {
            $path = Resolve-PowerShellEnginePath -Exe $_
            if (-not $path) { Set-ItResult -Skipped -Because "$_ is not installed"; return }
            $name = 'TStylesProbe' + [guid]::NewGuid().ToString('n').Substring(0, 8)
            $dir = Join-Path (Join-Path $TestDrive 'mods') $name
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $dir "$name.psd1"), "@{ ModuleVersion = '1.0' }")
            $env:PSModulePath = (Join-Path $TestDrive 'mods') + ';' + $env:PSModulePath
            $ask = "@(Get-Module -ListAvailable -Name $name).Count"

            & $path -NoProfile -NonInteractive -Command $ask |
                Should -Be '1' -Because 'a plain child inherits the folder, or this test proves nothing'
            Invoke-FreshPowerShell -Path $path -Command $ask | Should -Be '0'
        }
    }
}

Describe 'Resolve-PowerShellEnginePath' {
    InModuleScope TerminalStyles {
        It 'finds the program behind a function of the same name' {
            $exe = @(Get-PowerShellEngineCandidate | ForEach-Object { $_.Exe } | Where-Object {
                Get-Command -Name $_ -CommandType Application -ErrorAction SilentlyContinue })[0]
            $exe | Should -Not -BeNullOrEmpty -Because 'some engine is running this test'
            Set-Item -Path "function:global:$exe" -Value { 'not a program' }
            try     { $path = Resolve-PowerShellEnginePath -Exe $exe }
            finally { Remove-Item -Path "function:global:$exe" }
            [System.IO.File]::Exists($path) | Should -BeTrue
        }

        It 'answers nothing for an engine that is not installed' {
            Resolve-PowerShellEnginePath -Exe 'no-such-engine' | Should -BeNullOrEmpty
        }
    }
}
```

- [ ] **Step 2: Run it.** `run-pester.sh . tests/Invoke-FreshPowerShell.Tests.ps1`.
  Expected: FAIL, the functions are not recognized.

- [ ] **Step 3: Implement the two functions in `tstyles.ps1`**, and copy
  `Test-PolicyResolved` there from `install.ps1`.

  `Resolve-PowerShellEnginePath` is `Get-Command -Name $Exe -CommandType
  Application, ExternalScript -ErrorAction SilentlyContinue`, first match, its
  `.Source`. `ExternalScript` is there for the tests' stand-in engines. Comment
  why: an alias or function named `pwsh` comes first otherwise, and has no path.

  `Invoke-FreshPowerShell`, whose body the tests do not determine:
  - Sets `$ErrorActionPreference = 'Continue'` for itself: on 5.1 a redirected
    stderr line is an error record, and under Stop it ends the caller.
  - `PSExecutionPolicyPreference` is removed for the launch. When `$Platform`
    (default `Get-TStylesPlatform`) is Windows, `PSModulePath` becomes
    `[Environment]::GetEnvironmentVariable('PSModulePath', 'User')`, or the
    `'Machine'` value when that is empty, or is removed when both are.
  - Launches `& $Path -NoProfile -NonInteractive -Command $Command` in a `try`
    and restores both in the `finally`.
  - Set and remove through the `Env:` drive. Passing `$null` to
    `SetEnvironmentVariable` arrives as `''`, which .NET 9 stores as an empty
    variable instead of removing it.

- [ ] **Step 4: Run it again.** Expected: PASS, the Windows rows skipped here.

- [ ] **Step 5: Write the failing installer tests** in
  `tests/Install-Hardening.Tests.ps1`, a new `Describe 'the installer asks what
  a new window would find'` that dot-sources `install.ps1` as its neighbours do.
  Its `BeforeEach` saves the variable, sets it to `Bypass`, and writes this
  stand-in, which like a real engine lets an inherited policy win:

```powershell
param([switch]$NoProfile, [switch]$NonInteractive, [string]$Command)
$policy = if ($env:PSExecutionPolicyPreference) { $env:PSExecutionPolicyPreference } else { 'Restricted' }
if ($Command -match 'PROFILE=') { 'PROFILE=/somewhere/profile.ps1'; "POLICY=$policy" } else { $policy }
```

```powershell
It 'reads a new window''s policy from a session running under Bypass' {
    (Get-ShellInfo -Exe $script:engine -Label 'Windows PowerShell 5.1').Policy | Should -Be 'Restricted'
    $env:PSExecutionPolicyPreference | Should -Be 'Bypass'
}

It 'does not call the policy fixed because this session runs under Bypass' {
    Mock Test-InteractiveConsole { $true }
    Mock Read-Host { 'y' }
    $out = Resolve-ExecutionPolicy -Exe $script:engine -Label 'Windows PowerShell 5.1' `
        -EffectivePolicy 'Restricted' 6>&1 | Out-String -Width 500
    $out | Should -Match "still 'Restricted'"
    $out | Should -Not -Match 'Done'
    $out | Should -Not -Match 'Process-scope' -Because 'the launch no longer carries one'
}
```

  Add the three function names to the list in `tests/Bootstrap-ModuleSync.Tests.ps1`
  ('still duplicates the ones it is supposed to').

- [ ] **Step 6: Run both files.** Expected: FAIL, with `Bypass` where
  `Restricted` is expected, and the three names missing from the twins.

- [ ] **Step 7: Use them.**
  - `install.ps1`: add the two twins beside `Get-PowerShellEngineCandidate`.
    `Get-ShellInfo` (keeping its `2>$null`) and `Resolve-ExecutionPolicy`
    (no redirect: its comment promises the engine's own error is on screen)
    resolve and launch through them. Drop "or a Process-scope policy" from both
    messages and the comment above them.
  - `lib/update.ps1`: `Resolve-PowerShellProfileTarget` resolves and launches
    through them, with `2>$null`. Its question does not change in this task.

- [ ] **Step 8: Run** the two files plus `tests/Invoke-FreshPowerShell.Tests.ps1`,
  `tests/Get-PowerShellEngineCandidate.Tests.ps1` and
  `tests/Invoke-TerminalStylesRegister.Tests.ps1`. Expected: PASS.

- [ ] **Step 9: CHANGELOG, then commit:** `Ask what a new PowerShell window
  would find`.

---

### Task 2: Register skips a PowerShell that cannot load TerminalStyles (#21)

**Files:**
- Modify: `lib/update.ps1` (`Invoke-TerminalStylesRegister` line 571,
  `Resolve-PowerShellProfileTarget` line 992)
- Modify: `lib/help.ps1:338-344`
- Modify: `README.md:60-67`, `docs/wiki/Install.md:11-18`,
  `docs/wiki/FAQ-and-Troubleshooting.md:7-9`
- Test: `tests/Invoke-TerminalStylesRegister.Tests.ps1`

**Interfaces:**
- Consumes: Task 1's `Resolve-PowerShellEnginePath`, `Invoke-FreshPowerShell`
  and `Test-PolicyResolved`.
- Produces: `Resolve-PowerShellProfileTarget [-IncludeMissing]
  [-LoaderKind <Name|Path>]`. Every target gains `CannotLoad` (`[string[]]`:
  any of `'scripts'`, `'module'`; empty when it can load, or was not asked) and
  `Policy` (`[string]`).

**Rules:**
- The question always starts with the `PROFILE=` line. `-LoaderKind` adds
  `POLICY=` (`Get-ExecutionPolicy`); `-LoaderKind Name` also adds `MODULE=`,
  the count from `Get-Module -ListAvailable -Name TerminalStyles` cut to the
  first. One launch, no double quotes in the command.
- `'scripts'` when a policy came back and `Test-PolicyResolved` refuses it.
  `'module'` when `MODULE=0` came back. A missing answer adds nothing.
- Two engines sharing one file keep only the reasons both gave.
- Register passes `-LoaderKind $importTarget.Kind`. An injected target without
  `CannotLoad` can load.
- The skip is the first arm of "Decide what to do per target", ahead of
  unreadable, malformed and already registered. `-Force` does not override it.

**Copy** (label, policy and commands vary; first line yellow, second gray,
commands cyan):

```
  Skipping Windows PowerShell 5.1: TerminalStyles isn't installed for it.
  Run this in Windows PowerShell 5.1, then tstyles register again:
    Install-Module TerminalStyles -Scope CurrentUser
```

- Scripts off: `it doesn't run scripts (execution policy: Restricted)` and
  `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`.
- Both: `TerminalStyles isn't installed for it, and it doesn't run scripts
  (execution policy: Restricted).`, then `Run these in ...` with the policy
  command first.
- The file already has our block: the second line is `Its profile already loads
  TerminalStyles. If its windows open on an error, run this there:` (`run these
  there:` for both). It is conditional because the check runs without the
  profile, which may itself add the module's folder.
- Nothing to write and something skipped, nothing refused: `Nothing was
  changed.` in place of `Nothing to do.`
- Closing line: unchanged when every target will load it. When any was skipped,
  refused or failed: `TerminalStyles will auto-load on every new <labels> tab.`,
  with the remaining targets' labels joined by ` and `.

- [ ] **Step 1: Write the failing tests**, a new Describe `'register leaves
  alone a PowerShell that could not load TerminalStyles'`. Its stand-in engines
  answer only what they are asked; an empty `$Policy` or `$Modules` means that
  line is never answered:

```powershell
function script:New-Engine {
    param([string]$Name, [string]$Policy = 'RemoteSigned', [string]$Modules = '1',
          [string]$ProfilePath = (Join-Path $script:d "$Name-profile.ps1"))
    $path = Join-Path $script:d "$Name.ps1"
    [System.IO.File]::WriteAllText($path, @'
param([switch]$NoProfile, [switch]$NonInteractive, [string]$Command)
if ($Command -match 'PROFILE=') { 'PROFILE=__PROFILE__' }
if ($Command -match 'POLICY=' -and '__POLICY__')  { 'POLICY=__POLICY__' }
if ($Command -match 'MODULE=' -and '__MODULES__') { 'MODULE=__MODULES__' }
'@.Replace('__PROFILE__', $ProfilePath).Replace('__POLICY__', $Policy).Replace('__MODULES__', $Modules))
    [pscustomobject]@{ Exe = $path; ProfilePath = $ProfilePath }
}
```

  Each test makes `$seven` (label `PowerShell 7`) and `$five` (label `Windows
  PowerShell 5.1`), mocks `Get-PowerShellEngineCandidate` to return them, and
  mocks `Get-ModuleImportTarget` to `Kind = 'Name'; Value = 'TerminalStyles'`
  unless it says otherwise. "Registered" means the file holds
  `# ===== TerminalStyles BEGIN =====`.

  1. `'skips one <Case>, and says what to run there'` `-ForEach` three rows:
     `'it is not installed for'` (`$five` Modules `0`), `'that runs no scripts'`
     (Policy `Restricted`), `'with both problems'`. `-Yes`. Asserts: `$seven`
     registered; `$five`'s file does not exist; the output holds the row's
     reason sentence from Copy; the command lines, read with
     `(?m)^ +((?:Set-ExecutionPolicy|Install-Module) .*?)\s*$`, equal the row's
     list in order; and it holds `auto-load on every new PowerShell 7 tab.`
  2. `'takes <_> as running no scripts'` `-ForEach 'Restricted', 'AllSigned',
     'Undefined'`: `(Resolve-PowerShellProfileTarget -IncludeMissing -LoaderKind
     Path)` for `$five` has `CannotLoad` equal to `@('scripts')`.
  3. `'does not ask for the module when the loader is a path'`: `Kind = 'Path'`,
     `$five` Modules `0`: both registered.
  4. `'does not skip one that did not answer'`: `$five` Policy and Modules both
     `''`: both registered.
  5. `'says when a skipped profile already loads it'`: `$five`'s file starts as
     the by-name block; Modules `0`. The output matches `already loads
     TerminalStyles` and neither `Already registered` nor `register again`; the
     file's bytes are unchanged.
  6. `'asks for nothing and promises nothing when none can load it'`: both
     Modules `0`, no `-Yes`, `Mock Confirm-Action { $true }`. `Nothing was
     changed\.`; neither `Nothing to do` nor `auto-load`; `Confirm-Action` not
     invoked; neither file exists.
  7. `'-Force does not bring the line back'`: as row 1 of test 1, with `-Force`:
     `$five`'s file does not exist.
  8. `'writes a profile two engines share when either can load it'`: both on one
     `ProfilePath`, one with Modules `0`: registered, nothing skipped.
  9. `'uninstall still looks in one register would skip'`: `$five` Modules `0`
     and its file exists: `Get-PowerShellProfileTarget` returns that path.

  In the existing tests, `'still writes every other target, and still promises
  auto-load for them'` now expects `auto-load on every new PowerShell 7 tab`,
  and the two `Should -Not -Match 'auto-load on every new shell tab'`
  assertions become `'will auto-load'`, or they would stop measuring anything.

- [ ] **Step 2: Run it.** Expected: 1, 2, 5, 6 and 7 FAIL, and so does the
  changed existing test. 3, 4, 8 and 9 pass already and hold the line.

- [ ] **Step 3: Implement** the rules and the copy in `lib/update.ps1`. The skip
  notice is its own function, `Write-RegisterSkip -Target <target>`. Correct the
  header comment of `Invoke-TerminalStylesRegister` ("both PowerShell engines").

- [ ] **Step 4: Say so elsewhere.**
  - `lib/help.ps1`, register topic: after "An engine that is not installed is
    skipped, not written to.", add that one whose new windows could not load
    TerminalStyles is skipped too, and that register says why and what to run.
  - `README.md` and `docs/wiki/Install.md`: "skips one that isn't installed"
    becomes "skips one that isn't installed or couldn't load TerminalStyles,
    saying what to run there".
  - `docs/wiki/FAQ-and-Troubleshooting.md`, "`tstyles` is not found in a new
    tab": add a sentence saying the same.

- [ ] **Step 5: Run** `tests/Invoke-TerminalStylesRegister.Tests.ps1`,
  `tests/Get-PowerShellEngineCandidate.Tests.ps1`,
  `tests/Show-TerminalStyleHelp.Tests.ps1`, `tests/Consent-Gates.Tests.ps1`,
  `tests/PackageManager-Installs.Tests.ps1`, `tests/Wiki-Links.Tests.ps1`.
  Expected: PASS.

- [ ] **Step 6: CHANGELOG, then commit:** `Register skips a PowerShell that
  cannot load TerminalStyles`.

---

### Task 3: TLS 1.2 for every download, and an honest font offer (#41)

**Files:**
- Modify: `lib/background.ps1` (`Update-CachedBackground`,
  `Get-StyleBundledBackground`), `lib/fonts.ps1` (`Resolve-FontPackage`)
- Modify: `tstyles.ps1:1656-1775` (the prefetch job) and `:2558-2568` (the
  picker's `finally`)
- Modify: `lib/picker.ps1` (`Invoke-FontFirstRunPrompt`, line 1218)
- Modify: `lib/update.ps1:204` (`Enable-Tls12`'s comment: no longer only the
  update path)
- Create: `tests/Download-Tls12.Tests.ps1`
- Test: `tests/Font-FirstRun.Tests.ps1`

**Interfaces:**
- Consumes: `Enable-Tls12` -> the value to put back, or `$null` when it changed
  nothing; `Restore-SecurityProtocol -Previous <value>`. Both in
  `lib/update.ps1`, unchanged.

- [ ] **Step 1: Write the failing tests** in `tests/Download-Tls12.Tests.ps1`.

  1. `'<Name> turns TLS 1.2 on first and puts the setting back'` `-ForEach` a
     background download (`Get-StyleBundledBackground`), a refresh
     (`Update-CachedBackground`, no `-WebRequest`, a cached image and no
     marker) and a font download (`Resolve-FontPackage`, no `-DownloadPath`).
     Mocks add to one list: `Enable-Tls12 { 'on'; returns 'before' }`,
     `Invoke-WebRequest { 'request'; throw 'offline' }`,
     `Restore-SecurityProtocol { "back:$Previous" }`. The list starts with
     `on`, holds at least one `request`, ends with `back:before`, and holds
     `on` once.
  2. `'<Name> really offers TLS 1.2 on Windows PowerShell'`, same three,
     `-Skip:($PSVersionTable.PSEdition -ne 'Desktop')`: the protocol is set to
     `Tls`, `Invoke-WebRequest` is mocked to record it and throw. Asserts as in
     `tests/Update-SaysWhatChanged.Tests.ps1:254-266`.
  3. The prefetch job. Find the one `CommandAst` in `tstyles.ps1` whose first
     element is `$jobStarter`. Inside `InModuleScope`, set `$jobStarter` to the
     name of a local function that keeps the `-ScriptBlock` and `-ArgumentList`
     it is given, set `$missingPaths` to one folder under `$TestDrive` and
     `$script:TStylesDataRoot` to `$TestDrive`, and run that command's text.
     - `'the job is handed Enable-Tls12 itself'`: argument 3 equals
       `${function:Enable-Tls12}.ToString()`.
     - `'the job runs it before its first request'`: run the kept script block
       with argument 3 replaced by code that writes a flag file, and
       `Invoke-WebRequest` mocked to record whether the file exists and throw.
       The first record is `$true`.
  4. `'the picker keeps TLS 1.2 on until the job has stopped'`, over
     `Invoke-TerminalStyle`'s AST: `Enable-Tls12` is called before the
     `$jobStarter` command, and in the `finally` that holds `Remove-Job`,
     `Restore-SecurityProtocol` comes after it.

  And in `tests/Font-FirstRun.Tests.ps1`, with the console pinned interactive,
  `Read-Host` answering `y`, two fonts in a mocked `Get-FontCatalog`,
  `Test-FontInstalled` false, `Install-Font` mocked:

  5. `'does not say Done when every font failed'`: `Resolve-FontPackage` throws.
     Not `Done`; matches `None of the fonts could be installed` and `tstyles
     font`; the `.fonts-prompted` marker exists.
  6. `'says Done when one installed and one did not'`.
  7. `'says Done when every font was already there'`: `Test-FontInstalled` true;
     `Resolve-FontPackage` not invoked.

- [ ] **Step 2: Run both.** Expected: 1, 3, 4 and 5 FAIL; 6 and 7 pass and hold
  the line; 2 is skipped here.

- [ ] **Step 3: Implement.**
  - The three functions each have a `try`/`finally` for `$ProgressPreference`;
    the pair goes there, `Enable-Tls12` before the `try`.
  - The picker calls `Enable-Tls12` just before it starts the job and
    `Restore-SecurityProtocol` right after `Remove-Job`. Comment why: a thread
    job shares this process's setting, so a download that put it back would cut
    the job off, and while it is on, the downloads' own calls change nothing.
  - The job takes a third parameter, `$EnableTls12`, and runs
    `[scriptblock]::Create($EnableTls12)` inside a `try` before its loop,
    discarding the result. The picker passes `${function:Enable-Tls12}.ToString()`.
  - The font offer counts what installed and what failed. Only when something
    failed and nothing installed: `None of the fonts could be installed. Try
    again anytime with 'tstyles font'.` in yellow.

- [ ] **Step 4: Run** both files plus `tests/Background-CacheRefresh.Tests.ps1`,
  `tests/Background-DownloadRace.Tests.ps1`,
  `tests/Background-NegativeCache.Tests.ps1`,
  `tests/Resolve-FontPackage.Tests.ps1`, `tests/Picker-ShellStateStaging.Tests.ps1`
  and `tests/Picker-NonWT.Tests.ps1`. Expected: PASS.

- [ ] **Step 5: CHANGELOG, then commit:** `Turn TLS 1.2 on for background and
  font downloads`.

---

### Task 4: Install steps that work in Windows PowerShell 5.1 (#43)

**Files:**
- Modify: `README.md:50-60` and `:89-90`, `docs/wiki/Install.md:1-43`,
  `docs/wiki/FAQ-and-Troubleshooting.md`, `docs/index.html:266-273` (and its
  `.cmd` styles, line 144)
- Create: `tests/Install-Docs.Tests.ps1`

- [ ] **Step 1: Write the failing test**, `'<_> gives each PowerShell a command
  it has'` `-ForEach 'README.md', 'docs/wiki/Install.md', 'docs/index.html'`:
  the page matches `Install-PSResource -Name TerminalStyles`, then
  `Windows PowerShell 5\.1`, then
  `iwr -useb https://raw\.githubusercontent\.com/fcreme/TerminalStyles/main/install\.ps1 \| iex`,
  in that order, and not `rare on modern Windows`. Strip tags from the HTML and
  decode `&gt;` first.

- [ ] **Step 2: Run it.** Expected: FAIL on all three.

- [ ] **Step 3: Write the docs.** Two labelled blocks, in this order:
  - **PowerShell 7**, on Windows, macOS or Linux: today's commands.
  - **Windows PowerShell 5.1**, the one that comes with Windows: the one-line
    installer.

  Then:
  - "On Windows it is already there" goes; the macOS/Linux sentence stays.
  - The `Import-Module` / `tstyles register` paragraph says it is for the
    PowerShell 7 command, since the one-line installer already sets up every
    new tab.
  - `docs/wiki/Install.md` keeps the heading `### Alternate: bootstrap
    installer`, which published pages link to. Its opening says it is the way
    to install in Windows PowerShell 5.1, which does not come with
    PSResourceGet, and works in PowerShell 7 too; that it installs from `main`,
    so you get changes before they are released; and that if it stops on
    `Could not create SSL/TLS secure channel`, run
    `[Net.ServicePointManager]::SecurityProtocol = 'Tls12'` first.
  - The FAQ gains `### Install-PSResource is not recognized` (the name in code
    marks): Windows PowerShell 5.1 does not come with it; use the bootstrap
    installer there, with a link.
  - The site's Install card carries both blocks, labelled, in the page's own
    style. Both `pre` blocks scroll inside the card on a narrow screen; nothing
    makes the page itself scroll sideways.

- [ ] **Step 4: Run** `tests/Install-Docs.Tests.ps1`, `tests/Wiki-Links.Tests.ps1`,
  `tests/README-Theme-Count.Tests.ps1`, `tests/README-Install-Size.Tests.ps1`,
  `tests/README-ApplyLocator.Tests.ps1`, `tests/README-Banner.Tests.ps1`.
  Expected: PASS.

- [ ] **Step 5: CHANGELOG, then commit:** `Give Windows PowerShell 5.1 an
  install command it has`.
