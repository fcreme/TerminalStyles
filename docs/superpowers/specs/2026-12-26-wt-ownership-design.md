# Windows Terminal: reset and apply keep what is the user's (audit batch 2)

This batch fixes five findings of the 2026-12-21 audit (`.claude/audit-2026-12-21/report.md`):

- s03-2: reset deletes a profile's own background.
- s03-1: scheme names are compared ignoring case.
- s04-3: an image offered where theme.json takes none deletes the user's image.
- s04-10: an apply clears the image on `profiles.defaults` without saying so.
- s04-8: Esc deletes a scheme that is in use, and the undo finds its target by name only.

The traces and the critique are in `.claude/audit-2026-12-21/batch-02-understand.json`. A label C<n> is the critique's nth contradiction and M<n> its nth missed item, counted from 1. Line numbers are from branch `fix/wt-ownership` at 2273793 (main with PR #199, batch 1).

The maintainer asked what I recommend for the record question, and I recommended approach (b). This design is written on (b) and goes to the maintainer for approval. Decisions 2 to 9 are my calls.

## Why

What a user loses today:

- **Their own background, on reset (s03-2).**
  - Reset removes all 13 keys in `$script:TStylesThemeFields` (tstyles.ps1:308-312), whatever their value (applystyle.ps1:2120-2127). A photo or `desktopWallpaper` the user set goes, with its opacity, stretch mode and alignment.
  - Reset also deletes the user's own font, opacity or padding where the style's theme.json did not set them, and it cannot bring back the values a style replaced.
  - Yet applystyle.ps1:2104 and Using-tstyles.md:238-239 say the user's own settings are left alone, and help.ps1:146-148 says reset strips only what "a style added".
- **Their own colour scheme (s03-1).** PowerShell's `-eq`, `-ne`, `-contains` and `@{}` ignore case.
  - Applying the bundled `forest` deletes the user's own `Forest` scheme (wtsettings.ps1:1424).
  - With no record, reset takes a profile on `Forest` for the style's (applystyle.ps1:1769-1772), strips it, and sweeps the scheme away (:2195).
- **Their image, given to a style that cannot show one (s04-3).**
  - An image is offered when the style ships `background.*` or when `-BackgroundImage <path>` is given. The merge then strips the entry's four background keys (wtsettings.ps1:1480-1481, :1510-1515) and writes back only the background keys theme.json declares (:1542-1551, :1568-1572). With no `backgroundImage` among them, the user's image is gone and nothing replaces it, and a declared opacity or stretch mode is written over the user's.
  - apply.ps1 asks for an image it will not write (:191-212).
- **Every other profile's image, unsaid (s04-10).** A style with no picture, applied to one profile, clears tstyles' picture off `profiles.defaults` (wtsettings.ps1:1529-1535), so every profile that inherits it loses it. Reset says so (applystyle.ps1:2269-2275); no apply does.
- **A scheme another profile now uses (s04-8).**
  - Suppose settings.json changes while the picker, tuner or creator is open, and another profile starts wearing the previewed scheme. Esc deletes the scheme (wtsettings.ps1:1336-1340), and that profile falls back to the default colours. The screen says "The change is kept." (previewsession.ps1:577-583).
  - A profile renamed mid-session is looked up by name (wtsettings.ps1:1305-1310). The undo leaves the preview's keys on the renamed profile but removes the scheme they name (:1336-1340), so that profile falls back to the default colours, and Esc reports 'merged'. Enter takes that undo's text as its base, and its merge finds no profile and returns it unchanged (:1381-1383): Enter writes that state, and the picker prints "Style applied".

## Goals

1. Reset removes a background only when it is tstyles' (s03-2's rule), or when a `tstyles create` preview left it there, the one stated exception (T6). Every claim about reset says exactly what it removes, and where what it cannot restore may still be found.
2. One exact (ordinal) rule for scheme names, through one helper. It covers ownership and every lookup that adds, removes or counts a scheme.
3. An apply writes an offered image only where theme.json takes one, and names an offered image it did not write. It removes an image only when it is replacing it, when it was asked to, or when tstyles installed that image.
4. Every apply that commits to a profile, and clears the image tstyles put on the `profiles.defaults` it inherits from, says so, through one printer that reset shares. Delete's consent listing names the clear before it happens. An apply to `defaults` itself changes that block's image as its direct effect, so it needs no separate note. The picker's late commit, an error path, is the one exception (Non-goals).
5. Esc never deletes a scheme that a profile wears. The undo and Enter find a renamed profile by its guid.
6. Typed style names resolve to the folder's spelling before scheme names become exact.

## Non-goals

- **The per-profile record (approach a).** It is its own batch, T7. Until then, reset still deletes:
  - a value of the nine non-background keys that the user set before a style replaced it;
  - such a value that a hand-made theme.json never set;
  - a face set by `tstyles font` (M4).

  This batch says so plainly; it does not fix it.
- A user's own scheme with exactly the style's name is still replaced by the apply (M6). That is for T7.
- A literal local `backgroundImage` path in theme.json keeps today's behaviour: it is written only when an image is offered, in place of that image, and dropped silently otherwise. This batch only names the offered image it displaces (T4). The silent drop is audit finding s02-7 (batch 24), left to that batch.
- **The picker's late commit (tstyles.ps1:2754-2758)** stays without the defaults note (my call). It runs only after an error between Enter and the commit, keeps the preview on disk, and has no merge of its own to report on. Carrying each preview's report to it would be plumbing in the picker body, which no test can drive (tstyles.ps1:1686, :2407).
- Whether a profile-level `backgroundImage` override hides an inherited image. If it does, `profiles.defaults` would not need touching. This is decision 5's follow-up spike.
- `Resolve-WTProfileTarget` keeps matching profile names ignoring case (wtsettings.ps1:710, deliberate).

## Anti-goals

The batch fails, even with every test green, if any of these hold:

- A message, help line or wiki sentence on these paths is false afterwards. That includes "your own settings are left alone" and any claim that tstyles never replaces your schemes.
- A second copy of a rule appears: a second ownership test for images or schemes, a second name comparison, a second walk over wearers, or a second defaults sentence.
- Anything decides scheme ownership ignoring case, or reset gains a fallback that recognises case variants.
- The merge result carries a marker. Write-SettingsFile serialises the whole object, so the marker would end up in the user's file.
- A note fires where nothing happened. Examples: the defaults line when `profiles.defaults` was left alone (case C3), or "not applied" for an image that was written.
- A test can reach the real settings.json or the real data root, or a test passes while measuring nothing.

## Constraints

- **Engines.** Windows PowerShell 5.1 and pwsh 7.
  - BOM-less `.ps1` files stay ASCII: write `--` in strings, never a dash character.
  - No ternary, no `??`, no `?.`.
  - Settings text goes through `ConvertFrom-JsoncText`, because 5.1's `ConvertFrom-Json` rejects comments.
  - An ordinal table is `[hashtable]::new([StringComparer]::Ordinal)`, or a `Dictionary[string,object]` built with `StringComparer::Ordinal` (precedent: jsonctext.ps1:454-458).
