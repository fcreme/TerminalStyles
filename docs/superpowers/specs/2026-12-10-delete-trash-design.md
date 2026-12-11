# Delete and trash fixes (audit batch 9)

Status: approved 2026-12-10 ("yes"). Short design: audit items #18, #70 (its
first half) and #67 of the October audit, re-checked against main at 58e7b01.

## Intent

`tstyles delete` lists what it will do, asks, and moves the style to the trash,
which keeps it for 7 days. Three things should hold:

- **Tuned styles that show this style's background are named.** The screen
  says each one loses that background, or shows the bundled one instead. If
  one of them is the style in use, the delete applies it again, so Windows
  Terminal and WezTerm stop naming an image that is now in the trash.
- **The last line agrees with the ERASE lines above it.**
- **A trash date in the future is not believed.**

Non-goals:

- Keeping a tuned style's look by copying the image into it (see Approaches).
- Profiles or tabs that wear an affected tuned style but are not the style in
  use. The delete reconciles only the style in use, for the deleted style too.
- Applying anything again after `tstyles restore`.
- The second half of #70 (a matching tuned child told its colours change): main
  already prints "keeps its brightness and saturation" for it
  (lib/deletestyle.ps1:666).
- The existing re-apply of a revealed bundled style, which does not carry
  `-KeepPrompt` either. A follow-up, not this batch.
- Terminal.app `-NewWindow` profiles: the delete leaves them alone and says so.

## What is there today (main at 58e7b01)

- Every tuner save writes `tune.json` naming its base (lib/tune.ps1:327). A
  tuned style has no image of its own unless the user put one there.
  `Get-StyleBundledBackground` (lib/background.ps1:393) answers a style's image
  in order: a file in its own folder; for a tuned style, its base's answer,
  final (`Get-TunedBaseDir`, which finds the base by NAME through
  `Get-StyleDir`); the cache under its own name; a download under its own name.
- So a tuned style shows the image in its base's folder when there is one. The
  delete moves that folder to the trash. Afterwards:
  - if the name goes, `Get-TunedBaseDir` finds nothing, and the tuned style
    falls through to the cache and the download under its own name: for a
    name the user made up, no image;
  - if the name reverts to the bundled style (`RevealDir`), the tuned style
    shows the bundled style's image.
- `Show-StyleDeletePlan` names tuned styles only for their brightness and
  saturation. `Get-StyleTuneChild` skips one whose two numbers are both 0, so a
  style tuned only for font or opacity is not named at all. Nothing is said
  about backgrounds.
- An apply on Windows Terminal writes the resolved image's path into the
  profile's `backgroundImage` (lib/applystyle.ps1:873 and 980,
  lib/wtsettings.ps1:1205). WezTerm's module names the same path
  (`Get-WezTermBackgroundCandidates`). After the move, both name a file that is
  no longer there.
- In WezTerm's per-tab mode, `Apply-StyleDirect` makes the style it applies the
  default for new tabs (lib/applystyle.ps1:996-1001).
- #70: `Show-StyleDeletePlan` prints `ERASE <folder>` for each trash folder
  past its window, then always "Nothing of '<name>' is erased: tstyles restore
  <name> puts it back." When one of those folders is an older copy of the same
  name, the two lines disagree.
- #67: `Get-StyleTrashTimestamp` (lib/deletestyle.ps1:697) reads the stamp with
  InvariantCulture. Releases 0.8.20 to 0.8.23 wrote it in the current culture,
  and under th-TH (the Thai Buddhist calendar) that is the year 2569. Such a
  folder never expires, `tstyles trash` shows about 198,000 days left, and
  `tstyles restore` (newest first) picks it over a newer deletion of the name.

## Approaches

