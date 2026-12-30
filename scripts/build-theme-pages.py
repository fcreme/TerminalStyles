"""Regenerate the GitHub Pages catalogue from the shipped palettes and share renderer."""
import html
import json
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DOCS = ROOT / "docs"
DEST = DOCS / "themes"
BASE = "https://fcreme.github.io/TerminalStyles/"
REPO = "https://github.com/fcreme/TerminalStyles"
NAMES = sorted(p.parent.name for p in (ROOT / "styles").glob("*/scheme.json"))
HOME = (DOCS / "index.html").read_text(encoding="utf-8")
IMAGES = json.loads(re.search(r'^const IMG = (.*);$', HOME, re.M)[1])
esc = html.escape
slots = "black red green yellow blue purple cyan white".split()
slots += ["bright" + k.title() for k in slots]
slots += ["background", "foreground", "cursorColor", "selectionBackground"]


def save(file, text):
    file.write_bytes((text.strip() + "\n").encode("utf-8"))


def link(name):
    return f'<a href="../{name}/">{name}</a>'


def page(i, name):
    folder = ROOT / "styles" / name
    scheme = json.loads((folder / "scheme.json").read_text(encoding="utf-8-sig"))
    description = esc(json.loads((folder / "meta.json").read_text(encoding="utf-8-sig"))["description"])
    url = f"{BASE}themes/{name}/"
    preview = f"../../screenshots/{name}.png"
    animated = IMAGES[name].endswith(".gif")
    play = f'<button id="motion" data-src="{esc(IMAGES[name])}" hidden>Play animation</button>' if animated else ""
    support = ("Windows Terminal on Windows and WezTerm support animated backgrounds. "
               "Terminal.app can open a still in a new window." if animated else
               "This theme uses a solid background on every platform.")
    colors = []
    for key in slots:
        value = scheme.get(key)
        if value is None:
            continue
        if not re.fullmatch(r"#[0-9A-Fa-f]{6}", value):
            raise ValueError((name, key))
        label = re.sub(r"([A-Z])", r" \1", key).lower().replace("selection background", "selection")
        colors.append(f'<button class="chip" data-copy="{value}" aria-label="Copy {label} {value}"><i style="background:{value}"></i>{label}<code>{value}</code></button>')
    title = f'{name} terminal theme · TerminalStyles'
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{title}</title>
<meta name="description" content="{description} Preview {name}, copy its hex colors and install it with TerminalStyles.">
<link rel="canonical" href="{url}">
<meta property="og:title" content="{title}">
<meta property="og:type" content="website">
<meta property="og:url" content="{url}">
<meta property="og:description" content="{description}">
<meta property="og:image" content="{BASE}screenshots/{name}.png">
<meta property="og:image:alt" content="{name} terminal preview">
<meta name="twitter:card" content="summary_large_image">
<link rel="stylesheet" href="../theme.css">
<script defer src="../theme.js"></script>
</head>
<body style="--tone:{scheme['cursorColor']};--paper:{scheme['background']};--ink:{scheme['foreground']}">
<header><a class="logo" href="../../">t<span>styles</span></a><a href="../../#themes">All themes</a><a href="{REPO}" aria-label="Star TerminalStyles on GitHub"><span aria-hidden="true">☆</span> Star on GitHub</a></header>
<main>
<div class="hero">
<section>
<small>THEME {i+1:02d} / {len(NAMES):02d}</small>
<h1>{name}</h1>
<p>{description}</p>
<div class="actions"><a class="primary" href="#install">Install theme ↓</a><a href="../../?theme={name}#demo">Try in picker ↗</a></div>
</section>
<figure>
<div class="bar"><b>● ● ●</b><code>tstyles {name}</code>{play}</div>
<div class="preview"><img id="shot" src="{preview}" alt="{name} terminal preview">
<div id="prompt" hidden><code>~/project (main)<br>❯ tstyles {name}<br><br>Style applied: {name}</code></div></div>
</figure>
</div>
<section class="palette">
<div class="line"><h2>Color palette</h2><a href="palette.svg" download="{name}-palette.svg">Download SVG ↓</a></div>
<p>Choose a color to copy its hex code.</p>
<div class="swatches">{''.join(colors)}</div>
</section>
<section id="install">
<h2>Install {name}</h2>
<p>Run these commands in PowerShell 7. If TerminalStyles is already loaded, run the last line.</p>
<pre><code>Install-PSResource -Name TerminalStyles
Import-Module TerminalStyles -DisableNameChecking
tstyles {name}</code></pre>
<div class="actions"><button data-copy="tstyles {name}">Copy apply command</button><a href="{REPO}/wiki/Install">Other install options ↗</a></div>
<h2>Terminal support</h2>
<p>{support} In iTerm2, Ghostty, kitty and Alacritty, expect the palette and cursor color. Fonts and backgrounds depend on your terminal.</p>
<a href="../../#terminals">Check compatibility →</a>
</section>
<nav aria-label="More themes"><div>← {link(NAMES[i-1])}</div><div>{link(NAMES[(i+1)%len(NAMES)])} →</div></nav>
</main>
<div id="notice" role="status"></div>
</body></html>"""


if __name__ == "__main__":
    DEST.mkdir(exist_ok=True)
    for i, name in enumerate(NAMES):
        if not re.fullmatch(r"[a-z0-9-]+", name) or not (DOCS / "screenshots" / f"{name}.png").is_file():
            raise ValueError(name)
        (DEST / name).mkdir(exist_ok=True)
        save(DEST / name / "index.html", page(i, name))
    # Use the production renderer without loading user profiles or installed styles.
    subprocess.run(["pwsh", "-NoProfile", "-Command", """
        $ErrorActionPreference = 'Stop'
        . ./lib/share.ps1
        . ./lib/wtsettings.ps1
        . ./lib/stylefiles.ps1
        foreach ($style in Get-ChildItem ./styles -Directory) {
            $file = Join-Path $style.FullName 'scheme.json'
            if (!(Test-Path -LiteralPath $file)) { continue }
            $scheme = Read-StyleJson -StyleDir $style.FullName -FileName 'scheme.json'
            $card = New-StyleShareCard -Name $style.Name -Scheme $scheme
            $out = Join-Path $PWD "docs/themes/$($style.Name)/palette.svg"
            [IO.File]::WriteAllText($out, ($card -replace "`r`n","`n"), [Text.UTF8Encoding]::new($false))
        }
    """], cwd=ROOT, check=True)
    palettes = {}
    for name in NAMES:
        source = ROOT / "styles" / name / "scheme.json"
        scheme = json.loads(source.read_text(encoding="utf-8-sig"))
        palettes[name] = {key: scheme[key] for key in slots}
    save(DOCS / "studio/palettes.js", "// Generated by scripts/build-theme-pages.py\n" +
         "const palettes = " + json.dumps(palettes, indent=2) + ";")
    urls = [BASE, BASE + "studio/"] + [f"{BASE}themes/{n}/" for n in NAMES]
    save(DOCS / "sitemap.xml", '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n' +
         ''.join(f'  <url><loc>{url}</loc></url>\n' for url in urls) + '</urlset>')
    before, rest = HOME.split("<!-- catalogue:start -->")
    _, after = rest.split("<!-- catalogue:end -->")
    links = ''.join(f'<a href="themes/{n}/">{n}</a>\n' for n in NAMES)
    save(DOCS / "index.html", before + "<!-- catalogue:start -->\n" + links + "<!-- catalogue:end -->" + after)
