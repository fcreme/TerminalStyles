# Release Script Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `scripts/publish.ps1` publishes only the commit it names, with notes for that version, using a key that arrived whole. The weekly release check notices a published version with no tag, and `docs/RELEASING.md` describes the release the scripts enforce.

**Architecture:** The publish-time checks become functions in a new `scripts/publish-checks.ps1`, which `publish.ps1` and the tests dot-source, the way `scripts/Get-PublishStagePlan.ps1` already works. `publish.ps1` runs its tree and release checks before it stages anything. `release-drift.yml` keeps its logic inline. A new test runs each step's own `run:` script in a child engine, with `Find-PSResource` and `git` replaced.

**Tech Stack:** PowerShell (Windows PowerShell 5.1 and pwsh 7), Pester 5, git, GitHub Actions YAML, Markdown.

**Spec:** `docs/superpowers/specs/2026-12-09-release-scripts-design.md`

## Global Constraints

- Windows PowerShell 5.1 syntax. Every `.ps1` file stays ASCII: 5.1 reads a BOM-less file as ANSI, and a non-ASCII character in a string literal breaks the parse.
- Native `git` is called as `& git ... 2>$null` and judged by `$LASTEXITCODE`, never by stderr. 5.1 turns stderr into a terminating error under `$ErrorActionPreference = 'Stop'`.
- The key never appears in a message, a file or a log. Tests use made-up keys.
- Tests never publish, never run `publish.ps1` on the real checkout, and never reach the Gallery. `publish.ps1` runs only inside a throwaway git repo under `$TestDrive`. The only other engine a test starts is Task 4's child, which runs a workflow step with `Find-PSResource` and `git` replaced.
- Fixture repos are built as `New-FixtureRepo` in `tests/Get-PublishStagePlan.Tests.ps1` builds them: `git init`, a local `user.email` and `user.name`, and `core.autocrlf false`. They use that file's `Invoke-Git` pattern. A test file that needs git skips its tests when `git` is missing, as that file does.
- Leave the `$allowlist = @( ... )` block in `scripts/publish.ps1` exactly as it is. `tests/README-Install-Size.Tests.ps1` and `tests/Lib-Loading.Tests.ps1` read it from the file with a regex.
- No source-text assertions where behaviour can be tested. `-Skip:` is decided at discovery. `-match` and `-like` ignore case, and in a `-like` pattern `[` starts a character class.
- Every message is a claim. Copy given in this plan is used verbatim; `<x>` marks a value filled in.
- CHANGELOG: one entry per task under `## [Unreleased]` / `### Fixed`, at the top of that list in task order. Task 1's entry goes directly under the heading, and each later task's goes directly after the previous task's. The entry text is given in each task.
- Commit messages are plain, with no trailers.
- Run tests with `~/TerminalStyles/.claude/tools/run-pester.sh . <test files>` from the worktree root (throwaway HOME). Run the full suite with `~/TerminalStyles/.claude/tools/run-pester.sh .`. If `pwsh` is missing on a Mac, the binary is `pwsh-preview`; the runner handles that.

## Review Focus

1. **A refused run must not leave an earlier run's stage** in `out/TerminalStyles`, ready to be zipped for the GitHub release. Pinned by Task 2's test "removes the previous stage even when it refuses".
2. **Version numbers must match exactly.** The dots in a version are not wildcards (`v1x2x3:`), and notes for `1.2.30` are not notes for `1.2.3`. Pinned in Task 3's unit tests.
3. **A key cut short at the prompt**, not only one passed with `-ApiKey`, must be refused. Pinned by Task 1's test "refuses a key from the prompt that was cut short".
4. **A workflow step that fails to run at all** also exits 1, so an exit code alone proves nothing. Every failing case in Task 4 also asserts the exact `::error::` line, and every passing case asserts exit 0 and a specific line.
5. **A clean, correct release must not be refused** over files the package never touches: an edited test, or an untracked note in the repo root. Pinned by Task 2's "ignores changes outside the paths it is given" and its control run "gets past every check on a tree that matches its commit".

---

### Task 1: Read the hidden key whole, and refuse one cut short (#45)

**Files:**
- Create: `scripts/publish-checks.ps1`
- Modify: `scripts/publish.ps1`. Dot-source the new file next to the `Get-PublishStagePlan.ps1` line, and replace the body of section `# --- 4. Resolve the API key` (the `if (-not $ApiKey) { ... }` block).
- Create test: `tests/Publish-Checks.Tests.ps1`
- Modify: `CHANGELOG.md`

**Interfaces:**
- Produces `scripts/publish-checks.ps1`. Dot-sourcing it only defines functions. Its header comment is in the style of `Get-PublishStagePlan.ps1`: what it is for, and that `publish.ps1` and the tests dot-source it.
- `Test-PublishConsole` returns `[bool]`. It is the console expression now inline in `publish.ps1`, moved unchanged with its comment, including the line "Keep the expression identical to Test-InteractiveConsole in tstyles.ps1".
- `Resolve-PublishApiKey [-ApiKey <string>]` returns `[string]`, the key.
  - When `-ApiKey` is empty:
    - If `Test-PublishConsole` is false, it throws the existing message "No console to prompt for the PSGallery API key. Pass -ApiKey explicitly when running non-interactively."
    - Otherwise it calls `Read-Host "PSGallery API key (input hidden)" -AsSecureString`. The existing comment about `Read-Host -AsSecureString` at EOF moves with it.
    - The answer is converted with `[System.Net.NetworkCredential]::new('', $secure).Password`.
    - An empty result throws "No API key provided."
  - Then, whatever the source, a key shorter than 20 characters throws: `That API key is <n> <character|characters> long, far shorter than a PowerShell Gallery API key, so it was probably cut short. Nothing was published.` The word is "character" when n is 1. The message never contains the key.
