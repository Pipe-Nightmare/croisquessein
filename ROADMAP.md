---
roadmap:
  updated: 2026-12-13
  milestone: "v1.0.0 — Claude and Codex, unattended"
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
| Inbox, notifications and morning summary | F-14; One inbox for owed decisions, gate digests, built items, runaway stops and failed canaries; Mac notifications with quiet hours; the morning summary. | F-14: 0/6 slices; open: S-51, S-52, S-53, S-54, S-88, S-90; acceptance: not-required |
| Metrics and config versioning | F-15; Per-account metrics over 7 and 30 days, split by config commit, and the Metrics view. | F-15: 1/3 slices; open: S-56, S-91; acceptance: not-required |
| Continuous improvement | F-19; Measured friction per session, improvement notes in each worker's receipt, recurring friction raised as candidates in the inbox and digests, accepted candidates filed through the user's command and given a turn each milestone, each accepted improvement checked against its baseline, and a push refused by branch protection flagged against the repository's instructions. | F-19: 0/9 slices; open: S-60, S-61, S-62, S-63, S-64, S-65, S-66, S-72, S-91; acceptance: not-required |
| Pull request landings | F-20; A pull request followed on the forge until merged, confirmed by its merge commit on `origin/master`; a cancelled check or a branch behind updated through the forge; failures made repair items. | F-20: 0/3 slices; open: S-67, S-68, S-92; acceptance: not-required |
| ~~Remote CI capacity~~ | F-21; The account's running and queued CI jobs read per runner kind, new work held while the queue is saturated, each pull request's runner wait recorded, and remote CI shown beside the accounts. | F-21: 4/4 slices; acceptance: not-required |
| Held results | F-22; Tracker-only results held instead of landed one by one, combined onto one branch at a milestone, and landed by one tier-1 item. | F-22: 1/2 slices; open: S-74; acceptance: not-required |
| Replay | F-23; Every decision records its inputs, and a past run replays against changed settings, listing each decision that would differ. | F-23: 1/2 slices; open: S-76; acceptance: not-required |
| Merge queue landings | F-24; A queued item followed through its repository's Lockkeeper status file (`queue-observation-v2.json`) and nothing else ([D-55](DECISIONS.md)): its journey to master (queued, which batch, gating with the stage, landed, or rejected with the failing tests and log) on its card, a rejection sent back to a worker with its branch, failing tests and log, and the merge queue command of [D-43](DECISIONS.md) removed. A repository not on Lockkeeper is confirmed by the remote check alone. No runner panel: that is Signalbox Control's. | F-24: 0/5 slices; open: S-92, S-94, S-95, S-96, S-97; acceptance: not-required |

## v1.1.0 — More providers

Phase 5. Work from these accounts stops at `built` ([D-03](DECISIONS.md)).

| Feature | Notes | Progress |
| --- | --- | --- |
| Antigravity | F-16; Adapter and render target, with quota per model group. | F-16: not sliced; acceptance: not-required. |
| Kiro | F-17; Adapter and render target, with monthly credits and copied steering. | F-17: not sliced; acceptance: not-required. |
| Cursor | F-18; Adapter and render target, with estimated usage and a strict child-process limit. | F-18: not sliced; acceptance: not-required. |

## v1.2.0 — Native remote control

Open Croisquessein from a MacBook or iPad while one Mac Studio keeps the queue, agents
and worktrees. The Mac uses the existing native window; the iPad shares the views and adapts
navigation for touch. See [Native remote control](SPEC.md#native-remote-control) for the
connection, visible state and controls.

| Feature | Notes | Progress |
| --- | --- | --- |
| Private connection to the Studio | F-25; The existing Mac window and a native iPad app open the Studio's Board over an authenticated private connection and show when their last reading is stale. | F-25: 0/3 slices; open: S-98, S-99, S-100; acceptance: not-required |
| Live work on Mac and iPad | F-26; The Board shows recent outcomes; Sessions and Accounts show the Studio's active work and account capacity. | F-26: 0/3 slices; open: S-101, S-102, S-103; acceptance: not-required |
| Remote pause and clean stop | F-27; Pause or resume new work on an account, and stop one identified session through the Studio's existing clean-stop path. | F-27: 0/2 slices; open: S-104, S-105; acceptance: not-required |

## v1.3.0 — Worker tiers and two-stage dispatch

Surface the `fast` / `default` worker tiers, per-item complexity hints, two-stage coding-to-finisher handoffs, and measured tier savings in Croisquessein's Board, Sessions, and Metrics views.

| Feature | Notes | Progress |
| --- | --- | --- |
| Complexity hints and tier badges on the Board | F-28; Read the queue's resolved worker tier (`fast`, `default`, or `-`) and per-item complexity hints from slice and issue adapters; show a vivid tier pill and its source (explicit tag vs class default) on every Board card and Session row, with a tier filter on the Board. | F-28: not sliced; acceptance: not-required. |
| Two-stage progress and escalation state | F-29; Show `Stage: implement` (`default`) → `ready-to-land` → `Stage: finish` (`fast`) as one unified item journey on the Board card and Sessions view, and badge automatic `fast` → `default` repair escalations with the failing check and log link. | F-29: not sliced; acceptance: not-required. |
| Pre-scout packets and tier overrides | F-30; Surface `fast` pre-scout context packets (`<ID>-context.md`) in the item inspector, and let the user override an item's starting tier or two-stage split from the Board or manual dispatch, logged in the decision log. | F-30: not sliced; acceptance: not-required. |
| Tier savings and escalation metrics | F-31; Extend the Metrics view (7-day and 30-day) with `fast` vs `default` share, cost per landed item by tier, `fast` first-pass vs escalation/repair rate, and two-stage finisher pass rate so tier routing is judged on measured outcomes. | F-31: not sliced; acceptance: not-required. |

## Deliberately not doing

No release, notarisation, App Store submission or upload in v1.0.0. No direct model API
calls, no token extraction, no several accounts on one provider, no local models, no
cross-provider review.
