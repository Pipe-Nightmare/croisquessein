# Croisquessein — Construction lanes

The seventy-six v1.0.0 slices in [SLICES.md](SLICES.md), S-01 to S-76, arranged into five lanes. Every one of the
twenty v1.0.0 features has its complete slice set in [ROADMAP-LINKS.md](ROADMAP-LINKS.md), with acceptance pending
and recorded separately. Lanes assign ownership; they add no scope and never let a slice skip its `Depends on`.

## Ready now

Contributors start here. A slice is ready when everything in its `Depends on` has landed.

| Slice | Lane | Needs |
|---|---|---|
| S-06 — A beautiful README | DESIGN | Visual design; Markdown and HTML |
| S-14 — A source edit re-renders once it settles | AGENTS | Swift, file events and `git` |
| S-20 — Work is snapshotted to a hidden ref | AGENTS | Swift and `git` |
| S-25 — A session sees only its allowlisted environment | AGENTS | Swift and processes |
| S-27 — A limit error cools the account until its reset | LOOP | Swift; testing with a manual clock |
| S-69 — The account's remote CI queue is read | LOOP | Swift; a JSON command contract; testing with a manual clock |
**Next to open.** S-01, S-02 and S-03 landed on 2026-12-10, opening S-04,
S-07, S-08 and S-11. S-11 landed on 2026-12-10, opening S-12. S-08 landed on 2026-12-10, opening S-09 and S-10. S-04
landed on 2026-12-10, opening S-05 (INTERFACE). S-05 landed on 2026-12-10; it
opens nothing yet, since S-35, S-38 and S-47 also wait on other slices. S-09 landed on 2026-12-10, opening
S-16 and S-19 (AGENTS) and S-31 (LOOP). S-12 landed on 2026-12-10; it opens nothing yet, since S-13 also waits on
S-17. S-31 landed on 2026-12-10, opening S-32 (INTERFACE) and S-40 (LOOP). S-10 landed on 2026-12-10, opening S-59
(FOUNDATION). S-40 landed on 2026-12-10; it opens nothing yet, since S-41 and S-50 also wait on other slices.
S-16 landed on 2026-12-10, opening S-17, S-18 and S-25 (AGENTS); S-20 also waits on S-19.
S-59 landed on 2026-12-10; it opens nothing, and FOUNDATION has no slice left in v1.0.0.
S-32 landed on 2026-12-10; it opens nothing yet, since S-34, S-47 and S-58 also wait on other
slices. S-17 landed on 2026-12-10, opening S-13 (AGENTS) and S-26 (LOOP); S-22 and S-34 also wait on other slices.
S-19 landed on 2026-12-10, opening S-20 (AGENTS); S-34 also waits on S-33.
S-13 landed on 2026-12-10, opening S-14 (AGENTS); S-28, S-33 and S-51 also wait on other slices.
S-26 landed on 2026-12-10, opening S-27 (LOOP); S-28, S-29 and S-33 also wait on S-27.
S-67 to S-76 were cut on 2026-12-10; S-69 depends only on S-09 and is ready now.
S-02 and S-07 struck on 2026-12-10 once [D-25](DECISIONS.md) dropped the maintainer's look, opening S-06 (DESIGN).
S-18 landed on 2026-12-10; it opens nothing yet, since S-22, S-23 and S-35 also wait on other slices.

**Rulings.** None owed. [D-06](DECISIONS.md) (the run service is its own background process), [D-07](DECISIONS.md)
(size class plus learned tokens) and [D-08](DECISIONS.md) (a cost order the user sets) were ruled on 2026-12-09 and are
written into S-10, S-59, S-49 and S-37.

## Assignment

