# eva

> *"Anta baka?"*

Neon Genesis Evangelion aesthetic — coral-red CRT palette with mustard
yellow overlay (Eva's status displays) over pale pink-white text, pulled
directly from Asuka / Unit-02 stills.

## Includes

- **scheme.json** — coral-red / yellow / pink-white palette on near-black.
- **theme.json** — filledBox cursor (CRT block feel), Cascadia Code
  semi-bold, GIF scaled to cover the window (`uniformToFill`) and centered at
  0.35 opacity. The square GIF is cropped to the window's shape: centered, the
  crop takes the top of her hair and the EXT3 label and keeps her face. Drawn
  whole, it left plain bars either side of any window that isn't square.
- **profile.ps1** — becomes the active prompt (`current-style.ps1`) when the style is applied:
  - 2-line prompt: `[PILOT // EVA-02] [LOC: <path>]` / `>`
  - Startup banner: NERV operations readout with Asuka's signature line
  - PSReadLine syntax colors tuned to the palette
  - History-based inline predictions
  - Tab title set to `EVA // NERV`
- **prompt.sh** — the same prompt and banner for zsh and bash.
- **background.gif** — the bundled body-scan loop (3.0 MB).
  Not in this folder: background images live flat-named on the
  [`gifs` branch](https://github.com/fcreme/TerminalStyles/tree/gifs) and are
  fetched into your cache on first use, so `main` stays binary-free.
- **meta.json** — the one-line description and quote `tstyles` shows when you pick it.

## Best paired with

The bundled `background.gif` (Asuka / Eva-02), or any cool-warm pixel-art
animation with strong red CRT scanlines.

## Preview

```
+----------------------------------------------+
|  NERV // EVA-02 PILOT INTERFACE              |
|  SOHRYU, ASUKA LANGLEY :: SYNC: 89%          |
|  ANTA BAKA?                                  |
+----------------------------------------------+

[PILOT // EVA-02] [LOC: C:\Users\felip]
> _
```

`docs/screenshots/eva.png` is **rendered**, not captured, by
`scripts/make-preview.py` — see the note in `styles/koholint/README.md`.
