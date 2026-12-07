# zsh/bash staged copies Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A new zsh/bash tab shows the style `tstyles current` names, from the code of the installed release: after any update route, after `shell-remove` + `shell-init`, after re-sourcing the rc file, and in a tab that was open when another tab applied the style.

**Architecture:** The runtime (`shell/tstyles.sh`) learns to reload the prompt on a repeat load and to tell an apply, a refresh and a new runtime apart by one `cksum` of three files. The PowerShell side gains a stamp (`staged.json`) that records what each group of copies was staged from, and a refresh at the top of every `tstyles` command rewrites the copies that exist when the running module is newer. `shell-init` re-stages the recorded style. One helper picks what the `$PROFILE` loader and the zsh shim import, fixing Homebrew.

**Tech Stack:** PowerShell 7 and Windows PowerShell 5.1 (module code), POSIX sh for bash 3.2+ and zsh (runtime), Pester 5 (tests; pty tests through `script`).

**Spec:** `docs/superpowers/specs/2026-11-28-shell-staged-copies-design.md`. Read it first. This plan argues from it and does not repeat its reasons.

## Global Constraints

- Read `CLAUDE.md` before the first task. Its "Sandboxing" section is binding. Any test that can reach rc files binds `-HomeDir` (and `-ZDotDir` where taken) to `$TestDrive`. Any test that can reach the data root sets `$script:TStylesDataRoot = $TestDrive` inside `InModuleScope TerminalStyles`. Never run `shell-init`, `register`, `reset`, `uninstall` or an apply against the real environment.
- Shell-side names in `shell/tstyles.sh` are `_ts_`-prefixed on every column. Every ambient read is `${VAR-}` (nounset safety, see the file header). The code must run on bash 3.2 (macOS), current bash, and zsh.
- Module code runs on Windows PowerShell 5.1: no `??`, no ternary, no `-Parallel`, and no `ArgumentList` on `ProcessStartInfo` outside tests.
- rc files are read with `Read-RcFileText` and never written by anything in this plan except `shell-init`'s existing writer.
- Output rules: success is silent. A new line is one line that names the file or style. A status is never collapsed into a boolean (CLAUDE.md, "Every user-facing message is a claim").
- Commit messages are plain sentences in the repo's style (see `git log`). No `Co-Authored-By` or other Claude trailer.
- Run tests with the safe runner, from the worktree root:
  `~/TerminalStyles/.claude/tools/run-pester.sh . tests/<File>.Tests.ps1`.
  The full suite is `~/TerminalStyles/.claude/tools/run-pester.sh .` (about two minutes). It prints the summary, any failures and the log path.

## Review Focus

1. **A data root with a space in it.** On macOS the default is `~/Library/Application Support/TerminalStyles`. The wrapper's `cksum` parsing must keep the whole path. Pinned in Task 1 (the sandbox folder names contain a space).
2. **A user rc running under `set -u`.** The new wrapper and repeat-load code must not error on an unset variable. Pinned in Task 1 (a nounset run of the apply reload).
3. **A stamp that's corrupt, empty, an array, or from a newer release with extra fields.** It is read as missing when unparseable, and extra fields are ignored. It must never throw out of a `tstyles` command. Pinned in Task 4.
4. **A stamp version that won't parse as `[version]`** (`"0.10.1-beta"`, `""`, a number). It counts as stale, which means one refresh, not a crash. Pinned in Task 4.
5. **A refresh that fails halfway.** The data root is unwritable, or a style copy fails after the runtime succeeded. The command still runs, the notice names the data folder, and the module fields go back so the next command retries. Pinned in Task 5.

---

### Task 1: The runtime reloads the prompt when it should, and runs none of the user's aliases (#27, #36)

**Files:**
- Modify: `shell/tstyles.sh` (data-root block ~line 40, `ts_load` ~255-306, `tstyles()` ~314-387)
- Test: `tests/Shell-Runtime-Escaping.Tests.ps1`. It already has `Invoke-UnderPty`, `New-ApplySandbox` and `New-PtyWrapper`.

**Interfaces:**
- Produces, consumed by Tasks 5 and 6 through the files they write: the wrapper re-sources `$TSTYLES_DATA/tstyles.sh` when it changed. It reloads the prompt with its banner when `$TSTYLES_DATA/current-style.json` changed, and quietly when only `$TSTYLES_DATA/current-prompt.sh` changed.

- [ ] **Step 1: Extend the test sandbox.** In `New-ApplySandbox`:
  - Put a space in the data folder name (`'data dir'`).
  - Copy `shell/tstyles.sh` into it.
  - Write a `current-style.json`.
  - Give the stub `pwsh` three more subcommands:
    - `eva` additionally appends a line to `current-style.json`, as an apply's new `appliedAt` would.
    - `same` appends to `current-style.json` only. This is an apply of the style already staged.
    - `refresh` copies `styles/eva/prompt.sh` over `current-prompt.sh` without touching the record. This is a refresh on a read-only command.
    - `newruntime` appends `ts_probe_new() { echo TSPROBE-NEWHELPER; }` to the staged `tstyles.sh`.

  Tests source `"$TSTYLES_DATA/tstyles.sh"` (the staged copy), not the repo file.

