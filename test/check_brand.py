#!/usr/bin/env python3
"""Brand checks for docs/brand/: the files the brand README links, the PNG and SVG masters, the glyph
and the palette; that the app's AppIcon.icon and MenuBarGlyph asset draw those masters unchanged;
and that the repository README's images exist, each of its pictures has a dark source, a light
source and a described fallback, and its badges and the banners in docs/images/ use only the
palette. With `--app <path>`, also the built bundle: its Info.plist names the icon, its compiled asset catalog
holds the icon (complete for macOS 14, and in dark) and the menu bar glyph as a template image. A
missing app is reported as "skipped: no app" and does not fail. Plain Python, no third-party
packages; the bundle check uses Apple's `assetutil`. Exit 0 when every check passes, 1 when any
fails.
"""
import re
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BRAND = ROOT / "docs" / "brand"
README = BRAND / "README.md"
GLYPH = BRAND / "croisquessein-glyph.svg"
MASTER_SIDE = 1024
# Signalbox's theme: hazard yellow on near-black. Never used here, nor anything that reads as either.
YELLOW, NEAR_BLACK = "#FFD400", "#111315"
YELLOW_NEAR = 64  # RGB distance under which a colour reads as the hazard yellow
DARK_LUMINANCE, DARK_MIN_CHROMA = 0.03, 32  # a ground this dark must carry visible colour
# The template glyph's black is never seen: macOS replaces it with the menu bar's own colour.
TEMPLATE_INK = "#000000"
MIN_CONTRAST = 3.0

LINK = re.compile(r"\[[^\]]*\]\(([^)\s]+)\)")
HEX = re.compile(r"^#[0-9A-F]{6}$")
SVG_COLOUR = re.compile(r"""(?:fill|stroke)\s*[=:]\s*["']?\s*(#[0-9A-Fa-f]{3,8}|[a-zA-Z]+)""")
VIEWBOX = re.compile(r"""viewBox\s*=\s*["']\s*([-\d.]+)[\s,]+([-\d.]+)[\s,]+([\d.]+)[\s,]+([\d.]+)\s*["']""")

failures = []


def fail(message):
    failures.append(message)


def png_size(path):
    """Width and height from a PNG's IHDR chunk, or None if the file is not a PNG."""
    head = path.read_bytes()[:24]
    if len(head) < 24 or head[:8] != b"\x89PNG\r\n\x1a\n" or head[12:16] != b"IHDR":
        return None
    return struct.unpack(">II", head[16:24])


def rgb(hex_colour):
    return tuple(int(hex_colour[i:i + 2], 16) for i in (1, 3, 5))


def luminance(hex_colour):
    channels = [c / 255 for c in rgb(hex_colour)]
    linear = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in channels]
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]


def contrast(a, b):
    high, low = sorted((luminance(a), luminance(b)), reverse=True)
    return (high + 0.05) / (low + 0.05)


def forbidden_match(hex_colour, template=False):
    """Which of Signalbox's colours this one is or reads as, or None. With `template`, the
    glyph's black is allowed, because it is only a mask."""
    if hex_colour == YELLOW or hex_colour == NEAR_BLACK:
        return f"{hex_colour} itself"
    if sum((x - y) ** 2 for x, y in zip(rgb(hex_colour), rgb(YELLOW))) ** 0.5 < YELLOW_NEAR:
        return f"Signalbox's hazard yellow {YELLOW}"
    if template and hex_colour == TEMPLATE_INK:
        return None
    channels = rgb(hex_colour)
    if luminance(hex_colour) < DARK_LUMINANCE and max(channels) - min(channels) < DARK_MIN_CHROMA:
        return f"Signalbox's near-black {NEAR_BLACK} (dark without colour)"
    return None


def svg_colours(text):
    """Every colour an SVG paints with, upper-case hex; 'none' and 'transparent' are not colours."""
    found = set()
    for value in SVG_COLOUR.findall(text):
        if value.lower() in {"none", "transparent"}:
            continue
        if re.fullmatch(r"#[0-9A-Fa-f]{3}", value):
            value = "#" + "".join(ch * 2 for ch in value[1:])
        found.add(value.upper())
    return found


