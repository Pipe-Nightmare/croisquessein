# Croisquessein — Construction lanes

**Start with [native remote control](#native-remote-control).** Preserve work in flight
on the two clients. SAFETY owns [B-07 — SSH agent defaults](docs/issues/B-07.md).
FOUNDATION can prepare the installed Studio proof alongside client development.
Keep the six [parked slices](SLICES.md#parked) out of this run.

## Concurrency

```yaml
lanes: [FOUNDATION, DESIGN, INTERFACE, ACCOUNTS, CONFIG, AGENTS, SAFETY, LEDGER, DISPATCH, LOOP, REPORTING, METRICS, IMPROVE, FORGE, REMOTE-HOST, REMOTE-MAC, REMOTE-IPAD, REMOTE-BOARD, REMOTE-SESSIONS, REMOTE-ACCOUNTS, WORKSPACE, CLIENTS, PROJECTS, SHELL, SETUP, FOLLOWUP, RECOVERY]
runners_per_lane: 1
max_workers: none          # no cap beyond one runner per lane
side_by_side: all          # disjoint changes may run together
hub_contact: allowed       # overlapping additions have one landing owner at a time
within_lane_order: eligible P1 then P2 issues by ID, then eligible slices of the selected version by ID, then P3 issues by ID
never_together: two items driving the real pointer or a real CLI, or two owners changing the same behaviour
```

1. Read [slice records](SLICES.md) for lane, dependencies and landing, and
   [issue records](ISSUES.md) for lane, priority and waits. Skip struck rows.
   Check the selected version and all prerequisites against current master.
   The first open cut is [native remote control](#native-remote-control).
   [Worker tiers](#worker-tiers-and-two-stage-dispatch) come next when selected.
   A free lane never advances the milestone. Providers in the
   [unversioned backlog](ROADMAP.md#unversioned-backlog) have no turn here.
2. Before each claim, check open issues, pull requests, branches and worktrees.
   Compare **Owns**, tests, fixtures, resources and any file moves against live changes,
   including work in another version. One worker per lane. Use one branch per item except
   for assignments explicitly allowed by the [landing rules](CLAUDE.md#landing).
   Confirm the claim as in [Contributing](CONTRIBUTING.md). Leave occupied items
   with their owner. Agree any transfer in the item's issue.
3. Run disjoint changes together. Arrows below mean the earlier change lands first.
   Take a shared file only after its previous owner lands and you refresh. The only
   exception is a small [hub addition](#hub-files). A newly discovered overlap
   waits for that file, while independent lanes continue.

## Assignment

The routes link to the [lane records](docs/lanes/) for responsibilities. Their
Pending and Landed columns are historical snapshots. Item records alone determine
what remains. Keep completed assignments in place.

[DESIGN](docs/lanes/DESIGN.md) welcomes contributors without Swift experience.
Designers can also pair with Swift contributors in INTERFACE or ACCOUNTS on
palette roles and light and dark captures.

### Issues

Start each issue's evidence with `Lane <NAME>.` using the [path owner](#exclusive-paths).
Close it in its own record. [B-04](docs/issues/B-04.md) and [B-05](docs/issues/B-05.md)
are closed LOOP fixture fixes.

For **B-06**, INTERFACE takes `BoardViewModel.swift`, `ItemCard.swift` and
`BoardViewModelTests.swift` as needed. Check confirmed and unconfirmed waits in both
appearances. Keep queue eligibility unchanged ([D-17](docs/decisions/D-17.md)).
Give the fix first use of shared Board files before S-99, the S-100 portable move
and S-101 outcomes. Carry its tests through the move. If a client already holds
the files, let that owner finish first and apply the fix at the current paths.
This handoff also covers S-112, S-117 and S-119 if working across cuts.

## Native remote control

[v1.2.0 records](docs/slices/v1.2.0/) · [Connection and actions](SPEC.md#native-remote-control)

| Handoff | Owner | Work |
|---|---|---|
| S-98 | [REMOTE-HOST](docs/lanes/REMOTE-HOST.md) | Connect and authenticate. Settle the protocol, entry points and package layout. |
| S-98 → S-99 | [REMOTE-MAC](docs/lanes/REMOTE-MAC.md) | Show the queue in the Mac window. Take the Board after the [issue handoff](#issues). |
| S-99 → S-100 | [REMOTE-IPAD](docs/lanes/REMOTE-IPAD.md) | Move shared Board presentation and resources once. Own the package, project, iPad scheme and simulator check. |
| S-100 → S-101 | [REMOTE-BOARD](docs/lanes/REMOTE-BOARD.md) | Add recent outcomes to the Board projection, presentation and their suites. |
| S-100 → S-102 | [REMOTE-SESSIONS](docs/lanes/REMOTE-SESSIONS.md) | Share the Sessions projection, rows and tests. Keep Finder actions on Mac. |
| S-100 → S-103 | [REMOTE-ACCOUNTS](docs/lanes/REMOTE-ACCOUNTS.md) | Share the Accounts projection, cards and tests. |
| S-103 → S-104 | REMOTE-HOST | Take Accounts wiring and tests for pause and resume. Establish action receipts. |
| S-101 + S-102 + S-104 → S-105 | REMOTE-HOST | Take Sessions wiring and tests for clean stop. Extend the action suite and run the walkthrough. |
| S-83 + S-92 → S-124 | FOUNDATION | Prove one real Studio job. For SSH pushes wait for B-07. |
| S-105 → S-125 | REMOTE-HOST | Borrow the Engine and Board projection to start one item through the authenticated connection. |
| S-125 → S-126 | REMOTE-BOARD | Take both client shells to expose Dispatch and handle a lost reply. |
| S-126 → S-127 | REMOTE-BOARD | Take the outcome and Sessions projections to follow one execution through landing. |
| S-124 + S-127 → S-128 | FOUNDATION | Prove dispatch on each installed client. |
| S-128 + Moon Cola work source → S-129 | REMOTE-HOST | Borrow work-source and landing fixtures. Hand off to Signalbox Control S-112. |

Keep one live operator across S-105, S-124 and S-128. Run fixture development separately.
S-125 can proceed without the live Studio proof. S-127 borrows FORGE's landing state
and REMOTE-HOST's receipt path after S-125. Return the client shells after S-127.
Signalbox Control coordinates the later joint job once the two-Mac route is ready.

**Parallel work.** S-101, S-102 and S-103 have separate wire types, host projections,
views, resources and tests. S-104 can start as soon as Accounts lands while Board or
Sessions finishes. REMOTE-HOST owns common protocol behaviour. REMOTE-MAC and
REMOTE-IPAD own their respective shells. Only registrations in those files can overlap.

- **Device evidence.** CI runs without personal credentials or a live private route.
  Use a dedicated fixture store and client identities for the remote walkthrough.
  Use the normal device lease for the physical iPad and keep one owner for the test
  Studio agent. Record MacBook and iPad observations separately from simulator and
  CI results. The Studio's local app window can stay closed.

## Worker tiers and two-stage dispatch

Use the existing lanes for [v1.3.0](SLICES.md#v130--worker-tiers-and-two-stage-dispatch).
The item records own dependencies. This is the ownership and handoff plan.

| Lane | Order within this work | Responsibility |
| --- | --- | --- |
| [DISPATCH](docs/lanes/DISPATCH.md) | S-106 → S-107 → S-111 | Queue contract, preparation and actual launch guard |
| [AGENTS](docs/lanes/AGENTS.md) | S-109 → S-110 → S-117 | Session receipts, usage parsing and read-only scout |
| [ACCOUNTS](docs/lanes/ACCOUNTS.md) | S-108 | Policy preview, capabilities and replay |
| [LOOP](docs/lanes/LOOP.md) | S-113 → S-114 → S-115 → S-116 | Gate evidence, planned stages and continuation |
| [INTERFACE](docs/lanes/INTERFACE.md) | S-112 → S-118 → S-119 | Shared badges, local actions and journey |
| [METRICS](docs/lanes/METRICS.md) | S-120 → S-121 → S-122 | Item cohorts, costs and live comparisons |
| [FOUNDATION](docs/lanes/FOUNDATION.md) | S-123 | Service integration proof |

1. Start **S-106 and S-109** together when this cut is selected. S-106 fixes the queue
   field names for S-107 and S-108, which can proceed separately. S-109 fixes receipt
   identity for S-110. If S-110 reaches `docs/ADAPTERS.md` first, keep the usage
   examples separate from S-106's Work source changes and coordinate integration.
2. **S-111** takes Dispatcher from S-107, policy from S-108 and adapters, recovery
   and the attempt store after S-110. Pass ItemWorker and recovery to S-113.
3. Run **S-113 → S-114 → S-115 → S-116** beside **S-112 → S-117**.
   S-112 also needs S-101 and S-105. Follow the moved Board and Sessions files
   and suites. S-117 takes ItemCard and the Board tests only after S-112 lands.
   It owns Dispatcher and the inspector while S-114 takes BriefWriter and ItemWorker.
4. **S-118** takes Dispatcher and local Board actions after S-117 and S-114.
   **S-119** needs S-118 and S-115 for the journey and takes the Board and Sessions
   tests back. Keep worker overrides local even in shared views.
5. **S-120 → S-121** can run beside remaining view work after S-116 and the earlier
   live metrics work. **S-122** takes LiveState after S-119 and S-121.
   **S-123** follows S-122 and S-93. Use a separate service label, scratch store
   and fake repository per demonstration.

## Workspace redesign

Select [v1.4.0](SLICES.md#v140--workspace-redesign) explicitly for [WORKSPACE](docs/lanes/WORKSPACE.md).
One worker follows the dependency chain from S-130 to S-163. Read current readiness from the records.
This leaves the active remote milestone and all existing issue assignments in place.

## Everyday usability and polish

Select [v1.5.0](docs/slices/v1.5.0/) explicitly. Take S-164 first and run S-167 alongside it.
The other independent starts are S-173 and S-175. Read live dependencies from records,
including prerequisites in other lanes. Keep installed proof owners and parked work separate.

- [CLIENTS](docs/lanes/CLIENTS.md) — Own both client shells and shared remote presentation.
- [PROJECTS](docs/lanes/PROJECTS.md) — Own queue actions, navigation memory and project totals.
- [SHELL](docs/lanes/SHELL.md) — Own Mac window geometry and launch recovery.
- [SETUP](docs/lanes/SETUP.md) — Own Configuration, Settings and Accounts.
- [FOLLOWUP](docs/lanes/FOLLOWUP.md) — Own ResultsView after S-167, then Activity, Metrics, Inbox, Sessions and Decisions.

Navigation changes have one writer. Prioritise PROJECTS selection, then SETUP field routes.
For later overlaps give the next available turn to SHELL, PROJECTS, FOLLOWUP in that order,
skipping blocked work. Refresh after each handoff. The same rule covers MainWindow.
Keep additions to the capture catalogue small and follow [hub rules](#hub-files).
Only the [landing rules](CLAUDE.md#landing) can combine assignments.

## Everyday reliability

Select [v1.6.0](docs/slices/v1.6.0/) explicitly. [RECOVERY](docs/lanes/RECOVERY.md)
owns the integrated journeys. Run [the issue handoffs](docs/RECOVERY.md#execution-order)
with their existing owners, one pull request per item.

## Hub files

FOUNDATION coordinates shared infrastructure. Keep behaviour with the named path
owner. A hub addition registers one view, command, setting, service request, snapshot
property, migration, scenario or adapter section. Agree larger changes with the owner
and serialize them. This applies equally to the remote protocol and navigation.

- Two slices in flight may both add to one hub file. **Whichever is ready lands first**, whatever its ID. One
  integration owner at a time coordinates overlapping additions from the refresh against current `master`
  through required checks and merge. The next owner refreshes from the landed `master`, keeps both additions,
  and runs the required checks before merging. Disjoint implementation and checks continue in parallel, and
  changes confirmed free of conflicts can land independently.
- **Migrations are numbered when the slice lands, not when it starts.** A slice names its migration `M00x…` while in
  flight and takes the next free number in `Schema.swift` as it rebases onto the current `master`, so two slices never
  both claim the same version.

## Exclusive paths

The v1.0.0 table below gives standing ownership between items. Unlisted paths,
including planning documents, default to FOUNDATION. Each brief's **Owns** gives
its temporary exceptions. Name borrowed files in the pull request and return them
at landing. The remote and worker routes above apply to moved files and tests too.

### The way to a usable app

All 97 [v1.0.0 slices](docs/slices/v1.0.0/) landed. S-77 through S-82 connected
the prerequisites for S-83 to launch work. S-84 exposed running sessions and
S-93 proved the service end to end. Keep the original assignments for reference.

<details>
<summary>Standing path owners and v1.0.0 integration history</summary>

| Owner | Paths |
|---|---|
| FOUNDATION | `Package.swift`; `App/Croisquessein.xcodeproj/**`; `App/Croisquessein/CroisquesseinApp.swift`; `App/CroisquesseinAgent/**`; `test/run.sh`; `.github/workflows/**`; `Sources/CroisquesseinKit/AppIdentity.swift`, `Store/**`, `Accounts/**`, `Process/ProcessRunner.swift`, `Time/**`, `Service/**` (except AGENTS' `Recovery.swift`, REPORTING's `NotificationHost.swift`, METRICS' `ImprovementHost.swift` and FORGE's `LandingWatch.swift`), `Adapters/CLILocator.swift`; `Sources/CroisquesseinTestSupport/ManualClock.swift`, `FakeProcessRunner.swift`, `InProcessServiceConnection.swift`, `FakeLoginRegistrar.swift`; `Sources/croisquessein-dev/main.swift`, `ServiceCommand.swift`; `Sources/CroisquesseinUI/Service/**` (except ACCOUNTS' `ServiceAccountActions.swift` and METRICS' `ServiceMetricsActions.swift`), `Settings/UsageSettingsSection.swift`, `Resources/UsageSettings.xcstrings`; `Sources/CroisquesseinUI/EmptyWindow.swift`, `MenuBar/**`, `Settings/SettingsView.swift`, `Settings/CLISettingsSection.swift`, `Settings/ServiceSettingsSection.swift`, `Resources/App.xcstrings`; `Tests/Fixtures/bin/claude`, `codex`, `README.md`; `docs/DEVELOPMENT.md`, `docs/ADAPTERS.md` |
| DESIGN | `docs/brand/**`; `docs/images/**`; `README.md`; `test/check_brand.py`; `App/Croisquessein/Assets.xcassets/**` |
| INTERFACE | `Sources/CroisquesseinUI/Capture/**`, `Design/**`, `MainWindow.swift`, `Navigation.swift`, `Config/**`, `Board/**` (except DISPATCH's `BoardDragDrop.swift` and `BoardActions.swift`), `Sessions/**`, `DecisionLog/**`, `RunControl/**`, `Inbox/**`, `Metrics/**`; their `Resources/<Area>.xcstrings`; `Sources/croisquessein-dev/CaptureCommand.swift`; `Sources/CroisquesseinKit/Snapshot/CroisquesseinSnapshot.swift`, `SessionsState.swift`, `InboxState.swift`, `JourneyState.swift`; `Sources/CroisquesseinKit/Inbox/**` (except REPORTING's `InboxActions.swift`); `Sources/CroisquesseinKit/Loop/RunScheduler.swift`; `Tests/Fixtures/state/**` and `Tests/CroisquesseinUITests/**` (except ACCOUNTS' files); `docs/DESIGN.md` |
| ACCOUNTS | `Sources/CroisquesseinUI/Accounts/**` (except DISPATCH's `AccountDropTarget.swift`), `Resources/Accounts.xcstrings`; `Tests/Fixtures/state/accounts-*.json`, `handoff-*.json`; `Tests/CroisquesseinUITests/AccountsViewModelTests.swift`, `AccountActionsTests.swift`, `HandoffTravelTests.swift`; `Sources/CroisquesseinUI/Service/ServiceAccountActions.swift` |
| [CONFIG](docs/lanes/CONFIG.md) | `Sources/CroisquesseinKit/Config/**`, `Snapshot/ConfigState.swift`; `Sources/croisquessein-dev/RenderCommand.swift`; `Sources/CroisquesseinTestSupport/FakeFileEvents.swift`, `TempRepo.swift`; `Sources/CroisquesseinUI/Settings/ConfigSettingsSection.swift`; `Tests/Fixtures/source*/**` |
| AGENTS | `Sources/CroisquesseinKit/Adapters/**` (except FOUNDATION's `CLILocator.swift`, LEDGER's usage sources, REPORTING's `DecisionToolAdapter.swift` and SAFETY's adapters), `Sessions/**`, `Scenario/**`, `Git/**`, `Worktrees/**`, `Handoff/**` (except LOOP's `ResumePolicy.swift`), `Runs/**`; `Sources/croisquessein-dev/RunCommand.swift`; `Sources/CroisquesseinUI/Settings/WorktreeSettingsSection.swift`, `RunSettingsSection.swift`; `Tests/Fixtures/streams/**`, `scenarios/**`; `Sources/CroisquesseinKit/Service/Recovery.swift` |
| [SAFETY](docs/lanes/SAFETY.md) | `Sources/CroisquesseinKit/Safety/**`, `Adapters/CleanStop.swift`, `VerificationAdapter.swift`, `EnvironmentPolicy.swift`, `LeaseStatusAdapter.swift`, `Process/ProcessTree.swift`; `Sources/CroisquesseinUI/Settings/EnvironmentSettingsSection.swift` and S-18's verification-stop section; `Tests/Fixtures/leases/**`, `bin/verify-stop`, `bin/lease-status`; `Sources/CroisquesseinUI/Settings/RunawaySettingsSection.swift`, `Resources/RunawaySettings.xcstrings` |
| [LEDGER](docs/lanes/LEDGER.md) | `Sources/CroisquesseinKit/Ledger/**`, `Snapshot/LedgerState.swift`, `Adapters/ClaudeUsageSource.swift`, `CodexUsageSource.swift`; `Sources/CroisquesseinUI/Settings/AccountRulesSettingsSection.swift`; `Tests/Fixtures/usage/**` |
| DISPATCH | `Sources/CroisquesseinKit/Dispatch/**` (except FORGE's `RemoteCIHold.swift`), `WorkSource/**`, `Snapshot/QueueState.swift`; `Sources/CroisquesseinUI/Board/BoardDragDrop.swift`, `Board/BoardActions.swift`, `Accounts/AccountDropTarget.swift`; `Sources/CroisquesseinUI/Settings/AccountOrderSection.swift`, `WorkSourceSettingsSection.swift`, `PromptSettingsSection.swift`; `Sources/croisquessein-dev/ReplayCommand.swift`; `Tests/Fixtures/queues/**`, `replay/**`, `bin/queue`, `bin/decisions`; `Sources/CroisquesseinUI/Settings/CheckoutSettingsSection.swift`, `Resources/CheckoutSettings.xcstrings` |
| LOOP | `Sources/CroisquesseinKit/Loop/**` (except IMPROVE's `HeldResults.swift` and `HeldBatch.swift`, and INTERFACE's `RunScheduler.swift`), `Handoff/ResumePolicy.swift`; `Sources/CroisquesseinUI/Gate/**`, `Resources/Gate.xcstrings`; `Tests/Fixtures/receipts/**`; `Tests/Fixtures/lockkeeper/**` |
| [REPORTING](docs/lanes/REPORTING.md) | `Sources/CroisquesseinKit/Notify/**`, `Inbox/InboxActions.swift`, `Adapters/DecisionToolAdapter.swift`; `Sources/CroisquesseinUI/Notify/**`, `Resources/Notify.xcstrings`, `Settings/DecisionToolSettingsSection.swift`, `NotificationSettingsSection.swift`; `Sources/CroisquesseinTestSupport/FakeNotifier.swift`; `Tests/Fixtures/bin/decision-resolve`; `Sources/CroisquesseinKit/Service/NotificationHost.swift` |
| METRICS | `Sources/CroisquesseinKit/Metrics/**`, `Snapshot/MetricsState.swift`; `Tests/Fixtures/metrics/**`; `Sources/CroisquesseinKit/Service/ImprovementHost.swift`; `Sources/CroisquesseinUI/Service/ServiceMetricsActions.swift` |
| [IMPROVE](docs/lanes/IMPROVE.md) | `Sources/CroisquesseinKit/Improve/**`, `Snapshot/ImprovementState.swift`, `Forge/PullRequestAdapter.swift`, `Forge/PullRequestFollower.swift`, `Loop/HeldResults.swift`, `Loop/HeldBatch.swift`; `Sources/CroisquesseinUI/Settings/ImprovementSettingsSection.swift`, `PullRequestSettingsSection.swift`, `HeldSettingsSection.swift`, `Resources/ImprovementSettings.xcstrings`, `PullRequestSettings.xcstrings`, `HeldSettings.xcstrings`; `Tests/Fixtures/improve/**`, `forge/merged.json`, `closed.json`, `check-failed.json`, `no-auto-merge.json`, `bin/file-improvement`, `bin/pr-status` |
| [FORGE](docs/lanes/FORGE.md) | `Sources/CroisquesseinKit/Forge/**` (except IMPROVE's two pull request files), `Snapshot/RemoteCIState.swift`, `Dispatch/RemoteCIHold.swift`; `Sources/CroisquesseinUI/Settings/RemoteCISettingsSection.swift`, `Resources/RemoteCISettings.xcstrings`; `Tests/Fixtures/forge/**` (except IMPROVE's four), `bin/pr-update`, `bin/ci-queue`; `Sources/CroisquesseinKit/Service/LandingWatch.swift` |

### Cross-lane files

These are completed transfers. Use the routes above for subsequent work.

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

### Original hub registrations

These examples cover v1.0.0 only. S-98 and S-100 extend the package and project
as described in the remote route.

| Hub file | Created by | Original contributors |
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

</details>