- In `publish.ps1`, section 4 becomes `$ApiKey = Resolve-PublishApiKey -ApiKey $ApiKey`.

- [ ] **Step 1: Write the failing tests.** In `tests/Publish-Checks.Tests.ps1`:
  - A header comment says what the file covers.
  - `#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }`.
  - `BeforeAll { . (Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts/publish-checks.ps1') }`.
  - `Describe 'Resolve-PublishApiKey'`. Keep each key literal inside its mock body, because a mock body does not see the `It` block's variables.

```powershell
It 'reads a hidden key whole on every system' {
    Mock Test-PublishConsole { $true }
    Mock Read-Host { ConvertTo-SecureString ('oy2' + ('k' * 43)) -AsPlainText -Force }
    Resolve-PublishApiKey | Should -Be ('oy2' + ('k' * 43))
    Should -Invoke Read-Host -Times 1 -Exactly
}
It 'returns a key passed with -ApiKey without prompting' {
    Mock Read-Host { throw 'prompted' }
    Resolve-PublishApiKey -ApiKey ('k' * 46) | Should -Be ('k' * 46)
    Should -Invoke Read-Host -Times 0 -Exactly
}
It 'refuses a passed key shorter than 20 characters, giving its length and not its text' {
    $err = $null
    try { Resolve-PublishApiKey -ApiKey 'abc123def' } catch { $err = $_.Exception.Message }
    $err | Should -BeLike '*9 characters long*'
    $err | Should -Not -BeLike '*abc123def*'
}
It 'refuses a key from the prompt that was cut short' {
    Mock Test-PublishConsole { $true }
    Mock Read-Host { ConvertTo-SecureString 'o' -AsPlainText -Force }
    { Resolve-PublishApiKey } | Should -Throw -ExpectedMessage '*is 1 character long,*'
}
It 'takes a key of 20 characters and refuses one of 19' {
    Resolve-PublishApiKey -ApiKey ('k' * 20) | Should -Be ('k' * 20)
    { Resolve-PublishApiKey -ApiKey ('k' * 19) } | Should -Throw -ExpectedMessage '*19 characters long*'
}
It 'refuses before prompting when there is no console' {
    Mock Test-PublishConsole { $false }
    Mock Read-Host { throw 'prompted' }
    { Resolve-PublishApiKey } | Should -Throw -ExpectedMessage 'No console to prompt*'
    Should -Invoke Read-Host -Times 0 -Exactly
}
It 'refuses an empty answer' {
    Mock Test-PublishConsole { $true }
    Mock Read-Host { New-Object System.Security.SecureString }
    { Resolve-PublishApiKey } | Should -Throw -ExpectedMessage 'No API key provided.'
}
```

- [ ] **Step 2: Reproduce the bug.** Create `scripts/publish-checks.ps1` with `Test-PublishConsole`, and with a `Resolve-PublishApiKey` that keeps the old conversion (`PtrToStringAuto(SecureStringToBSTR(...))`) and has no length check. Run `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Publish-Checks.Tests.ps1`. Expected on macOS: "reads a hidden key whole" fails, returning `'o'` instead of 46 characters. The three length tests also fail.

- [ ] **Step 3: Fix it.** Convert with `NetworkCredential` and add the length check, both as given under Interfaces. In `publish.ps1`, dot-source `publish-checks.ps1` and make section 4 the one call.

- [ ] **Step 4: Run the tests.** Run the same command. Expected: 7 passed, 0 failed.

- [ ] **Step 5: Add the CHANGELOG entry** directly under `## [Unreleased]` / `### Fixed`:

```markdown
- **`scripts/publish.ps1` reads a hidden API key whole on macOS and Linux.** It turned the key from `Read-Host -AsSecureString` into text with `PtrToStringAuto(SecureStringToBSTR(...))`, which outside Windows reads the UTF-16 string as UTF-8 and stops at the first zero byte. A 46-character key came back as its first character, passed the empty-key check, and the Gallery refused the upload as if the key were wrong, which pushes a maintainer to rotate a good key, or to pass it on the command line where it can be seen. `Resolve-PublishApiKey`, in the new `scripts/publish-checks.ps1`, converts it through `NetworkCredential`, and refuses a key shorter than 20 characters, typed or passed with `-ApiKey`, with its length and never its text. Gallery keys are 46 characters.
```

- [ ] **Step 6: Commit.**

```bash
git add scripts/publish-checks.ps1 scripts/publish.ps1 tests/Publish-Checks.Tests.ps1 CHANGELOG.md
git commit -m "Read the hidden PSGallery key whole outside Windows"
```

---

### Task 2: Publish only what the commit holds (#46)

