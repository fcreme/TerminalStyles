# $PROFILE Loader and Uninstall/Update Messages Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The `$PROFILE` loader line can't be broken by its own path. It stays where it is when rewritten. `tstyles update` ends on true lines without a red error. `tstyles uninstall` lists only the `$PROFILE` files it will change, and names everything it leaves behind with how to remove it: a hand-added import, a second copy installed another way, and the Terminal.app profiles `-NewWindow` imported.

**Architecture:** Loader lines are built by one helper per file (`Get-LoaderImportLine`, in `install.ps1` and in `lib/update.ps1`), kept identical by a behavioural parity test. Both `$PROFILE` writers swap the block in place with the same rule `Register-ShellLoader` uses. Uninstall reads each `$PROFILE` through one new reader (`Get-ProfileLoaderState`), which `register` also uses. It finds other copies through one search (`Get-OtherModuleCopy`), and words every remover through one helper (`Get-ModuleCopyRemover`). Docs: `lib/help.ps1` (uninstall topic), `docs/wiki/*.md`, `CHANGELOG.md`.

**Tech Stack:** PowerShell (Windows PowerShell 5.1 and pwsh 7), Pester 5.

**Spec:** `docs/superpowers/specs/2026-12-13-profile-loader-design.md` (approved 2026-12-13). Read it before your task. Its quoted copy is binding.

## Global Constraints

- **Syntax and encoding.** Windows PowerShell 5.1 syntax: no `??`, no ternary, no `?.`. Every `.ps1` file stays ASCII. Build a non-ASCII test value with `[char]0x2019`.
- **Test traps.** `-Skip:` is decided at discovery. `-match` ignores case and matches substrings. Member access on an empty array yields one `$null`, so project with `ForEach-Object`. `@(if ...)` wraps the whole `if`.
- **Sandboxing (CLAUDE.md).** Tests never touch the real `$PROFILE`, rc files, data root or module path.
  - Register tests use `-Targets`. Uninstall tests use `-ProfileTarget`, `-HomeDir`, a `$TestDrive` data root (set both `$script:TStylesDataRoot` and `Mock Get-TStylesDataRoot`) and a `$TestDrive` `$env:PSModulePath`, all put back in `AfterEach`.
  - `Confirm-Action` is mocked: `{ $false }` for screen tests, `{ $true }` only with every remover mocked.
  - Installer tests dot-source `install.ps1` with `$TStylesInstallNoRun = $true` and write only under `$TestDrive`.
  - No test reaches the network: mock `Invoke-WebRequest` and `Invoke-RestMethod`.
