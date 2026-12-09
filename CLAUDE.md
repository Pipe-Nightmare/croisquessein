# Croisquessein — agent instructions

Outside contributors and their agents: start with [CONTRIBUTING.md](CONTRIBUTING.md). The lease,
BuildDrive, `~/.claude/scripts` and push-to-`master` rules below are the maintainer's machine
rules; `./test/run.sh` runs without them, and outside work lands by pull request.

Read [SPEC.md](SPEC.md), [DECISIONS.md](DECISIONS.md), [LANES.md](LANES.md) and the selected
brief in [SLICES.md](SLICES.md) before claiming work or editing. One worker owns each active
lane; take shared files in the order LANES.md gives.

## Ownership

This repository owns the whole Croisquessein app: the native window and menu bar item, its background
service, the adapters and the SQLite store. It does not own the build lease, the verification
scripts, the work queue or the decision tools of the reference setup: those stay in
`claude-config`, and Croisquessein reaches them only through adapters with fixture doubles. Nothing
personal to the maintainer is committed here; paths and commands are user settings.

Use an agent-owned linked worktree under `~/BuildDrive/claude-worktrees` (this repo's
`.claude/worktrees` link); the primary checkout is a shared reading surface. Preserve unrelated
work.

## Verification

`./test/run.sh` is the single entry point, here and in CI. Before the app exists it runs the
planning checks; the first code slice extends it to build and test the app through the build
lease when `~/.claude/scripts/build-lease.sh` exists, and plainly when it does not. Use the
touched suite while developing; one full `./test/run.sh` precedes landing code. Docs-only ranges
run no build gate. Tests keep to the shared time limits; a soak or scale test goes behind an
opt-in flag.

Interface work is not done until Greg has looked at it: capture each designed state in light
and dark and present it. Tests and agent review never stand in for his approval. Bright colour,
its own palette (never Signalbox's yellow and near-black), and motion that means something:
[SPEC.md](SPEC.md#ui).

## Safety and evidence

Never conflate passed tests, a whole gate, a verified remote landing and Greg's acceptance. A
skipped, timed-out or inconclusive check stays inconclusive. Adapters never read, copy or store
provider tokens, and nothing here calls a model API directly.

## Landing

This repo has no merge queue. After the authorized change and its proportionate checks, commit
only owned paths in the worktree, fetch, rebase onto `origin/master`, then push
`HEAD:refs/heads/master`. Never force push or edit the primary checkout. Fetch again and verify
`git rev-list --count origin/master..HEAD` prints `0`. Reconcile ROADMAP, SLICES and
ROADMAP-LINKS together before landing. An outside pull request lands the same way: fetch its
branch into an owned worktree, gate, and push its commits unrebased where they apply cleanly so
GitHub records it merged.