def palette_rows(text):
    """(role, hex) for each row of the table under the README's '## Palette' heading."""
    section = re.search(r"^## Palette\s*$(.*?)(?=^## |\Z)", text, re.M | re.S)
    if not section:
        fail("docs/brand/README.md has no '## Palette' section")
        return []
    rows = []
    for line in section.group(1).splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")] if line.strip().startswith("|") else []
        if len(cells) < 2 or cells[0].lower() == "role" or set(cells[0]) <= set("-: "):
            continue
        role, hex_colour = cells[0], cells[1].strip("`").upper()
        if not role:
            fail(f"palette row for {hex_colour} has no role")
        if not HEX.match(hex_colour):
            fail(f"palette role '{role}' has {cells[1]!r}, not a #RRGGBB colour")
            continue
        rows.append((role, hex_colour))
    if not rows:
        fail("docs/brand/README.md's palette table has no colour rows")
    return rows


if not README.exists():
    fail("docs/brand/README.md is missing")
    readme = ""
else:
    readme = README.read_text(encoding="utf-8")

# 1. Every relative file the brand README links exists.
for target in LINK.findall(readme):
    if re.match(r"^[a-z]+:", target) or target.startswith("#"):
        continue
    path = (BRAND / target.split("#", 1)[0]).resolve()
    if not path.exists():
        fail(f"docs/brand/README.md links {target}, which does not exist")

# 2. Each PNG master is square, 1024 pixels a side, read from its header.
for png in sorted(BRAND.glob("*.png")):
    size = png_size(png)
    if size is None:
        fail(f"{png.relative_to(ROOT)} is not a PNG")
    elif size != (MASTER_SIDE, MASTER_SIDE):
        fail(f"{png.relative_to(ROOT)} is {size[0]} × {size[1]}, not {MASTER_SIDE} × {MASTER_SIDE}")

# 3. Each SVG has a square viewBox, and none paints a forbidden colour.
svgs = sorted(BRAND.glob("*.svg"))
if not svgs:
    fail("docs/brand/ holds no SVG masters")
used = set()
for svg in svgs:
    text = svg.read_text(encoding="utf-8")
    box = VIEWBOX.search(text)
    if not box:
        fail(f"{svg.relative_to(ROOT)} has no viewBox")
    elif float(box.group(3)) != float(box.group(4)) or float(box.group(3)) <= 0:
        fail(f"{svg.relative_to(ROOT)} viewBox is {box.group(3)} × {box.group(4)}, not square")
    colours = svg_colours(text)
    used |= colours
    for colour in sorted(colours):
        match = HEX.match(colour) and forbidden_match(colour, template=svg == GLYPH)
        if match:
            fail(f"{svg.relative_to(ROOT)} uses {colour}, which reads as {match}")
        elif not HEX.match(colour):
            fail(f"{svg.relative_to(ROOT)} uses {colour}; write colours as #RRGGBB from the palette")

# 4. The glyph paints with exactly one colour, as a template image must.
if not GLYPH.exists():
    fail("docs/brand/croisquessein-glyph.svg is missing")
else:
    glyph_colours = svg_colours(GLYPH.read_text(encoding="utf-8"))
    if len(glyph_colours) != 1:
        fail(f"the glyph uses {len(glyph_colours)} colours ({', '.join(sorted(glyph_colours)) or 'none'}), not one")

# 5. The palette parses as hex with roles, avoids Signalbox's colours, and covers every SVG colour.
rows = palette_rows(readme)
palette = {hex_colour for _, hex_colour in rows}
for role, hex_colour in rows:
    match = forbidden_match(hex_colour, template="glyph" in role.lower())
    if match:
        fail(f"palette role '{role}' is {hex_colour}, which reads as {match}")
for colour in sorted(used - palette):
    if HEX.match(colour):
        fail(f"{colour} is used in an SVG but has no row in the palette")

# 6. The mark's main colour has 3:1 contrast against every ground.
mains = [(r, h) for r, h in rows if "main" in r.lower()]
grounds = [(r, h) for r, h in rows if "ground" in r.lower()]
if len(mains) != 1:
    fail(f"the palette needs exactly one role marked 'main', found {len(mains)}")
if not grounds:
    fail("the palette has no role naming a ground")
for main_role, main in mains[:1]:
    for ground_role, ground in grounds:
        ratio = contrast(main, ground)
        if ratio < MIN_CONTRAST:
            fail(f"'{main_role}' {main} on '{ground_role}' {ground} is {ratio:.2f}:1, under {MIN_CONTRAST}:1")

