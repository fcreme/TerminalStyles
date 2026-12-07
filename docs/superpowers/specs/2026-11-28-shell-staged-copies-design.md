# zsh/bash tabs show the style you applied (audit batch 4)

Status: approved 2026-11-28 ("ok"), after a builder check. Five audit items (#12, #26, #27, #28,
#36 of the October audit), re-checked against main at ae43297, plus one bug
found while reading (the Homebrew shim). Picked by the user as batch 4
("go with A"); refresh approach 1 picked ("the A").

## Intent

zsh and bash never load the module when a shell starts. They run copies that
the module writes into the data folder:

| Copy | What it is | Written today by |
|---|---|---|
| `tstyles.sh` | the runtime the rc loader block sources | apply, picker Enter, shell-init |
| `tstyles-cli.ps1` | the shim the `tstyles` shell function runs through pwsh | same |
| `current-style.osc` | the style's colours as an OSC packet | apply, picker Enter |
| `current-prompt.sh` | the style's `prompt.sh` | apply, picker Enter |
| `current-style.ps1` | the style's `profile.ps1`, dot-sourced by the `$PROFILE` loader | every apply path |

Nothing rewrites these when they are missing or stale, and the runtime
itself has gaps. The goal is one property: **a new zsh/bash tab shows the
style `tstyles current` names, from the code of the release that is
installed.** It should hold after an update by any route, after
`shell-remove` then `shell-init`, after re-sourcing the rc file, and in a tab
that was already open when another tab applied the style.

These problems hit everyone who uses the zsh/bash integration on macOS and
Linux, the maintainer included.

## Goals

1. **The copies follow the module (#28).** After `tstyles update`,
   `brew upgrade`, `scoop update` or a hand-run `Update-PSResource`, the next
   `tstyles` command brings every existing copy up to the installed release.
2. **`shell-init` restores the style (#26).** After `shell-remove`, or after
   uninstall then reinstall, `shell-init` stages the recorded style again,
   with the same kept-prompt choice.
3. **The prompt stays current (#27).**
   - Re-sourcing the rc file keeps the style's prompt.
   - `tstyles <name>` fixes a tab whose prompt is behind, even when `<name>`
     is already staged.
4. **No user alias or function runs in the runtime's place (#36).**
5. **No carriage return reaches a loader block, and an existing one is
   reported with its fix (#12).**
6. **The shim works on a Homebrew install (new).** From zsh/bash, `tstyles`
   on a Homebrew install loads the module.
   - Today `Sync-ShellRuntime` writes `Import-Module TerminalStyles` by name
     for everything except a bootstrap install.
   - Homebrew's folder is not on pwsh's module path, which `register` already
     handles (lib/update.ps1:595-609).

## Non-goals

- No change to what an apply stages, or to which copies exist.
- No rc file is rewritten unasked. A loader block with a carriage return is
  reported, and `shell-init` fixes it.
- No work at module import. Loading the module still writes nothing.
- WezTerm per-tab mode is unchanged: the runtime still skips the palette
  replay there.
- A user stuck on a pre-0.8.21 shim (pinned to an old Gallery folder) runs old
  code from zsh, which never reaches the new check. They recover at their
  first `tstyles` command in PowerShell. The CHANGELOG says so.
- `tstyles reset` from zsh still leaves the shell's current prompt until a
  new tab. The original prompt is not known to the runtime.

## Anti-goals (failures even if the rest works)

- A read-only command (`list`, `current`, `show`, `help`, `font` with no
  argument) prints a banner, or writes anything when nothing changed.
- The refresh creates a copy the user did not have. Examples:
  - bringing back a prompt they kept with `-KeepPrompt`;
  - re-staging after `shell-remove` without `shell-init`.
- A delay you can feel on every command or every new tab.
- A test run or a source checkout rewriting the real data folder.

## Approaches (when the copies get refreshed)

1. **On the next `tstyles` command, when they are stale. Picked.** Covers
   every update route, package managers included. The cost is one small file
   read per command.
2. At module import. Rejected:
   - it writes files during import, which needs guards against test runs and
     source checkouts;
   - zsh-only users gain nothing over 1.
3. Only at `shell-init` and `tstyles update`. Rejected: `brew upgrade`,
   `scoop update` and a hand-run `Update-PSResource` never run
   `tstyles update`.

## Design

### 1. The stamp

A new file in the data root, `staged.json`, records what each group of copies
was staged from:

```json
{
  "module": { "version": "0.10.1", "commit": null, "root": "/opt/homebrew/Cellar/terminalstyles/0.10.1/libexec" },
  "shell":  { "style": "eva", "keepPrompt": false, "sha256": "5c1f...e07a" },
  "pwsh":   { "style": "eva", "keepPrompt": false, "sha256": "b920...41dd" }
}
```

- `module.commit` is set only for a bootstrap install. It holds the
  `.installed-sha` that install and update write into the module root.
  Bootstrap tracks `main`, so its version does not change between releases
  but its commit does.
  - The commit is read from disk at check time, not cached at import. A pwsh
    tab that loaded the module before a bootstrap update therefore reports
    the same commit as a new tab.
- `module.root` is for diagnosis only. The staleness rule does not read it
  (section 2).
- `shell` is written by `Set-ShellStyleState`, `pwsh` by
  `Set-CurrentStylePrompt`, and `module` by both and by `Sync-ShellRuntime`.
- Each staging function records only its own inputs. On Windows Terminal
  the global record can name a style applied to a non-PowerShell profile
  while `current-style.ps1` holds another; separate fields keep each copy
  tied to its real source.
- `sha256` is the fingerprint of the copy the group describes
  (`current-style.osc` for `shell`, `current-style.ps1` for `pwsh`), in
  lowercase hex, or null when that file is absent or unreadable. Releases up
  to 0.10.0 stage copies without stamping them, so a group can outlive the
  copies it was written for; the fingerprint is how the refresh can tell
  (section 2, step 4). `shell-init`'s restore does not ask: `shell-remove`
  has deleted the copy by then.
- A failed staging leaves its field unchanged.
- The stamp is removed only with the rest of the data (`uninstall
  -DeleteData`). `shell-remove` and plain uninstall keep it, so `shell-init`
  can read the kept-prompt choice back.

### 2. The refresh check (#28)

The check runs at the top of `Invoke-TerminalStyle`, before dispatch, for
every command except `update`, `uninstall` and `shell-remove`.

1. **Skip it in a source checkout.** If the module root holds `.git`, do
   nothing. This is one function, so tests can mock it to reach the rest.
2. **Decide whether it's stale: newer wins** (builder check, my call). The
   copies are stale when either:
   - the running module's version is **higher** than the stamp's; or
   - the versions are equal, the running copy is a bootstrap install, and
     its commit differs from the stamp's.

   They are also stale when there is no stamp but some copy exists, which is
   the first run after upgrading to this release.

   Two cases deliberately never refresh:
   - **Older version.** A running version lower than the stamp's never
     refreshes. This covers a pwsh tab still holding the old module after
     `Update-PSResource` installed the new one beside it; with "differs" it
     would flip the copies back and forth on every command. It also covers a
     source checkout behind the installed release, and a deliberate
     downgrade, which gets its copies at the next apply.
   - **Same version, different root.** This is pwsh 7 and 5.1 with their own
     copies on one machine, or an apply from a clone at the released
     version. It isn't a change, and refreshing would rewrite identical
     bytes on every engine switch.

   **An explicit apply always stages**, whatever its version, so an old tab's
   apply can put older copies down. What happens next depends on whether that
   release stamps:
   - One that does (the first release after 0.10.0, and later) stamps its own
     version. The newer module's next command sees a lower one and brings the
     copies forward again, once.
   - 0.10.0 and older do not. The stamp still names the newer release, so
     nothing looks stale: that release's `tstyles.sh` and shim stay until a
     style is applied (or `shell-init` run) from the newer module, or the next
     update. This is accepted, and the CHANGELOG says so. The style copies are
     the ones the user just applied, and the fingerprint in step 4 keeps the
     next refresh from putting the stamped style back over them.
3. **When stale, rewrite only the copies that exist, from the running
   module:**
   - `tstyles.sh` exists: run `Sync-ShellRuntime`, which also rewrites the
     shim.
   - `current-style.osc` exists: run `Set-ShellStyleState` for `shell.style`
     and `shell.keepPrompt`.
   - `current-style.ps1` exists: run `Set-CurrentStylePrompt` for
     `pwsh.style` and `pwsh.keepPrompt`.
   - Either group is used only while its `sha256` is the copy's own, read
     before any step rewrites that copy. Otherwise it counts as missing
     (step 4).
   - Loader blocks: run the check in section 5. It reports and never
     writes.
4. **Fill in a missing group from the record.** A group is missing on the
   first run, when there is no stamp, and whenever its fingerprint is absent,
   null or not the copy's own. Its style then comes from the record
   (`current-style.json`), and the prompt counts as kept when its copy is
   absent.
   - `current-style.ps1` is refreshed this way only when the record's
     terminal is not Windows Terminal. Off Windows Terminal, every apply
     writes the record and both prompt copies together.
5. **Handle a recorded style that no longer resolves or no longer parses.**
   Refresh the runtime and shim only, and leave that style's copies as they
   are.
6. **Report quietly.** Success prints nothing. A failure prints the existing
   `Show-ShellStagingFailure` notice and leaves the stamp's `module`
   unchanged, so the next command retries. With stdout redirected the notice
   goes to stderr: it repeats on every command, and `[ -n "$(tstyles
   current)" ]` is a supported test for whether a style is on.
7. **Stay cheap when nothing is stale.** That path reads the stamp, plus
   `.installed-sha` on a bootstrap install, and compares versions. It does
   not hash a copy, list styles, read rc files or start any process.
8. **Keep the sandbox seams.** The refresh reads rc files for the
   loader-block check, and writes the data root through `Sync-ShellRuntime`.
   - It therefore takes `-HomeDir` and `-ZDotDir`, forwarded by what the
     caller bound, exactly as `Invoke-TerminalStylesShellInit` does (see
     CLAUDE.md, "Sandboxing").
   - Its tests point the data root at `$TestDrive` and bind `-HomeDir`.

### 3. `shell-init` restores the style (#26)

After its runtime sync, `shell-init` checks whether `current-style.osc` is
missing and the **record** (`current-style.json`) names a style that
resolves and parses. If both hold, it runs `Set-ShellStyleState` for that
style.

- **The record decides, not the stamp** (builder check, my call).
  `tstyles reset`, and deleting the active style, clear the record and the
  copies, but the stamp survives. Reading `shell.style` would bring back a
  style the user just reset while `tstyles current` names nothing. So after
  a reset, `shell-init` restores nothing.
- The kept-prompt choice comes from `shell.keepPrompt` when `shell.style`
  equals the record's name. Otherwise the prompt counts as kept when
  `current-style.ps1` is absent.
- It prints one line saying new zsh/bash tabs will show that style.
- With nothing recorded, it does what it does today.

### 4. The runtime (#27, #36), in `shell/tstyles.sh`

- **Repeat load.** When `_ts_loaded` is already set, `ts_load` runs
  `ts_prompt_load >/dev/null` instead of returning.
  - The prompt comes back.
  - No banner, title or palette is shown a second time, because those are
    stdout and gated on `[ -t 1 ]`.
  - No bundled `prompt.sh` registers hooks, so re-sourcing one is
    idempotent. This was checked: none of the 18 uses `precmd`,
    `add-zsh-hook` or `PROMPT_COMMAND`.
- **Wrapper reload.** One `command cksum` of `tstyles.sh`,
  `current-prompt.sh` and `current-style.json` runs before the call and one
  after. When the call exits 0 (builder check, my calls; reworked after the
  final review):
  - **Any of the three changed:** source `tstyles.sh`, with stdout to
    `/dev/null`, then load the prompt as below.
    - That redefines the helpers every `prompt.sh` calls, so an apply never
      runs a new `prompt.sh` against an old tab's helpers. Going by
      `tstyles.sh`'s own sum is not enough: the sums bracket one call, and
      another tab's command may have staged it before that.
    - The redirect makes `ts_load` return at its `[ -t 1 ]` check, so nothing
      can print. Without it, a shell whose startup load had returned there (an
      rc that redirects fd 1 while it runs) would do its first load, banner
      and palette, on a read-only command.
    - Redefining the function that is running is the standard lazy-load
      idiom in bash and zsh (as with `nvm() { unset -f nvm; . nvm.sh; nvm
      "$@"; }`). A pty test pins it in both shells.
  - **`current-style.json` changed** (an apply): reload the prompt with its
    banner, as today. Every apply rewrites the record with a fresh
    `appliedAt`, so applying the style a tab already has still reloads it.
  - **Otherwise** (a refresh on any command changed `tstyles.sh` or
    `current-prompt.sh`): reload the prompt quietly. A read-only command after
    an upgrade therefore swaps the prompt without printing a banner.
  - **Nothing changed:** nothing happens. A read-only command with no
    refresh pending writes none of the three.
  - `cksum` is POSIX and a compiled binary, so it replaces the
    `shasum`/`md5sum` fallback chain. `shasum` is a Perl script on macOS.
  - **Known limit:** a tab opened before upgrading to this release runs the
    old wrapper. That wrapper may print the style's banner once, on the
    first command after a refresh changes `current-prompt.sh`. The CHANGELOG
    says so.
- **Outside tools.** Use `command cat` for the palette replay, `command cksum`
  in the wrapper, and `command uname` in the data-root fallback. An alias or
  function with those names no longer runs in their place.

### 5. Loader block line endings (#12)

- `Get-ShellLoaderBlock` returns LF-only text, whatever line endings
  `terminals.ps1` was checked out with.
- `.gitattributes` pins `*.ps1`, `*.psm1` and `*.psd1` to `eol=lf`.
- `scripts/publish.ps1` extends its carriage-return gate from `.sh`/`.js` to
  every staged `.ps1`, `.psm1` and `.psd1`.
- **Report, don't repair** (builder check, my call). In the refresh, for
  each rc removal candidate whose registered block holds a carriage return,
  print one line naming the file and the fix. For example: `~/.zshrc has a
  TerminalStyles block with Windows line endings, which zsh cannot read.
  Run tstyles shell-init to rewrite it.`
  - Nothing writes an rc file the user did not ask to have written. The
    refresh can fire on `tstyles list`.
  - The writer that updates an existing block (`Register-ShellLoader`,
    terminals.ps1:1592) writes in place with no backup, by design: a
    first-touch backup would capture a file that already carries the block.
    `shell-init` is the user's explicit request, and it already rewrites a
    CR block, because the trimmed comparison sees it as changed.
  - Files with no block, or with a clean block, print nothing.
  - The line prints once per refresh, so once per upgrade. Re-reading every
    rc file on every command would break the cheap-path rule.
- **Docs.** The CHANGELOG's 0.8.46 sentence "Anyone still on those releases
  now recovers by applying a style" is wrong for the rc block. The new entry
  corrects it, and the 0.8.46 sentence gets a short pointer to that
  correction.

### 6. One import line for `register` and the shim (new)

- One helper picks **what to import** by install kind:
  - Bootstrap: the manifest path.
  - Homebrew: the `opt/` path from `Get-HomebrewStableModuleRoot`.
  - Scoop and PSResourceGet: the module name.
- `register` and `Sync-ShellRuntime` both use it.
- **Each caller keeps its own quoting** (builder check, my call).
  - `register` keeps double quotes, which install.ps1's twin form and
    tests/PackageManager-Installs.Tests.ps1 assert. Users' existing
    `$PROFILE` blocks don't change.
  - The shim keeps single quotes with `''` escaping, so a `$` in the path
    stays literal.
- Register's Windows bootstrap form (the `$env:LOCALAPPDATA` literal) stays
  as it is.

### 7. Docs

The wiki's "Updating and Uninstalling" page currently says only that a new
PowerShell tab picks up an update. It gains:

- a zsh/bash line: the next `tstyles` command refreshes the copies, and new
  tabs use them from then on;
- the pre-0.8.21 note.

The `shell-init` help keeps its promise that tabs "come up in the applied
style", which becomes true.

## Testing and checks

- **Test-first, as in batches 1-3.** Every new test is shown failing against
  a copy of main and passing on the branch.
- **Runtime behaviour gets pty tests in real zsh and bash.** They cover:
  - a repeat `source` keeping the prompt with no second banner;
  - a stale tab fixed by re-applying the same style;
  - a quiet reload when only the prompt copy changed;
  - the wrapper re-sourcing a changed `tstyles.sh` from inside `tstyles`;
  - `alias cat=…` and a `cat` function not running.
- **The refresh, `shell-init` and the loader-block check get Pester tests.**
  They run on a sandboxed data root and rc files.
  - Fixtures: a stamp from an older version; a stamp from a newer version
    (no refresh); the same version with a different root (no refresh); a
    bootstrap commit change; no stamp; missing copies; a recorded style that
    is deleted or broken; and a reset before `shell-init` (nothing
    restored).
  - A test asserts the refresh creates no copy that was absent.
  - A test asserts the loader-block check writes no rc file.
- **The Homebrew shim is tested on a faked Homebrew layout**, using the
  `.package-manager` marker.
- **Live check on this Mac** in a throwaway HOME: `shell-init`, apply,
  `shell-remove`, `shell-init`, then a new zsh tab. Then a version bump in
  the stamp followed by any command.
- **Owed after the release:** a real Homebrew install running `shell-init`
  and then `tstyles current` from zsh. The tap's install test could take
  this step.

## Left to the builder

- The order of commits and how to split them. One PR is assumed, landing in
  the next release with batch 3.
- Where the running module's version comes from, and the exact helper
  names.
- The JSON shape of the stamp beyond the fields above.
- The wording of the new output lines, within the rules above: one line, it
  names the file or style, and success is otherwise silent.
