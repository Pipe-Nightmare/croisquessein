# Croisquessein — Slices

These ninety-seven slices build v1.0.0 — Claude and Codex, unattended: phases 1 to 4 of
[SPEC.md](SPEC.md#phasing) for the two hooked accounts ([D-02](DECISIONS.md)). The stream stops with the app built:
an unattended run works one repository's backlog across Claude Code and Codex, checkpoints and hands work between
them, stops runaways, keeps its own usage rules, and shows all of it on a designed board, with an inbox, notifications
and metrics; recurring friction is raised as improvements, each checked against the figure it meant to move; landings by pull
request are followed to the merge, remote CI is respected, tracker-only results land together, and a past run can be
replayed against new settings. No slice releases, notarises or uploads anything. Spec: [`SPEC.md`](SPEC.md), which wins where this file
contradicts it. Roadmap: [`ROADMAP.md`](ROADMAP.md); feature coverage: [`ROADMAP-LINKS.md`](ROADMAP-LINKS.md);
ownership, order and the slices ready now: [`LANES.md`](LANES.md).

The v1.2.0 cut adds the native clients and Studio connection described in [the spec](SPEC.md#native-remote-control).

Every path below is proposed by the slice that creates it until that slice lands, and binding on the slices after it.
S-01 lays the shape: one Swift package at the root (`CroisquesseinKit` for the engine, which never imports SwiftUI;
`CroisquesseinUI` for views; `CroisquesseinTestSupport` for test doubles; the `croisquessein-dev` tool) and a thin app in
`App/Croisquessein.xcodeproj` that composes them, plus the background agent [D-06](DECISIONS.md) calls for (S-10).

**Built from a fresh public clone.** Every test runs in `./test/run.sh` on GitHub's standard macOS runner with no
provider account, no real `claude` or `codex`, none of the maintainer's scripts and no `~/BuildDrive`. `git` and
Apple's tools are fine. Each external command sits behind an adapter protocol with a fixture double
([Integration](SPEC.md#integration)): fake CLIs and fake commands live in `Tests/Fixtures/bin/` (S-09), and each
command's contract is written down in `docs/ADAPTERS.md`. A check that needs a real CLI or a real machine is an
**acceptance note** at the end of the brief's Demonstrate, never part of `./test/run.sh`.

**Connected to the running app.** Until S-77 to S-93 were added on 2026-12-11, every engine part was put together only
inside test scenarios: the window drew an empty snapshot and the background agent held no dispatcher, ledger or work
source, so the built app could not start an item. S-77 to S-93 connect them. S-83 is the first point at which the
installed app can start real work, and what it waits on comes first in each lane ([LANES.md](LANES.md#the-way-to-a-usable-app)).

**Merge queues through Lockkeeper.** S-94 to S-97 were added on 2026-12-11 for Greg's ruling [D-55](DECISIONS.md):
Croisquessein follows a queued item only through its repository's Lockkeeper status file, `queue-observation-v2.json`, and
shows only that item's journey to master; the runners are Signalbox Control's to show. S-94 replaces S-41's merge
queue command and S-95 removes it. S-94 copies Lockkeeper's fixtures, so it starts only once lockkeeper S-12 has landed.

**A work of art.** [SPEC.md → UI](SPEC.md#ui) asks for it and the cut is ordered for it: the mark (S-02), the capture
tool (S-03), the palette and type (S-04) and the motion vocabulary (S-05) come before any view, and every view is built
on them. Bright, saturated colour on a calm ground, Croisquessein's own palette, **never Signalbox's hazard yellow `#FFD400`
on near-black `#111315`**. Motion means something: a live session breathes, a hand-off travels from one account to the
next, a landing lands, and nothing moves for decoration. Every interface slice ends with **a capture pair**, light and
dark, in the pull request that lands it. The slice is struck when its checks pass; Greg does not review each change,
and anything he later wants changed is a new issue or slice ([D-25](DECISIONS.md)).

Conventions the briefs use without repeating:

- **The dev tool** is `swift run croisquessein-dev <command>` (S-01). **A capture pair** is `swift run croisquessein-dev capture
  --view <name> --state Tests/Fixtures/state/<file>.json --appearance light --out <dir>` and the same with
  `--appearance dark` (S-03); `--frames 0,0.25,0.5,0.75,1` adds a frame strip (S-05). **A scenario run** is `swift run
  croisquessein-dev run --scenario Tests/Fixtures/scenarios/<name>.json --export <dir>/out.json`: the real engine against the
  fake CLIs and fixture commands, in temporary folders, on a manual clock the scenario advances (S-16).
- **Time** comes from the injected clock (S-09). No test sleeps; `ManualClock` moves time by hand, so a "15 minute"
  rule tests at once. No brief asks for a timing. Croisquessein has no cost report or whole-scene benchmark, and
  needs neither: nothing here is render-bound.
- **Strings** go in one string table per area, `Sources/CroisquesseinUI/Resources/<Area>.xcstrings`, with en, es, de, fr and
  ja values; S-01's localisation test checks every table. Counts use plural variations (`ja` has none; `de`, `fr` and
  `es` differ from `en`).
- **Runtime state** is one SQLite file through Apple's `SQLite3` module (S-08). Each slice that stores something adds
  its migration as a new file under `Sources/CroisquesseinKit/Store/Migrations/` and one line in `Schema.swift`; user
  settings go in its `settings` table, edited from a section file under `Sources/CroisquesseinUI/Settings/`.
- **Views read a snapshot.** Every view is built from `CroisquesseinSnapshot` (S-03), so it can be captured without a running
  engine. A slice adds its own part of the snapshot in its own file and one property on the root type.
- **Hub files** (named in [LANES.md](LANES.md#hub-files)) take one-line additions from many slices; take them in the
  order LANES.md gives.

---

## About this file

`/cut-slices` writes it, one milestone at a time. `/do-slice` builds one row; `/work-slices`
builds the current version's rows in order. It has no frontmatter or direct dashboard
lane. Roadmap reconciliation reads its completion records to derive parent-feature
progress; every slice still carries what the next agent cannot work out alone.

### A slice

A slice is a unit of **construction**, not of product. One roadmap feature usually becomes
several. Each slice:

- **goes through every layer the repo has** and ends in something a person can watch
  happen — never "the model, then later the view";
- **fits one session** — read the brief, write the code and its tests, verify, land. A
  slice that needs two was cut wrong; split the row;
- **leaves the app building and running** when it lands. No screen half-wired, no model
  without its store.

### The table

| Column | Holds | Rule |
|---|---|---|
| `ID` | `S-NN` | Allocated in sequence, **never reused, never renumbered**. A struck ID is done; that is the only completion marker. |
| `Slice` | A short name | `Dynamic lighting, slice 3` is a slice; `Dynamic lighting` is a feature. |
| `Done when` | What a person sees happen, or a value that comes out | **Observable.** "Lighting improved" is not a `Done when`. |
| `Depends on` | Slice IDs, open decisions (`D-NN`), and data that must exist first | A slice whose decision is open, or whose data no earlier slice creates, is not ready. `—` when none. |
| `Landed` | `YYYY-MM-DD` | Empty until struck. |

### The brief

**Every slice has one.** It is keyed by ID so it is greppable, it sits in the order of the
table, and it carries these fields in this order. 15–35 lines: **links and traps, not
copied prose** — the agent can open the spec; it cannot open the decision you made while
cutting.

| Field | Holds |
|---|---|
| **Feature** | The roadmap row this serves, as written there, and its stable `F-NN` ID in `ROADMAP-LINKS.md`. Several parent features may be named. |
| **Owns** | Files created or changed. The collision map is built from this. |
| **Context** | What the builder cannot derive: the spec section (linked), decisions already ruled, landed code to reuse rather than rebuild, the trap that has bitten here before. |
| **Tests** | One line per behaviour the slice introduces, each a test that would **fail without this slice**; the edges the design implies; the suite and test file it belongs in; any seam that does not exist yet. User-facing strings name the five locales. |
| **Demonstrate** | How a person sees the `Done when` in the shipping app — the launcher, the clicks, what appears. |
| **Out of scope** | What the next slice does instead, so this one does not sprawl into it. |

A missing test seam is **its own slice, ordered first** — never "tests to follow". A
behaviour that genuinely cannot be tested here is named under **Tests** with the reason,
not left out.

**When a slice lands** its row is struck and stays in the table, and its brief moves,
heading struck, to `docs/slices/<version>.md` — `~/.claude/scripts/archive-slices.py`,
which `/work-slices` runs at the end of every run. This file holds the table and the open
briefs; `git grep -n 'S-NN' -- SLICES.md docs/slices/` finds a brief in either.

---

## v1.0.0 — Claude and Codex, unattended

The Lane column assigns ownership under [LANES.md](LANES.md); a free lane never makes a slice eligible, its
`Depends on` does.

| ID | Slice | Done when | Depends on | Landed | Lane |
|---|---|---|---|---|---|
| ~~S-01~~ | The app builds, opens and is tested from a fresh clone | `./test/run.sh` on a fresh clone runs the planning checks, the package tests and the app build, and passes; the built app opens a window and a menu bar item both named Croisquessein | — | 2026-12-10 | FOUNDATION |
| ~~S-02~~ | Croisquessein's mark and app icon | `docs/brand/` holds the light and dark mark, the light and dark app icon masters and the menu bar glyph, and its README records the palette | — | 2026-12-10 | DESIGN |
| ~~S-03~~ | A capture renders any view headless in either appearance | The same view captured with `--appearance dark` and `--appearance light` gives a dark-surfaced and a light-surfaced PNG, without opening a window | S-01 | 2026-12-10 | INTERFACE |
| ~~S-04~~ | Croisquessein's palette, type and surfaces | The specimen capture pair shows a vivid hue per account and per tier, the status roles with symbol and word, and four type styles, every text pair passing its contrast test | S-02; S-03 | 2026-12-10 | INTERFACE |
| ~~S-05~~ | Motion that means something: breathe, travel, land | The motion specimen's frame strip shows a session mark breathing, a hand-off token travelling from one account to the other, and a card landing | S-04 | 2026-12-10 | INTERFACE |
| ~~S-06~~ | ~~A beautiful README~~ | ~~The README on GitHub shows the mark matching light or dark, the line, badges, links, a contributing path and the preview banner in both appearances~~ | ~~S-02~~ | ~~2026-12-10~~ | ~~DESIGN~~ |
| ~~S-07~~ | The app wears its icon and menu bar glyph | The built app's bundle carries Croisquessein's icon, and its menu bar item draws the glyph as a template image | S-01; S-02 | 2026-12-10 | DESIGN |
| ~~S-08~~ | Runtime state survives a relaunch | Codex paused from the menu bar item is still paused after a relaunch, and a database from a newer Croisquessein is refused with a visible message and left untouched | S-01 | 2026-12-10 | FOUNDATION |
| ~~S-09~~ | Each CLI is found or visibly missing | With the fixture folder as the CLI search path the menu lists both CLIs with their fixture versions; with an empty path both read "not found" | S-08 | 2026-12-10 | FOUNDATION |
| ~~S-10~~ | Runs live in Croisquessein's own background process | After the window closes and the app quits the background agent keeps running, and reopening the app shows the same state | S-08 | 2026-12-10 | FOUNDATION |
| ~~S-11~~ | Codex reads generated rules from the user's config source | Rendering the fixture source writes Codex's rules file with header, shared rules, override and canary line in order, links each skill, and leaves a hand-written target untouched and reported | S-01 | 2026-12-10 | AGENTS |
| ~~S-12~~ | Claude Code's canary file and its import | Rendering writes Claude Code's generated canary file, and a source `CLAUDE.md` that does not import it is reported with the line to add | S-11 | 2026-12-10 | AGENTS |
| ~~S-13~~ | A canary marks each tool configured or unconfigured | A fake Claude answering the current canary passes, a fake Codex answering an old one is marked unconfigured and gets no work, and the menu warns until it passes | S-12; S-17 | 2026-12-10 | AGENTS |
| ~~S-14~~ | ~~A source edit re-renders once it settles~~ | ~~Two source edits 20 seconds apart give one render 60 seconds after the second, a new canary value, both canaries due and the source commit recorded~~ | ~~S-13~~ | ~~2026-12-10~~ | ~~CONFIG~~ |
| ~~S-15~~ | The Config view | The Config capture pair shows the source, each tool's render state and canary, and an unconfigured Codex marked by colour, symbol and words | S-04; S-14 | 2026-12-11 | INTERFACE |
| ~~S-16~~ | A Claude Code session runs headless and is understood | A scenario run of the fake Claude exports its messages, tool calls, token totals and "completed"; its limit stream exports "limit reached" with the stated reset | S-09 | 2026-12-10 | AGENTS |
| ~~S-17~~ | A Codex session runs headless and is understood | A scenario run of the fake Codex exports its messages, tool calls, token totals and "completed"; its limit stream exports "limit reached" | S-16 | 2026-12-10 | AGENTS |
| ~~S-18~~ | A clean stop ends only the session's own processes | Stopping a fake session that ignores its first interrupt ends it after the grace period, kills only its own process group, stops its verification, and leaves a sibling process running | S-16 | 2026-12-10 | SAFETY |
| ~~S-19~~ | Every item gets its own worktree | Starting a fixture item creates its worktree and branch from `origin/master` under the configured root; once landed and clean it is removed with its branch kept, while a dirty one stays | S-09 | 2026-12-10 | AGENTS |
| ~~S-20~~ | ~~Work is snapshotted to a hidden ref~~ | ~~Three minutes of fixture edits and the CLI's exit each add a commit under `refs/croisquessein/<item>`, while the branch, its index and the agent's commits are unchanged~~ | ~~S-16; S-19~~ | ~~2026-12-10~~ | ~~AGENTS~~ |
| ~~S-21~~ | Everything a session leaves is captured on exit | After a fixture session exits, the store and the run folder hold its exit class, receipt, diffstat, stream tail, last test output, tokens, duration, account and config commit | S-14; S-20 | 2026-12-11 | AGENTS |
| ~~S-22~~ | A stopped item resumes on the other account | A fixture item stopped at its limit on Claude Code relaunches on Codex in the same worktree, from its snapshot, with a hand-off bundle naming the previous account and exit reason | S-17; S-18; S-21 | 2026-12-11 | AGENTS |
| ~~S-23~~ | A stuck or looping session is stopped and parked | A fake session repeating one tool call six times is stopped, snapshotted and parked with the rule named, while one quiet for 20 minutes waiting on a build lease keeps running | S-18; S-21 | 2026-12-11 | SAFETY |
| ~~S-24~~ | Burn rate, child agents and maximum length stop a session | Fake sessions burning over three times their normal rate, spawning more child agents than allowed, or passing their maximum length outside lease waits are each stopped with the rule named | S-23 | 2026-12-11 | SAFETY |
| ~~S-25~~ | A session sees only its allowlisted environment | A fake CLI's printed environment holds only its adapter's allowlisted variables, its working directory is its worktree, and only its listed paths are opened to it | S-16 | 2026-12-10 | SAFETY |
| ~~S-26~~ | ~~Each account's usage windows, with their source~~ | ~~Fixture Claude rate limits and Codex session samples give five-hour and weekly percentages with resets tagged "reported", and a missing window reads "no data"~~ | ~~S-17~~ | ~~2026-12-10~~ | ~~LOOP~~ |
| ~~S-27~~ | A limit error cools the account until its reset | A fixture limit error marks the window full as "inferred" over a reported 40%, cools the account until the stated reset, and a usage probe after it returns the account to work | S-26 | 2026-12-10 | LEDGER |
| ~~S-28~~ | Reserve and weekly pacing decide whether an account takes new work | At 86% of a window an account refuses new work naming the reserve; ahead of its weekly pace it refuses naming pacing; paused, unconfigured and cooling accounts refuse with their reasons | S-13; S-27 | 2026-12-10 | LEDGER |
| ~~S-29~~ | Capacity profiles turn tokens into estimated usage | With no reported figure an account's window shows an estimated percentage from tokens over its capacity, starting from the configured guess and relearned after a limit error | S-21; S-27 | 2026-12-11 | LEDGER |
| ~~S-30~~ | Croisquessein knows each account's next reset | The export names each account's next reset, and a ready item no account can take is held for the earliest reset of an account that could take it | S-28 | 2026-12-10 | LEDGER |
| ~~S-31~~ | The work source fills the queue | The fixture queue command's items and the decisions command's owed decisions appear in rank order, re-read at each item boundary, and a failing command shows its error | S-09 | 2026-12-10 | LOOP |
| ~~S-32~~ | The board | The board capture pair shows the fixture queue in columns by class and lane, coloured by tier with status badges, and the focused item's dependency lines | S-04; S-31 | 2026-12-10 | INTERFACE |
| ~~S-33~~ | One card per account | The Accounts capture pair shows each account's usage per window with its source, reset countdown, workers in use and config status, with a cooling account visibly cooling | S-04; S-13; S-27 | 2026-12-11 | ACCOUNTS |
| ~~S-34~~ | An item dropped on an account starts there | Dropping a fixture item on the Codex card creates its worktree, writes its brief, launches the fake Codex and logs that Codex was chosen by hand | S-17; S-19; S-32; S-33 | 2026-12-11 | DISPATCH |
| ~~S-35~~ | Live sessions breathe | The Sessions capture pair shows each live session's item, account, elapsed time, tokens, output tail, diffstat and lease state, its mark breathing across the frame strip | S-05; S-18; S-34 | 2026-12-11 | INTERFACE |
| ~~S-36~~ | The decision log | The decision log capture pair lists every decision with its reason, filtered by run, item or account, and choosing one selects its item | S-04; S-34 | 2026-12-11 | INTERFACE |
| ~~S-37~~ | Dispatch lets Croisquessein choose the account | Dispatch sends a fixture item to the account D-08's rule picks and logs why the other was passed over; a tier change or park by hand is logged and changes the next choice | S-30; S-34 | 2026-12-11 | DISPATCH |
| ~~S-38~~ | A hand-off travels between account cards | The hand-off frame strip shows the item's token leaving the Claude card and arriving on Codex's, with its Sessions row following | S-05; S-22; S-33; S-35 | 2026-12-11 | ACCOUNTS |
| ~~S-39~~ | The menu bar item reads at a glance | Menu bar captures show the running, idle, needs-attention and all-cooling states, each account's usage and next reset, the session count and Pause all | S-07; S-30; S-33 | 2026-12-11 | INTERFACE |
| ~~S-40~~ | The ranked order picks the next item | From a fixture queue the next item is the highest-ranked eligible row, waiting rows are skipped with reasons, and an emptied version reports a new cut owed | S-31 | 2026-12-10 | LOOP |
| ~~S-41~~ | Outcomes are confirmed on the remote | A worker's "landed" closes its item only when `origin/master..HEAD` counts 0 on a fixture remote, and queued, built, blocked, deferred, escalated and failed each take their next step | S-21; S-40 | 2026-12-11 | LOOP |
| ~~S-42~~ | An unattended run works the queue to its bound | An unattended run over a three-item fixture queue with bound 2 takes two items across both accounts, logs every decision, writes its run folder and stops at its bound | S-22; S-37; S-41 | 2026-12-11 | LOOP |
| ~~S-43~~ | An unattended run stops for the right reason | Fixture runs stop on nothing eligible after their recheck window, on two consecutive escalations, on a landing failing twice and on a hard ask, each naming its reason | S-42 | 2026-12-12 | LOOP |
| S-44 | The up-front gate and milestone digests | An attended run opens one gate listing owed decisions, maintainer rows and the plan with its bound; after five items a digest offers continue, re-plan or stop | S-42 | | LOOP |
| S-45 | The run control | The toolbar capture shows manual, attended and unattended with the bound, and a run scheduled for a reset starts when the fixture clock reaches it | S-39; S-44 | | INTERFACE |
| S-46 | Two workers side by side only when they cannot collide | Two fixture items with disjoint owned files and landings run together, two sharing a file run one at a time, and a third waits unless explicitly requested | S-42 | | LOOP |
| ~~S-47~~ | A landing lands on the board | The frame strip of a confirmed landing shows the item's card settling into its landed place, and an unconfirmed "landed" report does not move | S-05; S-32; S-41 | 2026-12-11 | INTERFACE |
| ~~S-48~~ | Tiers decide eligibility and failures escalate | An untiered item is treated as tier 2, an item failing twice at a tier moves up one with the reason logged, and no account is given a tier it is not allowed | S-37; S-41; S-42 | 2026-12-11 | LOOP |
| S-49 | An item goes only where its size fits | An item estimated above an account's remaining budget is not sent there, its estimate is refined after each completed item, and the reason is logged | S-29; S-48 | | DISPATCH |
| ~~S-50~~ | Stopped items resume by policy | A stopped item others depend on resumes on any eligible account at once, one nothing depends on waits for its own account's reset, and the fourth hand-off parks it | S-22; S-30; S-40 | 2026-12-11 | LOOP |
| S-51 | One inbox for everything that needs a human | The Inbox capture pair lists, newest first, a deferred decision, a gate digest, a built item, a runaway stop, a hand-off-limit park and a failed canary, each with reason, last output and snapshot diff | S-13; S-23; S-41; S-44; S-50 | | INTERFACE |
| S-52 | Answering from the inbox | Answering a fixture decision calls the decision tool with the ruling and the row leaves when the decisions command stops listing it; requeue, re-tier and drop each log | S-51 | | REPORTING |
| S-53 | Mac notifications with quiet hours | Inbox items, all accounts cooling and a finished unattended run each post through the notifier, quiet hours hold the kinds not chosen, and permission is asked only from Settings | S-36; S-51 | | REPORTING |
| S-54 | The morning summary | At the set time one notification lists items landed, items parked and why, the inbox count, cooling accounts with their resets, and tokens per account | S-29; S-53 | | REPORTING |
| ~~S-55~~ | Metrics per account, split by config commit | From a fixture month of sessions the export gives each account's 7- and 30-day figures, and the same figures split by two config commits | S-23; S-27; S-48 | 2026-12-11 | METRICS |
| S-56 | The Metrics view and config history | The Metrics capture pair shows both accounts over 7 and 30 days with a split by config commit, and the Config view lists commits with their success rates | S-15; S-55 | | INTERFACE |
| ~~S-57~~ | Account rules are set from the card | Setting Codex's reserve to 70% and a maximum session length on its card changes its figures and the next eligibility decision; pause, resume and run canary act from the card | S-24; S-28; S-33 | 2026-12-11 | ACCOUNTS |
| ~~S-58~~ | The README shows the real board | The README's hero picture is the board's capture pair, light and dark, replacing S-06's banner | S-06; S-32; S-47 | 2026-12-11 | DESIGN |
| ~~S-59~~ | Croisquessein's service starts at login and comes back after a crash | With the Settings switch on the agent runs after logging in before the app opens, comes back after being killed, and Settings shows each registration state | S-10 | 2026-12-10 | FOUNDATION |
| S-60 | Each session's friction is measured against its peers | From the fixture month, a session at three times its class-and-tier median tokens exports a tokens flag with both figures, an escalated session exports a dispatch flag, and a tier with too few sessions exports none with that reason | S-23; S-48; S-55 | | IMPROVE |
| S-61 | Workers are asked for improvement notes, and their notes are read | A launched brief ends with the improvement instruction; a fixture receipt with three notes, one lacking evidence, records two notes and one rejection with its reason, and a receipt reading "None" records no notes | S-21; S-34; S-60 | | IMPROVE |
| S-62 | Recurring friction becomes an improvement candidate | Notes with the same category and target on three fixture items make one candidate holding all three sightings' evidence, two items make none, and the next milestone digest lists the candidate | S-44; S-61 | | IMPROVE |
| S-63 | A candidate is accepted or dropped from the inbox | The Inbox capture pair shows a candidate with its sightings; Accept calls the fixture filing command and stores the row id it prints, Drop mutes the fingerprint with its reason, and a failing command keeps the entry with its error | S-52; S-62 | | IMPROVE |
| S-64 | A filed improvement gets its turn each milestone | In a fixture run of ten slices and one filed improvement chore, the improvement runs sixth, straight after the five-item milestone, logged as "improvement turn"; with the turn setting at 0 it waits at its rank | S-40; S-44; S-63 | | IMPROVE |
| S-65 | Each accepted improvement is checked against its figure | From fixture sessions around accepted improvements, the export reads "moved" with baseline and after figures for a tokens fix, "not moved" for an unchanged tooling fix, and "too few items" for one with four items since | S-14; S-55; S-63 | | IMPROVE |
| S-66 | The Metrics view shows each improvement against its baseline | The Metrics capture pair lists each accepted improvement with category, target, baseline, after figure and verdict, a "not moved" as plainly as a "moved", and Mark landed on one waiting for its change | S-56; S-65 | | INTERFACE |
| S-67 | A pull request is followed until it merges | A fixture item whose receipt names pull request 12 closes only once the fixture forge reports it merged and its merge commit is on `origin/master`; closed unmerged is a failed landing, a failed check makes a repair item, and no auto-merge raises an inbox entry | S-41; S-51 | | IMPROVE |
| S-68 | A stalled pull request is brought up to date | A fixture pull request whose latest check was cancelled gets one update through the fixture forge and then merges; a refused update, or a third stall, makes a repair item instead | S-67 | | FORGE |
| ~~S-69~~ | ~~The account's remote CI queue is read~~ | ~~From the fixture CI command the export gives, per runner kind, jobs running, jobs queued and the oldest wait, tagged with source and age; no command reads "no data", never zero~~ | ~~S-09~~ | ~~2026-12-10~~ | ~~FORGE~~ |
| S-70 | New work waits while remote CI is saturated | With the fixture macOS queue at 12 against a threshold of 5, Dispatch starts nothing in a macOS repository and logs "remote CI saturated", at 4 it starts the item, and a merged pull request records its runner wait | S-37; S-67; S-69 | | FORGE |
| ~~S-71~~ | Remote CI sits beside the accounts | The Accounts capture pair shows a remote CI card with each runner kind's running and queued jobs and oldest wait, a saturated queue marked by symbol and word, and "no data" shown as such | S-33; S-69 | 2026-12-11 | ACCOUNTS |
| S-72 | A push refused by branch protection raises a rules flag | A fixture session whose `git push` is refused by protection exports one rules-and-skills flag naming `CLAUDE.md`, with the command and message, and refusals on three items raise a candidate | S-60; S-62 | | IMPROVE |
| ~~S-73~~ | A result that only records tracker state is held | A fixture worker ending "held" with a diff touching only `ISSUES.md` is stored as held with its branch, and one whose diff also touches a Swift file is parked naming that file | S-34; S-41 | 2026-12-11 | IMPROVE |
| S-74 | Held results land together | Three fixture held results become one branch from `origin/master` holding their three commits and one tier-1 landing item, while a result that conflicts stays apart with its own landing item | S-44; S-73 | | IMPROVE |
| ~~S-75~~ | Every decision records the inputs it was made from | A fixture automatic dispatch stores the queue's order, each account's eligibility with reasons and figures, and the settings it used, and the record reads back identical | S-37 | 2026-12-11 | DISPATCH |
| S-76 | A past run replays against changed settings | `croisquessein-dev replay` of the fixture night with a 70% reserve lists the one decision that would have gone to Codex instead, with both reasons, and launches nothing | S-42; S-48; S-75 | | DISPATCH |
| ~~S-77~~ | The window shows the agent's live queue | With the fixture queue command set, the state read back from the running background agent lists the fixture's rows, the Board drawn from it shows them, and a row added to the fixture appears at the next read without a relaunch | S-31; S-36; S-59 | 2026-12-11 | FOUNDATION |
| S-78 | The window shows live usage and remote CI | With a fixture status file and Codex sessions folder set in Settings, the state read back from the running agent gives each account's windows with their source, and a changed file changes the figure at the next read | S-30; S-69; S-77 | | FOUNDATION |
| S-79 | Canaries and renders run from the running app | With the fake CLIs on the search path, Re-run canaries sent to the running agent turns both tools from due to configured in the state read back, and Re-render writes the fixture source's targets | S-15; S-25; S-77 | | FOUNDATION |
| ~~S-80~~ | Each repository's checkout is set in Settings | A repository given a folder in Settings reads back from the relaunched agent with that folder, while a missing folder and a folder that is no checkout are each refused with the reason | S-34; S-77 | 2026-12-12 | DISPATCH |
| S-81 | Runaway rules are set in Settings | With the lease status command set to the fixture's, the runaway settings read back from the relaunched agent name it, and a threshold outside its range is refused with the reason | S-24; S-77 | | SAFETY |
| ~~S-82~~ | The run loop watches every session it starts | A scenario run whose first fake session repeats one tool call six times stops and parks that item with the rule named, releases its lease and goes on to the next item | S-24; S-42 | 2026-12-12 | LOOP |
| S-83 | A drop or Dispatch in the running app starts a real session | A fixture item dispatched through the running agent gets its worktree, its brief and a fake Codex session, its logged decision reads back, and the session ends captured with its lease released after the client has gone | S-78; S-79; S-80; S-81; S-82 | | FOUNDATION |
| S-84 | The window shows the sessions the agent is running | While a fake session runs in the agent the state read back gives its item, account, elapsed time, growing tokens, output tail, diffstat and lease, and Stop cleanly ends it | S-35; S-83 | | FOUNDATION |
| S-85 | Landed and abandoned worktrees are cleared | Once a fixture item is confirmed landed its clean worktree is gone and its branch kept, a dirty one stays with the reason logged, and one past the abandon time is snapshotted and removed | S-84 | | AGENTS |
| S-86 | A restarted agent settles what it left running | An agent killed during a fake session comes back, stops what is left of that session, records it as crashed with its snapshot, and the item is free to be dispatched again | S-85 | | AGENTS |
| S-87 | An unattended run lives in the background agent | A run of bound 2 started through the running agent works two fixture items to their outcomes after its client has disconnected, and the state read back gives the run, its items and its stop reason | S-43; S-45; S-84 | | FOUNDATION |
| S-88 | Gates and the inbox are answered through the agent | A fixture run in the agent waits at its gate until the client's Continue, and an inbox Requeue sent by the client makes its parked item eligible in the state read back | S-52; S-87 | | FOUNDATION |
| S-89 | Account cards act through the agent | Setting Codex's reserve to 70% from its card reads back from the running agent, and the next dispatch there at 72% is refused naming the reserve | S-57; S-83 | | ACCOUNTS |
| S-90 | Notifications and the morning summary come from real runs | With the app's window closed, a fixture run finishing in the agent hands exactly one notification to the notifier, and the morning summary follows at its set time | S-54; S-88 | | REPORTING |
| S-91 | Metrics and improvements are live | The state read back from the agent over the fixture month gives both accounts' figures and each improvement's verdict, and Accept on a candidate in the window files it through the fixture command | S-56; S-66; S-88 | | METRICS |
| S-92 | The agent follows landings between runs | With no run going, a fixture pull request and a fixture merge queue entry that land are each closed by the agent's own checks, and one that fails makes a repair item | S-68; S-70; S-86; S-94 | | FORGE |
| S-93 | The real service works a queue end to end | `./test/run.sh` drives the real run service with the fake CLIs through three fixture items, one handed off at a limit, to confirmed landings with no client connected, and no part of the state is left unfilled | S-46; S-49; S-74; S-87; S-89; S-90; S-91; S-92 | | FOUNDATION |
| S-94 | A queued item is followed through its Lockkeeper status file | A scenario run following three queued fixture items through copies of Lockkeeper's status files closes the one whose branch reads `landed`, makes a repair item carrying the rejected one's two failing test ids, records the third at its batch's gating stage, and an expired file changes none of them | lockkeeper S-12; S-41 | | LOOP |
| S-95 | Each repository's Lockkeeper status folder is set in Settings | A repository given a key and a folder in Settings → Runs → Merge queues reads back from the relaunched agent, a folder whose file names another key reads "identity mismatch", and the Merge queue command field and its stored value are gone | S-94; D-56 | | LOOP |
| S-96 | Each queued item's card shows its journey to master | The board capture pair of the journey fixture shows one card queued at position 3, one held, one gating in its batch with the stage and minutes, one landed and one rejected naming its two failing tests, each by symbol and word, and nothing of the runner itself | S-47; S-94 | | INTERFACE |
| S-97 | A rejected item goes back to a worker with its branch, failing tests and log | In a fixture run an item with a repair item is dispatched again in its own worktree and branch, its brief names the branch, the two failing test ids and the log, and an item still following the merge queue is not dispatched | S-42; S-94 | | LOOP |

### S-44 — The up-front gate and milestone digests

**Feature** F-12 — The unattended work loop.

**Owns** new `Sources/CroisquesseinKit/Loop/Gate.swift`, `Loop/Milestones.swift`; `RunLoop.swift`; new
`Sources/CroisquesseinUI/Gate/GateSheet.swift`, `Gate/DigestSheet.swift`, `Sources/CroisquesseinUI/Resources/Gate.xcstrings`;
their lines in `ViewCatalog.swift`; new `Tests/Fixtures/state/gate.json`, `digest.json`,
`Tests/Fixtures/scenarios/attended-gate.json`, `unattended-digest.json`; new `Tests/CroisquesseinKitTests/GateTests.swift`.

**Context** [Gates and modes](SPEC.md#gates-and-modes): before item one, every owed decision (S-31), every row whose
next action is the maintainer's, and the ordered plan with its bound, asked together in one gate. Milestones: a version
emptying, five items since the last gate (a setting), or an imminent stop, each raising a digest of rulings owed, items
awaiting acceptance, and continue, re-plan or stop. Attended runs ask in the app and wait; unattended runs log the
digest, notify (S-53) and continue, picking rulings up when they reach `origin/master` through the decisions command.
Rulings are never written by Croisquessein editing `DECISIONS.md` (S-52 writes through the decision tool).

**Tests** in `GateTests.swift`, Swift Testing, with fixture commands:
- an attended run's gate lists owed decisions, maintainer rows and the plan with its bound, and nothing starts before
  an answer;
- after five items an attended run raises a digest and waits; continue resumes and stop stops;
- an unattended run logs the same digest and continues without waiting;
- a version emptying raises a digest even before five items;
- a ruling that appears in the decisions command between items makes its rows eligible.
The sheets' layout is covered by the captures, not tests.

**Demonstrate** Scenario runs of `attended-gate` and `unattended-digest`, and the capture pairs of `--view gate` and
`--view digest`.

**Out of scope** The run control S-45; notifications S-53; the inbox S-51.

### S-45 — The run control

**Feature** F-12 — The unattended work loop.

**Owns** new `Sources/CroisquesseinUI/RunControl/RunControl.swift`, `RunControl/RunControlModel.swift`,
`Sources/CroisquesseinUI/Resources/RunControl.xcstrings`; new `Sources/CroisquesseinKit/Loop/RunScheduler.swift`;
`Sources/CroisquesseinUI/MainWindow.swift` (the toolbar); `MenuBarContent.swift` (Start unattended); its line in
`ViewCatalog.swift`; new `Tests/Fixtures/state/runcontrol.json`, `Tests/Fixtures/scenarios/run-at-reset.json`; new
`Tests/CroisquesseinUITests/RunControlTests.swift`.

**Context** [Main window](SPEC.md#main-window): a toolbar run control switches between manual, attended and unattended,
sets the bound, and schedules a run to start at a chosen reset (S-30's times). [Menu bar item](SPEC.md#menu-bar-item):
controls to start an unattended run. Both start the same run through one model, so they cannot disagree. A scheduled
run is stored, survives a relaunch, and starts when the clock reaches its reset; cancelling it is logged. The control is
in the toolbar of the window S-03 made; captures render it in a slim line, since a capture has no toolbar.

**Tests** in `RunControlTests.swift`, Swift Testing, with `ManualClock`:
- choosing each mode sets the run's mode, and the bound accepts a count or a wall-clock time;
- a run scheduled for Codex's next reset starts when the clock reaches it, not before;
- a scheduled run survives reopening the store; cancelling it is logged;
- the menu's Start unattended and the toolbar start the same run with the same bound;
- strings carry all five locales.

**Demonstrate** The capture pair of `--view runcontrol --state Tests/Fixtures/state/runcontrol.json`, and a scenario run
of `run-at-reset`: the export shows the run starting at the reset.

**Out of scope** What a run does S-42 to S-44.

### S-46 — Two workers side by side only when they cannot collide

**Feature** F-12 — The unattended work loop.

**Owns** new `Sources/CroisquesseinKit/Loop/CollisionTest.swift`, `Loop/WorkerPool.swift`; `RunLoop.swift`;
`RunSettingsSection.swift` (an explicit third-worker request); new `Tests/Fixtures/scenarios/two-workers.json`,
`collision.json`; new `Tests/CroisquesseinKitTests/CollisionTests.swift`.

**Context** [Version 1](SPEC.md#version-1): concurrency is set Croisquessein-wide, not per account: two workers at once when
their items pass a collision test (no shared files, no shared landing), one otherwise; a third needs an explicit
request. On a single Mac the limit is CPU and simulator memory, not quota. Owned paths and landing come from S-31's
queue contract. An item that lists no owned paths cannot be shown not to collide, so this cut treats it as colliding
with everything: it runs alone. Paths compare by prefix, so a folder collides with the files under it. Each worker
still takes its own lease and worktree.

**Tests** in `CollisionTests.swift`, Swift Testing, with fake CLIs and `ManualClock`:
- two items with disjoint paths and different landings run together;
- two sharing one file run one after the other, the second logged as waiting on the first;
- a folder and a file inside it collide; two sibling folders do not;
- two items with the same landing collide even with disjoint paths;
- an item listing no paths runs alone;
- a third eligible item waits, and runs alongside only after the explicit request, which is logged.

**Demonstrate** Scenario runs of `two-workers` (both running at once) and `collision` (one after the other, with the
waiting reason).

**Out of scope** Per-account concurrency is not in SPEC; do not add it.


### S-49 — An item goes only where its size fits

**Feature** F-13 — Tiers, sizing and escalation.

**Owns** new `Sources/CroisquesseinKit/Dispatch/Sizing.swift`; `AccountChooser.swift` (budget fit); `QueueItem.swift` (the
size field, per D-07); new `Store/Migrations/M00xSizes.swift` and its line in `Schema.swift`; new
`Tests/Fixtures/scenarios/sizing.json`; new `Tests/CroisquesseinKitTests/SizingTests.swift`; `docs/ADAPTERS.md` (the size
field).

**Context** [Sizing](SPEC.md#complexity-tiers): each item carries a size estimate, refined from past items, and goes
only to an account whose remaining budget fits. [D-07](DECISIONS.md) rules the form and the method: the work source may
declare a size class (small, medium or large); Croisquessein estimates an item as the median tokens of recent completed items
of the same tier and class on that account, falling back to the tier alone, then to a configured starting guess, and
states it as a share of the account's remaining budget. Build exactly that. Whatever the method, it reads
completed items' tokens from S-21's records and an account's remaining budget from S-29's capacity, and its reason
goes into the decision log beside the choice, like SPEC's example ("estimate 30% of remaining budget"). An item no
account can fit waits for a reset (S-30), never goes where it does not fit.

**Tests** in `SizingTests.swift`, Swift Testing:
- an item estimated above an account's remaining budget is not sent there, and the log says so;
- the same item fits after the account's reset and is sent;
- the estimate is the median of recent completed items of the same tier and class, and moves after another completes;
- with no history for the class it falls back to the tier, and with none for the tier to the configured guess;
- an item that declares no class is estimated from its tier;
- the log line states the estimate as a share of the remaining budget.

**Demonstrate** A scenario run of `sizing`: the export shows the estimate, the refusal, the refinement and the logged
reasons.

**Out of scope** Learning capacity itself is S-29's.

### S-51 — One inbox for everything that needs a human

**Feature** F-14 — Inbox, notifications and morning summary.

**Owns** new `Sources/CroisquesseinKit/Inbox/Inbox.swift`, `Inbox/InboxItem.swift`; new
`Store/Migrations/M00xInbox.swift` and its line in `Schema.swift`; new `Sources/CroisquesseinKit/Snapshot/InboxState.swift`
and its property in `CroisquesseinSnapshot.swift`; new `Sources/CroisquesseinUI/Inbox/InboxView.swift`, `Inbox/InboxViewModel.swift`,
`Sources/CroisquesseinUI/Resources/Inbox.xcstrings`; its line in `ViewCatalog.swift`; `MenuBarContent.swift` and
`MenuBarIconState.swift` (inbox count, needs attention); new `Tests/Fixtures/state/inbox-all.json`; new
`Tests/CroisquesseinKitTests/InboxTests.swift`, `Tests/CroisquesseinUITests/InboxViewModelTests.swift`.

**Context** [Inbox](SPEC.md#inbox-notifications-and-morning-summary): anything needing a human goes to one inbox, and
nothing waits on it: the item is parked and its account moves on. Kinds: a worker deferring a ruling (a `D-NN` picked
up by the decisions command, S-31), a gate digest (S-44), a built item awaiting acceptance (S-41), a runaway stop
(S-23, S-24), an item at its hand-off limit (S-50) or failing at tier 3 (S-48), and a failed canary (S-13). Each shows
the item, the reason, the last output (S-21) and the snapshot diff (S-20). Newest first. The inbox is a view over those
sources, not a second copy of their state: an entry leaves when its source clears. S-04's attention role, with symbol
and word, marks what blocks the most work.

**Tests** Swift Testing:
- `InboxTests.swift`: each source kind produces one entry with item, reason, last output and snapshot diff;
- an entry leaves when its source clears (canary passes, decision no longer listed, item accepted);
- entries are newest first, and the same parked item never appears twice;
- the menu's inbox count equals the entries, and a non-empty inbox sets needs attention;
- `InboxViewModelTests.swift`: each kind gives its symbol and word; strings carry all five locales with plural counts.

**Demonstrate** The capture pair of `--view inbox --state Tests/Fixtures/state/inbox-all.json`: one entry of each
kind.

**Out of scope** Acting on entries S-52; notifying S-53.

### S-52 — Answering from the inbox

**Feature** F-14 — Inbox, notifications and morning summary.

**Owns** new `Sources/CroisquesseinKit/Inbox/InboxActions.swift`, `Adapters/DecisionToolAdapter.swift`; `InboxView.swift`
(Answer, Requeue, Re-tier, Drop); new `Sources/CroisquesseinUI/Settings/DecisionToolSettingsSection.swift` and its line in
`SettingsView.swift`; new `Tests/Fixtures/bin/decision-resolve` (records its arguments);
`Tests/Fixtures/scenarios/inbox-answer.json`; new `Tests/CroisquesseinKitTests/InboxActionTests.swift`;
`docs/ADAPTERS.md` (the decision tool contract).

**Context** [Inbox](SPEC.md#inbox-notifications-and-morning-summary): actions are answer, requeue, re-tier and drop.
Rulings are written through the repository's own decision tool, never by Croisquessein editing `DECISIONS.md` directly: the
decision tool is a command template set by the user (the reference setup's is `decision-resolve.sh`), and the fixture
records what it was given. The entry leaves only when the decisions command (S-31) stops listing the decision, so the
inbox reflects what landed, not what was typed. Requeue clears a park (S-23, S-50); re-tier is S-37's override; drop
parks the item until a human requeues it. Each action is logged with who did it (always the person at the Mac).

**Tests** in `InboxActionTests.swift`, Swift Testing, with the fixture commands:
- answering a decision runs the decision tool once with the repository, the `D-NN` and the ruling text;
- the entry stays while the decisions command still lists the decision, and leaves once it does not;
- a decision tool exiting non-zero keeps the entry and shows the tool's error;
- requeue makes a parked item eligible again; re-tier stores the new tier; drop parks it; each is logged;
- no action writes any file in the repository.

**Demonstrate** A scenario run of `inbox-answer`: the export shows the tool's recorded arguments, the entry staying,
then leaving after the decisions fixture changes. Acceptance note: Greg answers a real owed decision from the inbox
(F-14's acceptance, with S-54).

**Out of scope** Notifications S-53.

### S-53 — Mac notifications with quiet hours

**Feature** F-14 — Inbox, notifications and morning summary.

**Owns** new `Sources/CroisquesseinKit/Notify/Notifier.swift` (protocol), `Notify/NotificationPolicy.swift`;
new `Sources/CroisquesseinUI/Notify/UserNotifier.swift` (`UserNotifications` behind the protocol); new
`Sources/CroisquesseinUI/Settings/NotificationSettingsSection.swift` (Allow notifications button, quiet hours and which kinds
may notify during them) and its line in `SettingsView.swift`; `Sources/CroisquesseinUI/Resources/Notify.xcstrings`; new
`Sources/CroisquesseinTestSupport/FakeNotifier.swift`; new `Tests/CroisquesseinKitTests/NotificationPolicyTests.swift`.

**Context** [Notifications](SPEC.md#inbox-notifications-and-morning-summary): Mac notifications for inbox items, all
accounts cooling, and an unattended run finishing. Permission is asked only from an explicit action, never at launch,
because the Mac may be unattended: the Settings button is the only caller of the permission request. Quiet hours limit
what notifies: this cut reads that as the user choosing which kinds may still notify during quiet hours, with none
chosen by default, and the rest held until quiet hours end. Phone delivery is an open question in SPEC and not built.
Each notification opens Croisquessein at the matching view (S-36's navigation model).

**Tests** in `NotificationPolicyTests.swift`, Swift Testing, with `FakeNotifier` and `ManualClock`:
- a new inbox entry, all accounts cooling, and an unattended run finishing each post one notification;
- nothing requests permission at launch; only the Settings action does;
- during quiet hours a kind not chosen is held and delivered once they end; a chosen kind posts at once;
- the same inbox entry never notifies twice;
- each notification carries the view and item it opens; strings carry all five locales.
Delivery by macOS is not testable here; the demonstration covers it.

**Demonstrate** In the running app with fixtures: Settings → Allow notifications, then a fixture inbox entry posts a
notification that opens the Inbox.

**Out of scope** The morning summary S-54.

### S-54 — The morning summary

**Feature** F-14 — Inbox, notifications and morning summary.

**Owns** new `Sources/CroisquesseinKit/Notify/MorningSummary.swift`; `NotificationSettingsSection.swift` (the time);
`Notify.xcstrings`; new `Tests/Fixtures/scenarios/morning-summary.json`; new
`Tests/CroisquesseinKitTests/MorningSummaryTests.swift`.

**Context** [Morning summary](SPEC.md#inbox-notifications-and-morning-summary): one notification at a set time listing
items landed, items parked and why, the inbox count, accounts cooling and their resets, and tokens per account. It
summarises and never replaces the gates. It covers what happened since the previous summary, from the decision log
(S-34), outcomes (S-41), the inbox (S-51), the ledger (S-27, S-29) and session records (S-21). It posts through S-53's
notifier, so quiet hours apply only if the user has not chosen it as a kind that may notify.

**Tests** in `MorningSummaryTests.swift`, Swift Testing, with `FakeNotifier` and `ManualClock`:
- at the set time exactly one summary posts, and none before;
- it lists landed items, parked items with reasons, the inbox count, cooling accounts with resets, and tokens per
  account, for the period since the last summary;
- a quiet night produces a summary saying nothing happened, not no summary;
- counts use plural forms in all five locales.

**Demonstrate** A scenario run of `morning-summary`: the export holds the posted summary's text. Acceptance note: Greg
receives the morning summary after a real run.

**Out of scope** Metrics S-55.

### S-56 — The Metrics view and config history

**Feature** F-15 — Metrics and config versioning.

**Owns** new `Sources/CroisquesseinUI/Metrics/MetricsView.swift`, `Metrics/MetricsViewModel.swift`,
`Sources/CroisquesseinUI/Resources/Metrics.xcstrings`; its line in `ViewCatalog.swift`; `Config/ConfigView.swift` and
`ConfigViewModel.swift` (commit history with success rates); new `Tests/Fixtures/state/metrics-month.json`; new
`Tests/CroisquesseinUITests/MetricsViewModelTests.swift`.

**Context** [Main window](SPEC.md#main-window): Metrics shows per-account figures over 7 and 30 days, split by config
commit; Config shows commit history with success rates. The aim is a monthly answer to "which subscriptions earn
their keep", so the view leads with that comparison: both accounts side by side in their S-04 hues, the headline
numeral style for the figure that answers it, and the rest in body type. Charts are drawn with Swift Charts (an Apple
framework), in palette roles. "Too few items" from S-55 is shown as such, never as a rate.

**Tests** in `MetricsViewModelTests.swift`, Swift Testing:
- switching between 7 and 30 days changes every figure to that period's;
- the commit split lists each commit with its figures, and a "too few items" commit shows that instead of a rate;
- the Config history lists commits newest first with their success rates;
- each account's series uses its account colour role;
- strings carry all five locales, with plural counts.

**Demonstrate** The capture pairs of `--view metrics --state Tests/Fixtures/state/metrics-month.json` and `--view config`
with the same state. Acceptance note: Greg reads a week of real figures and compares two commits.

**Out of scope** New figures beyond SPEC's list.

### S-60 — Each session's friction is measured against its peers

**Feature** F-19 — Continuous improvement.

**Owns** new `Sources/CroisquesseinKit/Improve/FrictionFlags.swift`, `Improve/ImprovementCategory.swift` (the seven
categories); new `Store/Migrations/M00xFrictionFlags.swift` and its line in `Schema.swift`; new
`Sources/CroisquesseinUI/Settings/ImprovementSettingsSection.swift` (the flag factor),
`Resources/ImprovementSettings.xcstrings`, and its line in `SettingsView.swift`; new `Tests/Fixtures/improve/flags-month.json`,
`Tests/Fixtures/scenarios/friction-flags.json`; new `Tests/CroisquesseinKitTests/FrictionFlagTests.swift`.

**Context** [Measured friction](SPEC.md#measured-friction) and [Categories](SPEC.md#categories). Runs after S-21's
capture, over its session records, S-23's lease time and S-48's tier. Take the median and the minimum count from S-55's
`MetricsQuery`; a second median here would disagree with the Metrics view within a week. Each of tokens, duration,
lease held and waited, and tool-call count is compared with the median of the same class and tier over the 30 days
before the session, the session itself excluded. The factor is a setting (default 2), strictly over. An escalation
(S-48), a hand-off (S-22) and a failed or crashed exit class (S-21) are flags with no median. A flag stores its
category, figure, median, sample size, and target: the item's class. No receipt is read here and no model is asked.
The trap: a lease wait can rightly last hours ([Safety](SPEC.md#safety)); a long one is a tests-and-builds flag and
nothing more. This slice never stops, parks or reorders anything.

**Tests** in `FrictionFlagTests.swift`, Swift Testing, over the fixture month and `ManualClock`:
- a session at 3× its class-and-tier median tokens gets a tokens flag carrying figure, median and sample size;
- one at exactly 2× gets none;
- the session's own figures are left out of its median, and sessions older than 30 days are outside it;
- a class and tier with fewer sessions than S-55's minimum gets no flag and records "too few sessions";
- escalated, handed-off and crashed sessions get dispatch, dispatch and tooling flags with no median;
- with the factor set to 3, a 2.5× session gets no flag at the next evaluation;
- every flag's target is its item's class.
The fixture month is about twenty session records over two classes and two tiers, the smallest set reaching each case;
reuse S-55's `month.json` where it already does.

**Demonstrate** A scenario run of `friction-flags`: the export lists each session's flags with figure and median, and
the too-few case with its reason.

**Out of scope** Notes from receipts S-61; recurrence S-62.

---

### S-61 — Workers are asked for improvement notes, and their notes are read

**Feature** F-19 — Continuous improvement.

**Owns** new `Sources/CroisquesseinKit/Improve/ImprovementNotes.swift`; new `Store/Migrations/M00xImprovementNotes.swift`
and its line in `Schema.swift`; `Dispatch/BriefWriter.swift` (appends the instruction); `ImprovementSettingsSection.swift`
and `ImprovementSettings.xcstrings` (instruction text, note limit, heading and field labels); new
`Tests/Fixtures/receipts/improvements-two.md`, `improvements-three-one-bad.md`, `improvements-none.md`,
`improvements-missing.md`; `Tests/Fixtures/scenarios/improvement-notes.json`; `docs/ADAPTERS.md` (an improvement notes
section); new `Tests/CroisquesseinKitTests/ImprovementNotesTests.swift`; `BriefWriterTests.swift`.

**Context** [Improvement notes](SPEC.md#improvement-notes). The receipt is S-21's verbatim final message; read the
section under the heading the setting names (default "Improvements") the way S-21 pulls out Traps. The receipt format
belongs to the worker's skill, as S-41's outcome patterns do, so the heading and the five field labels (category,
observation, evidence, proposal, target) are settings, never literals, with the default format and an example in
`docs/ADAPTERS.md`. S-34's `BriefWriter` appends the instruction after the traps. Its default names the seven
categories, the limit and the fields, asks only for friction met in this item, and says "None" is the expected answer;
keep it under about 120 words, because every brief pays for it. Record one of three states: notes, "none" (the section
says so) or "missing" (no section), so a skill that never writes one shows up in the counts. Categories match the seven
names case-insensitively.

**Tests** Swift Testing:
- `ImprovementNotesTests.swift`: a two-note receipt gives two notes with all five fields verbatim;
- a note without evidence is rejected "no evidence", one without a target "no target", one with an unknown category
  "unknown category", and each rejection stays with the session;
- with the limit at two, a third valid note is rejected "over limit" and the first two are kept in order;
- "None" records state none with no notes, and a receipt with no section records state missing;
- a receipt written with changed heading and label settings parses under those settings;
- `BriefWriterTests.swift`: the brief ends with the instruction, after the traps; an empty instruction adds nothing.

**Demonstrate** A scenario run of `improvement-notes`: the export shows each fixture receipt's notes, rejections and
state, and the brief written for the first item.

**Out of scope** Fingerprints and recurrence S-62. Teaching the reference setup's skills to write the section is
config-source work, outside this repository.

---

### S-62 — Recurring friction becomes an improvement candidate

**Feature** F-19 — Continuous improvement.

**Owns** new `Sources/CroisquesseinKit/Improve/Fingerprint.swift`, `Improve/Candidates.swift`; new
`Store/Migrations/M00xCandidates.swift` and its line in `Schema.swift`; `Loop/Milestones.swift` (candidates in the
digest); `ImprovementSettingsSection.swift` (sightings needed, window, consecutive items for flags); new
`Tests/Fixtures/scenarios/candidates.json`; new `Tests/CroisquesseinKitTests/CandidateTests.swift`.

**Context** [Recurrence and candidates](SPEC.md#recurrence-and-candidates). A fingerprint is the category plus the
normalised target: the path made relative to the repository root, `./` and trailing slashes dropped, any `:line`
suffix dropped (the same file at another line is the same friction), names lowercased. The trap: every item has its
own worktree (S-19), so an absolute path never matches across items until the worktree prefix is stripped. Notes count
by distinct items inside the window (default three in 30 days); a measured flag (S-60) counts only when the last three
consecutive items of its class carry it. The sessions of one handed-off item (S-22) count once. An open candidate
gathers later sightings and is never raised twice; a muted fingerprint (S-63) raises nothing. S-44's digest lists open
candidates with their sighting counts and still offers continue, re-plan or stop: a candidate never stops a run or
waits for an answer.

**Tests** in `CandidateTests.swift`, Swift Testing, with `ManualClock`:
- notes with one fingerprint on three items make one candidate holding the three sightings' evidence; two make none;
- `<worktree-a>/Sources/X.swift:88` and `<worktree-b>/Sources/X.swift:120` share the fingerprint
  `code-health|sources/x.swift`;
- two sessions of one handed-off item count once;
- a sighting older than the window drops out, so a third arriving 31 days after the first raises nothing;
- a fourth sighting joins the open candidate, and no second candidate appears;
- a tokens flag on three consecutive slice items raises a candidate; flagged, clear, flagged, flagged does not;
- an attended run's digest lists the open candidate beside its usual choices; an unattended run logs it and continues.

**Demonstrate** A scenario run of `candidates`: the export shows the candidate with its sightings, and the digest text
that lists it.

**Out of scope** The inbox entry, Accept and Drop S-63.

---

### S-63 — A candidate is accepted or dropped from the inbox

**Feature** F-19 — Continuous improvement.

**Owns** new `Sources/CroisquesseinKit/Improve/FilingAdapter.swift` (protocol and command adapter); new
`Store/Migrations/M00xFiledImprovements.swift` and its line in `Schema.swift`; `Inbox/InboxActions.swift` (Accept and
Drop); `Inbox/InboxItem.swift` (the candidate kind), `InboxView.swift`, `InboxViewModel.swift`, `Resources/Inbox.xcstrings`
(INTERFACE's files: take them only when no INTERFACE slice touching them is in flight); `ImprovementSettingsSection.swift`
(filing command, mute days); new `Tests/Fixtures/bin/file-improvement` (records its input and prints an id; a `#fail`
directive exits 1), `Tests/Fixtures/state/inbox-candidate.json`; `docs/ADAPTERS.md` (the filing contract); new
`Tests/CroisquesseinKitTests/FilingTests.swift`; `InboxViewModelTests.swift`.

**Context** [Filing and its turn](SPEC.md#filing-and-its-turn). The filing command is a template the user sets, like
S-52's decision tool; the reference setup's writes an `ISSUES.md` chore or a problem entry in the target's repository,
and Croisquessein never edits a tracker. Contract: one JSON object on standard input (category, target, repository,
proposal, every sighting's evidence) and the filed row's id on the last line of output. JSON rather than arguments,
because evidence spans lines and quoting it is the trap. Store the id with the fingerprint and the time. Drop takes a
reason and mutes the fingerprint for the setting's days (default 30); once that lapses only new sightings can raise it.
The entry leaves on Accept or Drop; a non-zero exit keeps it, showing the command's error output. S-51's pattern gives
the kind its symbol and word; a candidate blocks nothing, so it never takes the attention role. Both actions go in the
decision log (S-34) with who did them.

**Tests** Swift Testing:
- `FilingTests.swift`: Accept passes category, target, repository, proposal and each sighting's evidence to the fixture,
  which records them, and the printed id is stored with the fingerprint;
- a failing command keeps the entry with its error and stores nothing;
- Drop records its reason; a new sighting inside the mute raises nothing, and one after it lapses can raise again;
- Accept and Drop are each logged in the decision log;
- `InboxViewModelTests.swift`: the candidate kind shows its symbol, word and sighting count; strings carry all five
  locales, with plural sighting counts.

**Demonstrate** The capture pair of `--view inbox --state Tests/Fixtures/state/inbox-candidate.json`, and a scenario run
showing what the fixture filing command received.

**Out of scope** Its turn in the queue S-64; checking the effect S-65.

---

### S-64 — A filed improvement gets its turn each milestone

**Feature** F-19 — Continuous improvement.

**Owns** `Sources/CroisquesseinKit/Loop/Order.swift` (the turn), `Loop/Milestones.swift`; `ImprovementSettingsSection.swift`
and `ImprovementSettings.xcstrings` (turns per milestone); new `Tests/Fixtures/queues/improvement-turn.json`,
`Tests/Fixtures/scenarios/improvement-turn.json`; `Tests/CroisquesseinKitTests/OrderTests.swift`.

**Context** [Filing and its turn](SPEC.md#filing-and-its-turn) and [Order](SPEC.md#order). `Order.swift` is S-40's
landed ranking; any departure from it carries a logged reason. Croisquessein knows a queue row is a filed improvement
only by matching its id against S-63's stored ids, never by reading the row's text, because it never parses tracker
files ([Work source](SPEC.md#work-source)). At a milestone boundary (S-44), when no filed improvement has run since the
previous milestone, the first eligible filed improvement goes next, logged "improvement turn". Eligibility is S-40's,
unchanged: a row that waits stays waiting. A broken master and changes to the gate or landing tools still go first,
and timing work still goes last and alone. One turn per milestone is the default; 0 turns the rule off.

**Tests** in `OrderTests.swift`, Swift Testing, with fixture queues:
- at a milestone with an eligible filed improvement and none run since the last, it is next, logged "improvement turn";
- when one already ran since the last milestone at its own rank, no turn is given;
- with the setting at 0 it keeps its rank;
- a filed improvement that waits on an item is not taken;
- a broken-master row still goes before it;
- a row whose id matches no filed improvement never gets a turn, whatever its class.

**Demonstrate** A scenario run of `improvement-turn`: the export's decision log shows ten slices and the improvement
running sixth with its reason; the same run with the setting at 0 shows it at its rank.

**Out of scope** Checking the effect S-65.

---

### S-65 — Each accepted improvement is checked against its figure

**Feature** F-19 — Continuous improvement.

**Owns** new `Sources/CroisquesseinKit/Improve/EffectCheck.swift` (with `markLanded`); new
`Store/Migrations/M00xImprovementChecks.swift` and its line in `Schema.swift`; new
`Sources/CroisquesseinKit/Snapshot/ImprovementState.swift` and its property in `CroisquesseinSnapshot.swift`;
`ImprovementSettingsSection.swift` and `ImprovementSettings.xcstrings` (items after, margin); new
`Tests/Fixtures/improve/effects.json`, `Tests/Fixtures/scenarios/improvement-effects.json`; new
`Tests/CroisquesseinKitTests/EffectCheckTests.swift`.

**Context** [Checking the effect](SPEC.md#checking-the-effect); each category's figure is the last column of
[Categories](SPEC.md#categories). Compute through S-55's `MetricsQuery` and its minimum count, never a second
implementation. The baseline is the figure over the 30 days before acceptance (S-63's time). The after period starts
when the change is in: for the run's own repository, the first item boundary at which the work source (S-31) no longer
lists the filed id; for rules and skills, the next config commit S-14 records; for anything else, `markLanded`. Until
then the entry reads "waiting for the change", never a verdict. After the setting's items (default 10): "moved" when
better than the baseline by more than the margin (default 10%) in the figure's good direction, "wrong way" when worse
by more, otherwise "not moved"; fewer items than S-55's minimum reads "too few items". For code-health the figure
counts only items whose diffstat (S-21) touches the target path.

**Tests** in `EffectCheckTests.swift`, Swift Testing, with `ManualClock`:
- a tokens improvement whose ten later items use 30% fewer tokens reads "moved" with both figures;
- an unchanged tooling figure reads "not moved", and a 20% worse one "wrong way";
- four items after reads "too few items";
- the after period starts when the filed id leaves the queue, not at acceptance;
- a rules-and-skills improvement starts at the next config commit, and with none reads "waiting for the change";
- `markLanded` starts the period for a tooling improvement;
- code-health counts only items whose diffstat touches the target.

**Demonstrate** A scenario run of `improvement-effects`: the export lists each improvement's baseline, after figure and
verdict.

**Out of scope** The view and its Mark landed button S-66.

---

### S-66 — The Metrics view shows each improvement against its baseline

**Feature** F-19 — Continuous improvement.

**Owns** `Sources/CroisquesseinUI/Metrics/MetricsView.swift`, `Metrics/MetricsViewModel.swift`,
`Resources/Metrics.xcstrings`; new `Tests/Fixtures/state/metrics-improvements.json`;
`Tests/CroisquesseinUITests/MetricsViewModelTests.swift`.

**Context** [Main window](SPEC.md#main-window): Metrics shows each accepted improvement against its baseline, from S-65's
`ImprovementState`. S-56 built the view; add a section to it rather than a new view. Each row: category, target,
baseline, after figure, items counted, verdict. Verdicts use S-04's status roles with symbol and word, never colour
alone. "Not moved" and "wrong way" are neither hidden nor greyed: SPEC asks for them as plainly as "moved". "Too few
items" and "waiting for the change" are shown as such, never as a rate (S-56's rule). A row waiting for the change
whose category needs a person offers Mark landed, which calls S-65's `markLanded` and is logged. The fixture state holds
one improvement of each verdict and one waiting.

**Tests** in `MetricsViewModelTests.swift`, Swift Testing:
- each verdict gives its own symbol, word and status role;
- figures read in their category's unit: tokens as counts, success as a percentage, lease time as a duration;
- Mark landed appears only on a waiting row whose category needs a person, and calls `markLanded`;
- strings carry all five locales, with plural item counts.
The section's layout is covered by the captures, not tests.

**Demonstrate** The capture pair of `--view metrics --state Tests/Fixtures/state/metrics-improvements.json`. *Greg's
look.* Acceptance note: Greg accepts a real candidate raised by a real run, and later reads its verdict here.

**Out of scope** New figures beyond SPEC's categories.

---

### S-67 — A pull request is followed until it merges

**Feature** F-20 — Pull request landings.

**Owns** new `Sources/CroisquesseinKit/Forge/PullRequestAdapter.swift` (protocol and command adapter),
`Forge/PullRequestFollower.swift`; `Loop/Outcome.swift` (the pull request outcome); new
`Store/Migrations/M00xPullRequests.swift` and its line in `Schema.swift`; `Inbox/InboxItem.swift` (an "awaiting merge"
kind; INTERFACE's file, taken when no INTERFACE slice touching it is in flight); new
`Sources/CroisquesseinUI/Settings/PullRequestSettingsSection.swift`, `Resources/PullRequestSettings.xcstrings`, and its
line in `SettingsView.swift`; new `Tests/Fixtures/bin/pr-status` (prints the next state of a scripted sequence),
`Tests/Fixtures/forge/merged.json`, `closed.json`, `check-failed.json`, `no-auto-merge.json`,
`Tests/Fixtures/receipts/pull-request.md`, `Tests/Fixtures/scenarios/pr-landing.json`; `docs/ADAPTERS.md` (the pull
request status contract); new `Tests/CroisquesseinKitTests/PullRequestTests.swift`.

**Context** [Pull request landings](SPEC.md#pull-request-landings). [D-18](DECISIONS.md) is this repository's own
landing and the reference setup's shape: `gh pr merge --squash --auto`. The trap that makes this slice necessary: a
squash merge writes a new commit, so S-41's `rev-list --count origin/master..HEAD` never prints 0 for a real landing.
Confirm by the merge commit the status command reports: after a fetch, `git merge-base --is-ancestor <oid>
origin/master`. A forge that says merged before the fetch shows it is rechecked, never closed early. Contract (one JSON
object): state (open, merged, closed), merge commit, auto-merge set, merge state (clean, behind, blocked, dirty,
unknown), and checks, each with name, state, queued and started times and a log URL. Poll on the injected clock
(default 3 minutes). A waiting pull request is an item state, "awaiting merge", not a session: it holds no account and
no worker slot. A failed check reuses S-41's repair item. A failing status command is never read as merged.

**Tests** in `PullRequestTests.swift`, Swift Testing, with `TempRepo` and `ManualClock`:
- open, then merged with its merge commit on the bare origin: confirmed and closed;
- merged on the forge but the commit not yet on `origin/master`: not closed, rechecked at the next poll;
- closed unmerged: a failed landing, counted as S-43 counts one;
- a failed check: a repair item carrying the branch, the check's name and its log URL;
- open with no auto-merge: one inbox entry, which leaves once auto-merge is set;
- while waiting, the item reads "awaiting merge" and the account's workers in use are unchanged; a status command
  exiting non-zero leaves it waiting with the error shown.

**Demonstrate** A scenario run of `pr-landing`: the export shows each fixture pull request's states and step taken.

**Out of scope** Cancelled checks and branches behind S-68; runner wait S-70.

---

### S-68 — A stalled pull request is brought up to date

**Feature** F-20 — Pull request landings.

**Owns** `Sources/CroisquesseinKit/Forge/PullRequestFollower.swift`; new `Forge/BranchUpdater.swift` (the update command
adapter); `PullRequestSettingsSection.swift` and `PullRequestSettings.xcstrings` (update command, update limit); new
`Tests/Fixtures/bin/pr-update` (records each call; a `#refuse` directive exits 1 with a conflict message),
`Tests/Fixtures/forge/cancelled-then-merged.json`, `behind-then-merged.json`, `refused.json`,
`Tests/Fixtures/scenarios/pr-update.json`; `docs/ADAPTERS.md` (the update contract); `PullRequestTests.swift`.

**Context** [Pull request landings](SPEC.md#pull-request-landings). The incident this answers: on 2026-12-10 this
repository's PR #4 had its queued check cancelled when master moved on, then sat with a cancelled check and auto-merge
set, and nothing noticed until a person asked. Update when the latest check of any required name reads cancelled, or
when the merge state reads behind (GitHub reports that only where the branch must be up to date, so a clean branch
that is merely older is left alone). The update goes through the forge command only (the reference setup's wraps
`gh pr update-branch --rebase`); Croisquessein never pushes. The trap: a cancelled run stays in the check history after
an update starts a new one, so judge only the latest run of each check name by its queued time. A refusal (a conflict)
or a stall after the limit (default two updates) makes S-41's repair item with the command's message. Every update goes
in the decision log with its reason.

**Tests** in `PullRequestTests.swift`, Swift Testing, with `ManualClock`:
- a latest check cancelled: one update call, then the new check passes and the merge is confirmed;
- merge state behind: one update; merge state clean on an older base: no update;
- an older cancelled run followed by a newer passing one: no update;
- a refused update: a repair item carrying the message, and no second call;
- a third stall after two updates: a repair item, and no third call;
- each update is in the decision log with "check cancelled" or "branch behind".

**Demonstrate** A scenario run of `pr-update`: the export shows the fixture forge's calls and the outcome of each
pull request.

**Out of scope** Runner wait and the saturation hold S-70.

---

### S-70 — New work waits while remote CI is saturated

**Feature** F-21 — Remote CI capacity.

**Owns** new `Sources/CroisquesseinKit/Dispatch/RemoteCIHold.swift`; `Dispatch/Dispatcher.swift`; `Forge/PullRequestFollower.swift`
(runner wait); new `Store/Migrations/M00xRunnerWait.swift` and its line in `Schema.swift`; `RemoteCISettingsSection.swift`
and `RemoteCISettings.xcstrings` (threshold, the runner kind each work source's repository needs); new
`Tests/Fixtures/scenarios/remote-ci-hold.json`; new `Tests/CroisquesseinKitTests/RemoteCIHoldTests.swift`.

**Context** [Remote CI](SPEC.md#usage-ledger-and-session-rules). The hold is per repository, not per account: a work
source's repository names the runner kind its CI needs (a setting, default `macos-latest`), and while that kind's queue
is longer than the threshold (default 5), automatic dispatch (S-37) starts nothing there and logs "remote CI
saturated". A manual drop (S-34) on a saturated repository asks for an explicit override and logs it, like S-37's tier
override. A running session is never stopped. Missing data never holds: "no data", or a reading older than three
intervals, logs "remote CI unknown" and dispatches, because a guard that blocks on its own blindness would stall every
user without the command. Runner wait is a merged pull request's first required check, from queued to started (S-67's
check times), stored with its item for metrics to read later.

**Tests** in `RemoteCIHoldTests.swift`, Swift Testing, with `ManualClock`:
- macOS queue 12 against threshold 5: Dispatch starts nothing in a macOS repository and logs "remote CI saturated";
- queue 4: the item starts;
- a repository whose runner kind is `ubuntu-latest` is not held by a saturated macOS queue;
- saturation beginning mid-session does not stop the session;
- "no data" and a reading three intervals old each dispatch, logging "remote CI unknown";
- a manual drop on a saturated repository proceeds only with the override, which is logged;
- a merged pull request's runner wait is stored with its item.

**Demonstrate** A scenario run of `remote-ci-hold`: the export's decision log shows the hold, the release and the wait.

**Out of scope** The card S-71; figures over runner wait, which are metrics' (S-55) to add.

---

### S-72 — A push refused by branch protection raises a rules flag

**Feature** F-19 — Continuous improvement.

**Owns** `Sources/CroisquesseinKit/Improve/FrictionFlags.swift`; new `Improve/RefusedPush.swift`;
`ImprovementSettingsSection.swift` and `ImprovementSettings.xcstrings` (refusal patterns, instruction file names); new
`Tests/Fixtures/streams/claude-push-refused.jsonl`, `Tests/Fixtures/scenarios/refused-push.json`;
`Tests/CroisquesseinKitTests/FrictionFlagTests.swift`.

**Context** [Measured friction](SPEC.md#measured-friction) and [Recurrence](SPEC.md#recurrence-and-candidates). On
2026-12-10 both Signalbox repositories' `CLAUDE.md` still said to push to `master` after the remote began refusing it,
so every worker following them was refused. Read the session's tool results (S-21's record) where the command is a
`git push` and the output matches a refusal pattern (a setting; defaults `GH006`, `protected branch hook declined`,
`Changes must be made through a pull request`). The flag is rules-and-skills, its target the first instruction file
(a setting; default `CLAUDE.md`, then `AGENTS.md`) present in the worktree, its evidence the command and the matching
lines. One flag per session however often the worker retries. It counts for recurrence as a note does (S-62's
distinct items in the window), not by the consecutive rule, because a refusal is a fact rather than spread. A push
refused for any other reason (behind, rejected non-fast-forward) is not this flag.

**Tests** in `FrictionFlagTests.swift`, Swift Testing, over fixture streams:
- a refused push gives one rules-and-skills flag targeting `CLAUDE.md`, with the command and message;
- three refused retries in one session still give one flag;
- a non-fast-forward rejection gives none;
- a worktree with only `AGENTS.md` targets `AGENTS.md`;
- refused-push flags on three items raise a candidate; on two they do not.

**Demonstrate** A scenario run of `refused-push`: the export shows the flag with its evidence and the candidate.

**Out of scope** Editing instruction files, which is the filed improvement's worker's job (S-63).

---

### S-74 — Held results land together

**Feature** F-22 — Held results.

**Owns** new `Sources/CroisquesseinKit/Loop/HeldBatch.swift`; `Loop/Milestones.swift` (the trigger);
`HeldSettingsSection.swift` and `HeldSettings.xcstrings` (batch size, the landing class's prompt); new
`Tests/Fixtures/scenarios/held-batch.json`; new `Tests/CroisquesseinKitTests/HeldBatchTests.swift`.

**Context** [Held results](SPEC.md#held-results). At a milestone (S-44), or once the held count reaches the batch size
(default 3), make one worktree from `origin/master` through S-19's worktree code and cherry-pick each held branch's
commits in the order they were held. A conflict aborts that one pick (`git cherry-pick --abort`) and leaves it apart;
the rest continue. Then queue one tier-1 landing item inside Croisquessein, as S-41 queues a repair item, whose brief
is the landing class's prompt (a setting, through S-34's templates) naming the combined branch, plus one landing item
per conflicting result. Croisquessein builds the branch and never pushes it: a worker lands it through the repository's
own landing, and S-41 or S-67 confirms. Once the combined landing is confirmed, each held record clears and its
worktree is removed. A held branch that has vanished is reported in the decision log and skipped.

**Tests** in `HeldBatchTests.swift`, Swift Testing, with `TempRepo`:
- three held tracker-only results give one branch from `origin/master` holding their three commits in order, and one
  tier-1 landing item;
- when the second conflicts, the combined branch holds the first and third, and the second gets its own landing item;
- two held results and no milestone: nothing is combined;
- the combined landing confirmed: every held record is cleared and its worktree removed;
- a vanished held branch is logged and skipped while the others combine.

**Demonstrate** A scenario run of `held-batch`: the export shows the combined branch's commits and the landing items.

**Out of scope** Any landing by Croisquessein itself.

---

### S-76 — A past run replays against changed settings

**Feature** F-23 — Replay.

**Owns** new `Sources/CroisquesseinKit/Dispatch/Replay.swift`; new `Sources/croisquessein-dev/ReplayCommand.swift` and its
line in `main.swift`; new `Tests/Fixtures/replay/night.json` (a stored run with its decisions and inputs),
`replay/reserve-70.json`, `replay/tier-rule.json`; new `Tests/CroisquesseinKitTests/ReplayTests.swift`.

**Context** [Replay](SPEC.md#metrics-and-config-versioning). Re-run the same pure decisions, S-28's eligibility, S-37's
account choice, S-40's order and S-48's tiers, over each recorded decision's inputs (S-75) with the changed settings
applied. Never read the live queue or ledger and never launch: replay is arithmetic over records. The trap: later
decisions depend on earlier ones, because a different account choice changes the ledger after it, and replay does not
simulate that. It judges each decision on its own recorded inputs, and the export says so in its header. Export per
decision: unchanged, or changed with the old choice, the new one and both reasons. Decisions without inputs are listed
"not replayable", never guessed. The run comes from S-42's run records.

**Tests** in `ReplayTests.swift`, Swift Testing, with `FakeProcessRunner`:
- replay with unchanged settings reports no changed decision;
- with the reserve at 70%, the decision made at 75% Claude usage changes to Codex, with both reasons;
- a changed tier rule changes the decision it governs and no other;
- decisions without inputs are listed "not replayable";
- nothing is launched: the fake process runner records no calls.

**Demonstrate** `swift run croisquessein-dev replay --run Tests/Fixtures/replay/night.json --settings
Tests/Fixtures/replay/reserve-70.json --export <dir>/out.json`: the export lists the one changed decision. Acceptance note:
Greg replays a real night against a changed reserve.

**Out of scope** A view for replay; simulating later decisions forward.

### S-78 — The window shows live usage and remote CI

**Feature** F-09 — Usage ledger and session rules; F-21 — Remote CI capacity.

**Owns** `Service/LiveState.swift`, `RunService.swift`, `ServiceProtocol.swift` (usage settings); `MenuBarModel.swift`,
`MenuBarContent.swift` (given the live ledger); new `Sources/CroisquesseinUI/Settings/UsageSettingsSection.swift`,
`Resources/UsageSettings.xcstrings` and its line in `SettingsView.swift`; `LiveStateTests.swift`; new
`Tests/CroisquesseinUITests/UsageSettingsTests.swift`.

**Context** [Usage ledger](SPEC.md#usage-ledger-and-session-rules). `Ledger` (S-26 to S-30) and `RemoteCI` (S-69) are
built only in scenarios. The agent owns one of each. `UsageSettings` has a stored key, `usage.settings`, and no way to
set it: add the request and the section, each path with its default shown. Refresh the ledger every minute and let
`RemoteCI.run()` keep its own interval. Claude Code's figure comes from a file its status line writes
(`docs/ADAPTERS.md`, Usage sources): until the user sets that up the windows read "no data", and the section says so
rather than showing zero. Both actors keep the last good answer on a failure; pass that on, do not add a second cache.
`LedgerState.bestAccount` needs a dispatcher and stays nil until S-83.

**Tests** Swift Testing, with `ManualClock` and the usage and forge fixtures:
- both accounts' reported windows are in the snapshot with their source and age;
- a changed status file changes the figure after the interval, not before;
- an unreadable source keeps the last figure with its failure; an unset one reads "no data";
- a relaunched service keeps a cooling account cooling, from the store;
- the fixture CI command's queue is in the snapshot; no command reads "no data", never zero;
- the section reads and writes the stored paths; strings carry all five locales.
Strike ledger and remoteCI from S-77's table.

**Demonstrate** `croisquessein-dev service` with the usage fixtures, exported and drawn as `--view accounts` in both
appearances; change the status file and export again.

**Out of scope** The best account and refusals at dispatch S-83; holding work for a saturated queue S-70.

### S-79 — Canaries and renders run from the running app

**Feature** F-05 — Config rendering and canaries.

**Owns** new `Sources/CroisquesseinKit/Service/EngineAdapters.swift` (both CLI adapters, from the stored settings);
`ServiceProtocol.swift` (render now, run canaries), `RunService.swift`; new
`Sources/CroisquesseinUI/Service/ServiceConfigActions.swift`; `MainWindow.swift` (passes `\.configActions`); new
`Tests/CroisquesseinKitTests/EngineAdaptersTests.swift`; `RunServiceTests.swift`.

**Context** [Canary check](SPEC.md#canary-check); [D-35](DECISIONS.md), whose "whichever slice first gives the window live
state" is this one for the Config view; D-27. Nothing in the app runs a canary today, and an account whose canary is
due takes no work (S-28), so **until this lands every real dispatch would be refused**. Build the adapters in one
place, because S-83 needs the same two: the executable `CLILocator` finds on the stored search path, the environment
policy (S-25), the stop settings (S-18). A changed setting rebuilds them, never under a running session. Checks keep
S-13's 30-minute limit. A render that leaves a canary due starts it without being asked, once, inside that limit: each
one costs tokens. The trap: the agent runs under launchd, whose environment is nearly empty, so a CLI that works in
Terminal can be missing its folder or `node` here; the reason must name what was not found.

**Tests** Swift Testing, with `ManualClock`, the fake CLIs and a temporary home:
- each stored setting reaches its adapter: search path, added variables and paths, grace period, stop command;
- a CLI not on the path gives no adapter, and its account's reason names the CLI;
- run canaries moves both tools from due to configured; a wrong answer reads unconfigured with the reason;
- a second run inside 30 minutes launches nothing;
- a settled source edit renders, then runs each due canary once;
- the window's Re-render and Re-run canaries send their requests; with no service they stay dimmed.

**Demonstrate** `croisquessein-dev service` with the fake CLIs: export, run canaries, export again, both drawn as `--view
config`. Acceptance note: both real CLIs pass a canary from the installed app.

**Out of scope** Launching work S-83; the account card's Run canary S-89.

### S-81 — Runaway rules are set in Settings

**Feature** F-08 — Runaway detection and environment.

**Owns** `ServiceProtocol.swift`, `RunService.swift`, `MenuBarModel.swift` (the setting); new
`Sources/CroisquesseinUI/Settings/RunawaySettingsSection.swift`, `Resources/RunawaySettings.xcstrings` and its line in
`SettingsView.swift`; `Safety/RunawayMonitor.swift` (the ranges); new
`Tests/CroisquesseinUITests/RunawaySettingsTests.swift`; `docs/ADAPTERS.md` (lease status: where it is set).

**Context** [Safety](SPEC.md#safety). `RunawaySettings` (S-23, S-24) is stored under `runaway.settings` and nothing but a
test can set it ([D-46](DECISIONS.md), [D-51](DECISIONS.md)). It matters before any real session runs: with no lease
status command, a worker waiting its turn for a build for 15 minutes while spending tokens is stopped as stuck, and on
a Mac that queues its builds that is an ordinary wait. The section sets the command, the quiet minutes, the repeat
limit and the burn multiple, with SPEC's defaults shown, and says in plain words what an empty command means. Each
account's maximum length, turns and child agents belong to its card (S-57, S-89): show them here read only, "not set"
when unset, never an invented default.

**Tests** Swift Testing, with `InProcessServiceConnector`:
- every field stored through the service reads back after the store reopens;
- an empty command gives no lease adapter; a set one gives S-23's command adapter with `{worktree}` filled in;
- quiet minutes under 1, a repeat limit under 1 and a burn multiple of 1 or less are refused with the reason;
- setting one field leaves the others and each account's limits as they were;
- strings carry all five locales, with plural minutes.

**Demonstrate** `croisquessein-dev service` sets the fixture `lease-status` command, boots the agent out, loads it again and
exports the settings; a burn multiple of 0 comes back refused.

**Out of scope** Running sessions under the rules S-82; the per-account limits S-57.

### S-83 — A drop or Dispatch in the running app starts a real session

**Feature** F-11 — Manual dispatch.

**Owns** new `Sources/CroisquesseinKit/Service/Engine.swift` (the one dispatcher and the items in hand);
`ServiceProtocol.swift` (dispatch, drop, set tier, park, with their answers), `RunService.swift`, `ServiceClient.swift`,
`LiveState.swift` (best account, departures); new `Sources/CroisquesseinUI/Service/ServiceWorkActions.swift`;
`MainWindow.swift` (passes `\.dispatchActions` and `\.boardActions`); new `Tests/CroisquesseinKitTests/EngineTests.swift`.

**Context** [Dispatcher](SPEC.md#work-model-and-dispatcher); D-42 and [D-44](DECISIONS.md). The engine joins what the
earlier slices left in the agent: the work source (S-77), ledger (S-78), adapters (S-79), checkouts (S-80), runaway
settings (S-81) and `ItemWorker` (S-82), with a run folder per agent launch and S-48's tier rule if it has landed. A
started item belongs to the agent, not to the request that asked. The trap: `ServiceClient` sends a request again when
its connection drops, and every request so far was safe to repeat. A dispatch is not: give each an id, and answer a
repeat with the first answer. Refusals keep S-34's text. Prompt templates are empty until the user writes them, and a
headless CLI can do only what the user's own CLI settings allow it unasked: add no permission flag (D-42, S-25).

**Tests** Swift Testing, with `TempRepo`, the fake CLIs and `InProcessServiceConnector`:
- a drop on Codex makes the worktree and brief, launches the fake Codex and logs "chosen by hand";
- Dispatch picks D-08's account; with none free it answers with the wait and starts nothing;
- the client disconnecting mid-session changes nothing: the session is captured and its lease released;
- the same request id twice starts one session and gives one answer;
- no checkout, no template, a due canary and a paused account each refuse with their reason and write nothing;
- a tier change and a park read back in the snapshot's next decision; the best account is in the snapshot.

**Demonstrate** `croisquessein-dev service` dispatches a fixture item, then exports until it has ended. Acceptance note:
Greg drops one real tier-1 item on an account and it lands.

**Out of scope** Showing the session live S-84; runs S-87; recovering after a crash S-86.

### S-84 — The window shows the sessions the agent is running

**Feature** F-10 — Board, accounts and sessions.

**Owns** new `Sources/CroisquesseinKit/Service/LiveSessions.swift`; `Loop/ItemWorker.swift` (reports progress);
`Service/Engine.swift`, `LiveState.swift`, `ServiceProtocol.swift` (stop cleanly), `RunService.swift`; new
`Sources/CroisquesseinUI/Service/ServiceSessionActions.swift`; `MainWindow.swift` (passes `\.sessionActions`),
`MenuBarModel.swift` (live sessions for the icon); new `Tests/CroisquesseinKitTests/LiveSessionsTests.swift`.

**Context** [Main window](SPEC.md#main-window), Sessions; S-35's `LiveSession`, S-38's hand-off and S-39's icon states,
which have only ever been drawn from fixtures. Everything needed is already measured: tokens and the output tail on
the `AgentSession`, checks, leases and rule states from the supervision's `progress`. That stream has one reader, so
`LiveSessions` is it and everyone else asks `LiveSessions`. The diffstat comes from git: read it at the monitor's
minute check, not on each of the window's two-second reads. Keep a bounded tail. A parked or handed-off session stays
in the list as S-35 and S-38 draw it; a finished one leaves with its capture. Stop cleanly is S-18's, through the
account's adapter.

**Tests** Swift Testing, with `ManualClock` and the fake CLIs:
- a running session is in the snapshot with item, account, start, worktree and tail; tokens rise as events arrive;
- the diffstat changes at the check after an edit and git is not run between checks;
- a lease the fixture command reports shows as held, then waited on;
- a hand-off names the account it is going to, then the session shows there;
- Stop cleanly ends the session, captured as stopped, its lease released; an unknown item is refused;
- the menu bar icon reads running with one session and idle after it ends. Strike sessions from S-77's table.

**Demonstrate** `croisquessein-dev service` dispatches a slow fake session and exports twice while it runs: `--view sessions`
of each, in both appearances, then Stop cleanly and a third export.

**Out of scope** Sessions left by a crashed agent S-86.

### S-85 — Landed and abandoned worktrees are cleared

**Feature** F-07 — Worktrees, snapshots and hand-off.

**Owns** new `Sources/CroisquesseinKit/Worktrees/WorktreeSweeper.swift`; `Loop/ItemWorker.swift` (after an outcome);
`Service/Engine.swift` (at start, then daily); new `Tests/CroisquesseinKitTests/WorktreeSweeperTests.swift`.

**Context** [Execution](SPEC.md#execution-checkpoints-and-hand-off): a worktree is removed once its item is confirmed
landed and it is clean, or after the configured time once abandoned, and its branch is kept. S-19 wrote both removals,
`WorktreeManager.removeIfLanded` and `removeIfAbandoned`, and no code outside a scenario calls either, so every item
ever run would leave its worktree on the disk. "Landed" is S-41's `closed` step and nothing weaker: a worker's own
"landed" and an unconfirmed landing both keep the worktree. One with a live lease, a running session or a dependent
stacked on its branch (S-41's `stackBase`) stays. Only worktrees in Croisquessein's own store are considered; never list the
folder and remove what is found there. An abandoned one is snapshotted before it is removed, as S-19 does.

**Tests** Swift Testing, with `TempRepo` and `ManualClock`:
- an item closed as landed loses its clean worktree and keeps its branch;
- a dirty one stays, with the reason logged; an unconfirmed landing stays;
- one with a live lease stays past the abandon time;
- one a built item's dependent is stacked on stays until the dependent has closed;
- one past the abandon time is snapshotted, then removed; a day before, it stays;
- a folder under the root that the store does not know is untouched.

**Demonstrate** `croisquessein-dev service` works a fixture item to a confirmed landing: `git worktree list` in the fixture
clone no longer names it, and its branch is still there.

**Out of scope** Deleting branches; snapshots' hidden refs.

### S-86 — A restarted agent settles what it left running

**Feature** F-07 — Worktrees, snapshots and hand-off; F-01 — Native foundation.

**Owns** new `Sources/CroisquesseinKit/Service/Recovery.swift`; new `Store/Migrations/M00xRunningSessions.swift` and its line in
`Schema.swift`; `Loop/ItemWorker.swift` (records each session's process as it starts watching it);
`Service/Engine.swift`; new `Tests/CroisquesseinKitTests/RecoveryTests.swift`.

**Context** [D-06](DECISIONS.md) and S-59: launchd brings the agent back after a crash. What it comes back to is
unhandled: the item's lease is live in the store for ever, so the item can never be dispatched again, and its CLI,
in a process group of its own, may still be running with nobody reading it. Store each session's process group and
start time in a table of their own, keyed by item and repository. At start, before anything is dispatched: for each live lease, stop what is left of its group,
take a snapshot, record the session as crashed, release the lease. The resume policy (S-50) then decides as for any
other stop. The trap: process ids are reused, so a group is stopped only when its leader's start time and executable
also match; anything else is left alone and logged. An agent booted out on purpose stops its sessions cleanly first.

**Tests** Swift Testing, with `TempRepo`, the fake CLIs and `ManualClock`:
- a live lease whose process has gone is recorded as crashed and released, and the item dispatches again;
- a surviving fake session is stopped, and a sibling process outside its group is not;
- a process group whose leader started at another time is never signalled, and the lease is still released;
- uncommitted work in the worktree is in the snapshot taken at recovery;
- a run with no stop recorded is stored as stopped, "agent restarted", naming its item;
- recovery finishes before the first dispatch is accepted; running it twice changes nothing.

**Demonstrate** `croisquessein-dev service` dispatches a slow fake session; kill the agent; once launchd has brought it
back, export: the session reads crashed, the item has no lease, and it dispatches again.

**Out of scope** Carrying an unattended run on after a restart: it stops with its reason, and the user starts another.

### S-87 — An unattended run lives in the background agent

**Feature** F-12 — The unattended work loop.

**Owns** new `Sources/CroisquesseinKit/Service/RunHost.swift`; `ServiceProtocol.swift` (start, schedule, stop a run),
`RunService.swift`, `Service/Engine.swift`, `LiveState.swift` (the run's state); `RunControl/RunControlModel.swift` (drives
the service); `MenuBarModel.swift` (Start unattended); new `Tests/CroisquesseinKitTests/RunHostTests.swift`;
`RunControlTests.swift`.

**Context** [Gates and modes](SPEC.md#gates-and-modes), [D-06](DECISIONS.md): runs survive the app quitting. S-42 to S-46
build the run and S-45 the control, on fixtures; nothing starts an `UnattendedRun` for real ([D-48](DECISIONS.md)). The
agent holds one run at a time, over the engine's own dispatcher and `ItemWorker`, so a run and a hand dispatch share one
set of leases and one ledger, and an item in hand is passed over by the run. S-45's scheduled start moves to the agent
too: a schedule kept by the app would not fire with the app closed. Stopping a run ends it at the item boundary by
default; stopping now is a clean stop of the session. The merge queue and outcome commands run with the agent's bare
environment, as in S-79. Keep the Mac awake while a run is going, and only then.

**Tests** Swift Testing, with `ManualClock`, the fake CLIs and `InProcessServiceConnector`:
- a run of bound 2 works two items after the client has disconnected, and its stop reads back;
- a second start while a run is going is refused, naming the run;
- an item dispatched by hand is not taken by the run, nor the other way round;
- stop finishes the item in hand and takes no other; stop now ends its session cleanly;
- a run scheduled for a reset starts with no client connected, and survives a relaunch of the service;
- the sleep assertion is held from start to stop and released on every stop reason.

**Demonstrate** `croisquessein-dev service` starts `unattended.json` with bound 2, disconnects, and exports when it has
stopped. Acceptance note: Greg leaves a real run of bound 2 overnight.

**Out of scope** Answering its gates S-88; telling anyone it finished S-90.

### S-88 — Gates and the inbox are answered through the agent

**Feature** F-12 — The unattended work loop; F-14 — Inbox, notifications and morning summary.

**Owns** new `Sources/CroisquesseinKit/Service/HumanAnswers.swift`; `ServiceProtocol.swift` (answer a gate, act on an inbox
entry), `RunService.swift`, `Service/RunHost.swift`, `LiveState.swift` (the open gate or digest, the inbox); new
`Sources/CroisquesseinUI/Service/ServiceInboxActions.swift`; `MainWindow.swift` (presents the sheets, passes the actions); new
`Tests/CroisquesseinKitTests/HumanAnswersTests.swift`.

**Context** [Gates and modes](SPEC.md#gates-and-modes), [Inbox](SPEC.md#inbox-notifications-and-morning-summary). S-44's
sheets and S-51 and S-52's inbox are built on fixtures and scenarios; this puts them in front of the agent's run. An
attended run waits in the agent, so the app can be closed and reopened with the gate still open. An unattended run
never waits: it logs the digest and goes on. Carry an inbox action as one request holding the action's own value, so
that S-63's Accept and Drop need no request of their own later (S-91 passes them). As in S-83 an answer is not safe to
send twice: each names the gate or entry it answers, and one for something already settled is refused, not applied to
the next gate. The decision tool writes the ruling, never Croisquessein.

**Tests** Swift Testing, with `ManualClock`, the fixture commands and `InProcessServiceConnector`:
- an attended run starts nothing until its gate is answered; Continue starts it and Stop ends it;
- an open gate reads back for a client that connects later;
- an answer to a gate already settled is refused and leaves the next gate open;
- an unattended run's digest is in the snapshot and the run does not wait;
- Requeue makes a parked item eligible; Answer runs the decision tool once, even when the request is repeated;
- a failing decision tool keeps its entry, with the tool's error.

**Demonstrate** `croisquessein-dev service` starts an attended fixture run, exports the open gate, answers Continue and
exports again; then requeues a parked fixture item.

**Out of scope** Notifying S-90; improvement candidates S-91.

### S-89 — Account cards act through the agent

**Feature** F-10 — Board, accounts and sessions.

**Owns** new `Sources/CroisquesseinUI/Service/ServiceAccountActions.swift`; `MainWindow.swift` (passes the card's actions);
`Accounts/AccountsViewModel.swift`; `ServiceProtocol.swift` and `RunService.swift` (one account's canary); new
`Tests/CroisquesseinUITests/ServiceAccountActionsTests.swift`.

**Context** [Main window](SPEC.md#main-window), Accounts; S-57 builds the card's Pause, Resume, Set rules and Run canary
against fixtures. Their requests mostly exist: pause (S-08), account rules (S-28), runaway limits (S-81), canaries
(S-79, for both tools at once). A card writes one account's values, and the stored rules hold every account's, so send
a change to one account and let the service merge it: two windows, or the card and Settings, must not undo each other.
A rule changed while a session runs applies to the next decision and does not stop the session (S-57).

**Tests** Swift Testing, with `InProcessServiceConnector`, `ManualClock` and the fake CLIs:
- a reserve of 70% set from the card reads back, and a dispatch there at 72% is refused naming the reserve;
- a change to Codex's rules leaves a change Settings made to Claude Code's in place;
- a maximum session length set from the card reaches the next session's supervision, and not the running one;
- Run canary asks only that account's CLI, and inside 30 minutes launches nothing and says when it may;
- Pause refuses new work and leaves the running session alone;
- with no service the card's actions are dimmed.

**Demonstrate** `croisquessein-dev service` sends the card's requests with Codex at 72%, dispatches, and exports: `--view
accounts` shows the reserve and the answer names it.

**Out of scope** Rules SPEC does not name.

### S-90 — Notifications and the morning summary come from real runs

**Feature** F-14 — Inbox, notifications and morning summary.

**Owns** new `Sources/CroisquesseinKit/Service/NotificationHost.swift`; `ServiceProtocol.swift` (what is waiting to be
posted, and that it was), `RunService.swift`; `Notify/UserNotifier.swift`; `App/Croisquessein/CroisquesseinApp.swift` or
`App/CroisquesseinAgent/main.swift`, whichever posts; new `Tests/CroisquesseinKitTests/NotificationHostTests.swift`.

**Context** [Notifications](SPEC.md#inbox-notifications-and-morning-summary). S-53 and S-54 decide what to post, with a
fake notifier; the run they report on is in the agent (S-87). Settle first which process may post: macOS ties
notifications to an app's bundle, and the agent is a bare executable inside one. Check on a built app and record the
finding as a decision. If the agent may not, it keeps what is due in the store and the app posts it, at once while the
menu bar item is up and on its next launch otherwise; say in Settings that nothing arrives while the app is quit. Each
is marked posted only once it was, so a restart neither loses nor repeats one. Permission is still asked only by the
Settings button.

**Tests** Swift Testing, with `FakeNotifier` and `ManualClock`:
- a run finishing with no window open posts one notification, and a relaunch posts no second;
- a new inbox entry and all accounts cooling each post one;
- one raised while no process could post is posted when one can, with the time it happened;
- quiet hours hold across a relaunch;
- the summary posts once at its time from the agent's records, and once late if the Mac was asleep at that time;
- nothing asks for permission but the Settings action.
Delivery by macOS is not testable here; the notifier's record stands in for it.

**Demonstrate** `croisquessein-dev service` runs a fixture run to its end and exports the posted record. Acceptance note:
Greg gets the morning summary after a real overnight run.

**Out of scope** Phone delivery, an open question in SPEC.

### S-91 — Metrics and improvements are live

**Feature** F-15 — Metrics and config versioning; F-19 — Continuous improvement.

**Owns** new `Sources/CroisquesseinKit/Service/ImprovementHost.swift`; `LiveState.swift` (metrics, improvements),
`ServiceProtocol.swift` (mark landed), `RunService.swift`; `Sources/CroisquesseinUI/Service/ServiceInboxActions.swift` (Accept
and Drop); new `Sources/CroisquesseinUI/Service/ServiceMetricsActions.swift`; `MainWindow.swift`; new
`Tests/CroisquesseinKitTests/ImprovementHostTests.swift`.

**Context** [Metrics](SPEC.md#metrics-and-config-versioning), [Continuous improvement](SPEC.md#continuous-improvement).
S-55's figures, S-60's flags, S-61's notes, S-62's candidates and S-65's checks are computed from stored records, and so
far only scenarios ask for them. The agent does: flags and notes when a session is captured, candidates at a
milestone, checks and figures when an item closes. They read weeks of sessions, so compute on those events and keep the
answer; never on the window's two-second read. A note or flag that cannot be read is recorded as such and never holds
up the item it came from. Accept runs the filing command in the agent with S-88's rule against a repeated request: a
second Accept must not file a second row.

**Tests** Swift Testing, over S-55's fixture month, with the fixture commands:
- the snapshot's figures equal S-55's, and its verdicts S-65's, for the same records;
- closing an item changes the figures; reading the snapshot twice computes them once;
- a captured session with a notes section has its notes stored; an unreadable one is recorded and the item closes;
- Accept files once when the request is repeated, and a failing command keeps the entry with its error;
- Mark landed moves an improvement to waiting for its items.

**Demonstrate** `croisquessein-dev service` over a store seeded with the fixture month, exported and drawn as `--view
metrics` in both appearances; Accept a candidate and show the fixture command's one recorded call.

**Out of scope** New figures or categories.

### S-92 — The agent follows landings between runs

**Feature** F-20 — Pull request landings; F-12 — The unattended work loop; F-24 — Merge queue landings.

**Owns** new `Sources/CroisquesseinKit/Service/LandingWatch.swift`; `Service/Engine.swift`, `LiveState.swift` (items awaiting
their merge); new `Tests/CroisquesseinKitTests/LandingWatchTests.swift`.

**Context** [Pull request landings](SPEC.md#pull-request-landings), [Outcomes](SPEC.md#outcomes): a waiting pull request is
checked every few minutes and holds no worker. S-41's `followQueue` and S-67's follower have to be called by something,
and the run loop is there only during a run: an item dispatched by hand, or the last item of a run, would wait for
ever. `LandingWatch` calls both on a timer in the agent, whether or not a run is going, and is the only caller, so the
two never act on one landing twice; the run reads its results. It sleeps when nothing is waiting. One slow or failing
command must not stop the others' checks, and a forge that cannot be reached is "unconfirmed", never a failed landing
([D-43](DECISIONS.md)). What closes an item also lets its worktree go (S-85).

**Tests** Swift Testing, with `ManualClock` and the fixture commands:
- with no run, a fixture pull request that merges closes its item, and a landed queue entry closes its own;
- a failed check and a rejected queue entry each make one repair item;
- during a run each landing is acted on once;
- an unreachable forge leaves the item waiting, and the other item's check still happens;
- nothing waiting runs no command, and the first waiting item starts the checks;
- waiting items survive a relaunch of the service.

**Demonstrate** `croisquessein-dev service` dispatches a fixture item whose receipt names a pull request; the forge fixture
moves to merged, and the next export shows the item closed with no run ever started.

**Out of scope** What counts as merged S-67; updating a stalled branch S-68.

**Amended 2026-12-11 ([D-55](DECISIONS.md)).** The merge queue is read from Lockkeeper's status file (S-94), not a
command: "a fixture merge queue entry" is a copied Lockkeeper fixture in a status folder, and an unreadable or expired
file leaves its item waiting as an unreachable forge does. S-92 now also waits on S-94.

### S-93 — The real service works a queue end to end

**Feature** F-12 — The unattended work loop; F-01 — Native foundation.

**Owns** new `Tests/CroisquesseinKitTests/EndToEndTests.swift`; new `Tests/Fixtures/queues/end-to-end.json`;
`LiveStateTests.swift` (the table, emptied and removed); `README.md` (the Development preview section);
`docs/DEVELOPMENT.md`.

**Context** [Phasing](SPEC.md#phasing), phase 4's exit. Every engine part was built and proved in a scenario that puts the
parts together itself, which is how 47 slices landed while the running app could not start anything. This is the check
that holds it shut: the real `RunService`, as the agent makes it, with only the CLIs, commands, clock and home
replaced. If it needs a part handed to it that `App/CroisquesseinAgent/main.swift` does not hand over, that part is not
connected: connect it, do not pass it in the test. Remove S-77's table, so a later snapshot part must be filled in the
slice that adds it. The README still says Croisquessein does not dispatch real work; change that here and not before. The
whole check stays within seconds on `ManualClock`: three items, no sleeps, no soak.

**Tests** in `EndToEndTests.swift`, Swift Testing, with `TempRepo`, the fake CLIs and `ManualClock`:
- three items run to confirmed landings with no client connected, one of them handed off at a limit;
- every dispatch, hand-off, outcome and stop is in the decision log with its reason;
- afterwards no lease is live, no session is running and each landed worktree is gone;
- a client that connects at the end reads all of it, and every snapshot part is filled;
- each action the window offers reaches the service: none of its environment actions is nil with a service.

**Demonstrate** `./test/run.sh`, then the same queue through a built app's agent with `croisquessein-dev service`, and the
board, sessions and decision log captured from its export. Acceptance note: one real overnight run on one repository
across both accounts (phase 4's exit).

**Out of scope** A soak run; releasing anything.

### S-94 — A queued item is followed through its Lockkeeper status file

**Feature** F-24 — Merge queue landings.

**Owns** new `Sources/CroisquesseinKit/Loop/QueueObservation.swift`; `Loop/Outcome.swift` (`followQueue()` and the landed
claim read the file); `Loop/LandingCheck.swift` (the `MergeQueue*` types removed); `Scenario/OutcomeScenario.swift`,
`ScenarioRunner.swift` (status folders instead of `mergeQueue`; journeys exported); new `Tests/Fixtures/lockkeeper/`
(lockkeeper S-12's `queue-observation-v2/valid/` fixtures copied unchanged, and a `SOURCE.md` naming the commit);
`scenarios/outcomes.json`; `receipts/merge-queue.json` (removed); new `QueueObservationTests.swift`; `OutcomeTests.swift`; `docs/ADAPTERS.md`.

**Context** [Merge queue landings](SPEC.md#merge-queue-landings), [D-55](DECISIONS.md). Start only once lockkeeper S-12
has landed: read its SPEC §6.2 and §7 and S-12/S-13 briefs in `~/Projects/Tools/lockkeeper` (private), copy only its
fixtures (its D-02), never its code; its landed schema wins over the brief. Only `lockkeeper-observation/v2`; unknown
keys ignored. A file missing, over 1,048,576 bytes, undecodable, of another schema, at or past `expires_at`, observed
ahead of the clock, or naming another `source.key` leaves the item waiting with that reason. `Outcomes` takes each
repository's `{key, home}` as a value (S-95 fills it) and matches `items[]` by branch (`WorktreeManager.branch(for:)`).
`landed` closes; `rejected` or `conflict` makes S-41's repair item: failing tests from `last_red` when it names the
branch, else the item's `detail`, and the log `last_red` names ([D-57](DECISIONS.md) ruled A); `needs-intervention` and `withdrawn`
park with the queue's reason; any other state records a `following the merge queue` row only when state, batch or
stage changes, never for elapsed time. Journey and repository are new optional `OutcomeAction` fields in its stored
JSON: no migration. A repository with no entry closes only on S-41's `LandingCheck`, else records nothing. The trap:
Lockkeeper rebases before landing, so `rev-list` never confirms its landings; for its repositories the file does.

**Tests** in `QueueObservationTests.swift`, `OutcomeTests.swift`, `ManualClock`, `TempRepo`; other states edit a copy:
- every copied fixture decodes; its gating branch reads batch id, tier and stage;
- another schema, 1 MiB plus one byte, truncated JSON, another key and a file at `expires_at` each leave the item
  waiting with that reason; one second earlier it is current;
- landed closes; rejected makes one repair item with `last_red`'s two ids; conflict one with the item's detail;
- needs-intervention and withdrawn park with the queue's reason; a read moving only elapsed time records nothing;
- no entry for the repository: a branch on the remote closes, one not on it records nothing, never a failed landing.

**Demonstrate** A scenario run of `outcomes`: one item closed from the file, a repair item with two test ids, one gating.

**Out of scope** Settings, and removing the now-unread Merge queue command field and value (S-95 removes them); the
card S-96; dispatching the repair S-97; following between runs S-92.

### S-95 — Each repository's Lockkeeper status folder is set in Settings

**Feature** F-24 — Merge queue landings.

**Owns** new `Sources/CroisquesseinKit/Loop/MergeQueueSettings.swift` (rows of repository, key and home, stored as JSON
under `runs.mergeQueues`, and the bounded read of `<home>/queue-observation-v2.json`); `Loop/Outcome.swift`
(`OutcomeSettings.mergeQueueCommand` and `hasMergeQueue` removed); `Loop/RunLoop.swift` (hands the rows to `Outcomes`);
`Settings/RunSettingsSection.swift` (a Merge queues list replaces the command field); `Resources/RunSettings.xcstrings`
(the `runSettings.outcomes.mergeQueue` keys removed, new keys in five locales); `ServiceProtocol.swift`, `RunService.swift`,
`MenuBarModel.swift`; new `MergeQueueSettingsTests.swift`; `RunOutcomeSettingsTests.swift`, `ServiceClientTests.swift`; `docs/ADAPTERS.md`.

**Context** Build [D-56](DECISIONS.md) as ruled. This brief assumes its option A, one row per repository: the name the
queue gives it (`owner/name`), its Lockkeeper `key` (Lockkeeper D-12, such as `glass-darkly`) and `home`, the absolute
folder holding the file. If the ruling differs, rewrite this brief first. Open exactly `<home>/queue-observation-v2.json`
as Signalbox's S-76 does: no symlink, a regular file only, at most 1 MiB plus one byte read; no git, no lock, no write.
A path starting `~/` resolves against the given home, as S-80's checkouts do. A repository with no row is not on
Lockkeeper ([D-55](DECISIONS.md)). Control keeps its own list; nothing is shared with Signalbox (D-01). Removing the
command: the `OutcomeSettings` decoder already ignores unknown keys, so a setting stored with `mergeQueueCommand` still
loads and the next save drops it. `Tests/Fixtures/bin/queue` stays: the work source's fake uses it. The trap: the agent
runs as a LaunchAgent, which gets EPERM under `~/BuildDrive` on the Studio, so a home there reads unreadable; real homes
are git common directories under `~/Projects`.

**Tests** Swift Testing, on temporary folders:
- `MergeQueueSettingsTests.swift`: a stored row answers for its repository after a reopen; another repository has none;
- a relative home, a repeated repository, a repeated key and an empty key are each refused with the reason, not stored;
- a symlink at the file's name and a folder in its place each read unreadable; the folder is unchanged after ten reads;
- a home whose file names another key reads "identity mismatch" and its item is not followed;
- settings stored with `mergeQueueCommand` load, and saving them again drops it;
- `RunOutcomeSettingsTests.swift`: the Merge queues strings in all five locales, and no Merge queue command key;
- `ServiceClientTests.swift`: the rows reach the agent and read back.

**Demonstrate** `croisquessein-dev service` sets a row whose home is a scratch folder holding a copied fixture with its times
moved to now, boots the agent out and back, and exports the row; a home holding another key's file reads "identity mismatch".

**Out of scope** The card's journey S-96; following between runs S-92.

### S-96 — Each queued item's card shows its journey to master

**Feature** F-24 — Merge queue landings.

**Owns** new `Sources/CroisquesseinKit/Snapshot/JourneyState.swift` (each followed item's latest journey) and its
property in `CroisquesseinSnapshot.swift`; `Sources/CroisquesseinUI/Board/BoardViewModel.swift` (`BoardStatus` gains
queued, gating and rejected; a journey line), `Board/ItemCard.swift`; `Resources/Board.xcstrings`; new
`Tests/Fixtures/state/board-journey.json`; `Tests/CroisquesseinUITests/BoardViewModelTests.swift`.

**Context** [Merge queue landings](SPEC.md#merge-queue-landings), [D-55](DECISIONS.md): Croisquessein shows only each
item's journey to master. No runner panel: no batch's other members, lease slot, waiting list or prose lane; those are
Signalbox Control's (its S-78 to S-82). One line on the card under its status, from S-94's journey: "Queued · position
3", "Held behind <branch>", "Batch <id> · gating: <stage> · 4 min", "Landing", "Rejected · 2 failing tests" with the
ids in the card's detail, "Not followed: not on Lockkeeper", or the reader's reason when the file cannot be used
("Queue status expired"). Landed uses S-47's landed place and motion unchanged. Elapsed time is `gate.started_at`
against the snapshot's time, so a capture is fixed. S-04's roles with symbol and word, never colour alone; say
"position 3", not an ordinal, since ordinals differ across the five locales. The live journeys reach the window through
S-92; this slice reads the snapshot only.

**Tests** in `BoardViewModelTests.swift`, Swift Testing:
- each journey state gives its status, symbol, word and line;
- a rejected card counts its failing tests with plural rules (`en` one and other, `ja` none) and lists their ids;
- the elapsed time comes from the snapshot's time, not the wall clock;
- an unusable file's reason shows and the card stays in its column;
- a card with no journey is unchanged: the board fixtures' existing captures match;
- the new strings carry all five locales (S-01's localisation test).

**Demonstrate** The capture pair of `--view board --state Tests/Fixtures/state/board-journey.json`: one card queued at
position 3, one held, one gating in its batch with stage and minutes, one landed, one rejected with two failing tests.

**Out of scope** A runner's view (Signalbox Control); the inbox entry for a parked item S-51; live journeys S-92.

### S-97 — A rejected item goes back to a worker with its branch, failing tests and log

**Feature** F-24 — Merge queue landings.

**Owns** `Sources/CroisquesseinKit/Loop/RunLoop.swift` (`pick` takes an item whose latest step is `repair`);
`Dispatch/BriefWriter.swift` (a repair section; DISPATCH's file, taken when no DISPATCH or IMPROVE slice touching it is
in flight); `Dispatch/Dispatcher.swift` (hands the item's latest repair item to the brief); new
`Tests/Fixtures/scenarios/repair.json`; `RunLoopTests.swift`, `BriefWriterTests.swift`; `docs/ADAPTERS.md` (Dispatch).

**Context** [Outcomes](SPEC.md#outcomes): on rejection a repair worker gets the branch, failing tests and log
([D-55](DECISIONS.md)). S-41 makes repair items and nothing dispatches them: `RunLoop.retries` takes only a failed
outcome or a failed landing, so a rejected item waits for ever. A repair is the item itself again: its queue row is
still open, since it never landed; `WorktreeManager.worktree` reuses its recorded worktree on `croisquessein/<item>`;
the brief is its class's template, then the traps, then a repair section naming the branch, the blocker or failing
test ids, and the log ("not published by the queue" when empty, [D-57](DECISIONS.md)). The worker fixes the branch,
enqueues it again and reports `queued`. S-67's failed-check repair items take the same path. A repair is not a
failure: it counts toward neither S-48's two failures at a tier nor S-43's two failed landings. Lockkeeper's own two
strikes make `needs-intervention`, which S-94 parks, so no repair limit is added here.

**Tests** Swift Testing, `ManualClock`, `TempRepo` and the fake Codex:
- `RunLoopTests.swift`: an item whose latest step is `repair` is picked; one following the merge queue is not;
- its dispatch reuses the item's worktree and branch rather than starting from `origin/master`;
- a repair counts toward neither a tier move nor a failed landing;
- `BriefWriterTests.swift`: the repair section follows the template and traps and names the branch, the two failing
  test ids and the log; an empty log reads "not published by the queue"; no repair item adds nothing;
- a `repair` scenario: rejected, repaired, reported `queued`, then landed in the file and closed.

**Demonstrate** A scenario run of `repair.json`: the export shows the repair item, the second dispatch with its brief
file naming the failing tests, and the item closed once the fixture file says landed.

**Out of scope** Following the item between runs S-92; a stalled pull request S-68.

---

## v1.2.0 — Native remote control

The existing Mac app and an iPad client show one Studio's work. The authenticated
connection comes first, then the live Board and the shared iPad view, then the views and
controls in [the spec](SPEC.md#native-remote-control). [Lane order](LANES.md#native-remote-control)
leaves the earlier milestones in place.

| ID | Slice | Done when | Depends on | Landed | Lane |
| --- | --- | --- | --- | --- | --- |
| S-98 | The Mac connects to the Studio | The Mac app's remote mode names the authenticated agent while the host app window is closed | S-59 | | REMOTE-HOST |
| S-99 | The Mac Board shows the Studio's queue | A fixture row appears in the existing Board and its last update is marked stale when the link drops | S-77; S-98 | | REMOTE-MAC |
| S-100 | The iPad opens the Studio's Board | The iPad app shows the same fixture queue as the Mac in a touch layout | S-99 | | REMOTE-IPAD |
| S-101 | Both Boards show recent outcomes | A worker's reported landing changes to confirmed only when the Studio verifies it | S-92; S-96; S-100 | | REMOTE-BOARD |
| S-102 | Both clients show live Studio sessions | The same running session appears with its lease state and counters on Mac and iPad | S-84; S-100 | | REMOTE-SESSIONS |
| S-103 | Both clients show Studio account capacity | Mac and iPad show the Studio's usage windows, source, reset and pause state for each account | S-78; S-84; S-100 | | REMOTE-ACCOUNTS |
| S-104 | Either client pauses or resumes new account work | Pausing a Studio account from a client makes it ineligible for the next item while its current session continues | S-83; S-103 | | REMOTE-HOST |
| S-105 | Either client stops one Studio session cleanly | Stop on a client ends that exact fixture session through the Studio's existing cleanup path | S-101; S-102; S-104 | | REMOTE-HOST |

### S-98 — The Mac connects to the Studio

**Feature** F-25 — Private connection to the Studio.

**Owns** `App/CroisquesseinAgent/main.swift`, `App/Croisquessein/CroisquesseinApp.swift`,
`Package.swift`, new `Sources/CroisquesseinRemote/` (wire, client, credentials),
`Sources/CroisquesseinKit/Remote/` (host listener and enrollment) and
`Sources/CroisquesseinUI/Remote/` (Mac mode, enrollment and connection status).

**Context** [Connection and visible state](SPEC.md#connection-and-visible-state). Start the
listener beside XPC in the existing agent with the same `RunService`; it opens no store.
Make the first authenticated exchange return only protocol version and host identity.
Keep the endpoint opt-in and explicitly addressed. Host enablement, enrollment and
revocation use a local-only admin surface. In remote mode the Mac scene neither launches
a local agent nor shows its local menu and settings as though they belonged to the host.

**Tests** Swift Testing in `Tests/CroisquesseinKitTests/RemoteListenerTests.swift` and
`Tests/CroisquesseinUITests/RemoteModeTests.swift`, with a fixture identity and isolated credentials
behind injectable storage and connection boundaries:
- Loopback encrypted exchange reports the configured identity. Disabled listener, changed host
  identity, absent or revoked credential, incompatible version and a raw XPC request each fail.
- Credential lookup and revocation are per client. Diagnostic text excludes fixture secrets.
  Switching to remote mode never calls the fake launcher. Local mode retains XPC.
- Connection, refused and incompatible states and accessibility text resolve in en, es, de, fr and ja.

**Demonstrate** Start the bundled agent with a fixture store using [the app launcher](docs/DEVELOPMENT.md#running-the-app).
Close its app window, then connect from a separate remote-mode app. Capture the connected and
refused Mac states in light and dark with the existing headless capture tool.

**Out of scope** Adding the Board to remote mode (S-99). Work data and mutations are absent from this exchange.

### S-99 — The Mac Board shows the Studio's queue

**Feature** F-25 — Private connection to the Studio.

**Owns** `Sources/CroisquesseinKit/Remote/RemoteBoardProjection.swift`,
`Sources/CroisquesseinRemote/RemoteBoardState.swift` and its read model, plus
`Sources/CroisquesseinUI/MainWindow.swift`, `Board/BoardView.swift` and `Remote/`
for explicit mode and Board action availability.

**Context** Reuse `RunService`'s view snapshot and `LiveState.queueState` (S-77). The wire
carries only Board fields; adapt them to the existing Board view, not the complete
`CroisquesseinSnapshot`. Reuse `MainWindowModel`'s clock-driven refresh pattern and
`BoardViewModel`'s status rules. Connection availability and the Studio work source's own
staleness are separate readings.

**Tests** Swift Testing in `RemoteBoardProjectionTests.swift` (Kit) and
`RemoteBoardModelTests.swift` (UI), using the existing manual clock and S-98 connection seam:
- Empty queue renders as empty. A changed fixture row refreshes in order; projection/encoding
  excludes a planted local path, command, credential and decision field.
- Link loss keeps the last rows visibly stale with their update time; reconnect refreshes them.
  Switching host, trust loss or credential refusal clears old rows and disables controls.
  A late reply from the old connection cannot repopulate them.
- Board mutation actions are unavailable remotely through menu, shortcut and drop. Labels
  for fresh/stale/empty resolve in all five locales. Existing local Board tests still pass.

**Demonstrate** Open the Mac app as documented, connect to the fixture agent and change one row.
Use the remote Board's capture entry to record fresh and stale states in both appearances.

**Out of scope** iPad presentation (S-100), recent outcomes (S-101) and remote actions (S-104, S-105).

### S-100 — The iPad opens the Studio's Board

**Feature** F-25 — Private connection to the Studio.

**Owns** `Package.swift`, `App/Croisquessein.xcodeproj/` (iPad target and shared scheme),
new `App/CroisquesseinPad/`, and a portable view target with the Board components reused
by Mac, their presentation state, design tokens and resources. Add iPad build/test instructions
to `docs/DEVELOPMENT.md` and a simulator app-build check to `test/run.sh` within its build lease.

**Context** The current UI target imports the macOS engine and contains AppKit code.
Move only the Board presentation and the design it needs across the dependency boundary;
keep the Mac capture shell, agent/store, CLI adapters and Finder in Mac targets.
Reuse S-98 credentials and S-99 reads; adapt the layout to regular and narrow iPad widths,
with a tap for the dependency detail that the Mac reveals on hover.

**Tests** iPad scheme in the repository's simulator stage; Swift Testing in
`Tests/CroisquesseinRemoteUITests/RemoteBoardPresentationTests.swift` with a fake connection:
- The iPad target links the remote client/shared presentation without the engine or agent.
  Fresh/empty/stale and host trust errors match the Mac's fixture contract.
- Putting the scene in the background ends reads; foreground refreshes. Row selection
  exposes the expected dependency. New navigation/accessibility strings cover all five locales.
- Existing Mac Board capture and interaction tests still pass using the shared presentation.

**Demonstrate** Run the new iPad scheme with a fixture host and capture the Board in both
widths and appearances. On a physical iPad, record enrollment and a refresh over the
private route, including any system networking prompt. Record device evidence separately.

**Out of scope** Porting Mac's Settings, menu bar and capture shell; Sessions and Accounts follow in S-102/S-103.

### S-101 — Both Boards show recent outcomes

**Feature** F-26 — Live work on Mac and iPad.

**Owns** Board projection and wire fields from S-99; shared Board outcome presentation,
Board resources and fixture tests. Keep any S-96 rendering changes in Board files.

**Context** [Remote Board](SPEC.md#connection-and-visible-state). Source outcome and
confirmation through the agent's existing landing state (S-47, S-92, S-96), preserving the
difference between a report, a queued/gating item and a confirmed landing. Publish only a
bounded recent set with item ID, status and date. Reuse the existing card status language
and order by the Studio's event time.

**Tests** Swift Testing in the S-99 projection and S-100 presentation suites:
- Two fixture outcomes render in newest-first order. Worker-reported, queued/gating and
  confirmed are distinct on the card, with confirmation advancing only after the host confirms.
- Empty and overflow fixtures obey the recent-set limit, with no underlying path, raw log
  or receipt in the wire reply. Status and accessibility strings resolve in all five locales.
- Old or incompatible peers receive the S-98 version status when required fields differ.

**Demonstrate** Update a fixture from reported to confirmed via the host landing check and
capture the resulting Mac Board and iPad Board in light and dark. Include both status readings.

**Out of scope** New forge/Lockkeeper reads, direct landing actions and streaming logs.

### S-102 — Both clients show live Studio sessions

**Feature** F-26 — Live work on Mac and iPad.

**Owns** New session projection and wire state in `Remote/`, and portable Sessions row
and view model files moved from `Sources/CroisquesseinUI/Sessions/` as needed. Keep
`FinderWorktreeOpener` with the Mac-only actions. Register Sessions in each client shell.

**Context** [Remote Sessions](SPEC.md#connection-and-visible-state). Use S-84's session
snapshot, the existing `SessionsViewModel` and status marks. Send an opaque execution
identity, display fields and counters. Raw output, diffs, command text and Studio paths
stay on the host. Finder remains a local action on the Studio.

**Tests** Swift Testing in new `RemoteSessionProjectionTests.swift` (Kit) and the shared
`SessionsViewModelTests.swift` coverage for remote state:
- One active session's elapsed, tokens, diffstat and lease state change with the fixture,
  then the active list empties when it finishes. A stopped fixture never appears running.
- Two executions of the same item have distinct identities. Raw output, worktree paths and
  Finder/Stop controls are absent remotely. Local Finder action still opens the supplied fixture URL.
- Empty and stale states use shared status and accessibility strings in all five locales.

**Demonstrate** Let the fixture Studio agent produce one session while each native client's
Sessions view is open. Capture the active and empty states in each client's light and dark appearances.

**Out of scope** Clean stop (S-105), raw output browsing and remote filesystem access.

### S-103 — Both clients show Studio account capacity

**Feature** F-26 — Live work on Mac and iPad.

**Owns** New account projection and wire state in `Remote/`, shared read-only
Accounts cards and view-model portions from `Sources/CroisquesseinUI/Accounts/`,
and the Accounts registration in both client shells.

**Context** [Remote Accounts](SPEC.md#connection-and-visible-state). Reuse S-78's
ledger and the current `AccountsViewModel`/card presentation. Feed active workers
from the Studio session reading (S-84). The host sends usage figures and their source
category, reset, cooldown, pause and worker count. Read time comes from the host.

**Tests** Swift Testing in `RemoteAccountProjectionTests.swift` (Kit) and remote cases
beside `AccountsViewModelTests.swift`:
- Two fixture accounts retain their order; one known and one unavailable usage window
  look distinct and the reset/worker count refresh on both clients.
- Cooldown and pause remain distinct. Source category carries no path or command;
  rules, canary and drag actions are unavailable remotely. Local behavior still passes.
- New source, empty and accessibility text resolve in all five locales.

**Demonstrate** Change a fixture usage window at the Studio and capture the same account
cards on Mac and iPad in light and dark, including a paused and an unavailable account.

**Out of scope** Remote pause/resume (S-104), host account rules, canaries and remote CI administration.

### S-104 — Either client pauses or resumes new account work

**Feature** F-27 — Remote pause and clean stop.

**Owns** Remote account command in `Sources/CroisquesseinRemote/`, authenticated action
handling in `Sources/CroisquesseinKit/Remote/`, account action wiring in the shared Accounts
presentation, and receipt persistence in `Sources/CroisquesseinKit/Store/`.

**Context** [Remote actions](SPEC.md#remote-actions). Route a desired-state pause/resume
to the existing `RunService` pause behavior. Share the host's action receipt boundary
with S-105: claim authenticated client ID plus request ID durably before the side
effect, admit only typed actions and record the result. An interrupted acknowledgement
leaves the client to show an unknown result and re-read. Local XPC retains its own behavior.

**Tests** Swift Testing in `Tests/CroisquesseinKitTests/RemoteActionsTests.swift` and the
shared Accounts model suite with fake connection and fixture store:
- Pause bars the next eligible dispatch there and leaves the current worker alone; resume
  restores normal eligibility. Duplicate request IDs record one effect, including after reconnect.
- Unknown account, malformed or unlisted action and revoked credential produce no change.
  A dropped reply never replays. Link loss disables actions; trust loss or credential refusal
  clears the cached account view and its actions.
- Audit receipt names client, target and result with no credential. Refusal, pending and
  unknown-outcome strings and accessibility labels resolve in all five locales.

**Demonstrate** Pause from one client, observe the Studio fixture's next dispatch avoid that
account, then resume from the other client. Capture both control states in light and dark.

**Out of scope** Pause-all, starting runs, changing rules and stopping an active session (S-105).

### S-105 — Either client stops one Studio session cleanly

**Feature** F-27 — Remote pause and clean stop.

**Owns** Remote session command, atomic target lookup at the session owner, engine bridge
to S-84's stop path, and shared Sessions action wiring. Add cross-device run steps to
`docs/DEVELOPMENT.md` using the scoped fixture agent.

**Context** [Remote actions](SPEC.md#remote-actions). Match S-102's immutable execution ID
at the engine before stopping; item/provider alone can address a replacement worker.
Use S-104's action receipt boundary. Keep S-84's checkpoint, stop and lease behavior;
verify reconnect from fresh reads rather than inferring success from a vanished row.

**Tests** Swift Testing in the S-104 action suite and shared Sessions model suite:
- One stop reaches the existing clean-stop path once and the fixture lease is released.
  Another session continues. An old identity for a replaced execution cannot stop the replacement.
- Disconnect before the reply marks the result unknown, blocks stale controls and never
  sends a second stop. Reconnect refreshes the state without starting another engine.
- Stop progress, refused and finished states resolve in all five locales.

**Demonstrate** With the Studio app closed, open both MacBook and physical iPad clients over
the private route. Check the same queue, recent outcome, running session and account, drop
and restore one link, then stop that isolated fixture session and check its lease on the Studio.
Record host, Mac and iPad evidence separately from CI; capture stop states in both appearances.

**Out of scope** Killing arbitrary processes, rebooting the host, and dispatch or host configuration over the network.

## Parked

Slices deliberately not being built. Invisible to `/do-slice` and `/work-slices`.
