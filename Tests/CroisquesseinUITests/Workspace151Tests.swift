import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-151.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private let run = "run-20261218T080000Z"
private let raised = ActivityReplay.Change(account: .codex, reserve: 80)

/// The S-160 dispatch Codex's reserve refused, which the replay is opened from.
@MainActor private func origin(_ snapshot: CroisquesseinSnapshot) throws -> ActivityModel.Event {
    let id = try #require(ViewCatalog.origin151(snapshot))
    return try #require(ActivityModel(snapshot: snapshot).events.first { $0.id == id })
}

/// The isolated harness of WORKSPACE.md for replay: the service in process over a temporary store
/// holding the fixture's decisions with their recorded inputs, a work source that answers through a
/// counting fake process runner, and the client the window uses.
private struct ReplayBench {
    let folder: URL
    let runner: FakeProcessRunner
    let service: RunService
    let client: ServiceClient

    @MainActor static func make() async throws -> ReplayBench {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-151-\(UUID().uuidString)", isDirectory: true)
        let store = try Store(folder: folder)
        for decision in ViewCatalog.recorded151(try workspace()) { try await store.recordDecision(decision) }
        await store.close()
        let row = #"{"id":"alpha/S-161","title":"Compare","repository":"example/alpha","class":2,"version":"v1.4.0","#
            + #""lane":"WORKSPACE","tier":2,"landing":"origin/master","brief":"SLICES.md","skill":"do-slice"}"#
        let runner = FakeProcessRunner { _ in .exits(0, lines: [#"{"format":1,"items":["# + row + "]}"]) }
        let service = RunService(folder: folder, clock: ManualClock(), home: folder, processRunner: runner)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()
        try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: "queue")))
        await service.liveState().settled()
        return ReplayBench(folder: folder, runner: runner, service: service, client: client)
    }

    func finish() async {
        await service.stop()
        try? FileManager.default.removeItem(at: folder)
    }
}

/// S-151: a past run replays without changing production. Activity opens a replay from a dispatch or
/// wait; the background service judges the run's logged decisions again with the developer command's
/// engine, as recorded and with one account's reserve changed, and Activity shows each recorded
/// choice beside the alternative with both reasons. Nothing is stored, no setting changes, no work
/// starts, and Back returns to the event.
@Suite(.serialized) @MainActor struct Workspace151Tests {
    // MARK: Replay through the service

