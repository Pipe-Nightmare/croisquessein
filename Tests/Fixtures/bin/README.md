# Fake CLIs

`claude` and `codex` here stand in for the real CLIs in every test, so `./test/run.sh` runs with
neither installed and no test can reach a real one. Tests pass this folder as the CLI search path
explicitly and fail if a CLI resolves anywhere else. Each is a small bash script with no
dependencies beyond `/bin/bash`; contracts for the real commands are in
[docs/ADAPTERS.md](../../../docs/ADAPTERS.md).

## Version

`--version` prints a fixture version and exits 0, whatever else is set:

| Script | Prints | The locator reads |
| --- | --- | --- |
| `claude` | `0.0.1-fixture (Claude Code)` | `0.0.1-fixture` |
| `codex` | `codex-cli 0.0.2-fixture` | `0.0.2-fixture` |

## Replaying a stream

Any other invocation replays the stream file named by `CROISQUESSEIN_FIXTURE`, one line at a time,
ignoring its arguments. A line that does not start with `#` is printed to standard output as it
is: usually one JSON event, as the real CLI would stream it. Empty lines are skipped. A line that
starts with `#` is a directive:

| Directive | Does |
| --- | --- |
| `#exit N` | Exits at once with status `N`; later lines are not replayed |
| `#stderr TEXT` | Prints `TEXT` to standard error |
| `#ignore-sigint` | Ignores `SIGINT` from here on |
| `#env NAME…` | Prints `NAME=value` for each variable named, or `NAME unset` |

Reaching the end of the file exits 0. Slices that need more add a directive here and to both
scripts (S-24 adds `#spawn N`).

## Exit statuses of the scripts themselves

| Status | Meaning |
| --- | --- |
| 64 | `CROISQUESSEIN_FIXTURE` is not set |
| 65 | The stream holds an unknown directive (named on standard error) |
| 66 | The stream file cannot be read |

## Example

```sh
printf '{"type":"start"}\n#stderr warming up\n#exit 3\n' > /tmp/stream.jsonl
env -i PATH=/usr/bin:/bin CROISQUESSEIN_FIXTURE=/tmp/stream.jsonl Tests/Fixtures/bin/claude
```

prints `{"type":"start"}`, writes `warming up` to standard error and exits 3.
