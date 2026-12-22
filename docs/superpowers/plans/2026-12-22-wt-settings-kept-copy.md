# Windows Terminal settings.json kept copy (audit batch 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Keep a copy of Windows Terminal's `settings.json` from before TerminalStyles first changes it, and roll `settings.json.bak` only when a command changes the file.

**Architecture:** One new never-throwing helper takes the first copy, `Save-WTSettingsKeptCopy` in lib/wtsettings.ps1. It is called from the choke point every committed write already passes, `Save-SettingsBackup`, and from the three preview owners as they open, replacing their `.bak` roll. The picker's Enter rolls `.bak` through a new `-BeforeChange` hook on `Complete-FilePreview`, from the byte-exact copy the session already keeps. A failed undo points at that same copy.

**Tech Stack:** PowerShell 7 and Windows PowerShell 5.1, Pester 5/6.

**Spec:** `docs/superpowers/specs/2026-12-22-wt-settings-kept-copy-design.md`

## Global Constraints

- Test runner: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" <test files>`. Its last line is `exit=N log=PATH`; `exit=0` is a pass.
- Every test that writes a file sets `$script:TStylesDataRoot` (and `$script:TStylesModuleRoot` and `$script:TStylesCurrent`, where an apply runs) to a `$TestDrive` folder, and gives settings paths under `$TestDrive`. Never the real `$HOME` (CLAUDE.md, "Sandboxing").
- Windows PowerShell 5.1: no `?.`, `??` or ternary; source files stay ASCII. Tests build U+2018 to U+201B with `[char]0x2018` and so on, never as literals.
- Timestamps: `(Get-Date).ToString('yyyyMMdd-HHmmss', [cultureinfo]::InvariantCulture)`.
- The first copy's file name: `settings.json.bak-<yyyyMMdd-HHmmss>` beside `settings.json`. "Already there" means a FILE whose name starts with `settings.json.bak-` under `[System.StringComparison]::OrdinalIgnoreCase`. A plain `settings.json.bak` does not count.
- Message copy is exactly as in the spec's "Messages" section.
- No message calls the first copy "the original".
- Commits carry no Co-Authored-By trailer (the user's standing rule).

## Review Focus

1. A `settings.json` with a UTF-8 BOM: the first copy and the Enter `.bak` must be byte-identical to it, BOM included (Tasks 1 and 2 assert on bytes).
2. A folder that already holds `apply.ps1`'s `settings.json.bak-<stamp>` copies: no new copy, while a plain `settings.json.bak` alone does not suppress one (Task 1).
3. Enter in the picker on a pick that leaves the file exactly as found: `.bak` is not rolled (Task 2).
4. A failed undo when the path holds a curly apostrophe: the printed line parses to `Copy-Item` with exactly the two paths (Task 3).
5. A non-Gregorian culture (th-TH): the stamp is still Gregorian (Task 1).

---

### Task 1: The first copy, taken at the committed-write choke point

**Files:**
- Modify: `lib/wtsettings.ps1`: add `Save-WTSettingsKeptCopy` and `Get-WTSettingsKeptCopyNote` before `Save-SettingsBackup` (line 853); change `Save-SettingsBackup`.
- Create: `tests/WTSettings-KeptCopy.Tests.ps1`
- Modify: `tests/Backup-BeforeValidation.Tests.ps1`: the "refuses to run before the target is known valid" It also asserts that no first copy was taken.

**Interfaces:**
- Produces: `Save-WTSettingsKeptCopy -Path <string>` returns `@{ Status = 'taken'|'exists'|'none'|'failed'; Path = <string or $null>; Reason = <string or $null> }` and never throws.
- Produces: `Get-WTSettingsKeptCopyNote -Result <hashtable> [-By picker|tuner|creator]` returns a string, or `$null` for `exists` and `none`. A failed in-frame note starts with `  ! `.
- Produces: `Save-SettingsBackup -Path -ResolvedTarget [-Quiet] [-From <string>]`. Without `-From` it takes the first copy, then copies `$Path` to `"$Path.bak"`. With `-From` it copies that file to `"$Path.bak"` and takes no first copy.

- [ ] **Step 1: Write the failing tests** in `tests/WTSettings-KeptCopy.Tests.ps1`. Use the file header of `tests/Show-SettingsRestoreFailure.Tests.ps1`: Import-Module in BeforeDiscovery and BeforeAll, bodies in `InModuleScope TerminalStyles`. Each It writes its own `settings.json` under a fresh `$TestDrive` subfolder, with bytes `$bom + "{ // mine`n }"` where `$bom = [byte[]](0xEF,0xBB,0xBF)`.
  - `It 'takes settings.json.bak-<stamp> beside it, byte for byte, when there is none'`: Status `taken`; `Path` matches `\.bak-\d{8}-\d{6}$`, `[System.IO.File]::ReadAllBytes($r.Path)` equals the file's bytes (compare with `-join ','`), and exactly one file in the folder starts with `settings.json.bak-`.
  - `It 'takes none when a settings.json.bak-* file is already there'`: pre-create `settings.json.bak-20200101-000000` holding `x`. Status `exists`, Path `$null`, still one such file, and its content is still `x`.
  - `It 'is not stopped by a plain settings.json.bak'`: pre-create `settings.json.bak`. Status `taken`.
  - `It 'says none when there is no settings.json'`: Status `none`, and no file is created.
  - `It 'leaves nothing behind that would block the next copy when it fails'`: `Mock Get-Date { [datetime]'2026-12-22T10:15:00' }`, then pre-create a DIRECTORY named `settings.json.bak-20261222-101500`, so the final move fails. Status `failed`, Reason not empty, no FILE starting with `settings.json.bak-`, and no `*.tmp` left in the folder. Then remove the directory and call again: Status `taken`.
  - `It 'stamps with the Gregorian calendar whatever the culture'`: mock Get-Date as above and set `[System.Threading.Thread]::CurrentThread.CurrentCulture = [cultureinfo]::new('th-TH')`, restored in `finally`. The leaf is exactly `settings.json.bak-20261222-101500`.
  - `It 'notes: one line per outcome, none for exists and none'`: `Get-WTSettingsKeptCopyNote` with `@{Status='taken';Path='/x/settings.json.bak-1'}` gives `Kept a copy of settings.json as it was before this change: /x/settings.json.bak-1 (tstyles never changes or deletes it)`. The same with `-By picker` gives `  Kept a copy of settings.json as the picker found it, beside it: settings.json.bak-1`. `@{Status='failed';Reason='denied'}` gives `Warning: could not keep a copy of settings.json before this change (denied); tstyles tries again the next time it writes the file.`, and with `-By tuner`, `  ! Could not keep a copy of settings.json as the tuner found it (denied)`. `exists` and `none` give `$null`.
  - `Describe 'Save-SettingsBackup takes the first copy'`. The target comes from `Resolve-WTProfileTarget -Settings ('{"profiles":{"list":[{"name":"PowerShell"}]}}' | ConvertFrom-Json) -TargetName 'PowerShell'`.
    - `It 'takes it before the first .bak, and says so once'`: call twice, capturing `6>&1 | Out-String`. One `settings.json.bak-*` file, holding the bytes from before the first call. The first output contains `Kept a copy of settings.json as it was before this change:` and the second does not.
    - `It '-From rolls .bak from that file and takes no first copy'`: `-From` a second file holding `found`. `.bak` holds `found`, and there is no `settings.json.bak-*`.
    - `It 'still rolls .bak when the first copy fails'`: `Mock Save-WTSettingsKeptCopy { @{ Status='failed'; Path=$null; Reason='denied' } }`. `.bak` is written, and the output contains `could not keep a copy of settings.json before this change (denied)`.
  - `Describe 'the first copy survives the commands after it'` (s04-1's scenario). Use the BeforeEach of `tests/Preview-Recovery-Writers.Tests.ps1` (data root under `$TestDrive`, the `probe` style, the mocks) without its preview session, and add a second style `probe2` (`scheme.json` named `probe2`, `theme.json` `{"colorScheme":"probe2","opacity":70}`). Write `settings.json` as `$bom` plus the `$script:pre` text.
    - `It 'apply, apply, reset: one copy, still the file before the first apply'`: run `Apply-StyleDirect -StyleName probe`, then `Apply-StyleDirect -StyleName probe2`, then `Reset-StyleDirect`, each with `-Target 'PowerShell'`. Exactly one `settings.json.bak-*` file, byte-equal to the starting bytes, and its text still contains `// mine` and `"colorScheme": "Campbell"`.
  - In `tests/Backup-BeforeValidation.Tests.ps1`, "refuses to run before the target is known valid": add the assertion that no file in `$TestDrive` starts with `s.json.bak-`.

- [ ] **Step 2: Run them and watch them fail**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/WTSettings-KeptCopy.Tests.ps1 tests/Backup-BeforeValidation.Tests.ps1 2>&1 | tail -3`
Expected: `exit=1`. The new Its fail because `Save-WTSettingsKeptCopy` and `Get-WTSettingsKeptCopyNote` are not recognized, and the scenario fails with no `settings.json.bak-*` file. The existing Its pass.

- [ ] **Step 3: Implement `Save-WTSettingsKeptCopy`, `Get-WTSettingsKeptCopyNote`, and the `Save-SettingsBackup` change**
  - **Save-WTSettingsKeptCopy:** scan `[System.IO.Directory]::GetFiles($dir)` for the prefix, so there is no Get-ChildItem wildcard or hidden-file rule. Then `[System.IO.File]::Copy($Path, $tmp)` and `[System.IO.File]::Move($tmp, $dest)`, with `$tmp = "$Path.tstyles-keep-<guid n>.tmp"`. These are .NET calls, so the existing `Copy-Item` mocks in the apply tests keep pinning only the `.bak`. On any failure, delete `$tmp` if it exists and return `failed` with `$_.Exception.GetBaseException().Message`.
  - **Save-SettingsBackup:** after the target guard and only without `-From`, print the note when there is one: Gray when taken, Yellow when failed. Its docstring says why `-From` takes no first copy: its caller, the picker's Enter, took it as the picker opened, and the file on disk then holds a preview.

- [ ] **Step 4: Run them and watch them pass**

Run: the Step 2 command, then `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Apply-StyleDirect-Backup.Tests.ps1 tests/Preview-Recovery-Writers.Tests.ps1 tests/Invoke-TerminalStyleFont.Tests.ps1 tests/Reset-StyleDirect.Tests.ps1 2>&1 | tail -3`
Expected: `exit=0` for both.

- [ ] **Step 5: Commit**

```bash
git add lib/wtsettings.ps1 tests/WTSettings-KeptCopy.Tests.ps1 tests/Backup-BeforeValidation.Tests.ps1
git commit -m "Keep a copy of settings.json before the first write to it"
```

### Task 2: The picker's Enter rolls .bak from the file as it found it

**Files:**
- Modify: `lib/previewsession.ps1`: add `Get-FilePreviewFoundCopy` before `Complete-FilePreview`; give `Complete-FilePreview` a `-BeforeChange` parameter; in `Show-FilePreviewResult`, print the commit's backup failure.
- Modify: `tstyles.ps1`: define `$backupFoundFile` next to `$resolvedForBackup` (line 2001); pass it from Enter (line 2479) and from the finally (line 2749).
- Create: `tests/FilePreview-CommitBackup.Tests.ps1`

**Interfaces:**
- Consumes: `Save-SettingsBackup -From` (Task 1).
- Produces: `Get-FilePreviewFoundCopy -Session <hashtable or $null>` returns the record's `.Original` path while that file exists and `Test-FilePreviewRecordOurs` is true, else `$null`.
- Produces: `Complete-FilePreview -Session -Merge -BeforeChange <scriptblock>`. Its result gains `BackupReason` (`$null` unless the block threw).

- [ ] **Step 1: Write the failing tests** in `tests/FilePreview-CommitBackup.Tests.ps1`. The BeforeEach sandboxes the data root like `tests/Preview-Recovery-Writers.Tests.ps1` and writes `settings.json` as `$bom` plus a two-profile JSONC text containing `// mine`. `$script:calls = [System.Collections.Generic.List[object]]::new()`, and the block is `{ param($From) $script:calls.Add(@{ From = $From; Bytes = [System.IO.File]::ReadAllBytes($From) }) }`. Previews are built with `Get-StylePreviewJson` from a `probe` style, as in that file.
  - `It 'after a preview, Enter hands over the copy of the file as found, byte for byte, before the record goes'`: Write-FilePreview the preview, then `Complete-FilePreview -Merge { param($b) $preview } -BeforeChange $block`. One call; its `From` equals `(Get-FilePreviewRecordPath -Kind WindowsTerminal -Path $p).Original`; its `Bytes` equal the starting bytes, BOM included. Status `done`.
  - `It 'Enter that leaves the file as found calls nothing'`: no preview written, Merge returns its argument unchanged. Zero calls, and the file is unchanged.
  - `It 'with no preview written, Enter hands over settings.json itself, read before the write'`: no preview written, Merge returns `$preview`. One call, `From` equals `$p`, and `Bytes` equal the starting bytes. Afterwards the file holds `$preview`.
  - `It 'after a preview, Enter on the starting style calls nothing when the file goes back as found'`: write the preview, then Merge returns the session's `OriginalText`. Zero calls. Review Focus 3.
  - `It 'a throw from the block does not stop the commit, and its reason is on the result'`: block `{ throw 'denied' }`, no preview, Merge returns `$preview`. Status `done`, the file holds `$preview`, and `BackupReason` is `denied`.
  - `It 'when the file changed under the session, the copy it found is still the one handed over'`: write the preview, then overwrite the file with `$preview` plus an added profile, then commit with Merge returning `$preview`. One call, from `.Original`, with the starting bytes. Status `merged`.
  - `It 'Get-FilePreviewFoundCopy: the record copy while the record is ours, else nothing'`: `$null` before any write, the `.Original` path after a preview, and `$null` after `Restore-FilePreview -End`.
  - `It 'Show-FilePreviewResult says a backup that failed at the commit'`: the output of `Show-FilePreviewResult -Result @{ Event='commit'; Status='done'; Kind='WindowsTerminal'; By='picker'; Path='/x'; BackupReason='denied' } 6>&1 | Out-String` contains `settings.json.bak could not be written (denied)`.
  - `It 'the picker passes the hook at Enter and in its finally'`: from `(Get-Command Invoke-TerminalStyle).ScriptBlock.Ast`, every `Complete-FilePreview` call whose `-Session` is `$settingsSession` has a `BeforeChange` parameter, and there are two such calls.

- [ ] **Step 2: Run them and watch them fail**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/FilePreview-CommitBackup.Tests.ps1 2>&1 | tail -3`
Expected: `exit=1`, because `-BeforeChange` and `Get-FilePreviewFoundCopy` do not exist.

- [ ] **Step 3: Implement**
  - **Complete-FilePreview:** compute the source once after reading `$now`. That is `Get-FilePreviewFoundCopy` with `$Session.OriginalText` as its text when the copy exists, else `$Session.Path` with `$now`. In both arms, once the text the file will hold is known, and before `Write-SettingsAtomic` and `Remove-FilePreviewRecord`, call `& $BeforeChange $fromPath` if that text `-cne` the source text. The call goes inside its own try/catch that stores `$_.Exception.GetBaseException().Message` in `$out.BackupReason`.
  - **Show-FilePreviewResult:** after the switch, for `Event -eq 'commit'` with a `BackupReason`, print `Get-BackupFailureNote -Reason <reason> -InFrame` in Yellow.
  - **The picker:** `$backupFoundFile = { param($From) Save-SettingsBackup -Path $settingsPath -ResolvedTarget $resolvedForBackup -Quiet -From $From }`. In the finally, keep the commit's result and print the same note when its `BackupReason` is set. Update the comment block at lines 1985-1998, which still describes the roll on open; Task 4 removes that roll.

- [ ] **Step 4: Run them and watch them pass**

Run: the Step 2 command, then `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/FilePreviewSession.Tests.ps1 tests/Preview-Wiring.Tests.ps1 tests/Backup-BeforeValidation.Tests.ps1 2>&1 | tail -3`
Expected: `exit=0` for both.

- [ ] **Step 5: Commit**

```bash
git add lib/previewsession.ps1 tstyles.ps1 tests/FilePreview-CommitBackup.Tests.ps1
git commit -m "Roll settings.json.bak at the picker's Enter, from the file it found"
```

### Task 3: A failed undo points at the session's own copy, quoted for any apostrophe

**Files:**
- Modify: `lib/wtsettings.ps1`: in `Show-SettingsRestoreFailure` (line 930), replace `-BackupTaken` with `-FoundCopy`, quote with `EscapeSingleQuotedStringContent`, and update the docstring.
- Modify: `tstyles.ps1` (lines 2423 and 2734), `lib/tune.ps1` (1559, 1669, 1743) and `lib/creator.ps1` (517, 597): pass `-FoundCopy (Get-FilePreviewFoundCopy -Session <session>)`. The session is `$settingsSession` in the picker and the tuner, and `$session` in the creator.
- Modify: `tests/Show-SettingsRestoreFailure.Tests.ps1`

**Interfaces:**
- Consumes: `Get-FilePreviewFoundCopy` (Task 2).
- Produces: `Show-SettingsRestoreFailure -Reason -SettingsPath -By [-FoundCopy <string>] [-Unchecked]`.

- [ ] **Step 1: Write the failing tests**
  - Replace the first It: `It 'names the reason, and the Copy-Item that puts the session copy back'`. Use `-FoundCopy "C:\it's\data\.preview-records\wt-1.original"` and the same `$path`. The output contains `Copy-Item -LiteralPath 'C:\it''s\data\.preview-records\wt-1.original' -Destination 'C:\it''s\settings.json' -Force`, `kept a copy of the file as it found it` and `puts it back too`, and does not contain `settings.json.bak` or `Reverted`.
  - Replace the second: `It 'says there is no copy when the session kept none'`, with no `-FoundCopy`. The output contains `kept no copy of the file as it found it`, and does not contain `Copy-Item`.
  - Keep the third (`-Unchecked`), passing `-FoundCopy '/d/wt-1.original'` instead of `-BackupTaken`.
  - Add `It 'the printed line pastes for a path holding <Name>' -ForEach` four cases built as `@{ Name = 'U+2018'; Q = [string][char]0x2018 }` through U+201B. Set `$settings = "C:\Users\O$($Q)Brien\settings.json"` and `$copy = "C:\Users\O$($Q)Brien\d\wt-1.original"`. Take the output line that starts with `Copy-Item` after trimming, parse it with `[System.Management.Automation.Language.Parser]::ParseInput`, and require no parse errors. Exactly one CommandAst, named `Copy-Item`. The `StringConstantExpressionAst` arguments after `-LiteralPath` and `-Destination` have `.Value` exactly `$copy` and `$settings`. Review Focus 4.
  - Add to the shape Describe: `It 'every caller passes -FoundCopy, and none passes -BackupTaken'`. Walk the ASTs of `Invoke-TerminalStyle`, `Invoke-TerminalStyleTune` and `Invoke-TerminalStyleCreate`; every `Show-SettingsRestoreFailure` CommandAst has a `FoundCopy` CommandParameterAst and no `BackupTaken`, and the total is 7.

- [ ] **Step 2: Run them and watch them fail**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Show-SettingsRestoreFailure.Tests.ps1 2>&1 | tail -3`
Expected: `exit=1`, because `-FoundCopy` is not a parameter and the callers still pass `-BackupTaken`.

- [ ] **Step 3: Implement** the parameter, the lines from the spec's "Messages" section, and the quote `"'" + [System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($s) + "'"`. The docstring says the curly quotes are doubled too, as `install.ps1:182-183` does. Then switch the 7 call sites.

- [ ] **Step 4: Run them and watch them pass**

Run: the Step 2 command.
Expected: `exit=0`.

- [ ] **Step 5: Commit**

```bash
git add lib/wtsettings.ps1 tstyles.ps1 lib/tune.ps1 lib/creator.ps1 tests/Show-SettingsRestoreFailure.Tests.ps1
git commit -m "Point a failed undo at the session's own copy, quoted for curly apostrophes"
```

### Task 4: Opening the picker, the tuner or the creator takes the first copy, not .bak

**Files:**
- Modify: `tstyles.ps1`. In the block at lines 1985-2004, `$backupNote` becomes `$keptCopyNote`, from `Get-WTSettingsKeptCopyNote -Result (Save-WTSettingsKeptCopy -Path $settingsPath) -By picker`; keep `$resolvedForBackup` for Task 2's `$backupFoundFile`. Rename the variable at line 2149, where it is counted, and at line 2219, where it is painted.
- Modify: `lib/tune.ps1`. In the block at lines 1414-1430, drop `$resolvedForBackup` and use the kept copy with `-By tuner`. The paint at line 1398 uses `$ui.Warn` for a note starting with `!`, else `$ui.Dim`.
- Modify: `lib/creator.ps1`. In the block at lines 403-408, drop `$resolved` and use the kept copy with `-By creator`. The paint at line 452 keeps the yellow `! ` style for a failed note and paints a taken one dim, without `!`.
- Modify: `tests/Picker-BrokenStyle.Tests.ps1` (line 368: `'$backupNote'` becomes `'$keptCopyNote'`), and `tests/Backup-BeforeValidation.Tests.ps1`, where the `-Quiet` lint's `$allowed` becomes `@('Invoke-TerminalStyle')`, with its comment saying why.
- Modify: `tests/Contributing-MatchesCI.Tests.ps1`: only the comment in "does not claim the picker skips the rolling backup" (the picker rolls it at Enter now). Its assertions stand.
- Create: `tests/Preview-KeptCopy-Wiring.Tests.ps1`

**Interfaces:**
- Consumes: `Save-WTSettingsKeptCopy` and `Get-WTSettingsKeptCopyNote` (Task 1), and `$backupFoundFile` (Task 2).

- [ ] **Step 1: Write the failing tests** in `tests/Preview-KeptCopy-Wiring.Tests.ps1`. These are AST shape pins: the three key loops need a console no test can give them (see tests/Preview-Wiring.Tests.ps1's header).
  - `It '<_> takes the first copy once, as it opens' -ForEach @('Invoke-TerminalStyle','Invoke-TerminalStyleTune','Invoke-TerminalStyleCreate')`: exactly one `Save-WTSettingsKeptCopy` CommandAst, inside the argument of a `Get-WTSettingsKeptCopyNote` call whose result is assigned to `$keptCopyNote`.
  - `It 'the tuner and the creator roll no .bak of their own'`: zero `Save-SettingsBackup` CommandAsts in `Invoke-TerminalStyleTune` and `Invoke-TerminalStyleCreate`.
  - `It 'every .bak the picker rolls is from the file it found'`: every `Save-SettingsBackup` CommandAst in `Invoke-TerminalStyle` has a `From` parameter.
  - `It '<_> paints the note it took' -ForEach` the three functions: `$keptCopyNote` is read somewhere other than its assignment, and `$backupNote` appears nowhere.

- [ ] **Step 2: Run them and watch them fail**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Preview-KeptCopy-Wiring.Tests.ps1 2>&1 | tail -3`
Expected: `exit=1`, because no function takes the first copy yet and the tuner and creator still call `Save-SettingsBackup`.

- [ ] **Step 3: Implement** the three blocks, the paints, the comments (which still describe the roll on open as crash recovery), and the test edits named under Files.

- [ ] **Step 4: Run them and watch them pass**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Preview-KeptCopy-Wiring.Tests.ps1 tests/Picker-BrokenStyle.Tests.ps1 tests/Backup-BeforeValidation.Tests.ps1 tests/Contributing-MatchesCI.Tests.ps1 tests/Get-PickerCapabilityNote.Tests.ps1 tests/Invoke-TerminalStyleTune.Tests.ps1 tests/Creator-Preview.Tests.ps1 tests/Splat-Variables-Defined.Tests.ps1 2>&1 | tail -3`
Expected: `exit=0`.

- [ ] **Step 5: Commit**

```bash
git add tstyles.ps1 lib/tune.ps1 lib/creator.ps1 tests/Preview-KeptCopy-Wiring.Tests.ps1 tests/Picker-BrokenStyle.Tests.ps1 tests/Backup-BeforeValidation.Tests.ps1 tests/Contributing-MatchesCI.Tests.ps1
git commit -m "Take the first copy as the picker, tuner and creator open, instead of rolling .bak"
```

### Task 5: The docs, the uninstall line and the CHANGELOG say what the code does

**Files:**
- Modify: `docs/wiki/Scripting-and-Recovery.md` (lines 26-29, 37-85), `docs/wiki/Known-Limitations.md` (41-43), `docs/wiki/FAQ-and-Troubleshooting.md` (74-78), `docs/wiki/Updating-and-Uninstalling.md` (146-150), `lib/update.ps1` (2422-2423), `CHANGELOG.md` (`[Unreleased]`).
- Test: `tests/WTSettings-KeptCopy-Docs.Tests.ps1` (create)

- [ ] **Step 1: Write the failing tests** in `tests/WTSettings-KeptCopy-Docs.Tests.ps1`. Read each page with `[System.IO.File]::ReadAllText(..., UTF8)`. The Recovering section is extracted as in `tests/Contributing-MatchesCI.Tests.ps1` (`(?ms)^### Recovering.*?(?=^#{2,3} |\z)`).
  - `It 'the recovery section names the first copy and says tstyles never changes or deletes it'`: it contains `settings.json.bak-<timestamp>` and `never changes or deletes`.
  - `It 'the recovery section lists delete and the font picker's Enter among the commands that roll .bak'`: it contains `tstyles delete` and `Enter in its picker`.
  - `It 'the recovery section no longer has opening the picker roll .bak'`: it does not match `(?i)opening the picker[^.]{0,40}(roll|back(s)? up)` or `backs up before its\s+first preview`.
  - `It 'Known Limitations says comments are dropped, and does not call it cosmetic'`: it does not contain `cosmetic`, and does contain `comment is removed`.
  - `It 'every PowerShell block in the recovery section parses'`: `Parser::ParseInput` on each fenced `powershell` block gives zero errors.
  - `It 'the uninstall line names the copy tstyles kept'`: `lib/update.ps1` contains `the first copy tstyles kept` and no longer contains `settings.json.bak-* backup`.

- [ ] **Step 2: Run them and watch them fail**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/WTSettings-KeptCopy-Docs.Tests.ps1 2>&1 | tail -3`
Expected: `exit=1`.

- [ ] **Step 3: Write the docs**
  - **Recovering section:** two copies. The first copy: when it is taken (before the first change, or as the picker, tuner or creator opens), that tstyles never changes or deletes it, that an existing `settings.json.bak-*` (apply.ps1's) means none is taken, and that for a user of an older version it may already hold earlier styles. Its restore snippet picks the oldest `settings.json.bak-*` by name.
  - **The rolling `.bak`:** l10-8's list, with "opening the picker" replaced by Enter in the picker, plus the sentence that opening any of the three, and Esc in them, leave it as it is.
  - **The failed undo:** prints the `Copy-Item` that puts back the copy the session keeps in the data root.
  - **"reset is not a substitute":** both copies are the route back.
  - **The apply.ps1 paragraph:** mentions the first copy.
  - **Known Limitations:** l10-4's text, ending with the first copy.
  - **FAQ:** both copies.
  - **Updating-and-Uninstalling and the `lib/update.ps1` line:** `restore the first copy tstyles kept beside it, settings.json.bak-<timestamp>`.
  - **CHANGELOG `[Unreleased]` → `### Fixed`:** three entries in the surrounding style, each naming the mechanism and what the user sees: the first copy (s04-1, with l10-4); `.bak` no longer spent by opening the picker, tuner or creator, and Enter rolling it from the file found (s04-2, with l10-8); the failed-undo line (s04-11).

- [ ] **Step 4: Run them and watch them pass**

Run: the Step 2 command, then `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" tests/Contributing-MatchesCI.Tests.ps1 tests/Wiki-Links.Tests.ps1 tests/README-ApplyLocator.Tests.ps1 tests/Uninstall-ReversesShellInit.Tests.ps1 2>&1 | tail -3`
Expected: `exit=0` for both.

- [ ] **Step 5: Run the whole suite**

Run: `/Users/cremerius/TerminalStyles/.claude/tools/run-pester.sh "$PWD" 2>&1 | tail -3`
Expected: `exit=0`.

- [ ] **Step 6: Commit**

```bash
git add docs/wiki lib/update.ps1 CHANGELOG.md tests/WTSettings-KeptCopy-Docs.Tests.ps1
git commit -m "Docs: the first copy of settings.json, every command that rolls .bak, comments lost"
```