    @Test func aPastRunWithOneReserveChangedShowsTheOriginalAndAlternativeChoicesWithTheirReasons() async throws {
        let bench = try await ReplayBench.make()
        let snapshot = try workspace()
        var place = ActivityPlace(filter: DecisionLogFilter(run: run))
        var replay = try #require(place.openReplay(try origin(snapshot)))
        #expect(place.replay == replay)
        #expect(replay.run == run && replay.item == "alpha/S-160" && replay.phase == .loading(nil))
        #expect(replay.change == nil)

        // First as recorded: the recorded reserves are read and the account its reserve refused is chosen.
        replay.receive(try await bench.client.replay(run: run, settings: ReplaySettings()), for: nil)
        #expect(replay.account == .codex && replay.reserve == 70)
        #expect(replay.recordedReserve == [.claudeCode: 85, .codex: 70])
        #expect(replay.holdsRecorded)

        // Then with Codex's reserve raised two steps, to 80%.
        replay.adjust(by: 2)
        let change = try #require(replay.change)
        #expect(change == raised && !replay.holdsRecorded)
        replay.request(change)
        #expect(replay.isLoading && replay.report == nil)
        replay.receive(try await bench.client.replay(run: run, settings: try change.settings()), for: change)
        #expect(replay.compared == change && !replay.isLoading)

        let model = ReplayModel(replay)
        #expect(model.rows.map(\.item) == ["alpha/S-160", "alpha/S-161", "beta/B-30", "beta/B-31", "alpha/S-160"])
        #expect(model.rows.map(\.status) == [.changed, .unchanged, .notReplayable, .notReplayable, .notReplayable])
        #expect((model.changed, model.unchanged, model.notReplayable) == (1, 1, 3))
        #expect(model.rows.map(\.isOrigin) == [true, false, false, false, false])
        let changed = model.rows[0]
        #expect(changed.recorded == ReplayModel.Choice(
            kind: .dispatch, account: .claudeCode,
            reason: "tier 2, cheapest eligible in the cost order; Codex passed over: reserve: five-hour window at 75% is above the 70% reserve"))
        #expect(changed.alternative == ReplayModel.Choice(
            kind: .dispatch, account: .codex,
            reason: "tier 2, cheapest eligible in the cost order; Claude Code passed over: later in the cost order"))
        // Codex at 88% is still above 80%: the wait stands, and nothing beside it is invented.
        #expect(model.rows[1].alternative == nil && model.rows[1].detail == nil)
        #expect(model.header.contains("Replay launches nothing"))

        // The same run, raised further, frees Codex for the wait too.
        let wide = try await bench.client.replay(run: run, settings: try ReplaySettings.reserve(90, for: .codex))
        #expect(wide.decisions[1].status == .changed && wide.decisions[1].replayed?.account == .codex)
        #expect(wide.decisions[1].replayed?.reason == "tier 2, cheapest eligible in the cost order; Claude Code passed over: paused")
        await bench.finish()
    }

    @Test func theServiceUsesTheDeveloperCommandsEngineOnTheRunsLog() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-151-log-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try Store(folder: root.appendingPathComponent("store", isDirectory: true))
        let folder = RunFolder(url: root.appendingPathComponent("runs/\(run)", isDirectory: true))
        let log = DecisionLog(store: store, runFolder: folder)
        for decision in ViewCatalog.recorded151(try workspace()) where decision.run == run {
            try await log.record(decision)
        }
        await store.close()
        let service = RunService(folder: root.appendingPathComponent("store", isDirectory: true), clock: ManualClock())
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()
        // `croisquessein-dev replay --run <folder>` reads the run folder; the service reads the store.
        let settings = try raised.settings()
        let command = Replay.compare(try Replay.readRun(at: folder.url), settings: settings)
        let answered = try await client.replay(run: run, settings: settings)
        #expect(answered == command)
        #expect(answered.decisions.map(\.status) == [.changed, .unchanged, .notReplayable, .notReplayable, .notReplayable])
        // The answer survives the wire and the export alike.
        #expect(try ServiceWire.decode(ServiceResponse.self, from: ServiceWire.encode(ServiceResponse.replay(answered)))
            == .replay(answered))
        #expect(try ServiceWire.decode(ServiceRequest.self, from: ServiceWire.encode(ServiceRequest.replay(run: run, settings: settings)))
            == .replay(run: run, settings: settings))
        #expect(String(decoding: try Replay.encode(answered), as: UTF8.self).contains("\"status\" : \"changed\""))
        // A run the log never named has nothing to judge.
        let unknown = try await client.replay(run: "run-20990101T000000Z", settings: settings)
        #expect(unknown.decisions.isEmpty && ReplayModel(report: unknown).rows.isEmpty)
        await service.stop()
    }

    // MARK: Baseline and honesty

    @Test func unchangedSettingsReproduceTheBaseline() async throws {
        let bench = try await ReplayBench.make()
        let recorded = try await bench.client.replay(run: run, settings: ReplaySettings())
        #expect(recorded.decisions.map(\.status) == [.unchanged, .unchanged, .notReplayable, .notReplayable, .notReplayable])
        #expect(recorded.decisions.allSatisfy { $0.replayed == nil })
        // The recorded reserve sent as a change, and another account's recorded reserve, change nothing.
        for (account, reserve) in [(Provider.codex, 70), (.claudeCode, 85)] {
            let same = try await bench.client.replay(run: run, settings: try ReplaySettings.reserve(reserve, for: account))
            #expect(same.decisions.map(\.status) == recorded.decisions.map(\.status), "\(account)")
            #expect(same.decisions.allSatisfy { $0.replayed == nil })
        }
        let seventy = try ReplaySettings.reserve(70, for: .codex)
        #expect(ReplaySettings().isRecorded && !seventy.isRecorded)

        // The controls back at the recorded value compare the recorded settings again.
        var replay = try #require(ActivityReplay(opening: try origin(try workspace())))
        replay.receive(recorded, for: nil)
        replay.adjust(by: 1)
        replay.adjust(by: -1)
        #expect(replay.holdsRecorded && replay.change == ActivityReplay.Change(account: .codex, reserve: 70))
        let model = ReplayModel(replay)
        #expect(model.changed == 0 && model.rows.allSatisfy { $0.alternative == nil })
        await bench.finish()
    }

    @Test func missingInputsAndInvalidAlternativesNeverFabricateDifferences() async throws {
        let bench = try await ReplayBench.make()
        let report = try await bench.client.replay(run: run, settings: try raised.settings())
        let model = ReplayModel(report: report)
        // A choice by hand, a decision logged without inputs and an outcome: each says why, with no alternative.
        let unjudged = model.rows.filter { $0.status == .notReplayable }
        #expect(unjudged.map(\.detail) == ["not an automatic account choice", DecisionInputs.notRecorded, DecisionInputs.notRecorded])
        #expect(unjudged.allSatisfy { $0.alternative == nil })
        #expect(unjudged.map(\.recorded.reason) == [
            "chosen by hand", "tier 1, cheapest eligible in the cost order; Claude Code passed over: later in the cost order",
            "landed → closed (origin/master..HEAD counts 0 after a fetch)",
        ])
        // A run logged before inputs were recorded: every decision set aside, the reserves unknown.
        let earlier = try await bench.client.replay(run: "run-20261217T070000Z", settings: try raised.settings())
        #expect(earlier.decisions.map(\.status) == [.notReplayable, .notReplayable])
        let legacyEvent = try #require(ActivityModel(snapshot: try workspace()).events.first {
            $0.item == "alpha/S-159" && $0.kind == .routing(.dispatch)
        })
        var legacy = try #require(ActivityReplay(opening: legacyEvent))
        legacy.receive(earlier, for: nil)
        #expect(legacy.reserve == nil && legacy.change == nil && legacy.recordedReserve.isEmpty)

        // An out-of-range reserve is refused before it is asked, and by the service if sent anyway.
        #expect(throws: ReplaySettings.Invalid.reserve(150)) { try ReplaySettings.reserve(150, for: .codex) }
        #expect(throws: ReplaySettings.Invalid.reserve(-5)) {
            try ActivityReplay.Change(account: .claudeCode, reserve: -5).settings()
        }
        let raw = Data(#"{"replay":{"run":"\#(run)","settings":{"accountRules":{"codex":{"reservePercent":150}}}}}"#.utf8)
        guard case .refused(let reason) = try ServiceWire.decode(ServiceResponse.self, from: await bench.service.handle(wire: raw)) else {
            Issue.record("an out-of-range reserve was compared")
            await bench.finish()
            return
        }
        #expect(!reason.isEmpty)
        let unknownAccount = Data(#"{"replay":{"run":"\#(run)","settings":{"accountRules":{"gemini":{"reservePercent":50}}}}}"#.utf8)
        guard case .refused = try ServiceWire.decode(ServiceResponse.self, from: await bench.service.handle(wire: unknownAccount)) else {
            Issue.record("an unknown account was compared")
            await bench.finish()
            return
        }

        // A failed comparison shows no rows; a late or stale answer is ignored; the reserve stays in range.
        var replay = try #require(ActivityReplay(opening: try origin(try workspace())))
        replay.fail("the background service refused the request: the store is unavailable", for: raised)
        #expect(replay.phase == .loading(nil))
        replay.fail("the background service refused the request: the store is unavailable", for: nil)
        #expect(replay.report == nil && ReplayModel(replay).rows.isEmpty && replay.reserve == nil)
        replay.receive(report, for: nil)
        #expect(replay.phase == .failed("the background service refused the request: the store is unavailable", nil))
        replay.request(nil)
        replay.receive(report, for: nil)
        replay.adjust(by: 100)
        #expect(replay.reserve == 100)
        replay.adjust(by: -100)
        #expect(replay.reserve == 0)
        replay.choose(.claudeCode)
        #expect(replay.account == .claudeCode && replay.reserve == 85)
        await bench.finish()
    }

    @Test func aReplayWithTheStoreClosedIsRefused() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("croisquessein-151-\(UUID().uuidString)")
        try Data("not a folder".utf8).write(to: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let service = RunService(folder: folder, clock: ManualClock())
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()
        await #expect(throws: ServiceConnectionError.refused("the background service's store is unavailable")) {
            try await client.replay(run: run, settings: ReplaySettings())
        }
        await service.stop()
    }

    // MARK: Production untouched

    @Test func replayingWritesNoSettingOrDecisionAndStartsNoWork() async throws {
        let bench = try await ReplayBench.make()
        let model = MainWindowModel(client: bench.client, clock: ManualClock())
        #expect(model.replayActions == nil)
        await model.reload()
        let actions = try #require(model.replayActions)

        func production() async throws -> (ServiceState, [Decision], [String]) {
            var state = try await bench.client.state()
            state.heartbeats = 0
            state.lastHeartbeat = .distantPast
            let store = try Store(folder: bench.folder)
            defer { Task { await store.close() } }
            let files = try FileManager.default.subpathsOfDirectory(atPath: bench.folder.path)
                .filter { !$0.hasPrefix("croisquessein.sqlite") && !$0.contains(".sqlite-") }.sorted()
            return (state, try await store.decisions(), files)
        }
        let before = try await production()
        let launches = bench.runner.requests.count
        let snapshot = model.snapshot

        for settings in [ReplaySettings(), try raised.settings(), try ReplaySettings.reserve(0, for: .claudeCode)] {
            _ = try await actions.replay(run: run, settings: settings)
        }
        await model.reload()
        let after = try await production()
        #expect(after.0 == before.0)
        #expect(after.1 == before.1 && after.1.count == 7)
        #expect(after.2 == before.2)
        #expect(bench.runner.requests.count == launches)
        #expect(model.snapshot.decisions == snapshot.decisions)
        #expect(model.snapshot.sessions == snapshot.sessions)
        await bench.finish()
    }

    // MARK: Returning

    @Test func backReturnsToTheOriginalEventAndOnlyChoicesOpenAReplay() throws {
        let snapshot = try workspace()
        let activity = ActivityModel(snapshot: snapshot, filter: DecisionLogFilter(run: run))
        let event = try origin(snapshot)
        var place = ActivityPlace(filter: DecisionLogFilter(run: run))
        place.select(ViewCatalog.execution150(3), in: activity)
        let underneath = (place.filter, place.selection, place.expanded)
        #expect(place.openReplay(event) != nil && place.replay?.origin == event.id && place.focus == nil)
        #expect((place.filter, place.selection, place.expanded) == underneath)

        place.replay?.choose(.codex)
        place.closeReplay()
        #expect(place.replay == nil && place.focus == event.id)
        #expect(place.filter == underneath.0 && place.selection == underneath.1)
        #expect(place.expanded == underneath.2.union([event.id]))
        place.closeReplay()
        #expect(place.focus == event.id)

        // Waits and dispatches open a replay; outcomes, attempts and answers, which chose no account, do not.
        let openers = activity.events.filter { ActivityReplay(opening: $0) != nil }
        #expect(openers.map(\.item) == ["alpha/S-160", "alpha/S-161", "beta/B-31", "beta/B-30"])
        #expect(openers.map(\.kind) == [.routing(.dispatch), .routing(.wait), .routing(.dispatch), .routing(.dispatch)])
        var other = ActivityPlace()
        let outcome = try #require(activity.events.first { $0.kind == .routing(.outcome) })
        let attempt = try #require(activity.events.first { $0.kind == .attempt })
        #expect(other.openReplay(outcome) == nil && other.openReplay(attempt) == nil && other.replay == nil)
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func replayWordsAndCountsReadInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let english = try localisation("en")
        let locale = Locale(identifier: language)
        // The percentage and the spoken order of a run's words are the same in some tables by design.
        let sameAsEnglish: Set<String> = ["workspace.replay.reserve.value"]
        for key in ReplayStrings.keys {
            let text = ReplayStrings.text(key, bundle: bundle)
            #expect(!text.isEmpty && !text.hasPrefix("workspace."), "\(language) \(key)")
            let counted = ReplayStrings.counted.contains(key)
            if language != "en", !sameAsEnglish.contains(key) {
                let shown = counted ? String(format: text, locale: locale, 1) : text
                let source = counted
                    ? String(format: ReplayStrings.text(key, bundle: english), locale: locale, 1)
                    : ReplayStrings.text(key, bundle: english)
                #expect(shown != source, "\(language) \(key)")
            }
        }
        // Zero, one and many each read differently, with the number where there is one.
        for count in [ReplayStrings.decisions, ReplayStrings.changed, ReplayStrings.notReplayable] {
            let counts = [0, 1, 2].map { count($0, bundle, locale) }
            #expect(Set(counts).count == 3, "\(language) \(counts)")
            #expect(!counts[0].contains("0") && counts[1].contains("1") && counts[2].contains("2"), "\(counts)")
        }
        #expect(ReplayStrings.reserve(80, bundle: bundle, locale: locale).contains("80"))
        let settings = ReplayStrings.settings(raised, bundle: bundle, locale: locale)
        #expect(settings.contains("Codex") && settings.contains("80"))
        #expect(ReplayStrings.settings(nil, bundle: bundle) == ReplayStrings.text("workspace.replay.recordedSettings", bundle: bundle))
        #expect(Set([ReplayEntry.Status.unchanged, .changed, .notReplayable].map { ReplayStrings.status($0, bundle: bundle) }).count == 3)
        #expect(ReplayStrings.failed("no such table: decisions", bundle: bundle).contains("no such table: decisions"))
        #expect(ReplayStrings.text("workspace.replay.open", bundle: english) == "Replay run")
        #expect(ReplayStrings.text("workspace.replay.back", bundle: english) == "Back to event")
    }

    // MARK: Captures

    static let views = [
        "workspace-151", "workspace-151-recorded", "workspace-151-loading", "workspace-151-reserve",
        "workspace-151-refused", "workspace-151-legacy", "workspace-151-none", "workspace-151-returned",
    ]

    @Test func theCapturedStatesAreTheReplaysOwn() throws {
        let state = try workspace()
        // The fixture's log and the inputs the captures add describe the same decisions.
        #expect(DecisionsState(ViewCatalog.recorded151(state)) == state.decisions)
        let recorded = try #require(ViewCatalog.replay151(state, change: nil))
        #expect(recorded.compared == nil && ReplayModel(recorded).changed == 0)
        let reserve = try #require(ViewCatalog.replay151(state, change: raised))
        #expect(reserve.compared == raised && reserve.reserve == 80 && ReplayModel(reserve).changed == 1)
        #expect(ViewCatalog.replay151(state, change: raised, answered: false)?.phase == .loading(raised))
        let refused = try #require(ViewCatalog.replay151(state, change: raised, refusal: ViewCatalog.refusal151))
        #expect(refused.phase == .failed(ViewCatalog.refusal151, raised))
        let legacy = try #require(ViewCatalog.replay151(state, change: nil, origin: "alpha/S-159"))
        #expect(ReplayModel(legacy).notReplayable == 2 && legacy.reserve == nil)
        #expect(ViewCatalog.replay151(state, change: nil, recorded: []).map { ReplayModel($0).rows.isEmpty } == true)
        #expect(ViewCatalog.replay151(CroisquesseinSnapshot(), change: nil) == nil)
    }

    @Test func theWorkspaceCapturesDrawEachStateInBothAppearances() throws {
        let state = try workspace()
        for view in Self.views {
            #expect(ViewCatalog.names.contains(view))
            #expect(!ViewCatalog.mainViews.map(\.name).contains(view))
        }
        var frames: [CaptureBitmap] = []
        for view in Self.views {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(
                    view: view, snapshot: state, appearance: appearance, size: CGSize(width: 1180, height: 900))))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }

    @Test func theCaptureCommandWritesAReplayPairFromTheFixture() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-151-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for appearance in ["light", "dark"] {
            let result = Capture.run(arguments: [
                "--view", "workspace-151-reserve", "--state", workspaceState.path, "--appearance", appearance,
                "--out", out.path, "--size", "1180x900",
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("workspace-151-reserve-\(appearance).png").path))
        }
    }
}