- **CI.** Green on all four legs: pwsh 7, Windows PowerShell 5.1, macos-latest and ubuntu-latest.
- **Test sandboxing, as CLAUDE.md requires.**
  - `$script:TStylesDataRoot` and `$script:TStylesCurrent` sit under `$TestDrive`.
  - `Find-WTSettingsPath` is mocked to a file under `$TestDrive`.
  - `Confirm-Action` is mocked to refuse.
  - The background is either mocked (`Get-StyleBundledBackground`) or built under `$TestDrive`.
- **Test pitfalls.**
  - No `-Skip:` that reads a flag set in `BeforeAll`.
  - Exact text is checked with `-ceq` or `BeExactly`, never with `-match`.
  - Project lists with `ForEach-Object`.
  - Assert that every mock was invoked.
  - When a sentence is reworded, every test that matches its old words moves to the new ones. A `Should -Not -Match` on words that no longer exist passes while measuring nothing.
- **Name comparison.** Scheme names compare ordinally, through one helper. `-ceq` and `-ccontains` are culture-aware, not ordinal: they ignore a soft hyphen, and they treat precomposed and decomposed accents as equal. Test strings for these cases are built from `[char]` codes, so the test files stay ASCII.
- **One rule in one place.**
  - `Test-ManagedBackgroundPath` (wtsettings.ps1:157) stays the only proof that an image is tstyles'. The one stated exception is reset's `tstyles create` clause (T6): a creator preview leaves the user's own picture on a profile, and reset is the documented way to clear it (applystyle.ps1:1759-1762).
  - `Test-TerminalStylesSchemeName` (applystyle.ps1:1738-1773) stays the only proof that a scheme is tstyles'.
- **Messages are claims.** Every user-facing message changes in the commit that changes the behaviour. The CHANGELOG entry (under [Unreleased], Fixed) names the mechanism and the consequence.

## Approaches to the record question (decision 1)

**(a) A per-profile record.** Each apply records what it replaced and what it wrote, and reset restores from that record.

- For a user: the only approach that gives back a font, opacity or scheme that a style replaced.
- Cost: the biggest change, with eight open questions:
  - profiles styled before the record exists;
  - switching styles;
  - an unreadable record;
  - restoring versus removing;
  - `tstyles font`;
  - previews;
  - a settings.json synced between machines;
  - renamed profiles.
- It also adds a data-root file, which the bounded `uninstall -DeleteData` listing must name (lib/update.ps1:1921-1923).
- Every writer that forgets to record becomes a new divergence.

**(b) Rules, no record.** The background follows the ownership proof. The nine other keys are stripped as today. Every claim says so and points at the first copy that batch 1 keeps, `settings.json.bak-<timestamp>`.

- For a user: their own image and `desktopWallpaper` survive a reset. A value a style replaced still does not come back, but no message says it does.
- An image given with `-BackgroundImage <path>` is the user's own file. Reset keeps it, with the opacity, stretch mode and alignment the style wrote, and names it.

**(c) Equality.** Strip a non-background key only when its value equals what theme.json would write now.

- For a user: values from tuned or edited styles, and `tstyles font` faces, stay and are named.
- A user's own value that happens to equal the style's is still stripped.
- A style edited since the apply leaves its old values behind.
- Eight existing tests change: Reset-StyleDirect.Tests.ps1:155, :204 and :254; Reset-FromRecords.Tests.ps1:78; Delete-Style.Tests.ps1:829, :898 and :1020; Duplicate-ProfileNames.Tests.ps1:191.

**Recommendation.** The maintainer asked for my recommendation, and I recommended (b):

- It fixes the loss the finding measured, using the proof that already exists.
- It changes nothing else without saying so, and it makes every claim true.
- (a) deserves its own batch.
- (c) guesses ownership from values and is wrong in both directions.

This design is written on (b), for the maintainer to approve.

## Decisions 2-9

**2. One exact rule for scheme names, shared by apply and reset (my call).**
- `Test-TerminalStylesSchemeName` is also the apply's gate. A hand-made style whose colorScheme differs from its folder name only in case therefore writes nothing until it is fixed.
- scheme.json's name must equal the colorScheme exactly.
- lib/submit.ps1's lint calls the same helper.

Why: only an exact rule tells the user's `Forest` from the style's `forest`. Apply and reset must agree, or reset refuses what apply wrote. A scheme.json name that differs leaves the profile naming a scheme that is never defined, beside an orphan scheme (M2).

**3. Typed names resolve to the folder's spelling on entry (my call).** This applies to delete, apply.ps1, the tuner and submit, through `Get-ListedStyleName`. The typed name is kept only when no style is listed under it. This lands first, as T0.

Why: once names are exact, a typed `MINE` stops matching folder `Mine` wherever it is carried: into a record, a delete plan, or a tuner save, which writes both names from the save name (tune.ps1:406, :412). The dispatcher already resolves typed names (tstyles.ps1:1336).

**4. An offered image goes only where theme.json takes one (my call).** theme.json takes an offered image only through `{{BACKGROUND_IMAGE}}`. A literal local path is the style's own image and keeps today's behaviour.

Why: stripping and writing must be decided by the same fact, which is what theme.json will write. The decision is judged on the image the profile shows (its own, else the inherited one). That keeps clearing an inherited tstyles image, the case Background-Carryover.Tests.ps1:420 guards.

**5. Keep clearing tstyles' picture off `profiles.defaults`, and say so (my call).** Every apply that commits to a profile says so, through the printer reset uses. Delete's consent listing names the clear before it happens. The picker's late commit, an error path, is left out (Non-goals).

Why: the clear was a deliberate choice, recorded in 0.8.26 (CHANGELOG.md:1180-1182), because the alternative needs a per-profile override "this project cannot verify from macOS". Its fault is the silence, not the clear itself. The override question goes to a follow-up spike.

**6. One helper, `Get-WTSchemeWearer` (my call).** Reset's sweep and Esc's undo both use it.
- It reads a string `colorScheme`, Windows Terminal's `{light, dark}` object, and `unfocusedAppearance.colorScheme`.
- Reset's `$isWorn` is replaced, not copied.
- The undo finds its target by the original entry's guid when it has one, never falling back to the name, and by name otherwise. Enter does the same, or refuses.

Why: today only reset asks who wears a scheme, and it reads only a string colorScheme; Esc does not ask at all, which is s04-8. Giving Esc a walk of its own would make two walks over one question, and they would diverge. A rename keeps the guid.

**7. A `-Report` hashtable on `Merge-StyleIntoSettings` (my call).**
- Its keys are `BackgroundNotWritten` and `DefaultsBackgroundCleared`.
- `Get-StylePreviewJson` forwards it.
- This is the idiom batch 1 used for `Save-SettingsBackup -Report` (wtsettings.ps1:1094, :1103).

Why: a marker on the result would land in settings.json. Recomputing the answer afterwards would be a second rule, and resolving the background again can cost up to four serial 10-second fetches (terminals.ps1:943-944). The tests' oracle is a before/after comparison of `profiles.defaults`, not a second predicate.

