## Updating

```powershell
tstyles update
```

`tstyles update` detects how the module was installed and delegates:

- **PSGallery (`Install-PSResource` or `Install-Module`)** → runs
  `Update-PSResource -Name TerminalStyles -TrustRepository`, or
  `Update-Module -Name TerminalStyles -Force` where PSResourceGet is not
  installed (Windows PowerShell 5.1 ships without it).
- **Bootstrap (`iwr | iex`)** → re-runs the bootstrap one-liner.

After an update in a PowerShell session, open a new tab (or run `Import-Module TerminalStyles -Force -DisableNameChecking`) for the new version to take effect.
From zsh or bash there is nothing to reload: each `tstyles` command runs in a fresh PowerShell, so the next one already uses the new version.

zsh and bash also run copies of the runtime and your style's prompt that `tstyles` keeps in its data folder. After an update by any route (`tstyles update`, `brew upgrade`, `scoop update`, `Update-PSResource`), the next `tstyles` command brings them up to the new release, and new zsh/bash tabs use them from then on. The zsh or bash tab you run it in picks them up too; another tab you already had open does at the next style you apply in it, or when you source its rc file again. This only rewrites copies you already have: it does not turn on the zsh/bash loader or bring back a prompt you chose to keep. If a copy cannot be written, `tstyles` says so and tries again at the next command.

The first update from 0.10.0 or earlier can need one more step:

- **On Homebrew, or from a release older than 0.8.21**, run any `tstyles` command once in a new PowerShell tab after upgrading. The old zsh/bash `tstyles` never gets as far as refreshing itself: on Homebrew it cannot find the module, and before 0.8.21 it is pinned to an old module folder.
- **In a zsh or bash tab that was already open**, source its rc file, or open a new tab. Its `tstyles` is the old one, which does not reload itself.

### How the update check works

`tstyles` issues at most one unauthenticated HTTP GET per 24 hours per
machine, with a 2-second timeout, asking for whatever `tstyles update`
would fetch:

- **PSGallery** → the PowerShell Gallery's feed
  (`www.powershellgallery.com/api/v2`) for the newest stable
  TerminalStyles, compared with the newest version installed on your
  module path. Nothing is asked when no installed copy can be found.
- **Bootstrap** → `api.github.com/repos/fcreme/TerminalStyles/commits/main`,
  comparing the returned commit SHA against the one recorded at install
  time in `%LOCALAPPDATA%\TerminalStyles\.installed-sha`.

When something newer is out, the picker, the tuner, `list`, `current`,
`random`, applying a style, `reset`, and `delete` when it resets or
re-applies a style print
`Update available (<installed> -> <latest>). Run: tstyles update`.
When the shell or program running `tstyles` captures its output —
`x=$(tstyles current)`, a pipe or redirect in zsh or bash, a script
running `pwsh -c` — it neither asks nor prints, and leaves the check to
the next command you see. Inside PowerShell the notice goes to the
screen, never into a pipe or a `>` redirect.

The 24h throttle is tracked in `.last-update-check` in your data dir
(`%LOCALAPPDATA%\TerminalStyles` on Windows) and applies even on
failure, so an offline machine pays the timeout once a day rather than
on every command. No authentication, no payload sent, no analytics; the
request identifies itself only as `TerminalStyles-UpdateCheck`.

## Uninstalling

```powershell
tstyles uninstall
```

`tstyles uninstall` detects how the module was installed and delegates:

- **PSGallery** → runs `Uninstall-PSResource -Name TerminalStyles`, or
  `Uninstall-Module -Name TerminalStyles -AllVersions` where PSResourceGet
  is not installed (Windows PowerShell 5.1 ships without it), and strips
  the `Import-Module` loader from your `$PROFILE`.