- [ ] **Step 2: Write the failing pty tests**, each in bash and in zsh, with the existing wrappers' `--init-file` / `ZDOTDIR` + `zsh -d -i` shapes and an rc that ends in `exit`:
  - `It 'a second source brings the style prompt back without a second banner'`: the rc sources the runtime, sets `PS1='TSPROBE-USERPROMPT'` (and `PROMPT` in zsh), then sources it again.
    - Assert: the log has `UMBRELLA CORP` exactly once (stage `styles/umbrella/prompt.sh`), and the prompt variable no longer equals `TSPROBE-USERPROMPT`.
  - `It 're-applying the style a tab already has reloads its prompt'`: stage sober, so the tab's `PS1` is sober's. The rc then copies eva's `prompt.sh` over `current-prompt.sh` directly (another tab applied eva), then runs `tstyles same`, then echoes `TSPROBE-SWAPPED` if the prompt contains `PILOT`.
    - Assert: `TSPROBE-SWAPPED` is printed. Today it isn't: the prompt file is unchanged during the call.
  - `It 'a refresh swaps the prompt without printing its banner'`: run `tstyles refresh`.
    - Assert: the prompt contains `PILOT`, and `ANTA BAKA` is not in the log.
  - `It 'an apply still prints the banner'`: run `tstyles eva`.
    - Assert: `ANTA BAKA` is in the log, and the prompt contains `PILOT`.
  - `It 'a changed runtime is re-sourced from inside tstyles'`: run `tstyles newruntime; ts_probe_new`.
    - Assert: `TSPROBE-NEWHELPER` is in the log and `command not found` is not.
  - `It 'a read-only command reloads nothing'`: run the stub with `list`.
    - Assert: `ANTA BAKA` is not in the log, and the prompt still contains sober's marker.
  - `It 'the user''s cat, cksum and uname do not run in the runtime''s place'`: the rc defines `alias cat='echo TSPROBE-CAT-RAN'` and `cksum() { echo TSPROBE-CKSUM-RAN; }`, then sources the runtime and runs `tstyles eva`.
    - Assert: the log contains `]4;0;#000000` (the replayed packet) and `PILOT` in the prompt check, and contains neither `TSPROBE-CAT-RAN` nor `TSPROBE-CKSUM-RAN`.
  - `It 'the data-root fallback ignores a uname function'` (non-pty, `Invoke-Shell`): `bash -c` runs `unset OSTYPE TSTYLES_DATA; uname() { echo TSPROBE; }; HOME=<TestDrive>; . <runtime>; echo "$TSTYLES_DATA"`.
    - Assert: the output does not contain `TSPROBE`.
  - `It 'the apply reload runs under set -u'`: the `tstyles eva` case with `set -u` at the top of the rc.
    - Assert: `TSPROBE-SWAPPED` is printed and `unbound variable` / `parameter not set` is not in the log.
  - Delete the two source-text Its in `Describe 'the tstyles shell function does not reprint the banner'` (lines 333-348). The behavioural tests above replace them, and CLAUDE.md lists source-text asserts as tests that measure nothing.

- [ ] **Step 3: Run them and see them fail.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Shell-Runtime-Escaping.Tests.ps1`
  Expected: the new Its for second source, re-apply, refresh-without-banner, runtime re-source and cat/cksum/uname FAIL. The apply-banner and read-only Its may already pass.

- [ ] **Step 4: Change `shell/tstyles.sh`.**
  - **Data root:** `${OSTYPE:-$(command uname -s)}`.
  - **`ts_load`:**
    - The palette replay is `command cat "$TSTYLES_DATA/current-style.osc"`.
    - When `_ts_loaded` is set, run `ts_prompt_load >/dev/null` then `return 0`, instead of returning straight away.
  - **New helper `_ts_sums`:** sets `_ts_sum_rt`, `_ts_sum_pr` and `_ts_sum_rec`, each to `"<crc> <size>"` or empty. It does so from ONE `command cksum "$TSTYLES_DATA/tstyles.sh" "$TSTYLES_DATA/current-prompt.sh" "$TSTYLES_DATA/current-style.json" 2>/dev/null`, read line by line with `while read -r _ts_c _ts_s _ts_p` from a here-document and matched by path suffix with `case`. The path is the rest of the line, so spaces survive.
  - **`tstyles()`:**
    - Replace the `shasum`/`md5sum` blocks with `_ts_sums` before the call (copy the three into `_ts_b_*`) and after it.
    - When `_ts_rc` is 0:
      1. If `_ts_sum_rt` is non-empty and differs from before, source `"$TSTYLES_DATA/tstyles.sh"`.
      2. Then, if the record's sum differs, run `ts_prompt_load` (banner).
      3. Otherwise, if only the prompt's sum differs, run `ts_prompt_load >/dev/null`.
      4. If all six sums are empty, run `ts_prompt_load`, failing open as today.
    - Unset every `_ts_` temporary afterwards.
    - Update the comments that describe the old hash gate.

- [ ] **Step 5: Run the file again, then the other shell test files.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Shell-Runtime-Escaping.Tests.ps1 tests/Shell-Prompt.Tests.ps1 tests/Shell-Runtime-Nounset.Tests.ps1 tests/Shell-Runtime-PwshMissing.Tests.ps1`
  Expected: all pass, including `the runtime itself leaks nothing into the user shell`.