**8. No fallback for case variants (my call).** After T1, reset refuses a profile in two cases, unless the record vouches for the name:
- a pre-fix apply styled it from a style whose names differ only in case;
- a case-variant folder now shadows its style (Get-AvailableStyles lists only one of the two, tstyles.ps1:988-989).

The refusal says that case counts and gives the way out. The CHANGELOG says so too.

Why: a fallback cannot tell a pre-fix `forest` from the user's own `Forest`, which is exactly the ambiguity s03-1 removes. Refusing changes nothing in the file.

**9. Reset's sentences change only where they would become false (my call).**
- "Reset <name> to its unstyled default." and delete's RESET lines stay when nothing was kept.
- Otherwise reset prints "Took the style off '<name>'." and one line naming what was left and why.

Why: the old sentences stay true in the common case. The tests that pin them (Reset-StyleDirect.Tests.ps1:482 and :495, and the Delete-Style.Tests.ps1 wording pins) keep measuring them.

## Design

The order is T0, T1, T2, T3, T4, T5, T6. T7 is its own batch. Each task's messages, docs and CHANGELOG entry go in the same commit as its behaviour.

### T0: typed names resolve to the folder's spelling

**After the change.** `tstyles delete MINE`, `apply.ps1 -Style MINE`, `tstyles submit MINE` and the tuner on `MINE` all act as `Mine`. For the tuner this covers Overwrite, and Save As to a name a listed style answers to. The record, the delete plan, the consent listing and a tuner save carry the listed spelling. Delete's re-apply of a tuned child resolves the recorded name the same way, so a record a pre-fix apply.ps1 wrote as `MINE` re-applies as `Mine`. Submit lints folder `Mine` against `Mine`, and its bundled and shadow lines name `Mine`. A name that no style is listed under is kept as typed, so today's errors stand.

**Touches.**
- lib/deletestyle.ps1: `Get-StyleDeletePlan` resolves the name before the plan is built (:421-435), and resolves the recorded `$current` (:485) before it becomes `ReapplyChild` (:542).
- apply.ps1: resolves after the lookup at :123, so :127, :254 and :295 follow.
- lib/tune.ps1: resolves after :1069-1080, for Overwrite (:1612, :1615) and for the Save As candidate (:1636-1643).
- lib/submit.ps1: `Invoke-TerminalStyleSubmit` resolves the name before `Get-StyleDir` (:522), so the lint (:55, :75, :258) and the bundled and shadow lines (:528-537) use the listed spelling. Today a correct `Mine` submitted as `MINE` is told to rename both names to `MINE`.
- `Get-ListedStyleName` (tstyles.ps1:992-1025) is reused unchanged, through a new `Resolve-TypedStyleName -Name <string>` beside it, which returns the listed spelling, or the typed name when no style is listed under it. Every entry point calls it.

**Texts.** No wording changes. CHANGELOG: these four entry points carried the typed spelling into the record, the save and submit's lint; they now resolve names as `tstyles <name>` does.

**Starts from these tests.**
- Child-engine harness from tests/Apply-PromptStep.Tests.ps1: HOME, LOCALAPPDATA and XDG_* sandboxed, settings.json under `$TestDrive`, and a user style `Mine` whose two names are both `Mine`. After `apply.ps1 -Style 'MINE' -Target PowerShell`, the name in current-style.json is `-ceq 'Mine'`. Today it is `MINE`.
- InModuleScope, with `Get-AvailableStyles` listing `Mine`: `Get-StyleDeletePlan -Name 'MINE'` returns a Name that is `-ceq 'Mine'`.
- `Resolve-TypedStyleName`, tested directly: `MINE` gives `Mine` when `Mine` is listed, and an unlisted name comes back as typed.
- The tuner cannot run under a test: it returns early when input or output is redirected (lib/tune.ps1:1112, :1131). Its two calls are pinned by reading its source, as its existing tests do (Tune-SaveReplacesAndChrome.Tests.ps1:269).
- Same setup: `Invoke-TerminalStyleSubmit -Name 'MINE'`, with its outward step mocked, lints with `-Name` `-ceq 'Mine'` and reports no name problem for a folder whose two names are `Mine`.

### T1: one exact rule for scheme names (after T0)

**After the change.**
- A colorScheme proves a style only when it is ordinal-equal to the folder name of a style tstyles lists (Get-AvailableStyles, as applystyle.ps1:1772 asks today), to a known (recorded) name, or to `tstyles create`.
- The apply writes nothing from theme.json unless its colorScheme passes that test and scheme.json's name equals the colorScheme exactly.
- The upsert replaces only a scheme with exactly the style's name, so `Forest` stays beside `forest`.
- Reset's sweep removes only a scheme with exactly that name, and only when `Get-WTSchemeWearer` finds nothing wearing it. A scheme worn through a `{light, dark}` object or through `unfocusedAppearance` is therefore kept too.
- The undo's scheme table becomes ordinal, in the same commit as the upsert (C7).
- These all compare exactly: delete's holder test, `Test-WTSchemeDefined`, `Get-WTStyledPromptProfile`, `Find-StyleBySchemeName` and `$recordVouches`.

**Touches.**
- lib/wtsettings.ps1: the gate (:323-331), the note (:385-386), the undo's table (:1326), its remover (:1337), the upsert (:1424).
- lib/applystyle.ps1:
  - comparisons at :1769, :1771, :1772, :1822, :1858, :1887 and :2218, and the `$isWorn` calls at :2192 and :2221, which move to `Get-WTSchemeWearer`;
  - `$isWorn` and the sweep, :2172-2196;
  - texts at :1941 and :2095-2104.
- lib/deletestyle.ps1: :410, :412.
- lib/submit.ps1: :55, :258.
- docs/wiki/Creating-a-Style.md: :35-37, :60-66.

**Introduces** (in lib/wtsettings.ps1, after `Get-WTProfileShape`):
- `Test-WTSchemeNameEqual -A <string> -B <string>` returns `[bool]`: `[string]::Equals(A, B, [StringComparison]::Ordinal)`. It returns `$false` when either name is null or empty.
- `Get-WTSchemesWithout -Schemes <object[]> -Name <string> [-KeepNull]` returns `object[]`: the list without every scheme whose name equals `-Name`, and without null entries unless `-KeepNull` is given. The upsert and the sweep use it as they filter today. The undo's remover passes `-KeepNull`, because Esc changes nothing in the user's current file beyond the preview.
- `Get-WTSchemeWearer -Settings <object> -Scheme <string[]>` returns `string[]`, one label per wearer: `profiles.defaults`, the profile's name, or `(unnamed profile)`.
  - It checks the defaults block and every profile, in all four shapes, via `Get-WTProfileShape`.
  - A profile wears a scheme when its `colorScheme` or its `unfocusedAppearance.colorScheme` names one of `-Scheme`, either as a string or inside a `{light, dark}` object.
  - It returns nothing for an empty `-Scheme`.
