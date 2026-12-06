# Reset and `tstyles current` from the tool's own records (audit batch 5)

Status: approved 2026-11-28 ("go"). Short design: four audit items (#22, #23,
#24, #25 of the October audit, re-checked against main at ae43297). One rule
changed while writing it up, and is marked below: the prompt rule in
Decision 2. Two more were tightened on 2026-12-06, before the build, and are
marked "Tightened": when a theme.json's colorScheme counts as proof (Decision
4), and what a delete's reset takes away (Decision 2). The final review
tightened more, marked "Tightened (final review, 2026-12-06)" in Decisions 2,
3 and 4.

## Intent

`tstyles reset` and `tstyles current` should answer from what this tool
recorded doing, not guess from names. Three things should hold:

- **`current` names the style you applied**, not a lookalike that sorts first.
- **Reset undoes what an apply did, and nothing it did for another profile.**
- **When reset changes nothing, it says where the style is** and gives the
  command that clears it.

Non-goals:

- Per-profile records. `current-style.json` stays one global "last applied"
  record.
- Reset clearing a colorScheme off `profiles.defaults` when one profile was
  named. That is still refused and pointed at `-Target defaults`, because it
  would restyle every profile.
- Remembering styles an update removed, beyond what the record says.

## What is there today (main at ae43297)

- `Get-CurrentStyleName` scans every style's `profile.ps1` against
  `current-style.ps1` with a case-insensitive `-eq`, and returns the first
  match in alphabetical order. It reads the record only when nothing matches.
- `Reset-StyleDirect` decides ownership by the profile's own colorScheme
  alone, through `Test-TerminalStylesSchemeName`: an installed folder name,
  the creator preview, or the one name delete passes.
  - It returns before its inherited-defaults notice.
  - On any target, it clears the record, deletes `current-style.ps1` and
    prints "Open a new tab to restore your default prompt."
- An apply writes `current-style.ps1` only for `defaults` or a profile that
  runs PowerShell. It writes the record on every apply.

## Approaches (for #22, how reset recognises a profile an older release styled)

- **A. Record-based proof (picked).** Reset also accepts these as proof:
  - the recorded style's name;
  - the colorScheme the recorded style's `theme.json` sets;
  - the colorScheme delete read from the style before moving it.

  The cost: suppose such an old style's colorScheme is a scheme the user also
  set by hand on another profile. Resetting that other profile then strips it.
  The rolling `settings.json.bak` keeps an undo.
- B. Message only. Refuse as today, but name the matching style and how to
  fix it. Rejected on its own: it leaves a profile carrying a style an update
  removed (halo) with no reset short of editing `settings.json` by hand. Its
  message is kept for when the record has moved on.
- C. Accept the colorScheme of *any* installed style's `theme.json`.
  Rejected: it widens A's hand-set-scheme risk from the one recorded style
  to every installed one.

## Decisions

1. **#25, `current` asks the record first.**
   - A recorded style that still resolves is the answer when
     `current-style.ps1` is absent, or byte-identical to that style's
     `profile.ps1`.
   - Otherwise the scan runs. It becomes a byte comparison, where it was a
     case-insensitive string `-eq`.
   - If the scan finds nothing, the recorded style is the answer if it
     resolves. This fallback is unchanged: a `tstyles update` that changed the
     style's `profile.ps1` lands here.
   - One byte-compare helper serves both the record check and the scan.
2. **#24, reset undoes only its own profile's part.**
   - **Prompt (changed from the approved wording).** The user approved "only
     for a PowerShell or `defaults` target". The rule is now: reset deletes
     `current-style.ps1` when, after the strip, no profile that runs
     PowerShell still carries a colorScheme of ours, and neither does
     `profiles.defaults`. It changed for two reasons:
     - Deleting the active style must take its prompt away, whatever profile
       the style sat on. `tests/Delete-Style.Tests.ps1` pins that with a
       profile that has no commandline, and the approved rule would have left
       the deleted style's prompt loading in every new shell.
     - Two PowerShell profiles can wear different styles. Resetting one would
       have deleted the prompt the other still wears.

     The audit's case still holds: resetting Ubuntu leaves PowerShell's
     prompt alone while PowerShell is styled.

     **Tightened:** the reset `tstyles delete` runs takes the prompt whatever
     else is styled, as it does today. Delete resets only the active style, so
     the loaded prompt is the deleted style's, and a second styled PowerShell
     profile must not keep it loading.

     **Tightened (final review, 2026-12-06):** on Windows Terminal delete
     removes the prompt itself, whatever its reset does, unless a bundled style
     of that name is re-applied. A reset that refused, or never ran, left the
     deleted style's prompt loading.

     **Tightened (final review, 2026-12-06):** reset also removes the prompt
     when it is the stripped style's, and no profile that runs PowerShell, and
     not `profiles.defaults`, still carries that colorScheme. Another styled
     profile kept the prompt of a style nothing wore. The prompt is the stripped
     style's when it is byte-identical to the `profile.ps1` of the folder the
     colorScheme names, or of the recorded style when the record vouches for
     that colorScheme. A profile whose own style has the very same prompt still
     keeps it.
   - **Record.** Reset clears it only when two things hold:
     - the record vouches for the stripped scheme, by its name or by its
       style's `theme.json` colorScheme;
     - no profile, and not `profiles.defaults`, still carries that scheme.

     **Tightened:** after a delete the recorded style is gone and its
     `theme.json` with it, so the colorScheme delete read counts as that
     style's when the record names the deleted style.

     **Tightened (final review, 2026-12-06):** reset also clears a Windows
     Terminal record when nothing in `settings.json` carries the recorded
     style's name or its `theme.json` colorScheme. A style that was recorded but
     wrote nothing stayed in `tstyles current`, and no reset could clear it.
   - **Messages.**
     - "Open a new tab to restore your default prompt." appears only when the
       file was removed.
     - A removal that fails says so.
     - A prompt that stays says which profile still wears a style.
