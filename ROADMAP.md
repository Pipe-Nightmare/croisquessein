---
roadmap:
  updated: 2026-12-10
  milestone: "v1.0.0 — Claude and Codex, unattended"
  state: planned
  target: null
  blocked_by: []
---

# Croisquessein — Roadmap

[SPEC.md](SPEC.md) wins. The app builds and opens an empty window (S-01) and keeps its runtime state in a SQLite store
that survives a relaunch (S-08); no feature, visual
approval or acceptance is complete. There is no committed delivery date. Each feature's acceptance is Greg's own use
of it on his Mac, recorded separately from its slices landing.

## v1.0.0 — Claude and Codex, unattended

Phases 1 to 4 of the specification, for the two hooked accounts ([D-02](DECISIONS.md)).
Design runs alongside from the start: the mark, the icon and the design system come before
the views that use them.

| Feature | Notes | Progress |
| --- | --- | --- |
| Native foundation | F-01; The Xcode project, a SwiftUI window and menu bar item, a background agent process that keeps runs going when the window closes or the app quits ([D-06](DECISIONS.md)), the SQLite store, adapter protocols with fixture doubles, and `./test/run.sh` building and testing the app in CI. | F-01: 5/5 slices; open: none; acceptance: pending; Greg launches a fresh clone's build, closes the window and quits the app, and the service keeps running; after logging in again it is running before the app opens. |
| Identity: mark and app icon | F-02; Croisquessein's own mark and macOS app icon, light and dark masters in `docs/brand/`. Bright and saturated, never Signalbox's yellow and near-black. | F-02: 0/2 slices; open: S-02, S-07; acceptance: pending; Greg approves the mark and the icon in the Dock and the menu bar, in light and dark. |
| Design system | F-03; Named colours with light and dark values (a vivid hue per account and per tier), a type scale, surfaces, and a motion vocabulary: a session breathes, a hand-off travels, a landing lands. A capture tool renders any view headless in either appearance. | F-03: 0/3 slices; open: S-03, S-04, S-05; acceptance: pending; Greg's own look at the palette, type and motion specimens in both appearances. |
| A beautiful README | F-04; A designed README in the spirit of Signalbox's: the mark in light and dark, a strong line, badges, a picture of the board, and a short path to contributing. | F-04: 0/2 slices; open: S-06, S-58; acceptance: pending; Greg approves the README as rendered on GitHub in light and dark. |
| Config rendering and canaries | F-05; Render a user-named config source to Claude Code and Codex, a debounced watcher, generated rules files with a canary line, the canary check, and the Config view. | F-05: 3/5 slices; open: S-14, S-15; acceptance: pending; Both tools pass the canary after a real config change, and a deliberately broken target is caught and shown. |
| CLI adapters | F-06; Claude Code and Codex adapters: headless launch, parsed event stream, exit classification, limit patterns and clean stop. | F-06: 2/3 slices; open: S-18; acceptance: pending; A real item runs headless on each account, and its events and exit are classified correctly. |
| Worktrees, snapshots and hand-off | F-07; A worktree per item, hidden snapshot refs every few minutes and on exit, capture on exit, the hand-off bundle and the resume policy. | F-07: 1/5 slices; open: S-20, S-21, S-22, S-50; acceptance: pending; A session stopped mid-item resumes on the other account from its snapshot with nothing lost. |
| Runaway detection and environment | F-08; Lease-aware no-progress, repetition, burn-rate, process-count and ceiling rules; the clean stop that releases leases; per-adapter environment allowlists. | F-08: 0/4 slices; open: S-18, S-23, S-24, S-25; acceptance: pending; A deliberately looping session is stopped and parked, and no lease or simulator is left held. |
| Usage ledger and session rules | F-09; Usage from each adapter with its source, reserve, weekly pacing, cooldowns, capacity profiles and reset-aware scheduling. | F-09: 1/6 slices; open: S-24, S-27, S-28, S-29, S-30; acceptance: pending; A real limit error puts the account into cooldown and the board shows the correct reset. |
| Board, accounts and sessions | F-10; The board, account cards, live sessions and decision log views, and the menu bar item's compact state. | F-10: 0/8 slices; open: S-32, S-33, S-35, S-36, S-38, S-39, S-47, S-57; acceptance: pending; Greg's own look at the running window during a real session, in light and dark. |
| Manual dispatch | F-11; Drag an item onto an account, or Dispatch to let Croisquessein choose; tier overrides logged. | F-11: 0/2 slices; open: S-34, S-37; acceptance: pending; Greg dispatches a real item by hand to each account from the board. |
| The unattended work loop | F-12; Work-source adapter, the ranked order, up-front gate and milestones, attended and unattended modes, outcomes, landing confirmation on the remote, and stop conditions. | F-12: 2/8 slices; open: S-41, S-42, S-43, S-44, S-45, S-46; acceptance: pending; An overnight run on one repository across both accounts finishes with every decision logged, every landing confirmed and nothing lost. |
| Tiers, sizing and escalation | F-13; Tier and size fields read from slices, eligibility by tier, sizing against capacity, escalation after two failures. | F-13: 0/2 slices; open: S-48, S-49; acceptance: pending; A tier-1 item goes to the cheaper eligible account and a failing item escalates with its reason logged. |
| Inbox, notifications and morning summary | F-14; One inbox for owed decisions, gate digests, built items, runaway stops and failed canaries; Mac notifications with quiet hours; the morning summary. | F-14: 0/4 slices; open: S-51, S-52, S-53, S-54; acceptance: pending; Greg answers a real owed decision from the inbox and receives the morning summary after a real run. |
| Metrics and config versioning | F-15; Per-account metrics over 7 and 30 days, split by config commit, and the Metrics view. | F-15: 0/2 slices; open: S-55, S-56; acceptance: pending; Greg reads a week of real figures per account and compares two config commits. |
| Continuous improvement | F-19; Measured friction per session, improvement notes in each worker's receipt, recurring friction raised as candidates in the inbox and digests, accepted candidates filed through the user's command and given a turn each milestone, each accepted improvement checked against its baseline, and a push refused by branch protection flagged against the repository's instructions. | F-19: 0/8 slices; open: S-60, S-61, S-62, S-63, S-64, S-65, S-66, S-72; acceptance: pending; Greg accepts a real candidate raised by a real run, and later reads whether the improvement moved its figure. |
| Pull request landings | F-20; A pull request followed on the forge until merged, confirmed by its merge commit on `origin/master`; a cancelled check or a branch behind updated through the forge; failures made repair items. | F-20: 0/2 slices; open: S-67, S-68; acceptance: pending; A real item lands by squash-merged pull request and closes only when merged, and a pull request whose check was cancelled is updated and lands without a hand. |
| Remote CI capacity | F-21; The account's running and queued CI jobs read per runner kind, new work held while the queue is saturated, each pull request's runner wait recorded, and remote CI shown beside the accounts. | F-21: 0/3 slices; open: S-69, S-70, S-71; acceptance: pending; During a real queue of other repositories' runs, a run holds new items with the reason shown and resumes when the queue drains. |
| Held results | F-22; Tracker-only results held instead of landed one by one, combined onto one branch at a milestone, and landed by one tier-1 item. | F-22: 0/2 slices; open: S-73, S-74; acceptance: pending; Three real blocker notes from one run land as one pull request. |
| Replay | F-23; Every decision records its inputs, and a past run replays against changed settings, listing each decision that would differ. | F-23: 0/2 slices; open: S-75, S-76; acceptance: pending; Greg replays a real night against a changed reserve and reads which decisions would have moved. |

## v1.1.0 — More providers

Phase 5. Work from these accounts stops at `built` ([D-03](DECISIONS.md)).

| Feature | Notes | Progress |
| --- | --- | --- |
| Antigravity | F-16; Adapter and render target, with quota per model group. | F-16: not sliced; acceptance: pending; A tier-1 item built on Antigravity, then checked and landed through a Claude or Codex worker. |
| Kiro | F-17; Adapter and render target, with monthly credits and copied steering. | F-17: not sliced; acceptance: pending; A tier-1 item built on Kiro, then checked and landed through a Claude or Codex worker. |
| Cursor | F-18; Adapter and render target, with estimated usage and a strict child-process limit. | F-18: not sliced; acceptance: pending; A tier-1 item built on Cursor, then checked and landed through a Claude or Codex worker. |

## Deliberately not doing

No release, notarisation, App Store submission or upload in v1.0.0. No direct model API
calls, no token extraction, no several accounts on one provider, no local models, no
cross-provider review.