- `Select-StyleThemeFields` gains `[AllowNull()][string]$SchemeName`, which is scheme.json's name.
  - Both callers pass it: `Get-StyleSettingsPayload` reads it from the scheme.json it already checks (:435-440, passed at :448), and the merge passes it at :1402.
  - When the colorScheme passes but is not equal to `$SchemeName`, every key is held back with a new reason.
  - An omitted or null `-SchemeName` holds every key back too. The existing direct calls in tests/Select-StyleThemeFields.Tests.ps1 (:29, :44, :63, :84, :93) pass `-SchemeName` equal to their colorScheme, so each keeps measuring its own rule. Otherwise :89-96, which asserts only an absence, would pass while measuring nothing.

**Texts.**
- The tail of the existing reason (:385-386) becomes: ". Its colorScheme must name a style tstyles lists, spelled exactly, case included, which is how tstyles reset knows a profile is styled: set it, and the name in scheme.json, to '<folder>'." Here `<folder>` is the style's folder name, which T0 makes `-StyleName`. It says "lists", not "installed": a bundled style that a user folder hides is installed but not listed.
- The new reason's tail: ". Its colorScheme and the name in scheme.json must match, spelled exactly, case included: set both to '<folder>'."
- The refusal (applystyle.ps1:2092-2105). Every sentence must stay true in decision 8's cases, where tstyles did put the scheme there:
  - :2095 keeps its opening and ends "...which names no style tstyles lists, spelled exactly, case included." ("Not the name of a style folder" would be false when a user folder hides a bundled one.)
  - :2096 drops its general promise: "  The style '{0}' sets that colorScheme. If you chose it yourself, leave it: reset changes nothing on such a profile." Reset-FromRecords.Tests.ps1:133 pins it.
  - After :2098, one new line, printed only when `Get-WTSchemeWearer` finds no wearer of '<scheme>' other than this profile: "  The '<scheme>' scheme it leaves in settings.json is then unused: delete it by hand." (M5) When other profiles wear it, the line names them instead, and says to delete the scheme only after they are reset too.
  - :2100 becomes "  '{0}' carries no TerminalStyles style that reset can recognise -- nothing was changed." It keeps the words "carries no TerminalStyles style", so the tests that match them keep measuring it: Preview-Recovery-Writers.Tests.ps1:70; Reset-FromRecords.Tests.ps1:328, :334, :340 and :357; Delete-Style.Tests.ps1:1268, :1281 and :1346. Four of them assert the words are absent.
  - :2102 becomes "  Its colorScheme is '{0}', which names no style tstyles lists, spelled exactly, case included." Delete-Style.Tests.ps1:851 asserts the old words are absent; it moves to the new ones. When a bundled style is spelled exactly like the colorScheme, but a user folder whose name differs only in case hides it (tstyles.ps1:988-989), one more line: "  Your style '<listed>' hides the bundled '{0}': the two names differ only in case."
  - In the no-owner branch only, after :2102: when `Get-ListedStyleName` finds a listed style for the colorScheme that is not spelled exactly like it, one more line: "  The style '<listed>' differs from it only in case. If tstyles put it there, apply '<listed>' with -Target '<profile>', reset that profile, then delete the '{0}' scheme by hand." The delete-by-hand clause follows the wearer rule above. In the owner branch, :2097-2098 already give the way out that works there, fixing both names first: after T1, applying the owner as it is writes nothing.
    - It says "only in case" only when `[string]::Equals(<listed>, <scheme>, [StringComparison]::OrdinalIgnoreCase)` holds.
    - Get-ListedStyleName's two passes are culture-aware (tstyles.ps1:1022-1023), so they also match a soft hyphen or a decomposed accent. For those the line says the two names look alike but are spelled differently, with the same way out.
- :1941 adds "spelled exactly, case included".
- Creating-a-Style.md:60-66 states the rule as the gate applies it. For the catalogue, both names are the folder's (`tstyles submit` checks it). To apply at all, colorScheme must name a style tstyles lists, normally the folder's own name, spelled exactly, case included, and scheme.json's name must equal it exactly. Otherwise nothing from theme.json is written, and the apply says how to fix it. A copy of eva kept in folder `myeva` with both names `eva` still applies, on purpose (deletestyle.ps1:393-394).
- Creating-a-Style.md:35-37: a folder replaces a bundled style when its name is spelled exactly the same, case included. A folder whose name differs only in case also hides the bundled style, because the listing ignores case. Reset then refuses the profiles the bundled style styled, unless the style applied last was the bundled one: the record vouches for its name (applystyle.ps1:1871). help.ps1:276-277 stays as it is: deleting the folder still reveals the bundled style.
- CHANGELOG, mechanism: `-eq`, `-ne`, `-contains` and `@{}` ignore case; one ordinal helper replaces them.
- CHANGELOG, consequences:
  - reset no longer strips a profile on the user's `Forest`, or deletes that scheme;
  - the apply no longer deletes it;
  - the undo no longer treats the two names as one.
- CHANGELOG, costs stated plainly:
  - a hand-made style whose names differ from its folder's only in case writes nothing until it is fixed;
  - the tuner previews nothing for such a base style (M13);
  - reset refuses a profile styled under a case variant, and the way out leaves the old scheme to delete by hand.
- The CHANGELOG makes no claim that tstyles never replaces a user's scheme (M6).

**Starts from these tests.**
- tests/Reset-StyleDirect.Tests.ps1, on its sandboxed fixture (:17-53).
  - Setup: schemes `[Forest #123456, Campbell]`; PowerShell is `{colorScheme 'Forest', opacity 70, padding '8', font {face 'Consolas'}}`; there is no record.
  - After `Reset-StyleDirect -Target PowerShell`:
    - `Write-SettingsFile` was not invoked;
    - the file text is `BeExactly` the original;
    - no `.bak` or `.bak-*` file was created. The fixture's settings path is fixed (:28), and earlier tests in the same Describe leave a rolling `.bak` beside it (:86-92), so this test uses a settings file of its own under `$TestDrive`;
    - one captured line is `-ceq "  'PowerShell' carries no TerminalStyles style that reset can recognise -- nothing was changed."`;
    - one is `-ceq` the only-in-case line for `forest`, the bundled style that differs from `Forest` only in case;
    - no line is the owner branch's "  The style 'forest' sets that colorScheme...".
  - Control: the same profile with `forest` is stripped.
  - It fails today, at :1772.
- Companion tests:
  - Two merges keep exactly one `Forest` (canonically unchanged) beside exactly one `forest`.
  - The undo, with `Zed` in the original and `zed` in the preview, leaves exactly one `Zed`, and Undone `-ccontains 'schemes/zed'`.
  - New Select-StyleThemeFields rows (:72-81): a colorScheme that differs from the folder name only in case holds back every key; so does a differing scheme.json name.
  - `Get-StyleDeleteHolder -StyleName 'mine' -ThemeScheme 'mine' -Target 'PowerShell'`, with `Find-WTSettingsPath` mocked to a file under `$TestDrive`, no record and no folder spelled `Mine`, over a profile on `Mine`, returns `neither`. Control: `-StyleName 'Mine'` returns `entry`.
  - `Test-WTSchemeNameEqual` returns `$false` for `ab` against `a` + `[char]0x00AD` + `b`, and for precomposed against decomposed `é`. The submit lint rejects the soft-hyphen case.
  - A new tests/Get-WTSchemeWearer.Tests.ps1 covers each form and each shape.
  - A colorScheme that matches a listed style only through a soft hyphen (built from `[char]` codes) gets the look-alike line, not "only in case".
  - Decision 8's second case: a user folder `Forest` under the sandboxed data root hides the bundled `forest`. A profile on `forest`, with no record, is refused, and the hides line is printed.

