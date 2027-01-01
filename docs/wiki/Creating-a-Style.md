## Adding your own style

On Windows Terminal, the quickest way is `tstyles create`: it builds a style
step by step from a picture of yours (background, a palette pulled from the
image, font, cursor and prompt), previewed live in the tab you run it in, and
saves it as a normal style folder in your styles dir. `tstyles submit <name>`
then offers it for the bundled catalogue. The rest of this page is the manual
way, which works for any terminal.

Drop a folder into `%LOCALAPPDATA%\TerminalStyles\styles\<name>\`
with:

```
<name>/
├── scheme.json        # Windows Terminal color scheme (required)
├── theme.json         # profile-level overrides (optional)
├── profile.ps1        # PowerShell prompt/banner (optional)
├── prompt.sh          # the same prompt for zsh/bash (optional)
├── background.gif     # default background image (optional, .png/.jpg/.jpeg also accepted)
└── README.md          # description (optional)
```

Without a `prompt.sh`, a zsh or bash tab gets your style's colors and none
of its prompt or banner — `profile.ps1` is PowerShell-only. Copy the
closest bundled style's `prompt.sh` and adapt it; `styles/sober/prompt.sh`
is the smallest. (Contributing a theme back to the repo? There it is
**required** — see [CONTRIBUTING.md](https://github.com/fcreme/TerminalStyles/blob/main/CONTRIBUTING.md).)

`tstyles` picks it up automatically on next module load — no
registration needed. The dir is the same regardless of install path
(bootstrap or PSGallery), and folders here **survive updates**: both
`tstyles update` (bootstrap re-install) and `Update-PSResource`
leave `%LOCALAPPDATA%\TerminalStyles\` untouched.

If you drop in a folder with the same name as a bundled theme, spelled
exactly the same, case included (e.g. `eva/`), your version wins —
useful for tweaking a bundled theme's prompt or palette without forking
the repo. A folder whose name differs only in case (`Eva/`) hides the
bundled theme too, because the list ignores case, but `tstyles reset`
then refuses a profile the bundled theme styled, and says why, unless
the bundled theme is the style you applied last.

That holds across updates too, including the bootstrap layout where the
install tree and this folder are the *same* directory. Each install
records a fingerprint of every style it places, so a bundled style you
have edited — or added a file to — is left alone by the next `tstyles
update` (it prints the names it kept) and by `tstyles uninstall`, which
also stops listing it for deletion. `tstyles list` calls it **yours** and
`tstyles delete` will remove it, the same as a style you wrote from
scratch. Put the shipped files back exactly and the style becomes the
install's again, so updates resume.

One bound, stated because it is a one-time hole and not a rule: the
fingerprint is written *by* an install. A folder you dropped in before
the first install that records one is overwritten once by that update —
the alternative, refusing to update any style the tool cannot vouch for,
would freeze bundled themes at whatever version you happen to have.

To contribute your theme back to the bundled catalog, see
[CONTRIBUTING.md](https://github.com/fcreme/TerminalStyles/blob/main/CONTRIBUTING.md) — short version: code-only folder
under `styles/<name>/` on `main`, background image (if any) flat-named
on the `gifs` branch, and the maintainer curates what gets bundled.

- **scheme.json** must contain a `name`.
  See [Microsoft's docs](https://learn.microsoft.com/en-us/windows/terminal/customize-settings/color-schemes).
- **theme.json**'s `colorScheme` must name a style `tstyles` lists,
  normally the folder's own name, spelled exactly, case included, and
  scheme.json's `name` must be exactly the same. A profile finds the
  scheme by it, and `tstyles reset` knows a profile is styled by it.
  Otherwise nothing from `theme.json` is written to Windows Terminal, and
  the apply says how to fix it. A copy of `eva` kept in a folder `myeva`
  with both names `eva` still applies. A style for the catalogue uses its
  folder's name for both, which `tstyles submit` checks.
- **theme.json** uses the literal string `"{{BACKGROUND_IMAGE}}"` for
  the background image field; `tstyles` substitutes the bundled
  `background.*` (or the user's `-BackgroundImage` flag if passed). On
  Windows Terminal only that placeholder takes either: a theme.json
  without it gets neither written, and the apply names the one it left
  out. With neither available no image is written: one tstyles installed
  is cleared, and one the user set stays. Only the keys `tstyles reset`
  knows on a Windows Terminal profile are applied: `colorScheme`,
  `tabTitle`, `tabColor`, `cursorShape`, `useAcrylic`, `opacity`,
  `experimental.retroTerminalEffect`, `font`, `padding`, `backgroundImage`,
  `backgroundImageOpacity`, `backgroundImageStretchMode` and
  `backgroundImageAlignment`, spelled exactly so. Reset removes them again,
  except a background image TerminalStyles did not install, and an empty
  `backgroundImage` on the profile, which it keeps because it is not an
  image TerminalStyles installed. Any other key, and a `backgroundImage`
  that is empty, or a network path or a URL rather than a file on this
  computer, is skipped, and the apply names it.
- A style whose **scheme.json** or **theme.json** will not parse is listed
  as unreadable and refused before anything is written, with a message
  naming the file.
- **profile.ps1** is copied to `current-style.ps1` on apply and
  dot-sourced from `$PROFILE` on shell startup.
- **background.gif / .png / .jpg / .jpeg** is applied when the style is
  selected. On Windows Terminal that needs theme.json's `backgroundImage`
  to be `"{{BACKGROUND_IMAGE}}"`; without it the image is not written
  there, and the apply says so. Priority order if multiple exist: `.gif >
  .png > .jpg > .jpeg`. Only contribute images you have the right to
  redistribute.

## Scenes

A style can hold **scenes**: variants of itself, each with its own colors,
that it changes between. No bundled style has scenes yet; the format is
documented so one can be built on it.

```
<name>/
├── scheme.json            # the style's own files are the `day` scene
├── theme.json
└── scenes/
    ├── night/
    │   ├── scheme.json    # a complete color scheme (this file makes the scene exist)
    │   └── theme.json     # only the fields that differ from the style's (optional)
    └── dusk/
        └── scheme.json
