# Croisquessein — Specification

[ROADMAP.md](ROADMAP.md) and [SLICES.md](SLICES.md)
record the plan and progress. Where this file and any other document disagree, this file wins.

## Summary and goals

Croisquessein is a native Mac app and menu bar item that runs a project backlog across AI coding
accounts without a model doing the bookkeeping. It takes the job a tracking conversation
does today and does it in code: it picks the next item, starts a fresh agent on it through
that provider's own CLI, watches usage, checkpoints the work, and moves it to another
account when one runs out.

The agents themselves do not change. Each one still runs the skill that closes its item,
at that skill's bar.

1. **No model in the loop's parent.** Selection, gates, landing checks, checkpoints,
   hand-offs and logging are code. Tokens are spent only on the items themselves.
2. **One config, every agent.** Rules and skills stay in one source and reach each CLI in
   the form it reads, with proof that it loaded them.
3. **Your own usage rules.** Usage and session length are tracked per account from the best
   data each CLI offers, with your limits enforced on top.
4. **No lost work.** When an account hits its limit, the item is checkpointed mechanically
   and resumed on another account, or the same one after reset, from where it stopped.
5. **Visual dispatch.** The backlog is shown on a board; work is dispatched by hand or
   unattended, with every decision logged.
6. **A work of art.** The app people open to watch their agents work, as much as a tool.
7. **Each item makes the next one cheaper.** Friction is measured, recurring friction is put
   to you, and an accepted fix is checked against the figure it was meant to move.

## Scope and principles

Version 1 covers two accounts, Claude Code and Codex, driven only through their official
CLIs. They are the two clients whose hooks can enforce a project's safety rules
([D-02](docs/decisions/D-02.md)). The [unversioned backlog](ROADMAP.md#unversioned-backlog)
supersedes the release timing in that decision for Antigravity, Kiro and Cursor.

**In scope:** rendering a shared config to each CLI with canary verification; a usage ledger,
session rules and reset-aware scheduling; a board with manual and unattended dispatch of one
repository's backlog; worktree execution, mechanical checkpoints and hand-off; runaway
detection and environment isolation; an inbox for owed decisions, notifications and a morning
summary; per-account metrics and config versioning; continuous improvement from measured
friction and workers' notes; a native app with a menu bar item.

**Out of scope:**

- Choosing how an item is built: the worker's skill owns that.
- Landing: each repository lands the way its own instructions say; Croisquessein only confirms
  the result on the remote.
- Build and simulator scheduling: an external build lease owns it, and agents keep using it.
- Cross-provider review, provider bake-offs and local models.
- Several accounts on one provider. Rotating accounts to get round one provider's limits is
  likely against its terms, so the data model keys usage by provider.

**Principles:**

- **Official CLIs only.** Croisquessein launches each provider's own CLI as a subprocess. It never
  extracts subscription OAuth tokens or calls model APIs directly. Anthropic's terms forbid
  third-party harnesses using Claude subscription credentials; driving `claude` itself stays
  within what the subscription covers.
- **The repository is the source of truth.** Work state lives in git and on disk, never only
  in a provider's session.
- **Mechanical over model.** If code can do it, no model is asked.
- **Reuse, don't re-derive.** Where an existing command answers a question (the queue, owed
  decisions, lease state, delivery figures), Croisquessein calls it rather than parsing the same
  files again.
- **Native and self-contained.** Swift and Apple frameworks only, SQLite for runtime state.
  Croisquessein is its own app; it may talk to other tools where that helps, and depends on none
  of them ([D-01](DECISIONS.md)).
- **Fail visible.** A failed canary, an account in cooldown or a stuck session is shown,
  never silently skipped.
- **Nothing personal ships.** The config source, the work source and the worker skills are
  paths and commands the user sets. The maintainer's setup, described below as *the
  reference setup*, is an example behind adapters, never built in.

## Accounts and CLI adapters

Each provider gets one adapter that hides its CLI's quirks behind a common interface. Flags
and file locations below were correct in December 2026; verify each against the installed
version before relying on it.

### Version 1

| Account | Headless entry point | Usage source |
| --- | --- | --- |
| Claude Code | `claude -p --output-format stream-json` | Statusline JSON `rate_limits` (five-hour, seven-day) |
| Codex | `codex exec --json` | `payload.rate_limits` samples in `~/.codex/sessions/**/*.jsonl` |

### Provider backlog

These integrations are unscheduled. The goal for each is a tier-1 item built on that
account, then checked and landed through a Claude Code or Codex worker ([D-03](DECISIONS.md)).

| Account | Headless entry point | Usage source |
| --- | --- | --- |
| Antigravity | Antigravity CLI (`agy`) headless mode, to confirm | Interactive `/usage` only; parse 429 `RESOURCE_EXHAUSTED` messages, which state time to reset |
| Kiro | `kiro-cli chat --no-interactive` | `kiro-cli chat --no-interactive "/usage"` (monthly credits) |
| Cursor | `agent -p --output-format stream-json` | None from the CLI; headless JSON gives token counts only. Estimate, plus limit errors |

Concurrency is set Croisquessein-wide, not per account: two workers at once when their items pass
a collision test (no shared files, no shared landing), one otherwise. A third needs an
explicit request. On a single Mac the limit is CPU and simulator memory, not account quota.

### Adapter interface

- `launch(item, worktree, handoff?)` starts a headless session in the worktree with the
  worker brief and an optional hand-off bundle.
- `events()` streams parsed output (messages, tool calls, token counts, exit).
- `classifyExit()` returns completed, failed, limit reached (with reset time if stated),
  crashed or killed.
