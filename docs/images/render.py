#!/usr/bin/env python3
"""Render the README's banner SVGs in docs/images/ to PNG, twice their SVG size, with headless Chrome.

From the repository root:
    python3 docs/images/render.py            every banner-*.svg here to the banner-*.png beside it
    python3 docs/images/render.py <svg>...   only the named SVGs

The SVG is the source; the PNG is what the README shows. Chrome draws the banner's text with the
system font, so render on a Mac for the PNGs committed here. Chrome is found at its standard macOS
path, on PATH as google-chrome or chromium, or at $CHROME. Plain Python, no third-party packages.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCALE = 2
TIMEOUT = 60  # seconds to wait for each PNG
SIZE = re.compile(r"""<svg\b[^>]*\bwidth\s*=\s*["'](\d+)["'][^>]*\bheight\s*=\s*["'](\d+)["']""")
CANDIDATES = (
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Chromium.app/Contents/MacOS/Chromium",
    "google-chrome",
    "chromium",
)


def chrome():
    for candidate in (os.environ.get("CHROME"), *CANDIDATES):
        if not candidate:
            continue
        found = candidate if Path(candidate).is_file() else shutil.which(candidate)
        if found:
            return found
    sys.exit("render.py: no Chrome found; set CHROME to its executable")


def render(browser, svg):
    match = SIZE.search(svg.read_text(encoding="utf-8"))
    if not match:
        sys.exit(f"render.py: {svg} has no width and height on its <svg> element")
    width, height = int(match.group(1)), int(match.group(2))
    out = svg.with_suffix(".png")
    out.unlink(missing_ok=True)
    with tempfile.TemporaryDirectory() as profile:
        # Some Chrome builds write the screenshot and then stay running, so the PNG's end, not
        # Chrome's exit, says the render is done.
        process = subprocess.Popen(
            [browser, "--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check",
             "--disable-extensions", "--hide-scrollbars", f"--user-data-dir={profile}",
             f"--window-size={width},{height}", f"--force-device-scale-factor={SCALE}",
             "--default-background-color=00000000", f"--screenshot={out}", svg.as_uri()],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        deadline = time.monotonic() + TIMEOUT
        try:
            while not complete(out):
                if process.poll() is not None and not complete(out):
                    sys.exit(f"render.py: Chrome exited {process.returncode} without writing {out}")
                if time.monotonic() > deadline:
                    sys.exit(f"render.py: Chrome wrote no {out} within {TIMEOUT} seconds")
                time.sleep(0.2)
        finally:
            if process.poll() is None:
                process.terminate()
                process.wait(timeout=10)
    print(f"{out.relative_to(HERE.parent.parent)}: {width * SCALE} × {height * SCALE}")


def complete(png):
    """True once the file exists and ends with the PNG IEND chunk."""
    try:
        data = png.read_bytes()
    except FileNotFoundError:
        return False
    return data.startswith(b"\x89PNG\r\n\x1a\n") and data.endswith(b"IEND\xaeB`\x82")


def main(args):
    browser = chrome()
    svgs = [Path(a).resolve() for a in args] or sorted(HERE.glob("banner-*.svg"))
    if not svgs:
        sys.exit("render.py: no banner SVGs to render")
    for svg in svgs:
        render(browser, svg)


if __name__ == "__main__":
    main(sys.argv[1:])
