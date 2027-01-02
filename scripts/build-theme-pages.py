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
# Short visual descriptions for search titles and screenshot alternatives.
LOOKS = {
    "christmas": "Christmas tree",
    "eva": "Coral red CRT",
    "ex-machina": "Cyan wireframe",
    "forest": "Alpine sunset",
    "garden-rain": "Rainy garden",
    "gitbash": "Light Git Bash",
    "golden-forest": "Amber and moss",
    "kitty": "Pastel pink",
    "koholint": "Retro sea blue",
    "lain": "Lavender glow",
    "marquee": "Magenta LED",
    "neon-rain": "Cyberpunk",
    "octopus": "Underwater",
    "phosphor": "Green CRT",
    "rain": "Purple storm",
    "skyline": "City at night",
    "snowday": "Winter sunset",
    "sober": "Minimal grayscale",
    "tombraider": "Retro arcade",
    "umbrella": "Blood red",
}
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


def luminance(color):
    channels = [int(color[i:i+2], 16) / 255 for i in (1, 3, 5)]
    linear = [c / 12.92 if c <= .04045 else ((c + .055) / 1.055) ** 2.4 for c in channels]
    return sum(x * y for x, y in zip(linear, (.2126, .7152, .0722)))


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
    look = LOOKS.get(name, "Custom")
    title = f"{name} – {look} terminal theme | TerminalStyles"
    summary = f"{description} Preview {name}, copy hex colors or customize this terminal theme."
    alt = f"{look} terminal preview for {name}"
    dark, light = sorted(luminance(scheme[key]) for key in ("background", "foreground"))
    ratio = (light + .05) / (dark + .05)
    breadcrumbs = {
        "@context": "https://schema.org", "@type": "BreadcrumbList",
        "itemListElement": [
            {"@type": "ListItem", "position": 1, "name": "TerminalStyles", "item": BASE},
            {"@type": "ListItem", "position": 2, "name": name, "item": url},
        ],
    }
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{title}</title>
<meta name="description" content="{summary}">
<link rel="canonical" href="{url}">
<meta property="og:title" content="{title}">
<meta property="og:type" content="website">
<meta property="og:site_name" content="TerminalStyles">
<meta property="og:url" content="{url}">
<meta property="og:description" content="{summary}">
<meta property="og:image" content="{BASE}screenshots/{name}.png">
<meta property="og:image:alt" content="{alt}">
<meta name="twitter:card" content="summary_large_image">
<link rel="stylesheet" href="../theme.css">
<link rel="icon" href="../../favicon.svg" type="image/svg+xml">
<script type="application/ld+json">{json.dumps(breadcrumbs)}</script>
<script defer src="../theme.js"></script>
</head>
<body style="--tone:{scheme['cursorColor']};--paper:{scheme['background']};--ink:{scheme['foreground']}">
<header><a class="logo" href="../../">t<span>styles</span></a><a href="../../#themes">All themes</a><a href="{REPO}" aria-label="Star TerminalStyles on GitHub"><span aria-hidden="true">☆</span> Star on GitHub</a></header>
<main>
<div class="hero">
<section>
<small>TERMINAL THEME {i+1:02d} / {len(NAMES):02d}</small>
<h1>{name}</h1>
<p>{description}</p>
<div class="actions"><a class="primary" href="#install">Install theme ↓</a><a href="../../?theme={name}#demo">Try in picker ↗</a></div>
</section>
<figure>
<div class="bar"><b>● ● ●</b><code>tstyles {name}</code>{play}</div>
<div class="preview"><img id="shot" src="{preview}" alt="{alt}">
<div id="prompt" hidden><code>~/project (main)<br>❯ tstyles {name}<br><br>Style applied: {name}</code></div></div>
</figure>
</div>
<section class="palette">
<div class="line"><h2>Color palette</h2><a href="palette.svg" download="{name}-palette.svg">Download SVG ↓</a></div>
<p>The default text (<code>{scheme['foreground']}</code>) on the solid background (<code>{scheme['background']}</code>) has a contrast ratio of {ratio:.2f}:1. Background images and transparency can change the contrast.</p>
<p>Choose a color to copy its hex code or <a href="../../studio/?base={name}">compare and customize {name} in Theme Studio</a>.</p>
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
            # -NoScene: the page shows the style as it ships, and this loads
            # stylefiles.ps1 without the rest of the library.
            $scheme = Read-StyleJson -StyleDir $style.FullName -FileName 'scheme.json' -NoScene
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