# 7. The app's icon and glyph assets carry S-02's masters unchanged (S-07).
APP_SRC = ROOT / "App" / "Croisquessein"
ICON_DOC = APP_SRC / "AppIcon.icon"
GLYPH_SET = APP_SRC / "Assets.xcassets" / "MenuBarGlyph.imageset"
APP_SWIFT = APP_SRC / "CroisquesseinApp.swift"
SHAPE = re.compile(r"<(?:path|circle|rect)\b[^>]*/>")
def shapes(path):
    """The drawn elements of an SVG, whitespace-normalised, in order."""
    return [" ".join(s.split()) for s in SHAPE.findall(path.read_text(encoding="utf-8"))]
def icon_colour(text):
    """'srgb:r,g,b,a' from icon.json as upper-case #RRGGBB, or None."""
    match = re.fullmatch(r"(?:extended-)?srgb:([\d.]+),([\d.]+),([\d.]+),([\d.]+)", text or "")
    if not match:
        return None
    return "#" + "".join(f"{round(float(c) * 255):02X}" for c in match.groups()[:3])
def master_parts(appearance):
    """(ground, track, car) elements of an icon master: the background rect and the two mark shapes."""
    parts = shapes(BRAND / f"croisquessein-icon-{appearance}.svg")
    if len(parts) != 3:
        fail(f"croisquessein-icon-{appearance}.svg has {len(parts)} shapes, not a ground, a track and a car")
        return None
    return parts