**Files:**
- Modify: `scripts/publish-checks.ps1`. Add `Get-PublishTreeChange`.
- Modify: `scripts/publish.ps1`. Change the order at the top, the "Staged ..." summary and the closing lines.
- Modify: `scripts/Get-PublishStagePlan.ps1`. Header comment only.
- Modify test: `tests/Publish-Checks.Tests.ps1`. Add `Describe 'Get-PublishTreeChange'`.
- Create test: `tests/Publish-Refusals.Tests.ps1`
- Modify: `CHANGELOG.md`

**Interfaces:**
- Consumes `scripts/publish-checks.ps1`, which `publish.ps1` dot-sources since Task 1.
- Produces `Get-PublishTreeChange -RepoRoot <string> -Path <string[]>`, which returns `[string[]]` (`return ,$list`, as `Get-PublishStagePlan` does).
  - It runs `& git -C $RepoRoot --no-optional-locks status --porcelain -- @Path 2>$null`.
  - Each non-empty line contributes its path part, the characters from index 3 on. A rename reads `old -> new`.
  - The result is empty when nothing under `-Path` differs from `HEAD`.
  - A non-zero exit throws `git status failed in <RepoRoot>.`
- Produces the new order at the top of `publish.ps1`:
  1. `$repoRoot` and `$stageRoot`, unchanged.
  2. Remove the previous stage when it exists: the existing `Remove-Item` block, still first.
  3. `$allowlist`, unchanged.
  4. Dot-source `Get-PublishStagePlan.ps1` and `publish-checks.ps1`.
  5. The tree check:
     - `$checkedPaths = @($allowlist) + @('CHANGELOG.md', 'scripts/publish.ps1', 'scripts/Get-PublishStagePlan.ps1', 'scripts/publish-checks.ps1')`.
     - Collect `$changed = @(Get-PublishTreeChange -RepoRoot $repoRoot -Path $checkedPaths)`.
     - When `$changed` is not empty, throw: `These files differ from the commit, and the package would be built from them as they are on disk: <path>, <path>. Commit them, or set them aside, then run this again. Nothing was staged or published.`
  6. `$commit`: the full SHA from `& git -C $repoRoot rev-parse HEAD 2>$null`, trimmed. If git fails or returns nothing, throw `Could not read the commit to publish in <repoRoot>.`
  7. Task 3 inserts its checks here.
  8. Create the stage folder: the existing `New-Item` line, moved here.
  9. Plan and copy, unchanged.
- The summary after the line-ending check becomes `Staged TerminalStyles <version> from commit <commit> at:`, followed by the path line as now.
- After `Publish-PSResource`, print `Published TerminalStyles <version> to <Repository> from commit <commit>.` Then, only when `$Repository -eq 'PSGallery'`, print these lines (the existing "Verify at:" line moves inside that condition, since for another repository the URL is not where the package went):

```
Verify at: https://www.powershellgallery.com/packages/TerminalStyles/<version>
When Find-PSResource -Name TerminalStyles -Version <version> returns it, tag that commit and push only that tag:
  git tag v<version> <commit>
  git push origin v<version>
```

- `Get-PublishStagePlan.ps1`'s header sentence "Driving the copy from `git ls-files` makes the package exactly the committed tree, and identical on every machine." becomes: "Driving the copy from `git ls-files` makes the package's file list the committed one, identical on every machine. The bytes are still read from disk, so scripts/publish.ps1 first refuses to stage when any of these files differs from the commit (Get-PublishTreeChange, in scripts/publish-checks.ps1)."
- Produces `tests/Publish-Refusals.Tests.ps1`, with the helper `New-PublishFixture [-Version <string> = '1.2.3'] [-Notes <string> = 'v1.2.3: Stub notes.'] [-Unreleased <string> = '']`. It returns the root of a committed fixture repo under `$TestDrive`, with one fresh folder per call. Task 3 adds tests to this file.

- [ ] **Step 1: Write the unit tests.** Add `Describe 'Get-PublishTreeChange'` to `tests/Publish-Checks.Tests.ps1`.
  - Build a fixture per `It`, as in `Get-PublishStagePlan.Tests.ps1`. It holds `lib/a.ps1`, `lib/b.ps1`, `styles/eva/theme.json`, `CHANGELOG.md` and `tests/t.ps1`, plus a `.gitignore` containing `styles/**/background.*`. Everything is committed.
  - Call the function as `@(Get-PublishTreeChange -RepoRoot $root -Path 'lib', 'styles', 'CHANGELOG.md')`, and compare with `-join '|'`.

| It | Change made after the commit | Expected |
|---|---|---|
| returns nothing for a tree that matches its commit | none | count 0 |
| names a tracked file edited and not committed | append to `lib/a.ps1` | `lib/a.ps1` |
| names a file that was git-added and never committed | new `lib/new.ps1`, then `git add` | `lib/new.ps1` |
| names a tracked file deleted from disk | delete `lib/b.ps1` | `lib/b.ps1` |
| names an untracked file that is not ignored | new `styles/eva/extra.json` | `styles/eva/extra.json` |
| ignores an ignored file under a checked folder | new `styles/eva/background.gif` | count 0 |
| ignores changes outside the paths it is given | append to `tests/t.ps1`, and a new untracked `notes.txt` at the root | count 0 |
| checks a single file given by name | append to `CHANGELOG.md` | `CHANGELOG.md` |
| throws when the folder is not a git repo | a plain folder under `$TestDrive` | throws `git status failed in*` |

