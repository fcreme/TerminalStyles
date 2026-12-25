## FAQ and Troubleshooting

Each answer is short and links to the page that covers it in full.

### `tstyles` is not found in a new tab

The module is loaded by your `$PROFILE`. Run `tstyles register` once: it adds
the `Import-Module` line to the `$PROFILE` of each PowerShell engine on your
PATH, after a confirm prompt. It skips an engine that isn't installed; one
that couldn't load TerminalStyles it skips too, saying what to run there.
See [Install](Install.md#install).

### `Install-PSResource` is not recognized

Windows PowerShell 5.1, the one that comes with Windows, does not come with it.
Use the one-line installer there. See
[Alternate: bootstrap installer](Install.md#alternate-bootstrap-installer).

### A new shell prints `UnauthorizedAccess` on startup

Your `CurrentUser` execution policy is `Restricted`. Run
`Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`. See
[Execution policy](Install.md#execution-policy).

### I applied a style and only the colors changed

Colors reach every terminal that speaks OSC. The font, opacity, cursor shape
and background image have to be written into a config file the terminal reads,
and TerminalStyles writes four of those: Windows Terminal, Terminal.app,
WezTerm and VS Code-family editors. Applying a style names every part this
terminal cannot show. See
[What your terminal can show](Terminals-and-Shells.md#what-your-terminal-can-show).

### The background does not move on Terminal.app

Terminal.app shows a still first frame, and only in a new window:
`tstyles <name> -NewWindow`. See
[Background images on Terminal.app](Terminals-and-Shells.md#background-images-on-terminalapp).

### WezTerm shows no background

It needs one line in your own `wezterm.lua`, added by hand above
`return config`. `tstyles` prints that line until it can see it in your config.
See [Animated backgrounds on WezTerm](Terminals-and-Shells.md#animated-backgrounds-on-wezterm).

### My Oh My Posh or Starship prompt was replaced

Apply with `-KeepPrompt`: you get the style's colors, cursor, font and
background, and your prompt stays. See
[Keeping your own prompt](Using-tstyles.md#keeping-your-own-prompt-oh-my-posh--starship).

### zsh or bash tabs get the colors but not the prompt

Run `tstyles shell-init` to add the loader to your rc files; `tstyles
shell-remove` takes it out. This is a macOS and Linux feature: it does not work
in Git Bash on Windows. See
[Styling zsh and bash](Terminals-and-Shells.md#styling-zsh-and-bash).

### VS Code did not keep the style after a restart

TerminalStyles asks once per editor before it writes that editor's
`settings.json`; `tstyles vscode` shows the answer on record and `tstyles
vscode on` changes it. It also refuses when it cannot tell which editor it is
in: with `git.terminalAuthentication` turned off, or in a remote terminal. See
[VS Code, Cursor, VSCodium and Windsurf](Terminals-and-Shells.md#vs-code-cursor-vscodium-and-windsurf).

### The style went to the wrong Windows Terminal profile or build

`-Target` names the profile. With more than one Windows Terminal build
installed, open a tab in the one you want, or set `$env:TSTYLES_WT_SETTINGS`
for the session. See
[Which profile a style lands on](Using-tstyles.md#which-profile-a-style-lands-on--target).

### Windows Terminal's `settings.json` is broken

Restore one of the two copies tstyles keeps beside it: the rolling
`settings.json.bak` holds the file from before the most recent command that
changed it (a preview, or a menu closed with Esc, does not count), and the
first copy, `settings.json.bak-<timestamp>`, the file from
before tstyles first changed it, or from before your first change after
updating if you used a version that did not keep that copy. Restoring the
first copy also undoes every change made to the file since. See
[Recovering from a bad write to `settings.json`](Scripting-and-Recovery.md#recovering-from-a-bad-write-to-settingsjson).

### I deleted a style by mistake

Deleted styles stay in the trash for 7 days. `tstyles trash` lists them and
`tstyles restore <name>` puts one back. See
[Deleting a style, and changing your mind](Using-tstyles.md#deleting-a-style-and-changing-your-mind).

### I installed both from PSGallery and with the bootstrap script

Whichever your `$PROFILE` loads wins. `tstyles uninstall` removes that copy,
and its last lines name the other with the command that removes it; run that
next. See [Known Limitations](Known-Limitations.md).
