# Croisquessein — agent instructions

Outside contributors and their agents: start with [CONTRIBUTING.md](CONTRIBUTING.md). The lease,
BuildDrive and `~/.claude/scripts` rules below are the maintainer's machine rules;
`./test/run.sh` runs without them. Every change, the maintainer's included, lands by pull
request.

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

For v1.5.0 use the [polish handoff and scoped checks](docs/SLICE-CHECKS.md).

`./test/run.sh` is the single entry point, here and in CI. Before the app exists it runs the
planning checks; the first code slice extends it to build and test the app through the build
lease when `~/.claude/scripts/build-lease.sh` exists, and plainly when it does not. Use the
touched suite while developing; one full `./test/run.sh` precedes landing code. Docs-only ranges
run no build gate; CI agrees, running only `./test/run.sh --docs-only` on Linux when
`test/docs_only.py` classes a change as documentation (Markdown under `Tests/` is not). Tests keep to the shared time limits; a soak or scale test goes behind an
opt-in flag.

Interface work is done when its checks pass: capture each designed state in light and dark and
put the pairs in the pull request. Agents close slices when their checks pass ([D-25](DECISIONS.md))
and close roadmap features once their required slices land ([D-34](DECISIONS.md)); Greg does not
review each change. Bright colour, its own palette (never Signalbox's yellow and near-black), and
motion that means something: [SPEC.md](SPEC.md#ui).

## Safety and evidence

Never conflate passed tests, a whole gate and a verified remote landing. A
skipped, timed-out or inconclusive check stays inconclusive. Adapters never read, copy or store
provider tokens, and nothing here calls a model API directly.


## Tracker records

Use the version directories in [SLICES.md](SLICES.md) and the record directories for
[issues](docs/issues/), [decisions](docs/decisions/) and [lanes](docs/lanes/).
In an implementation pull request, mark the slice landed or strike the issue ID in
its record. Keep completed briefs and closed issue records in place. Read readiness from the item
records and the existing dependency and concurrency rules. The lane snapshots record
historical assignments. Edit lane ownership only when it changes. Run the canonical
roadmap check and use `roadmap-links.rb --render` for current progress. Change the roadmap
and its mappings when the plan, feature mapping or acceptance record changes.

## Landing

Every change lands by pull request: `master` is protected, refuses direct and force pushes, and
merges only a pull request whose CI `test` check has passed (D-18 in
[DECISIONS.md](DECISIONS.md)). After the authorized change and its proportionate checks, commit
only owned paths on a branch in the worktree, fetch, rebase onto `origin/master`, and push the
branch. Open one pull request per slice or issue against `master`, titled as a Conventional Commit
ending in its ID (for example `feat(loop): fill the queue from the work-source commands (S-31)`),
listing the checks run. The sole exception to one slice per branch and pull request is the
[Sessions pilot](docs/lanes/WORKSPACE.md#sessions-pilot) for S-147 and S-148. Check the conditions
there before assigning either slice. See [scoped coverage](docs/WORKSPACE.md#scoped-coverage)
for the local comparison helper.

No review is required, so merge it yourself: `gh pr merge <n> --squash --auto` hands it to GitHub,
which squash-merges once the check passes. Never bypass the protection, and never edit the primary
checkout. A change has landed when its pull request shows merged; a queued auto-merge is not
landed. If CI fails, fix the branch and push again. An outside pull request lands the same way
once the maintainer's gate passes on it.