- [ ] **Step 2: Write the wiring tests.** Create `tests/Publish-Refusals.Tests.ps1`. A `BeforeAll` holds `New-PublishFixture` and the git helpers, and a `git`-missing skip as in `Get-PublishStagePlan.Tests.ps1`. The fixture writes these files:
  - `.gitignore` containing `out/`.
  - `TerminalStyles.psm1`, `tstyles.ps1`, `terminals.ps1`, `apply.ps1`, `lib/stub.ps1`, `styles/stub/prompt.sh` and `shell/tstyles.sh`, each holding `# stub`.
  - `README.md` and `LICENSE`, each holding `stub`.
  - `fonts.json` holding `{"fonts":[]}`.
  - `CHANGELOG.md` holding `# Changelog`, `## [Unreleased]`, the `-Unreleased` text, then `## [<Version>] - 2026-12-09` and `- Stub.`, separated by blank lines.
  - Copies of the real `scripts/publish.ps1`, `scripts/Get-PublishStagePlan.ps1` and `scripts/publish-checks.ps1` in its own `scripts/`.
  - `TerminalStyles.psd1`, holding this (single quotes in the notes doubled):

```powershell
@{
    RootModule      = 'TerminalStyles.psm1'
    ModuleVersion   = '<Version>'
    GUID            = 'b0b0b0b0-0000-4000-8000-000000000001'
    NotAManifestKey = 'Test-ModuleManifest refuses this key, so a run that passes every check stops right after staging'
    PrivateData     = @{ PSData = @{ ReleaseNotes = '<Notes>' } }
}
```

  A comment above the helper says why `NotAManifestKey` is there: the run stops at `Test-ModuleManifest`, after staging and before the smoke test starts another engine. Each `It` starts with `$root = New-PublishFixture` and `$publish = Join-Path $root 'scripts/publish.ps1'`, then makes its change. Run the script as `& $publish -WhatIf 6>$null`. Check folders with `[System.IO.Directory]::Exists`.

```powershell
It 'refuses a tracked file edited and not committed, in a dry run too' {
    # append '# not committed' to lib/stub.ps1
    { & $publish -WhatIf 6>$null } | Should -Throw -ExpectedMessage '*differ from the commit*lib/stub.ps1*'
    [System.IO.Directory]::Exists((Join-Path $root 'out/TerminalStyles')) | Should -BeFalse
}
It 'refuses a file that was git-added and never committed' {
    # new lib/added.ps1, then git add
    { & $publish -WhatIf 6>$null } | Should -Throw -ExpectedMessage '*lib/added.ps1*'
}
It 'removes the previous stage even when it refuses' {
    # write out/TerminalStyles/TerminalStyles.psd1 ('stale'), then append to lib/stub.ps1
    { & $publish -WhatIf 6>$null } | Should -Throw -ExpectedMessage '*lib/stub.ps1*'
    [System.IO.Directory]::Exists((Join-Path $root 'out/TerminalStyles')) | Should -BeFalse
}
It 'gets past every check on a tree that matches its commit' {
    $err = $null
    try { & $publish -WhatIf 6>$null } catch { $err = $_.Exception.Message }
    $err | Should -Not -BeNullOrEmpty -Because 'the fixture manifest stops Test-ModuleManifest'
    $err | Should -Not -BeLike '*differ from the commit*'
    [System.IO.File]::Exists((Join-Path $root 'out/TerminalStyles/lib/stub.ps1')) | Should -BeTrue
}
```

- [ ] **Step 3: Run them to see them fail.** Run `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Publish-Checks.Tests.ps1 tests/Publish-Refusals.Tests.ps1`. Expected:
  - The `Get-PublishTreeChange` tests fail because the command is not found.
  - The three refusal tests fail: the run stages, then stops at `Test-ModuleManifest`, so the message is about the manifest and the stage exists.
  - The control run passes.

- [ ] **Step 4: Implement it.** Add `Get-PublishTreeChange`, then apply the order, the commit, the summary, the closing lines and the header comment given under Interfaces.

- [ ] **Step 5: Run them to see them pass.** Run the same command. Expected: every test passes, including Task 1's.

- [ ] **Step 6: Add the CHANGELOG entry** directly after Task 1's:

```markdown
- **`scripts/publish.ps1` publishes only what the commit holds.** The file list came from `git ls-files`, but the bytes were copied from disk and every later check read the same working tree. An uncommitted edit, or a file that was `git add`ed and never committed, shipped under a version that can never be republished, the dry run passed, and the tag cut afterwards named a commit that did not hold it. Before it stages anything, dry run included, the script now asks `Get-PublishTreeChange` for every file that differs from `HEAD` under the allowlist, `CHANGELOG.md` and the three publish scripts, names them and stops. It removes the previous run's stage before asking, so a refused run leaves no older stage to be zipped for the GitHub release. It prints the commit it staged from, and after a Gallery publish, the commands that tag that commit and push only that tag.
```

- [ ] **Step 7: Commit.**

```bash
git add scripts/publish-checks.ps1 scripts/publish.ps1 scripts/Get-PublishStagePlan.ps1 tests/Publish-Checks.Tests.ps1 tests/Publish-Refusals.Tests.ps1 CHANGELOG.md
git commit -m "Publish only what the commit holds"
```

