# Windows Terminal settings.json: keep a copy of the user's original (audit batch 1)

Short design. Findings s04-1, s04-2, l10-4, l10-8 and s04-11 from the
2026-12-21 audit (`.claude/audit-2026-12-21/report.md`, batch 1). Approved in
chat on 2026-12-22.

## Why

Windows Terminal's `settings.json` is a file the user owns, and the only copy
TerminalStyles keeps of it is one rolling `settings.json.bak` that every write
overwrites. Opening the picker, the tuner or `tstyles create` overwrites it as
well, even when Esc then changes nothing. After `tstyles eva`, a browse in the
picker and a `tstyles reset`, nothing TerminalStyles kept still holds the
user's own colour scheme, font or JSONC comments. Every other user-owned file
(rc files, `$PROFILE`, VS Code's `settings.json`) gets a first-touch copy;
this one does not.

## Goals

1. A copy of `settings.json` that TerminalStyles takes once, before it first
   changes the file, and never changes or deletes. It says when it takes one.
2. `settings.json.bak` changes only when a command changes the file. Opening
   the picker, the tuner or the creator no longer touches it, and neither does
   Esc. Enter in the picker saves the file as the picker found it, byte for
   byte.
3. The command printed after a failed undo pastes correctly for a path with a
   curly apostrophe (U+2018 to U+201B).
4. The docs say what the code does: comments are lost on every write; every
   command that rolls `.bak` is named, `delete` and the font picker's Enter
   included; the first copy is named; the uninstall's advice to restore a
   `settings.json.bak-*` copy points at a file that now exists.

## Non-goals

- `Save-FirstTouchBackup` (rc files, `$PROFILE`, VS Code) is untouched: audit
  batch 4 changes it.
- `apply.ps1` is untouched. Its own `settings.json.bak-<timestamp>` copies
  count as a first copy already there.
- No change to what a write puts in `settings.json`; comments are still
  dropped. This batch documents it and keeps a copy that has them.

## Approaches

- **How to tell a first touch.** The audit suggested a record in the data root
  keyed by the settings path. Chosen instead (approved in chat): take the copy
  unless a `settings.json.bak-*` file is already beside `settings.json`. No
  state to lose with the data root, it counts `apply.ps1`'s copies, and a user
  who deletes the copy gets a new one at the next change.
- **When the picker, tuner and creator take it.** At their first preview write,
  or as they open. Chosen: as they open, where they roll `.bak` today. Their
  frames decide every note before the key loop so the frame height never
  changes, and a note that appeared mid-session would break that. A copy taken
  by a session that then writes nothing is harmless, and only happens once.
- **Where the picker's Enter gets the file it found.** A byte buffer captured
  at open, or the session's existing copy. Chosen: the session's copy (the
  record's `.original` in `<DataRoot>/.preview-records`). `Write-FilePreview`
  already copies it byte for byte before its first write, and it is on disk
  until the record goes.

## Design

1. **`Save-WTSettingsKeptCopy -Path`** (lib/wtsettings.ps1) returns
   `@{ Status = taken | exists | none | failed; Path; Reason }` and never
   throws. `exists`: a file whose name starts `settings.json.bak-` (ordinal,
   case-insensitive) is beside it. `none`: no `settings.json`. Otherwise it
   copies the file to a temporary name that does not match that prefix, then
   moves it to `settings.json.bak-<yyyyMMdd-HHmmss>`, the stamp formatted with
   the invariant culture. An interrupted copy therefore never leaves a
   truncated file that would block every later copy.
2. **Every committed write takes it.** `Save-SettingsBackup` calls it before
   it rolls `.bak`, once the target is known to be valid. That covers apply,
   random, reset, font (by name or picker Enter), delete, and the tuner's and
   creator's saves, which apply through `Apply-StyleDirect`. Reset is not
   exempt: a user updating from an older version may reset first.
   `Save-SettingsBackup -From <file>` rolls `.bak` from that file instead and
   takes no first copy; it exists for the picker's Enter.
3. **The picker, tuner and creator take it as they open**, in place of the
   `.bak` roll, and paint the result in their frame where the backup-failure
   note was.
4. **The picker's Enter rolls `.bak`.** `Complete-FilePreview -BeforeChange
   {param($From) ...}` calls the block once, before it writes and before the
   record goes, when the file the commit leaves differs from the file the
   session found. `$From` is the session's copy while its record is this
   session's, else `settings.json` itself, read before the write. A throw from
   the block is caught into the result's `BackupReason`, and the commit goes
   on, as a failed `.bak` always has. `Show-FilePreviewResult` says it, below
   the screen clear. The picker passes the block from Enter and from its
   finally.
5. **A failed undo points at the session's copy.** With no `.bak` taken at
   open, "the copy it took when it opened is settings.json.bak" would be
   false. `Show-SettingsRestoreFailure -FoundCopy <path>` names the session's
   copy (`Get-FilePreviewFoundCopy`) and prints the `Copy-Item` that puts it
   back, quoted with `CodeGeneration.EscapeSingleQuotedStringContent`.
6. **Docs:** the recovery section of Scripting-and-Recovery (both copies, the
   full list of commands that roll `.bak`, the failed undo), Known-Limitations
   (l10-4's wording), the FAQ, Updating-and-Uninstalling, the uninstall's
   closing line, and the CHANGELOG.

## Messages

- Committed write, copy taken (Gray):
  `Kept a copy of settings.json as it was before this change: <path> (tstyles never changes or deletes it)`
- Committed write, copy failed (Yellow):
  `Warning: could not keep a copy of settings.json before this change (<reason>); tstyles tries again the next time it writes the file.`
- In a frame, taken: `  Kept a copy of settings.json as the <picker|tuner|creator> found it, beside it: <file name>`
- In a frame, failed: `  ! Could not keep a copy of settings.json as the <picker|tuner|creator> found it (<reason>)`
- Picker Enter, `.bak` failed (Yellow): `Get-BackupFailureNote -InFrame`'s
  sentence, which reads as a standing state.
- Failed undo, with a copy: `The <by> kept a copy of the file as it found it, at <path>. To put that back:`,
  then the `Copy-Item` line, then `The next tstyles command that writes settings.json puts it back too.`
  With none: `And the <by> kept no copy of the file as it found it.`

No message calls the first copy "the original": for a user updating from an
older version it holds the file as it was at their first change after the
update.

## Left to the builder

Nothing that changes behaviour. Test layout and helper names follow the plan.

## Addendum, 2026-12-23: after the final review

The whole-branch review changed four things this design had decided. The
code and the docs follow this section where it and the sections above
disagree.

- **The first copy is taken at the first change that commits, not as the
  picker, the tuner and the creator open.** Taken at open, it was a new file
  for an Esc that changed nothing, it could be another tab's live preview
  (nothing checks whether a session is still open), it was older than the
  first change, so hand edits made in between were never in it, and its note
  painted in the frame wrapped at common widths. Save-SettingsBackup takes
  it with the .bak. The picker's Enter takes it from the session's copy of
  the file as found (-From) and says it after its screen clear: -Quiet fills
  a -Report hashtable, Complete-FilePreview hands its result to the hook,
  and Show-FilePreviewBackupNote prints it. The tuner's and the creator's
  saves take it from the same copy, before their save puts the file back
  (Save-WTSettingsSessionKeptCopy): in a file that changed while they were
  open, that put-back writes the file re-serialized and deletes the
  session's copy, so a copy Apply-StyleDirect took after it would not be
  the file they found. The three frame notes and
  Get-WTSettingsKeptCopyNote -By are gone; one printer says the line
  everywhere (Write-WTSettingsKeptCopyNote).
- **tstyles takes no preview as the first copy.** Save-WTSettingsKeptCopy
  refuses a source whose text is one of a recorded session's previews and is
  not the file that session found (Test-FilePreviewHoldsPreview, shared with
  the recovery); the next write tries again. apply.ps1's own copy before
  each run does not check (deferred).
- **The picker's Enter puts back another session's record first**, as every
  other writer of settings.json does (Recovered on its result), so when that
  put-back can be written its backups and its pick are not laid over another
  tab's preview. The commit is 'merged' ("the change is kept") only when the
  file it lands on is not the one the session found, and the picker says an
  open-time put-back that failed again only while it still stands
  (Get-FilePreviewStandingRecovery).
- **apply.ps1 is no longer left alone** (Non-goals): it overwrote a copy
  taken in the same second and stamped in the current culture's calendar,
  and its copies count as the first copy. It and the first copy now share
  one writer, Copy-WTSettingsToStampedName (temporary name, then a move
  that never replaces; -1, -2 on a taken name; invariant stamp).

The messages say what the copy is for a user who updated (the file at the
first change after updating, which may hold a style) and that restoring it
also undoes every change made to the file since; uninstall's closing lines
no longer promise "its default look".