3. **#23, a style inherited from `profiles.defaults`.** One function answers
   where the target's style lives: on its own entry, or on
   `profiles.defaults` when the entry sets no colorScheme.
   - **Defaults.** Reset changes nothing. It says the profile takes its style
     from `profiles.defaults`, names the scheme, and prints
     `tstyles reset -Target defaults`.
   - **The entry sets a colorScheme that is not ours, while defaults' is
     ours.** The refusal adds the same pointer.
   - **Delete asks the same function** while it plans. When the active style
     lives on `profiles.defaults`, delete resets `profiles.defaults` (or
     re-applies the bundled original there), and its consent screen says so.

     **Tightened (final review, 2026-12-06):** the plan finds where the style
     being deleted sits, and the consent screen and the delete both follow that
     answer. Delete promised resets that then refused, and stripped a style
     nobody deleted. A colorScheme is the style's when it is its name or its
     `theme.json` colorScheme, and it also has to be ours (Decision 4).
     - `entry`: the target's own colorScheme is the style's. Reset the target.
     - `defaults`: `profiles.defaults` carries it and the target's own entry
       does not, or the target is `defaults`. Reset `profiles.defaults`.
     - `neither`: settings.json was read and neither carries it. Reset no
       profile, leave the record, and say so on the consent screen.
     - `unknown`: settings.json could not be read, or no target could be worked
       out. Reset the target, as before.

     With a bundled style of that name, `defaults` re-applies it there, and the
     other three re-apply it to the target.
4. **#22, profiles styled by older releases.**
   - `Test-TerminalStylesSchemeName` takes a list of names the caller vouches
     for; today it takes one.
   - Reset passes:
     - delete's style name;
     - the colorScheme delete read from that style's `theme.json` before the
       move;
     - the record's name;
     - the colorScheme the recorded style's `theme.json` sets.
   - The apply side passes none, so its marker stays the durable folder-name
     rule.
   - **Tightened: a `theme.json` colorScheme vouches only for an apply that
     could have written it.** Since batch 3 an apply writes a colorScheme only
     when it names an installed style, and otherwise writes nothing to
     `settings.json`, but it still records the style. So a style whose
     `theme.json` says `Campbell`, applied by this release, changes nothing;
     trusting the record's `theme.json` would then let `tstyles reset`, or
     deleting that style, strip a profile the user set up by hand with
     Campbell. Records written from this release on carry
     `schemeByFolder: true`, and with one in place neither reset nor delete
     counts a `theme.json` colorScheme. The cost: re-applying such an old style
     with this release moves its profile from "reset works" to the refusal
     that names the style and the fix.

     **Tightened (final review, 2026-12-06):** it vouches only when all four
     hold:
     - there is a record, and it has no `schemeByFolder: true`;
     - the record's `terminal` is `WindowsTerminal`;
     - the record names that very style (for delete, the one being deleted);
     - settings.json's `schemes` defines a scheme of that name.

     No record, or one from another terminal, says nothing about Windows
     Terminal's settings.json, and trusting it stripped profiles set up by hand.
     The record's name, and the name of the style being deleted, need none of
     the four.
   - When reset still refuses, and an installed style's `theme.json` sets
     that colorScheme, the refusal names the style. It says to leave a
     colorScheme you chose yourself, and gives batch 3's fix for one the style
     put there: set colorScheme and `scheme.json`'s name to the folder name,
     apply it to that profile, then reset.

## Left to the builder

- Function names and where tests live.
- Message wording. Every message is a claim, true on every path that prints
  it.
- CHANGELOG entries under `[Unreleased]`.
- Where `tstyles help reset` and the wiki say reset "restores your own
  prompt", they must say when it does.