---

### Task 3: Refuse release notes written for another version (#91)

**Files:**
- Modify: `scripts/publish-checks.ps1`. Add `Get-ReleaseNotesProblem`.
- Modify: `scripts/publish.ps1`. Add the release checks before staging, and move the `[Unreleased]` block there.
- Modify test: `tests/Release-Metadata.Tests.ps1`. The notes `It` asks the function.
- Modify test: `tests/Publish-Checks.Tests.ps1`. Add `Describe 'Get-ReleaseNotesProblem'`.
- Modify test: `tests/Publish-Refusals.Tests.ps1`. Add two tests and extend the control run.
- Modify: `CHANGELOG.md`

**Interfaces:**
- Consumes `New-PublishFixture -Version -Notes -Unreleased` (Task 2), and slot 7 in `publish.ps1`'s order, after `$commit` and before the stage folder is created (Task 2).
- Produces `Get-ReleaseNotesProblem [-Notes <string>] -Version <string>`. `-Notes` is not mandatory, so empty and `$null` bind. It returns `$null` when the notes match `'^v' + [regex]::Escape($Version) + ':'` with `-match`, which ignores case, as the test does today. Otherwise it returns one sentence:
  - Blank (null, empty or whitespace): `TerminalStyles.psd1 has no ReleaseNotes. Write the notes for <Version>, opening with 'v<Version>: '.`
  - Opening with another version, meaning a leading `^v(\d+(?:\.\d+)+):` whose number is not `<Version>`: `The ReleaseNotes in TerminalStyles.psd1 are for <other>, not <Version>. Write the notes for <Version>, opening with 'v<Version>: '.`
  - Anything else: `The ReleaseNotes in TerminalStyles.psd1 do not open with 'v<Version>:'. Open them with 'v<Version>: ', so nobody can mistake them for another version's.`
- In `publish.ps1`, at slot 7:
  - Read `$psd = Import-PowerShellDataFile -LiteralPath (Join-Path $repoRoot 'TerminalStyles.psd1')` and `$version = [string]$psd.ModuleVersion`.
  - When `Get-ReleaseNotesProblem -Notes ([string]$psd.PrivateData.PSData.ReleaseNotes) -Version $version` returns a sentence, throw it followed by ` The Gallery shows these notes on the version's page, tstyles update shows them to everyone who updates, and neither can be changed after the upload. Nothing was staged or published.`
  - Next comes the `[Unreleased]` block (the `--- 2a.` comment and its code), moved here unchanged except for two things: `$($manifest.Version)` becomes `$version`, and its message gains ` Nothing was staged or published.` at the end.
- In `Release-Metadata.Tests.ps1`:
  - `BeforeAll` dot-sources `scripts/publish-checks.ps1`.
  - The body of "the release notes are for this version, not the previous one" becomes `Get-ReleaseNotesProblem -Notes $script:notes -Version $script:version | Should -BeNullOrEmpty`, keeping its comment.

- [ ] **Step 1: Write the unit tests.** Add these to `tests/Publish-Checks.Tests.ps1`:

```powershell
Describe 'Get-ReleaseNotesProblem' {
    It 'accepts notes that open with v<version>:' {
        Get-ReleaseNotesProblem -Notes 'v1.2.3: Faster picker.' -Version '1.2.3' | Should -BeNullOrEmpty
    }
    It 'names the version the notes were written for' {
        Get-ReleaseNotesProblem -Notes 'v1.2.2: Older.' -Version '1.2.3' |
            Should -Be "The ReleaseNotes in TerminalStyles.psd1 are for 1.2.2, not 1.2.3. Write the notes for 1.2.3, opening with 'v1.2.3: '."
    }
    It 'does not take notes for 1.2.30 as notes for 1.2.3' {
        Get-ReleaseNotesProblem -Notes 'v1.2.30: Later.' -Version '1.2.3' | Should -BeLike '*are for 1.2.30, not 1.2.3.*'
    }
    It 'reads the dots in the version as dots' {
        Get-ReleaseNotesProblem -Notes 'v1x2x3: Odd.' -Version '1.2.3' |
            Should -Be "The ReleaseNotes in TerminalStyles.psd1 do not open with 'v1.2.3:'. Open them with 'v1.2.3: ', so nobody can mistake them for another version's."
    }
    It 'calls blank notes missing' -ForEach @(@{ Notes = $null }, @{ Notes = '' }, @{ Notes = '   ' }) {
        Get-ReleaseNotesProblem -Notes $Notes -Version '1.2.3' |
            Should -Be "TerminalStyles.psd1 has no ReleaseNotes. Write the notes for 1.2.3, opening with 'v1.2.3: '."
    }
}
```

- [ ] **Step 2: Write the wiring tests.**
  - Add two tests to `tests/Publish-Refusals.Tests.ps1`.
  - In "gets past every check on a tree that matches its commit", add `$err | Should -Not -BeLike '*ReleaseNotes*'` and `$err | Should -Not -BeLike '*still has*'`.

