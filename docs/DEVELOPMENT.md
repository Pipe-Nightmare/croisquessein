# Developing Croisquessein

## Requirements

macOS 14 or later, Xcode with a Swift 6 toolchain, and `python3`.

## The one command

```sh
./test/run.sh
```

It is the same command CI runs on every pull request. Today it runs the planning checks:
every relative link in the Markdown resolves, every slice named in `LANES.md` exists in
`SLICES.md`, and every feature in `ROADMAP-LINKS.md` appears in `ROADMAP.md`. The first code
slice extends it to build the app and run its tests.

## What exists today

The specification, roadmap, slices and lanes. No app code yet; the first slices in
[LANES.md](../LANES.md) create the project, the test entry point and the design system.

## External commands and fixtures

Croisquessein drives provider CLIs and, in the maintainer's reference setup, a few private scripts
(the work queue, owed decisions, the build lease). Every one of them sits behind an adapter
protocol with a fixture double, so the app builds, runs and tests from a fresh clone with no
provider account and none of those scripts. A slice that needs a real CLI says so in its brief
and keeps that check out of `./test/run.sh`.

## Repository hosting

GitHub under [Pipe Nightmare](https://github.com/Pipe-Nightmare) is the authoritative source.
