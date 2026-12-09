#!/usr/bin/env python3
"""Planning checks: links resolve, slice and feature IDs agree across the planning files.

Exit 0 when every check passes, 1 when any fails. Missing planning files are skipped with a
note, so the script works from the first commit onward.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LINK = re.compile(r"\[[^\]]*\]\(([^)\s]+)\)")
failures = []


def text(name):
    path = ROOT / name
    return path.read_text(encoding="utf-8") if path.exists() else None


# 1. Every relative Markdown link resolves to a file or folder in the repository.
for md in sorted(ROOT.rglob("*.md")):
    if md.is_symlink() or any(part in {".git", "build", ".build", "graft"} for part in md.parts):
        continue
    for target in LINK.findall(md.read_text(encoding="utf-8")):
        if re.match(r"^[a-z]+:", target) or target.startswith("#"):
            continue
        path_part = target.split("#", 1)[0]
        if path_part and not (md.parent / path_part).exists():
            failures.append(f"{md.relative_to(ROOT)}: broken link {target}")

# 2. Every slice ID named in LANES.md exists in SLICES.md.
slices, lanes = text("SLICES.md"), text("LANES.md")
if slices is not None and lanes is not None:
    known = set(re.findall(r"\bS-\d{2,}\b", slices))
    for sid in sorted(set(re.findall(r"\bS-\d{2,}\b", lanes)) - known):
        failures.append(f"LANES.md names {sid}, which SLICES.md does not define")
else:
    print("note: SLICES.md or LANES.md not present yet; slice check skipped")

# 3. Every feature in ROADMAP-LINKS.md appears in ROADMAP.md, and its slices exist.
links, roadmap = text("ROADMAP-LINKS.md"), text("ROADMAP.md")
if links is not None and roadmap is not None:
    block = re.search(r"```json\n(.*?)\n```", links, re.S)
    if not block:
        failures.append("ROADMAP-LINKS.md has no ```json block")
    else:
        data = json.loads(block.group(1))
        known = set(re.findall(r"\bS-\d{2,}\b", slices or ""))
        for feature in data.get("features", []):
            fid = feature.get("id", "?")
            if fid not in roadmap:
                failures.append(f"ROADMAP-LINKS.md feature {fid} is not in ROADMAP.md")
            for sid in feature.get("slices", []):
                if slices is not None and sid not in known:
                    failures.append(f"ROADMAP-LINKS.md {fid} names {sid}, not in SLICES.md")
else:
    print("note: ROADMAP-LINKS.md or ROADMAP.md not present yet; feature check skipped")

for failure in failures:
    print(f"FAIL {failure}")
print(f"planning checks: {'FAILED' if failures else 'passed'} ({len(failures)} problem(s))")
sys.exit(1 if failures else 0)
