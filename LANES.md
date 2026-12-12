# Croisquessein — Construction lanes

The ninety-seven v1.0.0 slices in [SLICES.md](SLICES.md), S-01 to S-97, and the open issues in [ISSUES.md](ISSUES.md),
arranged into fourteen lanes. Every one of the twenty-one v1.0.0 features has its complete slice set in
[ROADMAP-LINKS.md](ROADMAP-LINKS.md); features close as soon as their slices land ([D-34](DECISIONS.md)). Lanes assign ownership; they add
no scope and never let an item skip its `Depends on`. The eight v1.2.0 slices are assigned below
under [Native remote control](#native-remote-control).

## Concurrency

```yaml
lanes: [FOUNDATION, DESIGN, INTERFACE, ACCOUNTS, CONFIG, AGENTS, SAFETY, LEDGER, DISPATCH, LOOP, REPORTING, METRICS, IMPROVE, FORGE, REMOTE-HOST, REMOTE-MAC, REMOTE-IPAD, REMOTE-BOARD, REMOTE-SESSIONS, REMOTE-ACCOUNTS]
runners_per_lane: 1
max_workers: none          # no cap beyond one runner per lane
side_by_side: all          # any set of lanes may run at once
hub_contact: allowed       # lanes in flight may both add to a hub file; whichever is ready lands first
within_lane_order: P1 and P2 issues by ID, then critical-path overrides below (LOOP takes S-48 right after S-42, then S-82; DISPATCH takes S-80 as soon as it is ready), then the lowest-numbered slice whose dependencies have landed, then P3 issues by ID
never_together: two items that drive the real pointer or a real CLI (none in v1.0.0)
```

Any two lanes may run side by side because their pending items meet only in [hub files](#hub-files) or in the
[cross-lane files](#cross-lane-files) below, where the later slice depends on the earlier one and so can never be in
flight beside it. A lane with nothing eligible waits; it never borrows an item from another lane without that lane's
owner agreeing in the item's issue. A lane is split only where the briefs' **Owns** stay disjoint in that way and the
dependency graph lets the parts run at once.

## Ready now

A slice is ready when everything in its `Depends on` has landed. An open issue is ready unless its row says otherwise.
This section, the notes under it and the lane rows below record what has landed. A slice or issue pull request leaves
them alone, since every one would edit the same lines; a separate docs pull request brings them up to date after
landings. Readiness always comes from SLICES.md and ISSUES.md, so a stale line here never holds anything back.

| Item | Lane | State | Needs |
|---|---|---|---|
| S-77 — The window shows the agent's live queue | FOUNDATION | ready; first on [the way to a usable app](#the-way-to-a-usable-app) | Swift concurrency; XPC; a little SwiftUI |
| S-82 — The run loop watches every session it starts | LOOP | ready; after S-48, before S-43 | Swift; careful state handling; testing with a manual clock |
| S-57 — Account rules are set from the card | ACCOUNTS | ready | SwiftUI; each slice ends in its capture pairs |
| S-75 — Every decision records the inputs it was made from | DISPATCH | ready | Swift; careful state handling |
| S-48 — Tiers decide eligibility and failures escalate | LOOP | ready | Swift; careful state handling; testing with a manual clock |
| S-43 — An unattended run stops for the right reason | LOOP | ready | Swift; careful state handling; testing with a manual clock |
| S-44 — The up-front gate and milestone digests | LOOP | ready | Swift; careful state handling; testing with a manual clock |
| S-46 — Two workers side by side only when they cannot collide | LOOP | ready | Swift; careful state handling; testing with a manual clock |
| B-02 — An unattended run's outcomes, hand-offs and stops are not in the decision log | LOOP | waits on S-75 | Swift; careful state handling |
| S-73 — A result that only records tracker state is held | IMPROVE | ready | Swift; careful state handling |

**Next to open.** S-27 landed on 2026-12-10, opening S-28 (LEDGER) and S-33 (ACCOUNTS); S-29 also waits on S-21. S-28
landed on 2026-12-10, opening S-30 (LEDGER); S-57 also waits on S-24 and S-33. S-30 landed on 2026-12-10; it opens
nothing yet, since S-37 also waits on S-34, S-39 on S-33 and S-50 on S-22. S-33 landed on 2026-12-11, opening S-34
(DISPATCH), S-39 (INTERFACE) and S-71 (ACCOUNTS); S-38 also waits on S-22 and S-35, and S-57 on S-24. S-14 and
S-20 landed on 2026-12-10, opening S-15 (INTERFACE) and S-21 (AGENTS). S-15 landed on 2026-12-11; it opens nothing
yet, since S-56 also waits on S-55. S-18 landed on 2026-12-10; it opens nothing alone: S-22 and S-23 also wait on
S-21, and S-35 on S-34. S-25 landed on 2026-12-10 and opens nothing. S-69 landed on 2026-12-10; S-70 also waits on
S-37 and S-67. S-06 landed on 2026-12-10; S-58 (DESIGN) waits on S-47. S-21 landed on 2026-12-11, opening S-22
(AGENTS), S-23 (SAFETY), S-29 (LEDGER) and S-41 (LOOP); S-61 also waits on S-34 and S-60. S-71 landed on
2026-12-11 and opens nothing. S-22 landed on 2026-12-11, opening S-50 (LOOP); S-38 also waits on S-35, and S-42
on S-37 and S-41. S-29 landed on 2026-12-11; it opens nothing yet, since S-49 also waits on S-48 and S-54 on
S-53. S-39 landed on 2026-12-11; it opens nothing yet, since S-45 also waits on S-44. S-34 landed on 2026-12-11,
opening S-35 and S-36 (INTERFACE) and S-37 (DISPATCH); S-61 also waits on S-60, and S-73 on S-41.
S-41 landed on 2026-12-11, opening S-47 (INTERFACE) and S-73 (IMPROVE); S-42 still waits on S-37, and S-51 on
S-23, S-44 and S-50. S-37 landed on 2026-12-11, opening S-42 (LOOP) and S-75 (DISPATCH); S-48 also waits on S-42,
and S-70 on S-67. S-50 landed on 2026-12-11; it opens nothing yet, since S-51 also waits on S-23 and S-44.
S-35 landed on 2026-12-11, opening S-38 (ACCOUNTS).
S-23 landed on 2026-12-11, opening S-24 (SAFETY); S-51 also waits on S-44, S-55 on S-48, and S-60 on S-48 and
S-55.
S-42 landed on 2026-12-11, opening S-43, S-44, S-46 and S-48 (LOOP); S-76 also waits on S-48 and S-75, and B-02
on S-75.
S-36 landed on 2026-12-11; it opens nothing yet, since S-53 also waits on S-51.
S-47 landed on 2026-12-11, opening S-58 (DESIGN).
S-38 landed on 2026-12-11 and opens nothing.
S-24 landed on 2026-12-11, opening S-57 (ACCOUNTS).
S-58 landed on 2026-12-11 and opens nothing.
S-77 to S-93 were added on 2026-12-11. S-77 and S-82 are ready at once; S-77 opens S-78 and S-79 (FOUNDATION), S-80
(DISPATCH) and S-81 (SAFETY), and S-83 (FOUNDATION) waits on all five and S-82.
S-94 to S-97 were added on 2026-12-11 for Greg's merge-queue ruling ([D-55](DECISIONS.md)). None is ready: S-94 (LOOP)
waits on lockkeeper S-12, whose fixtures it copies, and opens S-95 and S-97 (LOOP; [D-56](DECISIONS.md) ruled
A) and S-96 (INTERFACE); S-92 now also waits on S-94. The queue tool reads `lockkeeper S-12` as this
repository's landed S-12, so it will list S-94 as ready before it is: check Lockkeeper's SLICES.md first.

### The way to a usable app

The built app cannot start an item until S-83 lands. Its shortest path, taken ahead of other work in each lane:

1. S-77 (FOUNDATION), and beside it S-82 (LOOP, as soon as S-48 is out of `RunLoop.swift`).
2. S-78 then S-79 (FOUNDATION); beside them S-80 (DISPATCH) and S-81 (SAFETY).
3. S-83 (FOUNDATION): an item dropped or dispatched in the running app starts a real session.
4. S-84 (FOUNDATION): that session shows in the window and can be stopped. Then S-85 and S-86 (AGENTS).

Unattended runs in the agent follow at S-87, once LOOP's S-43 and S-44 and INTERFACE's S-45 have landed.

**Rulings.** None owed: [D-56](DECISIONS.md) and [D-57](DECISIONS.md) were ruled A on 2026-12-11.

## Assignment

| Lane | Pending | Landed | Responsibility | Skills a contributor needs |
|---|---|---|---|---|
| FOUNDATION | S-77, S-78, S-79, S-83, S-84, S-87, S-88, S-93 | S-01, S-08, S-09, S-10, S-59 | The package and project, `./test/run.sh`, the store, the process and clock seams, the app's lifecycle; holder of the hub files; the run service that holds the engine, and what the window and menu read from it | Swift, Xcode project settings |
| DESIGN | — | S-02, S-06, S-07, S-58 | The README and its real board picture | Visual design; Markdown and HTML; S-58 runs one command. **No deep Swift needed** |
| INTERFACE | S-45, S-51, S-56, S-66, S-96 | S-03, S-04, S-05, S-15, S-32, S-35, S-36, S-39, S-47 | The capture tool, palette, type and motion, and the Config, Board, Sessions, Decision log, menu bar, run control, Inbox and Metrics views; each queued item's journey on its card (S-96) | SwiftUI and an eye for detail; each slice ends in its capture pairs |
| ACCOUNTS | S-57, S-89 | S-33, S-38, S-71 | The Accounts view: one card per account, the hand-off between cards, rules set from the card, the remote CI card | SwiftUI; each slice ends in its capture pairs |
| CONFIG | — | S-14 | Config rendering, canaries and the source watcher | Swift, file events and `git` |
| AGENTS | S-85, S-86 | S-11, S-12, S-13, S-16, S-17, S-19, S-20, S-21, S-22 | The two CLI adapters, worktrees, snapshots, capture on exit, hand-off; clearing worktrees, and settling what a crashed agent left | Swift concurrency, processes, `git` |
| SAFETY | S-81 | S-18, S-23, S-24, S-25 | Clean stop, runaway rules, the environment allowlist; the Settings section for the runaway rules | Swift, processes and signals |
| LEDGER | — | S-27, S-28, S-29, S-30 | The usage ledger: cooldown, reserve and pacing, capacity profiles, resets | Swift; testing with a manual clock |
| DISPATCH | S-80, S-49, S-75, S-76 | S-34, S-37 | The work source, starting an item on an account, choosing the account, sizing, decision inputs, replay; each repository's checkout | Swift; careful state handling |
| LOOP | B-02, S-48, S-82, S-43, S-44, S-46, S-94, S-95, S-97 | S-26, S-31, S-40, S-41, S-50, S-42 | Outcomes, the unattended run, tiers (S-48 right after S-42 on the critical path), stop conditions, gate and digests, two workers, resume policy; one worker type for the run loop and hand dispatch (S-82); following a queued item through Lockkeeper's status file, its Settings, and sending a rejection back to a worker (S-94, S-95, S-97) | Swift; careful state handling; testing with a manual clock |
| REPORTING | S-52, S-53, S-54, S-90 | — | Answering from the inbox, notifications, the morning summary | Swift; `UserNotifications` |
| METRICS | S-55, S-91 | — | Per-account metrics over 7 and 30 days, split by config commit; the live figures and improvement verdicts | Swift; SQLite queries |
| IMPROVE | S-60, S-61, S-62, S-63, S-64, S-65, S-67, S-72, S-73, S-74 | — | Continuous improvement, following a pull request to its merge, held results | Swift; careful state handling |
| FORGE | S-68, S-70, S-92 | S-69 | Remote CI, and bringing a stalled pull request up to date; following landings between runs | Swift; a JSON command contract |

Landed slices keep the lane their row recorded. Each item is built in its own branch.

### Issues

An issue takes the lane that holds the paths it fixes, under [Exclusive paths](#exclusive-paths), and its evidence
cell in ISSUES.md starts `Lane <NAME>.`

| Issue | Lane | Paths it fixes |
|---|---|---|
| B-02 | LOOP | `Sources/CroisquesseinKit/Loop/RunLoop.swift`; `Dispatch/DecisionLog.swift` (DISPATCH's, taken once S-75 has landed) |

### For design contributors

The DESIGN lane is open to people who do not write Swift. S-06 was Markdown and HTML with a designed banner image.
S-58 ran the capture command once the board's landing existed and swapped the README's picture. INTERFACE and ACCOUNTS
slices also welcome designers who pair with a Swift contributor: the captures, the palette roles and the capture pairs
are the heart of each one.

## Exclusive paths

All paths are proposed until the slice that creates them lands. A slice's **Owns** in SLICES.md is the authority for
what it touches; this table says which lane holds each area between slices.

| Owner | Paths |
|---|---|
| FOUNDATION | `Package.swift`; `App/Croisquessein.xcodeproj/**`; `App/Croisquessein/CroisquesseinApp.swift`; `App/CroisquesseinAgent/**`; `test/run.sh`; `.github/workflows/**`; `Sources/CroisquesseinKit/AppIdentity.swift`, `Store/**`, `Accounts/**`, `Process/ProcessRunner.swift`, `Time/**`, `Service/**` (except AGENTS' `Recovery.swift`, REPORTING's `NotificationHost.swift`, METRICS' `ImprovementHost.swift` and FORGE's `LandingWatch.swift`), `Adapters/CLILocator.swift`; `Sources/CroisquesseinTestSupport/ManualClock.swift`, `FakeProcessRunner.swift`, `InProcessServiceConnection.swift`, `FakeLoginRegistrar.swift`; `Sources/croisquessein-dev/main.swift`, `ServiceCommand.swift`; `Sources/CroisquesseinUI/Service/**` (except ACCOUNTS' `ServiceAccountActions.swift` and METRICS' `ServiceMetricsActions.swift`), `Settings/UsageSettingsSection.swift`, `Resources/UsageSettings.xcstrings`; `Sources/CroisquesseinUI/EmptyWindow.swift`, `MenuBar/**`, `Settings/SettingsView.swift`, `Settings/CLISettingsSection.swift`, `Settings/ServiceSettingsSection.swift`, `Resources/App.xcstrings`; `Tests/Fixtures/bin/claude`, `codex`, `README.md`; `docs/DEVELOPMENT.md`, `docs/ADAPTERS.md` |
| DESIGN | `docs/brand/**`; `docs/images/**`; `README.md`; `test/check_brand.py`; `App/Croisquessein/Assets.xcassets/**` |
| INTERFACE | `Sources/CroisquesseinUI/Capture/**`, `Design/**`, `MainWindow.swift`, `Navigation.swift`, `Config/**`, `Board/**` (except DISPATCH's `BoardDragDrop.swift` and `BoardActions.swift`), `Sessions/**`, `DecisionLog/**`, `RunControl/**`, `Inbox/**`, `Metrics/**`; their `Resources/<Area>.xcstrings`; `Sources/croisquessein-dev/CaptureCommand.swift`; `Sources/CroisquesseinKit/Snapshot/CroisquesseinSnapshot.swift`, `SessionsState.swift`, `InboxState.swift`, `JourneyState.swift`; `Sources/CroisquesseinKit/Inbox/**` (except REPORTING's `InboxActions.swift`); `Sources/CroisquesseinKit/Loop/RunScheduler.swift`; `Tests/Fixtures/state/**` and `Tests/CroisquesseinUITests/**` (except ACCOUNTS' files); `docs/DESIGN.md` |
| ACCOUNTS | `Sources/CroisquesseinUI/Accounts/**` (except DISPATCH's `AccountDropTarget.swift`), `Resources/Accounts.xcstrings`; `Tests/Fixtures/state/accounts-*.json`, `handoff-*.json`; `Tests/CroisquesseinUITests/AccountsViewModelTests.swift`, `AccountActionsTests.swift`, `HandoffTravelTests.swift`; `Sources/CroisquesseinUI/Service/ServiceAccountActions.swift` |
| CONFIG | `Sources/CroisquesseinKit/Config/**`, `Snapshot/ConfigState.swift`; `Sources/croisquessein-dev/RenderCommand.swift`; `Sources/CroisquesseinTestSupport/FakeFileEvents.swift`, `TempRepo.swift`; `Sources/CroisquesseinUI/Settings/ConfigSettingsSection.swift`; `Tests/Fixtures/source*/**` |
| AGENTS | `Sources/CroisquesseinKit/Adapters/**` (except FOUNDATION's `CLILocator.swift`, LEDGER's usage sources, REPORTING's `DecisionToolAdapter.swift` and SAFETY's adapters), `Sessions/**`, `Scenario/**`, `Git/**`, `Worktrees/**`, `Handoff/**` (except LOOP's `ResumePolicy.swift`), `Runs/**`; `Sources/croisquessein-dev/RunCommand.swift`; `Sources/CroisquesseinUI/Settings/WorktreeSettingsSection.swift`, `RunSettingsSection.swift`; `Tests/Fixtures/streams/**`, `scenarios/**`; `Sources/CroisquesseinKit/Service/Recovery.swift` |
| SAFETY | `Sources/CroisquesseinKit/Safety/**`, `Adapters/CleanStop.swift`, `VerificationAdapter.swift`, `EnvironmentPolicy.swift`, `LeaseStatusAdapter.swift`, `Process/ProcessTree.swift`; `Sources/CroisquesseinUI/Settings/EnvironmentSettingsSection.swift` and S-18's verification-stop section; `Tests/Fixtures/leases/**`, `bin/verify-stop`, `bin/lease-status`; `Sources/CroisquesseinUI/Settings/RunawaySettingsSection.swift`, `Resources/RunawaySettings.xcstrings` |
| LEDGER | `Sources/CroisquesseinKit/Ledger/**`, `Snapshot/LedgerState.swift`, `Adapters/ClaudeUsageSource.swift`, `CodexUsageSource.swift`; `Sources/CroisquesseinUI/Settings/AccountRulesSettingsSection.swift`; `Tests/Fixtures/usage/**` |
| DISPATCH | `Sources/CroisquesseinKit/Dispatch/**` (except FORGE's `RemoteCIHold.swift`), `WorkSource/**`, `Snapshot/QueueState.swift`; `Sources/CroisquesseinUI/Board/BoardDragDrop.swift`, `Board/BoardActions.swift`, `Accounts/AccountDropTarget.swift`; `Sources/CroisquesseinUI/Settings/AccountOrderSection.swift`, `WorkSourceSettingsSection.swift`, `PromptSettingsSection.swift`; `Sources/croisquessein-dev/ReplayCommand.swift`; `Tests/Fixtures/queues/**`, `replay/**`, `bin/queue`, `bin/decisions`; `Sources/CroisquesseinUI/Settings/CheckoutSettingsSection.swift`, `Resources/CheckoutSettings.xcstrings` |
| LOOP | `Sources/CroisquesseinKit/Loop/**` (except IMPROVE's `HeldResults.swift` and `HeldBatch.swift`, and INTERFACE's `RunScheduler.swift`), `Handoff/ResumePolicy.swift`; `Sources/CroisquesseinUI/Gate/**`, `Resources/Gate.xcstrings`; `Tests/Fixtures/receipts/**`; `Tests/Fixtures/lockkeeper/**` |
| REPORTING | `Sources/CroisquesseinKit/Notify/**`, `Inbox/InboxActions.swift`, `Adapters/DecisionToolAdapter.swift`; `Sources/CroisquesseinUI/Notify/**`, `Resources/Notify.xcstrings`, `Settings/DecisionToolSettingsSection.swift`, `NotificationSettingsSection.swift`; `Sources/CroisquesseinTestSupport/FakeNotifier.swift`; `Tests/Fixtures/bin/decision-resolve`; `Sources/CroisquesseinKit/Service/NotificationHost.swift` |
| METRICS | `Sources/CroisquesseinKit/Metrics/**`, `Snapshot/MetricsState.swift`; `Tests/Fixtures/metrics/**`; `Sources/CroisquesseinKit/Service/ImprovementHost.swift`; `Sources/CroisquesseinUI/Service/ServiceMetricsActions.swift` |
| IMPROVE | `Sources/CroisquesseinKit/Improve/**`, `Snapshot/ImprovementState.swift`, `Forge/PullRequestAdapter.swift`, `Forge/PullRequestFollower.swift`, `Loop/HeldResults.swift`, `Loop/HeldBatch.swift`; `Sources/CroisquesseinUI/Settings/ImprovementSettingsSection.swift`, `PullRequestSettingsSection.swift`, `HeldSettingsSection.swift`, `Resources/ImprovementSettings.xcstrings`, `PullRequestSettings.xcstrings`, `HeldSettings.xcstrings`; `Tests/Fixtures/improve/**`, `forge/merged.json`, `closed.json`, `check-failed.json`, `no-auto-merge.json`, `bin/file-improvement`, `bin/pr-status` |
| FORGE | `Sources/CroisquesseinKit/Forge/**` (except IMPROVE's two pull request files), `Snapshot/RemoteCIState.swift`, `Dispatch/RemoteCIHold.swift`; `Sources/CroisquesseinUI/Settings/RemoteCISettingsSection.swift`, `Resources/RemoteCISettings.xcstrings`; `Tests/Fixtures/forge/**` (except IMPROVE's four), `bin/pr-update`, `bin/ci-queue`; `Sources/CroisquesseinKit/Service/LandingWatch.swift` |

Any path not listed defaults to FOUNDATION, including planning documents. A slice that must change a file another lane
holds (its **Owns** says so) takes it only when no slice of the holding lane that touches the same file is in flight,
and says so in its pull request.

### Cross-lane files

Pending slices in different lanes touch these files, and in every case the later slice depends, directly or through
other slices, on each earlier one, so the two are never in flight together. Take them in the order shown.

| File | In order |
|---|---|
| `Sessions/ExitCapture.swift` | S-21 (AGENTS), then S-23 (SAFETY) |
| `Settings/RunSettingsSection.swift` | S-21 (AGENTS), then S-41, S-46, S-50, S-95 (LOOP) |
| `Runs/RunFolder.swift` | S-21 (AGENTS), then S-42 (LOOP) |
| `Snapshot/LedgerState.swift` | S-27, S-30 (LEDGER), then S-37 (DISPATCH) |
| `Dispatch/BriefWriter.swift`, `BriefWriterTests.swift` | S-34 (DISPATCH), then S-61, S-73 (IMPROVE), and S-97 (LOOP), which does not depend on S-61: it takes the file only while no DISPATCH or IMPROVE slice touching it is in flight |
| `Dispatch/Dispatcher.swift` | S-34, S-37 (DISPATCH), then S-70 (FORGE) |
| `Dispatch/AccountChooser.swift` | S-37 (DISPATCH), then S-48 (LOOP), then S-49 (DISPATCH) |
| `Sources/CroisquesseinUI/Sessions/SessionRow.swift`, `Snapshot/SessionsState.swift` | S-35 (INTERFACE), then S-38 (ACCOUNTS) |
| `Loop/Outcome.swift` | S-41 (LOOP), then S-67, S-73 (IMPROVE); S-94, S-95 (LOOP), which S-67 does not depend on: S-67 takes the file only while neither is in flight |
| `Scenario/OutcomeScenario.swift`, `ScenarioRunner.swift` | S-41 (LOOP), then S-94 (LOOP), taken while no AGENTS slice touching them is in flight |
| `Loop/Milestones.swift` | S-44 (LOOP), then S-62, S-64, S-74 (IMPROVE) |
| `Inbox/InboxItem.swift`, `InboxView.swift`, `InboxViewModel.swift`, `Inbox.xcstrings`, `InboxViewModelTests.swift` | S-51 (INTERFACE), then S-52 (REPORTING: `InboxView.swift`), then S-63, S-67 (IMPROVE) |
| `Inbox/InboxActions.swift` | S-52 (REPORTING), then S-63 (IMPROVE) |
| `Forge/PullRequestFollower.swift`, `PullRequestSettingsSection.swift`, `PullRequestSettings.xcstrings`, `PullRequestTests.swift` | S-67 (IMPROVE), then S-68 and S-70 (FORGE; S-70 the follower only) |
| `Loop/ItemWorker.swift` | S-82 (LOOP), then S-84 (FOUNDATION), then S-85, S-86 (AGENTS) |
| `RunControl/RunControlModel.swift`, `RunControlTests.swift` | S-45 (INTERFACE), then S-87 (FOUNDATION) |
| `Sources/CroisquesseinUI/Service/ServiceInboxActions.swift` | S-88 (FOUNDATION), then S-91 (METRICS) |

## Hub files

These take small additions from many slices: a line registering a view, a migration, a settings section, a snapshot
property, a subcommand or an adapter's section. Rules:

- An addition is the smallest change that registers the new thing; anything larger is a change to the hub's owner's
  code and needs that lane's agreement.
- Two slices in flight may both add to one hub file. **Whichever is ready lands first**, whatever its ID; neither waits
  for the other. The other merges the current `master` and keeps both additions. Never resolve a hub conflict by
  dropping the other line.
- **Migrations are numbered when the slice lands, not when it starts.** A slice names its migration `M00x…` while in
  flight and takes the next free number in `Schema.swift` as it rebases onto the current `master`, so two slices never
  both claim the same version.

| Hub file | Created by | Then added to by, in this order |
|---|---|---|
| `test/run.sh` | S-01 (the build) | S-02 (brand check), S-07 (bundle check after the build) |
| `test/check_brand.py` | S-02 | S-06, S-07, S-58 |
| `App/Croisquessein/CroisquesseinApp.swift` | S-01 | S-03, S-07, S-08, then S-10, then S-39, then S-77, S-90 |
| `App/Croisquessein.xcodeproj/**` | S-01 | S-07 only (asset membership). Every other slice adds files to the package, never the project |
| `App/Croisquessein/Assets.xcassets/**` | S-07 | S-39 (the glyph's state variants) |
| `Sources/croisquessein-dev/main.swift` | S-01 | S-03, S-11, S-16, S-76, S-77 |
| `Sources/CroisquesseinKit/Snapshot/CroisquesseinSnapshot.swift` | S-03 | S-08, S-13, S-26, S-31, S-35, S-51, S-55, S-65, S-69, S-96 |
| `Sources/CroisquesseinKit/Store/Schema.swift` | S-08 | S-13, S-19, S-21, S-22, S-23, S-26, S-29, S-34, S-37, S-41, S-42, S-49, S-51, S-60, S-61, S-62, S-63, S-65, S-67, S-70, S-73, S-75, S-86 |
| `Sources/CroisquesseinUI/Capture/ViewCatalog.swift` | S-03 | S-04, S-05, S-15, S-32, S-33, S-35, S-36, S-39, S-44, S-45, S-51, S-56 |
| `Sources/CroisquesseinUI/Settings/SettingsView.swift` | S-09 | S-11, S-18, S-19, S-21, S-25, S-28, S-31, S-34, S-37, S-52, S-53, S-59, S-60, S-67, S-69, S-73, S-78, S-80, S-81 |
| `Sources/CroisquesseinUI/MenuBar/MenuBarContent.swift` | S-08 | S-09, S-10, S-13, S-37, S-39, S-45, S-51, S-78 |
| `Sources/CroisquesseinKit/Adapters/ClaudeAdapter.swift`, `CodexAdapter.swift` | S-16, S-17 | S-13, then S-18, S-22, S-25 (SAFETY and AGENTS), then S-26 (LOOP: the `readUsage()` hook only) |
| `docs/ADAPTERS.md` | S-09 | One section each from S-11, S-16, S-17, S-18, S-23, S-25, S-26, S-31, S-41, S-49, S-52, S-61, S-63, S-67, S-68, S-69, S-80, S-81, S-94, S-95, S-97 |
| `Tests/Fixtures/bin/README.md` | S-09 | S-24 (`#spawn`), and any slice adding a fake-CLI directive |
| `Sources/CroisquesseinKit/Service/ServiceProtocol.swift`, `RunService.swift` | S-10 | One request and its handler from each slice that adds a setting or an action: S-73, S-77, S-78, S-79, S-80, S-81, S-83, S-84, S-87, S-88, S-89, S-90, S-91, S-95 |
| `Sources/CroisquesseinUI/MenuBar/MenuBarModel.swift` | S-08 | S-73, S-77, S-78, S-80, S-81, S-84, S-87, S-95 |
| `Sources/CroisquesseinKit/Service/LiveState.swift` | S-77 | S-78, S-83, S-84, S-87, S-88, S-91, S-92 |
| `Sources/CroisquesseinKit/Service/Engine.swift` | S-83 | S-84, S-85, S-86, S-87, S-92 |
| `Sources/CroisquesseinUI/MainWindow.swift` | S-03 | S-45 (the toolbar), S-77 (the live snapshot), then one environment action each from S-79, S-83, S-84, S-88, S-89, S-91 |

Files shared inside one lane (for example `RunLoop.swift` across S-42, S-43, S-44, S-46, S-48 and S-50 in LOOP, or
`AccountsView.swift` across S-33, S-38 and S-71 in ACCOUNTS) are serial by the lane's one-runner rule.

## Side by side

The expected shape of the rest of the build if each item takes one session, not a promise. Lanes in one step run
side by side; each lane takes its items in its own order as their dependencies land.

1. S-06 (DESIGN), S-14 then H-01 (CONFIG), S-18 then S-25 (SAFETY), S-27 (LEDGER).
2. S-15 (INTERFACE), S-21 (AGENTS), S-28 (LEDGER), S-33 (ACCOUNTS).
3. S-22 (AGENTS), S-23 then S-24 (SAFETY), S-29 then S-30 (LEDGER), S-34 (DISPATCH), S-41 (LOOP), S-71 (ACCOUNTS).
4. S-35 then S-36 (INTERFACE), S-37 (DISPATCH), S-38 (ACCOUNTS), S-50 (LOOP), S-73 (IMPROVE).
5. S-39 (INTERFACE), S-42 (LOOP), S-57 (ACCOUNTS), S-75 (DISPATCH).
6. LOOP takes S-48 right after S-42 (unblocking METRICS and IMPROVE), then S-43, S-44 and S-46 in turn; beside it
   METRICS takes S-55, INTERFACE takes S-47 then S-45, DESIGN takes S-58, and IMPROVE takes S-74.
7. S-49 then S-76 (DISPATCH), S-51 (INTERFACE), then S-52 to S-54 in turn (REPORTING) and S-67 (IMPROVE).
8. S-68 then S-70 (FORGE); S-56 (INTERFACE) once S-55 lands.
9. Connecting the app runs beside steps 5 to 8, in the order [above](#the-way-to-a-usable-app): S-77 to S-84, then S-85
   and S-86 (AGENTS), S-87 and S-88 (FOUNDATION), S-89 (ACCOUNTS), S-90 (REPORTING) and S-92 (FORGE).
10. IMPROVE takes S-60 to S-65 and S-72 in ID order as each lands; S-66 closes INTERFACE once S-56 and S-65 land;
    then S-91 (METRICS), and S-93 (FOUNDATION) closes the version.
11. Once lockkeeper S-12 lands, LOOP takes S-94, then S-95 ([D-56](DECISIONS.md) ruled A) and S-97; INTERFACE
    takes S-96 beside them; S-92 (FORGE) follows S-94.

Never run two items that drive the real pointer or a real CLI at once; no v1.0.0 slice needs to, because every
test and capture is headless and fixture-driven.

## Native remote control

The plan follows the current v1.0.0 work and the v1.1.0 provider milestone in
[ROADMAP.md](ROADMAP.md). The default project queue takes the earlier open milestone
first, including the unsliced provider work. The dependencies in [SLICES.md](SLICES.md)
also describe what each row needs if v1.2.0 is explicitly selected. S-98 is the first
buildable row in that case, since S-59 has landed.

| Lane | Pending | Responsibility | Skills a contributor needs |
|---|---|---|---|
| REMOTE-HOST | S-98, S-104, S-105 | Host listener, authentication, endpoint contract and scoped actions through the Studio engine | Swift concurrency, Network and Security frameworks, fixture service integration |
| REMOTE-MAC | S-99 | Existing Mac window and Board presentation of the remote queue, including fresh and stale states | SwiftUI, existing Mac captures and XPC regression checks |
| REMOTE-IPAD | S-100 | Native iPad target and scheme, shared Board presentation, iPad navigation and build check | Xcode targets, SwiftUI on iPad and app testing |
| REMOTE-BOARD | S-101 | Board's recent outcomes from existing Studio landing state | SwiftUI, fixture landing tests |
| REMOTE-SESSIONS | S-102 | Shared Sessions presentation and the typed remote session projection | SwiftUI, session fixtures and platform adapters |
| REMOTE-ACCOUNTS | S-103 | Shared Accounts presentation and the typed remote account projection | SwiftUI, usage fixtures and localization |

S-98 opens S-99, which opens S-100. After S-100, S-101, S-102 and S-103 can run
side by side as their live-state dependencies land. S-104 follows S-103. S-105
follows S-101, S-102 and S-104 so the final device walkthrough covers one coherent app pair.

- **Host, app entry and view boundary.** S-98 adds to the agent and Mac app entry points
  after S-59 and uses the existing run service. S-99 takes the Board and main-window
  path after S-77. S-100 takes `Package.swift`, the app project, Board sharing and
  the build script after S-99. These are the v1.2.0 exceptions to the v1.0.0 app
  project hub row and to its package layout.
- **Parallel view files.** S-101, S-102 and S-103 own separate wire types, host
  projections, views, resources and suites. Their small registrations in the shared
  remote protocol, Mac sidebar and iPad navigation are hub additions. If a change
  needs common behavior beyond registration, coordinate with the hub owner before
  starting it. S-101 waits for S-96 before touching the shared Board outcome path.
- **Actions.** S-104 continues S-103's Accounts files and starts the host action
  receipt boundary. S-105 continues S-102's Sessions files and extends that same
  boundary serially after S-104. Additions to the local service/engine use the
  existing hub rules. Before starting a row out of milestone order, compare its
  **Owns** with any in-flight earlier row.
- **Device evidence.** CI runs without personal credentials or a live private route.
  Use a dedicated fixture store and client identities for the remote walkthrough.
  Use the normal device lease for the physical iPad and keep one owner for the test
  Studio agent. Record MacBook and iPad observations separately from simulator and
  CI results. The Studio's local app window can stay closed.
