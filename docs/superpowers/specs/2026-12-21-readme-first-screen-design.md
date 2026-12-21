# README first screen: show it, install it, then explain it

Approved by the owner on 2026-12-21 ("yes please" to the design below).

## Intent

The README is the page that turns visitors into users and stars. The repo gets
about 70 unique visitors a fortnight (GitHub traffic, 2026-12-20), most of them
sent from Hacker News and GitHub itself, and the page loses them before it shows
what the tool does:

- The first screen is a dense paragraph about OSC and WezTerm, before the demo GIF.
- A 13-line WezTerm note (tabs, tmux, restarts) sits above Install.
- Install runs about 50 lines across five routes; the one line to try it is buried.
- The theme gallery, the strongest hook, comes after all of that, and its 20
  full-size GIFs weigh about 26 MB (plus 6.5 MB for the demo). In a trial on the
  four biggest (eva, umbrella, skyline, octopus), 320-px lossy copies were
  2.2 MB against 10.3 MB.

## Goals

- A visitor sees what it does (pitch + demo), how to get it (one copyable line
  for their platform) and what it looks like (the gallery) before any caveat.
- The gallery stays animated and gets light enough to load on a phone.
- What each terminal actually gets is one scannable table, held to the code.

## Non-goals

- No change to the tool, the wiki's long-form pages, the website
  (`docs/index.html`) or the Gallery listing text.
- No new install route. The quick start only reorders routes the README already
  documents.
- The demo GIF stays as it is (it is the showcase; its quality matters more than
  its weight).

## Anti-goals

- Deleting information. Long passages are folded into collapsed sections, not
  removed.
- A claim the code does not deliver. The capability table and every feature
  bullet must be true of the shipped code (CLAUDE.md: every user-facing message
  is a claim; a capability is a promise).
- Touching the runtime's backgrounds. `gifs/<name>.<ext>` at the branch root is
  what `Get-StyleBundledBackground` downloads; those files stay byte-identical.

## Approaches

1. **Reorder and fold (picked).** Keep the existing text; move the hook up
   (pitch, demo, quick start, gallery); fold the WezTerm note and the full
   install options into `<details>`; add a capability table and short feature
   bullets; serve the gallery from light copies. Least risk to the many tests
   that pin README wording, and nothing is lost.
2. **Full rewrite.** New copy throughout. More change for the same gain, and it
   discards wording that tests and the CHANGELOG pin.
3. **Move Install up only.** Cheapest, but leaves the dense first screen and the
   26 MB gallery.

## Design

Order of the new README:

1. Banner and badges: the current three, plus static shields.io badges for the
   MIT license and the platforms (Windows, macOS, Linux).
2. The pitch, two lines, keeping "arrow through 20 themes" and Enter/Esc.
3. The demo GIF.
4. **Quick start:** one copyable fenced block per platform, then `tstyles`.
5. **Gallery:** the 20-cell table, four per row, each cell a light copy linking
   to its full-size file.
6. **What changes where:** a table of terminal by colors and prompt / font /
   opacity / background, read off `Get-TerminalCapability`, with the sentence
   that credits WezTerm with the opacity and animated background.
7. **Features:** short bullets (Esc restores, make and tune your own, keep your
   own prompt, works from PowerShell 7, Windows PowerShell 5.1, zsh and bash).
8. `<details>` **WezTerm, one tab at a time:** the current paragraph.
9. `<details>` **All install options:** the current Install section.
10. Documentation, Contributing, License: unchanged.

Light gallery copies live at `gifs/thumbs/<name>.gif`, made by a committed
script so a new style gets one the same way. A subfolder, because the runtime
fetches only root files. Pushing them to the `gifs` branch needs the owner's OK.

New tests hold the new parts to the truth: the gallery lists every bundled style
once and links each copy to its full-size file; the capability table matches
`Get-TerminalCapability` row by row.

## Constraints (pinned by existing tests)

- `README-Theme-Count`: "arrow through N themes" with N = the folders in
  `styles/`; every "N themes" anywhere says the same N; a sentence with
  "opacity and animated background" has "WezTerm" in the 160 characters before.
- `README-Banner`: references `docs/banner.png` with alt text naming tstyles;
  never `gifs/tstyles-banner.png`.
- `Install-Docs`: `Install-PSResource -Name TerminalStyles`, then "Windows
  PowerShell 5.1", then the `iwr ... | iex` one-liner, in that order; never
  "rare on modern Windows".
- `Wiki-Links`: every wiki page is linked from the README, and every wiki link
  resolves.
- GitHub renders Markdown inside `<details>` only after a blank line following
  `<summary>`.

## Left to the builder

- The exact pitch, quick-start labels and feature wording, each checked against
  the code or the wiki before it is written.
- Which line each platform's quick start shows, chosen from the routes the README
  documents today and true for a first-time user on that platform.
- The copy parameters are decided: gifsicle at 320 px wide (210 px displayed,
  crisp at 1.5x), 96 colours, lossy 60. Measured on all 17 animated styles:
  7.9 MB against 26.3 MB (29%), the biggest copy 1.1 MB. Stronger settings
  (64 colours, lossy 100) saved only 1.2 MB more and streaked visibly on
  umbrella. The four-style trial in Intent overstated the saving.
- How the static styles (gitbash, sober, phosphor) show in the gallery: as today.
