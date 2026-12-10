#!/usr/bin/env bash
# test/run.sh — Croisquessein's one check command, run the same way locally and in CI.
#
# Today: the planning checks (test/check_planning.py). The first code slice adds the app
# build and its tests here, through the maintainer's build lease when
# ~/.claude/scripts/build-lease.sh exists and plainly when it does not.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "== planning checks"
python3 test/check_planning.py
python3 test/check_brand.py
