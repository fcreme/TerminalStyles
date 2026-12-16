# Windows Terminal targeting, and gitbash's keyword colour (audit batch 11)

Approved 2026-12-15. A short design: four small fixes the user approved together.

## Intent

Four audit items, re-checked against `main` at f7ed064 on 2026-12-15, where a
command does something other than what the person asked, or says something
other than what it did. Three are about which Windows Terminal profile a command
acts on, or puts back; the fourth is a colour gitbash asks for and never gets.

## The fixes

### #57: the second word names the profile

`tstyles eva Ubuntu` and `tstyles random Ubuntu` put "Ubuntu" in `$SubArg`, the
second positional, and their dispatch arms forward only `-Target`. So the tab
you are in gets the style, "Style applied" is printed, and the rolling
`settings.json.bak` is overwritten. `tstyles reset Ubuntu` has read `$SubArg`
since 0.8.15, with `-Target` silently winning when both are given.

- **One rule for all three.** A new `Resolve-ProfileArgument -Target -Positional`
  in `tstyles.ps1` answers which profile the command was pointed at: `-Target`,
  else the second word. The `random`, `reset` and style arms all call it, and
  assign the answer back to `$Target`. Forwarding `$Target` keeps
  `tests/Help-ApplyTopic.Tests.ps1` checking that `-Target` is documented; a
  new local would silently drop it from that check.
- **Two different names are refused.** If both are given and differ (compared
  case-insensitively, as profile names are), the command does nothing and says,
  through `Write-Error`:
  `'Ubuntu' and -Target 'Debian' name two different profiles. Give just one.`
  Reset changes too: today `-Target` wins without a word.
- **Outside Windows Terminal,** where there are no profiles, the name is ignored
  as `-Target` is today, but no longer silently. The style, `random` and `reset`
  arms print, in yellow, before handing off:
  `Ignored 'Ubuntu': it names a Windows Terminal profile, and this isn't Windows Terminal.`
  The style and `random` arms also cover `-BackgroundImage`, including `''`,
  which finishes the note half of #38:
  `Ignored -BackgroundImage: it sets a Windows Terminal profile's background, and this isn't Windows Terminal.`
  The lines come from one pure helper, `Get-WTOnlyArgumentNote -Kind -Target
  -BackgroundImageProvided`, which returns nothing on Windows Terminal. They are
  printed in the dispatcher rather than inside `Apply-StyleDirect` and
  `Reset-StyleDirect`, because `tstyles delete` hands its own `-Target` to both,
  and its `-Target` stays out of scope (see Non-goals).
- **Help names the shorthand.** The apply topic's `-Target` text gains one line
  saying the profile can also come second, `tstyles eva 'Ubuntu'`, for
  `random` and `reset` too. `reset` gains the example `tstyles reset 'Ubuntu'`.

### #56: auto-detect reads both shapes of `profiles`

`Get-CurrentWTProfileName` is the last direct reader of `profiles.list`. With the
legacy flat form, `"profiles": [ ... ]`, it finds nothing, so every command that
falls back to it comes up empty: apply, reset and font say they could not
auto-detect a profile, the picker asks for one, and `tstyles tune` refuses. It will read `(Get-WTProfileShape -Settings $Settings).List`, which
every other reader already uses, and which also answers for a missing, `null` or
zero-byte `profiles` without throwing.

### #60: `tstyles show` hands a Windows Terminal tab back to its profile

After the preview, `show` re-emits the recorded style's palette unless per-tab
WezTerm is on. On Windows Terminal that paints the recorded style over a tab
whose profile carries another style, or none, until Windows Terminal reloads its
settings. The picker and the tuner send the reset packet there instead, so the
tab returns to its own profile's colours.

- **One rule for the three.** A new pure `Test-RevertHandsBackToConfig -Kind` in
  `lib/picker.ps1` is `$true` on Windows Terminal and in per-tab WezTerm: where
  handing colours back leaves the tab in its own style. `show`'s finally, the
  picker's `$restoreOriginalLook` and the tuner's `Restore-TuneBaseLook` all pass
  it as `Get-RevertOscPacket -UseSettingsFile`. For the picker and the tuner this
  is the same answer they give today.

### #37: gitbash's Parameter and Keyword colour

PSReadLine reads a `#RRGGBB` string whose value is below 256, any `#0000xx`, as a
256-colour palette index: `#0000BB` becomes `ESC[38;5;187m`, a pale khaki at
1.48:1 on gitbash's white. Measured on PSReadLine 2.4.5 on 2026-12-15, where
`#000000` also becomes palette colour 0, and `#000100` and `#010000` stay true
colour. gitbash's two `#0000BB` values become `#0101BB`, which PSReadLine reads
as `ESC[38;2;1;1;187m`. No other bundled style has such a value. Nothing
generates PSReadLine colours: `tstyles create` never touches them, and a tuned
copy carries its style's `profile.ps1` text through, so a copy someone tuned
from gitbash before this release keeps `#0000BB`. The CHANGELOG says so.

## Tests

Each fix gets a test that fails on f7ed064 first:

- `tests/Style-PSReadLine-Colours.Tests.ps1`: every style's PSReadLine colour
  values, not just its keys, and none of them `#0000xx`.
- `Get-CurrentWTProfileName` with the flat form finds the session's profile.
- `tests/Style-Show.Tests.ps1`: on Windows Terminal, the last packet `show`
  sends is `Get-OscResetPacket`, with a style recorded.
- The dispatcher: `eva Ubuntu`, `random Ubuntu` and `reset Ubuntu` reach their
  commands with `-Target 'Ubuntu'`; two different names reach nothing; outside
  Windows Terminal, apply and reset print the ignored-name line and apply the
  `-BackgroundImage` line, and print neither when nothing was given.

## Non-goals

- `-Target` given to the picker, `font`, `tune`, `delete` or `create` outside
  Windows Terminal stays silently ignored, as today.
- No lint for user styles' PSReadLine colours.
- #53 (the picker's early Ctrl+C) and #68 (the picker's row budget) stay open.

## Approaches

For #57 the audit offered two: treat the second word as the profile, or refuse
it and point at `-Target`. The user approved the first: `reset` already reads it,
so refusing would leave two rules for one question, or take a working shorthand
away from `reset`.

## Left to the builder

Where each new test sits within its file, and the CHANGELOG wording, which
follows the file's own: the mechanism, then what the user saw.
