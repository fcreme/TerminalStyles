# octopus

A halftone octopus over the reef. A red octopus hovers in deep blue water,
waving and curling its eight sucker-lined arms, while bubbles rise past it
and weed sways over the sand between the rocks and coral. The terminal
takes its colours from the octopus: cream text like its suckers, an orange
cursor like its mantle, deep sea navy underneath.

No banner -- the octopus is the show, in the same vein as christmas and
snowday.

The background loops seamlessly every twelve seconds: the arms, the
mantle's bob, breathing and sway, the weed and every bubble are back where
they started when the loop restarts, so it never jumps. The water and its
light rays hold still.

`docs/screenshots/octopus.png` is **rendered**, not captured, by
`scripts/make-preview.py` — see the note in `styles/koholint/README.md`.
It shows the loop's first frame, which is also all Terminal.app shows.

## Credits

The background is rendered by `scripts/make-octopus-gif.py`, a port of the
"octopus" piece from
[ascii-magic-art](https://github.com/kailashsr38/ascii-magic-art) by
ASCII Magic ([ascii-magic.com](https://www.ascii-magic.com/ascii/octopus)),
drawn in that project's halftone-dots look and retimed to loop, with
the water drawn 35% darker, the octopus's mantle 45% darker and the
sand half as bright, so coloured text stays readable over them. The
original is under the MIT License, Copyright (c) 2026 ASCII Magic
(ascii-magic.com); the script carries its full licence text.