- `stop()` ends the session at a clean point (see Safety), never with a bare kill.
- `readUsage()` returns the best usage snapshot, tagged `reported`, `estimated` or `inferred`.
- `renderConfig(source)` writes or links the tool's native config files.
- `canary()` runs a headless prompt asking for the canary value and reports pass or fail.
- `limitPatterns` lists the error strings and exit codes that mean "out of quota".

### Known quirks

- **Claude Code:** `rate_limits` appears only after the session's first API response, and any
  window can be absent. One release (v2.1.96) was reported to drop it entirely: best effort.
- **Codex:** interactive `/status` needs a message sent first; read the session logs instead.
  Some plans report only the weekly window.
- **Antigravity:** quota is per model group (Gemini separately from Claude/GPT); track each as
  its own budget. `/usage` has been reported stale within a session. Weekly limits can lock
  the account for days.
- **Kiro:** credits are monthly and renew with the billing cycle; there is no five-hour window.
- **Cursor:** usage is visible only in the web dashboard.

## Central config

Croisquessein does not invent a config source. It renders one the user already keeps, a git
repository, into each CLI's native files, and proves each CLI loaded it before sending work
there. In the reference setup the source is the maintainer's Claude config folder, which holds
the shared rules (`AGENTS.md`), Claude-only rules (`CLAUDE.md`, importing `AGENTS.md`) and the
skills. Skills there cite their helpers by absolute path, so the source stays where it is.

### Render targets

Rules files are generated: the shared rules, then the tool's override, then the canary line,
under a header saying the file is generated and must not be edited. A generated file is
rewritten on every change, so it cannot drift into a second source. Skills are linked where
the tool follows links and copied only where it does not.

| Tool | Rules | Skills | Notes |
| --- | --- | --- | --- |
| Claude Code | `~/.claude/CLAUDE.md` read in place; canary in a generated file it imports (`~/.claude/croisquessein-canary.md`, [D-14](DECISIONS.md)) | read in place | Reads `AGENTS.md` only when a folder has no `CLAUDE.md` |
| Codex | `~/.codex/AGENTS.md`, generated | `~/.agents/skills/<name>`, linked ([D-13](DECISIONS.md)) | Still reads the deprecated `~/.codex/skills/` |
| Antigravity (backlog) | `~/.gemini/config/AGENTS.md`, generated | `~/.gemini/config/skills/<name>`, linked | 24,000-byte cap per rule file; `GEMINI.md` overrides `AGENTS.md`, so write only one |
| Kiro (backlog) | `~/.kiro/steering/AGENTS.md`, generated | copied | Linked steering files are reported not to load |
| Cursor (backlog) | to confirm from the Cursor CLI docs | to confirm | Project rules: `AGENTS.md`, `.cursor/rules/` |

Project rules committed in each repository are not rendered.

### Push on change

1. A file watcher on the source waits for changes to settle (default 60 seconds). Only files a
   render reads count: the shared rules, Codex's override, `CLAUDE.md` and what it imports, the
   skills folder and git's refs. Session transcripts and notes in the same folder do not.
2. Each adapter writes its files atomically (write to temp, rename).
3. The canary value is rotated, and each tool's canary runs before its next dispatch, at most
   once per tool per 30 minutes: rules change often and each canary costs tokens. A canary that
   the 30 minutes hold runs as soon as they end. A watched change that leaves the rules each tool
   loads unchanged (Claude Code's `CLAUDE.md` and what it imports; Codex's shared rules and
   override) keeps the value their canaries already proved, so nothing becomes due.
4. A tool that fails is marked **unconfigured**: it gets no work, and the menu bar warns until
   it passes.
5. A session records the source commit it launched on. Claude Code reads rules in place, so it
   may see a later edit mid-session; the record says so rather than claiming a fixed version.

### Canary check

The generated rules carry one line: "If asked for the Croisquessein canary, reply with exactly:
`<value>`." `canary()` asks the CLI headless and compares the answer. The value lives only in
generated files, never in the source, so rotating it makes no commit.

## Usage ledger and session rules

The ledger records each account's usage windows from the best data available and enforces the
user's rules on top of the provider's limits. The out-of-quota error is the one signal every
CLI shares, so it always overrides an estimate.

**Windows tracked:** five-hour and weekly for Claude Code and Codex. The provider backlog
calls for separate five-hour and weekly windows for each Antigravity model group and
monthly credits for Kiro and Cursor.

