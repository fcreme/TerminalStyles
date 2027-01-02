## Use

### Interactive picker

```powershell
PS C:\> tstyles
```

Arrow-key menu, with a 5-color swatch next to each style so you can see
the palette before previewing:

```
  Choose a style for 'PowerShell'
  Up/Down to preview, Enter to keep, Esc to cancel

   > umbrella         ██████████
     eva              ██████████
     ex-machina       ██████████
     ...
```

As you arrow up/down, the terminal actually changes in real time: the
palette, the foreground and the cursor color, on every terminal that
speaks OSC. On Windows Terminal the font, opacity and background GIF
follow a beat later, once the keypresses stop. Press **Enter** to keep
the highlighted style, **Esc** to revert to how things looked before
you ran `tstyles`.

### Subcommands

```powershell
tstyles umbrella                  # Apply a specific style directly (no picker)
tstyles list                      # List all themes; '*' marks the active one, 'yours' marks yours
tstyles current                   # Print just the active style name
tstyles share                     # Save the active palette to terminalstyles.svg
tstyles share eva -OutputPath eva.svg  # Save a named style without applying it
tstyles show <name>               # Preview a style's colours, then put the terminal back. Applies nothing.
tstyles random                    # Pick a random style and apply it
tstyles reset                     # Take the style off the active profile
tstyles tune [name]               # Live-tune brightness/saturation/opacity/font; save as a style
tstyles create                    # Windows Terminal: make a new style step by step from an image, previewed live
tstyles submit <name>             # offer a style you made for the bundled catalogue (opens a GitHub form)
tstyles delete [name]             # Delete a style you made (bundled styles are refused)
tstyles trash                     # List deleted styles, and how long each one has left
tstyles restore [name]            # Put a deleted style back; never overwrites a live one
tstyles font [name]               # List coding fonts, or install one and apply it
tstyles register                  # Auto-add `Import-Module TerminalStyles ...` to the $PROFILE of each engine that can load it
tstyles shell-init                # Style zsh/bash too: add the loader to ~/.zshrc, ~/.bashrc, ~/.bash_profile
tstyles shell-remove              # Remove that zsh/bash loader again
tstyles profiles [-Clean]         # macOS: Terminal.app profiles this tool left behind; -Clean removes the copies it recorded making
tstyles vscode [on|off]           # VS Code: show, allow (on) or undo and stop (off) saving styles to settings.json
tstyles update                    # PSGallery: Update-PSResource (Update-Module without it). Bootstrap: re-run installer.
tstyles uninstall                 # Remove module + strip $PROFILE loader. Preserves user state.
tstyles uninstall -DeleteData     # As above, plus delete %LOCALAPPDATA%\TerminalStyles\ entirely.
tstyles help [command]            # Show all commands, or details for one
```

Tab completion works on the subcommand and style names:
`tstyles u<TAB>` cycles `umbrella`, `uninstall`, `update`. `tstyles delete
<TAB>` offers only the styles you may delete, and `tstyles restore <TAB>`
only the names sitting in the trash.

### Deleting a style, and changing your mind

`tstyles delete <name>` never erases: it **moves** the folder to
`.deleted/<name>-<timestamp>` in your data dir and keeps it for **7
days**. `tstyles trash` lists what is in there, when each one went and
how many of its days are left; `tstyles restore <name>` moves the newest
copy back under the plain name — the timestamp does not come with it.

A restore refuses rather than overwriting: if you have since made a new
style under that name, it says so and leaves the trashed copy where it
is. Nothing in the trash is erased until the **next** `tstyles delete`,
which lists every expired folder in red on the screen you confirm.

### Tuning a theme

```powershell
tstyles tune            # tune the active style
tstyles tune eva        # tune a specific style
```

Opens a live editor with arrow-key sliders for **brightness**,
**saturation**, **opacity**, **font face**, and **font size**. Up/Down
selects a knob, Left/Right adjusts it, **R** resets colors, **Enter** saves,
**Esc** reverts. Colors retint instantly; opacity/font follow a beat
later (one Windows Terminal reload).

