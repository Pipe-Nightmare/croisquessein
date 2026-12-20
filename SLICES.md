# Croisquessein — Slices

The version directories below hold the live queue. Links under **Moved briefs** preserve existing references.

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

[Slice records](docs/slices/v1.0.0/). Each slice carries its status, lane and dependencies.

The Lane column assigns ownership under [LANES.md](LANES.md); a free lane never makes a slice eligible, its
`Depends on` does.

| ID | Slice | Done when | Depends on | Landed | Lane |
|---|---|---|---|---|---|
<!-- tracker-records: docs/slices/v1.0.0/S-*.md rows -->

<!-- tracker-records: docs/slices/v1.0.0/S-*.md bodies -->

## v1.2.0 — Native remote control

[Slice records](docs/slices/v1.2.0/). Each slice carries its status, lane and dependencies.

The existing Mac app and an iPad client show one Studio's work. The authenticated
connection comes first, then the live Board and the shared iPad view, then the views and
controls in [the spec](SPEC.md#native-remote-control). [Lane order](LANES.md#native-remote-control)
keeps S-101 through S-105 with their existing owners.

[Dispatch from either Board](SPEC.md#dispatch-from-a-client) adds S-124 through S-128
under [D-62](docs/decisions/D-62.md). Start the installed Studio proof separately.
Real-device demonstrations use the installed apps outside CI. Keep raw evidence private
and commit only a redacted summary. A fixture alone cannot close S-124 or S-128.
[S-129](docs/slices/v1.2.0/S-129.md) checks the handoff to Signalbox separately.

| ID | Slice | Done when | Depends on | Landed | Lane |
| --- | --- | --- | --- | --- | --- |
<!-- tracker-records: docs/slices/v1.2.0/S-*.md rows -->

<!-- tracker-records: docs/slices/v1.2.0/S-*.md bodies -->

## v1.3.0 — Worker tiers and two-stage dispatch

[Slice records](docs/slices/v1.3.0/) · [Lane order](LANES.md#worker-tiers-and-two-stage-dispatch)
· [Contract](SPEC.md#worker-routing-and-evidence). This cut leaves the current milestone unchanged.
Its six unbuilt slices are [parked](#parked) ([D-61](DECISIONS.md)); the twelve that landed stay here.

Paths in these briefs are relative to `Sources/CroisquesseinKit/` unless rooted at the repository.
`UI/` means `Sources/CroisquesseinUI/`. Test filenames use `Tests/CroisquesseinKitTests/`
or, with `UI/`, `Tests/CroisquesseinUITests/`. Each named new scenario includes its JSON
under `Tests/Fixtures/scenarios/` and its ScenarioRunner registration where needed.
Use Swift Testing, ManualClock, TempRepo and fixture CLIs only. Follow the
[service walkthrough](docs/DEVELOPMENT.md#talking-to-a-built-apps-agent) with a disposable
store and local remotes. Use the dev tool and capture pairs above. Every changed view
includes both appearances, en/es/de/fr/ja and applicable plural tests in the pull request.

| ID | Slice | Done when | Depends on | Landed | Lane |
| --- | --- | --- | --- | --- | --- |
<!-- tracker-records: docs/slices/v1.3.0/S-*.md rows -->

<!-- tracker-records: docs/slices/v1.3.0/S-*.md bodies -->

## v1.4.0 — Workspace redesign

[Records](docs/slices/v1.4.0/) · [One WORKSPACE lane](LANES.md#workspace-redesign)
· [Design, editor inventory and checks](docs/WORKSPACE.md). Start with the sidebar.
Each successor waits for the previous change to land, except within the
[Sessions pilot](docs/lanes/WORKSPACE.md#sessions-pilot). Keep the current milestone intact.

| ID | Slice | Done when | Depends on | Landed | Lane |
| --- | --- | --- | --- | --- | --- |
<!-- tracker-records: docs/slices/v1.4.0/S-*.md rows -->

<!-- tracker-records: docs/slices/v1.4.0/S-*.md bodies -->

## v1.5.0 — Everyday usability and polish

[Records](docs/slices/v1.5.0/) · [Concurrent lanes](LANES.md#everyday-usability-and-polish)
· [Live checks](docs/POLISH.md#evidence). Start with Change host. Preserve older queues.

| ID | Slice | Done when | Depends on | Landed | Lane |
| --- | --- | --- | --- | --- | --- |
<!-- tracker-records: docs/slices/v1.5.0/S-*.md rows -->

<!-- tracker-records: docs/slices/v1.5.0/S-*.md bodies -->

## v1.6.0 — Everyday reliability

[Records](docs/slices/v1.6.0/) · [Ownership](docs/lanes/RECOVERY.md) · [Issue order and walkthrough](docs/RECOVERY.md)

| ID | Slice | Done when | Depends on | Landed | Lane |
| --- | --- | --- | --- | --- | --- |
<!-- tracker-records: docs/slices/v1.6.0/S-*.md rows -->

<!-- tracker-records: docs/slices/v1.6.0/S-*.md bodies -->

## Parked

Slices deliberately not being built. Invisible to `/do-slice` and `/work-slices`.

[Parked records](docs/slices/parked/). Parked 2026-12-15 by Greg's MVP ruling ([D-61](DECISIONS.md)): S-112,
S-117, S-118, S-119, S-122 and S-123, the unbuilt rest of v1.3.0. Each keeps its ID, brief and dependencies; move
its record back into a version folder to schedule it again.

| ID | Slice | Done when | Depends on | Landed | Lane |
| --- | --- | --- | --- | --- | --- |
<!-- tracker-records: docs/slices/parked/S-*.md rows -->

<!-- tracker-records: docs/slices/parked/S-*.md bodies -->

## Moved briefs

<a name="s-100--the-ipad-opens-the-studios-board"></a>
- [S-100 — The iPad opens the Studio's Board](docs/slices/v1.2.0/S-100.md)

<a name="s-101--both-boards-show-recent-outcomes"></a>
- [S-101 — Both Boards show recent outcomes](docs/slices/v1.2.0/S-101.md)

<a name="s-102--both-clients-show-live-studio-sessions"></a>
- [S-102 — Both clients show live Studio sessions](docs/slices/v1.2.0/S-102.md)

<a name="s-103--both-clients-show-studio-account-capacity"></a>
- [S-103 — Both clients show Studio account capacity](docs/slices/v1.2.0/S-103.md)

<a name="s-104--either-client-pauses-or-resumes-new-account-work"></a>
- [S-104 — Either client pauses or resumes new account work](docs/slices/v1.2.0/S-104.md)

<a name="s-105--either-client-stops-one-studio-session-cleanly"></a>
- [S-105 — Either client stops one Studio session cleanly](docs/slices/v1.2.0/S-105.md)

<a name="s-44--the-up-front-gate-and-milestone-digests"></a>
- [S-44 — The up-front gate and milestone digests](docs/slices/v1.0.0/S-44.md)

<a name="s-45--the-run-control"></a>
- [S-45 — The run control](docs/slices/v1.0.0/S-45.md)

<a name="s-46--two-workers-side-by-side-only-when-they-cannot-collide"></a>
- [S-46 — Two workers side by side only when they cannot collide](docs/slices/v1.0.0/S-46.md)

<a name="s-49--an-item-goes-only-where-its-size-fits"></a>
- [S-49 — An item goes only where its size fits](docs/slices/v1.0.0/S-49.md)

<a name="s-51--one-inbox-for-everything-that-needs-a-human"></a>
- [S-51 — One inbox for everything that needs a human](docs/slices/v1.0.0/S-51.md)

<a name="s-52--answering-from-the-inbox"></a>
- [S-52 — Answering from the inbox](docs/slices/v1.0.0/S-52.md)

<a name="s-53--mac-notifications-with-quiet-hours"></a>
- [S-53 — Mac notifications with quiet hours](docs/slices/v1.0.0/S-53.md)

<a name="s-54--the-morning-summary"></a>
- [S-54 — The morning summary](docs/slices/v1.0.0/S-54.md)

<a name="s-56--the-metrics-view-and-config-history"></a>
- [S-56 — The Metrics view and config history](docs/slices/v1.0.0/S-56.md)

<a name="s-60--each-sessions-friction-is-measured-against-its-peers"></a>
- [S-60 — Each session's friction is measured against its peers](docs/slices/v1.0.0/S-60.md)

<a name="s-61--workers-are-asked-for-improvement-notes-and-their-notes-are-read"></a>
- [S-61 — Workers are asked for improvement notes, and their notes are read](docs/slices/v1.0.0/S-61.md)

<a name="s-62--recurring-friction-becomes-an-improvement-candidate"></a>
- [S-62 — Recurring friction becomes an improvement candidate](docs/slices/v1.0.0/S-62.md)

<a name="s-63--a-candidate-is-accepted-or-dropped-from-the-inbox"></a>
- [S-63 — A candidate is accepted or dropped from the inbox](docs/slices/v1.0.0/S-63.md)

<a name="s-64--a-filed-improvement-gets-its-turn-each-milestone"></a>
- [S-64 — A filed improvement gets its turn each milestone](docs/slices/v1.0.0/S-64.md)

<a name="s-65--each-accepted-improvement-is-checked-against-its-figure"></a>
- [S-65 — Each accepted improvement is checked against its figure](docs/slices/v1.0.0/S-65.md)

<a name="s-66--the-metrics-view-shows-each-improvement-against-its-baseline"></a>
- [S-66 — The Metrics view shows each improvement against its baseline](docs/slices/v1.0.0/S-66.md)

<a name="s-67--a-pull-request-is-followed-until-it-merges"></a>
- [S-67 — A pull request is followed until it merges](docs/slices/v1.0.0/S-67.md)

<a name="s-68--a-stalled-pull-request-is-brought-up-to-date"></a>
- [S-68 — A stalled pull request is brought up to date](docs/slices/v1.0.0/S-68.md)

<a name="s-70--new-work-waits-while-remote-ci-is-saturated"></a>
- [S-70 — New work waits while remote CI is saturated](docs/slices/v1.0.0/S-70.md)

<a name="s-72--a-push-refused-by-branch-protection-raises-a-rules-flag"></a>
- [S-72 — A push refused by branch protection raises a rules flag](docs/slices/v1.0.0/S-72.md)

<a name="s-74--held-results-land-together"></a>
- [S-74 — Held results land together](docs/slices/v1.0.0/S-74.md)

<a name="s-76--a-past-run-replays-against-changed-settings"></a>
- [S-76 — A past run replays against changed settings](docs/slices/v1.0.0/S-76.md)

<a name="s-79--canaries-and-renders-run-from-the-running-app"></a>
- [S-79 — Canaries and renders run from the running app](docs/slices/v1.0.0/S-79.md)

<a name="s-81--runaway-rules-are-set-in-settings"></a>
- [S-81 — Runaway rules are set in Settings](docs/slices/v1.0.0/S-81.md)

<a name="s-83--a-drop-or-dispatch-in-the-running-app-starts-a-real-session"></a>
- [S-83 — A drop or Dispatch in the running app starts a real session](docs/slices/v1.0.0/S-83.md)

<a name="s-84--the-window-shows-the-sessions-the-agent-is-running"></a>
- [S-84 — The window shows the sessions the agent is running](docs/slices/v1.0.0/S-84.md)

<a name="s-85--landed-and-abandoned-worktrees-are-cleared"></a>
- [S-85 — Landed and abandoned worktrees are cleared](docs/slices/v1.0.0/S-85.md)

<a name="s-86--a-restarted-agent-settles-what-it-left-running"></a>
- [S-86 — A restarted agent settles what it left running](docs/slices/v1.0.0/S-86.md)

<a name="s-87--an-unattended-run-lives-in-the-background-agent"></a>
- [S-87 — An unattended run lives in the background agent](docs/slices/v1.0.0/S-87.md)

<a name="s-88--gates-and-the-inbox-are-answered-through-the-agent"></a>
- [S-88 — Gates and the inbox are answered through the agent](docs/slices/v1.0.0/S-88.md)

<a name="s-89--account-cards-act-through-the-agent"></a>
- [S-89 — Account cards act through the agent](docs/slices/v1.0.0/S-89.md)

<a name="s-90--notifications-and-the-morning-summary-come-from-real-runs"></a>
- [S-90 — Notifications and the morning summary come from real runs](docs/slices/v1.0.0/S-90.md)

<a name="s-91--metrics-and-improvements-are-live"></a>
- [S-91 — Metrics and improvements are live](docs/slices/v1.0.0/S-91.md)

<a name="s-92--the-agent-follows-landings-between-runs"></a>
- [S-92 — The agent follows landings between runs](docs/slices/v1.0.0/S-92.md)

<a name="s-93--the-real-service-works-a-queue-end-to-end"></a>
- [S-93 — The real service works a queue end to end](docs/slices/v1.0.0/S-93.md)

<a name="s-94--a-queued-item-is-followed-through-its-lockkeeper-status-file"></a>
- [S-94 — A queued item is followed through its Lockkeeper status file](docs/slices/v1.0.0/S-94.md)

<a name="s-95--each-repositorys-lockkeeper-status-folder-is-set-in-settings"></a>
- [S-95 — Each repository's Lockkeeper status folder is set in Settings](docs/slices/v1.0.0/S-95.md)

<a name="s-96--each-queued-items-card-shows-its-journey-to-master"></a>
- [S-96 — Each queued item's card shows its journey to master](docs/slices/v1.0.0/S-96.md)

<a name="s-97--a-rejected-item-goes-back-to-a-worker-with-its-branch-failing-tests-and-log"></a>
- [S-97 — A rejected item goes back to a worker with its branch, failing tests and log](docs/slices/v1.0.0/S-97.md)

<a name="s-98--the-mac-connects-to-the-studio"></a>
- [S-98 — The Mac connects to the Studio](docs/slices/v1.2.0/S-98.md)

<a name="s-99--the-mac-board-shows-the-studios-queue"></a>
- [S-99 — The Mac Board shows the Studio's queue](docs/slices/v1.2.0/S-99.md)
