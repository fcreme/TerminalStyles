## Background image

Each bundled style has its own animated background, hosted on the
[`gifs` branch](https://github.com/fcreme/TerminalStyles/tree/gifs) of
this repo. `tstyles` lazy-fetches each one on first use of the style and
caches it under `%LOCALAPPDATA%\TerminalStyles\cache\<name>\`, so the
install stays small (~900 KB instead of ~10 MB). On Windows Terminal,
picking a style auto-applies the image and the arrow keys cycle the
background live alongside the colors / cursor / font. Terminal.app takes
one through a generated profile, which means a new window and a still
frame (see [Background images on Terminal.app](Terminals-and-Shells.md#background-images-on-terminalapp)). **WezTerm** shows one live in the running window and is the
only terminal off Windows that animates it — see [Animated backgrounds on
WezTerm](Terminals-and-Shells.md#animated-backgrounds-on-wezterm). Every other terminal gets the colors and the prompt, but no image.

To override the bundled image with your own:

```powershell
tstyles -BackgroundImage "C:\Users\me\Pictures\moody.gif"
```

To remove the background instead:

```powershell
tstyles -BackgroundImage ""
```

The empty string removes the profile's own image, and one TerminalStyles
put on `profiles.defaults`; an image you set on `profiles.defaults` still
shows. With `-Target defaults` it removes the image there, whoever set it.

Switching to a style that has no bundled image clears the previous
style's background rather than leaving it showing through. A style that
writes an image of its own replaces yours while it is applied, and
`tstyles reset` does not bring yours back; the first copy of
`settings.json` tstyles kept, `settings.json.bak-<timestamp>`, may still
have it (see [Recovering from a bad write to `settings.json`](Scripting-and-Recovery.md#recovering-from-a-bad-write-to-settingsjson)).
A style that writes no image leaves an image **you** set — your own
picture, or Windows Terminal's `desktopWallpaper` — where it is. So does
`tstyles reset`, unless a `tstyles create` preview left it there. Reset
also keeps an empty `backgroundImage` on the profile, which shows no image
and hides any the profile would inherit from `profiles.defaults`: it is
not an image TerminalStyles installed. An image you give with
`-BackgroundImage <path>` from outside TerminalStyles' own folders counts
as yours: resetting the target you gave it to keeps it, with the opacity,
stretch mode and alignment the style wrote, and names it. One under those
folders, such as the GIF a style downloads into TerminalStyles' cache or a
style's own `background.*`, counts as TerminalStyles', and reset removes
it.
