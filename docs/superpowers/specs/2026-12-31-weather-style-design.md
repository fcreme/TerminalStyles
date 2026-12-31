# `weather`: a style whose look follows the real time and weather

Written 2026-12-31 from a design conversation with the maintainer. Lines marked
**(maintainer)** are decisions the maintainer made. Lines marked **(my call)** are
choices the author made to fill a gap; the maintainer has not confirmed them one by one.

## Why

The maintainer wants a style that shows real data, as something new and easy to
demonstrate ("my terminal changes with the weather outside") for the project's next
round of posts. Every style today is one fixed look. This is the first whose look
depends on the moment it is applied.

## What the user gets

```
> tstyles weather
  City for the weather [Madrid]:
  Style applied: weather (night, rain)
```

- **(maintainer)** It is an ordinary style named `weather`: applied with
  `tstyles weather`, one row in `tstyles list` and in the picker. It is not a separate
  command.
- **(maintainer)** It combines time of day and weather in one style.
- **(maintainer)** Its animated background changes with the conditions.
- **(maintainer)** The city is asked once and remembered. The prompt suggests a city
  taken from the computer's time zone; Enter accepts it, typing replaces it.
- **(my call)** Eight scenes. Clear-sky scenes by time: `dawn`, `day`, `dusk`, `night`.
  Weather scenes that override the time: `rain`, `snow`, `storm`, `fog`. Cloudy counts
  as clear; drizzle and showers count as rain.
- **(my call)** A scene is a colour scheme plus a background animation. The prompt is
  the same in every scene.
- **(maintainer)** The scene is chosen when the style is applied, and again when a new
  PowerShell tab opens while `weather` is the current style. The first run says that
  the style keeps itself up to date and how to turn that off.
- **(my call)** "Again" means at most once every 60 minutes. The off switch is
  `tstyles weather -Refresh off` (`on` to restore), remembered with the city.
- **(my call)** `tstyles current` and the success line name the scene: `weather (night, rain)`
  for a weather scene at night, `weather (dusk)` for a clear one.
- **(my call)** `tstyles weather -City <name>` changes the remembered city.
  `tstyles weather -City ""` forgets it and turns the weather lookup off.

## Goals

1. `tstyles weather` applies the scene that matches the user's local time and current
   weather, on every terminal the other styles support, with the same flags
   (`-KeepPrompt`, `-Target`, `-NewWindow`, `-BackgroundImage`).
2. With no network, no city, or a failed lookup, it still applies: the scene comes from
   the clock alone. It never errors and never waits more than 2 seconds on the network.
3. Windows Terminal and WezTerm show the scene's animation and colours. Every other
   terminal shows the scene's colours, as it does for other styles.
4. The style passes every check a bundled style passes today, and each scene's colour
   scheme passes the checks a bundled scheme passes.

## Non-goals

- Changing scene while a tab is open and idle. A background file cannot swap itself.
- Re-choosing the scene when a new zsh or bash tab opens. The project runs no PowerShell
  at shell startup; those tabs keep the scene from the last `tstyles weather`.
- Reading the operating system's location service.
- Live weather on the website. The site shows the `day` scene.
- Showing temperature, a forecast, or weather text in the prompt.
- Scenes for any other style. The engine allows it; this work adds none.

## Anti-goals

These would make the feature a failure even if it works:

- **Slower tabs.** A new tab must not touch the network except for the one refresh an
  hour described above, capped at 2 seconds, and must do no more than read one small
  file otherwise.
- **Contacting a third party the user was not told about.** The first run says which
  service is contacted and what is sent, before anything is sent.
- **Silently wrong weather.** The time zone only suggests a city; it is never used
  without the user confirming it.
- **Leftovers.** `tstyles reset`, `tstyles delete` and switching to another style must
  leave no `weather` scheme, background or record behind, exactly as for other styles.