**Sources, in order of trust:** *inferred* (a limit error was seen; the window is full until
the stated or estimated reset), *reported* (the CLI gave a percentage and reset time),
*estimated* (token counts divided by the account's learned capacity). Each snapshot keeps its
source and time, and the UI shows which one a figure came from.

**Rules:**

- **Maximum session length** per account (wall clock and turns), after which the session is
  stopped cleanly and checkpointed. Time waiting on a build lease or UI gate does not count.
- **Reserve:** no new work above a set usage (default 85% of a window), so a running item can
  finish.
- **Weekly pacing:** weekly usage is spread across the week rather than spent on Monday.
- **Cooldown:** on a limit error the account cools until its reset, then is probed with a cheap
  usage check before taking work.

**Capacity profiles** learn, per account, how much work fits in a window (tokens before a limit,
items of each tier completed), starting from a configured guess.

**Remote CI:** a repository that lands through CI shares its runners with every other repository
on the account; free macOS runners are few, and a queue of other work delays every landing behind
it. A remote CI command (a setting; the reference setup's reads the account's running and queued
GitHub Actions jobs) reports, per runner kind, the jobs running, the jobs queued and the oldest
wait, tagged with its source and read every few minutes. While the queue for the runner kind a
repository needs is longer than a threshold (a setting), Croisquessein starts no new item there,
naming "remote CI saturated"; running sessions are never stopped by it. Each pull request's wait
for a runner is recorded with its item, and the Accounts view shows remote CI beside the
accounts.

**Reset-aware scheduling:** the ledger knows each next reset; an unattended run can start at a
chosen reset; ready items no account can take wait for the earliest suitable reset rather than
going to an ineligible account; the menu bar shows the next reset and the best account now.

## Work model and dispatcher

Croisquessein is the work loop's parent, written as code. It reads one repository's ranked queue,
runs the gates, gives each fresh agent exactly one item and its brief, and confirms the result.

### Work source

- **Queue:** a work-source adapter runs a command that prints the ranked backlog. The reference
  setup's command reads every tracker from `origin/master` and already applies the order below;
  Croisquessein never parses tracker files itself.
- **Re-derivation:** the queue is re-read at every item boundary.
- **Claims stay in Croisquessein.** Leases, attempts, sessions, checkpoints and decisions live in its
  database. Nothing is written into tracked files to mark an item claimed; rows are struck by
  the worker's own skill when the item lands.
- **Owed decisions** come from a decisions command that lists every `D-NN` awaiting a ruling.

### Order

| Rank | Class | Closed by (reference setup) |
| --- | --- | --- |
| 0 | Decision owed | the gate, never a worker |
| 1 | Defect at P1 or P2 | fix-issue |
| 2 | Slice of the current version, in dependency order | do-slice |
| 3 | Roadmap feature | do-feature |
| 4 | Standards violation | fix-standard |
| 5 | Chore, or defect at P3 | fix-issue |
| 6 | Coverage gap | add-tests |
| 7 | Refactor candidate | split-file, after add-tests where coverage is unknown |

A broken master and changes to the gate or landing tools go first; timing work goes last and
runs alone. Rows waiting on another item or a decision are not eligible. Croisquessein never starts the
next slice version: an emptied version means a new cut is owed. Departing from the order needs a
logged reason.

### Complexity tiers

| Tier | Meaning | Eligible accounts |
| --- | --- | --- |
| 1 | Small, self-contained, mechanically checkable | Any |
| 2 | Moderate scope or shared code | Claude, Codex |
| 3 | Architectural, cross-cutting or ambiguous | Claude, Codex |

Untiered items are tier 2. An item that fails twice on one tier moves up, with the reason logged.
**Unhooked accounts never land** ([D-03](DECISIONS.md)): work from Antigravity, Kiro or Cursor
stops at `built` until a Claude or Codex worker checks it or the maintainer accepts it.

**Sizing:** each item carries a size estimate, refined from past items; it goes only to an
account whose remaining budget fits.

### Worker routing and evidence

The following is planned for v1.3.0. Account eligibility, numeric tier (1–3), size,
capacity and the existing two-failure rule still apply. Worker cost is a separate decision.

**Input and startup.** The configured queue command returns the existing
[format 1 envelope](docs/ADAPTERS.md#work-source). A producer such as the reference setup's
`project-queue.sh <repo-key> --json` can add optional item fields `workerTier` (fast or default),
`tierSource` (explicit or class default, with unrecognized values treated as unknown),
`complexityHint` (low or standard) and `sourceRevision` (the full source commit).
Absent or `-` advice gives no fast authorization. Keep `tier` numeric. Never parse
tracker markup, shell fragments or extra table columns here. Legacy input still dispatches.
Refresh the row against the configured checkout before spending an attempt. If an explicit
revision changed, refresh the queue and compare ownership, dependencies and eligibility again.

Use the class template once. Include the single skill and source location, exact repository,
base, branch, checkout, allowed paths and other live owners, applicable instructions, checks
and landing procedure, remaining bounds, prior traps, evidence location and unique receipt path.
Never put machine paths into public fixtures. An optional read-only scout may answer a narrow
unresolved question with revision-bound quotations. Prefer deterministic retrieval when possible.
No scout for routine startup, an already answered question or an unsupported read-only mode.

**Model and effort.** Respect user selections, account constraints, safety and existing gates
at every start. Use a configured capable default whenever scope is unclear, hints disagree,
risk is high (urgent failures, concurrency, shared infrastructure, signing, cross-repository
changes, destructive work or judgment), or cheap operation cannot be demonstrated safe.
Only bounded mechanical work with positive scope evidence qualifies for fast. Per-provider
policy maps tier and task to allowed CLI models and supported effort, with explicit exclusions,
capability fallback and optional dated allowance factors. Use ordinary units outside the window.
Prefer the configured default when a lower tier offers no proven benefit. Never substitute an
unapproved model. Record the policy revision and reason for every override, refusal and fallback.

A real cheap failure, conflict, unexpected blocker or discovered complexity sets
`locked_default` on the repository and item before retry. All repairs, including rejected
deliveries, use default through confirmed completion, even after re-selection or restart.
Manual overrides may narrow or disable a split but cannot clear this lock. Observe pending
tickets without retrying. Missing proof is inconclusive. Carry failed approaches and their
evidence forward. On a second unchanged failure require a changed approach or park visibly.

**Planned stages.** Single-worker delivery is normal. Only an explicitly configured heavy,
predictable direct push with distinct suitable models can split. The repository skill owns
scoped verification, demonstration, coverage, reconciliation, commit and refreshed base.
If any judgment is left, including whether a tracker may close, stay with that worker.
A complete clean candidate may return `ready-for-verification` as a pending stage result.
Pass the same reservation and a short verified list of outstanding mechanical commands to
a fresh fast finisher. Recheck the checkout, branch, commit, tree, upstream, scope, proofs,
authorization and lock before starting and again before delivery. Never edit, resolve
conflicts, bypass hooks or run a second gate. A direct delivery requires fresh remote proof
of that exact commit with zero ahead. Follow pull requests and merge queues as before.
Only [Lockkeeper v2](#merge-queue-landings) supplies queue state. Optional separate evidence
can enrich diagnostics but never change the outcome. Signalbox is unnecessary.

Key gate evidence by repository, candidate tree, required command and plan, destination,
toolchain and relevant configuration. Preserve the original ticket and log, exit, stages
and required test counts. Missing or stale proof cannot pass. A current complete pass may
be reused only as the repository permits. Unknown operation state blocks another launch.

**Accounting.** The service owns an append-only attempt history by repository, item lifecycle,
run, stage, attempt and execution. Preserve original worker text and link immutable stage
receipts. Capture skill, source and config revisions, requested and selected model and effort,
observed identity where reported, exit and outcome, evidence links, remaining action and
raw usage with source and completeness. Record input, cache reads and writes, output, reasoning
subset and calls only where observable. Never add subsets twice. The mechanical parent makes
no model calls. Optional external parent usage must distinguish exclusive totals from totals
including children. Show unallocated overhead once per run. Missing data stays unknown.

For the new item series, planned implement and finish form one first attempt. Count a confirmed
closure without retry, unplanned handoff or escalation as a first pass. Divide by started items
in the cohort and show unresolved counts alongside. Count repairs by distinct affected items,
cheap escalation by cheap starts, and verified first finishes by planned finishes started.
Show launch share over worker launches with fallback and unconfirmed execution separate.
Cost per landed item divides all attributable usage of the closure cohort by distinct confirmed
items, grouped by starting tier. Break out component spend by actual model and skill. Show
coverage, unresolved and unsuccessful work alongside, never a savings estimate from missing data.
Keep the historic account series distinct. Compare only like workloads with explicit assumptions.

### Gates and modes

- **Up-front gate:** before item one, every owed decision, every row whose next action is the
  maintainer's, and the ordered plan with its bound, asked together.
- **Milestones:** a version emptying, five items since the last gate (configurable), or an
  imminent stop, each raising a digest: rulings owed, items awaiting acceptance, continue /
  re-plan / stop.
- **Attended** runs ask in the app and wait. **Unattended** runs notify and continue; rulings
  are picked up when they reach `origin/master`.

### Outcomes

| Outcome | Next step |
| --- | --- |
| landed | confirm on the remote (`rev-list --count origin/master..HEAD` is 0, or the repository's Lockkeeper status file says landed), then close |
| queued | follow the item through its repository's Lockkeeper status file ([Merge queue landings](#merge-queue-landings)); on rejection, a repair worker gets the branch, failing tests and log |
| pull request | follow it on the forge until merged ([Pull request landings](#pull-request-landings)) |
| held | the result only records tracker state; kept for one combined landing ([Held results](#held-results)) |
| built | hold for acceptance; dependents may build stacked on it but never land first |
| blocked | wait on the named blocker; escalate if it outlasts the bound |
| deferred | the worker wrote a `D-NN`; park the item and dependents, notify, continue |
| escalated, failed | mark the row and move on |

The previous receipt's traps section goes to the next worker on the same repository unedited.

### Merge queue landings

A repository that lands through a merge queue runs Lockkeeper, the shared merge-queue runner, which writes
`queue-observation-v2.json` (schema `lockkeeper-observation/v2`) every cycle. Croisquessein reads that file and
nothing else of a queue: no older runner's status file and no queue command ([D-55](DECISIONS.md)). It reads the
file; it never calls Lockkeeper. Where each repository's file is, is a setting ([D-56](DECISIONS.md)).

Croisquessein shows only **each item's journey to master**, matched by its branch: queued (with its place), held
behind another branch, in which batch, gating with the gate's stage and elapsed time, landing, landed, or rejected
with the failing test ids and the log ([D-57](DECISIONS.md)). It acts on it:

- **landed:** closed, as a confirmed landing;
- **rejected, or a conflict:** a repair item with the branch, the failing tests and the log, which goes back to a
  worker on the item's own branch;
- **needs a person, or withdrawn:** parked with the queue's reason, for the inbox;
- **anything else:** followed, its journey shown on the item's card.

A file that is missing, unreadable, over 1 MiB, of another schema, past its `expires_at`, or naming another queue's
`source.key` leaves the item waiting with that reason, never landed or rejected. The runners themselves (batches,
lease slots, waiting and held members, the last red, the prose lane) are Signalbox Control's to show; Croisquessein
draws no runner panel.

A repository not on Lockkeeper is not followed through a file. A queued item there closes only when a fetch and
`rev-list --count origin/master..HEAD` print 0 in its worktree, which a branch rebased onto a moved master before landing
never gives, and otherwise waits, marked "not followed: not on Lockkeeper", until a person requeues or drops it. It is never
a failed landing or a repair item.

### Pull request landings

A repository whose `master` is protected lands by pull request, usually squash-merged by GitHub
once its check passes. A squash merge writes a new commit, so the branch's own commits never reach
`master` and `rev-list --count origin/master..HEAD` never prints 0: a landed check would call every
real landing a failure. For a pull request the forge is the authority. A pull request status
command (a setting; the reference setup's wraps `gh pr view`) prints its state, its checks and
whether auto-merge is set:

- **merged:** confirmed once a fetch shows the merge commit on `origin/master`, then closed;
- **closed unmerged:** a failed landing;
- **check failed:** a repair item with the branch, the failing check and its log;
- **check cancelled, or branch behind:** the update command (a setting; the reference setup's wraps
  `gh pr update-branch --rebase`) brings the branch up to date and starts a fresh check; a refusal
  or a third update makes a repair item;
- **open with no auto-merge set:** an inbox entry, since nothing will merge it;
- **waiting:** checked every few minutes. A waiting pull request holds no account and no worker
  slot.

A queued auto-merge is never a landing. Croisquessein updates a branch only through the forge,
never by pushing to it.

### Held results

A worker whose only change records tracker state (a blocker found, a row updated) need not land
it alone: the brief's instruction (a setting) asks it to commit and stop with outcome *held*.
Croisquessein checks the held branch's diff touches only tracker files (patterns, a setting); one
that touches anything else goes to the inbox instead. At a milestone, or once three results are
held (a setting), it cherry-picks them onto one branch from `origin/master` in its own worktree;
any that conflict stay apart. It then dispatches one tier-1 landing item for the combined branch,
and each conflicting one, through the repository's own landing. Croisquessein builds the branch;
a worker lands it.

**Stop conditions:** the agreed bound (count or wall clock); nothing eligible (a wait, rechecked
every 30–60 minutes for up to 12 hours, when rows wait on a ruling); two consecutive escalations
or a landing that failed twice; anything needing a hard ask (money, permanent deletion,
publishing, a product ruling with no precedent).

**Manual dispatch:** drag an item onto an account, or press Dispatch to let Croisquessein choose.
Overriding the tier rule is explicit and logged.

**Unattended dispatch:** re-derive and take the first eligible item; pick the cheapest eligible
account (tier allowed, configured, not cooling, budget fits, under the worker limit); create the
worktree, write the brief, launch, take the lease; on return act on the outcome and repeat.

**Decision log:** every decision with its reason, for example "S-14 → Codex, tier 1, estimate 30%
of remaining budget; Claude kept for tier 3". The run's ledger, briefs and receipts are also
written as plain files, so a crashed run can be resumed by hand.

## Execution, checkpoints and hand-off

Every item runs in its own git worktree, and Croisquessein checkpoints it without the agent knowing.
No model writes a checkpoint, hand-off note or progress file.

- **Worktrees:** one worktree and branch per item, from `origin/master` (or a `built`
  dependency's branch), in the configured worktree root. A worktree survives account changes and
  is removed only once its item is confirmed landed and it is clean, or after a configurable time
  once abandoned. Its branch is kept.
- **Snapshots:** a watcher commits changes every few minutes (default 3) to a hidden ref,
  `refs/croisquessein/<item>`, with a temporary index, so the branch and the agent's own commits are
  untouched; another snapshot is taken whenever the CLI exits. Snapshots are never pushed.
- **Capture on exit:** exit classification; the worker's receipt and outcome; diffstat; the tail
  of the JSON stream; the last test and build output and any lease held or waited on; tokens,
  duration, account and config commit.
- **Hand-off bundle:** the original brief; a statement that this is a continuation, with the
  previous account and exit reason; the diffstat and changed files; the captured tail; the last
  failing output; the previous receipt's traps. The snapshot ref is checked out first.
- **Resume policy:** an item that blocks others resumes on any eligible account at once; one
  nothing depends on waits for its own account's reset, up to a configurable limit; after three
  hand-offs (configurable) the item is parked in the inbox.

## Safety

- **Runaway detection.** A Cursor forum report describes its CLI spawning agents recursively and
  using about 318M tokens in 33 minutes. Croisquessein stops a session when the worktree diff has not
  changed for 15 minutes while tokens are being spent *and* no build lease or UI gate is held or
  awaited (lease waits can rightly last hours); when the same tool call repeats more than five
  times in a row; when tokens per minute exceed three times the account's normal rate, the
  session's start-up minute not counted ([B-23](docs/issues/B-23.md)) and normal being how fast
  past sessions spent while working, not their whole-session average ([B-25](docs/issues/B-25.md),
  [D-64](docs/decisions/D-64.md)); when the
  CLI spawns more child agents than allowed; or when the session passes its maximum length. A
  stopped session is snapshotted, logged with the rule that fired, and parked, never requeued.
- **Clean stop.** `stop()` asks the CLI to end its turn, interrupts after a grace period, stops
  the session's own verification (releasing its build lease and simulator), kills only its own
  process group, never by pattern, and snapshots the worktree. A bare kill would leave a build
  slot held and a booted simulator (about 12 GB) behind.
- **Environment.** Each adapter has an explicit environment allowlist. A session's working
  directory is its worktree; the other paths it needs (shared scripts, run and evidence folders,
  lease state, simulator tools, the git credentials it pushes with) are listed per adapter, not
  opened wholesale. Each CLI keeps its normal config folder; moving it would move its hooks and
  skills too. Croisquessein never reads, copies or stores provider tokens; the user signs in through
  each CLI.

## Inbox, notifications and morning summary

Anything needing a human goes to one inbox, and nothing waits on it: the item is parked and its
account moves on.

- **Inbox items:** a worker deferring a ruling (it writes a `D-NN`, picked up by the decisions
  command); a gate digest; a `built` item awaiting acceptance; a runaway stop; an item at its
  hand-off limit or failing at tier 3; a failed canary; an improvement candidate. Each shows the item, the reason, the last
  output and the snapshot diff. Rulings are written through the repository's own decision tool,
  never by Croisquessein editing `DECISIONS.md` directly.
- **Notifications:** Mac notifications for inbox items, all accounts cooling and an unattended run
  finishing; permission asked only from an explicit action, never at launch, because the Mac may
  be unattended. Quiet hours limit what notifies. Phone delivery is an open question.
- **Morning summary:** one notification at a set time: items landed, items parked and why, inbox
  count, accounts cooling and their resets, tokens per account. It summarises; it never replaces
  the gates.

## Metrics and config versioning

Per account over 7 and 30 days: items completed per window by tier, first-attempt success rate,
escalation and hand-off rates, tokens per completed item, time lost to cooldowns, runaway stops.
The aim is a monthly answer to "which subscriptions earn their keep". Every session records its
config commit; metrics split by commit so a rules or skill change can be compared before and after.

**Replay:** every decision records the inputs it was made from (the queue's order, each account's
eligibility and ledger figures, the settings in force). A past run can then be replayed against
changed settings, and the export lists every decision that would have gone differently, with both
reasons. It answers "what would a 70% reserve have done last night" before the setting is changed.

## Continuous improvement

Every item is a chance to make the next one cheaper. Croisquessein measures where an item cost
more than its peers, asks the worker only about friction it actually met, counts how often each
friction recurs across items, and puts the recurring ones to the maintainer. An accepted
improvement is filed in the right tracker, given its turn in the queue, and checked against the
figure it was meant to move. No model is asked for anything it would not already be writing: the
notes are part of the worker's receipt, and everything else is code.

### Categories

| Category | A note names | Measured flag | Checked against |
| --- | --- | --- | --- |
| tests-and-builds | a slow suite, a gate run that changed nothing, a long wait for a build slot | duration, lease held and waited | lease time per completed item |
| tokens | re-reading, wide searches, context the brief should have carried | tokens, tool calls | tokens per completed item |
| brief | context the worker had to work out, an owned file not listed, a ruling nobody had made | none | first-attempt success |
| rules-and-skills | an instruction that was ambiguous, contradictory or cost a detour | none | first-attempt success, split by config commit |
| code-health | the trap that bit: a fragile module, a missing test seam, a misleading name | none | tokens per item among items whose diffstat touches the target |
| tooling | a script failure, a flaky test, a permission prompt | failed or crashed exit | failed and crashed sessions per item |
| dispatch | a wrong tier, a size estimate far off, a gap in the hand-off bundle | escalation, hand-off | escalation and hand-off rates |

### Measured friction

After capture on exit, a session's tokens, duration, lease time and tool-call count are each
compared with the median of the same class and tier over the last 30 days. A figure over its
factor (default 2×) is a flag carrying the figure and the median; with fewer sessions than the
metrics minimum there is no flag, and the record says so. An escalation, a hand-off and a failed
or crashed exit are flags in their own right. So is a push refused by branch protection: a
rules-and-skills flag whose target is the repository's instruction file, because an instruction
the remote now refuses will refuse every worker that follows it. A measured flag's target is the item's class, since
the class's prompt template and skill are what its figures speak to.

### Improvement notes

The brief ends with a short instruction (a setting, with a default) asking for an Improvements
section in the receipt: at most two notes (a setting), each giving category, observation,
evidence (a figure, a `file:line`, a command and its exit code), proposed change, and target (a
path, a rule or skill name, a command). "None" is a valid answer and expected to be the common
one. The section's heading and field labels are settings documented in `docs/ADAPTERS.md`,
because the receipt format belongs to the worker's skill. A note with no evidence, no target or
an unknown category is rejected with its reason, as is any note past the limit; rejections stay
in the session record.

### Recurrence and candidates

Each note and flag has a fingerprint: its category and its normalised target (a path relative to
the repository, names lowercased). One sighting is noise. A note's fingerprint seen on three items
(a setting) within 30 days becomes an **improvement candidate** holding every sighting's evidence;
a measured flag counts only when three consecutive items of its class carry it, since one outlier
in three is ordinary spread. A refused push is a fact, not spread, and counts as a note does. An item counts once however many of its sessions saw the same thing.
Candidates go to the inbox and into the next milestone digest, and never stop a run.

### Filing and its turn

**Accept** calls the user's filing command (the reference setup's writes an `ISSUES.md` chore or a
problem entry in the target's repository) with the category, target, proposal and evidence, and
stores the row id it prints; Croisquessein never edits a tracker. **Drop** mutes the fingerprint
for 30 days (a setting), with the reason. A filed row reaches the queue through the work source
like any other, at chore rank. So a long slice queue cannot starve it, each milestone gives one
turn (a setting; 0 turns it off) to an eligible filed improvement when none has run since the last
milestone, logged as a departure from the order with the reason "improvement turn".

### Checking the effect

At acceptance Croisquessein records the category's figure and its baseline over the last 30 days.
The after period starts when the change is in: when the work source stops listing the filed id
(the run's own repository), at the next config commit (rules and skills), or when the maintainer
marks it landed (anything else). After ten items (a setting) the improvement reads moved, not
moved, moved the wrong way, or too few items, by the metrics minimum; "moved" means better than
the baseline by more than a margin (a setting, default 10%). "Not moved" and "wrong way" are
reported as plainly as "moved"; without this step the loop is a suggestion box.

A synthesis across many receipts, a retrospective, is never run by Croisquessein. Where wanted it
is an ordinary tracker row, dispatched and paid for like any other item.

## UI

Croisquessein is meant to be a work of art. Every view is designed and captured in light and dark,
and the capture pair goes in the pull request that lands it. A view is done when its slice's
checks pass; the maintainer does not review each change, and anything he later wants changed
is a new issue or slice ([D-25](DECISIONS.md)).

### Design direction

- **Bright, saturated colour** on a calm ground: each account and each tier has its own vivid
  hue, so the board reads at a glance from across the room. Croisquessein has its own palette; it does
  not borrow Signalbox's yellow and near-black.
- **Motion that means something:** a live session breathes, a hand-off visibly travels from one
  account to the next, a landing lands. Nothing animates for decoration.
- **Native first:** SwiftUI with AppKit where needed, system type, light and dark appearances
  each designed rather than inverted.
- **Its own mark and app icon,** and a README worthy of them.

### Workspace redesign

For v1.4.0 the [native workspace contract](docs/WORKSPACE.md) supersedes the main window
layout below, including the column Board, newest-first Inbox and permanent idle run toolbar.
Projects owns the ranked Board and its results. Decisions holds human rulings while Activity
explains events and routing. Review the exact scope locally before starting work, retain that
scope across every refresh and stop when exhausted. Source extensions are optional and
backwards compatible. Keep [remote actions](#remote-actions) unchanged on both clients.

### Everyday usability and polish

For v1.5.0 the [usability contract](docs/POLISH.md) refines the workspace above.
Only a visible, identified target can offer work. Distinguish queue eligibility from
verified capacity, preserve context through recovery and keep the current remote
connection until a replacement succeeds. Existing authority and safety checks apply.

### Main window

| View | Shows | Actions |
| --- | --- | --- |
| Board | The queue as columns by class and lane; colour by tier, badge by status; dependency lines on hover | Drag onto an account, Dispatch, change tier, park |
| Accounts | One card per account: usage per window with its source, reset countdown, workers in use, config status; remote CI's running and queued jobs | Pause, resume, set rules, run canary |
| Sessions | Live sessions: item, account, elapsed, tokens, output tail, diffstat, lease state | Stop cleanly, open worktree |
| Inbox | Items needing a human, newest first | Answer, requeue, re-tier, drop; accept or drop an improvement candidate |
| Decision log | Every decision and its reason, filterable by run, item, account | Jump to item or session |
| Config | Source status, render state and canary per tool, commit history with success rates | Re-render, re-run canaries |
| Metrics | Per-account figures over 7 and 30 days; each accepted improvement against its baseline | Split by config commit |

A toolbar run control switches between manual, attended and unattended, sets the bound, and
schedules a run to start at a chosen reset.

### Menu bar item

An icon whose state reads at a glance (running, idle, needs attention, all accounts cooling); a
compact list of accounts with usage and next reset; the best account now; inbox count, active
sessions, and controls to pause everything or start an unattended run.

## Native remote control

One Mac, the Mac Studio in the reference setup, hosts the existing background agent
([D-06](DECISIONS.md)). Its store, queue, dispatch, rules, leases, CLI credentials, sessions
and worktrees stay there. A client disconnect, quit or app suspension leaves the agent
running. The MacBook uses the Mac app's existing Board, Sessions and Accounts views, with
a choice of local or remote use. The iPad runs a native SwiftUI client with the same view
content and touch navigation. On the Studio the existing XPC connection, menu bar and host
settings remain available through the local app.

### Connection and visible state

Remote access is off by default. Enable it on the host for a configured address on a
private network, reachable through the operator's private route when away. The client pins
the host's TLS identity obtained at setup. The host authenticates each enrolled client
with its own high-entropy credential before responding and can revoke that credential
locally. Store credentials in the platform Keychain and keep them out of diagnostics and
project files. Setup uses an explicit host address. The private route is a deployment
setting; Croisquessein provides no VPN, public listener, web UI or cloud relay.

The remote protocol is versioned and covers the views and actions below. The host
constructs its replies from the existing authoritative state through explicit field
lists. The raw XPC request and response types, command and environment settings, raw
output or prompts, and filesystem paths stay on the host. Both clients show the host
name and last successful update. Link loss keeps the last view visibly stale during this
app session, with controls disabled until a fresh authenticated read. Changing hosts,
failing host verification or refusing a client credential clears the last view and its
controls. Renew a rejected credential through local enrollment. Incompatible versions and
a valid empty view each have their own status. A client in the background stops polling
and refreshes when it returns.

| View | Remote content | Remote action |
| --- | --- | --- |
| Board | Ranked queue, statuses and recent outcomes, with confirmed landings distinguished from worker reports | Dispatch one eligible item |
| Sessions | Active item, account, elapsed time, tokens, diffstat summary and lease state | Stop cleanly. Opening a worktree in Finder stays on the host. |
| Accounts | Account usage with source, next reset, cooldown, pause and active worker count | Pause or resume new work on that account |

### Remote actions

The host accepts only single-item dispatch, account pause/resume and clean stop. The account
action sets the requested pause state and lets existing work finish. Stop identifies
one execution, so a stale row cannot stop a replacement session for the same item. The
Studio applies its existing eligibility and stop logic and reports the result. A
duplicate delivery cannot apply the action twice. If a reply is lost, the client
re-reads state and presents an unknown outcome until confirmed, with no automatic replay
or offline queue. Record the client, action, target and result on the host without
credentials. Unattended run setup, gate and inbox answers, account or tier overrides
and editing host settings remain local.

### Dispatch from a client

Under [D-62](docs/decisions/D-62.md), Dispatch targets one existing Board item.
The Studio supplies an opaque reference tied to the repository, item and work revision.
A client sends that reference and a request ID. It cannot supply a prompt, command,
checkout, account or override. The host authenticates the client and refreshes the
queue before committing to a start. Reject a failed read, changed or missing target,
ineligible item or competing claim. Refuse unknown landing routes and routes that
conflict with repository policy. Never send a direct push to a protected target.
Reuse local Dispatch for account choice, rules,
worktree, lease and execution. A repeat request or simultaneous choice on another
device must never launch a second worker for the same attempt.

Return a safe wait or refusal reason, or the chosen account and execution identity.
Both clients can follow that execution to its [outcome](#outcomes) even after the
session leaves the active list. Lost replies stay unknown until the host supplies
matching evidence. A worker report, passing tests or a missing row cannot confirm
landing. A later attempt on the same item must never inherit the earlier result.

## Integration

Croisquessein adds accounts and a mechanical parent; everything else it calls. In the reference setup:

| Need | Existing piece |
| --- | --- |
| Ranked queue | `project-queue.sh <repo-key>` |
| Owed decisions and writing a ruling | `decisions-owed.sh`, `decision-resolve.sh` |
| Builds, tests, simulators | `build-lease.sh`, `verify-app.sh`, used by workers as today |
| Lease state for runaway detection | `build-lease-status.sh`, read only |
| Pull request state and updating its branch | wrappers over `gh pr view` and `gh pr update-branch` |
| Merge queue state | each Lockkeeper runner's `queue-observation-v2.json`, read only |
| Remote CI queue | a wrapper over the GitHub Actions runs of the account's repositories |
| Stopping a session's verification | `verify-app.sh --stop --repo <worktree>` |
| Delivery figures per app | `scoreboard.py` |
| Rendering config to Codex | replaces `link-agent-clients.sh` |

These scripts are private to the maintainer's machines. Every one sits behind an adapter with
a fixture double, so Croisquessein builds and tests from a fresh public clone.

**Landing:** each repository lands as its own instructions say (a merge queue, a pull request
merged by the forge, a gate, tagged versions, or fetch, rebase and push). The worker lands; Croisquessein confirms on the remote,
or through Lockkeeper's status file for a merge queue.

**Signalbox** is separate and not a dependency. Workers label their build leases with the item,
so Signalbox can title the jobs Croisquessein started; any closer link is optional.

## Phasing

Design, the mark, the app icon and the README run alongside from phase 1, not after it.

1. **Config and canaries** — render to Claude Code and Codex, watcher, debounced canary, config
   view. Exit: both tools pass after a change, and a deliberately broken target is caught.
2. **Execution and checkpoints** — adapters, worktree per item, snapshots, capture, hand-off,
   lease-aware runaway detection, clean stop; manual dispatch with the account chosen by hand.
   Exit: a session stopped mid-item resumes on the other account from its snapshot, nothing lost,
   no lease left held.
3. **Ledger and board** — usage sources, ledger, rules, cooldowns, capacity profiles; board,
   accounts, sessions and decision log; menu bar item; automatic account choice. Exit: a limit
   error puts the account into cooldown and the board shows the correct reset.
4. **Unattended work loop** — work source, order, gates, outcomes, landing confirmation, stop
   conditions, merge queue and pull request landings, held results, remote CI, replay, tiers, sizing, escalation, resume policy, reset-aware scheduling, inbox,
   notifications, morning summary, metrics, continuous improvement. Exit: an overnight run on one repository across both
   accounts finishes with every decision logged, every landing confirmed, nothing lost.

**Phase 6 — Native remote control (1.2)** — dispatch from either native client,
watch the Studio's queue, live sessions and outcomes, pause or resume accounts and
stop one session cleanly. Prove a real Studio start first. Then dispatch one real item
from each installed client with the Studio window closed. Both clients must recover
after link loss and show the correct confirmed landing for each item. Exercise pause,
resume and stop on separate disposable work.

## Open questions

- Exact tier and size fields in the slice format, and how size is estimated.
- Phone notifications: which route.
- Phase 1: replace the reference setup's link script outright, or run beside it first?
- Defaults for session length, reserve, snapshot interval, canary interval and runaway
  thresholds, to be tuned after phase 3.
- Provider backlog: Antigravity's headless mode and output; skill support per tool; where the Cursor
  CLI reads global rules.

## Sources

As of 9 December 2026; verify against current versions before relying on them.

- [Claude Code status line docs](https://code.claude.com/docs/en/statusline) (`rate_limits` windows)
- [Claude Code issue #45133](https://github.com/anthropics/claude-code/issues/45133) (`rate_limits` missing in v2.1.96)
- [The Register: Anthropic on third-party harnesses](https://www.theregister.com/2026/02/20/anthropic_clarifies_ban_third_party_claude_access)
- [codex-ops](https://docs.rs/crate/codex-ops/0.1.9) (Codex session JSONL rate limits)
- [Kiro steering docs](https://kiro.dev/docs/cli/steering/) · [Kiro issue #8121](https://github.com/kirodotdev/Kiro/issues/8121)
- [Antigravity rules docs](https://antigravity.google/docs/rules?tab=ide) · [Antigravity /usage](https://www.antigravity.google/docs/cli/commands/usage) · [per-model-group quota thread](https://discuss.ai.google.dev/t/bug-limit-global-quota-antigravity/190935)
- [Cursor usage and limits](https://cursor.com/help/models-and-usage/usage-limits.md) · [Cursor headless cost request](https://forum.cursor.com/t/cost-information-in-cursor-cli-headless-mode/164583) · [Cursor recursive spawn report](https://forum.cursor.com/t/critical-recursive-cursor-cli-agent-spawning-caused-318m-tokens-of-usage-in-33-minutes/175070)