```powershell
It 'refuses release notes written for another version' {
    $root = New-PublishFixture -Version '1.2.3' -Notes 'v1.2.2: Older.'
    { & (Join-Path $root 'scripts/publish.ps1') -WhatIf 6>$null } | Should -Throw -ExpectedMessage '*are for 1.2.2, not 1.2.3*Nothing was staged*'
    [System.IO.Directory]::Exists((Join-Path $root 'out/TerminalStyles')) | Should -BeFalse
}
It 'refuses entries under Unreleased before staging anything' {
    $root = New-PublishFixture -Unreleased '- Pending change.'
    { & (Join-Path $root 'scripts/publish.ps1') -WhatIf 6>$null } | Should -Throw -ExpectedMessage '*still has 1 entry under*Nothing was staged*'
    [System.IO.Directory]::Exists((Join-Path $root 'out/TerminalStyles')) | Should -BeFalse
}
```

- [ ] **Step 3: Run them to see them fail.** Run `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Publish-Checks.Tests.ps1 tests/Publish-Refusals.Tests.ps1`. Expected:
  - The `Get-ReleaseNotesProblem` tests fail because the command is not found.
  - Both new refusal tests fail: the run stages, then stops at `Test-ModuleManifest` before either check is reached.

- [ ] **Step 4: Implement it** as given under Interfaces, including the `Release-Metadata.Tests.ps1` change.

- [ ] **Step 5: Run them to see them pass.** Run `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Publish-Checks.Tests.ps1 tests/Publish-Refusals.Tests.ps1 tests/Release-Metadata.Tests.ps1`. Expected: every test passes.

- [ ] **Step 6: Add the CHANGELOG entry** directly after Task 2's:

```markdown
- **`scripts/publish.ps1` refuses release notes written for another version.** Only `tests/Release-Metadata.Tests.ps1` checked that `ReleaseNotes` opens with `v<version>:`, and nothing runs the tests when publishing, so a version published before CI finished could ship the previous version's notes for good, and `tstyles update` shows them to everyone who updates. `Get-ReleaseNotesProblem`, in `scripts/publish-checks.ps1`, now answers for both: the test asks it, and the script refuses on its answer before staging anything. The `[Unreleased]` check moved there too, so no refusal about the release leaves anything staged.
```

- [ ] **Step 7: Commit.**

```bash
git add scripts/publish-checks.ps1 scripts/publish.ps1 tests/Publish-Checks.Tests.ps1 tests/Publish-Refusals.Tests.ps1 tests/Release-Metadata.Tests.ps1 CHANGELOG.md
git commit -m "Refuse release notes written for another version"
```

---

### Task 4: Make the weekly check fail on a published version with no tag (#92)

**Files:**
- Modify: `.github/workflows/release-drift.yml`. Change step 1's verdict lines, and step 2 with its name.
- Create test: `tests/Release-Drift.Tests.ps1`
- Modify: `CHANGELOG.md`

**Interfaces:** nothing across tasks.

- Step 1 (`Compare the newest tag with what PSGallery serves`): the `if ($pv -ge $tv) { ... }` block splits in two.
  - When `$pv -gt $tv`, it prints `PSGallery is on <published>, ahead of the newest tag (v<tagVersion>). The next step names every published version with no tag.` and exits 0.
  - When `$pv -eq $tv`, it prints `PSGallery is up to date.` and exits 0.
- Step 2 is renamed `Every tag, and every published version`.
  - Its comment gains a paragraph: the other direction is the same question from the Gallery's side. A version published and never tagged never had its Live Gallery check, which runs on a tag push, and has no GitHub release for Scoop and Homebrew to install. Every published version had a tag when this was added: 67 of them, on 2026-12-09.
  - After `$gaps`, which is unchanged, it computes `$untagged = @($published | Where-Object { $tags -notcontains $_ })`.
  - When both are empty, it prints `Every tag is on the Gallery, or is recorded in docs/unshipped-versions.txt, and every version on the Gallery has a tag.` and exits 0.
  - When `$gaps` has entries, it prints the existing error and explanation lines, unchanged.
  - When `$untagged` has entries, it prints these lines (with a blank line between blocks when both print):

```
::error::On the Gallery but never tagged: <v1, v2>

The Live Gallery check runs when a tag is pushed, and Scoop and Homebrew
install from the GitHub release a tag carries. A version with no tag had
neither.

Tag the commit each one was published from, push only that tag, and
publish its GitHub release (docs/RELEASING.md):
    git tag v<version> <commit>
    git push origin v<version>
```

  - It exits 1 when either list has entries.
- The test helper `Invoke-DriftStep -Step <string> -Published <string[]> -Tags <string[]> [-Known <string[]>]` returns `[pscustomobject]@{ ExitCode = [int]; Output = [string[]] }`.