- **A message that claims more than happened.** If the lookup failed and the clock was
  used, the success line must not name a weather scene. (CLAUDE.md, "Every user-facing
  message is a claim".)

## Constraints found in the code

- `tstyles random` (`Invoke-RandomStyle`, `lib/applystyle.ps1`) shows the shape: decide,
  then hand to `Apply-StyleDirect`. Scene choice belongs before the apply, in one place,
  read by the apply, the picker preview, `current` and the new-tab refresh. (CLAUDE.md,
  "Two implementations of one rule will diverge".)
- A style's background is fetched from the `gifs` branch as `<style>.<ext>` into a
  per-style cache (`lib/background.ps1`). Scenes need more than one file per style.
- The existing network pattern is the update check: 2-second timeout, a throttle file
  in the data root, a named User-Agent, and a wiki section saying what is sent
  (`lib/update.ps1`, `docs/wiki/Updating-and-Uninstalling.md`). The weather lookup
  follows it.
- Windows Terminal finds a scheme by exact name. The style keeps one scheme name,
  `weather`, and each apply rewrites that scheme's colours, so no per-scene schemes
  pile up in `settings.json`.
- `profile.ps1` and `prompt.sh` must render byte-identically
  (`tests/Style-PromptParity.Tests.ps1`), and `profile.ps1` must set every PSReadLine
  colour (`tests/Style-PSReadLine-Colours.Tests.ps1`). One prompt has to serve eight
  palettes.
- Adding a 21st style changes the README theme count, the banner, `docs/index.html`
  (`STYLES`, `IMG`), the README gallery and `docs/gallery-thumbs.json`
  (CONTRIBUTING.md, "What else a new theme changes").
- CI runs on Windows PowerShell 5.1 as well as pwsh 7, macOS and Linux. Time zone and
  HTTP code must work on .NET Framework.
- Tests must not touch the real data root or the network (CLAUDE.md, "Sandboxing").

## Approaches

1. **Scenes inside one style (chosen).** `styles/weather/` is a complete ordinary style
   whose top-level files are the `day` scene, so every existing reader of a style folder
   keeps working. It adds `scenes/<name>/scheme.json` for the other seven. The engine
   learns that a style may have scenes and gets one function that answers "which scene
   now". Cost: engine work in the apply path, the background resolver and `current`.
   Gain: one tidy entry everywhere, and a mechanism other styles can use later.
2. **Eight hidden styles plus a switcher.** Each scene is a normal style under a hidden
   name and `weather` applies the matching one. Less new code. Rejected: the hidden
   names leak into `tstyles current`, the record and the picker, `reset` and `delete`
   would have eight things to clean up, and the swatch-uniqueness and gallery tests
   would each need an exception.
3. **A separate `tstyles auto` command that picks among existing styles.** Rejected by
   the maintainer: it must be a style with its own art.

The maintainer handed the "how" to the author; approach 1 is **(my call)**, stated to
the maintainer and not objected to.

## Design

### Style folder

```
styles/weather/
  scheme.json  theme.json  meta.json  profile.ps1  prompt.sh  README.md   <- the day scene
  scenes/
    dawn/scheme.json   dusk/scheme.json   night/scheme.json
    rain/scheme.json   snow/scheme.json   storm/scheme.json   fog/scheme.json
```

- Every `scenes/<name>/scheme.json` carries the full key set a bundled scheme carries,
  with `"name": "weather"`.
- **(my call)** A scene may also hold a `theme.json` with only the fields that differ
  from the style's (tab colour, background opacity). Absent means "same as the style".
- **(my call)** The prompt and the PSReadLine colours use the 16 palette slots, not
  fixed hex values, so they follow whichever scene is applied.

### Backgrounds

- On the `gifs` branch: `weather.gif` is the `day` scene (and what the gallery and the
  site show); the others are `weather-<scene>.gif`. Flat names, as today.
- **(my call)** `tstyles weather` fetches the file for the scene it applies the way any
  style fetches its background today, and then fetches the other seven in the
  background (the picker already has a prefetch job, `tstyles.ps1` near line 1883).
  The 2-second cap is on the weather lookup, not on this first download.
- **(my call)** The new-tab refresh never downloads in the tab. It switches only to a
  scene whose file is already cached; otherwise it keeps the scene it has, so what
  `tstyles current` says stays true, and starts the background fetch for next time.
- A scene with no file on the `gifs` branch at all falls back to `weather.gif`, then to
  no image.
- All eight use `uniformToFill` / `center`, the placement WezTerm and Windows Terminal
  draw the same way (`tests/Style-BackgroundFit.Tests.ps1`).

### Choosing the scene

One pure function, no I/O: given the local time, sunrise, sunset and an optional
weather code, return the scene name.

- Weather code present: thunderstorm -> `storm`; snow -> `snow`; rain, drizzle,
  showers -> `rain`; fog -> `fog`; anything else falls through to the clock.
- Clock: `dawn` from 30 minutes before sunrise to 60 after; `dusk` from 60 minutes
  before sunset to 30 after; `day` between; `night` otherwise.
- **(my call)** Sunrise and sunset are computed locally from the stored coordinates and
  the date, so the time half works offline once a city is known. With no city: dawn
  06:00-07:30, dusk 18:00-19:30.

### Location and the weather lookup

- **(my call)** Service: Open-Meteo. Its forecast endpoint returns a WMO weather code
  with no account or key, and its geocoding endpoint turns a city name into
  coordinates. Both were tested on 2026-12-31.
- Its terms (open-meteo.com/en/terms, read 2026-12-31): the free API is for
  non-commercial use, limited per IP address to 10,000 calls a day, 5,000 an hour and
  600 a minute, and the data is CC BY 4.0, which asks for attribution. Their examples
  of non-commercial use include apps with no subscriptions or advertising, which
  TerminalStyles is; one lookup an hour per user is far inside the limits, and each
  user calls from their own address. The README and the wiki credit
  "Weather data by Open-Meteo.com" with a link. **Open point for the maintainer:**
  someone using the style on a work computer is arguably outside "non-commercial";
  the wiki section should say the weather service is free for non-commercial use.
- First apply in an interactive session, with no stored city: print one line naming
  the service and what is sent, then ask for the city, suggesting the one in the
  computer's time zone. One geocoding request resolves it.
- **(my call)** The place found is shown before it is kept: `Found: Madrid, Spain. Use
  it? [Y/n]`. No match: ask once more, then use the clock for this run and ask again
  next time. A network failure on the first run: use the clock and ask again next
  time. Only an explicit "no" or `-City ""` is remembered as declined.
- Stored in the data root: city name, coordinates rounded to one decimal (about 11 km),
  the last weather code, and when it was fetched.
- **(my call)** The stored city is the user's preference, not part of the applied
  style: switching style, `tstyles reset` and `tstyles delete` keep it, so the question
  really is asked once. `-City ""` removes it, and so does an uninstall that removes
  the data root. The "Leftovers" anti-goal is about the scheme, background and style
  record, not this file. The wiki says the rounded coordinates stay on disk.
- What is sent: the rounded coordinates, and at the first run the city name typed.
  Nothing else; the User-Agent is `TerminalStyles-Weather`.
- A stored weather code younger than 60 minutes is reused without a request.
- Declining the city, `-City ""`, a non-interactive session, a timeout or an error all
  give clock-only behaviour. Declining is remembered; the question is not asked again.
- **(my call)** `tstyles random` and the picker preview never prompt and never use the
  network: they use stored data if present, otherwise the clock.

### New-tab refresh

**(maintainer)** Chosen over "only on command" and over "ask once at first run", after
being told that on Windows Terminal this rewrites `settings.json` with no command
typed.

When the module loads in a PowerShell tab, `weather` is the current style, refresh is
on, and the stored choice is older than 60 minutes: choose again and, if the scene
changed and its file is cached, re-apply it.

- The first interactive `tstyles weather` prints, before the city question, that the
  style re-chooses its scene when a new tab opens, that on Windows Terminal this
  rewrites the style's colours and background in `settings.json`, and that
  `tstyles weather -Refresh off` stops it. The same facts go in the wiki and in
  `styles/weather/README.md`. (CLAUDE.md, "Every user-facing message is a claim".)
- **(maintainer)** On Windows Terminal the refresh must not take the rolling
  `settings.json.bak`: that file is the user's undo of their last real apply. The
  picker's preview already writes without taking it; whether the refresh reuses that
  path or needs its own narrow writer is the builder's to decide, but it changes only
  the `weather` scheme's colours and the profile's background fields, and only on a
  profile that already wears `weather`.
- On WezTerm and on terminals driven by escape sequences, only TerminalStyles' own
  files change.
- Under `-KeepPrompt` the prompt is still left alone.
- A refresh that fails for any reason leaves the tab as it was and prints nothing.

### Art

- **(my call, from the maintainer's own suggestion)** The eight animations come from
  the ASCII Magic library (`kailashsr38/ascii-magic-art`, MIT, "use the pieces
  anywhere"), exported as GIFs. Two pieces there carry the Unsplash licence
  (`ocean-sunset`, `starry-ridge`); do not use those.
- Candidates: `sunrise-horizon` (dawn), `cloud-drift` (day), `sleepy-moon` (night),
  `rain-shower` (rain), `snowfall` (snow), `lightning-storm` (storm),
  `golden-gate-fog` (fog). `dusk` has no candidate yet.
- **The maintainer chooses the final eight by looking at them.** No file goes to the
  `gifs` branch before that.
- Each file under about 2 MB, per CONTRIBUTING.md. Credit ASCII Magic in
  `styles/weather/README.md` and in the README's credits.
- Each scene's colour scheme is drawn from its animation and must keep text readable
  over it, including `brightBlack`, which nine existing styles get wrong.

## Order of work

**(my call)** `main` never carries a `weather` folder without its art: bootstrap
installs update from `main` (`lib/update.ps1:122`), and once `styles/weather/` exists
the site and gallery tests demand its entries in the same pull request
(`tests/README-Gallery.Tests.ps1`, `tests/Style-Meta.Tests.ps1`). So the style itself
lands last but one. Four pull requests, each green on all four CI legs before the next:

1. Scenes in the engine and the scene chooser, tested against a fixture style. No
   `styles/weather/` yet.
2. The city question, the lookup, the cache and `-City`, tested with a fake service,
   and the wiki section on what is sent.
3. The `weather` style: its eight schemes and prompt, the art on `gifs`, and
   everything a new style changes (README count, banner, site, gallery). **Needs the
   maintainer's choice of the eight animations first**, since each scheme is drawn
   from its animation. The author brings candidates, including one for `dusk`, for the
   maintainer to look at while pull requests 1 and 2 are in progress.
4. The new-tab refresh.

Then a release.

## Left to the builder

- Function and file names, and where in `lib/` the new code lives.
- The sunrise formula.
- How `tune`, `submit`, `delete`, `share` and the Theme Studio treat a style that has
  scenes. The minimum is that they keep working on it as an ordinary style.
- How the time zone is mapped to a suggested city on Windows PowerShell 5.1, where the
  system ID is not a city name. Suggesting nothing there is acceptable.
- Test design, within the project's sandboxing rules.
