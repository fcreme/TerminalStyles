## Scriptable / non-interactive

For dotfiles managers, CI, or anything that needs a one-shot apply (no
menu), there's a direct script:

```powershell
# apply.ps1 ships inside the module, whose location differs by install
# method (and changes with every update on a PSGallery install), so ask
# the module where it is rather than hard-coding a path. Ask the LOADED
# module first: a bootstrap install is not on PSModulePath, so
# Get-Module -ListAvailable cannot see it.
$ts = Get-Module TerminalStyles | Select-Object -First 1
if (-not $ts) {
    $ts = Get-Module -ListAvailable TerminalStyles | Sort-Object Version -Descending | Select-Object -First 1
}
# The last fallback is a Windows bootstrap install, in a session without the loader.
$base = if ($ts) { $ts.ModuleBase } else { Join-Path $env:LOCALAPPDATA 'TerminalStyles' }
pwsh -File (Join-Path $base 'apply.ps1') -Style umbrella -Target "PowerShell" -BackgroundImage "C:\img.gif"
```

`apply.ps1` is the flag-driven way to apply a style to Windows Terminal.
Like `tstyles <name>` there, it puts the style's scheme and theme into
`settings.json`, and, for a PowerShell profile or `defaults`, its prompt
into `current-style.ps1` (none with `-KeepPrompt`); it records the style
for `tstyles current`. It never edits `$PROFILE`: a new tab shows the
prompt when its `$PROFILE` imports TerminalStyles (the line in
[Install](Install.md#install), which `tstyles register` adds). Where `tstyles` rolls
one `settings.json.bak` and keeps one first copy, it takes a timestamped
`settings.json.bak-<timestamp>` before each change, keeping a full audit
trail of every run; the oldest of them is the first copy
([below](#recovering-from-a-bad-write-to-settingsjson)). See `apply.ps1 -?`
for the full parameter list.

It edits the `settings.json` of the Windows Terminal it runs in, as
`tstyles` does. Run outside one — from a scheduled task, say — on a machine
where more than one build has a `settings.json`, it cannot tell which you
mean and stops: pass `-SettingsPath`.

### Recovering from a bad write to `settings.json`

tstyles keeps two copies of the `settings.json` it edits, in the same
directory as that file — the one of the Windows Terminal you ran it in.

**The first copy, `settings.json.bak-<timestamp>`.** The first tstyles
command that changes `settings.json` copies the file beside it first, byte
for byte, and says so; Enter in the picker, and a save in the tuner or the
creator, copy the file as they found it, not their last preview. Opening
the picker, the tuner or the creator takes no copy, and neither does Esc.
tstyles takes only one: while any `settings.json.bak-*` file is in that
directory (one `apply.ps1` took counts), it takes no other, and it never
changes or deletes the one there. Taken before tstyles' first change, it keeps your own `colorScheme`,
`font.face` and JSONC comments as they were. If you updated from a version
that did not keep this copy, it was taken at your first change after
updating, so it may already hold a style you applied before, without the
comments that apply dropped.

**The rolling backup, `settings.json.bak`.** This one is overwritten: every
command that changes `settings.json` copies the file to it first, so it
holds the file from immediately before the **most recent** of these:

- `tstyles <name>`, `tstyles random` and `tstyles reset`;
- `tstyles font`, with a name or by Enter in its picker;
- saving in `tstyles tune` or `tstyles create`;
- Enter in the picker (`tstyles` with no arg) — the copy is of the file as
  the picker found it (or, if another tstyles command wrote the file while
  the picker was open, as that command left it), never of its last preview;
- `tstyles delete`, when the style it deletes is the one in use (it resets
  it, or applies the bundled style of that name again), or when the style in
  use was tuned from it and shows its background (it applies that style
  again).

Opening the picker, the tuner or the creator leaves it as it is, and so
does Esc in them. A font change or a tune after an apply is what this copy
gives back, not the file from before the apply. To put it back:

```powershell
# Stable's. Preview and Canary keep theirs in their own package folders under
# Packages (Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe,
# Microsoft.WindowsTerminalCanary_8wekyb3d8bbwe), an unpackaged build under
# "$env:LOCALAPPDATA\Microsoft\Windows Terminal", and a portable one in the
# settings folder beside WindowsTerminal.exe.
$wt = "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json"
Copy-Item "$wt.bak" $wt -Force
```

To put the first copy back instead — which also undoes every change made to
the file since it was taken, yours included:

```powershell
# $wt as above. The oldest copy, by the timestamp in its name. Names an older
# apply.ps1 stamped under a non-Gregorian calendar sort out of place (ar-SA and
# fa-IR first, th-TH last): if the name it says is not the oldest, put that one
# back the same way.
$first = Get-ChildItem "$wt.bak-*" | Sort-Object Name | Select-Object -First 1
if ($first) { Copy-Item -LiteralPath $first.FullName -Destination $wt -Force; "Put back $($first.Name)." }
else { "There is no settings.json.bak-* copy beside $wt." }
```

Windows Terminal's Settings → Open JSON file opens the one in use, and
`tstyles <name>`, `random`, `reset` and `font` print the backup's path as
they take it (`Backed up settings to: ...`), and the first copy's when they
take that
(`Kept a copy of settings.json as it was before this change: ...`); Enter
in the picker says the first copy's line too, once its screen has cleared,
but not the backup's path. If the write itself then fails — a read-only `settings.json`, or one another
program has locked — the command stops at `Could not write <path>: <reason>`.
It prints no success line and leaves the style record and your prompt as
they were; the `.bak` it has just taken is a copy of the file as it still
is.

`tstyles reset` is not a substitute: it removes the keys a style may set,
a value you set yourself for one of them included, and it cannot put back
what the style overwrote — your own `colorScheme`, your `font.face`, or the
JSONC comments a successful apply drops when it re-serializes the file. It
keeps a background image TerminalStyles did not install, unless a
`tstyles create` preview left it there. It keeps an empty `backgroundImage`
too, because it is not an image TerminalStyles installed. The two copies
are the route back to the rest: the `.bak` until the next command that
writes the file, and the first copy for as long as you keep it.

The picker and the tuner do not need either copy to undo a preview: Esc
puts back the exact bytes they found — unless `settings.json` cannot be
written at that moment, when it says so instead of "Reverted." and prints
the `Copy-Item` that puts back the copy of the file they keep in the data
root. If one ends without Enter or Esc — the tab is closed, or the process
is killed — that copy is still in the data root, and the next tstyles
command that writes `settings.json` puts that file back before it reads it
or rolls the `.bak`, and says so. If `settings.json` has changed since, it
is left as it is, and the file the picker found is moved beside it as
`settings.json.preview-<timestamp>`.

`tstyles create` previews through the same kind of session, with the same
recovery after a closed tab. Its Esc says "Cancelled. Your terminal is back
as it was." only when the file it found went back (or nothing had been
written); when it cannot be put back, it says so and prints the same
`Copy-Item`. Its save takes the preview out before it applies the new style.

If `settings.json` changes while the picker or the tuner is open — Windows
Terminal's Settings UI saves it, or another tstyles command writes it — no
further preview is written into it. Esc then takes the preview back out of
the file as it is now instead of putting the old file back, and Enter merges
the chosen style into it as `tstyles <name>` would; the tuner's save takes
its preview out before it applies. The change stays, except where the style
you chose sets the same key; a value the preview set that was changed again
is left as it is, and named. A colour scheme the preview added stays if a
profile uses it by then, such as one you set to it by hand meanwhile, so
that profile keeps its colours; Esc names the profiles that use it. A
profile renamed meanwhile is still found by its guid: Esc takes the preview
off it under its new name, and Enter, the tuner's save and the creator's save
style it under that name. One with no guid, or with a guid that another
profile also had in the file as the picker or the tuner found it, is found
by its name only. If Enter or a save cannot find the profile, or a style
applied by its name would now land on another profile, it applies nothing
and says why; a save also says where the style is saved and how to apply
it. When two or more profiles carry the guid it is looked up by, nothing
tells which of them the preview was written to, so none of it is taken out:
Esc and the put-back after such an Enter leave `settings.json` as it is,
and so do the tuner's and the creator's saves, which apply nothing; each
names those profiles. When the profile
is not found at all, the rest of the preview is taken out, and the output
says that nothing was taken off that profile. If you want a full history of
changes rather than just "undo the most recent write", use `apply.ps1` — it
keeps a timestamped backup per run.

**VS Code** keeps its own copy. The first write of a style into a VS
Code-family `settings.json` that already has content copies the file beside
it as `settings.json.bak-<timestamp>`, taken before any TerminalStyles key was
in it. Try `tstyles reset` from that editor's terminal first; the copy is the
way back from anything a reset cannot fix, and restoring it also undoes any
edit you made to the file since it was taken:

```powershell
# Stable VS Code on macOS. The folder follows the editor's name -- Code - Insiders,
# VSCodium, Cursor or Windsurf in place of Code -- and sits under "$env:APPDATA"
# on Windows and ~/.config on Linux.
$vs = "$HOME/Library/Application Support/Code/User/settings.json"
Copy-Item "$vs.bak-<timestamp>" $vs -Force
```
