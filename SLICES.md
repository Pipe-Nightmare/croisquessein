# Croisquessein — Slices

These seventy-six slices build v1.0.0 — Claude and Codex, unattended: phases 1 to 4 of
[SPEC.md](SPEC.md#phasing) for the two hooked accounts ([D-02](DECISIONS.md)). The stream stops with the app built:
an unattended run works one repository's backlog across Claude Code and Codex, checkpoints and hands work between
them, stops runaways, keeps its own usage rules, and shows all of it on a designed board, with an inbox, notifications
and metrics; recurring friction is raised as improvements, each checked against the figure it meant to move; landings by pull
request are followed to the merge, remote CI is respected, tracker-only results land together, and a past run can be
replayed against new settings. No slice releases, notarises or uploads anything. Spec: [`SPEC.md`](SPEC.md), which wins where this file
contradicts it. Roadmap: [`ROADMAP.md`](ROADMAP.md); feature coverage: [`ROADMAP-LINKS.md`](ROADMAP-LINKS.md);
ownership, order and the slices ready now: [`LANES.md`](LANES.md).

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

**A work of art.** [SPEC.md → UI](SPEC.md#ui) asks for it and the cut is ordered for it: the mark (S-02), the capture
tool (S-03), the palette and type (S-04) and the motion vocabulary (S-05) come before any view, and every view is built
on them. Bright, saturated colour on a calm ground, Croisquessein's own palette, **never Signalbox's hazard yellow `#FFD400`
on near-black `#111315`**. Motion means something: a live session breathes, a hand-off travels from one account to the
next, a landing lands, and nothing moves for decoration. Every interface slice ends with **a capture pair**, light and
dark, and **Greg's own look** at it is its acceptance: a slice marked *Greg's look* is struck only after he has looked.
Tests and agent review never stand in for that look.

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
| S-02 | Croisquessein's mark and app icon | `docs/brand/` holds the light and dark mark, the light and dark app icon masters and the menu bar glyph, and its README records the palette and Greg's dated approval | — | 2026-12-10, look owed | DESIGN |
| S-03 | A capture renders any view headless in either appearance | The same view captured with `--appearance dark` and `--appearance light` gives a dark-surfaced and a light-surfaced PNG, without opening a window | S-01 | 2026-12-10, look owed | INTERFACE |
| S-04 | Croisquessein's palette, type and surfaces | The specimen capture pair shows a vivid hue per account and per tier, the status roles with symbol and word, and four type styles, every text pair passing its contrast test | S-02; S-03 | 2026-12-10, look owed | INTERFACE |
| S-05 | Motion that means something: breathe, travel, land | The motion specimen's frame strip shows a session mark breathing, a hand-off token travelling from one account to the other, and a card landing | S-04 | 2026-12-10, look owed | INTERFACE |
| S-06 | A beautiful README | The README on GitHub shows the mark matching light or dark, the line, badges, links, a contributing path and the preview banner in both appearances | S-02 | | DESIGN |
| S-07 | The app wears its icon and menu bar glyph | The built app's bundle carries Croisquessein's icon, and its menu bar item draws the glyph as a template image | S-01; S-02 | 2026-12-10, look owed | DESIGN |
| ~~S-08~~ | Runtime state survives a relaunch | Codex paused from the menu bar item is still paused after a relaunch, and a database from a newer Croisquessein is refused with a visible message and left untouched | S-01 | 2026-12-10 | FOUNDATION |
| ~~S-09~~ | Each CLI is found or visibly missing | With the fixture folder as the CLI search path the menu lists both CLIs with their fixture versions; with an empty path both read "not found" | S-08 | 2026-12-10 | FOUNDATION |
| ~~S-10~~ | Runs live in Croisquessein's own background process | After the window closes and the app quits the background agent keeps running, and reopening the app shows the same state | S-08 | 2026-12-10 | FOUNDATION |
| ~~S-11~~ | Codex reads generated rules from the user's config source | Rendering the fixture source writes Codex's rules file with header, shared rules, override and canary line in order, links each skill, and leaves a hand-written target untouched and reported | S-01 | 2026-12-10 | AGENTS |
| ~~S-12~~ | Claude Code's canary file and its import | Rendering writes Claude Code's generated canary file, and a source `CLAUDE.md` that does not import it is reported with the line to add | S-11 | 2026-12-10 | AGENTS |
| ~~S-13~~ | A canary marks each tool configured or unconfigured | A fake Claude answering the current canary passes, a fake Codex answering an old one is marked unconfigured and gets no work, and the menu warns until it passes | S-12; S-17 | 2026-12-10 | AGENTS |
| S-14 | A source edit re-renders once it settles | Two source edits 20 seconds apart give one render 60 seconds after the second, a new canary value, both canaries due and the source commit recorded | S-13 | | AGENTS |
| S-15 | The Config view | The Config capture pair shows the source, each tool's render state and canary, and an unconfigured Codex marked by colour, symbol and words | S-04; S-14 | | INTERFACE |
| ~~S-16~~ | A Claude Code session runs headless and is understood | A scenario run of the fake Claude exports its messages, tool calls, token totals and "completed"; its limit stream exports "limit reached" with the stated reset | S-09 | 2026-12-10 | AGENTS |
| ~~S-17~~ | A Codex session runs headless and is understood | A scenario run of the fake Codex exports its messages, tool calls, token totals and "completed"; its limit stream exports "limit reached" | S-16 | 2026-12-10 | AGENTS |
| S-18 | A clean stop ends only the session's own processes | Stopping a fake session that ignores its first interrupt ends it after the grace period, kills only its own process group, stops its verification, and leaves a sibling process running | S-16 | | AGENTS |
| ~~S-19~~ | Every item gets its own worktree | Starting a fixture item creates its worktree and branch from `origin/master` under the configured root; once landed and clean it is removed with its branch kept, while a dirty one stays | S-09 | 2026-12-10 | AGENTS |
| S-20 | Work is snapshotted to a hidden ref | Three minutes of fixture edits and the CLI's exit each add a commit under `refs/croisquessein/<item>`, while the branch, its index and the agent's commits are unchanged | S-16; S-19 | | AGENTS |
| S-21 | Everything a session leaves is captured on exit | After a fixture session exits, the store and the run folder hold its exit class, receipt, diffstat, stream tail, last test output, tokens, duration, account and config commit | S-14; S-20 | | AGENTS |
| S-22 | A stopped item resumes on the other account | A fixture item stopped at its limit on Claude Code relaunches on Codex in the same worktree, from its snapshot, with a hand-off bundle naming the previous account and exit reason | S-17; S-18; S-21 | | AGENTS |
| S-23 | A stuck or looping session is stopped and parked | A fake session repeating one tool call six times is stopped, snapshotted and parked with the rule named, while one quiet for 20 minutes waiting on a build lease keeps running | S-18; S-21 | | AGENTS |
| S-24 | Burn rate, child agents and maximum length stop a session | Fake sessions burning over three times their normal rate, spawning more child agents than allowed, or passing their maximum length outside lease waits are each stopped with the rule named | S-23 | | AGENTS |
| S-25 | A session sees only its allowlisted environment | A fake CLI's printed environment holds only its adapter's allowlisted variables, its working directory is its worktree, and only its listed paths are opened to it | S-16 | | AGENTS |
| ~~S-26~~ | ~~Each account's usage windows, with their source~~ | ~~Fixture Claude rate limits and Codex session samples give five-hour and weekly percentages with resets tagged "reported", and a missing window reads "no data"~~ | ~~S-17~~ | ~~2026-12-10~~ | ~~LOOP~~ |
| S-27 | A limit error cools the account until its reset | A fixture limit error marks the window full as "inferred" over a reported 40%, cools the account until the stated reset, and a usage probe after it returns the account to work | S-26 | | LOOP |
| S-28 | Reserve and weekly pacing decide whether an account takes new work | At 86% of a window an account refuses new work naming the reserve; ahead of its weekly pace it refuses naming pacing; paused, unconfigured and cooling accounts refuse with their reasons | S-13; S-27 | | LOOP |
| S-29 | Capacity profiles turn tokens into estimated usage | With no reported figure an account's window shows an estimated percentage from tokens over its capacity, starting from the configured guess and relearned after a limit error | S-21; S-27 | | LOOP |
| S-30 | Croisquessein knows each account's next reset | The export names each account's next reset, and a ready item no account can take is held for the earliest reset of an account that could take it | S-28 | | LOOP |
| ~~S-31~~ | The work source fills the queue | The fixture queue command's items and the decisions command's owed decisions appear in rank order, re-read at each item boundary, and a failing command shows its error | S-09 | 2026-12-10 | LOOP |
| S-32 | The board | The board capture pair shows the fixture queue in columns by class and lane, coloured by tier with status badges, and the focused item's dependency lines | S-04; S-31 | 2026-12-10, look owed | INTERFACE |
| S-33 | One card per account | The Accounts capture pair shows each account's usage per window with its source, reset countdown, workers in use and config status, with a cooling account visibly cooling | S-04; S-13; S-27 | | INTERFACE |
| S-34 | An item dropped on an account starts there | Dropping a fixture item on the Codex card creates its worktree, writes its brief, launches the fake Codex and logs that Codex was chosen by hand | S-17; S-19; S-32; S-33 | | LOOP |
| S-35 | Live sessions breathe | The Sessions capture pair shows each live session's item, account, elapsed time, tokens, output tail, diffstat and lease state, its mark breathing across the frame strip | S-05; S-18; S-34 | | INTERFACE |
| S-36 | The decision log | The decision log capture pair lists every decision with its reason, filtered by run, item or account, and choosing one selects its item | S-04; S-34 | | INTERFACE |
| S-37 | Dispatch lets Croisquessein choose the account | Dispatch sends a fixture item to the account D-08's rule picks and logs why the other was passed over; a tier change or park by hand is logged and changes the next choice | S-30; S-34 | | LOOP |
| S-38 | A hand-off travels between account cards | The hand-off frame strip shows the item's token leaving the Claude card and arriving on Codex's, with its Sessions row following | S-05; S-22; S-33; S-35 | | INTERFACE |
| S-39 | The menu bar item reads at a glance | Menu bar captures show the running, idle, needs-attention and all-cooling states, each account's usage and next reset, the session count and Pause all | S-07; S-30; S-33 | | INTERFACE |
| ~~S-40~~ | The ranked order picks the next item | From a fixture queue the next item is the highest-ranked eligible row, waiting rows are skipped with reasons, and an emptied version reports a new cut owed | S-31 | 2026-12-10 | LOOP |
| S-41 | Outcomes are confirmed on the remote | A worker's "landed" closes its item only when `origin/master..HEAD` counts 0 on a fixture remote, and queued, built, blocked, deferred, escalated and failed each take their next step | S-21; S-40 | | LOOP |
| S-42 | An unattended run works the queue to its bound | An unattended run over a three-item fixture queue with bound 2 takes two items across both accounts, logs every decision, writes its run folder and stops at its bound | S-22; S-37; S-41 | | LOOP |
| S-43 | An unattended run stops for the right reason | Fixture runs stop on nothing eligible after their recheck window, on two consecutive escalations, on a landing failing twice and on a hard ask, each naming its reason | S-42 | | LOOP |
| S-44 | The up-front gate and milestone digests | An attended run opens one gate listing owed decisions, maintainer rows and the plan with its bound; after five items a digest offers continue, re-plan or stop | S-42 | | LOOP |
| S-45 | The run control | The toolbar capture shows manual, attended and unattended with the bound, and a run scheduled for a reset starts when the fixture clock reaches it | S-39; S-44 | | INTERFACE |
| S-46 | Two workers side by side only when they cannot collide | Two fixture items with disjoint owned files and landings run together, two sharing a file run one at a time, and a third waits unless explicitly requested | S-42 | | LOOP |
| S-47 | A landing lands on the board | The frame strip of a confirmed landing shows the item's card settling into its landed place, and an unconfirmed "landed" report does not move | S-05; S-32; S-41 | | INTERFACE |
| S-48 | Tiers decide eligibility and failures escalate | An untiered item is treated as tier 2, an item failing twice at a tier moves up one with the reason logged, and no account is given a tier it is not allowed | S-37; S-41 | | LOOP |
| S-49 | An item goes only where its size fits | An item estimated above an account's remaining budget is not sent there, its estimate is refined after each completed item, and the reason is logged | S-29; S-48 | | LOOP |
| S-50 | Stopped items resume by policy | A stopped item others depend on resumes on any eligible account at once, one nothing depends on waits for its own account's reset, and the fourth hand-off parks it | S-22; S-30; S-40 | | LOOP |
| S-51 | One inbox for everything that needs a human | The Inbox capture pair lists, newest first, a deferred decision, a gate digest, a built item, a runaway stop, a hand-off-limit park and a failed canary, each with reason, last output and snapshot diff | S-13; S-23; S-41; S-44; S-50 | | INTERFACE |
| S-52 | Answering from the inbox | Answering a fixture decision calls the decision tool with the ruling and the row leaves when the decisions command stops listing it; requeue, re-tier and drop each log | S-51 | | LOOP |
| S-53 | Mac notifications with quiet hours | Inbox items, all accounts cooling and a finished unattended run each post through the notifier, quiet hours hold the kinds not chosen, and permission is asked only from Settings | S-36; S-51 | | LOOP |
| S-54 | The morning summary | At the set time one notification lists items landed, items parked and why, the inbox count, cooling accounts with their resets, and tokens per account | S-29; S-53 | | LOOP |
| S-55 | Metrics per account, split by config commit | From a fixture month of sessions the export gives each account's 7- and 30-day figures, and the same figures split by two config commits | S-23; S-27; S-48 | | LOOP |
| S-56 | The Metrics view and config history | The Metrics capture pair shows both accounts over 7 and 30 days with a split by config commit, and the Config view lists commits with their success rates | S-15; S-55 | | INTERFACE |
| S-57 | Account rules are set from the card | Setting Codex's reserve to 70% and a maximum session length on its card changes its figures and the next eligibility decision; pause, resume and run canary act from the card | S-24; S-28; S-33 | | INTERFACE |
| S-58 | The README shows the real board | The README's hero picture is the board's capture pair, light and dark, replacing S-06's banner | S-06; S-32; S-47 | | DESIGN |
| ~~S-59~~ | Croisquessein's service starts at login and comes back after a crash | With the Settings switch on the agent runs after logging in before the app opens, comes back after being killed, and Settings shows each registration state | S-10 | 2026-12-10 | FOUNDATION |
| S-60 | Each session's friction is measured against its peers | From the fixture month, a session at three times its class-and-tier median tokens exports a tokens flag with both figures, an escalated session exports a dispatch flag, and a tier with too few sessions exports none with that reason | S-23; S-48; S-55 | | LOOP |
| S-61 | Workers are asked for improvement notes, and their notes are read | A launched brief ends with the improvement instruction; a fixture receipt with three notes, one lacking evidence, records two notes and one rejection with its reason, and a receipt reading "None" records no notes | S-21; S-34; S-60 | | LOOP |
| S-62 | Recurring friction becomes an improvement candidate | Notes with the same category and target on three fixture items make one candidate holding all three sightings' evidence, two items make none, and the next milestone digest lists the candidate | S-44; S-61 | | LOOP |
| S-63 | A candidate is accepted or dropped from the inbox | The Inbox capture pair shows a candidate with its sightings; Accept calls the fixture filing command and stores the row id it prints, Drop mutes the fingerprint with its reason, and a failing command keeps the entry with its error | S-52; S-62 | | LOOP |
| S-64 | A filed improvement gets its turn each milestone | In a fixture run of ten slices and one filed improvement chore, the improvement runs sixth, straight after the five-item milestone, logged as "improvement turn"; with the turn setting at 0 it waits at its rank | S-40; S-44; S-63 | | LOOP |
| S-65 | Each accepted improvement is checked against its figure | From fixture sessions around accepted improvements, the export reads "moved" with baseline and after figures for a tokens fix, "not moved" for an unchanged tooling fix, and "too few items" for one with four items since | S-14; S-55; S-63 | | LOOP |
| S-66 | The Metrics view shows each improvement against its baseline | The Metrics capture pair lists each accepted improvement with category, target, baseline, after figure and verdict, a "not moved" as plainly as a "moved", and Mark landed on one waiting for its change | S-56; S-65 | | INTERFACE |
| S-67 | A pull request is followed until it merges | A fixture item whose receipt names pull request 12 closes only once the fixture forge reports it merged and its merge commit is on `origin/master`; closed unmerged is a failed landing, a failed check makes a repair item, and no auto-merge raises an inbox entry | S-41; S-51 | | LOOP |
| S-68 | A stalled pull request is brought up to date | A fixture pull request whose latest check was cancelled gets one update through the fixture forge and then merges; a refused update, or a third stall, makes a repair item instead | S-67 | | LOOP |
| S-69 | The account's remote CI queue is read | From the fixture CI command the export gives, per runner kind, jobs running, jobs queued and the oldest wait, tagged with source and age; no command reads "no data", never zero | S-09 | | LOOP |
| S-70 | New work waits while remote CI is saturated | With the fixture macOS queue at 12 against a threshold of 5, Dispatch starts nothing in a macOS repository and logs "remote CI saturated", at 4 it starts the item, and a merged pull request records its runner wait | S-37; S-67; S-69 | | LOOP |
| S-71 | Remote CI sits beside the accounts | The Accounts capture pair shows a remote CI card with each runner kind's running and queued jobs and oldest wait, a saturated queue marked by symbol and word, and "no data" shown as such | S-33; S-69 | | INTERFACE |
| S-72 | A push refused by branch protection raises a rules flag | A fixture session whose `git push` is refused by protection exports one rules-and-skills flag naming `CLAUDE.md`, with the command and message, and refusals on three items raise a candidate | S-60; S-62 | | LOOP |
| S-73 | A result that only records tracker state is held | A fixture worker ending "held" with a diff touching only `ISSUES.md` is stored as held with its branch, and one whose diff also touches a Swift file is parked naming that file | S-34; S-41 | | LOOP |
| S-74 | Held results land together | Three fixture held results become one branch from `origin/master` holding their three commits and one tier-1 landing item, while a result that conflicts stays apart with its own landing item | S-44; S-73 | | LOOP |
| S-75 | Every decision records the inputs it was made from | A fixture automatic dispatch stores the queue's order, each account's eligibility with reasons and figures, and the settings it used, and the record reads back identical | S-37 | | LOOP |
| S-76 | A past run replays against changed settings | `croisquessein-dev replay` of the fixture night with a 70% reserve lists the one decision that would have gone to Codex instead, with both reasons, and launches nothing | S-42; S-48; S-75 | | LOOP |

### S-02 — Croisquessein's mark and app icon

**Feature** F-02 — Identity: mark and app icon.

**Owns** new `docs/brand/README.md`; new `docs/brand/croisquessein-mark-light.svg`, `croisquessein-mark-dark.svg` and their
1024 × 1024 PNG exports `croisquessein-light.png`, `croisquessein-dark.png`; new `croisquessein-icon-light.svg`/`.png` and
`croisquessein-icon-dark.svg`/`.png` (the macOS app icon masters, 1024 × 1024); new `croisquessein-glyph.svg` (the menu bar
glyph, one colour); new `test/check_brand.py` and its one line in `test/run.sh`.

**Context** No Swift needed. [Design direction](SPEC.md#design-direction): bright, saturated colour on a calm ground,
Croisquessein's own palette. **Do not use Signalbox's colour theme — hazard yellow `#FFD400` on near-black `#111315` — or
anything that reads as it.** Signalbox's identity record (`docs/brand/README.md` in
github.com/Pipe-Nightmare/signalbox-core) shows the shape of a brand README worth matching: which variant is which,
the palette, the approval line. Take its care, not its colours. The concept is yours to find; the name (a race's pit
wall, sending each car out and bringing it in before it runs dry) and the line "Every agent on track. None of them
running dry." are the brief. The current README's badge colours (`#FF2D78`, `#00C2FF`, `#FFB000`, `#3DDC84`) are a
starting point to keep or replace; whatever you choose becomes the palette S-04 builds the app from, so record each
hex with its role. Show Greg two or three directions as rough PNGs in the pull request before finishing one. SVG is the
source of truth so anyone can edit with free tools; PNGs are exports. The icon must still read at 16 points, and the
glyph must work as a one-colour template in a light and a dark menu bar. Check Apple's current Human Interface
Guidelines for the macOS icon grid, shape and appearance variants (light, dark, and any tinted or clear variant the
current macOS asks for) rather than recalling them, and cite the page and date in the brand README.

**Tests** in new `test/check_brand.py`, plain Python run by `./test/run.sh`:
- every file the brand README links exists, and each PNG master is square, 1024 pixels a side (read from its header);
- each SVG has a square `viewBox`, and the glyph uses exactly one fill colour;
- the README's palette table parses as hex colours with roles, and none is `#FFD400` or `#111315`;
- the mark's main colour has at least 3:1 contrast (WCAG formula) against each ground in the table.
The look cannot be tested: Greg's approval, recorded with its date in the brand README, is the acceptance.

**Demonstrate** `docs/brand/README.md` on GitHub with the system in light and in dark: both marks, both icon masters
and the glyph, with the palette. The pull request shows the icon at 16, 32, 128 and 512 points and the glyph on a light
and a dark bar. *Greg's look.*

**Out of scope** Putting the icon and glyph into the app is S-07, the README S-06, the app's full palette S-04.

### S-03 — A capture renders any view headless in either appearance

**Feature** F-03 — Design system.

**Owns** new `Sources/croisquessein-dev/CaptureCommand.swift` and its line in `main.swift`; new
`Sources/CroisquesseinUI/Capture/ViewCatalog.swift` (view name to view, built from a snapshot; a hub file),
`Capture/Renderer.swift`, `Sources/CroisquesseinUI/MainWindow.swift` (a split view whose sidebar lists the catalog's main
views, empty until S-15 adds the first); new `Sources/CroisquesseinKit/Snapshot/CroisquesseinSnapshot.swift` (the Codable state
every view reads; a hub file); new `Tests/Fixtures/state/empty.json`, `Tests/CroisquesseinUITests/CaptureTests.swift`;
`App/Croisquessein/CroisquesseinApp.swift` (show `MainWindow`).

**Context** [UI](SPEC.md#ui): every view is captured in light and dark before Greg looks at it, and the build Macs run
without a display, so a capture never opens a window. Render with SwiftUI's `ImageRenderer` at a stated size and scale
2, with both `.environment(\.colorScheme, …)` and the matching `NSAppearance` set: colours resolved through AppKit
follow the drawing appearance, not the SwiftUI environment, so setting only one gives a half-light capture. Check
`ImageRenderer`'s limits in current documentation: views backed by AppKit (lists, scroll views, text fields) can render
blank, so a view meant for capture lays its content out in plain stacks or provides a capture body. Command: `capture
--view <name> --state <json> --appearance light|dark --out <dir> [--size WxH]`, default 1280 × 800, writing
`<name>-<appearance>.png`. An unknown view lists the known ones and exits 2.

**Tests** in new `CaptureTests.swift`, Swift Testing, on the rendered bitmaps:
- `empty` captured dark has mean background luminance below a stated threshold, and captured light above it;
- the image's pixel size is the requested size times the scale;
- an unknown view name returns the known names and a non-zero status and writes no file;
- a state file that fails to decode names the failing field and writes nothing;
- the same state captured twice gives pixel-identical images (no clock or random input leaks into a view).

**Demonstrate** The capture pair of `--view empty --state Tests/Fixtures/state/empty.json`: the same window, one
light-surfaced and one dark-surfaced. *Greg's look.*

**Out of scope** Colours and type S-04, frames of motion S-05, scenario runs S-16.

### S-04 — Croisquessein's palette, type and surfaces

**Feature** F-03 — Design system.

**Owns** new `Sources/CroisquesseinUI/Design/Palette.swift`, `TypeScale.swift`, `Surfaces.swift`, `Specimen.swift`
(registered in `ViewCatalog.swift`); new `Sources/CroisquesseinUI/Resources/Design.xcstrings`; new
`Tests/CroisquesseinUITests/PaletteTests.swift`, `TypeScaleTests.swift`; new `docs/DESIGN.md` (every role, its light and
dark value, and the type styles).

**Context** [Design direction](SPEC.md#design-direction). Start from the approved palette in `docs/brand/README.md`
(S-02). **Never Signalbox's yellow `#FFD400` or near-black `#111315`.** Work in roles, not raw colours: a vivid hue per
account (Claude Code, Codex, and room for three more in 1.1), one per tier (1 to 3), status roles (running, waiting,
cooling, attention, built, landed, failed), a calm ground and two surface levels, each with a light and a dark value
designed in its own right rather than inverted. Resolve every role from the SwiftUI `colorScheme` into plain values, so
captures (S-03) and the running app agree. Status never relies on colour alone: each status role carries an SF Symbol
name and a word, and later views show all three. Type uses system fonts only, four named styles (headline numeral,
title, body, monospaced detail) with sizes in one place. `docs/DESIGN.md` is what contributors read before building a
view; keep it in step with `Palette.swift`.

**Tests** Swift Testing:
- `PaletteTests.swift`: every text role meets 4.5:1 and every graphic role 3:1 against each ground, in both appearances;
- the account and tier hues are pairwise apart by at least the hue-angle difference recorded in `Palette.swift`, and
  each meets the saturation floor recorded there, so the board reads across a room;
- no role is `#FFD400` or `#111315` in either appearance;
- every status role has a symbol name and a word whose key has all five locales;
- `TypeScaleTests.swift`: the four styles exist, the numeral is the largest, the detail style is monospaced.

**Demonstrate** The capture pair of `--view specimen --state Tests/Fixtures/state/empty.json`: swatches with role names
and hex values, the status roles with symbol and word, and the four type styles. *Greg's look* (F-03's acceptance also
takes S-05's motion specimen).

**Out of scope** Motion S-05; the first view built on these roles is S-15.

### S-05 — Motion that means something: breathe, travel, land

**Feature** F-03 — Design system.

**Owns** new `Sources/CroisquesseinUI/Design/Motion.swift` (breathe, travel and land as functions of a phase from 0 to 1),
`Design/MotionSpecimen.swift` (registered in `ViewCatalog.swift`); `Sources/croisquessein-dev/CaptureCommand.swift`
(`--frames`); new `Tests/CroisquesseinUITests/MotionTests.swift`.

**Context** [Design direction](SPEC.md#design-direction): a live session breathes, a hand-off visibly travels from one
account to the next, a landing lands, and nothing animates for decoration. Make each motion a pure function from a
phase to values (scale, opacity, position along a path, settling offset) and drive views from those values, so a
capture can pin any point and a test can check the curve without a clock. Breathing is a slow, continuous loop meaning
"alive": it stops the moment a session stops, so a still mark always means a still session. Travel follows a curve from
one card's anchor to another's and arrives; it never loops. A landing settles once, with one small overshoot, and rests.
Durations are named constants in `Motion.swift`; no test or brief measures them in real time. `--frames
0,0.25,0.5,0.75,1` writes one image per phase and a strip laying them side by side.

**Tests** in `MotionTests.swift`, Swift Testing:
- breathe at phase 0 equals breathe at phase 1 (a seamless loop) and peaks between them;
- breathe for a stopped session is constant at every phase;
- travel is at the source anchor at 0 and the destination at 1, and moves monotonically along its path;
- land rests at its final value at 1 and overshoots exactly once;
- `--frames` with five phases writes five frames and one strip five frames wide.

**Demonstrate** The capture pair of `--view motion --state Tests/Fixtures/state/empty.json --frames
0,0.25,0.5,0.75,1`: a breathing session mark, a token travelling between two account swatches and a card landing.
*Greg's look*; with S-04's specimen this is F-03's acceptance.

**Out of scope** Where the motions are used: Sessions S-35, the hand-off S-38, the landing S-47.

### S-06 — A beautiful README

**Feature** F-04 — A beautiful README.

**Owns** `README.md`; new `docs/images/banner-light.png`, `docs/images/banner-dark.png` and their editable sources;
`test/check_brand.py` (README checks).

**Context** No Swift needed. Read Signalbox Control's README (github.com/Pipe-Nightmare/signalbox-control) for the
spirit: a centred `<picture>` whose `prefers-color-scheme` sources pick the light or dark mark from `docs/brand/`
(S-02), with the light one as the `<img>` fallback; the name; one strong line in bold; one line saying what it is;
flat badges; a row of links; then a short, confident account of what it does. Keep Croisquessein's line and its four promises
from the current README unless Greg approves better ones, and promise nothing [SPEC.md](SPEC.md) does not. Badge
colours come from the S-02 palette, never Signalbox's. Add a short contributing path: pick a ready slice in
[LANES.md](LANES.md), say you are taking it, build it as briefed ([CONTRIBUTING.md](CONTRIBUTING.md)). The status badge
and preview line say honestly what exists. There is no board yet, so the hero picture is a designed banner (the mark,
the line and a hint of the board's colours) in light and dark, chosen the same way. The banner is scaffolding: S-58
replaces it with real board captures.

**Tests** `./test/run.sh`'s planning check already resolves every Markdown link. Add to `test/check_brand.py`:
- every `src` and `srcset` path in `README.md` exists;
- each `<picture>` has a dark source, a light source and an `<img>` fallback with alt text;
- every badge colour in the README is in the brand palette table.
How it renders on GitHub cannot be tested: Greg's look at the page in light and dark is the acceptance.

**Demonstrate** The pull request branch's README on GitHub with the system in light, then dark: the matching mark and
banner, the line, badges and links, with screenshots of both in the pull request. *Greg's look.*

**Out of scope** The real board picture S-58; other documentation pages are not in this cut.

### S-07 — The app wears its icon and menu bar glyph

**Feature** F-02 — Identity: mark and app icon.

**Owns** new `App/Croisquessein/Assets.xcassets` (`AppIcon`, `MenuBarGlyph`), or an Icon Composer `.icon` file if the
installed Xcode builds one for this deployment target; `App/Croisquessein/CroisquesseinApp.swift` (the `MenuBarExtra` image);
`App/Croisquessein.xcodeproj` (asset membership and icon name); `test/check_brand.py` (`--app <path>` bundle check) and the
line in `test/run.sh` that runs it after the build.

**Context** Little Swift: asset work and one image line. Use S-02's approved masters unchanged; preserve their geometry
when exporting sizes. Croisquessein targets macOS 14. Whether the Dock can show a dark icon variant depends on the macOS
version and on what Xcode generates: check Apple's current documentation for app icon appearances and Icon Composer
rather than recalling, record what you found in `docs/brand/README.md`, and make sure macOS 14 still gets a complete
icon. The menu bar glyph is a template image (rendered as template, one colour), so macOS tints it for light and dark
bars; a coloured glyph would be wrong in one of them. The glyph's state variants for running, idle and attention are
S-39's.

**Tests** in `test/check_brand.py --app build/dd/Build/Products/Debug/Croisquessein.app`, run by `./test/run.sh` after the
build:
- the bundle's `Info.plist` names the icon, and the compiled asset catalog lists it (`assetutil --info` on `Assets.car`);
- the compiled catalog holds the menu bar glyph marked as a template;
- with no built app the check reports "skipped: no app" and does not fail the planning-only run.
How the icon looks in the Dock and the glyph in the menu bar is Greg's look, not a test.

**Demonstrate** Build, then Finder → Get Info on `Croisquessein.app` shows the icon; open the app with the menu bar light and
then dark: the glyph tinted correctly in both. *Greg's look* in the Dock and the menu bar, light and dark, is F-02's
acceptance.

**Out of scope** Menu bar state variants S-39; the README S-06.

### S-14 — A source edit re-renders once it settles

**Feature** F-05 — Config rendering and canaries.

**Owns** new `Sources/CroisquesseinKit/Config/SourceWatcher.swift` (FSEvents behind a `FileEvents` protocol),
`Config/ConfigPipeline.swift` (settle, render every target, rotate the canary, mark canaries due, record the source
commit); `ConfigState.swift`; `ConfigSettingsSection.swift` (settle time); new
`Sources/CroisquesseinTestSupport/FakeFileEvents.swift`, `Sources/CroisquesseinTestSupport/TempRepo.swift` (a temporary repository
with a bare origin, reused by later slices), `Tests/Fixtures/scenarios/config-edit.json`; new
`Tests/CroisquesseinKitTests/ConfigPipelineTests.swift`.

**Context** [Push on change](SPEC.md#push-on-change): the watcher waits for changes to settle (default 60 seconds, a
setting), each adapter writes atomically (S-11, S-12), the canary rotates and each tool's canary is due before its next
dispatch (S-13). Record the source commit (`git rev-parse HEAD`, plus "dirty" when the source has uncommitted changes)
with each render; S-21 stores it per session, and [Metrics](SPEC.md#metrics-and-config-versioning) splits figures by
it. Because Claude Code reads its rules in place, it may see a later edit mid-session: the record says so, never claims
a fixed version. Tests drive the pipeline with `FakeFileEvents` and `ManualClock`; real FSEvents is covered by the
demonstration, since its latency would slow the suite.

**Tests** in `ConfigPipelineTests.swift`, Swift Testing:
- two events 20 seconds apart give exactly one render, 60 seconds after the second;
- an event during a render gives one more render after the settle time;
- one target failing leaves the other rendered and marks only the failing tool unconfigured;
- every render changes the canary value and marks both tools due;
- the recorded commit equals the temporary source's `HEAD`, flagged dirty when a file is uncommitted.

**Demonstrate** A scenario run of `config-edit`: the export shows one render, a new canary and both tools due. In the
running app, edit a file in the configured source: about a minute later the menu shows canaries due.

**Out of scope** The Config view S-15; per-session records S-21.

### S-15 — The Config view

**Feature** F-05 — Config rendering and canaries.

**Owns** new `Sources/CroisquesseinUI/Config/ConfigView.swift`, `Config/ConfigViewModel.swift`,
`Sources/CroisquesseinUI/Resources/Config.xcstrings`; its line in `ViewCatalog.swift` (which also adds it to the window's
sidebar); new `Tests/Fixtures/state/config-mixed.json`; new `Tests/CroisquesseinUITests/ConfigViewModelTests.swift`.

**Context** [Main window](SPEC.md#main-window), Config row; the first designed view, so it sets the pattern later views
follow: S-04's roles and type only, status as colour with symbol and word, one calm surface. It shows the source (path,
commit, dirty or clean), each tool's render state (written, refused with "not written by Croisquessein", failed with reason)
and canary (passed, failed, due, last run, next allowed), with Re-render and Re-run canaries acting on S-14's pipeline
and S-13's canary. A failed or unconfigured tool must be the first thing the eye finds ("Fail visible"), but loud only
by its attention role, never by a modal. Commit history with success rates is S-56's. Read everything from
`ConfigState` (S-13, S-14), so the capture needs no engine.

**Tests** in `ConfigViewModelTests.swift`, Swift Testing, on the composed rows:
- an unconfigured Codex row carries the attention role, its symbol and its word, and sorts first;
- a refused target shows "not written by Croisquessein" and the target path;
- a due canary shows its next allowed time from the snapshot's "now", not the wall clock;
- Re-render and Re-run canaries each call their engine action once (fakes);
- every new string has all five locales.
The view's layout cannot be unit-tested; the capture pair covers it.

**Demonstrate** The capture pair of `--view config --state Tests/Fixtures/state/config-mixed.json`, and the view in
the running app's sidebar. *Greg's look.*

**Out of scope** Commit history and success rates S-56; the menu's warning is S-13's.

### S-18 — A clean stop ends only the session's own processes

**Feature** F-06 — CLI adapters; F-08 — Runaway detection and environment.

**Owns** new `Sources/CroisquesseinKit/Adapters/CleanStop.swift`, `Adapters/VerificationAdapter.swift` (protocol and command
adapter); `ClaudeAdapter.swift`, `CodexAdapter.swift` (`stop()`); new `Tests/Fixtures/bin/verify-stop` (records its
arguments to a file); new `Tests/Fixtures/streams/stubborn.jsonl`, `Tests/Fixtures/scenarios/stop-stubborn.json`;
`Sources/CroisquesseinUI/Settings/` (a section for the verification-stop command); new
`Tests/CroisquesseinKitTests/CleanStopTests.swift`; `docs/ADAPTERS.md`.

**Context** [Safety → Clean stop](SPEC.md#safety): ask the CLI to end its turn, interrupt after a grace period, stop the
session's own verification (releasing its build lease and simulator), kill only its own process group, never by
pattern. How each CLI is asked to end a headless turn is to be checked per CLI; an interrupt signal is the usual first
step. The grace period is a setting; SPEC gives no default, so choose a short one, record it in the settings defaults
with a comment pointing at SPEC's open questions on defaults. The verification stop is a command template set by the
user; the reference setup's is `verify-app.sh --stop --repo <worktree>`, and the fixture double records its arguments.
A failing verification stop is logged and the stop carries on. The worktree snapshot on exit is S-20's, which hooks the
same exit. Kill with the negative process group id from S-09's runner, so a name-based kill cannot appear.

**Tests** in `CleanStopTests.swift`, Swift Testing, with fake CLIs and `ManualClock`:
- a fake CLI that exits on the interrupt stops within the grace period and is never killed;
- one with `#ignore-sigint` is killed when the grace period passes and is classified killed;
- a sibling process the test started outside the session's group is still running afterwards;
- the verification stop runs exactly once, with the session's worktree path;
- a failing verification stop is logged and the session still ends;
- every signal goes to the session's negative group id (recorded by `FakeProcessRunner`).

**Demonstrate** A scenario run of `stop-stubborn`: the export lists the interrupt, the grace period, the verification
stop and the kill, and the sibling still alive.

**Out of scope** When to stop (runaway rules S-23, S-24); snapshotting on exit S-20.

### S-20 — Work is snapshotted to a hidden ref

**Feature** F-07 — Worktrees, snapshots and hand-off.

**Owns** new `Sources/CroisquesseinKit/Worktrees/Snapshotter.swift`; `WorktreeManager.swift` (abandoned removal after a final
snapshot); `ScenarioRunner.swift` (an edit step); `WorktreeSettingsSection.swift` (snapshot interval, abandon time); new
`Tests/Fixtures/scenarios/snapshot-edits.json`; new `Tests/CroisquesseinKitTests/SnapshotterTests.swift`.

**Context** [Execution → Snapshots](SPEC.md#execution-checkpoints-and-hand-off): every few minutes (default 3) and
whenever the CLI exits, commit the worktree's state to `refs/croisquessein/<item>` with a temporary index, so the branch,
the real index and the agent's own commits are untouched. Use `GIT_INDEX_FILE` pointing at a temporary file, add
everything not ignored, write the tree, and commit it with the previous snapshot as parent; skip when the tree is
unchanged. Snapshots are never pushed: Croisquessein pushes nothing, and a plain branch push does not send other refs. The
exit hook covers S-18's clean stop too. An abandoned worktree (no session for the configured time) gets a final
snapshot, then is removed, its ref and branch kept, so nothing is lost even when it was dirty.

**Tests** in `SnapshotterTests.swift`, Swift Testing, with `TempRepo` and `ManualClock`:
- edits followed by three minutes add one snapshot containing them; no edits add none;
- the branch tip, the real index file's bytes and the agent's staged changes are identical before and after;
- the CLI's exit adds a snapshot; an untracked file is in it and an ignored file is not;
- each snapshot's parent is the previous snapshot;
- pushing the branch to the bare origin sends no `refs/croisquessein/` ref;
- an abandoned dirty worktree past its time is snapshotted, then removed, with ref and branch kept.

**Demonstrate** A scenario run of `snapshot-edits`: the export lists the snapshot commits; `git log
refs/croisquessein/<item>` in the exported temporary repository shows them.

**Out of scope** Restoring a snapshot for a hand-off S-22; capture on exit S-21.

### S-21 — Everything a session leaves is captured on exit

**Feature** F-07 — Worktrees, snapshots and hand-off.

**Owns** new `Sources/CroisquesseinKit/Sessions/SessionRecord.swift`, `Sessions/ExitCapture.swift`,
`Sources/CroisquesseinKit/Runs/RunFolder.swift`; new `Store/Migrations/M00xSessions.swift` and its line in `Schema.swift`;
new `Sources/CroisquesseinUI/Settings/RunSettingsSection.swift` (runs folder, tail length, test command patterns) and its line
in `SettingsView.swift`; new `Tests/Fixtures/streams/claude-with-receipt.jsonl`; new
`Tests/CroisquesseinKitTests/ExitCaptureTests.swift`.

**Context** [Capture on exit](SPEC.md#execution-checkpoints-and-hand-off): exit class, the worker's receipt and outcome,
diffstat, the tail of the JSON stream, the last test and build output, tokens, duration, account and config commit.
The receipt is the session's final assistant message, kept verbatim; reading an outcome from it is S-41's. "Last test
and build output" is the result of the last tool call whose command matches the user's test command patterns (a
setting; the reference setup's would match `test/run.sh`, `verify-app.sh` and `build-lease.sh`). Config commit comes
from S-14's pipeline. Also extract the receipt's traps section (a heading containing "Traps") verbatim, because SPEC
sends it unedited to the next worker on the same repository. Write the same record as plain files under the run
folder (`session.json`, `receipt.md`, `diffstat.txt`, `tail.jsonl`, `last-output.txt`), so a crashed run can be
resumed by hand. Lease held or waited on is added by S-23.

**Tests** in `ExitCaptureTests.swift`, Swift Testing, with fake CLIs, `TempRepo` and `ManualClock`:
- a completed session's record holds exit class, verbatim receipt, diffstat against its base, account and duration;
- the tail keeps exactly the configured number of last stream lines;
- tokens are summed by kind across the session;
- the last output is the last matching tool result, and none is recorded when no command matched;
- the traps section is extracted verbatim, and is empty when the receipt has none;
- a crashed session is still captured, with its partial tail;
- the run folder's files hold the same values as the store's record.

**Demonstrate** A scenario run of `claude-complete` with a receipt: the export and the run folder show every captured
field.

**Out of scope** Outcomes S-41; lease capture S-23; metrics over these records S-55.

### S-22 — A stopped item resumes on the other account

**Feature** F-07 — Worktrees, snapshots and hand-off.

**Owns** new `Sources/CroisquesseinKit/Handoff/HandoffBundle.swift`, `Handoff/Resume.swift`; `ClaudeAdapter.swift`,
`CodexAdapter.swift` (`launch(item, worktree, handoff:)`); new `Store/Migrations/M00xHandoffs.swift` and its line in
`Schema.swift`; new `Tests/Fixtures/scenarios/handoff-claude-to-codex.json`; new
`Tests/CroisquesseinKitTests/HandoffTests.swift`.

**Context** [Hand-off bundle](SPEC.md#execution-checkpoints-and-hand-off): the original brief; a statement that this is a
continuation, naming the previous account and its exit reason; the diffstat and changed files; the captured tail; the
last failing output; the previous receipt's traps (all from S-21). Check the snapshot out first: put the snapshot's
files into the worktree without moving the branch or rewriting the agent's commits, and remove files the snapshot does
not have. Write the bundle to the run folder and hand it to the next adapter's `launch`, which decides how its CLI
receives it. Count hand-offs per item; S-50 parks an item after three. No model writes any of this.

**Tests** in `HandoffTests.swift`, Swift Testing, with fake CLIs, `TempRepo` and `ManualClock`:
- the bundle holds every field above, the continuation naming Claude Code and "limit reached";
- after resuming, the worktree's files equal the snapshot's tree and the branch tip is unchanged;
- a file deleted in the snapshot is absent from the worktree after resuming;
- the fake Codex receives the bundle (it records its prompt to a file) and runs in the same worktree;
- the item's hand-off count rises by one per hand-off;
- an item with no snapshot resumes from its branch, and the bundle says so.

**Demonstrate** A scenario run of `handoff-claude-to-codex`: the export shows Claude Code's session ending at its
limit, Codex launched in the same worktree with the bundle, and the snapshot's file present. Acceptance note: a real
session stopped mid-item resumes on the other account from its snapshot with nothing lost (F-07's acceptance).

**Out of scope** When to resume and on which account S-50; the travelling animation S-38.

### S-23 — A stuck or looping session is stopped and parked

**Feature** F-08 — Runaway detection and environment.

**Owns** new `Sources/CroisquesseinKit/Safety/RunawayMonitor.swift`, `Safety/NoProgressRule.swift`,
`Safety/RepetitionRule.swift`, `Adapters/LeaseStatusAdapter.swift` (protocol and command adapter, read only);
`ExitCapture.swift` (lease held or waited on); new `Store/Migrations/M00xParked.swift` and its line in `Schema.swift`;
new `Tests/Fixtures/bin/lease-status`, `Tests/Fixtures/leases/idle.json`, `waiting.json`, `holding.json`,
`Tests/Fixtures/scenarios/runaway-repeat.json`, `lease-wait.json`; new `Tests/CroisquesseinKitTests/RunawayTests.swift`;
`docs/ADAPTERS.md` (the lease status contract).

**Context** [Safety → Runaway detection](SPEC.md#safety). No progress: the worktree's content (the snapshot tree from
S-20) unchanged for 15 minutes while tokens are being spent *and* no build lease or UI gate held or awaited; lease waits
can rightly last hours. Repetition: the same tool call (name and arguments) more than five times in a row. A stopped
session is cleanly stopped (S-18), snapshotted, logged with the rule that fired, and parked, never requeued. The lease
status adapter runs a user-set command that prints Croisquessein's own lease JSON (documented in `docs/ADAPTERS.md`); the
reference setup's `build-lease-status.sh` would sit behind a small wrapper on the maintainer's machine, which is not
this repository's code. Thresholds are settings with SPEC's defaults.

**Tests** in `RunawayTests.swift`, Swift Testing, with fake CLIs, the fixture lease command and `ManualClock`:
- six identical tool calls stop the session at the sixth; five do not; a different argument resets the count;
- 15 minutes of unchanged content with tokens rising and an idle lease stops the session;
- the same with the lease `waiting.json` for 20 minutes does not;
- unchanged content with no tokens spent does not;
- a stopped session is parked with its rule named, and is not offered again as eligible;
- the session record holds the lease state it held or waited on.

**Demonstrate** Scenario runs of `runaway-repeat` (stopped, parked, rule named) and `lease-wait` (still running).
Acceptance note: a deliberately looping real session is stopped and parked with no lease or simulator left held
(F-08's acceptance).

**Out of scope** Burn rate, child agents and session length S-24; the inbox entry S-51.

### S-24 — Burn rate, child agents and maximum length stop a session

**Feature** F-08 — Runaway detection and environment; F-09 — Usage ledger and session rules.

**Owns** new `Sources/CroisquesseinKit/Safety/BurnRateRule.swift`, `Safety/ChildAgentRule.swift`,
`Safety/SessionCeilingRule.swift`, `Process/ProcessTree.swift` (descendants of a process group); `RunawayMonitor.swift`;
`Tests/Fixtures/bin/README.md` (`#spawn N`); new `Tests/Fixtures/scenarios/runaway-burn.json`, `runaway-spawn.json`,
`ceiling.json`; new `Tests/CroisquesseinKitTests/CeilingRulesTests.swift`.

**Context** [Safety](SPEC.md#safety) and [session rules](SPEC.md#usage-ledger-and-session-rules). Burn rate: tokens per
minute above three times the account's normal rate, where normal is the median rate of its recent completed sessions
(S-21's records); with too little history the rule shows "learning" and does not fire. Child agents: descendants of the
session's process group that are agent CLIs the adapters know, against a per-account maximum. Maximum session length:
per account, wall clock and turns, with time waiting on a build lease or UI gate (S-23's lease adapter) not counted.
SPEC gives no default for maximum length or child agents and defers tuning, so these start unset, never fire while
unset, and read "not set" wherever rules are shown; do not invent numbers. Every stop goes through S-23's park path.

**Tests** in `CeilingRulesTests.swift`, Swift Testing, with fake CLIs and `ManualClock`:
- a session at 3.1 times its account's normal rate is stopped; at 2.9 times it is not;
- with too little history the burn rule reads "learning" and does not fire;
- spawning one more child agent than allowed stops the session; exactly the maximum does not;
- a session past its wall-clock maximum is stopped only once lease waiting is subtracted;
- a session past its turn maximum is stopped;
- unset limits never fire and read "not set".

**Demonstrate** Scenario runs of `runaway-burn`, `runaway-spawn` and `ceiling`: each export shows the stop and its rule.

**Out of scope** Setting these per account from the card S-57.

### S-25 — A session sees only its allowlisted environment

**Feature** F-08 — Runaway detection and environment.

**Owns** new `Sources/CroisquesseinKit/Adapters/EnvironmentPolicy.swift`; `ClaudeAdapter.swift`, `CodexAdapter.swift` (launch
through the policy); new `Sources/CroisquesseinUI/Settings/EnvironmentSettingsSection.swift` and its line in
`SettingsView.swift`; new `Tests/Fixtures/scenarios/env-print.json`; new
`Tests/CroisquesseinKitTests/EnvironmentPolicyTests.swift`; `docs/ADAPTERS.md`.

**Context** [Safety → Environment](SPEC.md#safety): each adapter has an explicit environment allowlist; a session's
working directory is its worktree; the other paths it needs (shared scripts, run and evidence folders, lease state,
simulator tools, the git credentials it pushes with) are listed per adapter, not opened wholesale. Opened means each
CLI's own directory permission options (for example extra allowed directories or writable roots): check the current
flags for both CLIs. Each CLI keeps its normal config folder, so the home folder stays; moving it would move its hooks
and skills. Croisquessein never reads, copies or stores provider tokens: its defaults pass no credential variables, and the
CLIs sign in through their own config folders. The user may add variable names and paths in Settings.

**Tests** in `EnvironmentPolicyTests.swift`, Swift Testing, with the fake CLI's `#env` directive:
- the printed environment holds only the allowlisted names;
- a variable set in Croisquessein's own environment but not allowlisted is absent;
- a variable the user added in Settings is present;
- the working directory is the session's worktree;
- each listed path appears as the CLI's directory permission argument, and no unlisted path does.

**Demonstrate** A scenario run of `env-print`: the export shows the child's environment names, working directory and
arguments.

**Out of scope** Runaway rules S-23 and S-24.

### S-27 — A limit error cools the account until its reset

**Feature** F-09 — Usage ledger and session rules.

**Owns** new `Sources/CroisquesseinKit/Ledger/Cooldown.swift`, `Ledger/UsageProbe.swift`; `Ledger.swift` (source
precedence); `LedgerState.swift`; new `Tests/Fixtures/scenarios/limit-cooldown.json`; new
`Tests/CroisquesseinKitTests/CooldownTests.swift`.

**Context** [Usage ledger](SPEC.md#usage-ledger-and-session-rules): the out-of-quota error is the one signal every CLI
shares, so it always overrides an estimate or a report. *Inferred* means a limit error was seen and the window is full
until the stated or estimated reset. The estimate, when the error states no reset: the window's last reported reset if
there is one, otherwise the error's time plus the window's length. Cooldown lasts until that reset; then a cheap usage
check (the adapter's `readUsage()`, or the cheapest headless call the CLI allows: check which) runs once before the
account takes work again. S-16 and S-17 already classify the limit and parse a stated reset.

**Tests** in `CooldownTests.swift`, Swift Testing, with `ManualClock`:
- a limit error with a stated reset marks the window 100% inferred and the account cooling until that time;
- an inferred full window wins over a reported 40% for the same window;
- with no stated reset, the last reported reset is used; with neither, error time plus window length;
- at the reset the probe runs exactly once; a clear probe returns the account to work;
- a probe still showing the limit cools the account again until the next reset;
- a cooling account refuses new work with "cooling until <time>".

**Demonstrate** A scenario run of `limit-cooldown`: the export shows the inferred window, the cooldown, the probe and
the account back at work. Acceptance note: a real limit error cools the account and the board shows the right reset
(F-09's acceptance, read on S-33's card).

**Out of scope** Reserve and pacing S-28; capacity S-29.

### S-28 — Reserve and weekly pacing decide whether an account takes new work

**Feature** F-09 — Usage ledger and session rules.

**Owns** new `Sources/CroisquesseinKit/Ledger/Eligibility.swift` (may this account take new work now, and every reason it may
not); new `Sources/CroisquesseinUI/Settings/AccountRulesSettingsSection.swift` and its line in `SettingsView.swift`; new
`Tests/Fixtures/scenarios/reserve-pacing.json`; new `Tests/CroisquesseinKitTests/EligibilityTests.swift`.

**Context** [Rules](SPEC.md#usage-ledger-and-session-rules): reserve (no new work above a set usage, default 85% of a
window, so a running item can finish) and weekly pacing (weekly usage spread across the week rather than spent on
Monday). This cut reads pacing as linear: an account is ahead of pace when its weekly share used exceeds the share of
the weekly window elapsed. It is a setting that can be turned off, and SPEC defers tuning to after phase 3. One
eligibility answer gathers every reason: paused (S-08), unconfigured or canary due (S-13), cooling (S-27), reserve,
pacing. A running session is never stopped by crossing the reserve; only new work is refused.

**Tests** in `EligibilityTests.swift`, Swift Testing, with `ManualClock`:
- at 84% of the five-hour window an account may take work; at 86% it may not, naming the reserve and the window;
- 40% weekly used two days into a seven-day window refuses with pacing named; 20% does not;
- pacing turned off never refuses;
- paused, unconfigured and cooling accounts each refuse with their own reason, and all reasons show together;
- a running session continues when its account crosses the reserve.

**Demonstrate** A scenario run of `reserve-pacing`: the export shows each account's eligibility and reasons at each
step.

**Out of scope** Choosing between eligible accounts S-37; setting rules from the card S-57.

### S-29 — Capacity profiles turn tokens into estimated usage

**Feature** F-09 — Usage ledger and session rules.

**Owns** new `Sources/CroisquesseinKit/Ledger/CapacityProfile.swift`; `Ledger.swift` (the estimated source); new
`Store/Migrations/M00xCapacity.swift` and its line in `Schema.swift`; `AccountRulesSettingsSection.swift` (the
capacity guess); new `Tests/Fixtures/scenarios/capacity-estimate.json`; new
`Tests/CroisquesseinKitTests/CapacityProfileTests.swift`.

**Context** [Capacity profiles](SPEC.md#usage-ledger-and-session-rules): per account, how much work fits in a window
(tokens before a limit, items of each tier completed), starting from a configured guess. *Estimated* usage is a
window's tokens (S-21's records) over the account's learned capacity, and is shown only when nothing better exists
(inferred beats reported beats estimated). Learn from evidence only: a limit error (S-27) fixes the capacity at the
tokens spent in that window; a reported percentage with known tokens also calibrates it. Keep each learned value with
its evidence and time, so the UI can say where an estimate came from.

**Tests** in `CapacityProfileTests.swift`, Swift Testing:
- with no reported figure, a window shows tokens over the configured guess, tagged estimated;
- after a limit at 1.2 million tokens in a window, capacity becomes 1.2 million and the estimate uses it;
- when a reported figure exists, the reported one is shown and the estimate is not;
- items completed per tier are counted per window;
- a reported 50% with 600,000 tokens spent calibrates capacity to 1.2 million.

**Demonstrate** A scenario run of `capacity-estimate`: the export shows estimated percentages before and after a limit
error, with the capacity's evidence.

**Out of scope** Sizing items against capacity S-49.

### S-30 — Croisquessein knows each account's next reset

**Feature** F-09 — Usage ledger and session rules.

**Owns** new `Sources/CroisquesseinKit/Ledger/ResetSchedule.swift`; `LedgerState.swift` (next reset per account); new
`Tests/Fixtures/scenarios/reset-wait.json`; new `Tests/CroisquesseinKitTests/ResetScheduleTests.swift`.

**Context** [Reset-aware scheduling](SPEC.md#usage-ledger-and-session-rules): the ledger knows each next reset; ready
items no account can take wait for the earliest suitable reset rather than going to an ineligible account. A suitable
reset is one after which S-28's eligibility would let that account take the item; a reset of a window that is not the
blocking one does not count. Starting an unattended run at a chosen reset is S-45's control; this slice provides the
times. Which account is best right now depends on how accounts are ranked, which [D-08](DECISIONS.md) settles, so it
is S-37's, not this slice's.

**Tests** in `ResetScheduleTests.swift`, Swift Testing, with `ManualClock`:
- each account's next reset is the earliest reset among its windows;
- an item blocked by Claude Code's five-hour window and Codex's cooldown waits for whichever ends first;
- a reset of a window that is not blocking does not release the item;
- when that reset passes, the item becomes eligible on that account;
- with no known reset, the item's wait says "no known reset".

**Demonstrate** A scenario run of `reset-wait`: the export shows each next reset and the item held, then released at
the right one.

**Out of scope** The best account now S-37; scheduled runs S-45.

### S-32 — The board

**Feature** F-10 — Board, accounts and sessions.

**Owns** new `Sources/CroisquesseinUI/Board/BoardView.swift`, `Board/BoardViewModel.swift`, `Board/ItemCard.swift`,
`Board/DependencyLines.swift`, `Sources/CroisquesseinUI/Resources/Board.xcstrings`; its line in `ViewCatalog.swift`;
`CaptureCommand.swift` (`--focus <item>`, the hovered item, since a capture has no pointer); new
`Tests/Fixtures/state/board-mixed.json`, `board-empty.json`; new `Tests/CroisquesseinUITests/BoardViewModelTests.swift`.

**Context** [Main window](SPEC.md#main-window), Board row: the queue as columns by class and lane, colour by tier,
badge by status, dependency lines on hover. This is the view people watch from across the room, and the README's
picture (S-58), so it carries the most care: S-04's tier hues on S-04's grounds, status as colour, symbol and word
(eligible, waiting on an item, waiting on a decision, running, built, parked), untiered items marked as such. Lines
appear only for the focused item, so the board stays calm. Read only `QueueState` (S-31). A stale queue shows its age
on the board, never silently. Drag, Dispatch, change tier and park are S-34 and S-37.

**Tests** in `BoardViewModelTests.swift`, Swift Testing, on the composed model:
- columns are ordered by class rank, then lane, and cards within a column keep queue order;
- each card's colour role follows its tier, and an untiered card carries the untiered mark;
- each status gives its role, symbol and word;
- the focused item's lines connect exactly its dependencies and dependents, and no line shows without focus;
- an empty queue gives the empty state; a stale queue gives the stale mark with its age;
- counts use plural forms in all five locales.

**Demonstrate** The capture pair of `--view board --state Tests/Fixtures/state/board-mixed.json --focus <item>`, and
`board-empty.json`. *Greg's look.*

**Out of scope** Dragging S-34; Dispatch, tier and park S-37; the landing motion S-47.

### S-33 — One card per account

**Feature** F-10 — Board, accounts and sessions.

**Owns** new `Sources/CroisquesseinUI/Accounts/AccountsView.swift`, `Accounts/AccountCard.swift`,
`Accounts/AccountsViewModel.swift`, `Sources/CroisquesseinUI/Resources/Accounts.xcstrings`; its line in `ViewCatalog.swift`;
new `Tests/Fixtures/state/accounts-mixed.json`; new `Tests/CroisquesseinUITests/AccountsViewModelTests.swift`.

**Context** [Main window](SPEC.md#main-window), Accounts row: one card per account with usage per window and its source,
reset countdown, workers in use and config status. Each account wears its S-04 hue. The source (reported, estimated,
inferred) is always visible beside the figure, because [the ledger](SPEC.md#usage-ledger-and-session-rules) says the
UI shows where a figure came from. A cooling account shows its cooling role, symbol, word and the time it returns;
an unconfigured tool shows S-13's state. The countdown is computed from the snapshot's "now", so a capture is stable.
Give each card a named anchor point: S-34 drops items on cards and S-38's hand-off travels between them. Pause,
resume, set rules and run canary arrive with S-57.

**Tests** in `AccountsViewModelTests.swift`, Swift Testing:
- each window's figure carries its source word, and "no data" shows for a missing window;
- a cooling account gives the cooling role, symbol, word and return time;
- the countdown from a snapshot "now" two hours before a reset reads two hours, in all five locales' formats;
- an unconfigured tool's card shows the config status from S-13;
- workers in use count running sessions on that account;
- each card exposes a stable anchor named for its account.

**Demonstrate** The capture pair of `--view accounts --state Tests/Fixtures/state/accounts-mixed.json`: one card
reported, one cooling. *Greg's look.*

**Out of scope** Card actions and rules S-57; the hand-off motion S-38.

### S-34 — An item dropped on an account starts there

**Feature** F-11 — Manual dispatch.

**Owns** new `Sources/CroisquesseinKit/Dispatch/Dispatcher.swift`, `Dispatch/BriefWriter.swift`, `Dispatch/DecisionLog.swift`;
new `Store/Migrations/M00xDecisions.swift` and its line in `Schema.swift`; new
`Sources/CroisquesseinUI/Board/BoardDragDrop.swift`, `Sources/CroisquesseinUI/Accounts/AccountDropTarget.swift`; new
`Sources/CroisquesseinUI/Settings/PromptSettingsSection.swift` (a prompt template per class) and its line in
`SettingsView.swift`; new `Tests/Fixtures/scenarios/manual-drop.json`; new
`Tests/CroisquesseinKitTests/DispatcherTests.swift`, `BriefWriterTests.swift`.

**Context** [Manual dispatch](SPEC.md#work-model-and-dispatcher), with the account chosen by hand ([Phasing](SPEC.md#phasing)
phase 2). Dispatching is: check the account's eligibility (S-28), create the worktree (S-19), write the brief, launch
(S-16, S-17), take the lease in Croisquessein's store, and log the decision. The brief is the class's prompt template filled
with the item (a setting; the reference setup's slice template would run `/do-slice <id>`), plus the previous receipt's
traps for the same repository, unedited (S-21). A class with no template is refused, never guessed. Decision log
entries read like SPEC's example ("S-14 → Codex, tier 1, …"); here the reason is "chosen by hand". Dropping on an
account that may not take work shows its reasons and starts nothing. Every decision is stored and written to the run
folder.

**Tests** Swift Testing, with fake CLIs and `TempRepo`:
- `DispatcherTests.swift`: dropping an item on Codex creates its worktree, launches the fake Codex there and logs
  "→ Codex, chosen by hand";
- a drop on a paused, unconfigured or cooling account starts nothing and returns its reasons;
- the same item cannot be dispatched twice while its lease is held;
- `BriefWriterTests.swift`: the brief is the class's template filled with the item, and carries the previous traps
  verbatim; a class with no template is refused with that reason.
The drag gesture itself cannot be unit-tested; the drop maps to `Dispatcher.dispatch(item:account:reason:)`, which
is tested, and the demonstration covers the gesture.

**Demonstrate** A scenario run of `manual-drop`: the export shows the worktree, the brief, the launch and the log line.
In the running app with fixtures configured, drag a card onto Codex's. Acceptance note: Greg dispatches a real item by
hand to each account (F-11's acceptance, with S-37).

**Out of scope** Croisquessein choosing the account S-37; the decision log view S-36.

### S-35 — Live sessions breathe

**Feature** F-10 — Board, accounts and sessions.

**Owns** new `Sources/CroisquesseinUI/Sessions/SessionsView.swift`, `Sessions/SessionRow.swift`,
`Sessions/SessionsViewModel.swift`, `Sources/CroisquesseinUI/Resources/Sessions.xcstrings`; new
`Sources/CroisquesseinKit/Snapshot/SessionsState.swift` and its property in `CroisquesseinSnapshot.swift`; its line in
`ViewCatalog.swift`; new `Tests/Fixtures/state/sessions-live.json`; new
`Tests/CroisquesseinUITests/SessionsViewModelTests.swift`.

**Context** [Main window](SPEC.md#main-window), Sessions row: item, account, elapsed, tokens, output tail, diffstat,
lease state; Stop cleanly and Open worktree. The session's mark breathes (S-05) while the session is live and stops the
moment it stops, so a still mark is a true statement. Lease state shows holding, waiting (with what for) or none, from
S-23's capture. The tail is monospaced and short. Stop cleanly calls S-18's stop; Open worktree reveals the folder in
Finder through an injected opener, so tests do not open Finder. Each row wears its account's hue.

**Tests** in `SessionsViewModelTests.swift`, Swift Testing:
- a row holds item, account, elapsed (from the snapshot's "now"), tokens, diffstat and lease state;
- breathing is on for a running session and off for stopped, parked and finished ones;
- a session waiting on a lease shows the waiting word and what it waits for;
- Stop cleanly calls the clean stop for that session exactly once;
- Open worktree calls the opener with that session's path;
- the tail shows at most the configured lines; strings carry all five locales.

**Demonstrate** The capture pair of `--view sessions --state Tests/Fixtures/state/sessions-live.json --frames
0,0.25,0.5,0.75,1`: the running row's mark breathing, the waiting row still. *Greg's look.*

**Out of scope** The hand-off motion S-38; the menu's session count S-39.

### S-36 — The decision log

**Feature** F-10 — Board, accounts and sessions.

**Owns** new `Sources/CroisquesseinUI/DecisionLog/DecisionLogView.swift`, `DecisionLog/DecisionLogViewModel.swift`,
`Sources/CroisquesseinUI/Resources/DecisionLog.xcstrings`; new `Sources/CroisquesseinUI/Navigation.swift` (the selection model
shared by views); its line in `ViewCatalog.swift`; new `Tests/Fixtures/state/decisions-run.json`; new
`Tests/CroisquesseinUITests/DecisionLogViewModelTests.swift`.

**Context** [Main window](SPEC.md#main-window), Decision log row: every decision and its reason, filterable by run, item
and account, with a jump to the item or session. The log is S-34's `DecisionLog`; this view never rewrites a reason,
because the log is the record ("every decision logged" is F-12's acceptance). Newest first. Jumping uses a small
navigation model (selected view and item) in `Navigation.swift`, which later views reuse rather than each inventing
their own. Monospaced detail style for item IDs and times, body for reasons.

**Tests** in `DecisionLogViewModelTests.swift`, Swift Testing:
- entries are newest first and each reason is shown verbatim;
- filtering by run, by item and by account each keeps exactly the matching entries, and filters combine;
- choosing an entry sets the navigation model to the Board with that item selected;
- an empty log, and a filter matching nothing, each give their own empty state;
- strings carry all five locales.

**Demonstrate** The capture pair of `--view decisions --state Tests/Fixtures/state/decisions-run.json`, unfiltered and
filtered to one account. *Greg's look.*

**Out of scope** Writing decisions is S-34's and S-42's.

### S-37 — Dispatch lets Croisquessein choose the account

**Feature** F-11 — Manual dispatch.

**Owns** new `Sources/CroisquesseinKit/Dispatch/AccountChooser.swift`; `Dispatcher.swift` (the Dispatch path, tier change,
park); new `Sources/CroisquesseinUI/Board/BoardActions.swift` (Dispatch, change tier, park); `LedgerState.swift` (best
account now); `MenuBarContent.swift` (the best account line); new `Sources/CroisquesseinUI/Settings/AccountOrderSection.swift` (the cost order) and its row in `SettingsView.swift`; new `Store/Migrations/M00xItemOverrides.swift` and its
line in `Schema.swift`; new `Tests/Fixtures/scenarios/auto-dispatch.json`; new
`Tests/CroisquesseinKitTests/AccountChooserTests.swift`.

**Context** SPEC says Croisquessein picks "the cheapest eligible account" (tier allowed, configured, not cooling, budget
fits, under the worker limit). [D-08](DECISIONS.md) rules what cheapest means: a cost order the user sets in Settings,
cheapest first; among eligible accounts the first in that order wins, and a tie goes to the account with the larger
share of its tightest window remaining. Build that ranking and its Settings row, and nothing else. Eligibility is S-28's; waiting for a reset when none is eligible is
S-30's. The decision log entry names the chosen account, the tier, and why each other account was passed over, like
SPEC's example. Changing an item's tier and parking it by hand are stored as overrides in Croisquessein (claims and overrides
stay in Croisquessein, never in tracked files) and logged. The best account now is the chooser's pick for the next eligible
item, and none when nothing is eligible.

**Tests** in `AccountChooserTests.swift`, Swift Testing, with fixture ledgers:
- with both accounts eligible, Dispatch picks the first in the user's order, and reordering them changes the pick;
- a tie in the order goes to the account with more of its tightest window left;
- an ineligible first choice is skipped and the log names its reasons;
- with no eligible account the item waits for S-30's reset and the log says why;
- a tier change by hand is logged with old and new tier and changes the next choice when tiers differ in eligibility;
- a parked item is skipped by Dispatch until unparked, and both are logged;
- the best account now equals the chooser's pick, and reads none with nothing eligible.

**Demonstrate** A scenario run of `auto-dispatch`: the export shows the choice and its logged reasons. In the running
app, Dispatch on a card. Acceptance note: with F-11's acceptance, Greg dispatches real items from the board.

**Out of scope** Tier escalation S-48; sizing S-49; the unattended loop S-42.

### S-38 — A hand-off travels between account cards

**Feature** F-10 — Board, accounts and sessions.

**Owns** new `Sources/CroisquesseinUI/Accounts/HandoffTravel.swift`; `AccountsView.swift` (the overlay);
`SessionRow.swift` (a "handing off to …" state); `SessionsState.swift` (a hand-off in progress); new
`Tests/Fixtures/state/handoff-midway.json`, `handoff-failed.json`; new
`Tests/CroisquesseinUITests/HandoffTravelTests.swift`.

**Context** [Design direction](SPEC.md#design-direction): a hand-off visibly travels from one account to the next. This
is where Croisquessein's promise ("no lost work") becomes something you can see, so make it the most considered motion in the
app: the item's token, in its tier's hue, leaves the source card's anchor (S-33), follows S-05's travel curve, and
arrives on the destination card, while its Sessions row reads "handing off to Codex". It runs when S-22 records a
hand-off and never otherwise; a failed hand-off does not travel, it parks. The capture pins the phase from the snapshot,
so frames are reproducible.

**Tests** in `HandoffTravelTests.swift`, Swift Testing:
- the path starts at the source card's anchor and ends at the destination's;
- the token carries the item's ID and its tier's colour role;
- the Sessions row reads "handing off to <account>" during the hand-off and the new account after it;
- a failed hand-off produces no travel and a parked row;
- strings carry all five locales.

**Demonstrate** The capture pair of `--view accounts --state Tests/Fixtures/state/handoff-midway.json --frames
0,0.25,0.5,0.75,1`: the token crossing from Claude Code's card to Codex's. *Greg's look.*

**Out of scope** The resume policy S-50.

### S-39 — The menu bar item reads at a glance

**Feature** F-10 — Board, accounts and sessions.

**Owns** `Sources/CroisquesseinUI/MenuBar/MenuBarContent.swift`; new `MenuBar/MenuBarIconState.swift`;
`App/Croisquessein/CroisquesseinApp.swift` (the state glyphs); `App/Croisquessein/Assets.xcassets` (state variants of S-07's glyph);
`MenuBar.xcstrings`; its line in `ViewCatalog.swift` (the menu's content, for capture); new
`Tests/Fixtures/state/menubar-running.json`, `menubar-attention.json`, `menubar-cooling.json`, `menubar-idle.json`;
new `Tests/CroisquesseinUITests/MenuBarTests.swift`.

**Context** [Menu bar item](SPEC.md#menu-bar-item): an icon whose state reads at a glance (running, idle, needs
attention, all accounts cooling); a compact list of accounts with usage and next reset; the best account now (S-37
adds that line); inbox count (S-51 adds it); active sessions; pause everything and start an unattended run (S-45 adds
that control). This cut reads the states' precedence as needs attention, then all cooling, then running, then idle,
because a problem must not hide behind activity. Needs attention means an unconfigured tool (S-13) or a runaway park
(S-23) for now. The glyph is a template image, so state is told by shape (a mark or badge drawn from S-02's glyph),
never by colour alone in the bar; the open menu may use the palette.

**Tests** in `MenuBarTests.swift`, Swift Testing:
- each fixture gives its state, and the precedence holds when several apply;
- each account line shows usage with its source and next reset from the snapshot's "now";
- the session count counts running sessions;
- Pause all pauses every account, logged, and a second press resumes them;
- every state has a distinct glyph asset; strings carry all five locales.

**Demonstrate** The capture pair of `--view menubar` for each of the four fixtures; in the running app, the glyph in a
light and a dark menu bar. *Greg's look.*

**Out of scope** Inbox count S-51; starting a run S-45.

### S-41 — Outcomes are confirmed on the remote

**Feature** F-12 — The unattended work loop.

**Owns** new `Sources/CroisquesseinKit/Loop/Outcome.swift`, `Loop/LandingCheck.swift`; new
`Store/Migrations/M00xOutcomes.swift` and its line in `Schema.swift`; `RunSettingsSection.swift` (outcome patterns);
new `Tests/Fixtures/receipts/` (one per outcome), `Tests/Fixtures/scenarios/outcomes.json`; new
`Tests/CroisquesseinKitTests/OutcomeTests.swift`; `docs/ADAPTERS.md` (outcome patterns).

**Context** [Outcomes](SPEC.md#outcomes). The worker states its outcome in its receipt (S-21); which words mean which
outcome is a setting of patterns, documented in `docs/ADAPTERS.md`, because the receipt format belongs to the worker's
skill. Croisquessein then checks mechanically: *landed* closes only when `git rev-list --count origin/master..HEAD` prints 0
after a fetch, or the queue says landed; a landed claim that does not check out is a failed landing (S-43 counts two).
*Queued* follows the repository's merge queue through the queue command; on rejection a repair item is created in
Croisquessein with the branch, blocker and log. *Built* holds for acceptance; dependents may build stacked on its branch
(S-19) but never land first. *Blocked* waits on its blocker; *deferred* parks the item and its dependents; *escalated*
and *failed* mark the row and move on.

**Tests** in `OutcomeTests.swift`, Swift Testing, with `TempRepo`:
- a landed receipt with the branch pushed to the bare origin is confirmed and closed;
- a landed receipt with the branch not pushed is a failed landing, not a landing;
- a queued item that the queue later reports rejected becomes a repair item carrying branch, blocker and log;
- a built item's dependent may start from its branch and is refused landing before it;
- a deferred receipt parks the item and every dependent;
- a receipt matching no pattern is "unknown outcome", parked, never guessed.

**Demonstrate** A scenario run of `outcomes`: the export shows each fixture receipt's outcome and next step.

**Out of scope** Stop conditions S-43; the landing motion S-47.

### S-42 — An unattended run works the queue to its bound

**Feature** F-12 — The unattended work loop.

**Owns** new `Sources/CroisquesseinKit/Loop/RunLoop.swift`, `Loop/RunBound.swift`; `RunFolder.swift` (the run's ledger,
briefs and receipts); new `Store/Migrations/M00xRuns.swift` and its line in `Schema.swift`; new
`Tests/Fixtures/scenarios/unattended-bound.json`; new `Tests/CroisquesseinKitTests/RunLoopTests.swift`.

**Context** [Unattended dispatch](SPEC.md#work-model-and-dispatcher): re-derive the queue (S-31) and take the first
eligible item (S-40); choose the account (S-37); create the worktree, write the brief, launch and take the lease (S-34);
on return act on the outcome (S-41), resuming a stopped item by hand-off where S-22 applies; repeat. The bound is a
count or wall clock. Every decision goes to the log, and the run's ledger, briefs and receipts are also plain files in
its run folder, so a crashed run can be resumed by hand. One worker at a time in this slice; two are S-46's. The gate
and digests are S-44's; stop conditions other than the bound are S-43's.

**Tests** in `RunLoopTests.swift`, Swift Testing, with fake CLIs, fixture commands, `TempRepo` and `ManualClock`:
- a three-item queue with bound 2 takes exactly two items, then stops naming the bound;
- with fixture usage making each account cheaper in turn, the two items run on different accounts;
- every dispatch, outcome and stop is in the decision log with its reason;
- the run folder holds the ledger and each item's brief and receipt;
- a queue changed between items is honoured at the next boundary;
- a wall-clock bound stops the run at the boundary after it passes, never mid-item.

**Demonstrate** A scenario run of `unattended-bound`: the export shows two items across both accounts, the log and the
run folder's files. Acceptance note: an overnight real run on one repository across both accounts finishes with every
decision logged, every landing confirmed and nothing lost (F-12's acceptance, with S-43 and S-44).

**Out of scope** Other stop conditions S-43; gates S-44; two workers S-46; tiers S-48.

### S-43 — An unattended run stops for the right reason

**Feature** F-12 — The unattended work loop.

**Owns** new `Sources/CroisquesseinKit/Loop/StopConditions.swift`; `RunLoop.swift`; new
`Tests/Fixtures/scenarios/stop-nothing-eligible.json`, `stop-escalations.json`, `stop-landing-twice.json`,
`stop-hard-ask.json`; new `Tests/CroisquesseinKitTests/StopConditionTests.swift`.

**Context** [Stop conditions](SPEC.md#outcomes): the agreed bound (S-42); nothing eligible, which waits and rechecks
every 30 to 60 minutes for up to 12 hours when rows wait on a ruling; two consecutive escalations; a landing that
failed twice (S-41); anything needing a hard ask (money, permanent deletion, publishing, a product ruling with no
precedent). A hard ask reaches Croisquessein as the worker's outcome (S-41's patterns) or as a queue row needing the
maintainer; it is never inferred from free text by a model. The recheck interval is a setting within SPEC's range.

**Tests** in `StopConditionTests.swift`, Swift Testing, with `ManualClock`:
- nothing eligible with rows waiting on a ruling rechecks on its interval and stops after 12 hours, naming the reason;
- a ruling arriving during the wait makes the row eligible and the run continues;
- two consecutive escalations stop the run; an escalation, a success and an escalation do not;
- the same item's landing failing twice stops the run;
- a hard-ask outcome stops the run at once, naming the item.

**Demonstrate** Scenario runs of the four fixtures: each export ends with its stop reason.

**Out of scope** Notifying about a stop S-53.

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
`--view digest`. *Greg's look* at both sheets.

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
of `run-at-reset`: the export shows the run starting at the reset. *Greg's look.*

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

### S-47 — A landing lands on the board

**Feature** F-10 — Board, accounts and sessions.

**Owns** `Sources/CroisquesseinUI/Board/ItemCard.swift` (the landed state and its settle), `BoardView.swift` (the landed
place); `QueueState.swift` (confirmed landings with their phase); new `Tests/Fixtures/state/board-landing.json`,
`board-unconfirmed.json`; new `Tests/CroisquesseinUITests/LandingMotionTests.swift`.

**Context** [Design direction](SPEC.md#design-direction): a landing lands. The moment SPEC cares most about is the
confirmed one: a landing counts only when S-41 confirms it on the remote, so the card moves only then. On confirmation
the card travels to its landed place and settles once with S-05's landing curve, in the landed role, and rests; a
worker's "landed" report that has not been confirmed stays where it is, with its waiting word. Make it feel like an
arrival, not a celebration: one settle, no confetti, no loop.

**Tests** in `LandingMotionTests.swift`, Swift Testing:
- a confirmed landing moves the card from its column to the landed place, on S-05's landing curve;
- at phase 1 the card rests in the landed role, and it overshoots exactly once on the way;
- an unconfirmed landed report produces no motion and shows its waiting word;
- a landing confirmed while the card is focused keeps the focus on it.

**Demonstrate** The capture pair of `--view board --state Tests/Fixtures/state/board-landing.json --frames
0,0.25,0.5,0.75,1`, and `board-unconfirmed.json` standing still. *Greg's look.*

**Out of scope** Notifications about landings S-53.

### S-48 — Tiers decide eligibility and failures escalate

**Feature** F-13 — Tiers, sizing and escalation.

**Owns** new `Sources/CroisquesseinKit/Dispatch/Tiers.swift`; `AccountChooser.swift` (tier eligibility); `RunLoop.swift`
(escalation after failures); `Account.swift` (the tiers each account allows); new
`Tests/Fixtures/scenarios/tier-escalation.json`; new `Tests/CroisquesseinKitTests/TierTests.swift`.

**Context** [Complexity tiers](SPEC.md#complexity-tiers): tier 1 goes to any account, tiers 2 and 3 to Claude or Codex;
untiered items are tier 2; an item that fails twice on one tier moves up, with the reason logged. In v1 both accounts
may take every tier, so the eligibility rule shows its teeth only in tests and in 1.1; build it from each account's
allowed tiers anyway, so 1.1's accounts plug in without touching this code. A tier change by hand (S-37) and an
escalation are both overrides stored in Croisquessein. A tier-3 item that fails twice cannot move up: it goes to the inbox
(S-51). Overriding the tier rule when dispatching by hand is explicit and logged.

**Tests** in `TierTests.swift`, Swift Testing:
- an untiered item is treated as tier 2 everywhere a tier is read;
- an item failing twice at tier 1 moves to tier 2, and the log gives both failures as the reason;
- one failure, then a success, does not escalate;
- an account allowed only tier 1 is never chosen for a tier-2 item, and the log says why;
- a tier-3 item failing twice is parked for the inbox instead of escalating;
- a hand dispatch to a disallowed account needs the explicit override and is logged.

**Demonstrate** A scenario run of `tier-escalation`: the export shows two failures, the move up and the logged reason.
Acceptance note: a real tier-1 item goes to the cheaper eligible account and a failing one escalates with its reason
logged (F-13's acceptance, with S-49).

**Out of scope** Sizing S-49.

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

### S-50 — Stopped items resume by policy

**Feature** F-07 — Worktrees, snapshots and hand-off.

**Owns** new `Sources/CroisquesseinKit/Handoff/ResumePolicy.swift`; `RunLoop.swift`; `RunSettingsSection.swift` (the wait
limit and the hand-off limit); new `Tests/Fixtures/scenarios/resume-blocking.json`, `resume-wait.json`,
`resume-limit.json`; new `Tests/CroisquesseinKitTests/ResumePolicyTests.swift`.

**Context** [Resume policy](SPEC.md#execution-checkpoints-and-hand-off): an item that blocks others resumes on any
eligible account at once; one nothing depends on waits for its own account's reset, up to a configurable limit; after
three hand-offs (configurable) the item is parked in the inbox. "Blocks others" comes from the queue's dependencies
(S-31, S-40). "Its own account" is the account it last ran on. The hand-off itself is S-22's; this slice decides when
and where. A parked item keeps its worktree, snapshot and branch, and is not requeued until a human acts (S-52).

**Tests** in `ResumePolicyTests.swift`, Swift Testing, with `ManualClock`:
- a stopped item that another queued item depends on resumes at once on the other eligible account;
- a stopped item nothing depends on waits for its own account's reset and resumes there;
- one whose wait would pass the limit resumes on any eligible account when the limit is reached;
- the fourth hand-off is refused and the item is parked with "hand-off limit" as its reason;
- a parked item keeps its worktree and snapshot ref.

**Demonstrate** Scenario runs of the three fixtures: each export shows where and when the item resumed, or that it was
parked.

**Out of scope** The inbox S-51.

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
kind. *Greg's look.*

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

### S-55 — Metrics per account, split by config commit

**Feature** F-15 — Metrics and config versioning.

**Owns** new `Sources/CroisquesseinKit/Metrics/Metrics.swift`, `Metrics/MetricsQuery.swift`; new
`Sources/CroisquesseinKit/Snapshot/MetricsState.swift` and its property in `CroisquesseinSnapshot.swift`; new
`Tests/Fixtures/metrics/month.json` (session records), `Tests/Fixtures/scenarios/metrics.json`; new
`Tests/CroisquesseinKitTests/MetricsTests.swift`.

**Context** [Metrics and config versioning](SPEC.md#metrics-and-config-versioning): per account over 7 and 30 days:
items completed per window by tier, first-attempt success rate, escalation and hand-off rates, tokens per completed
item, time lost to cooldowns, runaway stops. Every session records its config commit (S-21), and metrics split by
commit so a rules or skill change can be compared before and after. Compute from stored records (S-21, S-23, S-27,
S-41, S-48), never from a model. A commit with too few items says so rather than showing a rate from one sample. The
fixture month is about forty session records across two accounts and two commits: the smallest set that exercises every
figure.

**Tests** in `MetricsTests.swift`, Swift Testing, over the fixture month and `ManualClock`:
- each figure for each account over 7 days and over 30 days equals the value worked out by hand in the fixture's notes;
- first-attempt success counts an item that needed a hand-off or escalation as not first-attempt;
- cooldown time sums only time inside the period;
- the split by commit gives each commit its own figures, and a commit under the minimum count says "too few items";
- sessions outside the period are excluded.

**Demonstrate** A scenario run of `metrics`: the export lists both accounts' figures over both periods and per commit.

**Out of scope** The view S-56.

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
with the same state. *Greg's look.* Acceptance note: Greg reads a week of real figures and compares two commits.

**Out of scope** New figures beyond SPEC's list.

### S-57 — Account rules are set from the card

**Feature** F-10 — Board, accounts and sessions.

**Owns** new `Sources/CroisquesseinUI/Accounts/AccountRulesSheet.swift`; `AccountCard.swift` (Pause, Resume, Set rules, Run
canary); `AccountsViewModel.swift`; `Accounts.xcstrings`; new `Tests/Fixtures/state/accounts-rules.json`; new
`Tests/CroisquesseinUITests/AccountActionsTests.swift`.

**Context** [Main window](SPEC.md#main-window), Accounts actions: pause, resume, set rules, run canary. The rules are
S-28's reserve and pacing, S-24's maximum session length (wall clock and turns) and child-agent limit, and S-29's
capacity guess. Unset limits read "not set", never a made-up default. A rule changed here takes effect at the next
eligibility decision and is logged; it does not stop a running session. Run canary asks S-13's canary now, still
inside its 30-minute limit (the button says when the next one is allowed). Settings' account rules section (S-28) and
this sheet edit the same stored values.

**Tests** in `AccountActionsTests.swift`, Swift Testing:
- setting Codex's reserve to 70% changes the card's reserve mark and the next eligibility decision at 72%;
- setting a maximum session length shows it on the card; clearing it reads "not set";
- pause and resume change the account and are logged; a running session is not stopped by pause;
- Run canary inside the 30-minute limit is disabled and shows when it is next allowed;
- the sheet and Settings read and write the same stored value; strings carry all five locales.

**Demonstrate** The capture pair of `--view accounts --state Tests/Fixtures/state/accounts-rules.json`, with the rules
sheet open. *Greg's look.*

**Out of scope** Rules SPEC does not name.

### S-58 — The README shows the real board

**Feature** F-04 — A beautiful README.

**Owns** `README.md` (the hero picture); new `docs/images/board-light.png`, `docs/images/board-dark.png`; removes
`docs/images/banner-light.png`, `banner-dark.png` and their sources (S-06's scaffolding);
new `Tests/Fixtures/state/readme-board.json`.

**Context** No Swift needed: run the capture tool. S-06 put a designed banner where the picture of the app belongs; now
the board is complete (S-32, with S-47's landed state), replace it with the board's capture pair from a fixture
written to look like a real, busy morning: both accounts working, a landed item, a waiting decision, every tier. The fixture is invented
data and must look it: no real repository names or people. Keep S-06's `<picture>` pattern, so GitHub shows the dark
capture to dark readers. Update the README's status badge and preview line to what exists by then.

**Tests** `test/check_brand.py` (from S-02 and S-06) already checks every image path and each picture's light and dark
sources; extend it so the README's hero picture must name both board captures. Whether the picture does the README
justice is Greg's look, not a test.

**Demonstrate** `swift run croisquessein-dev capture --view board --state Tests/Fixtures/state/readme-board.json --size
1600x1000` in light and dark into `docs/images/`, then the README on GitHub in light and dark. *Greg's look* at the
rendered README is F-04's acceptance.

**Out of scope** Any other README rewrite.

---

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
showing what the fixture filing command received. *Greg's look* at the entry.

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

### S-69 — The account's remote CI queue is read

**Feature** F-21 — Remote CI capacity.

**Owns** new `Sources/CroisquesseinKit/Forge/RemoteCIAdapter.swift` (protocol and command adapter), `Forge/RemoteCI.swift`;
new `Sources/CroisquesseinKit/Snapshot/RemoteCIState.swift` and its property in `CroisquesseinSnapshot.swift`; new
`Sources/CroisquesseinUI/Settings/RemoteCISettingsSection.swift`, `Resources/RemoteCISettings.xcstrings`, and its line in
`SettingsView.swift`; new `Tests/Fixtures/bin/ci-queue`, `Tests/Fixtures/forge/ci-saturated.json`, `ci-idle.json`,
`Tests/Fixtures/scenarios/remote-ci.json`; `docs/ADAPTERS.md` (the remote CI contract); new
`Tests/CroisquesseinKitTests/RemoteCITests.swift`.

**Context** [Remote CI](SPEC.md#usage-ledger-and-session-rules). On 2026-12-10 the account's free macOS runners were
held by about twenty Signalbox runs for over an hour, and every landing in every repository waited behind them. Contract
(one JSON object): runner kinds, each with its name (the label a workflow asks for, such as `macos-latest` or
`xcode-27`), jobs running, jobs queued and the oldest queued job's time; Croisquessein works out the oldest wait from the
injected clock. Read every few minutes (a setting, default 3). Follow S-26's discipline for figures: every reading
carries its source and age, a missing command reads "no data" and never zero, and a failing command keeps the previous
reading marked stale with its age and shows the error. The command is the user's; the reference setup's reads the
GitHub Actions runs of the account's repositories, so it needs no token Croisquessein holds.

**Tests** in `RemoteCITests.swift`, Swift Testing, with fixture commands and `ManualClock`:
- the saturated fixture gives each runner kind's running and queued counts and the oldest wait from the clock;
- with no command set, every runner kind reads "no data", not zero;
- a failing command keeps the previous reading, marked stale with its age, and shows its error;
- a second read happens only once the interval has passed on the clock;
- the snapshot carries the reading, so a view can be captured from it.

**Demonstrate** A scenario run of `remote-ci`: the export shows both fixtures' readings with source and age.

**Out of scope** Holding work S-70; the card S-71.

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

### S-71 — Remote CI sits beside the accounts

**Feature** F-21 — Remote CI capacity.

**Owns** `Sources/CroisquesseinUI/Accounts/AccountsView.swift`, `Accounts/AccountsViewModel.swift`; new
`Accounts/RemoteCICard.swift`; `Resources/Accounts.xcstrings`; new `Tests/Fixtures/state/accounts-remote-ci.json`;
`Tests/CroisquesseinUITests/AccountsViewModelTests.swift`.

**Context** [Main window](SPEC.md#main-window), Accounts row: remote CI's running and queued jobs beside the accounts,
from S-69's `RemoteCIState`. It reads at a glance from across the room like the account cards (S-33) but is not one:
it has no hue of its own, takes no drops (S-34's drop target excludes it) and has no Pause. Each runner kind shows
running, queued and the oldest wait; a kind over its threshold is marked saturated with S-04's waiting role, symbol and
word, never colour alone. Source and age sit beside the figures as S-33 shows a usage source, and "no data" and stale
readings are shown as such. Times come from the snapshot's "now", so a capture is stable. The fixture state holds one
saturated kind, one idle kind and one stale reading.

**Tests** in `AccountsViewModelTests.swift`, Swift Testing:
- a saturated kind gives its symbol, word and role, an idle kind none;
- "no data" and a stale reading each give their own text, never a zero;
- the card is not offered as a drop target;
- strings carry all five locales, with plural job counts.
The card's layout is covered by the captures, not tests.

**Demonstrate** The capture pair of `--view accounts --state Tests/Fixtures/state/accounts-remote-ci.json`. *Greg's
look.*

**Out of scope** The menu bar item; any action on the queue.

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

### S-73 — A result that only records tracker state is held

**Feature** F-22 — Held results.

**Owns** new `Sources/CroisquesseinKit/Loop/HeldResults.swift`; `Loop/Outcome.swift` (held); `Dispatch/BriefWriter.swift`
(the held instruction); new `Store/Migrations/M00xHeld.swift` and its line in `Schema.swift`; new
`Sources/CroisquesseinUI/Settings/HeldSettingsSection.swift`, `Resources/HeldSettings.xcstrings`, and its line in
`SettingsView.swift`; new `Tests/Fixtures/receipts/held.md`, `Tests/Fixtures/scenarios/held.json`; new
`Tests/CroisquesseinKitTests/HeldResultsTests.swift`; `BriefWriterTests.swift`.

**Context** [Held results](SPEC.md#held-results). On 2026-12-10 about ten Signalbox pull requests each landed one line
recording a blocker, each taking its own CI run and review slot. The brief's instruction (a setting) defaults to: "If
your only change records tracker state, such as a blocker you found, commit it on your branch, do not open a pull
request, and end with outcome held." S-41's outcome patterns gain held. Croisquessein then diffs the item's branch
against `origin/master` in its worktree (S-19): when every path matches the tracker patterns (a setting; defaults
`ISSUES.md`, `DECISIONS.md`, `SLICES.md`, `ROADMAP.md`, `ROADMAP-LINKS.md`, `LANES.md`, `FIX-BACKLOG.md`), the result is
stored as held with its branch and commits. Otherwise it is parked naming the first other path, as S-41 parks an
outcome it cannot trust. A held item's worktree is kept: S-19's clean-up removes only landed ones.

**Tests** Swift Testing, with `TempRepo`:
- `HeldResultsTests.swift`: a held receipt with a diff touching only `ISSUES.md` is stored held with branch and commits;
- a held receipt whose diff also touches `Sources/X.swift` is parked naming that path;
- a held receipt with an empty diff is parked "nothing to hold";
- a held item's worktree survives S-19's clean-up;
- `BriefWriterTests.swift`: the brief carries the held instruction, and an empty setting adds nothing.

**Demonstrate** A scenario run of `held`: the export shows one held result and one parked with its path.

**Out of scope** Combining and landing S-74.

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

### S-75 — Every decision records the inputs it was made from

**Feature** F-23 — Replay.

**Owns** `Sources/CroisquesseinKit/Dispatch/DecisionLog.swift` (the inputs); new `Dispatch/DecisionInputs.swift`; new
`Store/Migrations/M00xDecisionInputs.swift` and its line in `Schema.swift`; new
`Tests/CroisquesseinKitTests/DecisionInputsTests.swift`.

**Context** [Replay](SPEC.md#metrics-and-config-versioning). Replay needs every decision to carry what it was made
from, and the decision log (S-34) stores only the choice and its reason. This is the seam S-76 needs, so it comes
first. Record, per decision, the queue's order with each row's eligibility and skip reason (S-40), each account's
eligibility answer with every reason and the ledger figures behind it (S-28), and the values of every setting the
decision read: reserve, pacing, cost order (S-37) and tier rules, not a digest that cannot be replayed. Keep it
`Codable` and versioned so a later change can still read old records. A decision stored before this slice reads
"inputs not recorded" rather than failing to load. Nothing about how decisions are made changes.

**Tests** in `DecisionInputsTests.swift`, Swift Testing, with fixture queues and `ManualClock`:
- an automatic dispatch stores the queue's order with eligibility, each account's eligibility and figures, and the
  setting values it read;
- a manual drop stores the same and records "by hand";
- a departure from the order stores the order and its logged reason;
- stored inputs read back equal to what was written;
- a decision row without inputs reads "inputs not recorded";
- the choices made are the same as before this slice for the same fixture run.

**Demonstrate** A scenario run of `auto-dispatch` (S-37's) with the export showing each decision's recorded inputs.

**Out of scope** Replaying them S-76.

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

---

## Parked

Slices deliberately not being built. Invisible to `/do-slice` and `/work-slices`.
