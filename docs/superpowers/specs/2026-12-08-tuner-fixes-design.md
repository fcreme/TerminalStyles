# Tuner fixes (audit batch 7)

Status: approved 2026-12-08 ("continue"). Short design: audit items #16, #29,
#30 and #69 of the October audit, re-checked against main at dc580d4.

## Intent

`tstyles tune` should change only what the user changed. Four things should
hold:

- **A style keeps its colours.** The tuner opens on the colours the style has
  now. It reuses the saved brightness and saturation only when they still give
  exactly those colours.
- **A knob nobody set stays unset.** An opacity or font the style does not set
  shows `(not set)`, and a save leaves it out unless the user changed it.
- **Esc puts back what was there**: the style in use, or the terminal's own
  colours when there is none.
- **The line that lists the keys stays readable** at every brightness.

Non-goals:

- Bringing back colours a style has already lost. Nothing records them.
- Bringing sliders back once a style's colours are its own. They start at 0.
- The other audit items on the tuner: #18, #34, #65 and #75.

## What is there today (main at dc580d4)

- A tuned style's `tune.json` records its base and a brightness and saturation.
  When the base changes, the tuner opens on the style's own colours at 0 and
  says so. A save from there records the base's new fingerprint next to those
  numbers, which were measured from the style. The next open trusts them: it
  shows the base's colours, and Enter saves those over the style's. Measured:
  `eva-night` at -35, `eva` then saved at -20, two Enter saves, and `eva-night`
  is a copy of `eva`.
- Opacity and font start at 100, the first font on the machine and 12 when the
  style sets none, and every save writes all three. A `null` in `theme.json`
  becomes 0: a transparent window, a font of size 0.
- Off Windows Terminal, Esc repaints the style that was opened in the tuner,
  whether or not it was the one in use.
- The key legend's colour is worked out once, from the starting background,
  while the background moves with the brightness.

## Approaches

For #16:

- **A. Compare colours (picked).** Work out base plus saved adjustments, and
  use them only when the result is what the style holds. It is true whatever
  happened to either file, and repairs styles the bug already linked wrongly.
  The cost: a base that changed for good means sliders at 0 for good.
- B. Record what the numbers were measured from. Rejected: nothing recorded it
  before, so a style saved once since its base changed stays exposed.

For #29:

- **A. `(not set)` (picked).** The save leaves the key out, and Windows Terminal
  keeps the font and opacity the profile has.
- B. Start from what the terminal shows now. Rejected: a save would still write
  a font nobody chose, and most terminals cannot be asked.

For #30, one way fits: the picker and `tstyles show` already put back the style
in use.

## Decisions

1. **#16, sliders are kept only when they give the style's colours.**
   - Compared as the escape packet each scheme would paint, so a base rewritten
     with the same colours keeps the sliders. A base that cannot be read counts
     as unchanged, as today.
   - Otherwise the tuner opens on the style's own colours at 0. The base stays
     recorded: the background is inherited through it. If there were
     adjustments to lose, it says:

     ```
     This style's colours no longer match 'eva' plus its saved adjustments.
     Brightness and saturation start at 0, from the colours it has now.
     ```

   - A save from there is marked: `baseFingerprint` becomes the style's own.
     That is what a save with the base missing records today, and older
     versions read it as "start from the style's own colours" too. A marked
     style opens at 0 without the notice.
   - The Windows Terminal preview shows the background the base gives. Today it
     loses it when the style is its own working base, which used to last one
     session and can now last for good.
   - The delete prompt asks the same question about styles tuned from the one
     being deleted, and lists only those that have sliders to lose.
2. **#29, `(not set)`.**
   - A value counts as set when it is there and is not null, empty or, for a
     number, something else. A real opacity of 0 is set.
   - A tuned style takes each knob from `tune.json`, then its own `theme.json`,
     then its base's, which is what a save would write.
   - The first press on an unset opacity gives 100, on an unset size 12. The
     font list has "not set" as one of its stops when the style has no font.
   - A save writes a key only when it is set, in `theme.json` and `tune.json`.
     With neither font knob set, the base's `font` is left as it is.
3. **#30, Esc.** The style in use is read once, before anything is painted. If
   it is gone or cannot be read, Esc sends the reset. Windows Terminal and
   per-tab WezTerm still get the reset: their own settings repaint them. One
   helper finds the style in use for the tuner, `tstyles show` and the hint
   colour.
4. **#69.** The legend uses the colour the rest of the menu's dim text uses,
   which is fitted to the previewed background on every redraw.

## Left to the builder

- Function names, and where tests live.
- The wiki's tuner section, `tstyles help tune`, and CHANGELOG entries under
  `[Unreleased]`.
- The key loop needs a console, so no test reaches it. What it decides goes in
  functions that can be tested.