- **Tuned styles (#18).** Chosen: say what happens, and apply the style in use
  again after the move. Rejected: copying the image into each tuned style
  before the move. A delete would write into other styles' folders and
  duplicate an image (GIFs can be large) the user may have meant to get rid
  of, and `tstyles restore` already brings it back.
- **Future dates (#67).** Chosen: a stamp later than now plus one day is
  unreadable, and the folder's LastWriteTime is used, the existing fallback for
  a name with no stamp. Rejected: subtracting 543 years, which fixes one
  calendar only; a clock that was set wrong gives the same symptom. No lower
  bound: an early stamp only makes a folder expire sooner, and the delete lists
  every folder it will erase before anyone confirms.
- **The closing line (#70).** Chosen: change it only when a folder about to be
  erased is a copy of the same name, so the usual screen is unchanged.

## Decisions

### 1. Tuned styles that show this style's background (#18)

- **`Get-StyleBackgroundChild -StyleDir <dir> [-RevealDir <dir>]`**, new, in
  lib/deletestyle.ps1. It returns one row per affected style, in
  `Get-AvailableStyles` order: `[pscustomobject]@{ Name; Change }`, where
  Change is `'loses'` or `'switches'`. Unrolled, so callers wrap it in `@()`.
  - A style other than `<dir>` is affected exactly when the image it shows now,
    `Get-StyleBundledBackground -StyleDir <its dir> -NoFetch`, sits in a folder
    that is `<dir>` as the host filesystem compares them
    (`Test-SameStyleDirectory` on the image's parent folder). This asks the resolver instead of
    repeating its tiers. Only a style tuned from this one can show an image
    from this folder. A style tuned only for font or opacity counts too.
  - Change is `'switches'` when `-RevealDir` is given and the bundled style is
    not known to have no image: `Get-StyleBundledBackground -StyleDir
    <RevealDir> -NoInherit -NoFetch` returns a path, or `Test-StyleResolved
    -StyleDir <RevealDir> -NoInherit` is false (not downloaded yet: the next
    apply fetches it). Otherwise Change is `'loses'`.
  - Pure: it reads the disk, writes nothing, and never fetches.
- **The plan** (`Get-StyleDeletePlan`) gains these fields:
  - `BackgroundChildren`: `@(Get-StyleBackgroundChild -StyleDir $dir
    -RevealDir $plan.RevealDir)`, computed after `RevealDir`.
  - `ReapplyChild`: the name of the style in use when it is one of
    `BackgroundChildren`, else `$null`. "In use" is `Get-CurrentStyleName`,
    read before the move, as `WasActive` is. This never coincides with
    `WasActive`, which is about the deleted style itself. Set only on Windows
    Terminal and WezTerm (`Get-TerminalKind`), the two terminals whose settings
    name the image by its path. On Windows Terminal, set only when
    `Get-StyleDeleteHolder`, asked about the child (`-StyleName <child>`,
    `-ThemeScheme` from its theme.json, `-Target` as given), answers `'entry'`
    or `'defaults'`. On `'neither'` nothing on that target wears it, and on
    `'unknown'` settings.json cannot be read.
  - `ReapplyTarget`: `'defaults'` when that holder answer is `'defaults'`, else
    the delete's own `-Target`.
  - `ReapplyKeepPrompt`: true when `$script:TStylesCurrent` (current-style.ps1)
    does not exist. Then the style was applied with `-KeepPrompt` or has no
    prompt, and applying it again must not install one.
- **The screen** (`Show-StyleDeletePlan`). After the brightness and saturation
  lines, print one line per `BackgroundChildren` row, both in Yellow, because
  `tstyles restore` brings the image back:
  - loses: `  - '<child>' loses the background it shows from '<name>'`
  - switches: `  - '<child>' shows the bundled '<name>' background instead of
    the one from your '<name>'`

  Then, when `ReapplyChild` is set, also in Yellow:
  `  - RE-APPLY '<child>' now, because it is the style in use and its
  background changes`. In WezTerm's per-tab mode, where the delete rewrites the
  module instead (below), the line is `  - UPDATE WezTerm's tab module now,
  because '<child>' is this tab's style and its background changes`.
- **After the move** (`Invoke-TerminalStyleDelete`). Act only once the move has
  landed, after the existing `WasActive` and `WasDefault` branches. When
  `ReapplyChild` is set:
  - On Windows Terminal, and on WezTerm outside per-tab mode, run
    `Apply-StyleDirect -StyleName <child> -Target <ReapplyTarget>
    -KeepPrompt:<ReapplyKeepPrompt>`.
  - In WezTerm's per-tab mode (`$plan.PerTab`), run `Write-WezTermTabModule
    -DefaultStyle <name>` instead. `<name>` is the name in
    `Get-CurrentStyleRecord`, read after the existing branches, or `$null`
    when there is no record. This rewrites every style's look with the default
    for new tabs unchanged. `Apply-StyleDirect` would make the child that
    default. On `'failed'`, print two lines in Yellow: the `WasDefault`
    branch's `  Could not update WezTerm's module: <Get-WezTermModulePath>`,
    then `  Tabs wearing '<child>' still point at its old background, now in the
    trash, until it is writable.` This step is skipped when the `WasDefault`
    branch already rewrote the module: that write read every style's look
    again, the child's included. If it failed, only the second line is printed,
    since the first already was.

### 2. The closing line (#70, first half)

- The plan gains `ErasesOwnCopy`. It is true when a trash folder the delete
  will erase is a copy of this name: an entry of `Get-StyleTrashEntry` that is
  `Expired` and whose `StyleName -eq` the plan's Name, the comparison
  `tstyles restore` uses. What counts as expired, and the name without its
  stamp, stay in `Get-StyleTrashEntry`, with no second regex and no second
  date comparison.
- When `ErasesOwnCopy` is true, the closing line is, in Gray:
  `  - The '<name>' you are deleting now is not erased: tstyles restore <name>
  puts it back.` Otherwise it is unchanged.

### 3. Future trash dates (#67)

- `Get-StyleTrashTimestamp` gains `[datetime]$Now = (Get-Date)`. A stamp that
  parses but is later than `$Now.AddDays(1)` returns `-Fallback`, as a stamp
  that does not parse does.
- `Get-StyleTrashEntry` passes its own `-Now`, so the listing, the sweep and
  the plan use one clock. The writer is unchanged: it already stamps in
  InvariantCulture.

### Docs

- `tstyles help delete` (lib/help.ps1, delete topic). The sentence "names any
  style tuned from this one that loses its adjustments" also names one that
  loses "the background it shows from this one". Add a sentence: "On Windows Terminal and WezTerm, when the style in use was tuned
  from this one and its background changes, it is applied again."
- CHANGELOG `[Unreleased]` / `### Fixed`: one entry per fix. Each names the
  mechanism and what the user sees, in the surrounding prose style.

## Constraints

- Tests come first, and each new test fails on main before its fix.
- Sandboxing (CLAUDE.md): a test that reaches the delete's re-apply or module
  rewrite mocks `Apply-StyleDirect` and `Write-WezTermTabModule`, sandboxes the
  data root, and never touches a real settings.json, wezterm module or trash.
- Windows PowerShell 5.1: ASCII-only string literals in .ps1 files; no `??`,
  no ternary; mind `return ,$x` inside a caller's `@()`, member access on an
  empty array, and `-Skip:` decided at discovery.
- Every new line on the screen is a claim. Print each one exactly when the
  thing it says happens.

## Left to the builder

- Where the tests go. `tests/Delete-Style.Tests.ps1` has the harness and the
  tuned-child cases ("the prompt describes what will actually happen to a
  tuned child").
- Whether `ErasesOwnCopy` shares one `Get-StyleTrashEntry` read with
  `SweepTargets`.
- The CHANGELOG wording.
