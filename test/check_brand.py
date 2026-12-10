#!/usr/bin/env python3
"""Brand checks for docs/brand/: the files the brand README links, the PNG and SVG masters, the glyph
and the palette. Plain Python, no third-party packages. Exit 0 when every check passes, 1 when any
fails. The look itself cannot be tested: Greg's approval is the acceptance.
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

for failure in failures:
    print(f"FAIL {failure}")
print(f"brand checks: {'FAILED' if failures else 'passed'} ({len(failures)} problem(s))")
sys.exit(1 if failures else 0)
