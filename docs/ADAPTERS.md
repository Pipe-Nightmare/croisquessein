# Adapters

Every external command Croisquessein runs sits behind an adapter with a fixture double
([SPEC.md → Integration](../SPEC.md#integration)), so the app builds and tests from a fresh clone with no provider
account and none of the maintainer's scripts. This file holds one section per adapter: the command it runs, what it
passes in and what it reads back. A slice that adds an adapter adds its section here.

## Processes and time

Every command goes through a `ProcessRunner` (`Sources/CroisquesseinKit/Process/ProcessRunner.swift`), and every
timer reads a `CroisquesseinClock` (`Sources/CroisquesseinKit/Time/CroisquesseinClock.swift`). Code takes both as
parameters; nothing calls `Process`, `Date()` or `Task.sleep` directly.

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
| **Search path** | Settings → Command-line tools → CLI search path, stored as a JSON array under `cli.searchPath` in the `settings` table. With no row it is `~/.local/bin:/opt/homebrew/bin:/usr/local/bin`; a stored empty path finds nothing |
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

**Source.** Settings → Config source names a folder and, inside it, the shared rules file (default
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
