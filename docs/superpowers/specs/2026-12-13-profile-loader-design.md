# The $PROFILE loader, and what install, update and uninstall say (audit batch 10)

Status: approved 2026-12-13 ("ok push it"). Audit items #51, #90, #73 (the half still
open), #39 and #71 of the October audit, re-checked against main at 8cb21dc on
2026-12-13 (`.claude/audit-recheck-2026-12-13/`, git-ignored).

## Intent

TerminalStyles puts one line, wrapped in BEGIN/END markers, into each
PowerShell engine's `$PROFILE`. This batch makes five things hold:

- **Rewriting the block leaves it where it is.** Lines the user put after it,
  to override a style, keep working after an update or `register -Force`.
- **The path in the loader line is never read as code.** A `$`, backtick or
  quote in the install path does not break the line.
- **Update's closing lines are true, and its last step does not fail.**
- **Uninstall's confirmation lists the `$PROFILE` files it will change, and
  only those.** It also names what it will leave behind.
- **Uninstall's last lines name what is left:** a line the user added that
  imports TerminalStyles, a second copy installed the other way, and the
  Terminal.app profiles `-NewWindow` imported. Each comes with how to remove it.

Decided with the user (2026-12-13, "yes" to the recommendation): when uninstall
finds something it did not write or does not own, it **names it and says how to
remove it, and deletes none of it.**

## Non-goals