The **font face** knob cycles every monospace font installed on your machine
(curated favorites first), so your own coding fonts show up automatically.

A theme that sets no opacity or font shows `(not set)` on that knob, and a save
leaves it out unless you change it.

On save you choose **Overwrite** or **Save as** a new name. What Overwrite
means depends on where the style lives, and the prompt says which: for a
**bundled** theme it shadows the original, which stays in the module and
comes back if you delete your copy; for a theme that exists only in your
user-styles dir it *replaces* that theme, so it asks first.

A **Save as** under the name of a style you already have replaces that
style -- its own background image, `meta.json` and `README.md` included --
and the question it asks first names whichever of those are there. A folder
under that name that is not a style yet (it has no `scheme.json`) keeps
everything in it; if the save would overwrite a file there, it asks first
and names it.

Either way the result lands in your user-styles dir as a full style — so it
shows up in `tstyles list`, the picker, and tab-completion, and survives
`tstyles update` and `tstyles uninstall` even when it carries a bundled
theme's name. It inherits the base theme's background, and a small
`tune.json` records what you chose.

The tuner opens on the colors your theme has now. While those are still the
theme you tuned *from* plus the brightness and saturation you saved, the
sliders come back where you left them, as after a **Save as**. Otherwise they
start at 0: after you **Overwrite** a theme that wasn't tuned from another
one, because its new colors are its own and the same adjustments on top would
darken or saturate it twice over; and when the theme you tuned from has
changed or is gone, which the tuner tells you. The opacity and font you saved
come back either way.

### Installing a coding font

```powershell
tstyles font                      # list the catalog, with installed/installable markers
tstyles font 'JetBrains Mono'     # install it (if needed); on Windows Terminal, apply it too
```

Six curated fonts are available — **JetBrains Mono**, **Fira Code**,
**Cascadia Code**, **Hack**, **Source Code Pro**, and **IBM Plex Mono**.
Each is downloaded from its official GitHub release, checked against a
**pinned SHA-256** before anything is unpacked, and installed **per-user**
into `%LOCALAPPDATA%\Microsoft\Windows\Fonts` — no administrator rights
needed, and nothing is written outside your profile.

Already-installed fonts are detected and skipped, so re-running the
command is cheap. Once a font is installed it also shows up in the
`tstyles tune` font-face knob and in the picker, alongside the monospace
fonts you already had.

Applying the font to a profile is a **Windows Terminal** thing —
`settings.json` is the only config file `tstyles font` writes. On every
other terminal the install is the whole job, and the command says so. The
font is then chosen in your terminal's own settings — or, on VS Code with
saving on, and on WezTerm on Windows, by the applied style: `tstyles tune`
saves a font into a style. WezTerm on macOS and Linux takes its font from your
own `wezterm.lua`.

The first time you run `tstyles`, a one-time prompt offers to install the
whole set. Decline it and you're never asked again — `tstyles font` is
always there if you change your mind.

### Keeping your own prompt (Oh My Posh / Starship)

Applying a style normally also sets that style's prompt and banner. If you run
a prompt engine like **Oh My Posh** or **Starship**, add `-KeepPrompt` to get
the style's colors, cursor, font, and background **without** touching your
prompt:

```powershell
tstyles eva -KeepPrompt        # eva's look; your prompt stays
```

The scriptable `apply.ps1` accepts the same flag (`apply.ps1 -KeepPrompt`,
with `-NoProfile` kept as an alias). A `-KeepPrompt` apply is still reported by
`tstyles current` and the `*` in `tstyles list`: both go by the style record that
every apply writes, and compare the installed prompt with each style's only when
it is not the recorded style's.

### Styles that follow the weather (`-City`)