def check_app_sources():
    import json
    light, dark = master_parts("light"), master_parts("dark")
    if not (light and dark):
        return
    layers = ICON_DOC / "Assets"
    expected = {"1-track.svg": [light[1]], "2-car-light.svg": [light[2]], "2-car-dark.svg": [dark[2]]}
    if light[1] != dark[1]:
        fail("the light and dark icon masters draw different tracks; AppIcon.icon has one track layer")
    for name, want in expected.items():
        path = layers / name
        if not path.exists():
            fail(f"{path.relative_to(ROOT)} is missing")
        elif shapes(path) != want:
            fail(f"{path.relative_to(ROOT)} does not draw the icon master's shape unchanged")
    try:
        doc = json.loads((ICON_DOC / "icon.json").read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        fail(f"App/Croisquessein/AppIcon.icon/icon.json cannot be read: {error}")
        return
    fills = {s.get("appearance", "light"): icon_colour(s.get("value", {}).get("solid"))
             for s in doc.get("fill-specializations", [])}
    for appearance, parts in (("light", light), ("dark", dark)):
        ground = re.search(r'fill="(#[0-9A-Fa-f]{6})"', parts[0])
        if ground and fills.get(appearance) != ground.group(1).upper():
            fail(f"AppIcon.icon's {appearance} background is {fills.get(appearance)}, "
                 f"not the master's {ground.group(1).upper()}")
    named = set()
    for group in doc.get("groups", []):
        for layer in group.get("layers", []):
            if "image-name" in layer:
                named.add(layer["image-name"])
            named |= {s.get("value") for s in layer.get("image-name-specializations", [])}
    if named != set(expected):
        fail(f"AppIcon.icon's layers name {sorted(named)}, not {sorted(expected)}")
    if "macOS" not in doc.get("supported-platforms", {}).get("squares", []):
        fail("AppIcon.icon does not list macOS among its platforms")
    glyph_svg = GLYPH_SET / "MenuBarGlyph.svg"
    if not glyph_svg.exists():
        fail(f"{glyph_svg.relative_to(ROOT)} is missing")
    elif GLYPH.exists() and shapes(glyph_svg) != shapes(GLYPH):
        fail(f"{glyph_svg.relative_to(ROOT)} does not draw croisquessein-glyph.svg's shapes unchanged")
    try:
        props = json.loads((GLYPH_SET / "Contents.json").read_text(encoding="utf-8")).get("properties", {})
    except (OSError, ValueError) as error:
        fail(f"MenuBarGlyph.imageset/Contents.json cannot be read: {error}")
        props = {}
    if props.get("template-rendering-intent") != "template":
        fail("MenuBarGlyph.imageset is not marked as a template image")
def glyph_name():
    """The image the app's menu bar item names, from CroisquesseinApp.swift."""
    match = re.search(r'Label\([^)]*\bimage:\s*"([^"]+)"', APP_SWIFT.read_text(encoding="utf-8"))
    return match.group(1) if match else None
# The point sizes macOS before 26 needs from a compiled icon, the Finder and Dock's sizes.
LEGACY_POINTS = {16, 32, 128, 256, 512}
def check_app_bundle(app):
    """The built bundle names its icon, its compiled catalog holds it complete for macOS 14 and in
    dark, and the menu bar glyph is in the catalog as a template image."""
    import json
    import plistlib
    import subprocess
    if not app.exists():
        print(f"skipped: no app ({app})")
        return
    info_path = app / "Contents" / "Info.plist"
    try:
        info = plistlib.loads(info_path.read_bytes())
    except (OSError, ValueError) as error:
        fail(f"{info_path} cannot be read: {error}")
        return
    icon = info.get("CFBundleIconName")
    if not icon:
        fail("the bundle's Info.plist names no icon (CFBundleIconName)")
    icns = info.get("CFBundleIconFile")
    if icns and not (app / "Contents" / "Resources" / (icns if icns.endswith(".icns") else icns + ".icns")).exists():
        fail(f"Info.plist names icon file {icns}, which is not in Contents/Resources")
    car = app / "Contents" / "Resources" / "Assets.car"
    if not car.exists():
        fail("the bundle has no compiled asset catalog (Contents/Resources/Assets.car)")
        return
    try:
        out = subprocess.run(["xcrun", "assetutil", "--info", str(car)], check=True,
                             capture_output=True, text=True).stdout
        entries = [e for e in json.loads(out) if isinstance(e, dict)]
    except (OSError, subprocess.CalledProcessError, ValueError) as error:
        fail(f"assetutil --info could not read {car}: {error}")
        return
    def named(name, kind):
        return [e for e in entries if e.get("Name") == name and e.get("AssetType") == kind]
    if icon:
        images = named(icon, "Icon Image")
        points = {e["PixelWidth"] // max(int(e.get("Scale", 1)), 1) for e in images if "PixelWidth" in e}
        if not images and not named(icon, "IconImageStack"):
            fail(f"the compiled catalog does not list the icon {icon}")
        elif not LEGACY_POINTS <= points:
            missing = ", ".join(str(p) for p in sorted(LEGACY_POINTS - points))
            fail(f"the compiled icon {icon} has no image at {missing} points, which macOS 14 needs")
        stacks = {e.get("Appearance") for e in named(icon, "IconImageStack")}
        if "NSAppearanceNameDarkAqua" not in stacks:
            fail(f"the compiled icon {icon} has no dark appearance")
    glyph = glyph_name()
    if not glyph:
        fail("CroisquesseinApp.swift's menu bar Label names no image")
        return
    renditions = named(glyph, "Image")
    if not renditions:
        fail(f"the compiled catalog does not hold the menu bar glyph {glyph}")
    elif any(e.get("Template Mode") != "template" for e in renditions):
        fail(f"the menu bar glyph {glyph} is not compiled as a template image")
# 8. The repository README (S-06): its images exist, each picture offers both appearances with a
# described fallback, and its badges and banners use only the palette.
ROOT_README = ROOT / "README.md"
IMAGES = ROOT / "docs" / "images"
BANNER_SCALE = 2  # docs/images/render.py exports each banner at twice its SVG size
IMG_SRC = re.compile(r"""\b(src|srcset)\s*=\s*["']([^"']+)["']""")
PICTURE = re.compile(r"<picture\b[^>]*>(.*?)</picture>", re.S)
SOURCE = re.compile(r"<source\b[^>]*>", re.S)
IMG = re.compile(r"<img\b[^>]*>", re.S)
SHIELD = re.compile(r"https://img\.shields\.io/badge/([^\"'?\s]+)(?:\?([^\"'\s]*))?")
SVG_SIZE = re.compile(r"""<svg\b[^>]*\bwidth\s*=\s*["'](\d+)["'][^>]*\bheight\s*=\s*["'](\d+)["']""")


def attribute(tag, name):
    match = re.search(rf"""\b{name}\s*=\s*["']([^"']*)["']""", tag)
    return match.group(1) if match else None


def srcset_paths(value):
    """The URLs of a srcset, without their width or density descriptors."""
    return [part.split()[0] for part in value.split(",") if part.strip()]


def badge_colours(path, query):
    """Every colour a shields.io static badge names: the message colour that ends its path, and any
    labelColor or color parameter. Upper-case #RRGGBB, or the raw value when it is not hex."""
    found = [path.rsplit("-", 1)[-1]] if "-" in path else []
    for pair in (query or "").replace("&amp;", "&").split("&"):
        key, _, value = pair.partition("=")
        if key in {"labelColor", "color"} and value:
            found.append(value)
    return ["#" + c.upper() if re.fullmatch(r"[0-9A-Fa-f]{6}", c) else c for c in found]


def check_readme(palette):
    if not ROOT_README.exists():
        fail("README.md is missing")
        return
    text = ROOT_README.read_text(encoding="utf-8")
    for kind, value in IMG_SRC.findall(text):
        for target in srcset_paths(value) if kind == "srcset" else [value]:
            if re.match(r"^[a-z]+:", target):
                continue
            if not (ROOT / target.split("#", 1)[0]).exists():
                fail(f"README.md's {kind} {target} does not exist")
    pictures = PICTURE.findall(text)
    if not pictures:
        fail("README.md has no <picture> choosing the light or dark image")
    for index, body in enumerate(pictures, 1):
        media = {attribute(tag, "media") or "": attribute(tag, "srcset") for tag in SOURCE.findall(body)}
        dark = [s for m, s in media.items() if "prefers-color-scheme: dark" in m and s]
        light = [s for m, s in media.items() if "prefers-color-scheme: light" in m and s]
        if not dark:
            fail(f"README.md's picture {index} has no prefers-color-scheme: dark source")
        if not light:
            fail(f"README.md's picture {index} has no prefers-color-scheme: light source")
        imgs = IMG.findall(body)
        if len(imgs) != 1:
            fail(f"README.md's picture {index} has {len(imgs)} <img> fallbacks, not one")
            continue
        if not (attribute(imgs[0], "alt") or "").strip():
            fail(f"README.md's picture {index} fallback <img> has no alt text")
        if light and attribute(imgs[0], "src") != light[0]:
            fail(f"README.md's picture {index} falls back to {attribute(imgs[0], 'src')}, not its light source")
    badges = SHIELD.findall(text)
    if not badges:
        fail("README.md has no shields.io badges")
    for path, query in badges:
        for colour in badge_colours(path, query):
            if colour not in palette:
                fail(f"README.md's badge {path} uses {colour}, which is not in the brand palette")


def check_banners(palette):
    """Each banner SVG in docs/images/ paints only palette colours and has its PNG export beside it,
    at twice the SVG's size."""
    svgs = sorted(IMAGES.glob("*.svg"))
    if not svgs:
        fail("docs/images/ holds no banner SVG sources")
    for svg in svgs:
        name = svg.relative_to(ROOT)
        text = svg.read_text(encoding="utf-8")
        for colour in sorted(svg_colours(text)):
            if not HEX.match(colour):
                fail(f"{name} uses {colour}; write colours as #RRGGBB from the palette")
            elif colour not in palette:
                fail(f"{name} uses {colour}, which is not in the brand palette")
            elif forbidden_match(colour):
                fail(f"{name} uses {colour}, which reads as {forbidden_match(colour)}")
        size = SVG_SIZE.search(text)
        png = svg.with_suffix(".png")
        if not size:
            fail(f"{name} has no width and height on its <svg> element")
        elif not png.exists():
            fail(f"{name} has no PNG export {png.relative_to(ROOT)}; run python3 docs/images/render.py")
        else:
            want = (int(size.group(1)) * BANNER_SCALE, int(size.group(2)) * BANNER_SCALE)
            got = png_size(png)
            if got != want:
                fail(f"{png.relative_to(ROOT)} is {got}, not {want[0]} × {want[1]}; re-export it")


check_app_sources()
check_readme(palette)
check_banners(palette)
if "--app" in sys.argv[1:]:
    index = sys.argv.index("--app")
    if index + 1 >= len(sys.argv):
        print("usage: check_brand.py [--app <path to Croisquessein.app>]")
        sys.exit(2)
    check_app_bundle(Path(sys.argv[index + 1]))
for failure in failures:
    print(f"FAIL {failure}")
print(f"brand checks: {'FAILED' if failures else 'passed'} ({len(failures)} problem(s))")
sys.exit(1 if failures else 0)