- **Bootstrap** → removes the install-managed files from
  `%LOCALAPPDATA%\TerminalStyles\` (script files, bundled styles) and
  strips the loader.

The confirmation lists every file it is about to edit by name — each
`$PROFILE` that carries a block, each shell rc file that actually carries one,
each VS Code-family `settings.json` a style was saved to, and the
generated WezTerm style module, which it deletes (when that was the per-tab
module, WezTerm windows already open keep their look until you close them or
restart WezTerm, and it says so; with `-DeleteData` they drop their background
image the next time WezTerm reloads its config, since its file goes with the
data folder). A `$PROFILE` it will not change although it may hold the
loader — a block hand-edited down to a stray `BEGIN`, or a file it cannot
read — is listed under "Leave as they are:" with the reason. If it cannot
strip one (a read-only profile, or that stray `BEGIN`, also one left beside a
block it did take out), it names that file at the end instead of closing on
"TerminalStyles uninstalled." The same goes for
anything else it could not remove — a copy of the module still installed,
an install file, the WezTerm module, or what `-DeleteData` could not delete:
each is checked after the attempt and named at the end with what finishes
the job, and "TerminalStyles uninstalled." is printed only when none of them
is left. For a PSGallery install, module copies are looked for on the module
path of the PowerShell running the uninstall and, on Windows, in the other
engine's per-user module folder too: PowerShell 7 and Windows PowerShell 5.1
each keep their own, so a copy installed from one is out of the other's reach,
and is named with the command to run in that engine.

A line you added yourself that imports TerminalStyles, such as the
`Import-Module TerminalStyles` the PowerShell Gallery instructions suggest, is
not uninstall's to remove. It looks for one in each engine's `$PROFILE` and in
its `profile.ps1` (`$PROFILE.CurrentUserAllHosts`), outside the loader block:
an `Import-Module` or `ipmo` line, `using module` or `#Requires -Modules`
naming TerminalStyles. Each is named by file and line in the confirmation, and
again at the end at its line number after the block came out, and left in
place for you to delete. Once the module is gone, every new pwsh tab shows a
red error until you do, and the end says so when no copy of the module is left;
with another copy still installed it says to delete the line if you no longer
want it. "Open a new pwsh tab to confirm the loader is gone." is printed only
when no such line, unread `$PROFILE` or leftover block is left.

Uninstall removes the copy that is loaded (a Scoop or Homebrew copy is left to
that package manager, and its uninstall command is named at the end), and looks
for a second copy installed another way: a bootstrap install beside a PSGallery
one, either way round, or any other copy beside a Scoop or Homebrew one. It
leaves that copy alone, and names it in the confirmation and again at the end,
with the command that removes it (for a bootstrap copy,
`Import-Module '<data dir>/TerminalStyles.psd1' -Force -DisableNameChecking; tstyles uninstall`).
The one exception is `-DeleteData`, which deletes a bootstrap copy with the
data folder it is in, and the confirmation says so in red. A module copy a
PSGallery uninstall could not remove is named with its own remover too: a
Scoop or Homebrew copy with that package manager's uninstall. The Terminal.app
profiles `-NewWindow` imported are named in both places as well, and left in
Terminal.app: delete them in Terminal > Settings > Profiles if you no longer
want them. Their background images can go with the uninstall, and do with
`-DeleteData`, so they then show none.

**Either path preserves your user state by default** — your active
style (`current-style.ps1`), update-check throttle, and cached
background images stay at `%LOCALAPPDATA%\TerminalStyles\`. You can
reinstall (either path) and pick up where you left off.

To also remove the user state, pass `-DeleteData`:

```powershell
tstyles uninstall -DeleteData
```

Neither path modifies Windows Terminal's `settings.json` — your
current color scheme / cursor / background stays whatever it was
last set to.

VS Code is the exception. A style saved into a VS Code-family
editor's `settings.json` is taken back out, from its record, for
every editor that has one — the confirmation names each file first,
and a key you changed by hand since is left alone. If a style cannot
be taken out, or the record of what was saved cannot be read,
uninstall says so at the end rather than reporting a clean
uninstall.

To undo what tstyles changed in your Windows Terminal's `settings.json`,
either restore the first copy tstyles kept of it, the
`settings.json.bak-<timestamp>` file in the folder that holds it
(`%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\`
for Stable), if there is one, or open WT Settings → "Open JSON file" and edit
by hand. That copy is the file from before tstyles first changed it, or from
before your first change after updating if you used a version that did not
keep it, so it may already hold a style; restoring it also undoes every
change made to the file since, yours included. See
[Recovering from a bad write to `settings.json`](Scripting-and-Recovery.md#recovering-from-a-bad-write-to-settingsjson).
