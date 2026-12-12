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

def json_block(markdown, path):
    block = re.search(r"```json\n(.*?)\n```", markdown, re.S)
    if not block:
        failures.append(f"{path} has no JSON block")
        return None
    try:
        return json.loads(block.group(1))
    except json.JSONDecodeError as error:
        failures.append(f"{path}: {error}")
        return None


# 2. Check lane references against the slice queue and retained archive.
slices, lanes = text("SLICES.md"), text("LANES.md")
known = set(re.findall(r"\bS-\d{2,}\b", slices or ""))
if slices and "<!-- tracker-records:" in slices:
    records = set()
    for record in sorted(ROOT.glob("docs/slices/v*/S-*.md")):
        rows = re.findall(r"^\|\s*(?:~~)?(S-\d+)(?:~~)?\s*\|",
                          record.read_text(encoding="utf-8"), re.M)
        if rows != [record.stem] or record.stem in records:
            failures.append(f"{record.relative_to(ROOT)}: expected one row with a unique filename ID")
        records.add(record.stem)
    known.update(records)
    for record in sorted(ROOT.glob("docs/slices/*.md")):
        known.update(re.findall(r"\bS-\d{2,}\b", record.read_text(encoding="utf-8")))
if slices is not None and lanes is not None:
    lane_files = [ROOT / "LANES.md", *sorted(ROOT.glob("docs/lanes/*.md"))]
    for lane_file in lane_files:
        references = set(re.findall(r"\bS-\d{2,}\b", lane_file.read_text(encoding="utf-8")))
        for sid in sorted(references - known):
            failures.append(f"{lane_file.relative_to(ROOT)} names unknown slice {sid}")
else:
    print("note: SLICES.md or LANES.md missing; slice check skipped")

# 3. Every feature appears in the roadmap and names existing slices.
links, roadmap = text("ROADMAP-LINKS.md"), text("ROADMAP.md")
if links is not None and roadmap is not None:
    data = json_block(links, "ROADMAP-LINKS.md") or {}
    features = data.get("features", [])
    if "<!-- tracker-records: docs/features/" in links:
        for record in sorted(ROOT.glob("docs/features/F-*.md")):
            feature = json_block(record.read_text(encoding="utf-8"), record.relative_to(ROOT))
            if feature is not None:
                if feature.get("id") != record.stem:
                    failures.append(f"{record.relative_to(ROOT)}: feature ID must match its filename")
                features.append(feature)
    for feature in features:
        fid = feature.get("id", "?")
        if fid not in roadmap:
            failures.append(f"ROADMAP-LINKS.md feature {fid} is not in ROADMAP.md")
        for ref in feature.get("slices", []):
            sid = ref.rsplit("#", 1)[-1]
            if slices is not None and sid not in known:
                failures.append(f"ROADMAP-LINKS.md {fid} names unknown slice {ref}")
else:
    print("note: ROADMAP-LINKS.md or ROADMAP.md missing; feature check skipped")

for failure in failures:
    print(f"FAIL {failure}")
print(f"planning checks: {'FAILED' if failures else 'passed'} ({len(failures)} problem(s))")
sys.exit(1 if failures else 0)