- **Messages are claims.** Every new screen line is printed exactly when what it says is true. Copy quoted in the spec or here is verbatim, and `<x>` marks a filled-in value. Colours follow the surrounding code: Yellow for what will happen or is left, Red for refusals and failures, Gray for notes.
- **Each new test fails first.** It must fail on the base commit `0a2861f` before its fix (code identical to main 8cb21dc). Step 2 of each task confirms that.
- **CHANGELOG.** One entry per task under `## [Unreleased]` / `### Fixed`, at the top of that list, in task order: Task 1's directly under `### Fixed`, each later one after the previous. Name the mechanism and what the user sees, in the surrounding prose style.
- **Commits.** Messages are plain sentences, with no prefixes and no trailers.
- **Running tests.** One file: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/<File>.Tests.ps1` from the worktree root. The full suite: `~/TerminalStyles/.claude/tools/run-pester.sh .`. Passing means `Tests Passed: N, Failed: 0` and `exit=0`.

## Review Focus

1. **A `$` in the install path lands literally after an in-place swap.** `[regex]::Replace` reads its third argument as a replacement string, where `$_`, `$&` and `$1` expand. Pinned in Task 2: "keeps a path with $_ in it literally".
2. **Bytes around the block are untouched.** That covers a CRLF file, a last line with no line break, and the line right after END. Pinned in Task 2's sync fixtures.
3. **Existing Windows profiles see no change.** The `$env:LOCALAPPDATA` form stays byte for byte. Pinned in Task 1: "keeps the Windows bootstrap form unchanged".
4. **A hand import in `profile.ps1` is named even when `$PROFILE` does not exist.** Pinned in Task 5: "names a hand import in profile.ps1 when no $PROFILE exists".
5. **`-DeleteData` with a Gallery install and a bootstrap copy names the copy in the red DELETE line, and not as "left alone".** Pinned in Task 4: "names the bootstrap copy in the DELETE line under -DeleteData".

---

### Task 1: Single-quote every literal loader path (#90)

**Files:**
- Modify: `install.ps1` (add `Get-LoaderImportLine` above ~194; use it at ~199-203)
- Modify: `lib/update.ps1` (add `Get-LoaderImportLine`; use it in `Invoke-TerminalStylesRegister`'s last arm ~683)
- Modify: `terminals.ps1` (`Sync-ShellRuntime`'s shim import ~772)
- Modify: `CHANGELOG.md`
- Test: `tests/Invoke-TerminalStylesRegister.Tests.ps1` (replace the source-text Describe 'register and install.ps1 agree on what a loader line looks like', ~1060-1085); `tests/Shell-Runtime-Escaping.Tests.ps1` (next to 'doubles the apostrophe rather than dropping it', ~660)

**Interfaces:**
- Produces: `Get-LoaderImportLine -Path <string>` returns `string` `Import-Module '<escaped>' -DisableNameChecking`. Here `<escaped>` is `[System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($Path)`. The function exists with the same name, signature and output in both `install.ps1` and `lib/update.ps1`. In `install.ps1` it must be defined above its first use, because a script runs top to bottom. Task 4 uses the module's copy to word the bootstrap remover.

- [ ] **Step 1: Write the failing tests**

Replace the source-text Describe with 'register and install.ps1 build the same loader line'. Its `BeforeAll` dot-sources `install.ps1` with `$TStylesInstallNoRun = $true`. The module's copy is called as `& (Get-Module TerminalStyles) { Get-LoaderImportLine -Path $args[0] } $p`. A file-local helper `Get-ImportArgument([string]$Line)` parses `$Line` with `[System.Management.Automation.Language.Parser]::ParseInput`. It asserts no parse errors and returns the `CommandAst`'s second element.

```powershell
It 'both writers produce the same line for an awkward path' {
    $p = '/Users/x/' + [char]0x24 + '_ `a ' + "'" + 'b"' + [char]0x2019 + 'c/TerminalStyles.psd1'
    $mine = & (Get-Module TerminalStyles) { Get-LoaderImportLine -Path $args[0] } $p
    Get-LoaderImportLine -Path $p | Should -BeExactly $mine
}
It 'the path argument reads back as the original path, never expanded' {
    $p = '/Users/x/' + [char]0x24 + 'HOME `t ' + "'" + 'q' + [char]0x2019 + '/TerminalStyles.psd1'
    $arg = Get-ImportArgument (Get-LoaderImportLine -Path $p)
    $arg | Should -BeOfType [System.Management.Automation.Language.StringConstantExpressionAst]
    $arg.StringConstantType | Should -Be 'SingleQuoted'
    $arg.Value | Should -BeExactly $p
}
It 'keeps the Windows bootstrap form unchanged' {
    $win = 'Import-Module "$env:LOCALAPPDATA\TerminalStyles\TerminalStyles.psd1" -DisableNameChecking'
    # Read from each file's own assignment: no helper builds this form.
    ([System.IO.File]::ReadAllText((Join-Path $script:repoRoot 'install.ps1')))    | Should -BeLike "*'$win'*"
    ([System.IO.File]::ReadAllText((Join-Path $script:repoRoot 'lib/update.ps1'))) | Should -BeLike "*'$win'*"
}
```

Add to the 'register writes a loader the install can actually resolve' Describe (~136), using its existing mocks:

```powershell
It 'writes a single-quoted path a $ in it cannot break' {
    # Mock Get-ModuleImportTarget { [pscustomobject]@{ Kind = 'Path'; Value = <TestDrive path containing $x> } }
    # and an install kind other than Bootstrap, as the neighbouring tests do.
    # Assert the written $PROFILE's import line: Get-ImportArgument(<line>).Value -ceq <that path>.
}
```

In `tests/Shell-Runtime-Escaping.Tests.ps1`, set up the same way as 'produces a parseable shim when the module path contains an apostrophe':

```powershell
It 'escapes a curly apostrophe in the shim the way $PROFILE does' {
    $awkward = Join-Path $TestDrive ('o' + [char]0x2019 + 'brien')
    # ... same setup ...
    Sync-ShellRuntime | Out-Null
    $line = @(([System.IO.File]::ReadAllText((Get-ShellCliPath), [System.Text.UTF8Encoding]::new($false))) -split "`r?`n" |
              Where-Object { $_ -like 'Import-Module *' })[0]
    # Parse $line (ParseInput): no errors; argument Value -ceq (Join-Path $awkward 'TerminalStyles.psd1').
}
```

- [ ] **Step 2: Run them and see them fail**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Invoke-TerminalStylesRegister.Tests.ps1 tests/Shell-Runtime-Escaping.Tests.ps1`
Expected: the new tests FAIL. `Get-LoaderImportLine` is not defined. The written line is double-quoted, so its argument is not a `StringConstantExpressionAst`. The shim's U+2019 is not doubled, so the parse fails or the value differs.

- [ ] **Step 3: Implement**

Add `Get-LoaderImportLine` to both files and use it:
- in `install.ps1`, in the non-Windows arm of `$loaderImport`;
- in `lib/update.ps1`, in the last arm of `$loaderImport`, which also covers a Windows copy imported by path;
- in `terminals.ps1`, in the shim's `Path` arm, replacing `.Replace("'", "''")`. That one keeps its own line, because its form has no BEGIN/END, but it uses the same escaping call.

Check that each place printing the loader line still prints the variable it writes. Those places are register's confirmation, "To verify in this session:", the installer's "add this line yourself", and `Write-NoEngineNotice`. Update the comment above `lib/update.ps1`'s forms so it names the parity test. Add the CHANGELOG entry.

- [ ] **Step 4: Run them and see them pass**

Run the Step 2 command, then the full suite. Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add install.ps1 lib/update.ps1 terminals.ps1 CHANGELOG.md tests/Invoke-TerminalStylesRegister.Tests.ps1 tests/Shell-Runtime-Escaping.Tests.ps1
git commit -m "The loader line single-quotes its path, so a dollar sign, backtick or quote in it is never read as code"
```

---

### Task 2: Replace the $PROFILE block where it is; the installer refuses a half-written one (#51)

**Files:**
- Modify: `install.ps1` (`Register-LoaderInProfile` ~777-869; its call site and footer ~1436-1462)
- Modify: `lib/update.ps1` (`Invoke-TerminalStylesRegister`'s write loop ~880-910)
- Modify: `CHANGELOG.md`
- Test: `tests/Install-Hardening.Tests.ps1` (new Describe 'Register-LoaderInProfile refuses a half-written block'); new file `tests/Profile-LoaderPlacement.Tests.ps1`

**Interfaces:**
- Consumes: Task 1's `Get-LoaderImportLine`.
- Produces:
  - `Register-LoaderInProfile` returns `'written'` or `'malformed'`, and still throws on a read or write failure. Its caller collects `$refusedProfiles` apart from `$failedProfiles`.
  - Both writers place the block by one rule. A complete block is replaced at the first one's position, and any later complete block is removed. The new text goes in literally, and every byte outside the old block(s) is kept, including the line break after END. With no complete block, the text is appended exactly as today.

- [ ] **Step 1: Write the failing tests**

`tests/Profile-LoaderPlacement.Tests.ps1` holds one Describe, 'both $PROFILE writers place the block the same way', run with `-ForEach` over fixtures. Each fixture is a name plus the file text, built with `[char]`/`"`r`n"`:
- `middle`: `# mine1`, BEGIN, an old import, END, `Set-PSReadLineOption -Colors @{}`, `# mine2` (LF)
- `crlf`: the same with CRLF
- `last-no-newline`: `# mine`, BEGIN, old import, END, with no final line break
- `two-blocks`: two complete blocks with a user line between them
- `none`: `# mine` only

For each fixture, a `$TestDrive` `$PROFILE` is written with the fixture bytes. Then `Invoke-TerminalStylesRegister -Force -Yes -Targets @(<target>)` runs inside `InModuleScope`, with `Get-ModuleImportTarget` mocked to `Kind = 'Path'`, a `Value` containing `$_`, and a non-Bootstrap install kind. The block it wrote is read back with the tempered pattern. A second copy of the fixture is written, and the dot-sourced installer's `Register-LoaderInProfile` runs on it with that block text as `-LoaderBody`.

```powershell
It '<Name>: install.ps1 and register write the same bytes' {
    [System.IO.File]::ReadAllBytes($script:viaInstaller) | Should -Be ([System.IO.File]::ReadAllBytes($script:viaRegister))
}
It '<Name>: every byte outside the old block is kept' -Skip:($Name -eq 'none') {
    # Fixture text with each old complete block cut out == written text with the new block cut out,
    # except two-blocks: the second block is gone, and the user line between them stays.
}
It 'keeps a path with $_ in it literally' {
    # From the middle fixture: the written block contains the mocked path verbatim (-cmatch [regex]::Escape(path)),
    # and the whole file appears nowhere inside the block.
}
It 'leaves the lines after the block after it' {
    # middle: the index of 'Set-PSReadLineOption' is greater than the index of the END marker.
}
```

In `tests/Install-Hardening.Tests.ps1`, Describe 'Register-LoaderInProfile refuses a half-written block':

```powershell
It 'returns malformed and writes nothing for a BEGIN with no END' {
    # The profile is "# mine`r`n# ===== TerminalStyles BEGIN =====`r`nImport-Module 'X' -DisableNameChecking`r`n".
    $r = Register-LoaderInProfile -ProfilePath $p ... 6>&1 | Where-Object { $_ -is [string] }
    $r | Should -Be 'malformed'
    [System.IO.File]::ReadAllBytes($p) | Should -Be $before
    @(Get-ChildItem -LiteralPath (Split-Path $p) -Filter '*.bak-*').Count | Should -Be 0
}
It 'returns written for an ordinary profile' { <# "# mine" -> 'written', block present #> }
```

The footer wording is pinned on what the installer actually prints, so a second `It` in the same Describe drives the per-profile loop. Move it into a function if that's needed to call it (`Register-InstallProfiles` or similar, the builder's name). Give it one refused and one failed target, and assert:
- the refused file's red lines are the spec's three lines, verbatim;
- `Fix the permissions` appears once, and only after the failed file's name;
- "will NOT auto-load in:" lists both files.