- [ ] **Step 1: Write the failing tests.** Create `tests/Release-Drift.Tests.ps1`. Its header comment says it runs each step's own `run:` script in a child engine of the same kind, with `Find-PSResource` and `git` replaced, so it never reaches the Gallery. `BeforeAll` defines the following.
  - `$script:Workflow` holds the workflow text, read with `[System.IO.File]::ReadAllText` and UTF-8 without a BOM.
  - `Get-StepScript -Name <string>` works as follows:

    ```
    1. Split the workflow on `r?`n.
    2. Find the line matching '^\s*-\s+name:\s*' + [regex]::Escape($Name) + '\s*$'.
       If there is none, throw "No step named '<Name>' in release-drift.yml."
    3. After it, find the first line matching '^(\s*)run:\s*\|\s*$'. Its indent is L.
       If there is none, throw.
    4. Take the following lines while each is blank or indented more than L.
    5. Remove the smallest indent among the non-blank lines taken, and join with `n.
    ```

  - `Invoke-DriftStep` does the following.
    1. It writes `docs/unshipped-versions.txt` under a fresh `$TestDrive` folder, one `-Known` version per line; the file may be empty.
    2. It writes a `.ps1` file, UTF-8 with a BOM, holding the prelude below and then the step script.
    3. It runs the file with `& ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName) -NoProfile -NonInteractive -ExecutionPolicy Bypass -File <file> 2>$null`, and captures stdout lines and `$LASTEXITCODE`.

    In the prelude, the lists are written as single-quoted literals:

```powershell
$ErrorActionPreference = 'Stop'   # as GitHub's pwsh shell sets it
$env:GITHUB_WORKSPACE = '<the fresh folder>'
$script:StubPublished = @(<Published>)
$script:StubTags = @(<Tags>)
function Find-PSResource {
    [CmdletBinding()]
    param([string]$Name, [string]$Repository, [string]$Version)
    $all = @($script:StubPublished | ForEach-Object { [pscustomobject]@{ Version = [version]$_ } })
    if ($Version -eq '*') { return $all }
    $all | Sort-Object Version -Descending | Select-Object -First 1
}
function git {
    # Newest first, as `git tag --sort=-v:refname` gives them; step 2 does not care about order.
    $script:StubTags | Sort-Object -Descending {
        $v = $null
        if ([version]::TryParse(($_ -replace '^v', ''), [ref]$v)) { $v } else { [version]'0.0' }
    }
}
```

  The tests go in `Describe 'release-drift.yml'`, with `$newest = 'Compare the newest tag with what PSGallery serves'` and `$every = 'Every tag, and every published version'`. Each `-Because` carries `$r.Output -join ' | '`.

| It | Step | Published | Tags | Known | Exit | Output (joined with `n) |
|---|---|---|---|---|---|---|
| fails on a version the Gallery lists with no tag, and names it | every | 0.10.0, 0.10.1 | v0.10.0 | | 1 | `-Match '::error::On the Gallery but never tagged: 0\.10\.1'` |
| passes when every published version has a tag and every tag is published or recorded | every | 0.9.9, 0.10.0 | v0.8.22, v0.9.9, v0.10.0 | 0.8.22 | 0 | `-Match 'every version on the Gallery has a tag'` |
| still fails on a tag that was never published and is not recorded | every | 0.10.0 | v0.10.0, v0.10.1 | | 1 | `-Match '::error::Tagged but never published, and not recorded: 0\.10\.1'` |
| names both kinds of gap in one run | every | 0.10.0, 0.10.2 | v0.10.0, v0.10.1 | | 1 | both lines above, naming 0.10.2 untagged and 0.10.1 unpublished |
| does not count a tag that is not a version | every | 0.10.0 | v0.10.0, vlatest | | 0 | `-Match 'every version on the Gallery has a tag'` |
| does not call a Gallery ahead of every tag up to date | newest | 0.10.0, 0.10.1 | v0.10.0 | | 0 | `-Match 'PSGallery is on 0\.10\.1, ahead of the newest tag \(v0\.10\.0\)'` and `-Not -Match 'up to date'` |
| says up to date when the newest tag is what the Gallery serves | newest | 0.10.0 | v0.9.9, v0.10.0 | | 0 | `-Match 'PSGallery is up to date\.'` |
| still fails when the newest tag has not shipped | newest | 0.10.0 | v0.10.0, v0.10.1 | | 1 | `-Match '::error::PSGallery is on 0\.10\.0 but the newest tag is 0\.10\.1'` |

- [ ] **Step 2: Run them to see them fail.** Run `~/TerminalStyles/.claude/tools/run-pester.sh . tests/Release-Drift.Tests.ps1`. Expected:
  - "does not call a Gallery ahead of every tag up to date" fails, because it prints "PSGallery is up to date."
  - Every step-2 test fails with `No step named 'Every tag, and every published version'`.
  - The two other step-1 tests pass.

- [ ] **Step 3: Change the workflow** as given under Interfaces.

- [ ] **Step 4: Run them to see them pass.** Run the same command. Expected: 8 passed, 0 failed.

- [ ] **Step 5: Add the CHANGELOG entry** directly after Task 3's:

```markdown
- **The weekly release check fails on a version that is on the Gallery but was never tagged.** `release-drift.yml` passed whenever the Gallery was at or ahead of the newest tag, printing "PSGallery is up to date.", and its second step only checked that every tag was published. The Live Gallery check runs when a tag is pushed, and Scoop and Homebrew install from the GitHub release a tag carries, so a version published and never tagged had neither while every check stayed green. The second step now also names every published version with no `v<version>` tag, and the first says the Gallery is ahead of the newest tag rather than up to date. `tests/Release-Drift.Tests.ps1` runs both steps' own scripts with the Gallery and git replaced. All 67 versions on the Gallery had a tag when this was added.
```

- [ ] **Step 6: Commit.**

```bash
git add .github/workflows/release-drift.yml tests/Release-Drift.Tests.ps1 CHANGELOG.md
git commit -m "Fail the weekly release check on a published version with no tag"
```

---

