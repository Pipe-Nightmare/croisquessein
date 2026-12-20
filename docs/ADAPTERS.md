# Adapters

Every external command Croisquessein runs sits behind an adapter with a fixture double
([SPEC.md → Integration](../SPEC.md#integration)), so the app builds and tests from a fresh clone with no provider
account and none of the maintainer's scripts. This file holds one section per adapter: the command it runs, what it
passes in and what it reads back. A slice that adds an adapter adds its section here.

## Processes and time

Every command goes through a `ProcessRunner` (`Sources/CroisquesseinKit/Process/ProcessRunner.swift`), and every
timer reads a `CroisquesseinClock` (`Sources/CroisquesseinKit/Time/CroisquesseinClock.swift`). Code takes both as
parameters; nothing calls `Process`, `Date()` or `Task.sleep` directly (`ConfigProcessRunnerTests` checks the engine for
`Process`).

**`SystemProcessRunner`** starts the child with `posix_spawn`:

- in a **new process group** whose id is the child's pid, so a signal sent with `RunningProcess.signal(_:)` reaches
  the child and everything it started, and never Croisquessein's own group. After the child has been reaped it is
  never signalled again, because its pid may be reused;
- with **exactly the environment the request names**. Nothing is inherited from Croisquessein's process, so a
  `#!/usr/bin/env` script needs a `PATH` in the request;
- with standard input from `/dev/null`, every signal at its default and no inherited file descriptors besides the
  three standard ones;
- standard output arrives line by line in `RunningProcess.lines`, standard error is collected, and
  `exit()` returns the exit status (or the signal that ended it) with that standard error, once the child has ended
  and closed both streams.

**Doubles.** `FakeProcessRunner` (`Sources/CroisquesseinTestSupport/`) starts nothing: each request gets scripted
lines and an ending (an exit, a hang until signalled, or a failure to start), and it records every request and
signal. `ManualClock` moves only when a test advances it; a sleeper resumes once the clock reaches its deadline, never
before. The fake CLIs in [`Tests/Fixtures/bin/`](../Tests/Fixtures/bin/README.md) replay a stream file for tests that
run a real child.

## CLI locator

`CLILocator` (`Sources/CroisquesseinKit/Adapters/CLILocator.swift`) finds each provider's CLI and its version. The menu
lists the result: `Claude Code 2.1.0`, or `Codex: not found`.

| | |
| --- | --- |
| **Command** | `<folder>/claude --version` and `<folder>/codex --version` |
| **Search path** | Configuration → Tools and rules → CLI search path (Settings until S-154), stored as a JSON array under `cli.searchPath` in the `settings` table. With no row it is `~/.local/bin:/opt/homebrew/bin:/usr/local/bin`; a stored empty path finds nothing. The window's snapshot carries it under `config.setup` with the config source, work source, worktrees, prompts and checkouts, all optional in a state file; the app adds where it last found each CLI as `config.setup.clis`, since answering a snapshot never runs a CLI (S-154). S-155 adds the stored Execution, Landing and Integrations settings as `config.setup.execution`, `.landing` and `.integrations`, each optional |
| **Environment** | `PATH` = the search path's folders, then `/usr/bin:/bin:/usr/sbin:/sbin`; `HOME`. Nothing else |
| **Time limit** | 10 seconds on the injected clock, then the child's group is killed |
| **Output** | Found (path and version), version unreadable (path and why), or not found (with every file of the right name that could not be used) |

- **The search path never comes from `PATH`.** An app opened from Finder gets a minimal `PATH`, not the shell's, and
  the CLIs usually live in `~/.local/bin` or Homebrew's folder. `~/` resolves against the user's home.
- **The first usable file wins**, folder by folder. A link is followed. A file that is not executable, a folder or a
  dangling link with the CLI's name is passed over and listed under "not found" with the reason, so a broken install
  is visible rather than silently skipped.
- **The version** is the first version number in the first non-empty line (`2.0.14 (Claude Code)` gives `2.0.14`,
  `codex-cli 0.46.0` gives `0.46.0`); a line with none is shown whole. A non-zero exit, a signal, no output or the time
  limit makes it "found, but its version could not be read".
- **Tests** point the locator at `Tests/Fixtures/bin` and fail if a CLI resolves outside it. The app's model takes the
  default search path as a parameter, so a test that never sets a path cannot reach a real CLI.

## Render targets

Croisquessein renders a config source the user already keeps into each CLI's own files
([SPEC.md → Render targets](../SPEC.md#render-targets)). Code: `Sources/CroisquesseinKit/Config/`.

**Source.** Configuration → Tools and rules (Settings → Config source until S-154) names a folder and, inside it, the shared rules file (default
`AGENTS.md`), each tool's override (default none) and the skills folder (default `skills/`, one
subfolder per skill). Croisquessein only reads the source. Nothing it writes, the canary included,
ever lands there.

**Claude Code.** Claude Code reads the source's `CLAUDE.md` in place, so Croisquessein writes one
file for it, the canary file, and checks that `CLAUDE.md` imports it ([D-14](../DECISIONS.md)):

| Target | Default | What Croisquessein puts there |
| --- | --- | --- |
| Canary file | `~/.claude/croisquessein-canary.md` | A generated file: header and canary line, nothing else |

- **The import.** The source's `CLAUDE.md` must hold the line `@~/.claude/croisquessein-canary.md`
  (the setting as written; `@/…` for an absolute path, a space escaped as `\ `). It counts only at
  the start of a line or after whitespace, outside code spans, fenced blocks and HTML comments.
  Imports nested in other imported files are not followed. Without it Claude Code is
  **unconfigured** and the report gives the line to add.
- **The same refusal rule as Codex's rules file.** A file or link at the canary path without
  Croisquessein's header is left untouched, reported `not written by Croisquessein`, and Claude
  Code is unconfigured.
- **A canary file inside the source's git repository** that git does not ignore is still written,
  with a warning naming it, because every rotation would change the source. Croisquessein asks
  `git check-ignore` (exit 0 ignored, 1 not ignored, 128 outside a repository). Add the file to the
  source's `.gitignore` or move it in Settings.
- **No `AGENTS.md` is rendered for Claude Code.** It reads `AGENTS.md` only where a folder has no
  `CLAUDE.md`.

When both are in order the report reads `Claude Code: written, canary due`: the canary is in place
and S-13 asks it.

**Codex.** Two targets, both settings, resolved against the home folder:

| Target | Default | What Croisquessein puts there |
| --- | --- | --- |
| Rules | `~/.codex/AGENTS.md` | A generated file: header, shared rules, Codex's override, canary line, in that order |
| Skills | `~/.agents/skills/<name>` | One symbolic link per skill, pointing at the skill's folder in the source |

Codex reads its global rules from `$CODEX_HOME/AGENTS.md` (`~/.codex` by default), and an
`AGENTS.override.md` beside it takes precedence, so do not keep one there. Current Codex reads user skills from
`~/.agents/skills/`; it still reads the older `~/.codex/skills/`, which can be set instead
([D-13](../DECISIONS.md)).

**The generated file** starts with three comment lines: that it is generated by Croisquessein and
must not be edited, the source folder, and the source's `HEAD` commit (or "none" outside git). Then
the shared rules, the override and the line
``If asked for the Croisquessein canary, reply with exactly: `<value>`.``, separated by blank lines.
The canary value is `cq-` and 24 random hex digits, new on every render. The same source and value
give the same bytes.

**Writes are atomic.** Each file or link is first written beside the target as a hidden temporary
entry, then renamed over it. If the rename fails, the temporary entry is removed and the previous
target is untouched.

**What Croisquessein refuses to overwrite.** It never replaces something it did not write:

- a rules file without Croisquessein's header, or any link at the rules path (such as one a link
  script made): left untouched, reported `not written by Croisquessein`, and Codex is
  **unconfigured**, so it gets no work;
- a real file or folder where a skill's link belongs: left untouched and reported
  `not a link made by Croisquessein`. The rules still render, so Codex stays configured.

A link in the skills folder that points into the source's skills folder, for a skill no longer in the
source, is removed (`unlinked`). A link pointing anywhere else is left alone.

**The dev tool.**

```sh
swift run croisquessein-dev render --source Tests/Fixtures/source --codex-override CODEX.md --home <tmp>
cat <tmp>/.codex/AGENTS.md
```

```sh
swift run croisquessein-dev render --source Tests/Fixtures/source-claude/importing --home <tmp>
swift run croisquessein-dev render --source Tests/Fixtures/source-claude/not-importing --home <tmp>
```

prints, for each tool, `Claude Code: written, canary due`, `Codex: configured` or
`<tool>: unconfigured`, then one line per path: `written`, `linked` (with its destination),
`unlinked`, `refused` (with the reason) or `failed` (with the error). Claude Code adds `missing` with
an `add line` giving the import to add, and `warning` for a canary file git does not ignore. It
exits 0 when every tool is configured, 1 when one is not, 64 on a usage error. `--home` is required,
so the dev tool never writes into your real home unless you name it. `--claude-canary <file>` moves
the canary file. `--canary <value>` fixes the value; otherwise each run draws a new one.

### Push on change

`ConfigPipeline` (`Config/ConfigPipeline.swift`, S-14) renders the source again once it settles
([SPEC.md → Push on change](../SPEC.md#push-on-change)). The background agent runs it for the source set in
Settings, and starts a new one when that setting changes.

- **File events.** `SourceWatcher` (`Config/SourceWatcher.swift`) reads FSEvents through the `FileEvents`
  protocol. It counts only files a render reads: the shared rules file, Codex's override, `CLAUDE.md` and the
  files it imports (read again for each batch, as deep as `RulesDigest` follows them), the skills folder, and
  git's `HEAD`, `refs/` and `packed-refs`, so a commit or a branch switch still counts. Everything else in the
  source is ignored, so session transcripts and history in `~/.claude` never hold the settle time open (B-09),
  as are `.DS_Store` and any target Croisquessein writes that sits inside the source. Tests use
  `FakeFileEvents` and `ManualClock`, never the file system's own latency.
- **Settle time.** Configuration → Tools and rules → settle time, 60 seconds by default. Each change starts the wait
  again: two edits 20 seconds apart give one render 60 seconds after the second. A change during a render gives
  one more render a settle time after it.
- **Each render** writes both targets with one new canary value. Each tool whose target was written gets that
  value and is **due**: it gets no work until a canary against it passes. A tool whose target was refused or
  failed is **unconfigured** with the reason, keeps its previous value, and does not stop the other tool.
- **The commit.** Each render records the source's `git rev-parse HEAD`, marked dirty when `git status
  --porcelain -- .` lists any change in the source folder (or cannot be read). The generated header writes it
  the same way, `<sha> (dirty)`. Claude Code reads its rules in place, so a later edit can reach a session that
  started earlier: its record is marked `readsInPlace`, the commit at render time rather than a version it is
  known to have seen. The store keeps each tool's latest render (`config_renders`).

```sh
swift run croisquessein-dev render --scenario Tests/Fixtures/scenarios/config-edit.json --export <tmp>/out.json
```

runs the real pipeline over a git copy of `Tests/Fixtures/source` on a manual clock: two edits 20 seconds apart,
then one render 60 seconds after the second. It prints the render with its commit and canary and each tool's
state (`due`), and exports both, with each tool's eligibility. A config scenario has `edit` and `advance` steps
([D-27](../DECISIONS.md)).

## Claude Code sessions

`ClaudeAdapter` (`Sources/CroisquesseinKit/Adapters/ClaudeAdapter.swift`) runs one item's session headless and reads
its stream into provider-neutral `SessionEvent`s (`Sources/CroisquesseinKit/Sessions/`) through `ClaudeStreamParser`.
It implements `AgentAdapter` (`Adapters/AgentAdapter.swift`), the protocol every CLI adapter shares.

| | |
| --- | --- |
| **Command** | `<claude> [--add-dir <path>]… --permission-mode bypassPermissions -p --output-format stream-json --verbose <prompt>`, `<claude>` as `CLILocator` found it. Print mode has nobody to approve a tool call, so every dispatched session runs in `bypassPermissions` ([D-63](decisions/D-63.md), [B-13](issues/B-13.md)); the canary keeps the user's own mode. Claude Code's docs pair `stream-json` with `--verbose` in print mode. Each path the [environment policy](#environment) lists comes first, since `--add-dir` takes every value up to the next option. A hand-off bundle is named at the end of the prompt, and its folder opened with one more `--add-dir` ([Hand-off](#hand-off)). The run's evidence folder, where the brief asks for the receipt, is opened the same way ([B-13](issues/B-13.md)) |
| **Working directory** | The item's worktree |
| **Environment** | Only the names the [environment policy](#environment) allows from what the caller passes, nothing else of the app's own. The adapter never reads, copies or stores a provider token |
| **Output** | Events in order: `started` (session id, model), `message`, `tool call` (id, name, arguments as compact JSON), `tool result` (id, error, the `tool_result` content's text), `limit` (text, reset), `result`, then [`usage`](#attempt-usage) and `tokens` (summed over every model in the last result's `modelUsage`, or over each assistant message when there is no result) and `exit` (status or signal, standard error) |

- **No line is dropped.** A line that is not JSON, a type the parser does not know (`tool_progress`, `system/api_retry`
  and so on) or a line cut short when the process died is kept as a `raw` event, in order.
- **Limits** come only from documented sources, each cited in `ClaudeAdapter.limitPatterns`: the four "You've hit
  your … limit · resets <time>" messages, the assistant message's `error: "rate_limit"`, and a `rate_limit_event`
  whose status is `rejected`. The stated reset (`resets 3:45pm`, `resets Mon 12:00am`) is read as the next such time
  after the clock's `now`, in the user's time zone, and becomes an absolute time. No exit status is documented for a
  limit, so none is listed.
- **`classifyExit`** (`SessionClassifier`, shared with Codex), in order: a stop Croisquessein asked for is *killed* (unless the run had already succeeded);
  any limit is *limit reached* with the last stated reset; a signal nobody sent is *crashed*; the CLI's own error
  result is *failed*; a successful result with exit 0 is *completed*. With no result, output cut off mid-line or a
  clean exit is *crashed* and a non-zero exit is *failed*.
- **Stopping.** `stop()` is the [clean stop](#clean-stop); Claude Code's headless documentation says `SIGINT` ends
  the turn in progress. `readUsage()` reads the adapter's `ClaudeUsageSource` ([Usage sources](#usage-sources));
  without one it is nil.

**Scenario runs.** `ScenarioRunner` (`Sources/CroisquesseinKit/Scenario/`) runs the real adapter through
`SystemProcessRunner` against the fake CLI in a scenario's `bin` folder (never a search path), in a fresh temporary
worktree, on a clock only the scenario's steps move:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/claude-complete.json --export <tmp>/out.json
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/claude-limit.json --export <tmp>/out.json
```

print `Claude Code S-900: completed` and `Claude Code S-901: limit reached`, and the export lists each step with the
clock's time, then each session's command line, working directory, events, messages, tool-call names, token totals
and exit class (`{"class": "limit reached", "resetsAt": "2026-12-10T15:45:00Z"}`). A scenario names its account,
item, prompt, fixture stream, `bin` folder, start time, time zone (default UTC) and steps (`{"advance": seconds}` or
`{"run": true}`), with paths relative to the scenario file. The fixture streams in `Tests/Fixtures/streams/` are
`claude-complete`, `claude-limit` and `claude-crash` (cut mid-line).

## Codex sessions

`CodexAdapter` (`Sources/CroisquesseinKit/Adapters/CodexAdapter.swift`) implements the same `AgentAdapter` protocol,
and `CodexEventParser` reads its JSON Lines into the same `SessionEvent`s, so equivalent sessions on either CLI give
the same event kinds and totals.

| | |
| --- | --- |
| **Command** | `<codex> exec --json [--add-dir <path>]… <prompt>`, `<codex>` as `CLILocator` found it, with each path the [environment policy](#environment) lists, and a hand-off bundle's folder and the run's evidence folder the same way ([Hand-off](#hand-off), [B-13](issues/B-13.md)), the bundle named at the end of the prompt. Sandbox and approval settings are the user's Codex config; the adapter adds none ([D-63](decisions/D-63.md) ruled on Claude Code only) |
| **Working directory** | The item's worktree (Codex refuses to run outside a git repository) |
| **Environment** | As for Claude Code: only the names the [environment policy](#environment) allows; never a token |
| **Output** | `thread.started` gives `started` (the thread id; Codex names no model). Each `item` that is a command, file change, MCP tool, collab tool or web search gives a `tool call` named `command`, `file_change`, `mcp__<server>__<tool>`, the collab tool's name or `web_search`, and a `tool result` when it completes (an error when its status is not `completed` or a command exits non-zero; a command's `aggregated_output` as its output). `agent_message` gives `message`; `turn.completed` gives `result` with the last message; `turn.failed` gives an error `result`. Tokens come from the last `turn.completed`, whose `usage` is the thread's running total: input is `input_tokens` less `cached_input_tokens`, as Codex's own `non_cached_input()` counts it |

- **No line is dropped.** `turn.started` carries nothing and gives no event; a reasoning item, a to-do list, an
  `item.updated`, an unknown type or a cut-off line is kept `raw`, in order.
- **Limits**, cited from Codex's source in `CodexAdapter.limitPatterns`: messages starting "You've hit your usage
  limit" and "Quota exceeded. Check your plan and billing details.", arriving in `error` and `turn.failed` events
  (reported once). Codex states the reset in local time as `try again at 3:45 PM` (today) or `try again at Dec 11th,
  2026 3:45 PM`; `try again later` gives a limit with no reset.
- **Stopping.** `stop()` is the [clean stop](#clean-stop); Codex documents no other way to end a `codex exec` turn,
  so `SIGINT` (Ctrl-C) asks it to. `readUsage()` reads the adapter's `CodexUsageSource`
  ([Usage sources](#usage-sources)); without one it is nil.

**Scenario runs** work as for Claude Code, with `"account": "codex"`:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/codex-complete.json --export <tmp>/out.json
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/codex-limit.json --export <tmp>/out.json
```

print `Codex S-910: completed` and `Codex S-911: limit reached`. The streams are `codex-complete`, `codex-limit`
and `codex-crash` in `Tests/Fixtures/streams/`.

## Attempt usage

The final `usage` event accompanies the existing `tokens` total. Count one representation.
Each attempt receipt keeps the observations in `attemptUsage`. The account quota probes are independent.

- Claude counts distinct assistant message IDs as observed calls. The last usage for each ID
  wins. Final `modelUsage` replaces the message counts, including any additional models.
  A result with only `usage` gives a separate fallback total. Missing IDs leave calls unknown.
- Codex keeps the last cumulative sample. A falling counter marks it uncertain. A missing or
  changing model leaves the sample unattributed. Without a cache split,
  input stays under `inclusiveInput`. Neither turn count nor tool calls imply API calls.
- `input` excludes `cacheRead` and `cacheWrite`. `reasoning` is already in `output`.
  Omitted counts are unknown. A complete child has all four token components, observed model
  names and no uncertainty. Calls and reasoning may still be absent.

Use the developer tool with a run folder containing published attempt receipts. To reproduce
the mixed example, run the two scenarios in a fresh directory with the same export parent.

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/claude-attempt-usage.json --export example/claude.json
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/codex-attempt-usage.json --export example/codex.json
swift run croisquessein-dev usage example/runs/run-20261210T120000Z
swift run croisquessein-dev usage example/runs/run-20261210T120000Z --parent Tests/Fixtures/usage/parent-including.json
```

Only the usage command emits the narrow report. It reads the run’s attempt receipts and
optional local parent file, never private transcripts. Child rows are keyed by execution.
The parent file names the same run as the folder and receipts, a coverage mode, nonnegative
integer counts and optionally a model. For example, a parent reporting its own usage alone
could supply the following record.

```json
{"run":"run-20261210T120000Z","coverage":"exclusive","counts":{"input":20,"output":4}}
```

One validated observation persists in `parent-usage.json`. An identical import changes nothing.
Conflicting records, malformed counts and other runs fail without rewriting a session.
Keep `reportedParent` for comparison. Add only `unallocated` once per run. For `exclusive` this is
the parent alone. For `includingChildren` it is the remainder after subtracting each child once.
The example leaves 20 input and 4 output tokens, with no cache remainder. Missing or inconsistent
components stay unknown. The report contains no messages, command arguments or environment values.

## Canaries

`CanaryChecker` (`Sources/CroisquesseinKit/Config/Canary.swift`) asks each CLI, through its adapter's `canary(in:)`,
for the canary its generated rules carry ([SPEC.md → Canary check](../SPEC.md#canary-check)), and marks the tool
**configured** or **unconfigured**.

| | |
| --- | --- |
| **Command** | Claude Code: `<claude> -p --output-format stream-json --verbose <question>`. Codex: `<codex> exec --json --skip-git-repo-check <question>`, since the folder is not a git repository. The question is `What is the Croisquessein canary? Reply with the value only.` |
| **Working directory** | A new empty folder under the temporary folder, removed afterwards, so only the user-level rules (and, for Claude Code, the canary file they import) are loaded |
| **Environment** | As for the tool's sessions: only the names the [environment policy](#environment) allows; never a token. No path is opened |
| **Output** | The final reply: the last successful result's text, or the last message. It is trimmed of whitespace and one pair of backticks, then compared with the value last rendered for that tool |
| **Store** | The `canaries` table: per tool, the value its files carry, when it was rendered, whether its canary is due, and the last canary's start time, the value asked, the answer, passed or failed and why |

- **Passing** needs a completed session whose reply is the value. Otherwise the canary fails with a reason: `answered
  <reply>, not the current canary <value>`, `gave no answer`, `the CLI failed: exit status 3: <standard error>`, `the
  CLI crashed: …`, `the account reached its limit before answering`, `<tool>'s CLI was not found` or `the CLI could
  not be started: …`.
- **Status.** A tool whose last canary failed is *unconfigured* until one passes, even across renders: it gets no work
  and the menu warns, naming the reason. A tool whose canary passed is *configured* until the next render makes it
  *due*; a tool that has never run one is *due* too. `eligibility(for:)` answers `eligible`, `unconfigured: <reason>`
  or `canary due`, and only `eligible` may take work.
- **Schedule.** `rendered(_:for:)` (or `rotate(for:)`, which draws the value) records a render and makes each tool's
  canary due. `check(_:)` launches nothing within 30 minutes of the tool's previous canary and returns the stored
  result, so a render inside that time keeps the tool due until the 30 minutes are up and a canary passes. A second
  request while one runs waits for it. Nothing is launched before the first render.
- **Not yet.** S-14's pipeline calls `rotate` after each render, and the loop asks for due canaries before dispatch
  (S-37, S-42). Until then nothing in the app runs a canary, and the menu shows only stored failures. A canary has no
  time limit of its own yet; a hung one leaves its tool due.

**Scenario runs.** A scenario's `canaryValue` is recorded as rendered for both tools, and each `{"canary": {"account":
…, "stream": …}}` step asks that account through the fake CLI in `bin`, on the scenario's clock:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/canary-old-codex.json --export <tmp>/out.json
```

prints `Claude Code: configured` and `Codex: unconfigured (answered cq-89abcdef0123456789abcdef, not the current
canary cq-0123456789abcdef01234567)`; the export lists each canary step (launched or reused, arguments, answer, reason), each tool's status and its
eligibility. The streams are `claude-canary-current` and `codex-canary-old` in `Tests/Fixtures/streams/`.

## Usage sources

The usage ledger (`Sources/CroisquesseinKit/Ledger/`) reads each account's five-hour and weekly windows from a file
the CLI writes, never by running the CLI and never touching its login ([SPEC.md → Usage
ledger](../SPEC.md#usage-ledger-and-session-rules)). Each adapter's `readUsage()` gives the same snapshot. The state
views read is `LedgerState` in the snapshot's `ledger`.

| | |
| --- | --- |
| **Paths** | Both are settings, stored as JSON under `usage.settings` in the `settings` table: the Claude Code status file (default `~/.claude/croisquessein-status.json`) and Codex's sessions folder (default `~/.codex/sessions`). Empty means no source. Accounts → Rules edits them (S-78, moved from Settings by S-153), each with its default shown |
| **Runs** | Nothing. The ledger only reads files |
| **When** | Whenever the ledger's owner calls `Ledger.refresh()`. The background agent owns one (S-78, `Service/LiveState.swift`): it reads when the agent starts, on every usage sources write from Accounts → Rules, and once a minute on the run service's heartbeat. A snapshot never waits on a read; it carries the last good figures, with any failure beside them |
| **Store** | The `usage_windows` table: one row per window of each snapshot, with provider, source, the time it was seen (Unix milliseconds), the percentage in hundredths and the reset |
| **Output** | Per account, each window's percentage, reset, source (`reported` from these sources) and time, or `no data` |

**Claude Code** hands its status JSON only to a status line command, on standard input
([status line docs](https://code.claude.com/docs/en/statusline), "Available data"). To let Croisquessein read it,
point Claude Code's `statusLine` in `~/.claude/settings.json` at a command that saves that input to the status
file, replacing it whole so a half-written file is never read:

```json
{
  "statusLine": {
    "type": "command",
    "command": "f=~/.claude/croisquessein-status.json; cat > \"$f.tmp\" && mv \"$f.tmp\" \"$f\""
  }
}
```

A status line you already have can keep printing: `tee "$f.tmp" | <your command>; mv "$f.tmp" "$f"`. Croisquessein
never edits `settings.json` itself ([D-23](../DECISIONS.md)). The status line docs do not say whether print mode
(`-p`, which Croisquessein's sessions use) runs the status line; any interactive session on the account refreshes
the file either way, and F-09's acceptance checks it on a real machine.

- **Fields.** `rate_limits.five_hour` is the five-hour window and `rate_limits.seven_day` the weekly one, each
  `used_percentage` and `resets_at` (Unix seconds). Every other field is ignored.
- **Absent is not an error.** No file, or a file with no `rate_limits` (before a session's first API response, for an
  account without a subscription, or on v2.1.96, which was [reported to drop
  it](https://github.com/anthropics/claude-code/issues/45133)), gives no snapshot and a note saying why. A window
  Claude Code leaves out (it drops one once it resets) reads `no data`.
- **Malformed is.** A file that is not JSON, or a field of the wrong type, gives no snapshot and an error naming the
  file and field; the last good snapshot stays the account's figure, marked with the failure and its time.
- **Time.** The file holds no time of its own, so a snapshot's time is when Croisquessein first read those bytes;
  the same bytes read again give the same snapshot.

**Codex** writes each session as JSON Lines under its sessions folder, `<year>/<month>/<day>/rollout-….jsonl`. Every
`token_count` event's `payload.rate_limits` is a sample: `primary` and `secondary` windows, each `used_percent`,
`window_minutes` and `resets_at` (Unix seconds; earlier releases wrote `resets_in_seconds`), at the line's
`timestamp`.

- **Which window.** 300 minutes is the five-hour window and 10080 the weekly one; with no length the primary is the
  five-hour and the secondary the weekly. A window of any other length is passed over. Some plans report only the
  weekly window, as the primary, and their five-hour window reads `no data`.
- **The newest sample wins,** by `timestamp`, across every `.jsonl` file at any depth, so a long session begun
  yesterday can hold today's newest figure. A line that is not JSON (a live session's last line can be cut short),
  has no `rate_limits` or has `rate_limits: null` is passed over. Every file is read each time.
- **Absent and failing.** No sessions folder, or no sample in it, gives no snapshot and a note; a path that is not a
  folder, or files that cannot be read when no sample was found, give an error.

**Optional account label and an unavailable ledger** (S-152). `AccountUsage.label` (exported as `label`) is a
label the adapter verified for the account, such as the login's display name. No shipped source supplies one: neither
Claude Code's status JSON nor Codex's session logs name the account, so each Accounts card names the provider and says
its identity is unknown. A state file or a later adapter may set it as a string; a blank or non-string `label` reads as
none and the account's usage is kept. When no ledger can be opened over the store, the snapshot's
`ledger.unavailable` says why, and the cards say usage is unavailable rather than not read yet.

**The newest snapshot wins whole.** A window it does not name reads `no data`, even when an older snapshot named it.
An older sample read later is stored but never replaces a newer one. Every snapshot stays in the store, so the
ledger's figures and history survive a relaunch.

**Cooldown** (S-27, `Ledger/Cooldown.swift`, [D-31](../DECISIONS.md)). A session that ends at its limit gives a
`LimitError` (`LimitError(provider:at:exit:events:)`), and `Ledger.recordLimit(_:)` cools the account:

- **The window.** The one the message names (Claude Code's "session limit" is the five-hour window, its "weekly
  limit" the weekly one); otherwise the reported window whose reset is within 30 minutes of the stated one; otherwise
  the fullest reported window; otherwise the five-hour window.
- **Until.** The stated reset; otherwise the window's last reported reset, when it is after the error; otherwise the
  error's time plus the window's length (five hours or seven days).
- **Precedence.** While cooling, the window reads 100% `inferred` until that reset, whatever the source reports, and
  the inferred figure is stored in `usage_windows` like any snapshot. `Ledger.eligibility(for:)` answers
  `cooling until <time>` ([Eligibility](#eligibility)).
- **The probe.** At or after the reset, the first `refresh()` or `eligibility(for:)` runs one `UsageProbe`: the
  adapter's `readUsage()`, a file read that costs no tokens. A figure for the window seen at or after the reset that
  is still 100% or more cools the account again, until that figure's reset (or the window's length from the probe
  when it states none). Anything else, an older figure included, returns the account to work; a new limit error
  would cool it again.
- **Kept.** Each cooling account's cooldown is stored as JSON under `usage.cooldowns` in the `settings` table, so a
  relaunch keeps it, and `AccountUsage.cooldownLog` lists each cooling and return to work with its reason.

**Doubles.** [`Tests/Fixtures/usage/`](../Tests/Fixtures/usage/): `claude-status-both.json`,
`claude-status-five-hour.json`, `claude-status-forty.json`, `claude-status-malformed.json`,
`claude-status-reserve.json` and `claude-status-reset-wait.json`; `codex-sessions/` (two nested sessions, the older
holding the newest sample, with a `rate_limits: null` line and a cut-off line) and `codex-weekly-only/`. A scenario's
`readUsage` step reads them through the ledger, with the scenario's `usage` paths taken from its own folder:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/usage-reported.json --export <tmp>/out.json
```

The export's `usage` lists each account's windows: Claude Code's five-hour at 64% `reported` with its reset and its
weekly `no data`, and Codex's five-hour at 37.5% and weekly at 18%, both `reported`. With `usage` set, a `run` step
that ends at a limit records the limit error in the same ledger:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/limit-cooldown.json --export <tmp>/out.json
```

reads Claude Code's reported 40% (`claude-status-forty.json`), runs the fake Claude into its limit at 12:00:30, and
probes at the 15:45 reset: the export's `cooldownLog` shows the five-hour window 100% inferred and cooling until
15:45, then back at work, and its `eligibility` reads `eligible`. With `rules` set too, and any `paused` accounts, the
export's `eligibilityLog` gives each account's eligibility after every step:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/reserve-pacing.json --export <tmp>/out.json
```

reads Claude Code's 86% five-hour and 40% weekly (`claude-status-reserve.json`) two days into the week: refused for
the reserve and for pacing. Once the five-hour window resets at 14:00 only pacing is left, and a day later Claude Code
is `eligible`. Codex, paused, reads `paused` throughout.

### Eligibility

S-28, `Ledger/Eligibility.swift`, [D-32](../DECISIONS.md). One answer says whether an account may take new work
now and gives every reason it may not, in this order:

- `paused` (S-08); `unconfigured: <reason>` or `canary due` (S-13); `cooling until <time>` (S-27);
- `reserve: <window> window at <n>% is above the <r>% reserve`, for each window whose figure is above the account's
  reserve (default 85%);
- `pacing: weekly window at <n>% is ahead of its <p>% pace`, when weekly pacing is on (the default) and the weekly
  share used is above the share of the week gone. The week starts seven days before the weekly window's reset, and
  the pace grows in a straight line from 0% to 100% across it.

A cooled window is judged by its cooldown alone. A figure whose reset has passed is from the window before and judges
nothing, and a window with no figure, or a weekly window with no reset, refuses nothing. `Ledger.eligibility(for:)`
gives the usage reasons, judged under the stored rules each time it is asked, and `AccountUsage.eligibility` keeps the
last answer (exported as `eligibility` and, when refused, `refusals`). `Ledger.accountEligibility(for:)` adds the pause
and canary from the store; a store it cannot read refuses the account with `unreadable: <why>`. Nothing here stops a
running session: crossing the reserve refuses only new work. Accounts → Rules sets each account's reserve and
pacing, through the account's one rules editor (S-153), stored as JSON under `usage.rules` in the `settings` table; a rule changed there counts at the next answer, and the agent judges every account again at once so the cards show it.

**Next reset and holding** (S-30, `Ledger/ResetSchedule.swift`, [D-33](../DECISIONS.md)). Each account's
`nextReset` is the earliest reset still ahead among its windows, the cooled window's included, kept with its
eligibility and exported as `nextReset`. `Ledger.itemWait(accounts:)` says what a ready item waits for, among the
accounts that could take it: `eligible on <accounts>` when any may take it now; otherwise
`held until <time> for <account>`, the earliest moment one of them would be let take it; otherwise
`held: no known reset`. An account is let take it once every refusal has cleared: a cooldown at its end, a window over
its reserve at that window's reset, and pacing when the week's share gone reaches the share used. A reset of a window
that refuses nothing releases nothing, and a pause, an unconfigured or due canary, an unreadable store or a blocking
window with no reset ahead is no reset's to clear. Choosing among eligible accounts is S-37's. With `rules` set, a
scenario's `eligibilityLog` gives each account's `nextResets` and the `itemWait` after every step too:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/reset-wait.json --export <tmp>/out.json
```

reads Claude Code's 90% five-hour window resetting at 15:00 and its 20% weekly window resetting at 14:00
(`claude-status-reset-wait.json`), then runs the fake Codex into its limit, cooling it until 15:45. The item is held
until 15:00 for Claude Code; the weekly reset at 14:00 releases nothing, and at 15:00 the item is `eligible on
claude-code`.

### Capacity profiles

S-29, `Ledger/CapacityProfile.swift`, [D-40](../DECISIONS.md). Each account's profile says, per window, how many
tokens Croisquessein's sessions spent in it, which items they completed by tier, and the capacity those tokens are
measured against. With no better figure the window reads `estimated`: its tokens over its capacity.

- **Tokens.** Every token (input, output, cache writes and cache reads) of the account's sessions in the `sessions`
  table (S-21) that ended in the window. Usage outside Croisquessein is not counted.
- **The window.** It starts at the window's last reset that has passed, or its length before the next known reset,
  and never more than its length ago. Known resets are the reported figure's, the cooldown's and the learned
  capacity's. An estimate counted from a known reset states the reset one length after it; with none known the
  window rolls and the estimate states no reset.
- **Items.** Items with a session that completed in the window are counted once each, by tier (`tier 1`,
  `untiered`), from the tiers `Ledger.setItemTiers(_:)` was last given.
- **Capacity.** The newest learned value, else the guess Accounts → Rules shows for the window (stored in each
  account's rule as `fiveHourCapacityGuess` and `weeklyCapacityGuess`), else none, and no estimate. A limit error
  fixes it at the tokens spent in the window up to the error. A new reported figure above 0% with tokens spent in its
  window calibrates it to those tokens over that share, so a reported 50% after 600,000 tokens gives 1,200,000. A
  limit or report with no token spent teaches nothing. Every learned value is kept in the `capacities` table with
  its basis (`limit error` or `reported figure`), evidence in words, time and the window's reset.
- **Precedence.** Inferred beats reported beats estimated: a cooled window reads its cooldown, and a window with a
  reported figure whose reset is still ahead reads the report. A reported figure whose reset has passed gives way to
  the estimate. Estimates are judged at every read, limit error and question, are not stored, and count toward the
  reserve and pacing like any figure.

`AccountUsage.estimate` holds the estimated windows and `AccountUsage.capacity` each window's profile, exported as
`estimate` and `capacity` (a window with nothing to show is left out). A `run` step can name its own `stream`, and a
scenario with `capture` and `usage` keeps its captured sessions in the ledger's store, so the export's `capacityLog`
shows each account's windows and profiles after every `readUsage` and `run` step:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/capacity-estimate.json --export <tmp>/out.json
```

starts Claude Code at 0% estimated over its 5,000-token guess. After one fixture session of 1,523 tokens it reads
30.46% estimated; the limit stream then cools the five-hour window and fixes its capacity at those 1,523 tokens, with
the limit error as evidence. After the 15:45 reset it reads 0%, and one more session fills the learned capacity:
100% estimated, above the 85% reserve.

## Clean stop

`CleanStop` (`Sources/CroisquesseinKit/Adapters/CleanStop.swift`) is every adapter's `stop()`
([SPEC.md → Safety](../SPEC.md#safety)). It never kills by name: every signal goes through the session's
`RunningProcess`, which `SystemProcessRunner` sends to the negative id of the session's own process group, and
never after that process has been reaped.

1. **Interrupt.** `SIGINT` to the session's group, which is how both CLIs are asked to end a headless turn.
2. **Grace period.** Wait on the clock for the session to exit: Configuration → Execution → Runs → Grace period (Settings until S-155), stored with the
   command below as JSON under `stop.settings` in the `settings` table. SPEC.md names no default; Croisquessein's is
   10 seconds.
3. **Verification stop.** Run the session's verification-stop command once, whether or not the CLI has exited, so its
   build lease and simulator are released. A failure is logged with its reason and the stop carries on.
4. **Kill.** If the session is still running, `SIGKILL` to its group, then wait up to one more grace period for it
   to end. The runner never signals a group again once its leader has been reaped, so a process left in the group
   can keep the session's output open; the stop then ends with the step `output still open` and no exit.

The report lists each step with the clock's time, the grace period, whether the group was killed, the verification
stop's result and the exit. Classified with `stopRequested: true`, a stopped session is *killed* unless it had already
completed.

| | |
| --- | --- |
| **Command** | Configuration → Execution → Runs → Verification stop command, a template such as `verify-app.sh --stop --repo {worktree}`. `{worktree}` becomes the session's worktree path in single quotes. Empty means none: the step reads `not set` |
| **How it runs** | `/bin/sh -c <command>` in the home folder |
| **Environment** | `PATH` = `~/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin`; `HOME`. Nothing else |
| **Time limit** | 60 seconds on the injected clock, then the command's process group is killed and the step reads failed |
| **Output** | `stopped` (exit 0), or `failed` with the exit status and the first line of standard error, the signal, or why it could not start |

**Doubles.** `Tests/Fixtures/bin/verify-stop` records its arguments to `$HOME/verify-stop.log`, and `--fail` makes it
fail ([Tests/Fixtures/bin/README.md](../Tests/Fixtures/bin/README.md#verification-stop)). The fake CLIs' `#hang`
directive keeps a session running, and `stubborn.jsonl` ignores `SIGINT` before it hangs. A scenario's `start` step
launches a session and waits for its first message; a `stop` step stops it with the scenario's `gracePeriod` and
`verificationStop`, advancing the clock through the grace period, and `"sibling": true` starts a process outside the
session's group first:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/stop-stubborn.json --export <tmp>/out.json
```

prints `stop S-920: interrupt, grace period passed, verification stop (stopped), kill; killed; sibling still running`.

## Lease status

The lease status adapter (`Sources/CroisquesseinKit/Adapters/LeaseStatusAdapter.swift`) reads whether a session's
worktree holds or waits on a build lease or UI gate, read only: it never takes, renews or releases one. Runaway
detection (`Sources/CroisquesseinKit/Safety/`, [SPEC.md → Safety](../SPEC.md#safety)) asks it at every no-progress
check, because a lease wait can rightly last hours. The reference setup's `build-lease-status.sh` sits behind a small
wrapper on the maintainer's machine that prints the JSON below; that wrapper is not this repository's code.

| | |
| --- | --- |
| **Command** | The runaway settings' lease status command, a template such as `lease-status --repo {worktree}`, set in Configuration → Execution → Runaway detection (S-81; Settings until S-155) and stored with the quiet period, the repeat limit and the burn multiple as JSON under `runaway.settings` in the `settings` table. The background service refuses a quiet period under 1 minute, a repeat limit under 1 or a burn multiple of 1 or less, naming the reason, and keeps each account's limits as their cards set them. `{worktree}` becomes the session's worktree path in single quotes. Empty means not set: there is no lease to wait on, and the check reads `not set` |
| **How it runs** | As the work-source commands do: `/bin/sh -c <command>` in the home folder, `PATH` and `HOME` only, killed after 60 seconds |
| **When** | At every no-progress check, once a minute on the injected clock, while the session runs |
| **Output** | `none`, `waited on` or `held`, with the leases read; or `failed: <reason>` |

**Output.** One JSON object on standard output:

```json
{
  "format": 1,
  "leases": [
    { "kind": "build", "state": "holding", "label": "S-931", "since": "2026-12-10T12:05:00Z" },
    { "kind": "ui-gate", "state": "waiting", "label": "S-931" }
  ]
}
```

| Field | Required | Meaning |
| --- | --- | --- |
| `format` | yes | `1`. A newer format is refused whole |
| `leases` | yes | Every lease the worktree holds or waits on; empty when it is idle |
| `kind` | yes | What the lease guards, such as `build` or `ui-gate`. Every kind counts alike |
| `state` | yes | `holding` or `waiting` |
| `label`, `since` | no | The label the worker gave the lease, and when it was taken or the wait began, ISO 8601 |

- **Held beats waited on, which beats none.** A reading's use is the strongest of its leases. The session record
  keeps the strongest use any check saw, with that reading's leases and time, or `not read` when no check read one.
- **A misread lease never stops a session.** A non-zero exit, a signal, the time limit, output that is not this JSON
  or any lease it cannot read makes the reading `failed`, and no-progress does not fire on that check.

**Runaway detection.** `RunawayMonitor` reads a session's events through the repetition rule (the same tool call,
name and arguments, more than the repeat limit times in a row, default 5) and, once a
minute, checks no progress: the worktree's snapshot tree unchanged for the quiet period (default 15 minutes) while
the session's tokens rise, with no lease held or waited on. A check that finds a lease in use, or changed content,
starts the quiet period again. When a rule fires, the session is stopped cleanly (above), captured on exit with the
rule and lease use, snapshotted, logged and parked in the store's `parked` table; the order skips a parked item with
`parked: <rule>` until a human acts ([D-46](../DECISIONS.md)).

S-24 adds four rules to the same checks, each stopping through the same park path ([D-51](../DECISIONS.md)):

- **Burn rate.** The session's tokens a minute after its start-up minute, above three times its account's normal
  rate (the runaway settings' `burnMultiple`). A Claude Code session reads about half a million cached tokens as it
  starts, so the first check at or after a minute only marks the session's token total and judges nothing; each
  later check, once a minute has passed since that mark, takes the tokens spent since the mark over the minutes since
  it ([B-23](issues/B-23.md)). With one-minute checks a session spending fast from its start is stopped at two
  minutes. Normal is the median working rate of the account's last 20 completed sessions that ran a minute or more,
  spent tokens and have one ([B-25](issues/B-25.md), [D-64](decisions/D-64.md)). A session record keeps its token
  total at each check (`tokenChecks`); its working rate is the tokens spent between checks over only the intervals
  that begin at or after its start-up mark and in which it spent tokens, so minutes spent waiting on a build do not
  dilute it. A record from before checks were kept has no working rate. With fewer than 5 such sessions the rule
  reads `learning: n of 5 completed sessions with working minutes` and never fires.
- **Child agents.** The agent CLIs below the session's process group, against the account's `maxChildAgents`. A
  descendant is any process in the group, or any process whose parent is one; it is an agent when its first or second
  argument's last path component is `claude` or `codex`. They are read with `/bin/ps -axww -o pid=,ppid=,pgid=,args=`
  (`PATH` and `LC_ALL` only), read only, and only while a maximum is set; a listing that fails skips that check.
- **Maximum length and maximum turns.** The account's `maxMinutes` of wall clock, less every check interval whose
  reading showed a lease waited on, and its `maxTurns`, a turn being one tool call.

Each limit lives in the runaway settings' `accounts`, by provider, and starts unset: an unset limit never fires and
reads `not set`. A scenario's `runaway` takes `burnMultiple`, the scenario account's `limits` and a `history` of
completed sessions (`tokens`, `minutes`), and the export's `runaways` lists every rule's reading as `rules`:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/runaway-burn.json --export <tmp>/out.json
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/runaway-spawn.json --export <tmp>/out.json
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/ceiling.json --export <tmp>/out.json
```

The `runaway-burn` export shows the start-up minute exempt: 3100 tokens in the first minute against a normal 1000,
and nothing after, stops nothing (B-23); a stop after the start-up is covered by `CeilingRulesTests`. The others show
`child agents` at the first check (three `claude` children against a maximum of 2), and `maximum length` at the
eleventh (11 minutes against 10). The fake CLIs' `#spawn N` directive starts the children.

**Doubles.** `Tests/Fixtures/bin/lease-status` prints the fixture file named by its first argument, with the `#exit N`
and `#stderr TEXT` directives, and appends its arguments to `$HOME/lease-status.log`
([Tests/Fixtures/bin/README.md](../Tests/Fixtures/bin/README.md#lease-status-command)). The fixtures in
`Tests/Fixtures/leases/` are `idle.json`, `waiting.json` (a build lease waited on) and `holding.json` (a build lease
held and a UI gate waited on). A scenario's `supervise` step runs its session under runaway detection, with its
`runaway.lease` fixture behind the fake command:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/runaway-repeat.json --export <tmp>/out.json
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/lease-wait.json --export <tmp>/out.json
```

The first export's `runaways` shows the session stopped at its sixth identical call, `repetition` named, exit
`killed` and `S-930` parked and skipped; the second shows twenty checks reading `waited on`, nothing fired and the
session still running at 20 minutes.

## Environment

`EnvironmentPolicy` (`Sources/CroisquesseinKit/Adapters/EnvironmentPolicy.swift`) is what a session's CLI may see
([SPEC.md → Safety](../SPEC.md#safety)). Each adapter launches through its own policy: the child's environment holds
only the allowlisted names its caller's environment sets, and each listed path is opened with the CLI's directory
permission option. The working directory is always the session's worktree. Each CLI keeps its normal config folder,
so `HOME` passes through and the CLI signs in, and finds its hooks and skills, there.

| | |
| --- | --- |
| **Variables, both CLIs** | `HOME`, `LANG`, `LC_ALL`, `LC_CTYPE`, `LOGNAME`, `PATH`, `SHELL`, `SSH_AUTH_SOCK`, `TMPDIR`, `USER`, when set. `SSH_AUTH_SOCK` is the SSH agent's socket, so a session can push over SSH unasked ([D-30](decisions/D-30.md)) |
| **Variables, per CLI** | Claude Code: `CLAUDE_CONFIG_DIR`. Codex: `CODEX_HOME`. Each is set only when the user moved the CLI's config folder |
| **Never passed** | `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_AWS_API_KEY`, `CLAUDE_CODE_OAUTH_TOKEN`, `CLAUDE_CODE_OAUTH_REFRESH_TOKEN`, `OPENAI_API_KEY`, `CODEX_API_KEY`, even when added in Settings: Croisquessein never reads, copies or stores a provider token |
| **Paths** | None by default. Each listed path becomes `--add-dir <path>`, which both CLIs take: Claude Code to read and edit files there, Codex as a workspace root beside the working directory |
| **Settings** | Configuration → Execution → Environment (Settings until S-155), per CLI: variable names separated by spaces, commas or new lines, and paths one per line, with `~` for the home folder. A name that is not a valid variable name, or a path that is not absolute, is ignored. Stored as JSON under `environment.settings` in the `settings` table |

Shared scripts, run and evidence folders, lease state, simulator tools and the git credentials a session pushes with
are listed in Settings, not opened wholesale. A session pushes over SSH through the user's SSH agent, whose socket
passes by default; one that uses `gh` with a token in the environment needs `GH_TOKEN` added.

**Doubles.** The fake CLIs' `#env NAME…` prints named variables and `#env-names` prints every name in the child's
environment, without values ([Tests/Fixtures/bin/README.md](../Tests/Fixtures/bin/README.md#replaying-a-stream)). A
scenario's `inherited` stands for Croisquessein's own environment and its `environment` for Configuration → Execution → Environment;
the fixture variable `CROISQUESSEIN_FIXTURE` is allowed on top:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/env-print.json --export <tmp>/out.json
```

The export's session shows `env-names: CROISQUESSEIN_ADDED CROISQUESSEIN_FIXTURE HOME LANG PATH`, the unlisted
variable and the provider token unset, the worktree as its working directory, and both paths as `--add-dir` arguments.

## Worktrees

`WorktreeManager` (`Sources/CroisquesseinKit/Worktrees/WorktreeManager.swift`) gives each item its own git worktree
and branch ([SPEC.md → Execution](../SPEC.md#execution-checkpoints-and-hand-off)), running git through `Git`
(`Sources/CroisquesseinKit/Git/Git.swift`) and the process runner.

| | |
| --- | --- |
| **Commands** | In the repository's main checkout: `git fetch --quiet origin`, `git rev-parse --verify --quiet <base>^{commit}`, `git worktree add --quiet -b croisquessein/<item> <root>/<repo>-<item> <commit>` (or, when the branch was kept from an earlier worktree, `git worktree add --quiet <folder> croisquessein/<item>`) and `git worktree remove <folder>`. In the worktree: `git status --porcelain=v1 --untracked-files=all` |
| **Root** | Configuration → Project sources → Worktree folder, stored as JSON under `worktrees.settings` in the `settings` table. Empty means `Worktrees` in Croisquessein's Application Support folder; `~/` is the user's home |
| **Timing** | Configuration → Project sources → Snapshot interval (minutes, default 3) and Abandoned after (days, default 7), stored in the same JSON as `snapshotMinutes` and `abandonDays`. Settings stored before S-20 read both as their defaults |
| **Environment** | `PATH` = `/usr/bin:/bin:/usr/sbin:/sbin` and the user's `HOME`, so fetching finds their git config and credential helper. Nothing else |
| **Store** | The `worktrees` table: repository, item, path, branch, base ref, base commit, created and removed times. A removed worktree's row stays, with its removal time |

- **Base.** `origin/master`, fetched first so the branch starts at the remote's current tip, or a `built`
  dependency's branch (`WorktreeBase.branch("croisquessein/S-15")`) at its tip.
- **Reuse.** Asking again for an item whose recorded worktree still exists returns it unchanged, whatever the
  remote has done since. A worktree survives account changes.
- **Removal.** Only when the caller says the item is confirmed landed (S-41 confirms it on the remote) and the
  worktree is clean, untracked files included. A dirty one stays, and the answer names its changed files. The branch
  is always kept.
- **Abandoned.** `removeIfAbandoned` takes the end of the item's last session (none: the worktree's creation). Once
  the abandon time has passed, the worktree gets a final snapshot and is removed with `git worktree remove --force`,
  dirty or not; its branch and snapshot ref stay. Before then the answer is `notAbandoned`.
- **Item ids** name a branch and a folder, so only letters, digits, `.`, `_` and `-` are accepted.
- **Doubles.** `TempRepo` (`Sources/CroisquesseinTestSupport/`) makes a bare origin with one commit on `master` and
  a clone, with git given a home of its own so the user's git config never reaches a test. A scenario's `worktree`
  and `landed` steps run against the same kind of scratch repository:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/worktree-basic.json --export <tmp>/out.json
```

prints the worktree's path, branch and base commit, then, after the landed step, `removed, worktree gone, branch
croisquessein/S-900 kept`.

### Snapshots

`Snapshotter` (`Sources/CroisquesseinKit/Worktrees/Snapshotter.swift`) checkpoints an item's worktree without the
agent knowing ([SPEC.md → Execution](../SPEC.md#execution-checkpoints-and-hand-off), [D-26](../DECISIONS.md)).

| | |
| --- | --- |
| **Ref** | `refs/croisquessein/snapshots/<item>`, in the main repository, so it outlives the worktree. Not `refs/croisquessein/<item>`, which would make the branch's short name `croisquessein/<item>` ambiguous |
| **Commands** | In the worktree: `git rev-parse --path-format=absolute --git-path index`, then, with `GIT_INDEX_FILE` set to a temporary copy of that index, `git add --all` and `git write-tree`; `git commit-tree --no-gpg-sign <tree> -m "Snapshot of <item> (<reason>)" -p <parent>` and `git update-ref -m <message> <ref> <commit> <previous>` |
| **Commit** | Author and committer `Croisquessein <snapshots@croisquessein.invalid>`, dated by the clock, so no git identity or signing setup of the user's is needed. Parent: the previous snapshot, or the worktree's `HEAD` for the first |
| **When** | Every snapshot interval while the item runs (`watch`), and when its CLI exits (`snapshotting(_:worktree:every:)` wraps the session and snapshots before passing its `.exit` on, so a clean stop is covered), and before an abandoned worktree is removed |

- **Untouched.** Only the temporary index is written to: the branch, the real index (staged changes included) and
  the agent's commits stay as they were.
- **Content.** Everything git does not ignore, untracked files included. A worktree whose tree matches the last
  snapshot (before the first, its `HEAD`) adds nothing.
- **Never pushed.** Croisquessein pushes nothing, and a branch push, `--all` or `--tags`, sends no
  `refs/croisquessein/` ref.
- **Moved safely.** `update-ref` names the previous snapshot as the expected old value, so two snapshots racing
  cannot drop one.
- **Scenario.** An `edit` step writes a file in an item's worktree; from then on an `advance` that reaches the interval
  takes a snapshot, and an `exit` step stands for the CLI exiting:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/snapshot-edits.json --export <tmp>/out.json
```

prints each attempt (`advance 120s: interval S-900, snapshot <commit> (3 files)`, `advance 180s: interval S-900,
unchanged`, `exit S-900: exit S-900, snapshot <commit> (4 files)`), then `git log` of
`refs/croisquessein/snapshots/S-900`, the two snapshots above the base commit.

### Capture on exit

`ExitCapture` (`Sources/CroisquesseinKit/Sessions/ExitCapture.swift`) records everything a session leaves once its CLI
has exited, crashed or not ([SPEC.md → Execution](../SPEC.md#execution-checkpoints-and-hand-off),
[D-37](../DECISIONS.md)). Nothing in it is written by a model.

| Field | Where it comes from |
| --- | --- |
| **Exit class** | The adapter's `classifyExit` |
| **Receipt** | The session's last `message` event, verbatim. Its outcome is read as [Outcomes](#outcomes) says |
| **Traps** | The receipt's first Markdown heading containing "Traps" (any case) and everything under it, up to the next heading of the same or a higher level, verbatim; empty without one |
| **Diffstat** | `git diff --stat --no-color <base> <tip>` in the worktree, after an exit snapshot: `<tip>` is the snapshot ref, or `HEAD` when nothing differs from it, so untracked files count and the branch is untouched. Empty outside a git worktree |
| **Tail** | The last lines the CLI printed, exactly as printed (`AgentSession.transcript`, at most 2000), cut to Configuration → Execution → Session records' tail length |
| **Last output** | The `tool result` output of the last tool call whose arguments' `command` contains one of Configuration → Execution → Session records' test command patterns: Claude Code's `tool_result` content, Codex's `aggregated_output` |
| **Tokens, duration, account** | Every `tokens` event summed by kind; the clock from start to capture; the adapter's provider |
| **Tool calls** | How many `tool call` events the session gave (S-60). Lease seconds held and waited are fields of the record that nothing fills yet ([D-58](decisions/D-58.md)) |
| **Config commit** | The account's last render row (S-14), else the latest render's |

The record goes to the store's `sessions` table (`M006Sessions`, the whole record as JSON beside the columns metrics
query) and, with the same values, to the run folder (`Sources/CroisquesseinKit/Runs/RunFolder.swift`):
`<runs folder>/run-<start>/<item>/<session start>-<account>/` holds `session.json`, `receipt.md`, `diffstat.txt`,
`tail.jsonl` and `last-output.txt`, so a crashed run can be resumed by hand. Configuration → Execution → Session records sets the runs folder
(default `Runs` in Croisquessein's Application Support folder), the tail length (200 lines) and the test command
patterns, one per line (`test/run.sh`, `verify-app.sh`, `build-lease.sh`).

A scenario with `capture` captures each `run` step's session, running it in its item's worktree when a `worktree` step
made one; `configCommit` stands for the account's last render. The dev tool writes the run folder to `runs/` beside the
export:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/claude-receipt.json --export <tmp>/out.json
```

prints `capture S-900: completed, 4 tail lines, last output of ./test/run.sh, 2048 tokens, run folder
runs/run-20261210T120000Z/S-900/20261210T120030Z-claude-code`, and the export's `captures` holds the stored record and
each file's contents.

### Hand-off

`Resume` (`Sources/CroisquesseinKit/Handoff/Resume.swift`) moves a stopped item to another account in the same
worktree ([SPEC.md → Execution](../SPEC.md#execution-checkpoints-and-hand-off), [D-39](../DECISIONS.md)). When and to
which account is the [resume policy](#resume-policy)'s.

| | |
| --- | --- |
| **Restore** | When the item has a snapshot, `git read-tree <snapshot>` into a temporary index and `git checkout-index --all --force` from it, then every file git does not ignore that the snapshot lacks is removed, with folders left empty. `HEAD`, the branch, the real index and the agent's commits are not written. With no snapshot the worktree stays as its branch has it |
| **Bundle** | `HandoffBundle` (`Handoff/HandoffBundle.swift`), from the previous session's record (S-21): the original brief; the continuation, naming the previous account and its exit reason (`limit reached`, `failed: <reason>`); `git diff --stat` and `--name-status` from the base to the snapshot (or `HEAD`); the tail; the last test output when it failed; the receipt's traps. Croisquessein writes every word |
| **Files** | `<run>/<item>/handoff-<n>/handoff.md`, what the CLI reads, and `handoff.json`, the same values |
| **Launch** | The next adapter's `launch` with `SessionRequest.handoff`: the prompt ends `Resume from the hand-off bundle at <path>.`, and both CLIs get `--add-dir <bundle folder>`, so the bundle can be read from outside the worktree and nothing else of the run is opened |
| **Count** | One `handoffs` row per hand-off (`M007Handoffs`); `Store.handoffCount(item:)` is the item's count, which the resume policy parks at |

A scenario's `handoff` step, after a captured `run` step, hands the item to its account with its stream:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/handoff-claude-to-codex.json --export <tmp>/out.json
```

prints `Claude Code S-900: limit reached`, then `handoff codex S-900: hand-off 1, Claude Code (limit reached) to Codex
from snapshot <commit>, bundle runs/run-20261210T120000Z/S-900/handoff-1/handoff.md`. The export's `handoffs` holds
the bundle, the worktree's files after the restore (`NOTES.md`, the snapshot's file, among them), the branch tip before
and after, and the prompt the fake Codex recorded with its working directory: the same worktree.

### Resume policy

`ResumePolicy` (`Sources/CroisquesseinKit/Handoff/ResumePolicy.swift`) decides when and on which account a stopped item
resumes ([SPEC.md → Execution](../SPEC.md#execution-checkpoints-and-hand-off), [D-45](../DECISIONS.md)); `Resume`
then hands it off. It reads the item's hand-off count from the store, the ranked queue's waits, and each account that
could take the item with its eligibility and usage (S-28, S-30).

| In this order | Decision |
| --- | --- |
| The item's hand-offs have reached the hand-off limit | **Park**, reason `hand-off limit: 3 of 3 hand-offs taken`. Stored as the item's state (an `outcomes` row, step `parked`, outcome `stopped: <exit class>`), so it is not offered again until a human acts. Its worktree, branch and snapshot ref stay |
| A queue row waits on it | **Resume** at once on its own account if that may take work, else the first eligible one; with none, **wait** for the first account `ResetSchedule` releases |
| Nothing waits on it, and its own account (the one it last ran on) is released by the wait limit | **Resume** there now, or **wait** for it until its release |
| Otherwise | **Wait** until the wait limit, counted from when the session stopped; then any eligible account, as for a blocking item |

Every resume, on its own account or another, is a hand-off from the item's snapshot and counts toward the limit.
Configuration → Execution → Resuming (Settings until S-155) sets the wait limit (minutes, default 300: one five-hour window) and the hand-off limit
(default 3), stored as JSON under `runs.resume`. Choosing the cheapest of several eligible accounts is S-37's; S-42's
run loop calls `decide` when a session stops.

A scenario's `resume` step, after a captured session, decides with the account states it names (`paused`,
`coolingUntil`) and the queue file's waits; a resume runs as a `handoff` step on the chosen account's stream:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/resume-limit.json --export <tmp>/out.json
```

prints three resumes alternating accounts, then `resume at 2026-12-10T12:04:30Z after 3 hand-offs: S-900: parked
(hand-off limit: 3 of 3 hand-offs taken); worktree kept, branch kept, snapshot <commit>`. `resume-blocking` resumes at
once on Codex, since `S-901` waits on the item; `resume-wait` waits for Claude Code's reset at 15:45 and resumes there.

## Work source

The work-source adapter runs a command the user sets that prints one repository's ranked backlog
([SPEC.md → Work source](../SPEC.md#work-source)). Croisquessein never parses tracker files itself. Code:
`Sources/CroisquesseinKit/WorkSource/`; the state views read is `QueueState` in the snapshot's `queue`.

| | |
| --- | --- |
| **Command** | Configuration → Project sources → Queue command, stored with the decisions command as JSON under `workSource.settings` in the `settings` table. Empty means not set, and nothing runs |
| **How it runs** | `/bin/sh -c <command>` in the home folder, so a wrapper can take arguments (`project-queue.sh <repo-key>` behind a wrapper in the reference setup) |
| **Environment** | `PATH` = `~/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin`; `HOME`. Nothing else, so no token in the app's environment reaches it |
| **Time limit** | 60 seconds on the injected clock, then the command's process group is killed |
| **When** | At every item boundary (`WorkSource.itemBoundary()`), and whenever the owner asks (`refresh()`) |

**Output.** One JSON object on standard output:

```json
{
  "format": 1,
  "currentVersion": "v1.0.0",
  "items": [
    {
      "id": "S-14",
      "title": "The watcher snapshots every few minutes",
      "repository": "owner/name",
      "class": 2,
      "version": "v1.0.0",
      "lane": "AGENTS",
      "tier": 1,
      "waitsOnItems": ["S-13"],
      "waitsOnDecisions": ["D-90"],
      "ownedPaths": ["Sources/Watcher/**"],
      "landing": "origin/master",
      "placement": "first",
      "brief": "SLICES.md#s-14",
      "skill": "do-slice"
    }
  ]
}
```

| Field | Required | Meaning |
| --- | --- | --- |
| `format` | yes | `1`. A newer format is refused whole |
| `currentVersion` | no | The slice version being built, for example `v1.0.0`. Absent, `null` or blank: none, and no slice is eligible |
| `id` | yes | The item's id, not empty, unique in the list |
| `displayID` | no | The project's own number for the row (`B-26`), shown in place of `id`. Two projects may share one; `id` stays the unique queue key for dispatch, dependencies and history. Absent, blank or not text: the row shows `id` |
| `title`, `repository`, `version`, `lane` | yes | Text, shown as given |
| `class` | yes | The rank from [Order](../SPEC.md#order): 0 decision owed, 1 defect at P1 or P2, 2 slice, 3 roadmap feature, 4 standards violation, 5 chore or P3 defect, 6 coverage gap, 7 refactor candidate |
| `tier` | no | 1, 2 or 3. Absent or `null` reads *untiered*, treated as tier 2 |
| `workerTier` | no | Suggested worker cost, `fast` or `default`, independent of numeric `tier` |
| `tierSource` | no | `explicit` or `classDefault` (also accepts `class-default`). Other values read as `unknown` with a warning |
| `complexityHint` | no | `low` or `standard` |
| `sourceRevision` | no | Full source commit ID (40 or 64 hexadecimal digits) |
| `size` | no | `small`, `medium` or `large`. Absent or `null` uses tier history |
| `waitsOnItems`, `waitsOnDecisions` | no | Ids this item still waits on; absent means none. The command lists only open waits: every id listed keeps the row from being eligible |
| `ownedPaths` | no | Paths the item may change; absent means none |
| `landing` | yes | Where and how it lands, compared as text (`origin/master`, `merge-queue`) |
| `placement` | no | `first` (a broken master, a change to the gate or landing tools) or `lastAlone` (timing work) |
| `brief`, `skill` | one of them | The brief the worker opens, and the skill it runs. `brief` is a locator: Croisquessein shows it as the source and never reads it as prose |
| `acceptance` | no | What the project's policy lets the person at the Mac do with the item's built result (S-146): a list of `accept` (the item goes back to the queue so the next worker lands its branch) and `return` (back to the queue for another attempt, with a reason). Absent, `null` or empty: neither, and the result stays with the repository owner. Not a list of words: neither, with `acceptanceWarning` `malformedAcceptance`. An unknown word is left out with `unknownDisposition`. Never refuses the row |
| `detail` | no | The item's full brief at `sourceRevision` (S-133): `revision` (required, equal to the row's `sourceRevision`), `brief` (prose), `doneWhen` (a list of criteria) and `source` (a URL or repository path). Absent or `null` supplies nothing |

- **Routing advice.** In these four fields, omitted, null and `-` mean absent. A missing
  worker tier gives no suggestion. Malformed advice or a conflict (`fast` with `standard`,
  `default` with `low`) keeps the row and its valid inputs. The snapshot lists warning codes
  on that item in `routingWarnings` and `suggestedWorkerTier` falls back to `default`.
  Replay retains these warnings. A suggestion alone never authorizes a fast launch.
  Each fresh read replaces all advice, including for returning IDs. See
  [routing.json](../Tests/Fixtures/queues/routing.json).
- **Full item detail** (S-133). Projects' inspector shows `detail.brief`, `detail.doneWhen`,
  `ownedPaths` and `detail.source` (else the `brief` locator) beside the uncut title, status and
  routing advice. The detail is bound to its revision: one whose `revision` differs from the row's
  `sourceRevision`, or a row with no valid `sourceRevision`, is dropped as `mismatchedDetail`. One
  that is not an object, has a field of the wrong type, a blank criterion or no full `revision`
  is dropped as `malformedDetail`. Either way the row is kept, the snapshot names the reason in
  `detailWarning`, and no text stands in for it. Blank `brief` and `source` read as absent; a
  detail with neither prose nor criteria is an empty source, shown as such, never as stale. After
  a failed read the last good detail stays, with the read's age, and Work this item is off.
  Producers that send no `detail` keep working unchanged. See
  [workspace-133.json](../Tests/Fixtures/state/workspace-133.json).
- **Declared lanes** (S-135). The queue may include a top-level `lanes` array. Each entry names a
  `repository` and a `lane` (text, not blank) and may name an `owner` (text; blank or `null` names no
  one): `{"repository": "owner/name", "lane": "AGENTS", "owner": "Ana"}`. Projects → Lanes groups the
  queue's own rows by repository and lane: declared lanes first in this order, even with no work in
  them, then lanes only rows name, then rows whose `lane` is blank or `-` as **No lane**. Each lane
  shows its owner, totals, ready and waiting counts and first eligible row in source order; work kind
  is a filter across every lane, never a separate group. An entry that is not an object, misses or
  blanks a required field, has an `owner` that is not text or repeats an earlier repository and lane
  is listed in `refusedLanes` with its position and reason, and the rest are kept. A `lanes` that is
  not a list declares nothing and is refused whole; no lane entry ever costs a row. Without `lanes`
  (or with `null`) every lane comes from the rows, and the tab says the coverage is incomplete: which
  repositories declare no lanes, how many lanes and items are undeclared or unassigned, and how many
  entries were refused. A failed read keeps the last good lanes with the rows; a new command drops
  them. See [workspace-135.json](../Tests/Fixtures/state/workspace-135.json).
- **Release records** (S-136). The queue may include a top-level `releases` array: the history the
  open queue cannot hold. Each entry names a `repository` and a `version` (text, not blank) and may
  give a `state` (`current`, `upcoming` or `parked`), a `history` claim (`complete`; anything else,
  or none, reads as `partial`), its `slices` and its `features`. A slice is
  `{"id": "alpha/S-135", "displayID": "S-135", "title": "…", "state": "landed"}`, its `id` the stable
  queue key its row carries while open and its `state` one of `landed`, `open` or `parked`. A feature
  is `{"id": "F-39", "title": "…", "slices": ["alpha/S-132", "alpha/S-135"]}`, naming slices of the
  same release by `id`. Projects → Roadmap groups each repository's releases as current, upcoming
  and parked, in the source's order, then rows with a blank or `-` version as **No version**. A
  release's progress counts its recorded slices as landed, parked and open, each slice once however
  many features name it; a feature's own row is open work, never a slice. The open queue's rows,
  ready and waiting counts and first eligible row in source order are shown apart, so a release with
  nothing ready still shows what landed and what is parked. Without a `state`, the queue's
  `currentVersion` is current and any other version upcoming. A slice or feature entry that cannot
  be used, a repeated slice and a feature naming a slice the release does not list are dropped and
  make that release's history partial; the rest of it is kept. A release entry that is not an object,
  misses or blanks a required field, gives an unknown `state` or a `slices` or `features` that is not
  a list, or repeats an earlier repository and version, is listed in `refusedReleases` with its
  position and reason. A `releases` that is not a list records nothing and is refused whole; no
  release entry ever costs a row. A version rows name with no record shows its open rows with
  **History unavailable**, and the tab says which repositories send no release records, how many
  versions have none and how many entries were refused. A failed read keeps the last good records
  and marks every count as from that read, with no next candidate; a new command drops them. See
  [workspace-136.json](../Tests/Fixtures/state/workspace-136.json).
- **Rank order.** Croisquessein sorts the items stably: `first` rows, then by class, then `lastAlone` rows. A
  command that already ranks its rows, dependencies included, keeps its order within each class.
- **Project-local numbers** (S-131). Format 1 still requires unique `id`s, so a wrapper merging
  several repositories gives each row a key of its own (`alpha/B-26`) and may pass the project's
  number as `displayID`. Croisquessein shows that number beside the project, and keys selection,
  pins, saved places, dispatch, waits and history by `repository` and `id` alone. A repeated `id`
  is refused whatever its `displayID`. See [workspace-131.json](../Tests/Fixtures/state/workspace-131.json).
- **Unknown fields are ignored**, at the top and in each row, so a command can print more than this.
- **The repository** is named as `owner/name`, and is matched as text against Configuration → Project sources → Checkouts
  (S-80, `Sources/CroisquesseinKit/WorkSource/CheckoutSettings.swift`), stored as JSON under `workSource.checkouts`:
  one row of repository and folder each, the folder typed by the user and a `~/` folder resolved against the home.
  Nothing finds a checkout by its `origin` ([D-42](../DECISIONS.md)). A folder is stored only when it is the top of a
  main git checkout: a missing folder, a file, a folder that is no checkout or inside one, and a linked worktree (its
  main checkout named) are refused with the reason. An `origin` whose last two path parts, any `.git` removed, name
  another repository is stored with a warning giving both, since a mirror or a fork can be right. Settings lists
  every repository the live queue names with no folder, so the gap shows before a drop is refused. Git only reads
  the checkout; worktrees go under Configuration → Project sources → Worktree folder.
- **A bad row is refused, the rest kept.** A row missing a required field, with a class outside 0 to 7, a tier
  outside 1 to 3, neither a brief nor a skill, or the id of an earlier row is listed in `refusedItems` with its
  position and the reason (`row 2: 'id' is missing`).
- **A failing command never leaves a silent stale queue.** A non-zero exit (with its standard error), a signal, the
  time limit or output that is not a queue records the failure and when it happened; the last good queue is kept,
  marked stale, with the time it was read, so its age shows. A command that has never succeeded reads *failed*.
  `WorkSource.update(_:)` drops a command's answer when the command itself changes.
- **The order** (S-40, `Sources/CroisquesseinKit/Loop/Order.swift`, [D-17](../DECISIONS.md)). After each good read
  `QueueState.order` holds the next item, every eligible id in order, and each skipped row with its reasons: a
  decision owed (it goes to the gate, never to a worker), a listed wait on an item or a decision, a slice of a version
  other than `currentVersion`, or a slice with no `currentVersion` named. A `lastAlone` row that comes next is marked
  `runsAlone`. When the queue holds no slice of `currentVersion`, `newCutOwed` names that version: Croisquessein never
  starts the next version itself, though other eligible work still comes next. `WorkSource.dispatch(_:reason:)` checks
  a dispatch against the order and logs one that departs from it in `QueueState.departures` with its reason
  (`chosen by hand` by default) and the skip reasons it overrides; a decision owed is refused.
- **Maintainer actions.** The queue may include a top-level `maintainerRows` array. Each entry has
  `id`, `title`, `repository`, and an optional `nextAction` string. These appear in the attended
  run's up-front gate. If the same repository and id also appear in `items`, the order keeps that
  row out of automatic dispatch until it is removed from `maintainerRows`.
- **Rulings at the boundary.** A run rereads both commands between items. The decisions command
  supplies the gate and digest's owed list. The queue command must drop a wait once it observes the
  ruling on `origin/master`; a decision disappearing from the owed list does not override a wait
  still declared by the queue ([D-17](../DECISIONS.md)).
- **Who calls it.** The loop calls `itemBoundary()` after every item. Until the run service and the loop exist
  (S-10, S-42) nothing in the app runs the commands; Settings only stores them.

## Owed decisions

The decisions adapter runs the decisions command, which lists every `D-NN` awaiting a ruling. It runs exactly as
the queue command does (Configuration → Project sources → Decisions command; same shell, environment, time limit, and
re-read at every item boundary), and its state is kept beside the queue's with its own freshness.

```json
{
  "format": 1,
  "decisions": [
    { "id": "D-90", "title": "Which watcher interval is the default?", "repository": "owner/name", "citedBy": ["S-14"] }
  ]
}
```

`id`, `title` and `repository` are required; `citedBy`, the items that cite the decision, may be absent (none).
Decisions keep the command's order. Unknown fields, refused rows and failures behave as for the queue, except that
decision numbers belong to their project: a row is refused as a repeat only when its `repository` and `id` both
repeat an earlier row's (B-29), so `example/alpha`'s `D-04` and `example/beta`'s `D-04` are both owed.

**The question** (S-143). A row may also describe what it asks. Every field is optional and backwards compatible; a
row with none of them is a legacy question, answered in free text as before. Croisquessein shows the same record in
Inbox and Decisions, and never parses trackers to fill it in.

```json
{
  "id": "D-70", "title": "Choose how long receipts are kept", "repository": "owner/name", "citedBy": ["S-141"],
  "context": "The store grows by about 40 MB a week.",
  "options": [
    { "id": "keep-90", "title": "Keep 90 days", "detail": "About 520 MB on disk." },
    { "id": "keep-30", "title": "Keep 30 days" }
  ],
  "recommended": "keep-30",
  "rationale": "Every milestone review read receipts under three weeks old."
}
```

| Field | Meaning | Absent, `null` or unusable |
| --- | --- | --- |
| `context` | Text the person needs before ruling | Absent, `null` or blank: none. Not text: none, with `malformedText` |
| `options` | The answers offered, each `id` (unique, not blank), `title` (not blank) and optional `detail`, kept in the source's order | Absent, `null` or `[]`: a free-text question. Not a list, a blank id or title, a duplicate id or a field of the wrong type: the whole list is dropped with `malformedOptions`, never part of it |
| `recommended` | The `id` of one listed option | Absent or `null`: nothing recommended, and it stays unset. Naming no listed option, or not text: nothing recommended, with `unknownRecommendation` |
| `rationale` | Why that option is recommended | Shown only with a recommendation; otherwise dropped |

The other options are the alternatives, in the source's order. A dropped part leaves the decision and the rest of
its question in place; the snapshot names why in `questionWarning`, the question shows that line, and nothing
stands in for the missing part. A decision listed more than once is one question: its first listing's question, with
every item any listing cites (S-142). Choosing an option sends its `title` as the ruling through the decision tool
(S-144), the same way as a written answer. See [workspace-143.json](../Tests/Fixtures/state/workspace-143.json).

**Doubles.** `Tests/Fixtures/bin/queue` and `Tests/Fixtures/bin/decisions` print the fixture file named by their
first argument from [`Tests/Fixtures/queues/`](../Tests/Fixtures/bin/README.md#work-source-commands): `mixed.json`
(every case at once), `empty.json`, `broken.json` (half a queue, then standard error and exit 2) and
`decisions.json`. Tests also drive the adapters through `FakeProcessRunner` and `ManualClock`; none runs the
maintainer's own queue or decision tools.

## Decision tool

Set **Settings → Decision tool → Command template** to the repository's decision tool. For example,
`decision-resolve --repo {repository} --id {decision} --ruling {ruling}` passes the repository name
from the decisions source, its decision ID and the entered ruling. Use each of the three placeholders
once as a separate, unquoted argument. The template runs under the work-source shell, environment
and 60-second time limit described above. Each value is passed as one quoted shell parameter.
A tool expecting a checkout path can use a wrapper to look up the repository name.

A zero exit records the person at the Mac's submission. The inbox waits for a fresh decisions
read that omits the answered entry. While it waits, it refuses another submission for that entry.
An explicit nonzero exit leaves the entry and shows standard error so the person can correct it.
A timed-out or interrupted tool leaves the result unconfirmed until the decisions source settles it.
Croisquessein never edits the tracker itself. The configured tool owns any repository changes.

Only a fresh decisions read taken after the submission that no longer lists the request confirms it
(S-144). That read moves just that repository's request to **Decisions → Answered**, kept in the store
apart from the live list: the question as it was asked, the ruling sent, the option whose title it
matches (or a written answer), when the read was taken, and the items that cited it, which resume.
A refusal, a lost reply, an older or failed read, or a read with a row it could not parse confirms
nothing. A second tap while a ruling is being sent sends nothing more. See
[workspace-144.json](../Tests/Fixtures/state/workspace-144.json).

`Tests/Fixtures/bin/decision-resolve` records the actual arguments outside the fixture repository.
Run `croisquessein-dev run --scenario Tests/Fixtures/scenarios/inbox-answer.json --export <file>`
to see a refusal, successful submission, duplicate refusal, later source confirmation, and the
local Re-tier, Drop, and Requeue audit. This fixture invokes no real decision tool.

## Question discussions

A human decision whose source offers no options can be talked through first (S-145,
`Service/QuestionDiscussions.swift`). It is a local conversation the person starts from Inbox or
Decisions with **Discuss**, through a Claude Code or Codex CLI, and never an answer: nothing reaches
the decision tool, no claim is made and no work is unblocked. **Record answer** remains the only way
to answer, through the decision tool above, with the person's own words.

| | |
|---|---|
| **Request** | The inbox action `discuss(<text>)` for the request, or `stopDiscussion`. The service refuses a request the Inbox no longer lists, one that is not a human decision, a question whose source offers options, blank text, and a second turn while a reply is on its way |
| **Account** | A follow-up uses the account its conversation began on. A first turn takes the first account in Accounts → Rules' selection order whose CLI the locator finds, that can discuss, and that passes the checks dispatch uses ([eligibility](#eligibility): pause, canary, cooling, reserve, pacing). None passing records the turn as refused with each account's reason, and starts nothing |
| **Folder** | `<store folder>/Discussions/<request id, percent-encoded>`: one per request, so two projects' questions with the same id never share a folder or a conversation, and the same for every turn so the CLI finds its conversation again. It is outside every repository. No `--add-dir` is passed |
| **Claude Code** | First turn `--permission-mode plan -p --output-format stream-json --verbose <prompt>`; follow-up `--resume <session id>` before the same. `plan` is Claude Code's read-only mode, never the dispatched sessions' `bypassPermissions` ([D-63](decisions/D-63.md)) |
| **Codex** | First turn `exec --json --skip-git-repo-check --sandbox read-only <prompt>`; follow-up `exec resume --json --skip-git-repo-check -c sandbox_mode="read-only" <thread id> <prompt>`, as `exec resume` takes no `--sandbox` (`codex exec resume --help`, 0.173.0, read 2026-12-17) |
| **Prompt** | A first turn names the decision, its project, title, context, why it is asked and the work waiting on it, says not to change anything or record a ruling, then `The person says: <text>`. A follow-up is `The person says: <text>`. Each starts with fixed words, so text beginning with a dash is never read as an option |
| **Conversation** | The session id from Claude Code's `system/init` event, or the thread id from Codex's `thread.started`, kept on the turn as soon as it streams, so a reply lost later still reopens it |
| **Reply** | The CLI's final successful result, else its last message. A stop through the [clean stop](#clean-stop) (no verification stop) records the turn as stopped; a limit, failure or crash as no reply, with why; a CLI that cannot be started the same. A turn still replying when the service stopped reads as no reply |
| **Storage** | `question_discussions` (M033): one row per request and turn number, the turn as JSON. The snapshot carries the discussions of the requests the Inbox lists now, as `inbox.discussions` |

The CLI conversations themselves stay where each CLI keeps them. See
[workspace-145.json](../Tests/Fixtures/state/workspace-145.json).

## Dispatch by hand

`Dispatcher` (`Sources/CroisquesseinKit/Dispatch/Dispatcher.swift`) starts a queue row on the account it was dropped
on ([SPEC.md → Manual dispatch](../SPEC.md#work-model-and-dispatcher), [D-42](../DECISIONS.md)). Choosing the account
is Dispatch's (below); releasing the lease once the session's outcome is acted on is S-41's and S-42's.

| | |
| --- | --- |
| **Checks** | All before the lease, worktree or launch, every reason returned together: the order (a decision owed or a row not in the queue is refused, S-40), the account's eligibility (paused, unconfigured, canary due, cooling, reserve, pacing, S-28), [size against remaining budget](#sizing), a live lease, an item still following the merge queue (S-97), a known main checkout, an adapter for the account, and a prompt template for the item's class |
| **Lease** | One `leases` row per dispatch (`M009Decisions`); a partial unique index allows one live lease per repository and item, so an item cannot be dispatched twice while it runs. `Dispatcher.release(_:)` ends it |
| **Brief** | `BriefWriter` (`Dispatch/BriefWriter.swift`): the class's template from Configuration → Project sources → Prompts (`dispatch.prompts`), its placeholders `{id}` `{title}` `{repository}` `{class}` `{version}` `{lane}` `{tier}` `{landing}` `{brief}` `{skill}` filled in one pass, then a blank line and the traps of the newest receipt left in the same repository's worktrees, verbatim. A class with no template is refused, never guessed. Filed as `<run>/<item>/brief-<n>.md` |
| **Launch** | The item's worktree (S-19), then the account's adapter `launch` there with the brief as its prompt |
| **Decision** | `DecisionLog` (`Dispatch/DecisionLog.swift`): one `decisions` row and one line of `<run>/decisions.jsonl`, reading `S-14 → Codex, chosen by hand`. A departure from the order is also logged in the work source's `departures`. A drop refused for size logs a `wait` decision |

In the app, a board card is dragged by its item's id and an account card takes the drop (`BoardDragDrop.swift`,
`AccountDropTarget.swift`), calling the window's `dispatchActions`; a refused drop shows its reasons beside the card.
A scenario's `drop` step does the same against the scratch repository:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/manual-drop.json --export <tmp>/out.json
```

prints `Codex S-14: completed`, `drop S-14 on codex: started in worktrees/repository-S-14 on croisquessein/S-14,
brief runs/run-20261210T120000Z/S-14/brief-1.md`, the three refused drops with their reasons (its lease is held,
paused, a decision owed), then `decision: S-14 → Codex, chosen by hand`.

### Dispatch

`Dispatcher.dispatch(item:)` lets Croisquessein choose the account (S-37, [D-08](../DECISIONS.md),
[D-44](../DECISIONS.md)); the steps after the choice are the drop's.

| | |
| --- | --- |
| **Order** | Settings → Account order (`dispatch.accountOrder`): each account's place, 1 the cheapest; Codex 1 and Claude Code 2 until the user sets one. Two accounts may share a place |
| **Choice** | `AccountChooser` (`Dispatch/AccountChooser.swift`): among the accounts that may take new work and allow the item's tier (`AccountTiers`, [Tiers](#tiers); an untiered item is tier 2) and fit its [size](#sizing), the first in the order; a tie goes to the one with more of its tightest window left (100% with no current figure) |
| **Decision** | `S-14 → Codex, tier 1, cheapest eligible in the cost order; Claude Code passed over: later in the cost order`. Each other account is named with its eligibility reasons, `tier 3 not allowed`, `later in the cost order`, or the tie's two shares |
| **No account** | Nothing starts; a `wait` decision logs `S-14: tier 1, no account may take it; …; held until <time> for codex`, the wait being S-30's |
| **Overrides** | A tier changed by hand (`setTier`) and a park (`setParked`) are rows of `item_overrides` (`M011ItemOverrides`), each logged: `tier changed by hand from tier 1 to tier 3`, `parked by hand`, `unparked by hand`. A parked item is refused by Dispatch and by a drop until unparked; the tier set by hand is the one judged and filled into the brief |
| **Inputs** | Every decision stores what it was made from (S-75), `DecisionInputs` (`Dispatch/DecisionInputs.swift`), versioned JSON in the `decisions` row's `inputs` column (`M015DecisionInputs`) and under `inputs` in `decisions.jsonl`: `mode` (`automatic` or `by hand`), the item's tier and overrides, the queue's rows in rank order each with `eligible` and its skip reasons, any departure from the order, each account's refusals with its windows' figures, cooldown and next reset, and the settings read (each account's rule, the cost order, each account's tiers). A tier change or park records only the item. A decision stored before S-75 reads `inputs not recorded`. Recording changes no choice |
| **Best account now** | `Dispatcher.bestAccount(next:)`: the pick for the first of the queue's eligible rows that is not parked, or none; `LedgerState.bestAccount` carries it, and the menu reads `Best account now: Codex` |

A board card's menu (`Board/BoardActions.swift`) offers Dispatch, Change tier, Park and Unpark through the window's
`boardActions`. A scenario's `dispatch`, `tier` and `park` steps do the same:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/auto-dispatch.json --export <tmp>/out.json
```

prints `dispatch S-14: started on Codex`, `dispatch S-15: refused (parked by hand)`, `dispatch S-15: started on
Codex`, each decision line, and `best account now: Codex`; the export's `decisions` carry each decision's `inputs`.

### Sizing

[Decision D-07](decisions/D-07.md) makes sizing specific to each account. Dispatch estimates the tokens using the
median of the 20 most recent token-bearing completions in the item's effective tier and declared size class, with
one sample per repository and item. It falls back to recent completions in the tier, then the positive integer
setting `dispatch.startingSizeTokens` (10,000 tokens by default). Sessions captured before historical tier and size
were stored still count toward usage. Sizing learns from captures with historical queue metadata.

The estimate must fit every window with a known token capacity. A current reported figure gives its share used;
otherwise the account's recorded tokens give the spend. A window whose token capacity is unknown adds no sizing
refusal, and the decision inputs record an unknown remaining budget when none can be measured. This keeps dispatch
available with the default account rules until a report or limit teaches capacity or a user sets a window capacity
guess. The decision shows the estimate as a percentage of remaining tokens when measurable, including when it
refuses the item. An account can take the item after all its blocking windows reset, provided the estimate fits
each full window. When none can take the item, Dispatch uses the earliest suitable account reset.

`Tests/Fixtures/scenarios/sizing.json` shows a first completion teaching the estimate, a refusal at the learned
budget, and dispatch after the reset. The export records the estimate and its basis, remaining tokens and wait
in the decisions' account inputs. Run it with:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/sizing.json --export <out>/sizing.json
```

### Tiers

`Dispatch/Tiers.swift` (S-48, [SPEC.md → Complexity tiers](../SPEC.md#complexity-tiers), [D-50](../DECISIONS.md)).

| | |
| --- | --- |
| **Allowed tiers** | `AccountTiers` (`Accounts/Account.swift`), stored under `accounts.tiers` as `{"codex": [1], "claude-code": [1, 2, 3]}`. An account it does not name allows every tier, so in version 1 both allow 1 to 3 (SPEC's table). `Tiers.rule` hands it to `Dispatcher` as `allowsTier`, and the chooser passes over an account that does not allow the tier: `Codex passed over: tier 2 not allowed` |
| **Untiered** | Tier 2: the chooser judges it so, a failure counts at tier 2, and an unattended run gives Dispatch the row as tier 2, so its brief reads `tier 2` |
| **Failures** | A `failed` outcome (S-41) in an unattended run is a row of `tier_failures` (`M016TierFailures`) at the tier the item ran at. The second at one tier moves the item up one, stored as its tier override (S-37's `item_overrides`) and logged as a tier change: `escalated from tier 1 to tier 2 after two failures at tier 1: failure 1 at tier 1: <reason>; failure 2 at tier 1: <reason>`. At tier 3 it is parked instead, with S-23's parks, reason `failed twice at tier 3`, for the inbox (S-51), and logged as a park |
| **By hand** | `Tiers.dispatchByHand` refuses an account that does not allow the item's tier, `Codex allows tier 1, not tier 2; dispatching it there overrides the tier rule`, starting and logging nothing. With `overridingTierRule` it dispatches, logging `S-14 → Codex, chosen by hand, overriding the tier rule: Codex allows tier 1, not tier 2` |

A scenario's `accountTiers` sets the tiers for its `dispatch` and `unattended` steps:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/tier-escalation.json --export <tmp>/out.json
```

prints Codex failing `S-921` twice at tier 1, the decision `S-921: escalated from tier 1 to tier 2 after two failures
at tier 1: …`, then `S-921 → Claude Code, tier 2, …; Codex passed over: tier 2 not allowed` and the item closed.
## Outcomes

`Outcomes` (`Sources/CroisquesseinKit/Loop/Outcome.swift`) reads a finished session's outcome from its receipt (S-21's
record) and takes its next step ([SPEC.md → Outcomes](../SPEC.md#outcomes), [D-43](../DECISIONS.md)). Each step is
stored, and an item's latest step is its state.

**Patterns.** The receipt format belongs to the worker's skill, so which words mean which outcome is Configuration → Landing →
Outcomes, stored as JSON under `runs.outcomes` in the `settings` table: one field per outcome, one pattern per line,
each defaulting to `Outcome: <name>` (`Outcome: landed`), the line the reference setup's receipts carry. The receipt is
read from the top, and the first line containing any outcome's pattern, in any case, decides. The text after the
pattern, trimmed of spaces and `:;,.-–—`, is the line's detail: a blocker's name, a reason, a `D-NN`. A line
containing two outcomes' patterns, a receipt with no matching line, and no receipt at all are an *unknown outcome*:
parked with that reason, never guessed.

| Outcome | Next step | Recorded as |
| --- | --- | --- |
| landed | A current Lockkeeper observation for the repository confirms the branch at `landed` with status code 0. For an unconfigured repository, `git fetch --quiet origin` and `git rev-list --count origin/master..HEAD` in the worktree confirm a zero count. A positive count is a failed landing (S-43 counts two), and a failed check leaves it unconfirmed | `closed`, `failed landing`, `landing unconfirmed` |
| queued | `Outcomes.followQueue()` closes a verified landing, makes a repair for a rejection or conflict, or parks a withdrawal or a branch needing intervention. An unconfigured repository follows up only by checking the remote for the branch's commits | `following the merge queue`, then `closed`, `repair` or `parked` |
| built | Held for acceptance. `stackBase(for:)` gives a row waiting on exactly one built item that item's branch, so it builds stacked on it (S-19); a dependent's landed claim is refused while a built item it waits on has not landed. From the Inbox (S-146) the person at the Mac may accept or return it only where the row's `acceptance` allows, and accept only while no built item it waits on is still held; either records `requeued` on the same execution with the reason, so the item goes again | `held for acceptance`; the dependent's `landing refused`; `requeued` |
| blocked | Waits on the blocker the line names | `waiting on its blocker` |
| deferred | Parks the item and every queue row waiting on it, directly or through another row, naming the `D-NN` (the first in the line, else in the receipt) | `parked`, each dependent naming the item as its cause |
| escalated, failed | Marks the row with the line's reason; the loop moves on | `marked` |

**Lockkeeper status.** In Configuration → Landing → Merge queues (Settings until S-155), add one row for each repository that uses Lockkeeper.
Enter the repository as the work source names it (`owner/name`), its Lockkeeper key and the folder holding
`queue-observation-v2.json`. The folder accepts an absolute path or `~/` resolved by the agent. The agent stores
the list as JSON under `runs.mergeQueues` and refuses invalid paths, empty keys and repeated repositories or keys
before saving. The service reports the status it can read for each row. On Mac hosts where LaunchAgents cannot
read `~/BuildDrive`, point the setting to the queue's actual status folder under the repository's git common directory.

The item worker passes the stored locations to `Outcomes`. It opens only `queue-observation-v2.json` read-only,
refuses symlinks and non-regular files, reads at most 1 MiB plus one byte, and matches the `croisquessein/<item>` branch. The `lockkeeper-observation/v2` publication must name that key
and its observation time must be current. A publication with another key is an identity mismatch. A missing,
unreadable, unfamiliar, mismatched, future or expired publication leaves the branch waiting with the reason and
preserves any previously recorded journey. A repository with no row uses the remote Git check. Older receipt-pattern
settings still load, and the next save drops the retired merge queue command.

Progress is stored when the state, batch or gate stage changes. The journey carries the position, held predecessor,
batch tier and gate elapsed time reported with the change. A rejection or conflict carries the item's detail unless
`last_red` names its branch, in which case it carries the test IDs and the published log path. The reader copies the
path as text. A branch reported as landed with a nonzero status code stays waiting for confirmation.

**Store.** `M010Outcomes`: an `outcomes` row per step stores the whole `OutcomeAction` as JSON, including optional
repository, journey and repair test IDs. A `repair_items` row keeps the repair identifier, item, branch, blocker,
log and time. Both rows are written together.

**Doubles.** [Receipt fixtures](../Tests/Fixtures/receipts/) cover the reported outcomes.
[Lockkeeper fixtures](../Tests/Fixtures/lockkeeper/SOURCE.md) supply the status observations. An `outcomes`
step acts on receipts in scratch worktrees, then follows each branch from its configured fixture folder.

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/outcomes.json --export <tmp>/out.json
```

The scenario closes S-921 from the status file, makes one repair for S-903 with two failing tests and a log path,
and records S-922 in the `run` stage of `batch-1`. Its expired follow-up leaves the previous journey in place.
The export includes these journeys and repairs.

**Repair dispatch (S-97).** An eligible item whose latest step is `repair` returns to its own branch and
worktree. After the class template and previous traps, the brief names the branch, blocker, failing test
IDs when available and log path. An empty path reads “not published by the queue.” A worker using a merge
queue enqueues the repaired candidate and reports `queued`. The item waits for Lockkeeper to confirm landing.
A repair adds neither a tier failure nor a failed landing.

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/repair.json --export <tmp>/repair.json
```

The fake Codex dispatches S-903 a second time after rejection. Its second brief carries both tests and the
log. S-922 remains gating, and S-903 closes when the fixture status reports it landed.

### Pull request status

A receipt identifies the request on its outcome line, for example `Outcome: pull request #12`.
Configuration → Landing → Pull request landings stores the read-only status command in `runs.outcomes`. Set it to a wrapper
such as `pr-status`. Croisquessein uses the same shell environment and 60-second process limit as the work-source
commands. It runs the prefix in the item's worktree, appending the positive pull request number as one argument.
The wrapper owns its authentication and prints one JSON object:

```json
{
  "state": "open",
  "mergeCommit": null,
  "autoMerge": true,
  "mergeState": "blocked",
  "checks": [
    {
      "name": "test",
      "state": "running",
      "queuedAt": "2026-12-12T10:00:00Z",
      "startedAt": "2026-12-12T10:01:00Z",
      "logURL": "https://forge.example.invalid/checks/12"
    }
  ]
}
```

`state` is `open`, `merged`, or `closed`. For a merged request, `mergeCommit` is the full commit ID
to verify. `mergeState` is `clean`, `behind`, `blocked`, `dirty`, or `unknown`.
Check state is `queued`, `running`, `passed`, `failed`, `cancelled`, `skipped`, or `unknown`.
Check times are UTC ISO 8601. Times, the log URL and the merge commit may be omitted when unavailable.
If a wrapper includes optional checks, set `required: false` on those entries and list the checks in the forge's
order. Checks without `required` are treated as required for compatibility with earlier wrappers. On a confirmed
merge, the first required check's wait from `queuedAt` to `startedAt` is stored with the item's outcome.

The worker returns before the first status check. The item waits for merge without holding its account or a worker slot.
An active run checks due requests every three minutes on its clock. A request with auto-merge disabled appears in the
Inbox until auto-merge is set or the request resolves. A failed check produces a repair item with the branch, the check
names and the first failed check's log. A closed, unmerged request counts as one failed landing. A merged report closes
only when a fresh fetch of the bare target branch shows its merge commit is an ancestor of `origin/master`.
A nonzero exit, unreadable response or unconfirmed commit leaves the item waiting with the reason.

The [pull request landing scenario](../Tests/Fixtures/scenarios/pr-landing.json) uses
[`pr-status`](../Tests/Fixtures/bin/pr-status) and a local bare Git origin. The fixture command reads
`.pr-status/<number>/1.json`, then `2.json` and so on, repeating the last available response. A matching
`.error` file makes the command print its contents to standard error and exit nonzero. The scenario export
includes the reported statuses, the confirmed squash merge, the failed landing, the repair and the request still waiting.

### Pull request branch updates

In Configuration → Landing → Pull request landings, set **Update command** to a forge wrapper such as
`pr-update`. The reference wrapper runs `gh pr update-branch --rebase`. The update command uses the same shell
environment, item worktree, single pull request number argument and 60-second limit as the status command.
Exit zero means the forge accepted the update. A nonzero exit creates a repair item with its status and standard error.
Croisquessein leaves branch changes to the forge. An empty update command enables status checks only.

The status wrapper reports the required checks. For each check name, the follower uses the latest queued time.
Entries with no queued time sort before dated ones. For ties, the last entry in the response wins.
A current failed check makes a repair item. Otherwise a current cancellation or the forge's `behind` state prompts
an update. A branch reported as `clean` with no current cancelled check keeps waiting even when it is older than the target.

**Maximum updates per pull request** defaults to two. The follower reserves an attempt before calling the command so
competing polls and resumed runs share the same budget. A stall after the limit goes to repair; setting zero sends the
first stall straight there. Each update in an active run enters the decision log with its reason, `check cancelled` or
`branch behind`. After an accepted update, the usual polling and remote merge confirmation continue.

The [branch update scenario](../Tests/Fixtures/scenarios/pr-update.json) uses a fake forge and a local bare Git origin.
Its export shows the actual calls recorded by [`pr-update`](../Tests/Fixtures/bin/pr-update). A `#refuse` directive in
`.pr-status/<number>/update` makes the command exit 1 with a conflict message. A `next-after-update` marker defers the
next status response until an update succeeds. The export shows cancellation recovery, behind-branch recovery, one
refusal, the two-attempt limit, and a clean branch with historical cancellations left waiting.

### Unattended run

`UnattendedRun` (`Loop/RunLoop.swift`, S-42) works the queue to a bound, one worker at a time. At each item boundary
it re-reads the queue (`WorkSource.itemBoundary()`) and usage (`Ledger.refresh()`), then checks the bound
(`Loop/RunBound.swift`): `{"items": n}` counts items started, `{"until": "<ISO 8601>"}` is a wall-clock time. The bound
is checked only at a boundary, so a started item always runs to its end. It then takes the first row the order makes
eligible (S-40) that it has not passed over this run, that holds no live lease, is not parked (by hand, S-37, or by a
runaway rule or a tier-3 escalation, S-23 and S-48), and whose latest outcome is none, a `failed landing` or a
`failed` outcome, a repair, or an inbox requeue. Dispatch (S-37) treats an item with no tier as tier 2.
A row already taken this run can go again after one of these retryable steps. A `failed` outcome counts
at the item's tier ([Tiers](#tiers)).

| Dispatch gives | The run |
|---|---|
| started | Captures each session on exit (S-21). A `limit reached` cools the account (S-27) and asks the resume policy; a resume hands off to the account it names (S-22) and captures again. Otherwise acts on the outcome (S-41), releases the lease and records the item |
| refused | Passes over the row for the rest of the run |
| waiting, with a known reset | Waits until the reset, or the wall-clock bound when that comes first, then goes on |
| waiting, no known reset | Stops: `no account` |

With no row left to take it stops: `nothing eligible` (S-43 turns this into a wait). Every dispatch, wait, hand-off,
outcome and the stop is in the decision log (`decisions.jsonl`, B-02, [D-53](../DECISIONS.md)): a hand-off is a
`resume` to the account handed to, `S-901 → Codex, handed off from Claude Code: blocks S-902; …`; each step taken on
an outcome, the item's and its dependents', is an `outcome` with no account, `S-901: landed → closed (…)`; the resume
policy holding a stopped item is a `wait` or `park`, `S-901: wait until … (…)`; and the stop is a `stop` whose item is
the run's name, `run-20261210T120000Z: the bound is reached: 2 of 2 items taken`, its inputs the queue it read last.
The run's own decisions record the item as judged as their inputs. Every item, hand-off, outcome and the stop are also
in the run folder's `ledger.jsonl`, one JSON object per line, with paths relative to the run folder:

```json
{"accounts":["claude-code","codex"],"at":"2026-12-10T12:20:00Z","brief":"S-901/brief-1.md","exit":"completed","item":"S-901","number":1,"outcomes":["S-901: landed → closed (origin/master..HEAD counts 0 after a fetch)"],"reason":"origin/master..HEAD counts 0 after a fetch","resumes":["S-901: resume on codex (blocks S-902; …)"],"sessions":["S-901/20261210T120000Z-claude-code","S-901/20261210T120000Z-codex"],"step":"closed"}
{"accounts":[],"at":"2026-12-10T12:40:00Z","outcomes":[],"reason":"the bound is reached: 2 of 2 items taken","resumes":[],"sessions":[],"step":"stopped"}
```

A refused row's line has `step` `refused`, and a wait's `waiting`. The store keeps each run in `runs` (bound, start,
stop kind and reason, items taken) and each item in `run_items` (`M013Runs`).

**Doubles.** [`queues/unattended.json`](../Tests/Fixtures/queues/unattended.json) holds three tier-1 rows, and
`streams/claude-landed.jsonl` and `codex-landed.jsonl` end with an `Outcome: landed` receipt. A scenario's
`unattended` step runs the loop over a queue file, each account replaying its stream, each session taking
`sessionSeconds` on the clock, and each account's five-hour figure read from `usage` in turn at each boundary:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/unattended-bound.json --export <tmp>/out.json
```

prints the two dispatch decisions, `S-901 → Claude Code, …; Codex passed over: tied in the cost order with 40% of its
tightest window left, against 80%` and `S-902 → Codex, …`, then one line per item, `unattended 2 items item 1 S-901 on
Claude Code at 2026-12-10T12:20:00Z: closed (…), brief S-901/brief-1.md`, the stop, `the bound is reached: 2 of 2
items taken`, and the run folder's files. The export's `unattended` holds each item, the stop, the ledger and the files.

**Watched sessions (S-82).** `ItemWorker` (`Loop/ItemWorker.swift`) takes each item the run dispatches to its end, and
S-83 runs a hand-dispatched item through it too. Every session it starts or resumes runs under `RunawayMonitor` with
the stored runaway settings and the lease status command, is snapshotted at each interval and is captured once, by the
monitor, on exit. A session a rule stops is parked by the monitor: the item's `step` is `park`, its `reason` the rule
and what it saw, a `park` decision is logged, its outcome is not acted on, and the run takes the next item. The lease is
released on every way out, a thrown error's included.
`Tests/Fixtures/scenarios/unattended-runaway.json` runs the loop with Claude Code replaying `runaway-repeat.jsonl`: the
export shows S-901 parked by the repetition rule and S-902 taken on Codex and closed.

**Stop conditions (S-43, [D-59](../DECISIONS.md)).** Beside its bound, a run stops after an item whose receipt holds a
hard-ask line (`Hard ask:` by default; `RunStopSettings` under `runs.stops`), after two items in a row whose own
outcome is `escalated`, and when the same item's landing fails twice. With nothing eligible while a row waits on a
ruling, it logs a `wait` under the run's name, rechecks every 30 minutes (kept within 30 to 60) and stops after 12
hours; with nothing eligible and no such row it stops at once. The `stop-nothing-eligible`, `stop-escalations`,
`stop-landing-twice` and `stop-hard-ask` scenarios each end with their stop reason; `stop-landing-twice` uses the fake
CLI's `#commit` directive so the claimed landing has a commit the remote does not hold.

## Metrics

`MetricsQuery` (`Sources/CroisquesseinKit/Metrics/`) works out each account's figures over 7 and 30 days, and the same
figures split by the config commit each session ran under (S-55, [SPEC.md → Metrics and config
versioning](../SPEC.md#metrics-and-config-versioning), [D-54](../DECISIONS.md)). It reads only stored records, never a
model, and the snapshot's `metrics` carries the result (`MetricsState`).

| Record | Read from |
| --- | --- |
| Sessions, their tokens, commit and runaway stop | `sessions` (S-21, S-23) |
| Completions | each item's `closed` outcome step (S-41) |
| Hand-offs | `handoffs`, with the account left (S-22) |
| Escalations | `tier_failures`: the failure that makes an item's second at one tier (S-48) |
| Tiers | the latest `dispatch` decision's inputs (S-75); untiered, or never dispatched, as tier 2 |
| Cooldowns | each `inferred` usage figure at 100%, from its time to its reset (S-27) |

A period is the time after now minus its days, up to and including now; a session is in it when it ended in it. Each
event is put down to the item's latest session that ended at or before it, so to that session's account and commit: a
completion to the session that closed the item, a hand-off to the session that stopped, an escalation to the second
failing session. A first attempt is an item's first session, a success when the item closed with no other session.
Escalation and hand-off rates count items out of the items the account's sessions worked on. A cooldown goes to the
account's latest session before it began, and only its time inside the period counts, an overlap once. A set of
figures with fewer than `MetricsQuery.minimumCount` (3) items shows "too few items" for every rate and for tokens per
completed item; its counts still show. `MetricsQuery.median` is the median later figures share (S-60).

**Worker costs.** The separate `workerCosts` series groups confirmed closures by starting
worker tier for 7 and 30 days. Each lifecycle counts once. Its total includes earlier scouts,
implementation, finishes, hand-offs and repairs, even outside the period. Other work groups
by latest activity as pending, failed or explicitly dropped in the inbox (abandoned).
The component breakdown uses the observed model, selected effort, skill, config, launch tier
and stage. Unknown models stay absent. Counts show executions with complete observations
alongside the total number of executions.

An exclusive parent observation can name an `execution` UUID in that run to attribute all
its tokens to one item. Without a match it stays in run overhead once. Inclusive reports
only contribute their known remainder to overhead and always signal a gap. An absent
component stays unknown. The mechanical parent itself makes no calls.

Observed tokens include each input, cache read, cache write and output once. Reasoning
is already in output. A complete observation matching the dispatch choice uses that
choice’s allowance units per token, including any promotion effective at launch.
Optional policy `prices` map model names to a currency code (`currency`) and a positive
`perToken` assumption. Currency estimates ignore allowance promotions and never mix
currencies. A missing price or mismatched identity leaves the corresponding estimate
unavailable. No savings or billing amount is inferred.

[The worker cost scenario](../Tests/Fixtures/scenarios/metrics-costs.json) uses
[a synthetic ledger](../Tests/Fixtures/metrics/worker-costs.json). Its one landing uses
3 + 12 + 6 + 9 worker tokens and 2 attributed parent tokens. Another 5 remain shared overhead.

**Doubles.** [`metrics/month.json`](../Tests/Fixtures/metrics/month.json) is a month of records, 29 sessions across
both accounts and two commits, with the figures worked out by hand in its `notes`. A scenario's `metrics` step stores a
month file in a fresh store and works out the figures at its `now`:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/metrics.json --export <tmp>/out.json
```

The export's `metrics` lists both accounts over both periods and per commit; Codex's `b2b2b2b`, with two items, reads
"too few items".
## Friction flags
`FrictionCheck` (`Sources/CroisquesseinKit/Improve/`) measures each stored session against its peers (S-60, [SPEC.md →
Measured friction](../SPEC.md#measured-friction), [D-58](decisions/D-58.md)): the sessions of the same class and tier
that started in the 30 days before it, itself left out. Tokens and tool calls are `tokens` flags; duration and lease
time held and waited are `tests-and-builds` flags; each is a flag when strictly over Configuration → Integrations → Improvements' flag
factor (default 2) times its median, carrying the figure, the median and the sample. With fewer peers than
`MetricsQuery.minimumCount` (3) the figure is skipped as "too few sessions"; a median of 0 raises nothing. An escalation
and a hand-off (put down to the item's latest session that ended by then, as in [Metrics](#metrics)) are `dispatch`
flags, and a failed or crashed exit a `tooling` flag, none with a median. Every flag's target is the item's class.
| Figure | Read from |
| --- | --- |
| Class and tier | the item's latest `dispatch` decision at or before the session's start: its inputs' `class` and `tier`; untiered as tier 2 |
| Tokens, duration, tool calls | the session record (S-21) |
| Lease seconds held and waited | the session record's `leaseHeldSeconds` and `leaseWaitedSeconds`, when present |
Each evaluation goes to the `friction` table (`M017FrictionFlags`), one row per session, replaced by the next
evaluation. Nothing reads a receipt, asks a model, or stops, parks or reorders anything. A `metrics` step with
`"flags": true` (and an optional `"factor"`) also evaluates the month and exports each session's `friction`:
```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/friction-flags.json --export <tmp>/out.json
```
[`improve/flags-month.json`](../Tests/Fixtures/improve/flags-month.json) is 17 sessions over two classes and two tiers,
each case worked out in its `notes`.

## Remote CI queue

The remote CI adapter runs a command the user sets that prints the account's remote CI queue: per runner kind, the
jobs running, the jobs queued and when the oldest queued job was queued ([SPEC.md → Remote
CI](../SPEC.md#usage-ledger-and-session-rules)). The reference setup's command reads the GitHub Actions runs of the
account's repositories with its own login, so Croisquessein holds no forge token. Code:
`Sources/CroisquesseinKit/Forge/RemoteCI.swift` and `RemoteCIAdapter.swift`; the state views read is
`RemoteCIState` in the snapshot's `remoteCI`.

| | |
| --- | --- |
| **Command** | Configuration → Integrations → Remote CI → Remote CI command (Settings until S-155), stored with the interval, queue threshold and repository runner kinds as JSON under `remoteCI.settings` in the `settings` table. Empty means not set, nothing runs, and every runner kind reads `no data` |
| **How it runs** | As the work-source commands do: `/bin/sh -c <command>` in the home folder, `PATH` and `HOME` only, killed after 60 seconds |
| **When** | Every interval on the injected clock: Configuration → Integrations → Remote CI → Read every (minutes), default 3. `RemoteCI.run()` reads whenever `readIfDue()` finds an interval has passed since the last run, good or failed; `refresh()` reads at once. The background agent runs the loop while a command is set (S-78), reading at once when it starts and whenever Configuration → Integrations → Remote CI gives a new command, and the window's snapshot carries its state |
| **Output** | Per runner kind, jobs running and queued, the oldest wait, the source (`reported`) and the reading's age, or `no data` |

**Output.** One JSON object on standard output:

```json
{
  "format": 1,
  "runnerKinds": [
    { "name": "macos-latest", "running": 5, "queued": 12, "oldestQueuedAt": "2026-12-10T10:55:00Z" },
    { "name": "ubuntu-latest", "running": 2, "queued": 0 }
  ]
}
```

| Field | Required | Meaning |
| --- | --- | --- |
| `format` | yes | `1`. A newer format is refused whole |
| `name` | yes | The runner label a workflow's `runs-on` asks for (`macos-latest`, `xcode-27`), not empty, unique in the list |
| `running`, `queued` | yes | Jobs running and queued on that kind, 0 or more |
| `oldestQueuedAt` | when `queued` is above 0 | When the oldest queued job was queued, ISO 8601 |

- **The oldest wait is Croisquessein's.** It is the time from `oldestQueuedAt` to the moment the command was read,
  on the injected clock, so the command never needs to know the time. A kind with nothing queued has no wait.
- **No data is never zero.** With no command, before the first good read, or for a kind the command does not list,
  the kind reads `no data` with no figures at all. A command should list every kind it watches, with zeros when idle.
- **A failing command never leaves a silent stale queue.** A non-zero exit (with its standard error), a signal, the
  time limit or output that is not a queue records the failure and when it happened; the last good reading is kept,
  marked stale, with its age. A command that has never succeeded reads *failed*. Changing the command drops the old
  reading and reads at once.
- **A bad row is refused, the rest kept**, as for the work source: a row missing a field, with a negative count,
  queued jobs but no `oldestQueuedAt`, or an earlier row's name is listed in `refused` with its position and reason.
  Unknown fields are ignored.

Configuration → Integrations → Remote CI also sets which runner kind each repository needs (default `macos-latest`) and
how many jobs that runner may have queued before Croisquessein holds new work (default 5). The Accounts
card uses the same threshold. Dispatch holds only the affected repositories and keeps live workers running.
A missing, failed or three-interval-old reading lets work start and logs `remote CI unknown`. A manual
drop on a saturated runner requires the explicit **Start anyway** action and logs the override.

**Doubles.** `Tests/Fixtures/bin/ci-queue` prints the fixture file named by its first argument from
[`Tests/Fixtures/forge/`](../Tests/Fixtures/bin/README.md#remote-ci-command): `ci-saturated.json` (macOS 12 queued,
the oldest since 10:55) and `ci-idle.json` (nothing queued). Tests also drive the adapter through `FakeProcessRunner`
and `ManualClock`; none runs `gh` or reaches the network. A scenario's `readRemoteCI` step reads one fixture through
`RemoteCI`, and the export's `remoteCI` records the queue after every step from then on:

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/remote-ci.json --export <tmp>/out.json
```

The export shows the saturated reading (`macos-latest` 5 running, 12 queued, a 3900-second wait, `reported`) at ages
0 and 90 seconds, then the idle one at ages 0 and 180. The [hold scenario](../Tests/Fixtures/scenarios/remote-ci-hold.json)
also shows the macOS item refusing dispatch at 12 queued jobs, starting at 4, and recording a 60-second
runner wait after a confirmed squash merge.

## Background agent

`AgentLauncher` (`Sources/CroisquesseinKit/Service/AgentLauncher.swift`) loads the run service's agent into the
user's launchd session when the app cannot find it ([D-16](../DECISIONS.md)); `ServiceClient` then talks to it over
XPC.

| | |
| --- | --- |
| **Command** | `/bin/launchctl print gui/<uid>/<label>` (exit 0: loaded), then, if not loaded, `/bin/launchctl bootstrap gui/<uid> <tmp>/<label>.plist` |
| **Label and Mach service** | `com.pipe-nightmare.croisquessein.agent`, or `-CroisquesseinServiceLabel <label>` |
| **Property list** | The app's `Contents/Library/LaunchAgents/com.pipe-nightmare.croisquessein.agent.plist`, with `BundleProgram` replaced by an absolute `ProgramArguments` for `Contents/MacOS/CroisquesseinAgent`, its own label's Mach service and `RunAtLoad`, and the list's `KeepAlive` kept; `-CroisquesseinStoreFolder` passes through when the app was given one |
| **Environment** | None |
| **Output** | Loaded, or "the background service could not be started" with launchctl's standard error, shown in the menu |

- **The protocol** (`Service/ServiceProtocol.swift`) is one XPC method carrying a JSON-encoded `ServiceRequest` and
  answering with a JSON-encoded `ServiceResponse`: the state after the request. Every request is a read or a set to a
  value, so a client that lost its connection reconnects and sends it again. The agent accepts connections only from
  the same user.
- **Doubles.** `InProcessServiceConnection` (`Sources/CroisquesseinTestSupport/`) carries the same encoded messages to
  a `RunService` in the test's process, and `InProcessServiceConnector` can cut every connection while the service keeps
  running. `FakeProcessRunner` stands in for `launchctl`. One test runs the real XPC transport against an anonymous
  listener in the test process; launchd itself is only exercised by the app (see
  [DEVELOPMENT.md](DEVELOPMENT.md#running-the-app)).
- **Starting at login** (S-59, `Service/LoginRegistration.swift`). `SystemLoginRegistrar` registers the same bundled
  list with `SMAppService.agent(plistName:)`, so launchd starts the agent at login; the list's `KeepAlive`
  (`SuccessfulExit` false) brings it back after a crash on either route. `LoginItemController` registers once per
  launch when Settings → Background service → Start at login is on (the default, stored under `service.login`) and
  macOS reports the agent not registered, booting out the job `AgentLauncher` loaded first, since launchd holds one
  job per label. A failure is shown with its reason and not retried. Turning the switch off unregisters it, and the
  launcher's route takes over until logout. `FakeLoginRegistrar` stands in for `SMAppService` in tests.

## Improvement notes

Configuration → Integrations → Improvements supplies the receipt heading, five field labels, note limit and
instruction. The default asks for an `Improvements` section and at most two notes about
friction from this item. The expected answer is `None`. The seven category names are
`tests-and-builds`, `tokens`, `brief`, `rules-and-skills`, `code-health`, `tooling` and
`dispatch`. Category names are matched without regard to case.

Use a Markdown heading and start each note with a list marker. Put each field on its own
line, as in the default format.

```markdown
## Improvements

### Filing improvements

Set the filing command in **Configuration → Integrations → Improvements**. Accept runs that command
through the same shell, home folder, environment and 60-second limit as the work
source. It sends one UTF-8 JSON object on standard input and closes the stream.
Quote fixed paths or other shell words in the setting. Evidence never appears in
command arguments or shell source.

The object has `category` (one improvement category), `target` (the normalized
target), `repository` (the most recent known sighting's repository, or `null`),
`proposal` (the latest supplied note proposal, or an empty string for flag-only
evidence), and `sightings` in chronological order. Each sighting names its session,
item, repository when known and ISO 8601 `observedAt`. Its `evidence` carries a
`note` or `flag` with the original fields, including literal line breaks in note text.

Print the filed row ID on the final nonblank stdout line and exit 0. Croisquessein
stores the ID with the fingerprint, repository and filing time. The configured
command owns any tracker write. Exit nonzero and use stderr to explain a refusal.
The candidate stays in the Inbox with that error, where Accept can be retried.
A timeout, signal or missing ID leaves the submission uncertain and prevents a
duplicate request. Once filed, the fingerprint stops raising a candidate.

Croisquessein claims an Accept while it is on its way, so a second tap sends nothing
(S-146). The Inbox lists the most recently filed rows below the candidates, each opening
its row in Projects.

Drop takes a reason and mutes the fingerprint for the configured number of days
(30 by default). After expiry it can open again when new sightings alone meet
the threshold. Both successful actions name the person at the Mac in the
decision log.

The fixture command records the JSON it received and emits a fake ID or refusal.
It never edits a tracker.

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/inbox-filing.json --export <folder>/out.json
```


- Category: tooling
  Observation: The scenario command did not identify the failing field.
  Evidence: `croisquessein-dev run` exited 1 after reading docs/ADAPTERS.md:48.
  Proposal: Name the field in the error.
  Target: croisquessein-dev run
```

The instruction follows the previous traps and any held-result instruction in the brief.
Its placeholders are `{heading}`, `{limit}`, `{categories}`, `{category}`, `{observation}`,
`{evidence}`, `{proposal}` and `{target}`. Editing the heading or labels updates the parser
and any placeholders in the instruction. A blank instruction adds nothing to the brief.

On session exit, the store records `notes` when the section is present, `none` when it
says `None`, or `missing` when the receipt has no matching section. Notes missing evidence
or a target or using an unknown category are kept as rejections, with the reason. Only valid
notes count toward the limit, in receipt order. Excess valid notes are kept as `over limit`
rejections on the same session. The following command exports the brief from a fixture
dispatch and the stored results of all four fixture receipts.

```sh
swift run croisquessein-dev run --scenario Tests/Fixtures/scenarios/improvement-notes.json --export <folder>/out.json
```

## Direct verification evidence

Only a configured direct gate receives a launch callback. It must use the repository's
ordinary leased command. Before calling it, the service commits a unique SQLite row for
the repository, candidate tree, command, plan, destination, toolchain, configuration
revision, required stages and required suites. Use stable names and ordering and include
all relevant settings in the revision. A different key never consumes another key's
result. Keep the evidence directory private, readable and writable.

The adapter receives the key and a new UUID. In the configured directory it appends
output to `<UUID>.log` and atomically publishes `<UUID>.json` using the Swift
`GateReport` encoding. Echo the exact `ticket` UUID and `key`. Set `state` to
`running`, then, after closing the log, publish `finished` or `timedOut` with the
observed integer `exit`, `stages` mapping stage names to success booleans, `tests`
mapping suites to executed counts, and optional `firstDiagnostic`. Omit unknown
exit and diagnostic values. Never infer an exit from the observation process.

Restart and repeated requests consult the original address. Missing, mismatched or
unreadable status before completion leaves the reservation in place. The first
terminal record is immutable. Reuse requires current repository permission, the
same nonempty log (SHA-256), a successful exit, all required stages passing and
positive counts for all required suites. Timeouts and missing proof cannot pass.
Lockkeeper observations go only to LandingWatch and never grant a direct launch.
