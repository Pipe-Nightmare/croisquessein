Outcome: landed

## Improvements

- Category: Tests-and-Builds
  Observation: The package rebuilt after a prose-only edit.
  Evidence: `test/run.sh` exited 0 after 42 seconds.
  Proposal: Check the changed paths before compiling.
  Target: test/run.sh
- Category: tooling
  Observation: The command rejected a registered fixture.
    It described the same fixture as ready on the previous line.
  Evidence: docs/ADAPTERS.md:48
  Proposal: Print the failing field's name.
  Target: `croisquessein-dev run`

## Traps

- Leave the fixture path relative to the scenario.
