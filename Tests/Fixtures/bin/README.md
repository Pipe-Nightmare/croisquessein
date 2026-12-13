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
| `#worker-gate` | Waits for a release file in the temporary CLI worktree and removes it before replaying the stream. A release written before the CLI reaches the directive is still consumed. Exits with 75 if no release arrives within 15 seconds. |
| `#hang` | Becomes `sleep`, one process, so it keeps running and prints nothing more until it is signalled; an earlier `#ignore-sigint` still holds (S-18) |
| `#env NAME…` | Prints `NAME=value` for each variable named, or `NAME unset` |
| `#env-names` | Prints `env-names: ` and the name of every variable in its environment, sorted and space-separated, without values; `PWD`, `OLDPWD` and `SHLVL`, which bash sets itself, are left out (S-25) |
| `#record-prompt` | Writes `cwd: ` and its working directory, then its last argument (the prompt), to `$HOME/<name>-prompt.txt`, `<name>` being `claude` or `codex`, replacing what was there (S-22) |
| `#commit MESSAGE` | Makes an empty commit with `MESSAGE` on the branch of its working directory, so a claimed landing has a commit the remote does not hold (S-43) |
| `#spawn N` | Starts `N` child processes named like the script (`claude` or `codex`) in its process group, each sleeping until signalled with its output sent to `/dev/null`; `SIGINT` ends them (S-24) |

Reaching the end of the file exits 0. Slices that need more add a directive here and to both
scripts.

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

## Work-source commands

`queue` and `decisions` stand in for the work-source and decisions commands
([docs/ADAPTERS.md → Work source](../../../docs/ADAPTERS.md#work-source)). Each prints the fixture file
named by its first argument, line by line, with the `#exit N` and `#stderr TEXT` directives above;
any other line starting with `#` exits 65. No argument exits 64; an unreadable file exits 66. The
fixtures live in `Tests/Fixtures/queues/`:

| File | Shows |
| --- | --- |
| `mixed.json` | Eight rows out of rank order: every field set on `S-14`, an untiered row, unknown fields, a row with no id, a `first` and a `lastAlone` row |
| `empty.json` | An empty queue |
| `broken.json` | Half a queue, then `#stderr` and `#exit 2`, as a queue tool that cannot reach its remote |
| `decisions.json` | Two owed decisions, one cited by two items |

```sh
Tests/Fixtures/bin/queue Tests/Fixtures/queues/broken.json
```

prints `{"format": 1, "items": [`, writes `queue: cannot read origin/master: …` to standard error and exits 2.

## Verification stop

`verify-stop` stands in for the user's verification-stop command, such as the reference setup's
`verify-app.sh --stop --repo <worktree>` ([docs/ADAPTERS.md → Clean stop](../../../docs/ADAPTERS.md#clean-stop)).
It appends its arguments, joined by spaces, as one line to `$HOME/verify-stop.log` and exits 0.
Given `--fail`, it records the line, prints `verify-stop: could not release the build lease` to
standard error and exits 1.

## Lease status command

`lease-status` stands in for the user's lease status command ([docs/ADAPTERS.md → Lease
status](../../../docs/ADAPTERS.md#lease-status)). It prints the fixture file named by its first argument as `queue`
does, with the same directives and exit statuses, and appends all its arguments as one line to
`$HOME/lease-status.log`. The fixtures live in `Tests/Fixtures/leases/`: `idle.json` (no lease), `waiting.json` (a
build lease waited on) and `holding.json` (a build lease held and a UI gate waited on).

## Remote CI command

`ci-queue` stands in for the remote CI command ([docs/ADAPTERS.md → Remote CI
queue](../../../docs/ADAPTERS.md#remote-ci-queue)). It prints the fixture file named by its first argument as `queue`
does, with the same directives and exit statuses. The fixtures live in `Tests/Fixtures/forge/`:

| File | Shows |
| --- | --- |
| `ci-saturated.json` | `macos-latest` with 5 running and 12 queued, the oldest queued at 10:55; `ubuntu-latest` with 2 running and none queued |
| `ci-idle.json` | Both kinds with nothing queued |

```sh
Tests/Fixtures/bin/ci-queue Tests/Fixtures/forge/ci-idle.json
```