- [ ] **Step 2: Run them and see them fail**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Profile-LoaderPlacement.Tests.ps1 tests/Install-Hardening.Tests.ps1`
Expected: these FAIL. `middle`/`crlf` move the block to the end, `two-blocks` keeps only one block at the end, the installer writes a second block around the orphan BEGIN, and `Register-LoaderInProfile` returns nothing.

- [ ] **Step 3: Implement**

In both writers, swap the strip-and-append for the in-place rule. Escape `$` as `$$` in the replacement, or use a match evaluator, and put back the line break the pattern consumed after END. In `Register-LoaderInProfile`, return `'malformed'` before any backup or write when `(-not <has complete block>) -and (content contains BEGIN)`. That is register's rule at `lib/update.ps1` ~779. At the call site:
- print the spec's three red lines for a refused file;
- collect it in `$refusedProfiles`;
- list it under "will NOT auto-load in:";
- print `Fix the permissions and re-run the installer, or add this line yourself:` only when `$failedProfiles` is not empty;
- for refused files, print `Complete or delete the half-written block by hand, then re-run the installer.`

Update the comments that say the installer appends. Add the CHANGELOG entry.

- [ ] **Step 4: Run them and see them pass**

Run the Step 2 command, then the full suite. Expected: all pass, including the existing backup and encoding Describes in `tests/Install-Hardening.Tests.ps1` and `tests/Invoke-TerminalStylesRegister.Tests.ps1`.

- [ ] **Step 5: Commit**

```bash
git add install.ps1 lib/update.ps1 CHANGELOG.md tests/Profile-LoaderPlacement.Tests.ps1 tests/Install-Hardening.Tests.ps1
git commit -m "Updating the loader replaces it where it is, and the installer refuses a half-written block"
```

---

### Task 3: Update's closing lines, and its last step after a reinstall (#73)

**Files:**
- Modify: `lib/update.ps1` (`Invoke-TerminalStylesUpdate` ~397-570)
- Modify: `CHANGELOG.md`
- Test: `tests/Update-SaysWhatChanged.Tests.ps1` (Describe 'tstyles update from zsh or bash names no PowerShell command', ~289-388)

**Interfaces:**
- Produces: in pwsh, the bootstrap arm's closing line is one of the spec's two lines. Which one depends on whether `Get-Module -Name TerminalStyles` reports a `ModuleBase` equal to the data root after the installer returns. The comparison is OrdinalIgnoreCase on Windows and Ordinal elsewhere, with trailing separators trimmed. The `finally` restores TLS through a reference taken at the top of the function.

- [ ] **Step 1: Write the failing tests**

Replace 'a bootstrap update in a pwsh session still names . $PROFILE' (~376) with:

```powershell
It 'a bootstrap update in a pwsh session says this tab already uses it' {
    $global:TStylesNoAutoLoad = $false
    Mock Get-TerminalStylesInstallKind { 'Bootstrap' }
    Mock Get-TStylesDataRoot { $TestDrive }
    Mock Get-Module -ParameterFilter { $Name -eq 'TerminalStyles' } { [pscustomobject]@{ ModuleBase = $TestDrive } }
    $out = Invoke-TerminalStylesUpdate -Force 6>&1 | Out-String
    $out | Should -Match ([regex]::Escape('Update complete. This tab is already using it; tabs'))
    $out | Should -Match 'keep the old version until you close them'
    $out | Should -Not -Match '\$PROFILE'
}
It 'a bootstrap update whose reinstall did not load says to open a new tab' {
    # The same, but Get-Module returns a ModuleBase elsewhere (or nothing).
    # Assert the exact line 'Update complete. Open a new pwsh tab to use it.'; no '$PROFILE'; no 'already using'.
}
It 'restores TLS through the function it held, even after the reinstall replaced it' {
    $global:TStylesNoAutoLoad = $false
    Mock Get-TerminalStylesInstallKind { 'Bootstrap' }
    $script:savedRestore = ${function:Restore-SecurityProtocol}
    try {
        # The fake installer swaps the name out, as a forced re-import does: a call
        # BY NAME afterwards reaches this, while a reference taken before still runs the original.
        Mock Invoke-Expression { Set-Item function:script:Restore-SecurityProtocol { throw 'called by name after the reinstall' } }
        $out = Invoke-TerminalStylesUpdate -Force 2>&1 6>&1
        @($out | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }).Count | Should -Be 0
        ($out | Out-String) | Should -Not -Match 'called by name'
    } finally { Set-Item function:script:Restore-SecurityProtocol $script:savedRestore }
}
```

If `Set-Item function:script:` inside a mock body does not reach the module's scope on some engine, the builder may simulate a lost name differently. The test must still fail against main's call by name.

- [ ] **Step 2: Run them and see them fail**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Update-SaysWhatChanged.Tests.ps1`
Expected: the two closing-line tests FAIL, because main prints `. $PROFILE`. The TLS test FAILS, with an error record or 'called by name'.

