"""Make the light copies the README gallery loads, and record what was made.

The README shows every bundled style as an animated preview. The full-size
backgrounds weigh about 26 MB together, and a visitor pays for all of them just
by opening the repo, so the gallery loads copies instead: 320 px wide (the
README shows them at 210, so they stay crisp at 1.5x), 96 colours, lossy 60.
Measured on the 17 animated styles that comes to about 30% of the originals;
64 colours and lossy 100 saved only 1.2 MB more and streaked visibly on
umbrella (docs/superpowers/specs/2026-12-21-readme-first-screen-design.md).
--resize-fit-width only shrinks, so a source already narrower than 320 px keeps
its own size instead of being enlarged.

The copies go into thumbs/ in a checkout of the gifs branch. The ROOT of that
branch is what tstyles downloads at runtime, so nothing here writes there.
Commit thumbs/ and push it to gifs before the README that names the copies is
merged, or the gallery shows broken images.

A file on another branch cannot be inspected by a test, so this also writes
docs/gallery-thumbs.json with what it made. tests/README-Gallery.Tests.ps1
holds that record to styles/, and the README gallery to the record.

    python3 scripts/make-gallery-thumbs.py <gifs checkout>

Needs gifsicle (brew install gifsicle).
"""
import argparse
import hashlib
import json
import shutil
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
MANIFEST = REPO / 'docs' / 'gallery-thumbs.json'
WIDTH, COLORS, LOSSY = 320, 96, 60
EXTS = ('.gif', '.png', '.jpg', '.jpeg')    # tstyles' own order when several exist


def mb(n):
    return '%.1f MB' % (n / 1e6)


def main():
    ap = argparse.ArgumentParser(description='Make the README gallery copies under thumbs/ in a gifs checkout.')
    ap.add_argument('gifs', type=Path, help='a checkout of the gifs branch')
    gifs = ap.parse_args().gifs.resolve()

    gifsicle = shutil.which('gifsicle')
    if not gifsicle:
        print('gifsicle is not on PATH (brew install gifsicle)', file=sys.stderr)
        return 2
    if not gifs.is_dir():
        print('%s is not a directory: give a checkout of the gifs branch' % gifs, file=sys.stderr)
        return 2
    version = subprocess.run([gifsicle, '--version'], capture_output=True, text=True,
                             check=True).stdout.splitlines()[0].strip()

    names = sorted(p.name for p in (REPO / 'styles').iterdir() if (p / 'scheme.json').is_file())
    sources = {}
    for name in names:
        found = [gifs / (name + ext) for ext in EXTS if (gifs / (name + ext)).is_file()]
        sources[name] = found[0] if found else None
    # A style with no image is legal -- every theme.json carries the placeholder,
    # and tstyles asks the gifs branch whether an image exists -- but NONE having
    # one means this is not a gifs checkout, and the record would say otherwise.
    if not any(sources.values()):
        print('no style has a background at the root of %s: is it a checkout of the gifs branch?' % gifs,
              file=sys.stderr)
        return 2

    thumbs = gifs / 'thumbs'
    thumbs.mkdir(exist_ok=True)
    styles, src_total, copy_total = [], 0, 0
    for name in names:
        src = sources[name]
        entry = {'name': name, 'source': None, 'sourceBytes': None, 'sourceSha256': None,
                 'thumb': None, 'thumbBytes': None}
        if src is None:
            print('%-14s no background at the root of gifs: recorded without one. If it has one, this'
                  ' checkout is behind; pull gifs and run this again.' % name, file=sys.stderr)
            styles.append(entry)
            continue
        entry.update({'source': src.name, 'sourceBytes': src.stat().st_size,
                      'sourceSha256': hashlib.sha256(src.read_bytes()).hexdigest()})
        if src.suffix == '.gif':
            out = thumbs / (name + '.gif')
            subprocess.run([gifsicle, '-O3', '--resize-fit-width', str(WIDTH), '--colors', str(COLORS),
                            '--lossy=%d' % LOSSY, str(src), '-o', str(out)], check=True)
            entry['thumb'] = 'thumbs/' + out.name
            entry['thumbBytes'] = out.stat().st_size
            src_total += entry['sourceBytes']
            copy_total += entry['thumbBytes']
            print('%-14s %-18s %7.0f KB -> %5.0f KB' % (name, src.name, entry['sourceBytes'] / 1e3,
                                                       entry['thumbBytes'] / 1e3))
        else:
            print('%-14s %-18s still image, shown as it is' % (name, src.name))
        styles.append(entry)

    record = {'width': WIDTH, 'colors': COLORS, 'lossy': LOSSY, 'gifsicle': version, 'styles': styles}
    with open(MANIFEST, 'w', encoding='utf-8', newline='\n') as f:
        f.write(json.dumps(record, indent=2, sort_keys=True) + '\n')

    copies = sum(1 for s in styles if s['thumb'])
    print('%d copies: %s from %s, in %s' % (copies, mb(copy_total), mb(src_total), thumbs))
    print('wrote %s; now commit thumbs/ on gifs and push it' % MANIFEST.relative_to(REPO))
    return 0


if __name__ == '__main__':
    sys.exit(main())