### Task 5: Make the release guide describe the release the scripts enforce (#93)

**Files:**
- Modify: `docs/RELEASING.md`
- Modify: `CHANGELOG.md`

**Interfaces:** consumes what Tasks 1-4 print and check, as described in their Interfaces. The guide's text below already matches it.

- [ ] **Step 1: Make these edits to `docs/RELEASING.md`.** Keep the guide's em dashes and arrows elsewhere as they are.

Replace release step 2 with:

```markdown
2. **Update `PrivateData.PSData.ReleaseNotes`** in `TerminalStyles.psd1`
   with a 1-3 line summary of what's in this release, opening with
   `v<new-version>: `. PSGallery shows these notes on the version's page,
   `tstyles update` shows them to everyone who updates, and neither can be
   changed after the upload. `scripts/publish.ps1` refuses notes that open
   with another version, or with none.
```

Replace release step 4, including its code block, with:

````markdown
4. **Commit the version bump on a branch and open a pull request:**

   ```powershell
   git switch -c release/<new-version>
   git add TerminalStyles.psd1 CHANGELOG.md
   git commit -m "Bump version to <new-version> + update changelog"
   git push -u origin release/<new-version>
   gh pr create --fill
   ```

   Merge it once its **Tests** checks pass on all four legs, and publish from
   a clean checkout of the merge commit. Those tests are what catch a version,
   a CHANGELOG and release notes that disagree, and the Gallery cannot take a
   version back.
````

Replace the opening sentence of step 5, "Dry-run the publish script first (stages files + runs `Test-ModuleManifest`, no upload):", with:

```markdown
5. **Dry-run the publish script** first. It refuses when a file it ships or
   reads differs from the commit, when the release notes are not written for
   this version, or when `CHANGELOG.md` still has entries under `[Unreleased]`.
   Then it stages the files, validates the manifest, imports the staged
   module in a clean process and checks line endings. It uploads nothing and
   needs no key:
```

Replace step 6's opening sentence with:

```markdown
6. **Run the real publish.** The script prompts for your API key
   (input hidden, never written to disk), and ends by printing the commit
   it published from:
```

Replace step 7, including its code block, with:

````markdown
7. **Tag that commit once the Gallery serves the version.** Pushing the tag
   starts the Live Gallery check, which installs this version from the
   Gallery, so a tag pushed before the Gallery lists it fails that check.
   Wait until this returns the new version, usually within a minute:

   ```powershell
   Find-PSResource -Name TerminalStyles -Version <new-version> -Repository PSGallery
   ```

   Then tag the commit the publish printed, and push only that tag
   (`git push --tags` pushes every tag you have locally):

   ```powershell
   git tag v<new-version> <commit>
   git push origin v<new-version>
   ```
````

Replace the start of step 9, up to "(`.github/workflows/live-gallery.yml`).", with the line below, and keep the rest of the paragraph from "On Windows PowerShell 5.1" on:

```markdown
9. **Watch the Live Gallery check** that the tag push in step 7 started
   (`.github/workflows/live-gallery.yml`).
```

Delete two Troubleshooting rows: the one beginning "| `Install-PSResource` works but `Import-Module` fails", and the one beginning "| Module installs but `current-style.ps1` is missing".

In "If a version never gets published", replace "`tests/Unshipped-Versions.Tests.ps1` checks that file describes real tags." with: "`tests/Unshipped-Versions.Tests.ps1` checks that every version in that file has a dated section in `CHANGELOG.md`. It cannot ask for tags: CI checks out without them."

Add this section directly after that one:

```markdown
## If a version is published but never tagged

`release-drift.yml` also fails, on every tag push and every Monday, on any
version the Gallery lists with no `v<version>` tag. Without the tag, that
version's Live Gallery check never ran, and it has no GitHub release, which
is what Scoop and Homebrew install from. Tag the commit it was published from
(`scripts/publish.ps1` printed it), push only that tag, and publish its
GitHub release as in step 8.
```

- [ ] **Step 2: Add the CHANGELOG entry** directly after Task 4's:

```markdown
- **`docs/RELEASING.md` describes the release the scripts now enforce.** Its tag step came straight after the publish, while `live-gallery-check.ps1` and `live-gallery.yml` both said the guide pushes the tag once the Gallery serves the version, and a tag pushed before that fails the Live Gallery check at its first step. The guide now waits for `Find-PSResource` to return the version, tags the commit the publish printed, and pushes only that tag. It publishes only once the release pull request's Tests checks pass on all four legs, and says the notes must open with `v<version>: `. Two Troubleshooting rows described failures that cannot happen and are gone: `Import-Module` cannot warn about unapproved verbs, because only `Invoke-*` functions are exported, and `current-style.ps1` cannot be lost on upgrade, because state lives in the data root. The guide also said `tests/Unshipped-Versions.Tests.ps1` checks tags; it reads `CHANGELOG.md` headings, as the guide now says.
```

- [ ] **Step 3: Run the full suite.** Run `~/TerminalStyles/.claude/tools/run-pester.sh .`. Expected: 0 failed. The docs tests read `docs/` text, so a broken link or claim shows up here.

- [ ] **Step 4: Commit.**

```bash
git add docs/RELEASING.md CHANGELOG.md
git commit -m "Make the release guide describe the release the scripts enforce"
```
