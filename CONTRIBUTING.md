# Contributing to Croisquessein

Thanks for looking. Croisquessein is MIT licensed (see [LICENSE](LICENSE)); anything you
contribute is offered under the same licence.

## The short version

1. Pick an open slice from [SLICES.md](SLICES.md). [LANES.md](LANES.md) shows which slices
   are ready now and which can run side by side.
2. Say you are taking it: open an issue titled `S-NN: <slice title>`, or a draft pull request
   that names the slice. One person per slice at a time; if a slice already has an open issue
   or draft, pick another or ask there.
3. Fork, branch from `master`, and build exactly what the slice's brief says, with tests for
   any behaviour it adds or changes.
4. Run `./test/run.sh` until it passes.
5. Open a pull request against `master` that names the slice and lists the checks you ran.

GitHub Actions runs the same `./test/run.sh` on every pull request. A first-time
contributor's run waits until the maintainer approves it.

## What you need

A Mac on macOS 14 or later with Xcode, and `python3` for the planning checks. `./test/run.sh`
checks the planning documents (links, slice and feature IDs), runs the package tests and
builds the app; [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains each step.

## Slices, briefs and the spec

[SPEC.md](SPEC.md) wins over everything else. Each slice in [SLICES.md](SLICES.md) is one
vertical piece that ends in something you can demonstrate, with a brief and the tests it must
add. Build the slice as briefed; if the brief looks wrong, say so in its issue before building
something else. Settled questions are in [DECISIONS.md](DECISIONS.md); please don't reopen one
without new information.

Croisquessein drives the maintainer's own scripts in its reference setup. Those scripts are not
public, and you never need them: every external command sits behind an adapter with a fixture
double, and slices are briefed against the fixtures.

## Design work is welcome

Croisquessein is meant to be beautiful. The mark, the app icon, the README and every view are slices
of their own. Visual work is accepted by the maintainer's own look at it, so include
screenshots or captures in light and dark with your pull request; a passing test suite is not a
visual approval.

## How a change lands

You never need to push to `master` or run the maintainer's tooling. Once a pull request is
green and reviewed, the maintainer runs the full gate on their own machines and lands it. The
pull request then shows as merged, or is closed with a note naming the commit it landed as.
Green CI means the tests passed on GitHub's macOS runner, and nothing more.

## Reporting problems

Use [Issues](https://github.com/Pipe-Nightmare/croisquessein/issues/new/choose) for defects and
proposals. Report vulnerabilities privately, as [docs/SECURITY.md](docs/SECURITY.md) explains.

## If you work with an AI agent

`AGENTS.md` and `CLAUDE.md` are written for the maintainer's own agents, and parts of them
describe machines you do not have. Ignore the build lease, `~/BuildDrive`, `~/.claude/scripts/*`
and the push-to-`master` landing steps: `./test/run.sh` does the right thing without them. The
product rules in those files still apply, as do `SPEC.md`, `SLICES.md`, `DECISIONS.md` and
`docs/`. Point your agent at this file first.
