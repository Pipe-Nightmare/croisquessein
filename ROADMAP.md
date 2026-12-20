---
roadmap:
  updated: 2026-12-20
  milestone: "v1.2.0 — Native remote control"
  state: in-progress
  target: null
  blocked_by: []
---

# Croisquessein — Roadmap

Progress below records the state at the tracker layout change. Run the canonical roadmap check with `--render` for current progress.

[SPEC.md](SPEC.md) wins. There is no committed delivery date. Agents close slices when their checks pass
([D-25](DECISIONS.md)) and close each roadmap feature as soon as its required slices land ([D-34](DECISIONS.md));
real-use feedback is filed as new issues or slices.

## v1.0.0 — Claude and Codex, unattended

Phases 1 to 4 of the specification, for the two hooked accounts ([D-02](DECISIONS.md)).
Design runs alongside from the start: the mark, the icon and the design system come before
the views that use them.

| Feature | Notes | Progress |
| --- | --- | --- |
| Native foundation | F-01; The Xcode project, a SwiftUI window and menu bar item, a background agent process that keeps runs going when the window closes or the app quits ([D-06](DECISIONS.md)), the SQLite store, adapter protocols with fixture doubles, and `./test/run.sh` building and testing the app in CI. | F-01: 5/7 slices; open: S-86, S-93; acceptance: not-required |
| ~~Identity: mark and app icon~~ | F-02; Croisquessein's own mark and macOS app icon, light and dark masters in `docs/brand/`. Bright and saturated, never Signalbox's yellow and near-black. | F-02: 2/2 slices; acceptance: not-required |
| ~~Design system~~ | F-03; Named colours with light and dark values (a vivid hue per account and per tier), a type scale, surfaces, and a motion vocabulary: a session breathes, a hand-off travels, a landing lands. A capture tool renders any view headless in either appearance. | F-03: 3/3 slices; acceptance: not-required |
| ~~A beautiful README~~ | F-04; A designed README in the spirit of Signalbox's: the mark in light and dark, a strong line, badges, a picture of the board, and a short path to contributing. | F-04: 2/2 slices; acceptance: not-required |
| Config rendering and canaries | F-05; Render a user-named config source to Claude Code and Codex, a debounced watcher, generated rules files with a canary line, the canary check, and the Config view. | F-05: 5/6 slices; open: S-79; acceptance: not-required |
| ~~CLI adapters~~ | F-06; Claude Code and Codex adapters: headless launch, parsed event stream, exit classification, limit patterns and clean stop. | F-06: 3/3 slices; acceptance: not-required |
| Worktrees, snapshots and hand-off | F-07; A worktree per item, hidden snapshot refs every few minutes and on exit, capture on exit, the hand-off bundle and the resume policy. | F-07: 5/7 slices; open: S-85, S-86; acceptance: not-required |
| Runaway detection and environment | F-08; Lease-aware no-progress, repetition, burn-rate, process-count and ceiling rules; the clean stop that releases leases; per-adapter environment allowlists. | F-08: 5/6 slices; open: S-81; acceptance: not-required |
| ~~Usage ledger and session rules~~ | F-09; Usage from each adapter with its source, reserve, weekly pacing, cooldowns, capacity profiles and reset-aware scheduling. | F-09: 7/7 slices; acceptance: not-required |
| ~~Board, accounts and sessions~~ | F-10; The board, account cards, live sessions and decision log views, and the menu bar item's compact state. | F-10: 11/11 slices; acceptance: not-required |
| Manual dispatch | F-11; Drag an item onto an account, or Dispatch to let Croisquessein choose; tier overrides logged. | F-11: 3/4 slices; open: S-83; acceptance: not-required |
| The unattended work loop | F-12; Work-source adapter, the ranked order, up-front gate and milestones, attended and unattended modes, outcomes, landing confirmation on the remote, and stop conditions. | F-12: 6/13 slices; open: S-44, S-45, S-46, S-87, S-88, S-92, S-93; acceptance: not-required |
| Tiers, sizing and escalation | F-13; Tier and size fields read from slices, eligibility by tier, sizing against capacity, escalation after two failures. | F-13: 1/2 slices; open: S-49; acceptance: not-required |
| ~~Inbox, notifications and morning summary~~ | F-14; One inbox for owed decisions, gate digests, built items, runaway stops and failed canaries; Mac notifications with quiet hours; the morning summary. | F-14: 6/6 slices; acceptance: not-required |
| Metrics and config versioning | F-15; Per-account metrics over 7 and 30 days, split by config commit, and the Metrics view. | F-15: 1/3 slices; open: S-56, S-91; acceptance: not-required |
| Continuous improvement | F-19; Measured friction per session, improvement notes in each worker's receipt, recurring friction raised as candidates in the inbox and digests, accepted candidates filed through the user's command and given a turn each milestone, each accepted improvement checked against its baseline, and a push refused by branch protection flagged against the repository's instructions. | F-19: 0/9 slices; open: S-60, S-61, S-62, S-63, S-64, S-65, S-66, S-72, S-91; acceptance: not-required |
| Pull request landings | F-20; A pull request followed on the forge until merged, confirmed by its merge commit on `origin/master`; a cancelled check or a branch behind updated through the forge; failures made repair items. | F-20: 0/3 slices; open: S-67, S-68, S-92; acceptance: not-required |
| ~~Remote CI capacity~~ | F-21; The account's running and queued CI jobs read per runner kind, new work held while the queue is saturated, each pull request's runner wait recorded, and remote CI shown beside the accounts. | F-21: 4/4 slices; acceptance: not-required |
| Held results | F-22; Tracker-only results held instead of landed one by one, combined onto one branch at a milestone, and landed by one tier-1 item. | F-22: 1/2 slices; open: S-74; acceptance: not-required |
| Replay | F-23; Every decision records its inputs, and a past run replays against changed settings, listing each decision that would differ. | F-23: 1/2 slices; open: S-76; acceptance: not-required |
| Merge queue landings | F-24; A queued item followed through its repository's Lockkeeper status file (`queue-observation-v2.json`) and nothing else ([D-55](DECISIONS.md)): its journey to master (queued, which batch, gating with the stage, landed, or rejected with the failing tests and log) on its card, a rejection sent back to a worker with its branch, failing tests and log, and the merge queue command of [D-43](DECISIONS.md) removed. A repository not on Lockkeeper is confirmed by the remote check alone. No runner panel: that is Signalbox Control's. | F-24: 0/5 slices; open: S-92, S-94, S-95, S-96, S-97; acceptance: not-required |

