
<p align="center">
  <img src="docs/banner.png" width="600" alt="tstyles — switch terminal themes live">
</p>

<p align="center">
  <a href="https://github.com/fcreme/TerminalStyles/actions/workflows/test.yml"><img src="https://github.com/fcreme/TerminalStyles/actions/workflows/test.yml/badge.svg" alt="Tests"></a>
  <a href="https://www.powershellgallery.com/packages/TerminalStyles"><img src="https://img.shields.io/powershellgallery/v/TerminalStyles?logo=powershell&label=PSGallery" alt="PowerShell Gallery"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT"></a>
  <img src="https://img.shields.io/badge/platform-Windows%20%7C%20macOS%20%7C%20Linux-lightgrey" alt="Platforms: Windows, macOS, Linux">
</p>

**Preview terminal themes in the tab you’re using.** Run `tstyles` and arrow through 20 themes.
Press **Enter** to keep one or **Esc** to restore your previous look.
Keep your existing prompt with `-KeepPrompt`, even if you use Starship or Oh My Posh.

**[Try the browser demo](https://fcreme.github.io/TerminalStyles/#demo)** · [Compare and build themes](https://fcreme.github.io/TerminalStyles/studio/) · [Install](#quick-start) · [Check terminal support](#what-changes-where)

<p align="center">
  <img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/picker-demo.gif" width="720" alt="Arrowing through the style picker, each theme previewing live in the terminal">
</p>

## Quick start

**Already using PowerShell 7?** Try it on Windows, macOS or Linux without editing your profile.

```powershell
Install-PSResource -Name TerminalStyles
Import-Module TerminalStyles -DisableNameChecking
tstyles
```

**Windows**, in PowerShell (Windows PowerShell 5.1, which comes with Windows, or
PowerShell 7):

```powershell
iwr -useb https://raw.githubusercontent.com/fcreme/TerminalStyles/main/install.ps1 | iex
tstyles
```

**macOS or Linux without PowerShell**, with Homebrew, which brings PowerShell along:

```sh
brew install fcreme/terminalstyles/terminalstyles
pwsh -NoProfile -Command 'Import-Module "$(brew --prefix)/opt/terminalstyles/libexec/TerminalStyles.psd1" -DisableNameChecking; tstyles register'
```

The second line asks before it adds TerminalStyles to your PowerShell
`$PROFILE`. Then open a new PowerShell tab (`pwsh`) and run `tstyles`. To style
zsh and bash too, run `tstyles shell-init` once. Every other way to install is
under **All install options** below and in the
[Install](https://github.com/fcreme/TerminalStyles/wiki/Install) guide.

## Themes

Open [neon-rain in the browser picker](https://fcreme.github.io/TerminalStyles/?theme=neon-rain#demo)
or pick another theme and use **Copy link** to share your selection.

<table>
  <tr>
    <td align="center"><b>umbrella</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/umbrella.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/umbrella.gif" width="210" alt="umbrella"></a></td>
    <td align="center"><b>eva</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/eva.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/eva.gif" width="210" alt="eva"></a></td>
    <td align="center"><b>ex-machina</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/ex-machina.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/ex-machina.gif" width="210" alt="ex-machina"></a></td>
    <td align="center"><b>forest</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/forest.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/forest.gif" width="210" alt="forest"></a></td>
  </tr>
  <tr>
    <td align="center"><b>garden-rain</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/garden-rain.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/garden-rain.gif" width="210" alt="garden-rain"></a></td>
    <td align="center"><b>gitbash</b><br><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/gitbash.png" width="210" alt="gitbash"></td>
    <td align="center"><b>golden-forest</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/golden-forest.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/golden-forest.gif" width="210" alt="golden-forest"></a></td>
    <td align="center"><b>kitty</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/kitty.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/kitty.gif" width="210" alt="kitty"></a></td>
  </tr>
  <tr>
    <td align="center"><b>lain</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/lain.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/lain.gif" width="210" alt="lain"></a></td>
    <td align="center"><b>marquee</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/marquee.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/marquee.gif" width="210" alt="marquee"></a></td>
    <td align="center"><b>neon-rain</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/neon-rain.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/neon-rain.gif" width="210" alt="neon-rain"></a></td>
    <td align="center"><b>rain</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/rain.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/rain.gif" width="210" alt="rain"></a></td>
  </tr>
  <tr>
    <td align="center"><b>snowday</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/snowday.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/snowday.gif" width="210" alt="snowday"></a></td>
    <td align="center"><b>sober</b><br><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/sober.png" width="210" alt="sober"></td>
    <td align="center"><b>tombraider</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/tombraider.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/tombraider.gif" width="210" alt="tombraider"></a></td>
    <td align="center"><b>koholint</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/koholint.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/koholint.gif" width="210" alt="koholint"></a></td>
  </tr>
  <tr>
    <td align="center"><b>skyline</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/skyline.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/skyline.gif" width="210" alt="skyline"></a></td>
    <td align="center"><b>phosphor</b><br><img src="docs/screenshots/phosphor.png" width="210" alt="phosphor"></td>
    <td align="center"><b>christmas</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/christmas.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/christmas.gif" width="210" alt="christmas"></a></td>
    <td align="center"><b>octopus</b><br><a href="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/octopus.gif"><img src="https://raw.githubusercontent.com/fcreme/TerminalStyles/gifs/thumbs/octopus.gif" width="210" alt="octopus"></a></td>
  </tr>
</table>

## What changes where

| Terminal | Colors and prompt | Font | Opacity | Background |
|---|---|---|---|---|
| Windows Terminal | ✅ | ✅ | ✅ | ✅ animated |
| Windows Terminal, in a WSL tab | ✅ | — | — | — |
| WezTerm on macOS and Linux | ✅ | — your own | ✅ | ✅ animated |
| WezTerm on Windows | ✅ | ✅ | ✅ | ✅ animated |
| Terminal.app | ✅ | — | — | ✅ still, in a new window |
| VS Code terminal | ✅ | ✅ once you allow it | — | — |
| iTerm2, Ghostty, kitty, Alacritty and others | ✅ | — | — | — |

The palette, the cursor color and the prompt repaint instantly on any terminal
that speaks OSC color sequences. On **Windows Terminal** the font, opacity and
animated background come with them, and on **WezTerm** the
opacity and animated background do; off Windows, WezTerm leaves the font to
your own `wezterm.lua`. A WSL tab can't reach Windows Terminal's settings, so
it gets the rest when you apply the style from a PowerShell tab of the same
window, naming the WSL profile: `tstyles eva Ubuntu`.

## Features

- **Share a palette.** `tstyles share` saves the active theme as `terminalstyles.svg`.
  Use `tstyles share eva -OutputPath eva.svg` to export a named theme without applying it.
  The image includes a sample prompt and colors. Nothing is uploaded.

- **Esc means undo.** Every theme previews in the tab you are in, and Esc puts
  back exactly how it looked before. All in one command, all non-destructive.
- **Works where you are:** Windows Terminal, macOS Terminal.app, iTerm2 and any
  terminal that speaks OSC color sequences; in zsh and bash, not just
  PowerShell; on PowerShell 7 and Windows PowerShell 5.1.
- **Keeps your prompt.** `tstyles <name> -KeepPrompt` leaves Oh My Posh or
  Starship in charge.
- **Make your own.** `tstyles create` builds a style from any picture on your
  computer: it pulls a palette from the image, lets you change any colour, pick
  a font, a cursor and a prompt, and previews every step live in the tab you
  are in. Esc puts everything back. The creator needs Windows Terminal for now.
- **Share it.** `tstyles submit <name>` packs a style up and opens a GitHub form
  if you'd like it in the bundled set.
- **WezTerm styles one tab at a time** on macOS and Linux; the details are
  below.

<details>
<summary><b>WezTerm styles one tab at a time</b></summary>

**WezTerm styles one tab at a time** (macOS and Linux, once your `wezterm.lua` has
the one `require` line that the first `tstyles <name>` prints). `tstyles <name>`
restyles the tab you run it in and leaves the others alone. WezTerm draws one
background per window, so a window shows the style of its active tab and changes
as you switch tabs. A new tab opens in the last style applied anywhere, and a
split takes the style of its tab. WezTerm forgets each tab's own style when it
quits; after a restart every tab opens in the last style applied. Font, size and
padding are no longer set by a style there: they come from your own
`wezterm.lua` (`tstyles font <name>` prints the line that sets it). For the keys
a style does set (colours, background, opacity, blur, cursor, tab colour), a
styled tab wins over your own lines, a `colors` table included. Inside tmux,
WezTerm hears which style a tab wears only with `set -g allow-passthrough on`
(not tested on a real tmux). On Windows, WezTerm keeps restyling every tab.

</details>

<details>
<summary><b>All install options</b></summary>

**PowerShell 7**, on Windows, macOS or Linux:

```powershell
Install-PSResource -Name TerminalStyles
Import-Module TerminalStyles -DisableNameChecking
```

On macOS and Linux this needs PowerShell first — `brew install powershell`,
or see [Requirements](https://github.com/fcreme/TerminalStyles/wiki/Install#requirements).

**Windows PowerShell 5.1**, the one that comes with Windows:

```powershell
iwr -useb https://raw.githubusercontent.com/fcreme/TerminalStyles/main/install.ps1 | iex
```

That one-line installer loads TerminalStyles in every new tab by itself. After
the PowerShell 7 commands, add the `Import-Module` line to your `$PROFILE` for
the same, or run `tstyles register` once and it does that for you, with a
confirm prompt first. It writes to the `$PROFILE` of each PowerShell engine it
finds on your PATH — on Windows that is pwsh 7 and Windows PowerShell 5.1; on
macOS and Linux, `pwsh` and `pwsh-preview` — and writes once where two of them
share one file. One that couldn't load TerminalStyles it skips, saying what to
run there. The prompt names each file first. Then:

```powershell
tstyles
```

Arrow keys preview each style live, Enter keeps it, Esc cancels.

Or with a package manager, which then owns the install (`tstyles update`
and `tstyles uninstall` hand over to it):

```sh
# Windows, Scoop
scoop bucket add terminalstyles https://github.com/fcreme/scoop-terminalstyles
scoop install terminalstyles

# macOS / Linux, Homebrew (brings PowerShell with it)
brew install fcreme/terminalstyles/terminalstyles
```

Then run `tstyles register` once, as above. For Homebrew, import it by
path that first time: `pwsh -NoProfile -Command 'Import-Module "$(brew --prefix)/opt/terminalstyles/libexec/TerminalStyles.psd1" -DisableNameChecking; tstyles register'`.

The one-line installer works in PowerShell 7 too: see the
[bootstrap installer](https://github.com/fcreme/TerminalStyles/wiki/Install#alternate-bootstrap-installer)
for what it does.

</details>

## Documentation

The full guide is in the [wiki](https://github.com/fcreme/TerminalStyles/wiki):

- [Install](https://github.com/fcreme/TerminalStyles/wiki/Install): PSGallery and bootstrap installs, requirements, execution policy
- [Using tstyles](https://github.com/fcreme/TerminalStyles/wiki/Using-tstyles): the picker, every subcommand, tuning, fonts, `-KeepPrompt`, `-Target`, reset
- [Styles](https://github.com/fcreme/TerminalStyles/wiki/Styles): the bundled catalog, with screenshots
- [Terminals and Shells](https://github.com/fcreme/TerminalStyles/wiki/Terminals-and-Shells): macOS, Linux, zsh and bash, what each terminal can show, WezTerm, Terminal.app, VS Code and its forks
- [Background Images](https://github.com/fcreme/TerminalStyles/wiki/Background-Images)
- [Scripting and Recovery](https://github.com/fcreme/TerminalStyles/wiki/Scripting-and-Recovery): `apply.ps1`, and getting `settings.json` back
- [Updating and Uninstalling](https://github.com/fcreme/TerminalStyles/wiki/Updating-and-Uninstalling)
- [Creating a Style](https://github.com/fcreme/TerminalStyles/wiki/Creating-a-Style)
- [Known Limitations](https://github.com/fcreme/TerminalStyles/wiki/Known-Limitations)
- [FAQ and Troubleshooting](https://github.com/fcreme/TerminalStyles/wiki/FAQ-and-Troubleshooting)

The wiki is generated from [`docs/wiki/`](docs/wiki), so changes to it go
through a pull request like any other.

## Contributing

<a href="https://hub.xerj.org/contributors/fcreme.html"><img src="https://hub.xerj.org/contributors/fcreme/badge.svg" alt="XERJ Corpus Hub contributor"></a>

Bug reports, feature ideas, and new themes are all welcome — see
[CONTRIBUTING.md](CONTRIBUTING.md). Themes are the easiest way in:
pitch one with a [theme idea issue](https://github.com/fcreme/TerminalStyles/issues/new/choose),
or grab a [`good first issue`](https://github.com/fcreme/TerminalStyles/labels/good%20first%20issue).

## License

MIT — see [LICENSE](LICENSE).