### T2: Esc keeps a scheme another profile wears (after T1)

**After the change.**
- When the undo takes a preview out of a changed file, it first puts the target and defaults back.
- A scheme the preview added is then removed only if `Get-WTSchemeWearer` finds no wearer in the current text. Otherwise the preview's copy stays and is reported.
- Enter's changed path runs the same undo and then re-adds the scheme in its merge, so Enter's outcome does not change.

**Touches.**
- lib/wtsettings.ps1, `Undo-WTSettingsPreview`: its doc (:1238-1257), its delete branch (:1336-1340), its result (:1349-1353).
- lib/previewsession.ps1: the `Restore-FilePreview` result (:266) and its copy of the undo's lists (:297-305); `Show-FilePreviewResult`'s 'restore/merged' arm (:577-583).
- docs/wiki/Scripting-and-Recovery.md:135-144.

**Introduces.**
- The undo's result gains `Worn = @( @{ Scheme = <string>; By = <string[]> } )`.
- `Restore-FilePreview`'s result always carries `Worn`, with `@()` as the default.

**Texts.**
- Under 'restore/merged', one DarkGray line per kept scheme: "  Kept the colour scheme '<scheme>' the preview added: <wearers> use it now."
  - Names pass through `ConvertTo-VisibleText -SingleLine` and are joined with ", ".
  - The line has no tool word, so it reads right for the picker, the tuner and the creator.
- The wiki says Esc keeps a previewed scheme that another profile has started to use.
- A CHANGELOG entry.