- [ ] **Step 3: Implement**

At the top of `Invoke-TerminalStylesUpdate`, take `$restoreTlsFn = ${function:Restore-SecurityProtocol}`. In the `finally`, call `& $restoreTlsFn -Previous $restoreTls`, with a comment saying why: a forced re-import makes the old module's private names unresolvable. In the bootstrap arm's non-zsh branch, print the spec's line, chosen as in Interfaces, and drop the `. $PROFILE` lines. Keep the zsh/bash branch and the Gallery arm as they are. Add the CHANGELOG entry.

- [ ] **Step 4: Run them and see them pass**

Run the Step 2 command, then the full suite. Expected: all pass. The '5.1' Describe (~230) still sees TLS restored.

- [ ] **Step 5: Commit**

```bash
git add lib/update.ps1 CHANGELOG.md tests/Update-SaysWhatChanged.Tests.ps1
git commit -m "A bootstrap update says this tab already uses it, and no longer fails calling a function the reinstall replaced"
```

---

### Task 4: Uninstall names a second copy and the Terminal.app imports (#71)

**Files:**
- Modify: `lib/update.ps1` (new `Get-OtherModuleCopy` and `Get-ModuleCopyRemover` next to `Get-InstalledModuleCopy` ~1319; `Invoke-TerminalStylesUninstall` consent ~1440-1530, the `$installLeft` advice ~1855-1870, sign-off ~1880-1960)
- Modify: `lib/help.ps1` (uninstall topic ~466-491), `docs/wiki/Known-Limitations.md` (~51-55), `docs/wiki/FAQ-and-Troubleshooting.md` (~86-90), `docs/wiki/Updating-and-Uninstalling.md` (~60-90)
- Modify: `CHANGELOG.md`
- Test: `tests/Uninstall-SaysWhatIsLeft.Tests.ps1` (new Context 'a second copy, and Terminal.app imports' inside Describe 'tstyles uninstall', reusing that file's BeforeEach sandbox)

**Interfaces:**
- Consumes: Task 1's `Get-LoaderImportLine` escaping, for the bootstrap remover.
- Produces:
  - `Get-ModuleCopyRemover -Path <string> [-GalleryRemove <string>]` returns `string`. The rules, in order:
    1. a `.package-manager` marker in the folder gives `Get-PackageManagerCommand -Kind <Scoop|Homebrew> -Action Uninstall`;
    2. a folder under `Get-OtherEngineModuleRoot`'s path gives its `.Remover`;
    3. the data root gives `Import-Module '<escaped manifest>' -Force -DisableNameChecking; tstyles uninstall`;
    4. anything else gives `-GalleryRemove`.
  - `Get-OtherModuleCopy -InstallLeft <string[]>` returns `string[]`. The candidates are `Get-InstalledModuleCopy` plus the data root when `<data root>/TerminalStyles.psd1` exists. It leaves out `$script:TStylesModuleRoot` and anything in `-InstallLeft`, comparing paths OrdinalIgnoreCase on Windows and Ordinal elsewhere, with trailing separators trimmed.
  - Uninstall keeps `$otherCopies` after step 4. Task 5 reads it as "no other copy was found".

- [ ] **Step 1: Write the failing tests**

All of these go in the new Context. Screen tests mock `Confirm-Action { $false }`, and sign-off tests `{ $true }`, with removers mocked as the file's neighbours do. Each one first creates its fixture under `$TestDrive`:
- a bootstrap copy is `<data>/TerminalStyles.psd1` made with `New-ModuleManifest`;
- a Gallery copy is the file's existing `$script:copy` on the sandboxed `$env:PSModulePath`;
- Terminal.app records are `<data>/.appleterminal-owned.json` holding `{"eva":"h1","halo":"h2"}` and `.appleterminal-copies.json` holding `{"eva 2":"h3"}`.

```powershell
It 'a Gallery uninstall names the bootstrap copy it leaves, with the command that reaches it' {
    # kind PSResourceGet; Uninstall-PSResource removes $script:copy; bootstrap manifest present.
    # Sign-off: '...and a second copy of TerminalStyles,' / data path /
    # "To remove it, run: Import-Module '<data>/TerminalStyles.psd1' -Force -DisableNameChecking; tstyles uninstall" (Join-Path, escaped).
    # Not followed by a bare 'TerminalStyles uninstalled.' line.
}
It 'the confirmation names the second copy it will leave alone' {
    # Confirm-Action false: 'Leave alone a second copy of TerminalStyles, installed another way: <data>'.
}
It 'a bootstrap uninstall names a Gallery copy on the module path' {
    # kind Bootstrap (Get-UninstallPlan mocked to Items @() / Source 'manifest'), $script:copy present.
    # Sign-off names $script:copy with 'To remove it, run: Uninstall-PSResource -Name TerminalStyles' (-HasPSResourceGet:$true).
}
It 'a Homebrew uninstall looks for other copies too' {
    # kind Homebrew, $script:TStylesModuleRoot = a $TestDrive folder with a '.package-manager' marker 'homebrew';
    # a Gallery copy on the module path -> named as a second copy; its own folder is not.
}
It 'names the bootstrap copy in the DELETE line under -DeleteData' {
    # kind PSResourceGet, bootstrap manifest present, -DeleteData, Confirm-Action false:
    # the DELETE listing contains 'and the bootstrap install of TerminalStyles in it (a second copy, installed another way)'
    # and 'Leave alone a second copy' does NOT appear.
}
It 'a Scoop copy left after a Gallery uninstall is told to use scoop' {
    # Uninstall-PSResource removes nothing; the copy folder carries a '.package-manager' marker 'scoop'.
    # The sign-off says the Scoop command for it, and not 'Uninstall-PSResource -Name TerminalStyles -- elevated' for that folder.
}
It 'lists the Terminal.app profiles -NewWindow imported, sorted, before and after' {
    # Confirmation: 'Leave in Terminal.app the profiles -NewWindow imported: eva, eva 2, halo' and
    # '(delete them in Terminal > Settings > Profiles if you no longer want them)' and
    # '(their background images may go with this uninstall; they then show none)'.
    # With -DeleteData that last line is '(-DeleteData deletes their background images; they then show none)'.
    # Sign-off (Confirm-Action true, -DeleteData so the records are gone afterwards):
    # '...and the Terminal.app profiles -NewWindow imported, if they are still there:' / '  eva, eva 2, halo'.
}
It 'says nothing about Terminal.app when there is no record' { <# no record files -> no 'Terminal.app profiles' text #> }
```

- [ ] **Step 2: Run them and see them fail**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Uninstall-SaysWhatIsLeft.Tests.ps1`
Expected: the new tests FAIL. None of these lines exist on main, and the Scoop folder is told to run `Uninstall-PSResource`.

- [ ] **Step 3: Implement**

Add the two helpers. In `Invoke-TerminalStylesUninstall`:
- Before the confirmation, read the Terminal.app names: the union of both records' keys, sorted by `[string]::CompareOrdinal`, exact case. Also compute the second copies with `-InstallLeft @()`.
- Print the spec's bullets: the second copy, the `-DeleteData` DELETE-line addition (in place of the second-copy bullet for a bootstrap copy), and Terminal.app.
- After step 4, recompute `$otherCopies` with the real `$installLeft`.
- In the sign-off, print each through `Write-UninstallLeftoverLead` with `To remove it, run: <Get-ModuleCopyRemover>`, and the Terminal.app lines.
- Change the `$installLeft` advice to word each folder through `Get-ModuleCopyRemover`. Keep the existing "elevated, for a copy installed for all users" sentence for folders whose remover is the Gallery one.

Update the help topic's last sentence and the three wiki passages, so none says to run uninstall twice. Their new text says uninstall removes the copy that is loaded and names the other, with the command that removes it, and names the Terminal.app profiles `-NewWindow` imported. Add the CHANGELOG entry.

- [ ] **Step 4: Run them and see them pass**

Run the Step 2 command, `tests/Uninstall-ConsentNamesShellRc.Tests.ps1`, then the full suite. Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add lib/update.ps1 lib/help.ps1 docs/wiki CHANGELOG.md tests/Uninstall-SaysWhatIsLeft.Tests.ps1
git commit -m "Uninstall names a second copy installed another way and the Terminal.app profiles it imported, with how to remove each"
```

---

### Task 5: Uninstall lists only the profiles it will change, and names a hand-added import (#39)

**Files:**
- Modify: `lib/update.ps1`:
  - new `Get-ProfileLoaderState`, next to `Resolve-PowerShellProfileTarget` ~1058;
  - `Resolve-PowerShellProfileTarget` (ask for `$PROFILE.CurrentUserAllHosts`; add `AllHostsPath`);
  - `Get-PowerShellProfileTarget`;
  - register's classification ~733-783;
  - the uninstall confirmation ~1470-1485 and sign-off ~1880-1962.
- Modify: `lib/help.ps1` (uninstall topic: "names every file it is about to change"), `docs/wiki/Updating-and-Uninstalling.md` ("each engine's `$PROFILE`" becomes each `$PROFILE` that carries a block, and hand imports are named)
- Modify: `CHANGELOG.md`
- Test: `tests/Uninstall-ConsentNamesShellRc.Tests.ps1` (~229-280 and a new Context); new Describe 'Get-ProfileLoaderState' in the same file; `tests/Invoke-TerminalStylesRegister.Tests.ps1` (existing tests must stay green)

**Interfaces:**
- Consumes: Task 4's `$otherCopies` and `$installLeft`.
- Produces:
  - `Get-ProfileLoaderState -Path <string>` returns `[pscustomobject]@{ State; HandImports; Text; Encoding; Error }`:
    - `State` is `'block'`, `'malformed'`, `'none'` or `'unreadable'`. A missing file is `'none'`, with empty `Text`.
    - `HandImports` is `@([pscustomobject]@{ Line = <1-based int>; Text = <trimmed line> })`.
    - `Text` and `Encoding` come from `Read-RcFileText`. `Error` holds the read's exception message when the state is `unreadable`.
  - A target from `Resolve-PowerShellProfileTarget` gains `AllHostsPath`: the engine's `$PROFILE.CurrentUserAllHosts`, or `$null` when the engine did not answer.
  - `Get-PowerShellProfileTarget` returns a target for each engine whose `$PROFILE` or all-hosts file exists. `Exists` still describes `$PROFILE`. The sweep and the strip bullet use only targets with `Exists`.

**The hand-import rule (from the spec).** A line counts when it is outside every complete block, is not the line directly after an orphan BEGIN, and is one of these:
- not a comment (its first non-space character is not `#`), and matching `(?i)\b(Import-Module|ipmo)\b` and `(?i)TerminalStyles`;
- matching `(?i)^\s*using\s+module\s+.*TerminalStyles`;
- matching `(?i)^\s*#requires\b.*-modules\b.*TerminalStyles`.

- [ ] **Step 1: Write the failing tests**

Describe 'Get-ProfileLoaderState', inside `InModuleScope`, with `$TestDrive` files:

```powershell
It 'calls a complete block block, and names a hand import after it' {
    # "Import-Module PSReadLine`n<BEGIN>`n<import>`n<END>`nImport-Module TerminalStyles -DisableNameChecking`n"
    $s = Get-ProfileLoaderState -Path $p
    $s.State | Should -Be 'block'
    @($s.HandImports | ForEach-Object { $_.Line }) | Should -Be @(5)
}
It 'does not count our own import line under an orphan BEGIN' {
    # "# mine`n<BEGIN>`nImport-Module '/x/TerminalStyles.psd1' -DisableNameChecking`n# more`n"
    $s = Get-ProfileLoaderState -Path $p
    $s.State | Should -Be 'malformed'
    @($s.HandImports).Count | Should -Be 0
}
It 'recognises using module and #Requires, and skips a commented import' {
    # "# Import-Module TerminalStyles`nusing module TerminalStyles`n#Requires -Modules TerminalStyles`nipmo terminalstyles`n"
    @((Get-ProfileLoaderState -Path $p).HandImports | ForEach-Object { $_.Line }) | Should -Be @(2, 3, 4)
}
It 'answers none for a missing file, and unreadable with the reason for one it cannot read' {
    (Get-ProfileLoaderState -Path (Join-Path $TestDrive 'absent.ps1')).State | Should -Be 'none'
    # Unreadable: Mock Read-RcFileText { throw 'denied' } -> State 'unreadable', Error 'denied'.
}
```

In `tests/Uninstall-ConsentNamesShellRc.Tests.ps1`, new Context 'the $PROFILE listing names only what it will change', with `Confirm-Action { $false }` and `$TestDrive` targets:

```powershell
It 'lists a $PROFILE with a block, and not one without' { <# two targets; only the block one under 'Strip the loader block from:' #> }
It 'says it leaves a half-written block and an unreadable file as they are' {
    # 'Leave as they are:' then '<path> (its BEGIN marker has no END; fix it by hand)' and '<path> (could not be read)'.
}
It 'names a hand-added import, by file and line, before asking' {
    # 'Leave in place a line you added that imports TerminalStyles:' / '<path>, line 5: Import-Module TerminalStyles -DisableNameChecking'
    # and '(not ours to remove; once the module is gone, every new pwsh tab shows a red error until you delete it)'.
}
It 'names a hand import in profile.ps1 when no $PROFILE exists' {
    # The target has Exists $false, a ProfilePath that does not exist, and AllHostsPath = a $TestDrive profile.ps1 holding an import.
    # Expected: the hand-import bullet names profile.ps1, there is no strip bullet, and the sweep does not touch the missing path.
}
```

In `tests/Uninstall-SaysWhatIsLeft.Tests.ps1` (Task 4's Context or a sibling), with `Confirm-Action { $true }` and a Gallery copy removed:

```powershell
It 'a hand import left after the module is gone gets the red-error warning, and no "loader is gone" line' {
    # The target's $PROFILE holds our block, then a hand import on the line after END.
    # The sign-off has '...and a line you added that imports TerminalStyles:' and '  <path>, line <n>: ...',
    # with <n> counted AFTER the strip; 'Delete it by hand: the module is gone, so every new pwsh tab shows a red error until you do.';
    # and NOT 'Open a new pwsh tab to confirm the loader is gone.'
}
It 'with another copy still installed it only says to delete the line if you no longer want it' {
    # Same, plus a bootstrap manifest in the data root (no -DeleteData) -> 'Delete it by hand if you no longer want it.'
}
```

Update 'names the $PROFILE it is about to strip, by path and by engine' and 'never names an engine this platform does not have' (~229-280) so their fixture `$PROFILE` carries a block. Without one, the strip bullet they anchor on is now left out.

- [ ] **Step 2: Run them and see them fail**

Run: `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Uninstall-ConsentNamesShellRc.Tests.ps1 tests/Uninstall-SaysWhatIsLeft.Tests.ps1`
Expected: the new tests FAIL. `Get-ProfileLoaderState` is not defined, every existing `$PROFILE` is listed, and no hand import is named.

- [ ] **Step 3: Implement**

- Add `Get-ProfileLoaderState`, using `Get-ShellLoaderSpanPattern` with Singleline, as `Unregister-ShellLoader` does.
- Rebuild register's per-target block on it. Its outward behaviour stays the same: same messages, same `Stale` check from `Text` and `Encoding`.
- Add `AllHostsPath`: add `; Write-Output ('ALLHOSTS='+$PROFILE.CurrentUserAllHosts)` to the one launch's question (no double quotes), and merge it as `ProfilePath` is merged.
- Widen `Get-PowerShellProfileTarget` as in Interfaces.
- In uninstall, read each target's state before the confirmation, and print the spec's three bullets.
- Pass only `Exists` targets to `Remove-PowerShellProfileLoader`.
- After step 3, re-read hand imports from `ProfilePath` and `AllHostsPath`, then print the spec's sign-off lines through `Write-UninstallLeftoverLead`. Use the red-error sentence only when `$moduleGone` and `$otherCopies` and `$installLeft` are all empty.
- Print "Open a new pwsh tab to confirm the loader is gone." only when no `$PROFILE` problem, unread file or hand import is left.

Update the help topic and wiki sentence. Add the CHANGELOG entry.

- [ ] **Step 4: Run them and see them pass**

Run the Step 2 command, `tests/Invoke-TerminalStylesRegister.Tests.ps1`, then the full suite. Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add lib/update.ps1 lib/help.ps1 docs/wiki CHANGELOG.md tests/Uninstall-ConsentNamesShellRc.Tests.ps1 tests/Uninstall-SaysWhatIsLeft.Tests.ps1
git commit -m "Uninstall lists only the profiles that carry the loader, and names a line you added that imports TerminalStyles"
```