- [ ] **Step 6: Commit.**
  ```bash
  git add shell/tstyles.sh tests/Shell-Runtime-Escaping.Tests.ps1
  git commit -m "Reload the zsh/bash prompt on a repeat load and after an apply of the same style, and call cat, cksum and uname past the user's aliases"
  ```

### Task 2: No carriage return reaches a loader block, and one already there can be found (#12)

**Files:**
- Modify: `terminals.ps1` (`Get-ShellLoaderBlock` ~934; add `Find-ShellLoaderBlockWithCR` next to `Test-ShellLoaderPresent` ~1615)
- Modify: `.gitattributes`, `scripts/publish.ps1:186-202`
- Test: `tests/Shell-Integration.Tests.ps1`, `tests/Shell-Files-Are-LF.Tests.ps1`

**Interfaces:**
- Produces: `Find-ShellLoaderBlockWithCR -Path <string[]>` returns `[string[]]`: the paths whose TerminalStyles block (the same BEGIN..END span `Register-ShellLoader` matches) contains a CR. It reads with `Read-RcFileText`, never writes, and silently skips missing or unreadable files. Task 5 consumes it.

- [ ] **Step 1: Write the failing tests.**
  - In `Shell-Integration.Tests.ps1`, Describe `'the loader block quotes the path safely'`: `It 'has no carriage return even when terminals.ps1 was checked out with CRLF'`. This simulates a Windows checkout:
    - Read `terminals.ps1` and replace every `"`n"` with `"`r`n"`.
    - Parse the result with `[System.Management.Automation.Language.Parser]::ParseInput`, and find the `FunctionDefinitionAst` named `Get-ShellLoaderBlock`.
    - Inside `InModuleScope TerminalStyles`, dot-source `[scriptblock]::Create($ast.Extent.Text)` so the CRLF copy replaces the function, then call `Get-ShellLoaderBlock`.
    - Assert: the result does not contain `"`r"`. It fails today, because the here-string keeps the CRLF.
    - Re-import the module in `AfterEach` (`Import-Module ... -Force`) so the redefinition doesn't leak.
  - New Describe `'Find-ShellLoaderBlockWithCR'` in `InModuleScope`, files under `$TestDrive`:
    - `It 'names a file whose block has CRLF line endings'`: assert `@(Find-ShellLoaderBlockWithCR -Path $rc)` equals `@($rc)`.
    - `It 'ignores CRLF outside the block'`: CRLF in the user's lines, LF block. Assert it returns an empty array.
    - `It 'ignores a file with no block, and a missing file'`.
    - `It 'writes nothing'`: compare `[System.IO.File]::ReadAllBytes` before and after, plus the `LastWriteTimeUtc` from `[System.IO.File]::GetLastWriteTimeUtc`.
  - In `Shell-Files-Are-LF.Tests.ps1`, extend `It 'pins eol=lf for every extension a shell reads'`, or add a sibling `It 'pins eol=lf for PowerShell sources'`, asserting `.gitattributes` has `*.ps1`, `*.psm1` and `*.psd1` with `text eol=lf`.

- [ ] **Step 2: Run and see them fail.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Shell-Integration.Tests.ps1 tests/Shell-Files-Are-LF.Tests.ps1`
  Expected: FAIL. `Find-ShellLoaderBlockWithCR` isn't recognised, and the `.gitattributes` lines are missing.

- [ ] **Step 3: Implement.**
  - `Get-ShellLoaderBlock` returns its here-string with `` -replace "`r`n", "`n" -replace "`r", "`n" ``.
  - Add `Find-ShellLoaderBlockWithCR`. Reuse the BEGIN/END pattern that `Register-ShellLoader` uses: read it from the same variables, and don't retype it.
  - `.gitattributes`: add `*.ps1`, `*.psm1` and `*.psd1` with `text eol=lf`, plus a two-line comment naming the here-string reason.
  - `publish.ps1`: the extension filter becomes `'.sh', '.js', '.ps1', '.psm1', '.psd1'`. Make the throw message and the final line say "shell and PowerShell files". The `.sh` count check stays as it is.

- [ ] **Step 4: Run the tests and see them pass.** Use the same command as Step 2. Expected: PASS.