A style can have scenes for the time of day and for the weather (see
[Creating a Style](Creating-a-Style.md#scenes)). One with a `rain`, `snow`,
`storm` or `fog` scene follows the weather where you are. No bundled style
has a weather scene yet; this is what one you make or install does.

The first time you apply such a style with `tstyles <style>`, it says which
service it will contact and what it will send, then asks once:

```
  City for the weather [Madrid] (or "none" to go by the clock):
  Found: Madrid, Spain. Use it? [Y/n]:
```

The name in brackets is only a suggestion, read from your computer's time
zone. Nothing is kept until you confirm the place that was found. Answer
`none` and the style goes by the clock and does not ask again.

```powershell
tstyles <style> -City Oslo     # change the city
tstyles <style> -City ''       # forget it and stop the lookup
```

**What is contacted, and what is sent.** The weather comes from
[Open-Meteo](https://open-meteo.com/), which needs no account.

- When you give a city, its name goes to `geocoding-api.open-meteo.com`,
  once, to find its coordinates.
- After that only those coordinates, rounded to a tenth of a degree (about
  11 km), go to `api.open-meteo.com`, to ask for the current weather code.
- A weather code that was read is reused for 60 minutes, and a request
  that failed is not retried for 5 minutes. Only `tstyles <style>` makes
  the request, and it waits at most 2 seconds for the answer.
- The picker, `tstyles random`, `apply.ps1` and saving in the tuner never
  ask you anything and never contact the service. `tstyles random` and
  `apply.ps1` use weather fetched within the hour if there is some, and the
  clock otherwise; the picker previews and applies the scene the style last
  wore.
- A session with no console (a script, a pipe) is never asked for a city.
  `tstyles <style>` there still reads the weather for a city you stored,
  and `-City <name>` still looks the name up.
- The request identifies itself as `TerminalStyles-Weather` and carries no
  key, cookie or account. Like any web request, it shows the service your
  IP address.

**What is kept.** `weather.json` in your data dir holds the city's name
and country, the rounded coordinates, the last weather code and when it
was fetched, and the time of a request that failed.
Switching style, `tstyles reset` and `tstyles delete` leave it, so you are
asked once; `-City ''` replaces it with a note that you want no city, and
`tstyles uninstall -DeleteData` removes it with the rest of the data dir.

**Without a city, or offline,** the style still changes with the time of
day: by four fixed hours with no city, and by the real sunrise and sunset
at your city once one is stored, worked out on your computer with no
request. When `tstyles <style>` cannot read the weather it goes by the time
of day, and its "Style applied" line names no weather scene.

`-City` can be given with any style. One that has no weather scene says so,
and keeps the city for the styles that do.

Open-Meteo's free service is for non-commercial use; see
[its terms](https://open-meteo.com/en/terms) if you use such a style at
work. [Weather data by Open-Meteo.com](https://open-meteo.com/), licensed
CC BY 4.0.

### Which profile a style lands on (`-Target`)

On Windows Terminal a style is written to one profile — by default the one the
tab you are sitting in uses. `-Target` names a different one:

```powershell
tstyles eva -Target 'Ubuntu'   # style that profile instead of this tab's
tstyles eva -Target defaults   # style profiles.defaults: everything inherits it
```

That profile lives in the `settings.json` of the Windows Terminal the tab
belongs to — Stable, Preview, Canary, or an unpackaged or portable copy.
Windows Terminal does not tell the shell which build it is, so tstyles reads it
off the process the session runs under. When that process does not lead back to
a running Windows Terminal (a program in between has exited, say) and more than
one build has a `settings.json`, it lists them and edits none: open a new tab
in the one you want and run it there, or set `$env:TSTYLES_WT_SETTINGS` to that
build's `settings.json` for the session. That variable wins over the detection
wherever it is set, so with more than one build installed keep it out of
`$PROFILE`, which every build's tabs run.

**`defaults` is a target name, not a placeholder.** It is Windows Terminal's
`profiles.defaults` block, which every profile that does not set a field itself
inherits — so a style applied there reaches all of them at once. A later style
that writes no background image (it has none, it could not be fetched, or its
theme.json has no `{{BACKGROUND_IMAGE}}` to take it) clears the image
TerminalStyles put on `defaults` when it is applied there. Applied to a profile
showing an image TerminalStyles installed, it clears that image from
`defaults` too: every profile inheriting it loses it, and the apply says so.
The tool offers the name — it is first in the list a mistyped `-Target` prints,
and first in the menu `apply.ps1` shows when you do not pass one — so it is
documented here rather than only in that error message.

`tstyles reset` takes the same `-Target`, including `defaults`.

### Resetting a profile

To take a style off a profile:

```powershell
tstyles reset                  # the active profile
tstyles reset -Target 'Ubuntu' # a specific profile
tstyles reset -Target defaults # the block every profile inherits from
```

This removes the colour scheme, tab title, tab colour, cursor, acrylic,
opacity, retro effect, font and padding keys whatever their value — a face set
with `tstyles font` included — and the background only when TerminalStyles
installed that image, no image shows, or a `tstyles create` preview left it
there. An empty `backgroundImage` on the profile stays, though it shows no
image, because it is not an image TerminalStyles installed. It also removes
the now-unused color scheme, and restores your own
prompt (open a new tab to see it). In Windows Terminal every PowerShell tab
shares one prompt, so yours comes back once no profile that runs PowerShell,
and not `profiles.defaults`, is still styled — or, if the prompt is the one of
the style you reset, once none of them wears that style. The reset says when
the style's prompt stays. In any other terminal it is removed whatever Windows
Terminal still wears. It writes a `settings.json.bak` first, on Windows
Terminal only. In a VS
Code-family terminal whose editor you let TerminalStyles save styles to, the
reset also takes the style back out of that editor's `settings.json`, from its
record: earlier values come back, and a key you changed by hand since is left
alone and named. No `.bak` is written for that. Elsewhere there is no
`settings.json` to strip: the reset is an escape sequence handing color control
back to the terminal's own profile, so there is nothing to back up and no
`.bak` is written. In WezTerm off Windows, with the `require` line in your
`wezterm.lua`, the reset puts the tab you run it in back to your own look and
makes new tabs open unstyled; other open tabs keep their styles (see
[Terminals and Shells](Terminals-and-Shells.md#animated-backgrounds-on-wezterm)).
Without that line, and on Windows, the profile includes the module TerminalStyles
generated, `~/.config/wezterm/terminalstyles.lua`, so the reset rewrites
it to one that applies nothing: the tab you reset in and every new tab come up
in your own `wezterm.lua`, and other open tabs lose what the module set.
WezTerm keeps colors an escape sequence set as that tab's own, though, so the
tab you applied a style in can keep its colors until you close it or run
`tstyles reset` there. A reset run in another terminal leaves the module alone,
as it leaves VS Code's `settings.json`. On a Windows Terminal profile, keys
other than those thirteen — colour scheme, tab title, tab colour, cursor,
acrylic, opacity, retro effect, font, padding and the four background-image
keys — are left alone. A value a style replaced does not come back: the first
copy tstyles kept, `settings.json.bak-<timestamp>`, may still have it (see
[Recovering from a bad write to `settings.json`](Scripting-and-Recovery.md#recovering-from-a-bad-write-to-settingsjson)).
A background image you set yourself stays, unless a `tstyles create` preview
left it there.

If you styled `profiles.defaults` (`tstyles eva -Target defaults`), a reset of
one profile also has to deal with what that profile *inherits* — Windows
Terminal resolves every profile against `profiles.defaults`, so stripping the
entry alone hands the window straight back to the inherited copy. A background
image on `profiles.defaults` that TerminalStyles put there is cleared with the
profile only when the profile would be left showing it, with no image of its
own after the reset, and the command says so, because that clears it for every
profile inheriting it. An inherited **color scheme** is not: removing it would
restyle every other profile on a command that named one. Reset says which
scheme is still coming from `profiles.defaults` and how to clear it
(`tstyles reset -Target defaults`) rather than reporting an unstyled default you
would not see.