| Lane | Slices | Responsibility | Skills a contributor needs |
|---|---|---|---|
| FOUNDATION | S-01, S-08, S-09, S-10, S-59 | The package and project, `./test/run.sh`, the store, the process and clock seams, the app's lifecycle; holder of the hub files | Swift, Xcode project settings |
| DESIGN | S-02, S-06, S-07, S-58 | The mark and app icon, the README, putting the icon and glyph into the app, the README's real board picture | Visual design; Markdown and HTML for the README; S-07 is asset-catalog work with one line of Swift; S-58 runs one command. **No deep Swift needed** |
| INTERFACE | S-03, S-04, S-05, S-15, S-32, S-33, S-35, S-36, S-38, S-39, S-45, S-47, S-51, S-56, S-57, S-66, S-71 | The capture tool, palette, type and motion, and every designed view: Config, Board, Accounts, Sessions, Decision log, menu bar, run control, Inbox, Metrics | SwiftUI and an eye for detail; each slice ends in its capture pairs |
| AGENTS | S-11, S-12, S-13, S-14, S-16, S-17, S-18, S-19, S-20, S-21, S-22, S-23, S-24, S-25 | Config rendering and canaries, the two CLI adapters, clean stop, worktrees, snapshots, capture on exit, hand-off, runaway rules, the environment allowlist | Swift concurrency, processes and signals, `git` |
| LOOP | S-26, S-27, S-28, S-29, S-30, S-31, S-34, S-37, S-40, S-41, S-42, S-43, S-44, S-46, S-48, S-49, S-50, S-52, S-53, S-54, S-55, S-60, S-61, S-62, S-63, S-64, S-65, S-67, S-68, S-69, S-70, S-72, S-73, S-74, S-75, S-76 | The usage ledger, the work source, dispatch, the ranked order, outcomes, the unattended loop, tiers and sizing, resume policy, inbox actions, notifications, metrics, continuous improvement, pull request landings, remote CI, held results, replay | Swift; careful state handling; testing with a manual clock |

One active worker per lane, each slice in its own branch. **Within a lane, take the lowest-numbered slice whose
dependencies have landed.** A lane with nothing eligible waits; it never borrows a slice from another lane without
that lane's owner agreeing in the slice's issue.

### For design contributors

The DESIGN lane is open to people who do not write Swift. S-02 is pure design: SVG masters, PNG exports and a brand
README, checked by a small Python script. S-06 is Markdown and HTML with a designed banner image. S-07 drops S-02's
artwork into Xcode's asset catalog and sets one image name. S-58 runs the capture command once the board exists and
swaps the README's picture. INTERFACE slices also welcome designers who pair with a Swift contributor: the captures,
the palette roles and the capture pairs are the heart of each one.

## Exclusive paths

All paths are proposed until the slice that creates them lands. A slice's **Owns** in SLICES.md is the authority for
what it touches; this table says which lane holds each area between slices.