- [ ] **Step 5: Commit.**
  ```bash
  git add terminals.ps1 .gitattributes scripts/publish.ps1 tests/Shell-Integration.Tests.ps1 tests/Shell-Files-Are-LF.Tests.ps1
  git commit -m "Write the rc loader block LF-only whatever terminals.ps1 was checked out with, and pin PowerShell sources to LF"
  ```

### Task 3: One rule picks what the `$PROFILE` loader and the zsh shim import (Homebrew shim)

**Files:**
- Modify: `lib/update.ps1:595-612` (register's `$loaderImport`), `terminals.ps1` (`Sync-ShellRuntime` ~742-752)
- Test: `tests/PackageManager-Installs.Tests.ps1`, `tests/Shell-Runtime-Escaping.Tests.ps1` (Describe `'the generated tstyles-cli.ps1 shim'`)

**Interfaces:**
- Produces: `Get-ModuleImportTarget` returns `[pscustomobject]@{ Kind = 'Path' | 'Name'; Value = [string] }`. It lives in `lib/update.ps1` beside `Get-TerminalStylesInstallKind`.
  - Bootstrap gives `Path`, with `Join-Path $script:TStylesModuleRoot 'TerminalStyles.psd1'`.
  - Homebrew gives `Path`, with `Join-Path (Get-HomebrewStableModuleRoot -ModuleRoot $script:TStylesModuleRoot) 'TerminalStyles.psd1'`.
  - Everything else gives `Name`, with `TerminalStyles`.

- [ ] **Step 1: Write the failing tests.**
  - In the shim Describe: `It 'imports a Homebrew copy through its opt path'`. In `InModuleScope`, set `$script:TStylesDataRoot = $TestDrive` and add `Mock Get-TerminalStylesInstallKind { 'Homebrew' }` and `Mock Get-HomebrewStableModuleRoot { '/opt/homebrew/opt/terminalstyles/libexec' }`. Then run `Sync-ShellRuntime`.
    - Assert: the shim contains `Import-Module '/opt/homebrew/opt/terminalstyles/libexec/TerminalStyles.psd1' -DisableNameChecking`.
  - `It 'imports a Scoop or Gallery copy by name'`: with kind `'PSResourceGet'`, assert the shim contains `Import-Module TerminalStyles -DisableNameChecking`.
  - In `PackageManager-Installs.Tests.ps1`: `It 'register and the shim name the same Homebrew manifest'`. With the same mocks, get register's loader body the way the existing Homebrew register test does, and the shim text from `Sync-ShellRuntime`. Extract the path from each.
    - Assert: the two paths are equal, the register line uses double quotes, and the shim line uses single quotes.

- [ ] **Step 2: Run and see them fail.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/PackageManager-Installs.Tests.ps1 tests/Shell-Runtime-Escaping.Tests.ps1`
  Expected: the Homebrew shim Its FAIL, because the shim says `Import-Module TerminalStyles`.

- [ ] **Step 3: Implement `Get-ModuleImportTarget` and use it in both places.**
  - Register keeps its Windows bootstrap `$env:LOCALAPPDATA` literal and its double-quoted `-f` form.
  - The shim keeps single quotes with `''` doubling for `Path` and the bare name for `Name`.
  - Fix the shim's comment that says only a bootstrap install bakes a path.

- [ ] **Step 4: Run the tests and see them pass.** Use the same command as Step 2. Expected: PASS, with the existing apostrophe and register tests still green.

- [ ] **Step 5: Commit.**
  ```bash
  git add lib/update.ps1 terminals.ps1 tests/PackageManager-Installs.Tests.ps1 tests/Shell-Runtime-Escaping.Tests.ps1
  git commit -m "Import a Homebrew copy through its opt path from the zsh/bash shim, by the rule register already used"
  ```

### Task 4: The stamp records what each group of copies was staged from

**Files:**
- Create: `lib/stagedcopies.ps1`. The loader picks up every `lib/*.ps1` (tstyles.ps1:230).
- Modify: `terminals.ps1` (`Sync-ShellRuntime`, `Set-ShellStyleState`), `lib/applystyle.ps1` (`Set-CurrentStylePrompt` ~1079)
- Test: `tests/Staged-Copies.Tests.ps1` (new)

**Interfaces:**
- Produces, in `lib/stagedcopies.ps1`:
  - `Get-StagedStampPath`: `[string]`, `Join-Path $script:TStylesDataRoot 'staged.json'`.
  - `Get-RunningModuleIdentity`: `[pscustomobject]@{ Version = [version]; Commit = [string] or $null; Root = [string] }`.
    - Version comes from `$MyInvocation.MyCommand.Module.Version`, falling back to `ModuleVersion` in `TerminalStyles.psd1` under `$script:TStylesModuleRoot` via `Import-PowerShellDataFile`.
    - Commit is the trimmed `.installed-sha` from `$script:TStylesModuleRoot`, read from disk on every call, only when `Get-TerminalStylesInstallKind` is `'Bootstrap'`. Otherwise it is `$null`.
    - Root is `$script:TStylesModuleRoot`.
  - `Read-StagedStamp`: a `[pscustomobject]` with optional `module`, `shell` and `pwsh` members, or `$null` when the file is missing, empty, unparseable, or not a JSON object. It never throws.
  - `Update-StagedStamp -Group <'module'|'shell'|'pwsh'> [-StyleName <string>] [-KeepPrompt] [-Identity <psobject>]`: no output, and it never throws (failures are swallowed).
    - It does read-modify-write of `staged.json` as UTF-8 without a BOM.
    - `module` writes `@{ version = "<x.y.z>"; commit; root }` from `-Identity`, or from `Get-RunningModuleIdentity` when `-Identity` isn't bound. A bound `-Identity $null` removes the `module` member.
    - `shell` and `pwsh` write `@{ style; keepPrompt }` and ALSO refresh `module` from the running identity. That is how an explicit apply stamps its own version, as spec section 2 requires.
  - `Test-StagedCopiesStale -Stamp <psobject or $null> -Identity <psobject> -AnyCopyExists <bool>`: `[bool]`.
    - No stamp gives `AnyCopyExists`.
    - A missing `module`, or a `module.version` that `[version]::TryParse` rejects, gives `$true`.
    - `Identity.Version -gt` the stamp's version gives `$true`.
    - Equal versions where `Identity.Commit` is non-empty and `-cne` the stamp's commit give `$true`.
    - Anything else gives `$false`.

- [ ] **Step 1: Write the failing tests** in `tests/Staged-Copies.Tests.ps1`, inside `InModuleScope TerminalStyles` with `$script:TStylesDataRoot = $TestDrive` in `BeforeEach`.
  - `Describe 'Test-StagedCopiesStale'`, written as `-ForEach` cases with named hashtable keys (see memory: Pester binds hashtable keys):
    - no stamp and copies exist: `$true`
    - no stamp and no copies: `$false`
    - stamp 0.10.0, running 0.10.1: `$true`
    - stamp 0.10.2, running 0.10.1: `$false` (an old tab after an update)
    - same version, different root: `$false`
    - same version, bootstrap commit `aaa` vs `bbb`: `$true`
    - same version, same commit: `$false`
    - `module` missing: `$true`
    - version `'0.10.1-beta'`: `$true`
    - version `''`: `$true`
  - `Describe 'Read-StagedStamp'`: missing file, empty file, `[]`, `"text"` and `{bad` each give `$null`. An object with an extra unknown member reads back with its `shell.style` intact.
  - `Describe 'Update-StagedStamp'`:
    - `shell` writes `{style, keepPrompt}` and a `module.version` equal to the running version.
    - A later `pwsh` write keeps the `shell` member.
    - `-Group module -Identity $null` removes `module` and keeps the others.
    - An unwritable data root doesn't throw. Point `$script:TStylesDataRoot` at a path under a file, so the directory can't exist.
  - `Describe 'the staging functions stamp what they staged'`:
    - `Set-ShellStyleState -StyleName eva -StyleDir <repo>/styles/eva -Scheme <parsed> -KeepPrompt` leaves `shell = {eva, true}`.
    - `Set-CurrentStylePrompt -StyleDir <repo>/styles/sober` leaves `pwsh = {sober, false}`.
    - `Sync-ShellRuntime` returning `'ok'` writes `module`.
    - When the copy fails, `Set-ShellStyleState` leaves an existing `shell` member unchanged. Force the failure with `Mock Copy-ShellFileAsLf { throw 'disk full' }`.
  - `Describe 'Get-RunningModuleIdentity'`:
    - Version equals `(Import-PowerShellDataFile <repo>/TerminalStyles.psd1).ModuleVersion`.
    - With `Mock Get-TerminalStylesInstallKind { 'Bootstrap' }` and `$script:TStylesModuleRoot` pointed at a `$TestDrive` folder holding `.installed-sha` with `abc123\n`, Commit is `abc123`.
    - With `'PSResourceGet'`, Commit is `$null`.

- [ ] **Step 2: Run and see them fail.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Staged-Copies.Tests.ps1`
  Expected: FAIL, because the functions aren't recognised.

- [ ] **Step 2b: Sandbox the data root in the test file that never did.** `tests/Set-CurrentStylePrompt.Tests.ps1` points `$script:TStylesCurrent` at `$TestDrive` but leaves `$script:TStylesDataRoot` live. Once `Set-CurrentStylePrompt` writes `staged.json`, that file would land in the real data root, which `Zz-RealStateUntouched` would then report. Add `$script:TStylesDataRoot = $TestDrive` to its `BeforeEach`. Grep the other files that assign `TStylesCurrent` for the same gap. The listing at plan time showed only this one with no data-root assignment.

- [ ] **Step 3: Create `lib/stagedcopies.ps1` with the five functions, and wire the three staging functions.**
  - `Sync-ShellRuntime` calls `Update-StagedStamp -Group module` just before `return 'ok'`.
  - `Set-ShellStyleState` calls `Update-StagedStamp -Group shell -StyleName $StyleName -KeepPrompt:$KeepPrompt` just before `return 'ok'`.
  - `Set-CurrentStylePrompt` calls `Update-StagedStamp -Group pwsh -StyleName (Split-Path -Leaf $StyleDir) -KeepPrompt:$KeepPrompt` on every non-`failed` status.
  - Keep a header comment that names spec sections 1 and 2.

- [ ] **Step 4: Run the new file and the files covering the touched functions.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Staged-Copies.Tests.ps1 tests/Shell-Integration.Tests.ps1 tests/Apply-StyleNonWT.Tests.ps1 tests/Picker-ShellStateStaging.Tests.ps1 tests/Apply-PromptStep.Tests.ps1 tests/Lib-Loading.Tests.ps1`
  Expected: PASS. If `Lib-Loading.Tests.ps1` lists lib files explicitly, add `stagedcopies.ps1` there.

- [ ] **Step 5: Commit.**
  ```bash
  git add lib/stagedcopies.ps1 terminals.ps1 lib/applystyle.ps1 tests/Staged-Copies.Tests.ps1 tests/Set-CurrentStylePrompt.Tests.ps1
  git commit -m "Record in staged.json which release and style each group of staged copies came from"
  ```

### Task 5: Every `tstyles` command brings the existing copies up to a newer release (#28)

**Files:**
- Modify: `lib/stagedcopies.ps1`, `tstyles.ps1` (`Invoke-TerminalStyle` ~1012), `terminals.ps1` (`Show-ShellStagingFailure` ~955)
- Test: `tests/Staged-Copies.Tests.ps1`

**Interfaces:**
- Consumes: Task 4's five functions, Task 2's `Find-ShellLoaderBlockWithCR`, and the existing `Get-ShellRcRemovalCandidate`, `Get-CurrentStyleRecord`, `Get-StyleDir`, `Get-StyleUnreadableFile`, `Read-StyleJson`, `Sync-ShellRuntime`, `Set-ShellStyleState` and `Set-CurrentStylePrompt`.
- Produces:
  - `Test-ModuleRootIsCheckout`: `[bool]`, `Test-Path -LiteralPath (Join-Path $script:TStylesModuleRoot '.git')`. In a worktree `.git` is a file, which also counts.
  - `Invoke-StagedCopiesRefresh [-HomeDir <string>] [-ZDotDir <string>]`: `[string]`, one of `'skipped'` (checkout), `'current'`, `'refreshed'` or `'failed'`. Its seams are forwarded to `Get-ShellRcRemovalCandidate` by what was BOUND, as `Invoke-TerminalStylesShellInit` does.
  - `Show-ShellStagingFailure -Status <string> [-Refresh]`: with `-Refresh`, the second line reads `New zsh/bash tabs keep the copies from the release before this one until that is fixed.`

- [ ] **Step 1: Write the failing tests**, in `Describe 'Invoke-StagedCopiesRefresh'` with `InModuleScope`. In `BeforeEach`: data root `$TestDrive/data`, `-HomeDir $TestDrive/home`, and `Mock Test-ModuleRootIsCheckout { $false }`. Each test builds the copies it needs with the real staging functions, then edits `staged.json` to an older version (`0.0.1`) to simulate an upgrade.
  - `It 'returns skipped in a source checkout and touches nothing'`: un-mock to `$true`. Assert the status, and that the bytes of every copy are unchanged.
  - `It 'returns current, and writes nothing, when the stamp matches'`. Assert `GetLastWriteTimeUtc` is unchanged for all five copies and the stamp.
  - `It 'rewrites the runtime, the shim and the style copies from the running module'`: corrupt each copy's content first (write `old`). After the refresh, `tstyles.sh` equals the repo's (LF-normalised), `current-prompt.sh` equals `styles/eva/prompt.sh`, and `current-style.ps1` equals `styles/eva/profile.ps1`. Status is `'refreshed'` and the stamp's `module.version` is the running one.
  - `It 'creates no copy that was absent'`, as `-ForEach` over each copy: delete one copy before the refresh and assert it is still absent after.
  - `It 'keeps a kept prompt kept'`: stamp `shell = {eva, true}` and no `current-prompt.sh`. After the refresh, there is still no `current-prompt.sh`.
  - `It 'infers from the record on the first run'`:
    - No stamp, record `{name: eva, terminal: WezTerm}`, all copies present but stale.
    - After the refresh: `current-prompt.sh` is eva's, `current-style.ps1` is eva's, and the stamp's `shell.style` and `pwsh.style` are both `eva`.
  - `It 'leaves current-style.ps1 alone on the first run after a Windows Terminal apply'`: the same, but record terminal `WindowsTerminal`. `current-style.ps1` bytes are unchanged.
  - `It 'refreshes only the runtime when the recorded style is gone or broken'`, as `-ForEach` over gone and broken:
    - Gone: stamp style `nosuch`. Broken: a user style under `data/styles/broken` whose `scheme.json` is `{bad`.
    - Assert: `tstyles.sh` is refreshed, `current-prompt.sh` keeps its bytes, and no exception is raised.
  - `It 'names a loader block with Windows line endings and writes no rc file'`: `$TestDrive/home/.zshrc` holds a CRLF block. Capture the information stream (6) or `Mock Write-Host`.
    - Assert: one line names the `.zshrc` path and `tstyles shell-init`, and the rc bytes are unchanged.
  - `It 'puts the module fields back when a staging step fails, so the next command retries'`: `Mock Set-ShellStyleState { 'failed' }`.
    - Assert: the status is `'failed'`, `Show-ShellStagingFailure` was called with `-Refresh`, the stamp's `module.version` is still `0.0.1`, and a second call tries again (the mock is invoked twice).
  - In `Describe 'Invoke-TerminalStyle runs the refresh'`:
    - `It 'before list'`: `Mock Invoke-StagedCopiesRefresh { 'current' }` and `Mock Show-StyleList {}`. Assert the refresh mock was invoked once.
    - `It 'not before <cmd>'` `-ForEach @('update','uninstall','shell-remove')`: mock the target function and assert the refresh mock was invoked 0 times. Also cover `-Update`.

- [ ] **Step 2: Run and see them fail.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Staged-Copies.Tests.ps1`
  Expected: the new Describes FAIL.

- [ ] **Step 3: Implement `Test-ModuleRootIsCheckout` and `Invoke-StagedCopiesRefresh`**, in spec section 2's order:
  1. checkout check
  2. read the stamp and identity
  3. `Test-StagedCopiesStale`, where `AnyCopyExists` is any of the five paths existing
  4. the runtime, then the shell group, then the pwsh group, each only when its copy exists
  5. the loader-block check over `Get-ShellRcRemovalCandidate`

  On any `'failed'`, call `Update-StagedStamp -Group module -Identity <the stamp's previous module, or $null>` and `Show-ShellStagingFailure -Status failed -Refresh`. On success, call `Update-StagedStamp -Group module`.

  The not-stale path must not call `Get-AvailableStyles`, read rc files or start a process.

- [ ] **Step 4: Wire `Invoke-TerminalStyle`.** As its first statement after `$bgProvided`, run `if (-not $Update -and $Arg -notin @('update','uninstall','shell-remove')) { [void](Invoke-StagedCopiesRefresh) }`. Add `-Refresh` to `Show-ShellStagingFailure`.

- [ ] **Step 5: Run the file, then the full suite.** The refresh now sits in front of every command, but the checkout guard should keep every existing test out of it.
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Staged-Copies.Tests.ps1`, then `~/TerminalStyles/.claude/tools/run-pester.sh .`
  Expected: PASS, with 0 failures in the full suite.

- [ ] **Step 6: Commit.**
  ```bash
  git add lib/stagedcopies.ps1 tstyles.ps1 terminals.ps1 tests/Staged-Copies.Tests.ps1
  git commit -m "Bring the staged zsh/bash and PowerShell copies up to a newer release at the next tstyles command"
  ```

### Task 6: `shell-init` brings back the recorded style (#26)

**Files:**
- Modify: `lib/stagedcopies.ps1`, `terminals.ps1` (`Invoke-TerminalStylesShellInit`, after the `$sync` checks ~1976-1985 and at its closing output)
- Test: `tests/Staged-Copies.Tests.ps1`

**Interfaces:**
- Produces: `Restore-ShellStyleStateFromRecord` returns `[string]`: the restored style name, or `$null` when there was nothing to do or it failed (a failure prints `Show-ShellStagingFailure`).
  - It does nothing when `current-style.osc` exists, when there is no record, or when the record's style doesn't resolve or is unreadable.
  - The kept-prompt choice is `shell.keepPrompt` when `shell.style -ceq` the record's name. Otherwise it is `-not (Test-Path -LiteralPath $script:TStylesCurrent)`.

- [ ] **Step 1: Write the failing tests** in `Describe 'shell-init restores the recorded style'`, with `InModuleScope`, a `$TestDrive` data root, `-HomeDir $TestDrive/home` and an existing `.zshrc`.
  - `It 'stages the recorded style after shell-remove'`:
    - Apply-like setup: `Set-ShellStyleState` for eva, `Set-CurrentStylePrompt` for eva, and `Set-CurrentStyleRecord -StyleName eva -Kind WezTerm`.
    - Then run `Invoke-TerminalStylesShellInit -Remove -HomeDir ...` followed by `Invoke-TerminalStylesShellInit -HomeDir ...`.
    - Assert: `current-style.osc` exists, `current-prompt.sh` equals eva's, and the output has one line naming `eva`.
  - `It 'keeps a kept prompt kept'`: the same, with eva staged `-KeepPrompt`. After init there is no `current-prompt.sh`.
  - `It 'restores nothing after a reset'`: after setup, `Clear-CurrentStyleRecord` and `Clear-ShellStyleState` (what reset does to these), then init. Assert there is no `current-style.osc` and no line naming eva.
  - `It 'infers the prompt from current-style.ps1 when there is no stamp'`: delete `staged.json` and `current-style.ps1`, then remove + init. Assert there is no `current-prompt.sh`.
  - `It 'says nothing extra when the copies are already there'`: init twice. The second run prints no restore line.

- [ ] **Step 2: Run and see them fail.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Staged-Copies.Tests.ps1`
  Expected: the new Describe FAILs.

- [ ] **Step 3: Implement `Restore-ShellStyleStateFromRecord`, and call it from `Invoke-TerminalStylesShellInit`** right after the `$sync` checks. When it returns a name, print `  New zsh/bash tabs will show <name> again.` (Gray) with the closing lines.

- [ ] **Step 4: Run the tests and see them pass.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Staged-Copies.Tests.ps1 tests/Shell-Integration.Tests.ps1 tests/ShellInit-PlatformPromise.Tests.ps1 tests/Uninstall-ReversesShellInit.Tests.ps1`
  Expected: PASS.

- [ ] **Step 5: Commit.**
  ```bash
  git add lib/stagedcopies.ps1 terminals.ps1 tests/Staged-Copies.Tests.ps1
  git commit -m "Stage the recorded style again when shell-init runs after shell-remove"
  ```

### Task 7: Docs, the full suite, and a live check on this Mac

**Files:**
- Modify: `CHANGELOG.md` (`[Unreleased]` → `### Fixed`, and the 0.8.46 entry), `docs/wiki/Updating-and-Uninstalling.md`. Check `lib/help.ps1:337-365` and change it only if a sentence is now false.

- [ ] **Step 1: Write the CHANGELOG bullets**, one per item, in the surrounding prose style (mechanism plus user-visible consequence; see CLAUDE.md):
  - #28: the refresh and stamp, plus the newer-wins rule.
  - #26: shell-init restores.
  - #27: repeat load, apply of the same style, and the quiet refresh reload.
  - #36: `command` for outside tools.
  - #12: LF block, `.gitattributes`, publish gate, and the report-don't-repair line.
  - Homebrew: the shim.
  - Name the two known limits from the spec: a tab opened before this release may print the banner once after the first refresh, and pre-0.8.21 pinned shims recover at the first `tstyles` command run in PowerShell.
  - Append to the 0.8.46 bullet's last paragraph: `(Not for the rc file's loader block: see the [Unreleased] fix for audit #12.)`.

- [ ] **Step 2: Update the wiki page.** Add a zsh/bash paragraph: after an update by any route, the next `tstyles` command refreshes the copies zsh and bash run from, and new tabs use them from then on. Add the pre-0.8.21 note.

- [ ] **Step 3: Run the full suite.**
  Run: `~/TerminalStyles/.claude/tools/run-pester.sh .`
  Expected: 0 failed. Record the passed/skipped counts for the PR.

- [ ] **Step 4: Live check in a throwaway HOME.** Never the real one. Build `$SB=$(mktemp -d)`, then:
  - Run `git archive HEAD | tar -x -C "$SB/mod/TerminalStyles"`. It is a non-git copy, so the checkout guard doesn't fire.
  - Under `env -i HOME="$SB/home" PATH=... PSModulePath="$SB/mod" pwsh-preview -NoProfile`:
    - `Import-Module TerminalStyles`
    - `Invoke-TerminalStylesShellInit -HomeDir "$SB/home"`
    - apply `eva` through `Apply-StyleNonWT` with `TERM_PROGRAM=WezTerm`
    - `Invoke-TerminalStylesShellInit -Remove -HomeDir ...`, then `Invoke-TerminalStylesShellInit -HomeDir ...`
    - Confirm `current-style.osc` and `current-prompt.sh` are back.
  - Edit `staged.json`'s `module.version` to `0.0.1` and run `Invoke-TerminalStyle list`. Confirm the copies are rewritten and the version is restored.
  - Open zsh under `script` with `ZDOTDIR="$SB/home"` (the `.zshrc` shell-init wrote). Run `tstyles current`. Confirm it names eva and that the prompt has eva's `PILOT`.
  - Delete `$SB` afterwards.

- [ ] **Step 5: Commit.**
  ```bash
  git add CHANGELOG.md docs/wiki/Updating-and-Uninstalling.md lib/help.ps1
  git commit -m "Record the zsh/bash staged-copy fixes in the CHANGELOG and the wiki"
  ```

- [ ] **Step 6: Push and open the PR** (`fix/shell-staging` → `main`).
  - The body lists the six fixes, the two known limits, the suite counts, the live check, and the owed real-Homebrew check. It carries no Claude footer.
  - Wait for CI on all four legs. The user merges.
