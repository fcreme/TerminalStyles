# christmas

A halftone Christmas tree on a night sky. Twinkling lights that chase
through red, gold, blue, green and pink, gold bead garlands, a star that
pulses, presents under the tree and snow falling over drifts. The terminal
takes its colours from the same lights: snow-white text, a gold cursor,
deep night blue underneath.

No banner -- the tree is the show, in the same vein as snowday and forest.

The background loops seamlessly every eight seconds: every light, the
star, the garlands and each snowflake are back where they started when the
loop restarts, so it never jumps.

`docs/screenshots/christmas.png` is **rendered**, not captured, by
`scripts/make-preview.py` — see the note in `styles/koholint/README.md`.
It shows the loop's first frame, which is also all Terminal.app shows.

## Credits

The background is rendered by `scripts/make-christmas-gif.py`, a port of
the "christmas-tree" piece from
[ascii-magic-art](https://github.com/kailashsr38/ascii-magic-art) by
ASCII Magic ([ascii-magic.com](https://www.ascii-magic.com/ascii/christmas-tree)),
drawn in that project's halftone-dots look and retimed to loop, with
the snow on the ground drawn half as bright so text on a terminal's
bottom rows stays readable. The original is under the MIT License,
Copyright (c) 2026 ASCII Magic (ascii-magic.com); the script carries
its full licence text.