## v1.2.0 — Native remote control

Open Croisquessein from a MacBook or iPad while one Mac Studio keeps the queue, agents
and worktrees. The Mac uses the existing native window; the iPad shares the views and adapts
navigation for touch. See [Native remote control](SPEC.md#native-remote-control) for the
connection, visible state and controls.

The [MVP](docs/decisions/D-62.md) lets either device start one eligible Board item.
The Studio chooses the account and runs the job. Both clients follow the same work to
a verified landing. Keep S-101 through S-105 in place. In parallel, prove a real
Studio dispatch ([S-124](docs/slices/v1.2.0/S-124.md)) with the installed service.
[Lane order](LANES.md#native-remote-control) covers the handoffs through S-128.

[Rehearse the Moon Cola handoff](docs/slices/v1.2.0/S-129.md) once the queue exporter
can supply its current work. A rewritten branch cannot prove landing under
[D-55](docs/decisions/D-55.md). Use a single eligible code change on a current base.
After that proof, [Signalbox Control](https://github.com/Pipe-Nightmare/signalbox-control)
S-112 owns the combined demonstration. Trace one remote dispatch of eligible Moon Cola
work through tests on both Macs to the same confirmed landing. Keep dispatch usable
independently of Signalbox and the existing repository landing route unchanged.

| Feature | Notes | Progress |
| --- | --- | --- |
| Private connection to the Studio | F-25; The existing Mac window and a native iPad app open the Studio's Board over an authenticated private connection and show when their last reading is stale. | F-25: 0/3 slices; open: S-98, S-99, S-100; acceptance: not-required |
| Live work on Mac and iPad | F-26; The Board shows recent outcomes; Sessions and Accounts show the Studio's active work and account capacity. | F-26: 0/3 slices; open: S-101, S-102, S-103; acceptance: not-required |
| Remote pause and clean stop | F-27; Pause or resume new work on an account, and stop one identified session through the Studio's existing clean-stop path. | F-27: 0/2 slices; open: S-104, S-105; acceptance: not-required |
| Dispatch from Mac and iPad through confirmed landing | F-36; Start one real job from each device. Reconnect to its Studio session and distinguish a worker report from the confirmed result on both clients. | F-36: 0/5 slices; open: S-124, S-125, S-126, S-127, S-128; acceptance: not-required |
| A dispatchable item for the two-Mac test | F-37; Verify the real Board input and rehearse landing on the existing queue route before the joint demonstration. | F-37: 0/1 slices; open: S-129; acceptance: not-required |

## v1.3.0 — Worker tiers and two-stage dispatch

[Worker routing and evidence](SPEC.md#worker-routing-and-evidence) defines the planned contract.
[Lane order](LANES.md#worker-tiers-and-two-stage-dispatch) separates independent work from shared changes.

Twelve of its eighteen slices have landed. The other six are [parked](SLICES.md#parked) until the
remote MVP is in use ([D-61](DECISIONS.md)); F-28 to F-32 stay open on them and F-33 to F-35 are built.

| Feature | Notes | Progress |
| --- | --- | --- |
| Complexity hints and tier badges on the Board | F-28; Read optional queue advice separately from numeric eligibility. Show hint, source and effective tier on Board and Sessions with a Board filter. | F-28: 1/2 slices; parked: S-112; acceptance: not-required |
| Two-stage progress and escalation state | F-29; Track implement → ready-for-verification → finish for eligible heavy direct pushes. Follow existing tickets, surface failures and link repair evidence. | F-29: 2/3 slices; parked: S-119; acceptance: not-required |
| Pre-scout packets and tier overrides | F-30; Inspect narrow read-only evidence packets. Request a starting tier or split from Board or manual dispatch with a logged safety check. | F-30: 0/2 slices; parked: S-117, S-118; acceptance: not-required |
| Tier savings and escalation metrics | F-31; Compare 7-day and 30-day first-pass, repair and finisher rates, launch share and complete costs by skill and model with coverage visible. | F-31: 2/3 slices; parked: S-122; acceptance: not-required |
| Prepared worker startup | F-32; Give a worker one filed template with verified source, checkout, ownership and checks. Prove the full journey with fixture tools. | F-32: 1/2 slices; parked: S-123; acceptance: not-required |
| Model and effort policy | F-33; Apply configurable models, effort, expiring allowances and capability fallback. Keep repairs on default through completion. | F-33: 2/2 slices; acceptance: not-required |
| Automatic attempt receipts | F-34; Capture incomplete and completed sessions automatically. Separate parent usage from worker totals and preserve observed identity. | F-34: 2/2 slices; acceptance: not-required |
| Checkpoint continuation and failed approaches | F-35; Resume the unfinished stage with the same evidence and stop identical failed approaches. | F-35: 2/2 slices; acceptance: not-required |

## v1.4.0 — Workspace redesign

The [workspace](SPEC.md#workspace-redesign) keeps a piece of work reachable from its first
question to its confirmed result. Select the [WORKSPACE lane](LANES.md#workspace-redesign)
independently of the current milestone. The parked worker features stay parked.

| Feature | Notes | Progress |
| --- | --- | --- |
| A workspace that remembers its place | F-38; Restore project context, search the ranked list and follow a prerequisite back to the full brief. | F-38: 0/5 slices; acceptance: not-required |
| Declared lanes and release progress | F-39; Separate work kind, declared ownership and release history. | F-39: 0/2 slices; acceptance: not-required |
| ~~Durable results and landing evidence~~ | F-40; Reopen outcomes by execution and follow verified landing. | F-40: 2/2 slices; acceptance: not-required |
| Reviewed dispatch within exact limits | F-41; Review one item or a bounded local scope before starting or scheduling. | F-41: 0/3 slices; acceptance: not-required |
| Shared requests and human decisions | F-42; Route every intervention once and preserve confirmed answers and linked discussion. | F-42: 0/5 slices; acceptance: not-required |
| Runs and recorded activity | F-43; Inspect workers, gates, stop choices, historical attempts and read-only replay. | F-43: 0/5 slices; acceptance: not-required |
| ~~Account readiness and installation controls~~ | F-44; Explain capacity and give each existing editor one home. | F-44: 5/5 slices; acceptance: not-required |
| Native clients with limited controls | F-45; Use the permitted Studio views and actions on Mac and iPad. | F-45: 0/3 slices; acceptance: not-required |
| Linked summaries and system shortcuts | F-46; Open underlying records from Metrics, Overview, menu and notifications across accessible layouts. | F-46: 0/4 slices; acceptance: not-required |

## v1.5.0 — Everyday usability and polish

[Keep the next action clear](SPEC.md#everyday-usability-and-polish) across both Mac modes and iPad.
Start with safe host changes and visible selection. Select [these lanes](LANES.md#everyday-usability-and-polish)
explicitly. Installed dispatch proof and parked work retain their existing scope.

| Feature | Notes | Progress |
| --- | --- | --- |
| Safe host switching and one remote queue | F-47; Keep the active connection through cancellation, search one board and review on Mac or iPad. | F-47: 0/3 slices; acceptance: not-required |
| Actions that follow the visible item | F-48; Separate selections by tab, reveal filtered matches, preserve trails and read the full supplied brief. | F-48: 0/4 slices; acceptance: not-required |
| An honest start review | F-49; See blockers before review and confirm exactly what a bounded run includes. | F-49: 0/2 slices; acceptance: not-required |
| A stable window with a way back | F-50; Keep usable window sizes and recover lost selections, absent sources or interrupted service. | F-50: 0/2 slices; acceptance: not-required |
| Configuration and account recovery | F-51; Reach the right setting, compare effective worker choices and see why an account can take work. | F-51: 0/3 slices; acceptance: not-required |
| One history per item | F-52; Group results and activity by item and follow a metric to its exact contributors. | F-52: 0/3 slices; acceptance: not-required |
| Requests and workers at a glance | F-53; Recover stopped attempts, identify waits and read questions at compact sizes. | F-53: 0/3 slices; acceptance: not-required |
| Counts that explain themselves | F-54; Distinguish partial planning data, current states and questions the user can answer. | F-54: 0/2 slices; acceptance: not-required |
| Consistent navigation at every size | F-55; Finish the full keyboard and touch routes with legible controls in light and dark. | F-55: 0/1 slices; acceptance: not-required |

## v1.6.0 — Everyday reliability

Select this version explicitly. Follow the [recovery plan](docs/RECOVERY.md) for
issue ownership and native checks. The installed dispatch proofs stay in v1.2.0.

| Feature | Notes | Progress |
| --- | --- | --- |
| A reproducible native walkthrough | F-56; Exercise the installed window with a disposable service before changing behaviour. | F-56: 0/1 slices; acceptance: not-required |
| Trustworthy work and account state | F-57; Reconcile readiness, waiting work and the target of each action across refresh. | F-57: 0/2 slices; acceptance: not-required |
| One route to a working setup | F-58; Reach settings, change configuration and verify what the service actually uses. | F-58: 0/2 slices; acceptance: not-required |
| A readable queue and a bounded start | F-59; Browse several items together and confirm the visible scope before any work starts. | F-59: 0/2 slices; acceptance: not-required |
| Questions and results in context | F-60; Answer the right question, identify attempts at a glance and return to the originating record. | F-60: 0/3 slices; acceptance: not-required |
| Reliable remote review | F-61; Distinguish repeated items, see a request receipt and recover a connection on both clients. | F-61: 0/2 slices; acceptance: not-required |
| A complete working day | F-62; Repeat the installed journey from a cold start through a verified fixture result. | F-62: 0/1 slices; acceptance: not-required |

## Unversioned backlog

Antigravity, Kiro and Cursor have no scheduled release or construction slices.
The [provider notes](SPEC.md#provider-backlog) describe the intended integrations.
Work from these accounts stops at `built` ([D-03](DECISIONS.md)).

| Feature | Notes | Progress |
| --- | --- | --- |
| Antigravity | F-16; Adapter and render target, with quota per model group. | F-16: not sliced; acceptance: not-required. |
| Kiro | F-17; Adapter and render target, with monthly credits and copied steering. | F-17: not sliced; acceptance: not-required. |
| Cursor | F-18; Adapter and render target, with estimated usage and a strict child-process limit. | F-18: not sliced; acceptance: not-required. |

## Deliberately not doing

No release, notarisation, App Store submission or upload in v1.0.0. No direct model API
calls, no token extraction, no several accounts on one provider, no local models, no
cross-provider review.