- Removing a hand-added import line, uninstalling the other copy, or deleting
  Terminal.app profiles (decided above). The one exception is a bootstrap copy
  inside a data folder that `-DeleteData` deletes (#71 below).
- Asking Terminal.app which profiles still exist. Uninstall reads its own
  records only: asking Terminal.app can launch it (audit #81).
- The zsh/bash rc block. It already replaces itself in place, and its path is
  quoted for sh, where curly quotes mean nothing. The PowerShell line in the
  generated `tstyles-cli.ps1` shim *is* in scope (#90).
- Rewriting an old double-quoted loader line in a Gallery, Scoop or Homebrew
  `$PROFILE` when nothing else writes that file. It keeps working for every
  path that worked before. The next `register` or bootstrap update replaces it.
- The Windows bootstrap form `Import-Module "$env:LOCALAPPDATA\..."`. It must
  expand the variable, and existing Windows profiles should see no change.
- The other stale-doc items of #77, and every other open audit item.

## What is there today (main at 8cb21dc)

**#51: the block moves to the end.** Both `$PROFILE` writers take the block out
with the tempered pattern and add it back at the end of the file:
`install.ps1`'s `Register-LoaderInProfile` (strip at ~852, append at ~861) and
the write loop of `Invoke-TerminalStylesRegister` (`lib/update.ps1` ~895 and
~905). The rc writer, `Register-ShellLoader` (`terminals.ps1` ~1631-1673),
replaces its block where it is. It escapes `$` in the replacement because
`[regex]::Replace` reads its third argument as a .NET replacement string.
`register` refuses a `$PROFILE` that has a BEGIN marker but no complete block
(`lib/update.ps1` ~779 and ~810). The installer has no such check. It strips
nothing (the pattern does not match) and adds a second, complete block below
the orphan marker.

**#90: the double-quoted path.** Off Windows, `install.ps1` (~202) writes
`Import-Module "<path>" -DisableNameChecking`. The last arm of
`lib/update.ps1`'s loader choice (~683) writes the same thing. Its other users
are Homebrew, and any copy imported by path off the module path, Windows
included. PowerShell expands a double-quoted string each time the profile
loads. A test keeps the two files' forms identical
(`tests/Invoke-TerminalStylesRegister.Tests.ps1` ~1062).
`[System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent`
is already used in `tstyles.ps1` (~2686), so it runs on Windows PowerShell 5.1.

**#73: update's closing lines.** The bootstrap arm of
`Invoke-TerminalStylesUpdate` pipes the installer to `Invoke-Expression`. At its
end the installer runs `Import-Module <manifest> -Force -Global`
(`install.ps1` ~1502). This tab then runs the new version. Yet in pwsh the arm
prints "Update complete. To use the new tstyles code in THIS session, open a
new pwsh tab, or run: . $PROFILE" (~555-558). `. $PROFILE` would not reload a
module that is already loaded anyway. The command's `finally` then calls the
private `Restore-SecurityProtocol` (~568). This was measured with a throwaway
module: after a forced re-import from inside a module function, the old
module's private function names no longer resolve ("The term ... is not
recognized"), while a reference taken beforehand (`${function:Name}`) still
runs. The failure is the name lookup, so it happens on every engine, whatever
`$restoreTls` holds. The zsh/bash wording and the Gallery arm are already right.

**#39: the confirmation and the hand-added import.** `Get-PowerShellProfileTarget`
returns every existing `$PROFILE`. The confirmation prints all of them under
"Strip the loader block from:" (`lib/update.ps1` ~1478-1484), including files
with no block. Nothing looks for an `Import-Module TerminalStyles` line the user
added outside the markers. That is what the Gallery instructions tell people to
do. After the module is removed, that line shows a red module-not-found error
in every new pwsh tab. Even so, the command signs off "Open a new pwsh tab to
confirm the loader is gone." (~1961). `tests/Uninstall-ConsentNamesShellRc.Tests.ps1`
(~260-268) pins the current listing.

**#71: what uninstall does not mention.**
- Bootstrap and Gallery installs can sit side by side. Both write the same
  markers, so a `$PROFILE` holds one block, and uninstall strips it. The
  bootstrap arm never looks for a module-path copy. The Gallery arm never
  looks in the data root, where a bootstrap install lives
  (`<data root>/TerminalStyles.psd1`). Either way the command can close on
  "TerminalStyles uninstalled." over the other copy, which nothing loads any
  more. The wiki says to run uninstall twice
  (`docs/wiki/Known-Limitations.md` ~51-55, `docs/wiki/FAQ-and-Troubleshooting.md`
  ~86-90). In one order that does not work: once the Gallery copy is gone, no
  `tstyles` command reaches the bootstrap one.
- `-NewWindow` imports `.terminal` profiles into Terminal.app and records them.
  The names it imported are in `<data root>/.appleterminal-owned.json`, and the
  numbered copies Terminal.app made are in `.appleterminal-copies.json`. Both
  are read by `Get-AppleTerminalImportRecord [-Copies]`
  (`lib/applystyle.ps1` ~415-463). Uninstall never mentions these profiles.
  Their background images come from the style folder or the cache, with a
  `.still.png` next to each GIF (`ConvertTo-AppleTerminalBackground`). So
  removing the install's files can take an image away, and `-DeleteData`
  always does.

## Approaches

**What uninstall does with what it did not write.**
- *Name it and say how to remove it (picked by the user).* It never deletes
  text the user wrote, a copy this install did not put there, or a profile the
  user may have made their own. The cost is a manual step.
- *Remove it too.* One command would leave nothing behind. But it would edit
  lines outside our markers, and uninstall a copy installed some other way:
  on Windows possibly another engine's, or a package manager's. It would also
  delete Terminal.app profiles. Rejected.

**#51.** *Replace in place* (picked) is what the rc writer does, and what the
audit asks. *Keep moving it to the end and say so* would keep the bug.

**#90.**
- *Always single-quote, escaped by `EscapeSingleQuotedStringContent`* (picked).
  It is one rule, the same as the shim and the rc loader. It handles the curly
  quotes PowerShell also treats as single quotes. It costs a one-time line
  change in each macOS and Linux bootstrap `$PROFILE` on its next update.
- *Single-quote only when the path needs it.* No diff for most people, but it
  gives two forms to keep in step, and register's stale check would have to
  accept both.
- *Escape inside double quotes.* Same diff profile, and easier to get wrong.

**#73.** *Hold a reference to `Restore-SecurityProtocol`* (picked) keeps one
implementation of the restore. *Inline the restore in the `finally`* would
duplicate it.

## Design

### #51: replace the block where it is

- Both `$PROFILE` writers replace a complete block where it is, using the
  tempered pattern they already have. They append only when the file has no
  complete block. When a file has more than one complete block, the first is
  replaced and any later ones are removed, so the file ends with exactly one,
  as it does today. *(My call. `Register-ShellLoader` replaces every
  occurrence, but `register`'s stale check reads the first match, and the
  `$PROFILE` writers have always left one block.)*
- The new block goes in as literal text: no `$` substitution (escape `$` as
  `$$`, or use a match evaluator). Everything outside the old block stays the
  same byte for byte. That includes the line break after the old END marker,
  so the line after the block does not join the END line.
- The installer refuses a `$PROFILE` that has a BEGIN marker but no complete
  block. That is the same rule `register` uses:
  `(-not HasLoader) -and (content contains BEGIN)`. It writes nothing to that
  file and carries on with the install. The red line uses register's wording:
  `! <path> has a TerminalStyles BEGIN marker with no matching END.` /
  `Nothing was written. Complete or delete that block by hand and run this` /
  `again -- registering around it would leave two markers we cannot tell apart.`
  The "will NOT auto-load in:" footer lists the file. Its advice must fit each
  file it lists: "Fix the permissions" is said only for a file whose write
  failed, never for a refused one.
- No new backup. In-place replacement only happens to a file that already
  carries our block, and the first-touch rule skips those.
- A sync test runs both writers on the same fixtures and checks that the bytes
  come out identical. The fixtures cover: a block in the middle with lines
  after it, no block, a CRLF file, a path with `$` in it, two complete blocks,
  and a file whose last line has no line break. The installer's function is
  loaded the way the existing install tests load it.

### #90: single-quote every literal path

- Every loader line that names a path becomes
  `Import-Module '<escaped path>' -DisableNameChecking`. The escaped path is
  `[System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent(<path>)`.
  That means `install.ps1`'s non-Windows arm and `lib/update.ps1`'s last arm,
  which includes a Windows copy imported by path. *(My call: one rule for
  every literal path.)* The Windows bootstrap form and the by-name form stay
  as they are.
- The zsh/bash shim's import line (`terminals.ps1` ~772,
  `Sync-ShellRuntime`'s `tstyles-cli.ps1`) already single-quotes the path, but
  it only doubles the ASCII `'`. It switches to the same
  `EscapeSingleQuotedStringContent`. Otherwise a path with a curly apostrophe
  would load from `$PROFILE` and break every `tstyles` call from zsh/bash.
  *(My call: the two halves of one rule change together.)* A test builds the
  shim for such a path and parses its import line, as above.
- An old double-quoted line no longer equals the line `register` would write.
  So `register` reports it as not current and replaces it (in place, above),
  and a bootstrap update rewrites it. This is the intended one-time change.
- Every place that prints the loader line prints the same variable it writes.
  Today that is register's confirmation, "To verify in this session:", the
  installer's "add this line yourself", and `Write-NoEngineNotice`. Confirm
  each one still does.
- Tests: the parity test is updated. Add a path holding `$`, a backtick, `'`,
  `"` and U+2019 (built with `[char]` in the test, since the source is ASCII
  only). Parse the line each writer produces with the PowerShell parser, and
  check that the path argument's value equals the original path. No line is
  executed.

### #73: update's closing lines

- `Invoke-TerminalStylesUpdate` takes a reference to `Restore-SecurityProtocol`
  before anything can re-import the module, and its `finally` calls through
  that reference.
- In pwsh, the bootstrap arm's closing lines are decided after the installer
  returns, from whether this session now has TerminalStyles loaded from the
  install folder (the data root):
  - Loaded from there: `Update complete. This tab is already using it; tabs
    that were open before keep the old version until you close them.`
  - Not loaded from there (the installer's import failed or did not run):
    `Update complete. Open a new pwsh tab to use it.`
  - `. $PROFILE` is not suggested anywhere.
- The zsh/bash line and the Gallery arm are unchanged.
- Test: the bootstrap arm runs in a child pwsh (the way `Invoke-FreshPowerShell`
  tests do). The data root is sandboxed, and the network is replaced by a fake
  installer that force-imports the module from the sandbox. The test checks
  that no "is not recognized" error appears, and that the closing line matches
  how the session ended up. Doing this in the test's own session would replace
  the module under test.

### #39: one reader of a $PROFILE, and the hand-added import

- One function in `lib/update.ps1` answers what a `$PROFILE` holds. It reads
  the file through `Read-RcFileText` and returns:
  - `State`: `block`, `malformed`, `none` or `unreadable`. Where these overlap
    with `Unregister-ShellLoader`'s statuses, they mean the same thing.
  - `HandImports`: the lines outside our block that import TerminalStyles,
    each as `{ Line (1-based); Text }`.
  `register`'s per-target classification (`HasLoader`, `Malformed`,
  `Unreadable`) is rebuilt on this function, so `register` and uninstall read
  a file the same way.
- A **hand import** is a line outside our block that is one of these:
  - a non-comment line containing `Import-Module` or `ipmo` (as words, any
    case) and `TerminalStyles`;
  - `using module` naming TerminalStyles;
  - `#Requires -Modules` naming TerminalStyles.
  Lines inside a `<# #>` block comment are not recognised as comments. Such a
  line would be named although it does nothing. That costs a needless warning,
  and is accepted.
- In a `malformed` file, the line directly after the orphan BEGIN marker
  belongs to the half-written block when it imports TerminalStyles. It is not
  a hand import. Our block is exactly BEGIN, one import line, END, so a lost
  END leaves our own import line right there. That file is already listed as
  `(its BEGIN marker has no END; fix it by hand)`. *(My call.)*
- Which files are scanned for hand imports: each engine's `$PROFILE` and its
  `$PROFILE.CurrentUserAllHosts` (`profile.ps1`). Both are per-user files that
  load in every pwsh tab, and `profile.ps1` is a common home for imports.
  `Resolve-PowerShellProfileTarget` asks for both paths in the one launch it
  already makes. Each target gains the all-hosts path, and a target without
  one (the `-ProfileTarget` seam) scans only its `$PROFILE`. The block is still
  stripped from `$PROFILE` alone, the only file we write. The all-users files
  and other hosts' profiles are not read. An import there is not named, and
  the "confirm the loader is gone" line can still be wrong in that rare case.
  *(My call.)*
- The confirmation:
  - "Strip the loader block from:" lists only files whose `State` is `block`.
    The bullet is left out when there are none, as today.
  - Files that will be left as they are get one bullet, `Leave as they are:`,
    with a reason per file: `(its BEGIN marker has no END; fix it by hand)`,
    or `(could not be read)`.
  - Hand imports get their own bullet:
    `Leave in place a line you added that imports TerminalStyles:`, then
    `<path>, line <n>: <text>` for each, then
    `(not ours to remove; once the module is gone, every new pwsh tab shows a red error until you delete it)`.
  - Step 3's sweep still runs over every existing `$PROFILE`, as today, so its
    per-file reports still print.
- The sign-off:
  - Hand imports are read again after step 3, because removing our block can
    shift line numbers. Each one left is a leftover, through
    `Write-UninstallLeftoverLead`:
    `...and a line you added that imports TerminalStyles:` / `  <path>, line <n>: <text>`.
    When the module is gone and no other copy was found (#71), it adds
    `Delete it by hand: the module is gone, so every new pwsh tab shows a red error until you do.`
    Otherwise it adds `Delete it by hand if you no longer want it.`
  - "Open a new pwsh tab to confirm the loader is gone." is printed only when no
    `$PROFILE` problem, unread file or hand import is left.
- The test at `tests/Uninstall-ConsentNamesShellRc.Tests.ps1` ~260-268 changes
  to pin the new listing. The tests use the `-ProfileTarget` seam on
  `$TestDrive` files and never the real `$PROFILE`.

### #71: the other copy, and the Terminal.app profiles

**The other copy.**
- Every copy is found by one rule, for every kind. The candidates are
  `Get-InstalledModuleCopy` (the module path, plus the other engine's folder on
  Windows) and the bootstrap copy (`<data root>/TerminalStyles.psd1`). A
  second copy is any candidate that is not this install's own folder and is
  not already reported through `$installLeft`. In practice:
  - a Gallery uninstall's second copy can only be the bootstrap one, because
    module-path copies it could not remove stay in `$installLeft`;
  - a bootstrap uninstall's second copies are any module-path copies;
  - a Scoop or Homebrew uninstall's can be either. Today it never looks at all.
  *(My call: one search, so the hand-import advice below rests on a complete
  one.)*
- One helper gives any copy's folder its remover:
  - a `.package-manager` marker gives that package manager's command
    (`Get-PackageManagerMarker`, `Get-PackageManagerCommand`);
  - the other engine's folder gives that engine's remover
    (`Get-OtherEngineModuleRoot`);
  - the bootstrap folder gives the `Import-Module ... ; tstyles uninstall`
    line below;
  - anything else gives the Gallery remover.
  The existing `$installLeft` advice in the Gallery arm uses it too. Today a
  Scoop copy left there is told to run `Uninstall-PSResource ... elevated`
  (`lib/update.ps1` ~1862).
- This is checked before the confirmation and again after step 4, because
  `-DeleteData` takes a bootstrap copy with the data folder.
- The confirmation: `Leave alone a second copy of TerminalStyles, installed another way: <path>`.
- **`-DeleteData` and a bootstrap copy (decided with the user, 2026-12-13,
  "ok push it").** On a Gallery, Scoop or Homebrew uninstall with
  `-DeleteData`, a bootstrap copy in the data folder is deleted with that
  folder. `-DeleteData` keeps meaning "the whole folder". This is the one
  exception to "deletes none of it", and the screen says so in red before the
  user answers. The DELETE line's listing gains
  `and the bootstrap install of TerminalStyles in it (a second copy, installed another way)`.
  The "Leave alone a second copy" bullet is not printed for that copy.
- The sign-off, when one is left: `...and a second copy of TerminalStyles,
  installed another way:` / `  <path>`, followed by
  `To remove it, run: <remover>`, with the remover from the helper above. For
  a bootstrap copy, that is
  `Import-Module '<path>' -Force -DisableNameChecking; tstyles uninstall`, with
  the path escaped as in #90.
- The wiki stops saying to run uninstall twice. The new text: uninstall removes
  the copy that is loaded, and names the other with the command that removes
  it. That applies to `Known-Limitations.md` and `FAQ-and-Troubleshooting.md`.

**The Terminal.app profiles.**
- Both records are read before the confirmation, because `-DeleteData` deletes
  them. The names are sorted and keep their exact case. With no records, which
  is always the case off macOS, nothing is printed.
- The confirmation:
  `Leave in Terminal.app the profiles -NewWindow imported: <name>, <name>`, then
  `(delete them in Terminal > Settings > Profiles if you no longer want them)`.
  Then, without `-DeleteData`:
  `(their background images may go with this uninstall; they then show none)`.
  With it: `(-DeleteData deletes their background images; they then show none)`.
- The sign-off: `...and the Terminal.app profiles -NewWindow imported, if they
  are still there:` / `  <name>, <name>` /
  `Delete them in Terminal > Settings > Profiles if you no longer want them.`
  "If they are still there" is needed because a record can outlive a profile
  the user deleted until a command lists Terminal.app's profiles again.

## Constraints

- `.ps1` files stay ASCII-only. No `??`, no ternary: Windows PowerShell 5.1.
- `$PROFILE` files are read through `Read-RcFileText` (`install.ps1`:
  `Read-ProfileFileText`) and written back in the `Encoding` that returns.
- `install.ps1` cannot dot-source `lib/`. Any rule it shares with the module is
  kept identical by a test, not by a shared file.
- Tests never touch the real `$PROFILE`, rc files or data root. They use
  `-Targets` / `-ProfileTarget` / `-HomeDir` and a sandboxed data root, and
  mock `Confirm-Action` to refuse rather than relying on console detection.
- When a command's behaviour changes, its messages change in the same commit.
  `CHANGELOG.md` `[Unreleased]` gets entries that name the mechanism and the
  consequence a user sees.

## Left to the builder

- Names of the new functions and the test files.
- How the sync and parity tests load `install.ps1`'s functions, following the
  existing install tests.
- Exact line wrapping of the new copy, keeping its words.