| Owner | Paths |
|---|---|
| FOUNDATION | `Package.swift`; `App/Croisquessein.xcodeproj/**`; `App/Croisquessein/CroisquesseinApp.swift`; `App/CroisquesseinAgent/**`; `test/run.sh`; `.github/workflows/**`; `Sources/CroisquesseinKit/AppIdentity.swift`, `Store/**`, `Accounts/**`, `Process/ProcessRunner.swift`, `Time/**`, `Service/**`, `Adapters/CLILocator.swift`; `Sources/CroisquesseinTestSupport/ManualClock.swift`, `FakeProcessRunner.swift`, `InProcessServiceConnection.swift`, `FakeLoginRegistrar.swift`; `Sources/croisquessein-dev/main.swift`; `Sources/CroisquesseinUI/EmptyWindow.swift`, `MenuBar/**`, `Settings/SettingsView.swift`, `Settings/CLISettingsSection.swift`, `Settings/ServiceSettingsSection.swift`, `Resources/App.xcstrings`; `Tests/Fixtures/bin/claude`, `codex`, `README.md`; `docs/DEVELOPMENT.md`, `docs/ADAPTERS.md` |
| DESIGN | `docs/brand/**`; `docs/images/**`; `README.md`; `test/check_brand.py`; `App/Croisquessein/Assets.xcassets/**` |
| INTERFACE | `Sources/CroisquesseinUI/Capture/**`, `Design/**`, `MainWindow.swift`, `Navigation.swift`, `Config/**`, `Board/**` (except S-34's and S-37's new files), `Accounts/**` (except S-34's new file), `Sessions/**`, `DecisionLog/**`, `RunControl/**`, `Inbox/**`, `Metrics/**`; their `Resources/<Area>.xcstrings`; `Sources/croisquessein-dev/CaptureCommand.swift`; `Sources/CroisquesseinKit/Snapshot/CroisquesseinSnapshot.swift`, `SessionsState.swift`, `InboxState.swift`; `Sources/CroisquesseinKit/Inbox/**` (except `InboxActions.swift`); `Tests/Fixtures/state/**`; `docs/DESIGN.md`; `Tests/CroisquesseinUITests/**` |
| AGENTS | `Sources/CroisquesseinKit/Config/**`, `Adapters/**` (except `CLILocator.swift`, the usage sources and `DecisionToolAdapter.swift`), `Sessions/**`, `Scenario/**`, `Git/**`, `Worktrees/**`, `Handoff/**` (except `ResumePolicy.swift`), `Safety/**`, `Runs/**`, `Process/ProcessTree.swift`, `Snapshot/ConfigState.swift`; `Sources/croisquessein-dev/RenderCommand.swift`, `RunCommand.swift`; `Sources/CroisquesseinTestSupport/FakeFileEvents.swift`, `TempRepo.swift`; `Sources/CroisquesseinUI/Settings/ConfigSettingsSection.swift`, `WorktreeSettingsSection.swift`, `RunSettingsSection.swift`, `EnvironmentSettingsSection.swift`; `Tests/Fixtures/source*/**`, `streams/**`, `leases/**`, `scenarios/**`, `bin/verify-stop`, `bin/lease-status` |
| LOOP | `Sources/CroisquesseinKit/Ledger/**`, `WorkSource/**`, `Dispatch/**`, `Loop/**`, `Notify/**`, `Metrics/**`, `Improve/**`, `Forge/**`, `Snapshot/ImprovementState.swift`, `RemoteCIState.swift`, `Adapters/ClaudeUsageSource.swift`, `CodexUsageSource.swift`, `DecisionToolAdapter.swift`, `Snapshot/LedgerState.swift`, `QueueState.swift`, `MetricsState.swift`, `Handoff/ResumePolicy.swift`, `Inbox/InboxActions.swift`; `Sources/CroisquesseinUI/Gate/**`, `Notify/**`, `Board/BoardDragDrop.swift`, `Board/BoardActions.swift`, `Accounts/AccountDropTarget.swift`, `Resources/Gate.xcstrings`, `Notify.xcstrings`; `Sources/CroisquesseinUI/Settings/AccountRulesSettingsSection.swift`, `AccountOrderSection.swift`, `WorkSourceSettingsSection.swift`, `PromptSettingsSection.swift`, `DecisionToolSettingsSection.swift`, `NotificationSettingsSection.swift`, `ImprovementSettingsSection.swift`, `PullRequestSettingsSection.swift`, `RemoteCISettingsSection.swift`, `HeldSettingsSection.swift`, `Resources/ImprovementSettings.xcstrings`, `PullRequestSettings.xcstrings`, `RemoteCISettings.xcstrings`, `HeldSettings.xcstrings`; `Sources/croisquessein-dev/ReplayCommand.swift`; `Sources/CroisquesseinTestSupport/FakeNotifier.swift`; `Tests/Fixtures/queues/**`, `usage/**`, `receipts/**`, `metrics/**`, `improve/**`, `forge/**`, `replay/**`, `bin/queue`, `bin/decisions`, `bin/decision-resolve`, `bin/file-improvement`, `bin/pr-status`, `bin/pr-update`, `bin/ci-queue` |

Any path not listed defaults to FOUNDATION, including planning documents. A slice that must change a file another lane
holds (its **Owns** says so) takes it only when no slice of the holding lane that touches the same file is in flight,
and says so in its pull request.

## Hub files

These take small additions from many slices: a line registering a view, a migration, a settings section, a snapshot
property, a subcommand or an adapter's section. Rules:

- An addition is the smallest change that registers the new thing; anything larger is a change to the hub's owner's
  code and needs that lane's agreement.
- Two slices in flight may both add to one hub file. The one with the **lower ID lands first**; the other rebases and
  keeps both additions. Never resolve a hub conflict by dropping the other line.
- **Migrations are numbered when the slice lands, not when it starts.** A slice names its migration `M00x…` while in
  flight and takes the next free number in `Schema.swift` as it rebases onto the current `master`, so two slices never
  both claim the same version.

| Hub file | Created by | Then added to by, in this order |
|---|---|---|
| `test/run.sh` | S-01 (the build) | S-02 (brand check), S-07 (bundle check after the build). If S-02 lands before S-01, S-01 keeps S-02's line |
| `test/check_brand.py` | S-02 | S-06, S-07, S-58 |
| `App/Croisquessein/CroisquesseinApp.swift` | S-01 | S-03, S-07, S-08, then S-10, then S-39 |
| `App/Croisquessein.xcodeproj/**` | S-01 | S-07 only (asset membership). Every other slice adds files to the package, never the project |
| `App/Croisquessein/Assets.xcassets/**` | S-07 | S-39 (the glyph's state variants) |
| `Sources/croisquessein-dev/main.swift` | S-01 | S-03, S-11, S-16, S-76 |
| `Sources/CroisquesseinKit/Snapshot/CroisquesseinSnapshot.swift` | S-03 | S-08, S-13, S-26, S-31, S-35, S-51, S-55, S-65, S-69 |
| `Sources/CroisquesseinKit/Store/Schema.swift` | S-08 | S-13, S-19, S-21, S-22, S-23, S-26, S-29, S-34, S-37, S-41, S-42, S-49, S-51, S-60, S-61, S-62, S-63, S-65, S-67, S-70, S-73, S-75 |
| `Sources/CroisquesseinUI/Capture/ViewCatalog.swift` | S-03 | S-04, S-05, S-15, S-32, S-33, S-35, S-36, S-39, S-44, S-45, S-51, S-56 |
| `Sources/CroisquesseinUI/Settings/SettingsView.swift` | S-09 | S-11, S-18, S-19, S-21, S-25, S-28, S-31, S-34, S-37, S-52, S-53, S-59, S-60, S-67, S-69, S-73 |
| `Sources/CroisquesseinUI/MenuBar/MenuBarContent.swift` | S-08 | S-09, S-10, S-13, S-37, S-39, S-45, S-51 |
| `Sources/CroisquesseinKit/Adapters/ClaudeAdapter.swift`, `CodexAdapter.swift` | S-16, S-17 | S-13, S-18, S-22, S-25 (AGENTS), then S-26 (LOOP: the `readUsage()` hook only) |
| `docs/ADAPTERS.md` | S-09 | One section each from S-11, S-16, S-17, S-18, S-23, S-25, S-26, S-31, S-41, S-49, S-52, S-61, S-63, S-67, S-68, S-69 |
| `Tests/Fixtures/bin/README.md` | S-09 | S-24 (`#spawn`), and any slice adding a fake-CLI directive |

Files shared inside one lane (for example `RunLoop.swift` across S-42, S-43, S-44, S-46, S-48 and S-50, or
`AccountsView.swift` across S-33, S-38 and S-57) are serial by the lane's one-worker rule.

## Side by side

Lanes run in parallel; within a lane, one slice at a time. A pair joined by "with" below can run side by side because
their **Owns** meet only in hub files; everything else waits for its dependencies. This is the expected shape of the
build if each slice takes one session, not a promise.

1. S-01 with S-02 — the two ready now.
2. S-03 with S-08 with S-11 with S-06 — capture, store, Codex rendering, README.
3. S-04 with S-09 with S-12 with S-07 — palette, CLIs and clock, Claude's canary file, icon in the app.
4. S-05 with S-16 with S-31 with S-10 — motion, the Claude adapter, the work source, the background agent; then
   S-59 in FOUNDATION.
5. S-17 with S-32 with S-40 — the Codex adapter, the board, the ranked order.
6. S-13 with S-26 — canaries and reported usage; both add to the adapters, so S-13 lands first.
7. S-14 with S-27 — the watcher, cooldown.
8. S-15 with S-28, then S-33 with S-30 — the Config view and the Accounts cards beside the ledger rules.
9. AGENTS works S-18 to S-25 in ID order; beside it INTERFACE takes S-39, then S-57 once S-24 lands, and LOOP takes
   S-29 once S-21 lands.
10. S-34 once S-19 has landed; then S-35 and S-36 in turn (INTERFACE) with S-41 (LOOP).
11. S-37; then S-38 with S-42.
12. S-43 with S-47; then S-44, then S-45 with S-46; LOOP goes on with S-48, S-50 and S-49, while
    DESIGN takes S-58.
13. S-51; then LOOP takes S-52, S-53, S-54 and S-55 in turn, and S-56 follows in INTERFACE once S-55 lands.
14. LOOP takes S-60 to S-65 in ID order once S-55 lands (S-63 waits for S-52 too); S-66 closes INTERFACE once
    S-56 and S-65 land.
15. LOOP takes S-69 whenever it is free, and S-67, S-68, S-70 and S-72 to S-76 in ID order as their dependencies
    land. S-71 follows S-33 in INTERFACE.

Never run two slices that drive the real pointer or a real CLI at once; no slice in this cut needs to, because every
test and capture is headless and fixture-driven.