```

- A scene's name is one of `dawn`, `day`, `dusk`, `night`, `rain`, `snow`,
  `storm`, `fog`, in lower case. `day` is always the style's own top-level
  files; a `scenes/day/` folder is ignored.
- A scene's **scheme.json** is a complete color scheme, not a patch: every
  color the style needs is in it. Its `name` is ignored. The scene is
  written under the style's own scheme name, so Windows Terminal holds one
  scheme for the style however many scenes it has worn.
- A scene's **theme.json** holds only the fields that differ from the
  style's `theme.json`; every other field is the style's. It can change
  only fields the style's own `theme.json` has: a field that appears in the
  scene's file alone is ignored, because the next scene would have no value
  to put back. To vary a field by scene, give it a value in the style's own
  `theme.json` first. `colorScheme` in it is ignored, for the same reason
  as the scheme's `name`.
- **When the scene is chosen.** `tstyles <name>`, `tstyles random` and
  `apply.ps1` choose it each time they apply the style. It does not change
  while a tab sits open; apply the style again to move it on. The picker
  does not choose: it previews and applies the scene the style last wore.
- **The time of day** comes from the computer's clock. With no city stored
  it is four fixed hours: `dawn` from 06:00, `day` from 07:30, `dusk` from
  18:00 and `night` from 19:30. Once the user has given a city it is the
  real sun there: `dawn` from 30 minutes before sunrise to 60 after, `dusk`
  from 60 minutes before sunset to 30 after.
- **The weather scenes** are `rain` (rain, drizzle, showers), `snow`,
  `storm` (thunderstorms) and `fog`. A style that has at least one of them
  follows the weather: it asks the user for a city the first time it is
  applied and reads the weather for it from Open-Meteo. Any other sky,
  cloud included, shows the scene for the time of day. What is asked,
  what is sent and how to turn it off are in
  [Using tstyles](Using-tstyles.md#styles-that-follow-the-weather--city).
- The line under "Style applied" and `tstyles current` name the scene, as
  in `<name> (dusk)`. Piped or redirected, `tstyles current` prints the bare
  style name. The scene is remembered in `style-scenes.json` in the data
  dir, written only when an apply succeeds.
- A style does not need every scene. One it lacks falls back: a weather
  scene to the scene for the time of day, and that to `day`.
- A scene's file that will not parse is refused the same way as the
  style's own, naming it (`<name>'s scenes/night/scheme.json`), when the
  style is wearing that scene. A broken scene the style is not wearing does
  not stop it applying.
- A scene can have its own **background**: `scenes/<scene>/background.gif`
  (`.png`, `.jpg` and `.jpeg` too), found the same way as the style's own.
  A bundled style's scene backgrounds live on the `gifs` branch, flat-named
  `<style>-<scene>.<ext>`, and are downloaded into
  `cache\<style>\scenes\<scene>\` in the data dir by the apply that
  chooses the scene. The picker never downloads one: it shows a scene's
  background once it is there. A scene with no background of its own, or
  whose background has not arrived, shows the style's.
- `tstyles tune` works on a style's own files, its `day` scene, whatever
  scene the style is wearing. A style saved from one with scenes has no
  scenes: it keeps the colors it was saved with and shows the base style's
  own background. Saving over the style being tuned changes its own colors
  and keeps its scenes; saving over another style removes that style's
  scenes with the rest of it, and the question before the save says which.
- `profile.ps1` and `prompt.sh` are shared by every scene. A prompt that
  uses the terminal's 16 palette colors follows the scene; one with fixed
  RGB colors does not.

After adding a new style, regenerate the screenshot gallery so your
theme shows up on the [Styles](Styles.md) page:

```powershell
# Must be run from inside a Windows Terminal tab
pwsh -File .\scripts\capture-screenshots.ps1
git add docs/screenshots/
git commit -m "Refresh theme screenshots"
```

`capture-screenshots.ps1` iterates every installed theme, applies it,
takes one PNG of the WT window, then restores your original theme — so it
overwrites the rendered screenshots too. Check `git status` before adding
`docs/screenshots/`, and redraw any render you did not mean to replace with
`python3 scripts/make-preview.py <style>`.