**Starts from these tests.**
- tests/Undo-WTSettingsPreview.Tests.ps1, using the fixture's sandbox and probe style (:22-31) with an O of its own.
  - Setup: O has PowerShell `{a}` and Ubuntu `{b}`, both on Campbell (the fixture's O has only PowerShell). P is `Get-StylePreviewJson` of probe on PowerShell. C is P with Ubuntu on `probe`.
  - Assert:
    - exactly one `probe` remains, canonically equal to P's;
    - PowerShell is back on Campbell;
    - Ubuntu is still on `probe`;
    - Undone contains `colorScheme` and not `schemes/probe`;
    - Worn is one entry, with Scheme `probe` and By `Ubuntu`.
  - Control: C0, which is P plus `copyOnSelect`, removes `probe`.
- FilePreviewSession: Esc after an outside edit returns 'merged', with Worn naming `probe`, and the new line is printed.
- A By='creator' row in Creator-Preview.Tests.ps1:110-121, so its existing "no 'picker'" check covers the new line.

### T3: the undo and Enter find a renamed profile by guid

**After the change.**
- The undo resolves its target in the preview and current texts by the original entry's guid, when it has one, and otherwise by name. A profile renamed mid-session is put back, and a scheme that nothing wears any more is removed.
- The picker's Enter, now `Complete-PickerSettingsCommit`, passes that profile's current name to the merge. First it checks that `Resolve-WTProfileTarget`, the resolver the merge itself uses, picks the same profile (same guid) from that name.
  - If no profile carries the guid, or the resolver picks another profile from the new name (one that shares it ignoring case, or wins the tie-break), the `-Merge` block throws. The merge's own lookup stays the only one that decides where the style goes.
  - `Complete-FilePreview` then returns 'failed', and the picker prints its existing "Nothing was applied." with the reason. It never prints "Style applied" in this case.

**Touches.**
- lib/wtsettings.ps1: a new helper beside `Resolve-WTProfileTarget` (:634-752); the undo's lookup (:1305-1310).
- tstyles.ps1: Enter's commit (:2477-2482) moves into `Complete-PickerSettingsCommit` in lib/picker.ps1, and the picker calls it. The picker body cannot be driven by a test: it returns when input or output is redirected (tstyles.ps1:1686), and its key reader is the one seam not under test (:2407). The failed branch (:2484-2497) is reused as it is.
- Optionally, `Get-CurrentWTProfileName` (tstyles.ps1:548-558).
- docs/wiki/Scripting-and-Recovery.md:135-144.

**Introduces** `Find-WTProfileAgain -Original <object> -Current <object> -TargetName <string>`. It returns `Resolve-WTProfileTarget`'s result shape, for the profile in `-Current`:
- `defaults` resolves to the defaults block.
- Otherwise `-TargetName` is resolved in `-Original`, with the same tie-break.
- If that entry has a guid, the result is the one profile in `-Current` with that guid, never a profile that merely shares the name. Guids compare ignoring case, as at :730.
- With no guid, `-TargetName` is resolved in `-Current`, as today.
- `Ok = $false` when no profile in `-Current` carries the guid, or more than one does. Without a guid, the result is `Resolve-WTProfileTarget`'s, tie-break included, as today.

It also introduces `Complete-PickerSettingsCommit -Session <object> -BeforeChange <string> -StyleDir <string> -TargetName <string> -BackgroundImage <string> -BackgroundImageProvided <bool>`, in lib/picker.ps1. It returns `Complete-FilePreview`'s result. It holds the `Complete-FilePreview` call with its `-Merge` block, and T3's guid check inside that block. T4 adds the report.

**Texts.**
- The failed branch's reason: "the profile '<name>' was renamed or removed while the picker was open". The exact words are left to the builder.
- The wiki says a rename during a preview is followed by guid.
- CHANGELOG: the name-only lookup left the preview on a renamed profile, and printed "Style applied" after styling nothing.

**Starts from these tests** (in tests/Undo-WTSettingsPreview.Tests.ps1).
- C is P with PowerShell renamed to `PS7`, guid `{a}` kept. Control: in C, PS7 is still on `probe`. After the undo:
  - PS7 is on Campbell, with no opacity and with font face `Consolas`;
  - Undone contains `colorScheme`;
  - `probe` is gone.
- A second test: a profile with no guid is still found by name.
- A third test: `Complete-PickerSettingsCommit`, over a file whose target was renamed, either styles the renamed profile or returns 'failed'. It never returns 'merged' with the profile left unstyled.
- A fourth test, both ways: a rename to a name another profile already has, ignoring case. When the other profile wins the tie-break (it comes first, and `$env:WT_PROFILE_ID` names neither), Enter returns 'failed'. When the renamed profile wins, Enter styles it and returns 'merged'.

### T4: an image goes only where theme.json takes one

**After the change, in `Merge-StyleIntoSettings`.**
- `$offered` means an image is offered and is not empty.
- The background action is chosen in this order:
  1. `apply` when an image is offered and theme.json has a `backgroundImage`: the placeholder, which takes the offered image, or a literal local path, which is written in its place, as today;
  2. `remove` when `-BackgroundImage ''` was given;
  3. `remove` when the image the profile shows (its own, else the inherited one) is managed;
  4. otherwise `skip`.
- `$entryWillShadow` becomes `($bgAction -eq 'apply')`. That gives the same truth value as today in every case, so the defaults clear keeps its guard.
- When an offered image is not written (theme.json has no `backgroundImage`, or a literal path is written instead), the report names it and the note prints it.
- **The one case where the defaults clear changes (C3):**
  - Setup: an entry with its own user image, an offered image, no theme key, and a managed image on defaults.
  - Today both images are deleted. After the change both stay, and T5's line must not fire.
- apply.ps1 builds the payload (:221) before the prompt (:191). It asks for an image, and warns about a missing path (:210-212), only when `$payload.Ok -and $payload.TakesImage`.
- The prompt's hint (:194-195) says what blank and 'none' do. Blank uses the bundled image when one resolves; otherwise it writes no new image, keeping an image you set and clearing one tstyles installed. 'none' removes this profile's own image, and one tstyles put on `profiles.defaults`. This is gap1-3-6, which T4 takes from batch 16, as batch 1 took gap1-3-1.

**Touches.**
- lib/wtsettings.ps1:
  - `Select-StyleThemeFields` (:278-335) and `Get-StyleSettingsPayload` (:402-452);
  - `Write-StyleSettingsNote` (:337-400) and its .DESCRIPTION;
  - the merge's parameters (:1356) and :1465-1496, with `$themeBgNames` moved above the decision;
  - comments at :1426-1450 and :1498-1509;
  - the placeholder test at :1549, which becomes `-ceq`.
- lib/picker.ps1:300-351.
- lib/applystyle.ps1:1483-1495.
- apply.ps1: :191-212, :221, :244-254.
- lib/picker.ps1: `Complete-PickerSettingsCommit` (T3) and the new `Write-PickerCommitSettingsNote`. tstyles.ps1:2644-2652 calls the latter.
- lib/help.ps1:83-85.
- Creating-a-Style.md: :67-70, :83-85.
- Background-Images.md:21-25.

**Introduces.**
- `Select-StyleThemeFields`' result gains `TakesImage`: true when `backgroundImage` survived the selection and is exactly `{{BACKGROUND_IMAGE}}`. A literal local path survives the selection but takes no offered image. `Get-StyleSettingsPayload` passes it through, as `$false` when not Ok.
- The merge chooses 'apply' on whether `backgroundImage` survived (`$themeBgNames`), and sets `BackgroundNotWritten` when an image is offered and `TakesImage` is false.
- `Get-WTShownBackground -Settings <object> -ResolvedTarget <object>` returns `@{ Path; From = 'entry'|'defaults'|'none'; Managed; Defaults; DefaultsManaged }`. `-ResolvedTarget` is `Resolve-WTProfileTarget`'s result, a `[pscustomobject]`, so the parameter is untyped, as `Get-WTStyleHolder`'s is.
  - It is extracted from :1465-1478: the entry's own key shadows the inherited one, and the defaults target inherits nothing.
  - Reset calls it in T6.
- `Merge-StyleIntoSettings` takes an optional `-Report <hashtable>`. It sets `BackgroundNotWritten = <offered path>`; T5 adds `DefaultsBackgroundCleared`.
- `Get-StylePreviewJson -Report` forwards it.
- In apply.ps1, `-Report` goes after the `-BackgroundImageProvided $bgProvided` pair, because Apply-UsesTheLibrary.Tests.ps1:123-124 needs that pair kept together.
- `Write-StyleSettingsNote` gains `-BackgroundNotWritten <string>`, declared `[AllowNull()]`.
- `Complete-PickerSettingsCommit` forwards `-Report` to the merge and returns it as `.Report`.
- `Write-PickerCommitSettingsNote -StyleName <string> -Payload <object> -Report <hashtable>`, in lib/picker.ps1, prints what tstyles.ps1:2647-2652 prints today, plus the not-applied line. The picker calls it there.

**Texts.**
- The note's one new yellow line: "  Background image not applied: <path> -- the theme.json of '<style>' has no backgroundImage of {{BACKGROUND_IMAGE}} to carry it."
- help.ps1:83: "-BackgroundImage <path>  Use this image instead of the style's, where the style's theme.json takes an image."
- help.ps1:84-85: "An empty string ('') removes the profile's own image, and one tstyles put on profiles.defaults; an image you set on profiles.defaults still shows. With -Target defaults it removes the image there, whoever set it." Background-Images.md:21-25 says the same.
- Creating-a-Style.md:83-85: `background.*` is applied when theme.json's `backgroundImage` is `{{BACKGROUND_IMAGE}}`. Otherwise it is not written, and the apply says so. :67-70 changes to match.
- CHANGELOG: 'apply' was chosen whenever an image was offered. The strip then removed the user's image, while the loop had no key to write the new one into.

**Starts from these tests.**
- A new Context in tests/Background-Carryover.Tests.ps1.
  - Setup: the entry holds `C:\Users\someone\Pictures\me.png`, with opacity 0.6, stretch `none` and alignment `topLeft`. The style from `New-PartialStyle` ships `background.gif`, and its theme is `{colorScheme, backgroundImageOpacity 0.3, backgroundImageStretchMode 'fill'}`.
  - Premises: the user's path is not managed, and `Get-StyleBundledBackground` returns the GIF.
  - After the merge with `-Report $r`:
    - the image is `-ceq` the user's;
    - the three settings are unchanged;
    - colorScheme is written;
    - `$r.BackgroundNotWritten` is `-ceq` the GIF.
- More cases in the same Context:
  - `-BackgroundImage 'C:\pics\wanted.png'` keeps the user's image and reports `wanted.png`.
  - `''` still removes the image and reports nothing.
  - `-TargetName defaults` keeps a user's image there.
  - Case C3 keeps both images.
  - A placeholder style leaves the report empty.
  - A theme with a literal local `backgroundImage` and a bundled GIF: the literal is written over the user's image, as today (premise), and `$r.BackgroundNotWritten` is `-ceq` the GIF.
- The existing tests at :273, :300, :333, :420 and :441 stay green.
- Add one Apply-StyleDirect test that does not mock `Get-StyleBundledBackground`.
- Behavioural tests for the other two doors, asserting the not-applied line with `-ceq`: the picker's, through `Complete-PickerSettingsCommit`, whose result carries the report, and `Write-PickerCommitSettingsNote`, which prints it; and apply.ps1 in T0's child-engine harness. The AST check in Picker-SettingsPayload.Tests.ps1:325-352 stays, to pin that the picker body calls the two functions.

### T5: every committing apply says it cleared the defaults image (after T4)

**After the change.** These print the line whenever their merge clears the image the target inherits from `profiles.defaults` (wtsettings.ps1:1529-1535):
- Apply-StyleDirect, and so `tstyles <name>`, random, delete's re-apply, and the tuner's and creator's saves;
- the picker's Enter, through `Write-PickerCommitSettingsNote`;
- apply.ps1.

Reset prints the same line, through the same printer.

Delete's consent listing names the clear before it happens. When the plan's target shows an image tstyles installed and `profiles.defaults` holds one, the RE-APPLY lines (deletestyle.ps1:735, :777) add that, if the style writes no image of its own, the one on `profiles.defaults` is cleared too, and every profile inheriting it loses it. The plan reads this from `Get-WTShownBackground` (T4) on its target, so it needs no background lookup. Reset's own line comes in T6.

**Touches.**
- lib/wtsettings.ps1: :1529-1535 sets the flag; the printer goes beside `Write-StyleSettingsNote`.
- lib/applystyle.ps1: after "Style applied" (:1532-1534), and reset's :2269-2275.
- apply.ps1: after :250.
- lib/picker.ps1: `Complete-PickerSettingsCommit` and `Write-PickerCommitSettingsNote`.
- lib/deletestyle.ps1: the plan and :735, :777.
- lib/help.ps1:77-80.
- Using-tstyles.md:193-195.

**Introduces.** `Write-WTDefaultsBackgroundClearedNote`, which takes no parameters, and `$Report.DefaultsBackgroundCleared = $true`.

**Texts.**
- The printer's two DarkGray lines:
  "  A background image tstyles put on profiles.defaults was cleared too, or this profile would"
  "  now show it -- every profile inheriting it loses the image."
- They replace reset's :2273-2274. Those lines say "it was showing", which is false when the entry had its own image.
- The new lines are true wherever the clear fires, because it fires only when the entry is left with no image of its own.
- help.ps1:77-80 and Using-tstyles.md:193-195 say when the clear happens. A later style that writes no image (it has none, or it could not be fetched), applied to `defaults`, clears the image tstyles put there. Applied to a profile that is not showing an image you set yourself, it clears the image tstyles put on `defaults` too, every profile inheriting it loses it, and the apply says so.
- CHANGELOG: the merge cleared the fields with no way to tell its caller.

**Starts from these tests.**
- Apply-StyleDirect end to end, sandboxed as Reset-StyleDirect.Tests.ps1:304-330.
  - Setup: a style with no image (a dated `.no-background` marker), applied to PowerShell while defaults carries a managed image.
  - Assert: the written defaults block has no background field, and the printer's two lines appear exactly once, after "Style applied".
- Negative cases, each also asserting that the file was written and "Style applied" printed:
  - a user's image on defaults;
  - a style that writes its own image;
  - `-Target defaults`;
  - case C3.
- Reset's wording test (:435-446) compares against the printer's own output; rename the test at :379.
- Picker-SettingsPayload.Tests.ps1:325-352 requires the printer in `Write-PickerCommitSettingsNote`, Apply-StyleDirect, apply.ps1 and Reset-StyleDirect.
- Behavioural tests: `Complete-PickerSettingsCommit` with `Write-PickerCommitSettingsNote`, and apply.ps1 in T0's harness, print the two lines `-ceq`, once.
- Delete's listing: a plan over a profile showing a managed image inherited from `defaults` carries the RE-APPLY clause; over a profile showing the user's own image, it does not.
- Oracle: over every Background-Carryover merge that does not target defaults, `DefaultsBackgroundCleared` is set exactly when the canonical JSON of `profiles.defaults` changed.

### T6: reset keeps an image that is not tstyles', and says what it removes (after T4, T5)

**After the change.**
- Reset strips the four background keys only when `Get-WTResetBackgroundAction` says `Strip`. That happens when any of these holds:
  - the image the profile shows is managed;
  - no image is shown;
  - the colorScheme is `tstyles create`. The creator previews the user's own picture (creator.ps1:249-250).

  Otherwise all four keys stay.
- The nine other keys are stripped as today.
- Reset clears tstyles' image off `profiles.defaults` only when the entry is left with no image of its own (a new guard at :2155-2170). That is the helper's `ClearDefaults`.
- "Kept" means the entry had at least one of the four keys, and they stayed.
- **Sign-off.**
  - Today's sentences (:2262, :2264, :2267) print only when nothing was kept.
  - Otherwise reset prints "  Took the style off '<name>'." in Green, then "  Left its background as it is: the image it shows, <path>, is not one tstyles installed." in DarkGray.
  - The inherited-scheme, defaults and prompt lines follow as before.
- **Delete's RESET lines** (deletestyle.ps1:720, :737) keep their text, unless the same helper, run on the plan's target, says a background stays. Then "to its unstyled default" becomes "take the style off it", and the line adds "its background image stays: tstyles did not install it". The RESET line at :737 also names the defaults clear when the helper's `ClearDefaults` says it will happen, in the words of T5's listing clause.

**Touches.**
- lib/wtsettings.ps1: the new helper, beside `Get-WTShownBackground`.
- lib/applystyle.ps1:
  - the strip, :2120-2127;
  - the defaults clear, :2155-2170;
  - the write condition, :2203-2205, which stays as it is;
  - the sign-off, :2259-2268;
  - the refusal line, :2104.
- lib/deletestyle.ps1: the plan, :720 and :737.
- lib/help.ps1: :146-148, :178-180.
- Using-tstyles.md: :37, :204, :212-214, :219-220, :238-239, :244-247.
- docs/index.html:344.
- Scripting-and-Recovery.md:111-116.
- Background-Images.md:27-30.
- Creating-a-Style.md:70-71, and the note's tail at wtsettings.ps1:381.

**Introduces.**
- `Get-WTResetBackgroundAction -Settings <object> -ResolvedTarget <object>` (untyped, as above), returning `@{ Strip = [bool]; Kept = <path or $null>; ClearDefaults = [bool] }`. Reset and the delete plan both call it, so the rule exists once.
- `Get-StyleDeletePlan` gains `ResetKeepsBackground` (the helper's `Kept`) and `ResetClearsDefaultsImage` (its `ClearDefaults`).

**Texts.**
- :2104 becomes "  Reset changes a profile only when its colorScheme shows a style put it there; nothing here was touched."
- help.ps1:146, the Summary, becomes 'Take a style off a profile'.
- help.ps1:147-148 says that reset:
  - removes the colour scheme, tab title, tab colour, cursor, acrylic, opacity, retro effect, font and padding keys, whatever their value, including a face set with `tstyles font`;
  - removes the background only when tstyles installed it, or when a `tstyles create` preview left it there;
  - does not bring back what a style replaced; the first copy, `settings.json.bak-<timestamp>`, may still have it (batch 1's qualification, Scripting-and-Recovery.md:49-55).
- help.ps1:178-180: tstyles' image on `profiles.defaults` is cleared with the profile only when the profile is left with no image of its own.
- Using-tstyles.md:
  - :37 becomes "# Take the style off the active profile";
  - :204 becomes "To take a style off a profile:";
  - :212-214 matches the help text;
  - :219-220 drops "the inverse of applying a style" and keeps the `.bak` sentence;
  - :238-239 says that keys other than these thirteen are left alone, naming the thirteen as the help does; that a value a style replaced does not come back (the first copy may still have it); and that a background image you set yourself stays, unless a `tstyles create` preview left it there;
  - :244-247 says the defaults image is cleared with the profile only when the profile is left showing it.
- index.html:344 becomes "Take the style off a profile".
- Scripting-and-Recovery.md:111-116: reset also removes a value you set yourself for one of those keys, and keeps an image tstyles did not install, unless a `tstyles create` preview left it there.
- Background-Images.md:27-30 is rewritten, because it stays false even after T4 and T6. A style with its own image replaces yours while it is applied, and reset does not bring yours back (the first copy may still have it). A style that writes no image, and reset itself, leave an image you set alone, unless a `tstyles create` preview left it there. A `-BackgroundImage <path>` image outside TerminalStyles' own folders stays on reset and is named. One under them, such as the cached GIF or a style's own `background.*`, counts as tstyles' (wtsettings.ps1:199-201, :229).
- Creating-a-Style.md:70-71 and the note's tail (wtsettings.ps1:381) stop saying that reset takes back every key a style sets: reset keeps a background image tstyles did not install.
- CHANGELOG: reset stripped all 13 keys whatever their value. The four background keys now follow `Test-ManagedBackgroundPath`, judged on the image the profile shows. The nine others are still removed, and every claim says so.

**Starts from these tests.**
- The finding's scenario, in tests/Reset-StyleDirect.Tests.ps1, sandboxed.
  - Setup: an absolute image path outside both roots, built with `DirectorySeparatorChar` as at :417-419; a `-ForEach` row uses `desktopWallpaper` instead. Opacity 0.3 and stretch `fill`. `Get-StyleBundledBackground` is mocked to `$null`.
  - Steps: Apply-StyleDirect eva, then Reset-StyleDirect.
  - Premise after the apply: colorScheme is `-ceq 'eva'`, and the three keys are unchanged.
  - After the reset:
    - the three keys are `BeExactly` the originals;
    - colorScheme is gone;
    - no line claims the background was removed;
    - the output names the image as kept.
- More cases:
  - A managed image is stripped, and so is an entry with no image shown.
  - `tstyles create` with an unmanaged image is stripped.
  - A managed GIF on defaults stays, with no defaults line, when the entry keeps its own image.
  - Delete's plan over the finding's profile: `ResetKeepsBackground` is the user's path, and the RESET line says it stays. Over a profile left with no image while `defaults` holds a managed one, `ResetClearsDefaultsImage` is set and the line names the clear.
- The fixture's backgroundImage at :37 (`C:\bg.gif`, which T6 would keep as not tstyles') moves to a managed path, `Join-Path $script:TStylesModuleRoot 'styles/eva/background.gif'`, so the strip test at :55-61 keeps measuring the strip.

### T7: its own batch: a per-profile record

This is approach (a), with its own design note. Each apply records, per profile, what it replaced and what it wrote, and reset restores from that record. `$undoObject` (wtsettings.ps1:1277-1303) is extracted for both the undo and reset.

That batch settles:
- the eight questions listed under approach (a);
- the exact-name scheme replacement (M6);
- `tstyles font` (M4).

It names the new file in `uninstall -DeleteData`'s listing (lib/update.ps1:1921-1923), in Known-Limitations.md:59-61, and in Aa-RealStateBaseline.

It starts from a round-trip test. A profile on Campbell, with opacity 60, padding '8', cursor `bar`, acrylic and a font, goes through Apply-StyleDirect eva and then Reset-StyleDirect. Its `ConvertTo-CanonicalJson` must come back `-ceq` the original.

## The premise behind s03-1: Windows Terminal keeps schemes by exact name

T1 assumes that Windows Terminal treats `Forest` and `forest` as two separate schemes, and matches a profile's colorScheme exactly.

**What Windows Terminal's source shows** (microsoft/terminal, main, read 2026-12-26):
- `GlobalAppSettings.h` keeps the schemes in `IMap<winrt::hstring, Model::ColorScheme> _colorSchemes{ winrt::single_threaded_map<...>() }`, and `GlobalAppSettings::AddColorScheme` inserts each under `scheme.Name()`, unchanged.
- Loading stores each parsed scheme with `colorSchemes.emplace(scheme->Name(), ...)` (CascadiaSettingsSerialization.cpp). A collision is handled only for an exact key.
- `_validateAllSchemesExist` (CascadiaSettings.cpp) checks a profile's dark and light scheme names with `ColorSchemes().HasKey(...)`, an exact lookup. On a miss it clears the name and warns `UnknownColorScheme`.
- Nothing lowercases or case-folds a scheme name. The only case-insensitive comparisons found are for keywords such as `desktopWallpaper`.

Not read: the map's comparator (an `hstring` key, whose comparison is ordinal as far as is known) and the runtime resolver. So the premise is supported by the source, not measured.

**Optional runtime confirmation** (my call: T1 does not wait for it).
- The screenshot job on `windows-latest` (.github/workflows/wt-screenshots.yml, on main since PR #193) runs on a push to `spike/wt-screenshots`, a branch no longer on GitHub, or on `workflow_dispatch`. As it is, it measures nothing about scheme names: it installs the Gallery's TerminalStyles 0.11.0 and applies every style (spike/wt-screenshots/outer.ps1:32, inner.ps1:37).
- The confirmation replaces those scripts, on a throwaway branch, with ones where a portable Windows Terminal 1.25 opens a hand-written settings.json with two schemes, `Forest` red and `forest` blue, and three profiles on `Forest`, `forest` and `FOREST`. No TerminalStyles code runs. Exact matching shows red, then blue, then the default scheme with an unknown-scheme warning.
- It pushes a throwaway branch to GitHub and runs a job there, so it runs only with the maintainer's OK. Never main, and never on a user's machine. The result goes in T1's PR.

**If it turned out false**, and Windows Terminal matched ignoring case:
- Ownership stays exact, because tstyles writes the folder's spelling.
- Every lookup that decides what Windows Terminal shows compares ignoring case instead:
  - `Get-WTSchemeWearer` and the sweep count a case-variant wearer, so no scheme a profile displays is deleted.
  - When settings.json already defines a case variant of the style's scheme, the upsert refuses. It names the user's scheme and asks them to rename it, rather than adding a twin that Windows Terminal would merge.
- T1 would then be redesigned and reviewed again before it merges.

## Left to the builder

- Exact words where this design gives the rule but not the sentence: the hold-back reason keys, the Enter failure reason, and the help and wiki prose. They follow the house style: wrapped like the lines around them, DarkGray for secondary lines, ASCII in `.ps1` files.
- Where each helper sits in its file, and whether `Get-CurrentWTProfileName` moves onto `Find-WTProfileAgain`'s guid rule.
- The fixture sweep. A test style whose scheme.json name or colorScheme differs from its folder's name in case now has every key held back. Fix the fixture or assert the hold-back; never loosen the gate.
- Comments that describe the old rules: wtsettings.ps1:1426-1450 and :1488-1509; applystyle.ps1:1492-1494; apply.ps1:252-253. Also the "16 bundled styles" comment at tstyles.ps1:307 (there are 20), if that line is touched.
- How the hides line (T1) finds the bundled folder, and where in lib/picker.ps1 the two picker functions sit.
- How the tasks split into PRs, as long as T0 lands before T1 and each message changes in the commit that changes its behaviour.
