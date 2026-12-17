import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-141.json")
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func quote(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

private let alpha = "example/alpha"
private let beta = "example/beta"
private let lane = RunScope(repository: alpha, lane: "WORKSPACE")

/// One queue row of the bench's file: a slice of the current version.
private func row(_ id: String, lane: String, repository: String = alpha) -> [String: Any] {
    let number = String(id.split(separator: ".").last ?? "")
    return [
        "id": id, "displayID": number, "title": "Row \(number)", "repository": repository, "class": 2,
        "version": "v1.4.0", "lane": lane, "tier": 2, "landing": "origin/\(number)", "brief": "docs/\(number).md",
        "skill": "do-slice",
    ]
}

/// A queue row for the pure checks.
private func item(_ id: String, lane: String = "WORKSPACE") -> QueueItem {
    QueueItem(id: id, title: "Row \(id)", repository: alpha, itemClass: .slice, version: "v1.4.0", lane: lane,
              landing: "origin/master", displayID: id)
}

/// A ledger whose Codex account resets `codex` seconds from `now` and Claude Code `claude` seconds.
private func ledger(at now: Date, codex: TimeInterval = 600, claude: TimeInterval = 1200) -> LedgerState {
    LedgerState(accounts: [
        .init(provider: .claudeCode, nextReset: now.addingTimeInterval(claude)),
        .init(provider: .codex, nextReset: now.addingTimeInterval(codex)),
    ])
}

/// The service in process over a queue file and both fake CLIs: the isolated harness of
/// WORKSPACE.md. It can be stopped and opened again on the same store, as a relaunched agent is.
private struct RunBench {
    let repo: TempRepo
    let store: Store
    let clock: ManualClock
    let service: RunService
    let client: ServiceClient

    var folder: URL { repo.folder.appendingPathComponent("store") }
    var home: URL { repo.folder.appendingPathComponent("home") }
    var queueFile: URL { repo.folder.appendingPathComponent("queue.json") }

    static func make(rows: [[String: Any]]) async throws -> RunBench {
        let repo = try await TempRepo.make()
        let bin = repo.folder.appendingPathComponent("bin")
        let folder = repo.folder.appendingPathComponent("store")
        let store = try Store(folder: folder)
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for provider in Provider.allCases {
            let executable = provider.executableName
            let fixture = provider == .codex ? "codex-landed" : "claude-landed"
            let stream = repo.folder.appendingPathComponent("\(executable).jsonl")
            let text = try String(contentsOf: Repository.fixture("streams/\(fixture).jsonl"), encoding: .utf8)
                .replacingOccurrences(of: "Outcome: landed", with: "Outcome: built")
            try Data(text.utf8).write(to: stream)
            let script = """
                #!/bin/sh
                export CROISQUESSEIN_FIXTURE=\(quote(stream.path))
                exec \(quote(fixtureBin.appendingPathComponent(executable).path)) "$@"
                """
            let wrapper = bin.appendingPathComponent(executable)
            try Data(script.utf8).write(to: wrapper)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
            let value = CanaryValue("cq-fixture")
            try await store.recordCanaryRender(value, for: provider, at: clock.now - 600)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: clock.now - 300, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
        let bench = try await open(repo: repo, store: store, clock: clock)
        try bench.write(rows)
        let command = quote(fixtureBin.appendingPathComponent("queue").path) + " " + quote(bench.queueFile.path)
        _ = try await bench.client.send(.setCLISearchPath(CLISearchPath(folders: [bin.path])))
        _ = try await bench.client.send(.setWorktreeSettings(WorktreeSettings(root: repo.worktreeRoot.path)))
        _ = try await bench.client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: command)))
        _ = try await bench.client.send(.setCheckout(repository: alpha, folder: repo.clone.path))
        _ = try await bench.client.send(.setCheckout(repository: beta, folder: repo.clone.path))
        _ = try await bench.client.send(.setPromptSettings(PromptSettings(templates: [.slice: "Work on {id}: {title}."])))
        await bench.service.liveState().settled()
        return bench
    }

    private static func open(repo: TempRepo, store: Store, clock: ManualClock) async throws -> RunBench {
        let service = RunService(
            folder: repo.folder.appendingPathComponent("store"), clock: clock,
            home: repo.folder.appendingPathComponent("home"), checkoutGit: repo.git)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()
        return RunBench(repo: repo, store: store, clock: clock, service: service, client: client)
    }

    /// The agent relaunched on the same store: the old service stops and a new one starts.
    func restart() async throws -> RunBench {
        await client.disconnect()
        await service.stop()
        let bench = try await Self.open(repo: repo, store: store, clock: clock)
        await bench.service.liveState().settled()
        return bench
    }

    /// Replaces the queue file's rows; the run reads them again at its next boundary.
    func write(_ rows: [[String: Any]]) throws {
        let queue: [String: Any] = ["format": 1, "currentVersion": "v1.4.0", "items": rows]
        try JSONSerialization.data(withJSONObject: queue, options: [.sortedKeys]).write(to: queueFile)
    }

    /// A run control on this service that has read its state, with `ledger`'s resets.
    @MainActor func control(_ ledger: LedgerState) async throws -> RunControlModel {
        let control = RunControlModel(client: client, clock: clock)
        control.observe(try await client.state().hostedRun, ledger: ledger)
        return control
    }

    /// Nothing a run did to `item`: no worktree, outcome, lease or decision names it.
    func expectUntouched(_ item: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        #expect(try await store.worktrees().allSatisfy { $0.item != item }, "\(item)", sourceLocation: sourceLocation)
        #expect(try await store.outcomes(item: item).isEmpty, "\(item)", sourceLocation: sourceLocation)
        #expect(try await store.liveLeases().allSatisfy { $0.item != item }, "\(item)", sourceLocation: sourceLocation)
        #expect(try await store.decisions().allSatisfy { $0.item != item }, "\(item)", sourceLocation: sourceLocation)
    }
}

/// S-141: a reviewed selection can be scheduled at a reset with its mode and bound. The schedule
/// keeps the selection through a relaunch until it is cancelled or starts; at the reset the bound
/// and selection are checked again and the run takes only what the selection then holds. The
/// menu's unattended start reuses the same reviewed settings.
@Suite(.serialized) @MainActor struct Workspace141Tests {
    // MARK: Done when

    @Test func aStartScheduledAtResetKeepsItsReviewedScopeThroughARelaunchUntilItRuns() async throws {
        // BOARD's row ranks first: a run that widened would take it.
        let bench = try await RunBench.make(rows: [
            row("alpha.S-12", lane: "BOARD"), row("alpha.S-141", lane: "WORKSPACE"),
            row("beta.B-26", lane: "CHART", repository: beta),
        ])
        let resets = ledger(at: bench.clock.now)
        let control = try await bench.control(resets)
        control.mode = .unattended
        control.itemCount = 5
        let snapshot = try await bench.client.snapshot()
        await control.review(lane, in: snapshot.queue, unavailable: ProjectsView.unavailable(in: snapshot))
        #expect(control.reviewResets.map(\.provider) == [.codex, .claudeCode])
        let reset = try #require(control.reviewResets.first)
        await control.scheduleReviewed(at: reset)
        #expect(control.problem == nil && control.review == nil)
        let request = RunRequest(mode: .unattended, bound: .items(5), scope: lane)
        let schedule = try #require(control.pending)
        #expect(schedule.request == request && schedule.reset == reset)
        #expect(control.reviewed == request)
        #expect(try await bench.store.liveLeases().isEmpty)
        #expect(try await bench.store.worktrees().isEmpty)

        // Relaunched, the agent holds the same schedule and reviewed run, and a new window reads them.
        let relaunched = try await bench.restart()
        let reopened = try await relaunched.control(resets)
        #expect(reopened.pending == schedule)
        #expect(reopened.reviewed == request)
        #expect(reopened.mode == .unattended && reopened.bound == .items(5))
        #expect(!reopened.canStartUnattended && !reopened.canStart)

        // Before the reset the selection's row goes and a new one arrives; the other lanes stay ready.
        try relaunched.write([
            row("alpha.S-12", lane: "BOARD"), row("alpha.S-142", lane: "WORKSPACE"),
            row("beta.B-26", lane: "CHART", repository: beta),
        ])
        relaunched.clock.advance(by: .seconds(599))
        #expect(try await relaunched.client.state().hostedRun?.pending == schedule)
        relaunched.clock.advance(to: reset.at)
        await relaunched.service.waitForRun()
        let finished = try #require(try await relaunched.client.state().hostedRun)
        #expect(finished.pending == nil)
        #expect(finished.request == request)
        #expect(finished.items.map(\.item) == ["alpha.S-142"])
        #expect(finished.stop?.kind == .nothingEligible)
        #expect(finished.stop?.reason.hasPrefix("nothing eligible in the selected work (example/alpha, lane WORKSPACE)") == true)
        try await relaunched.expectUntouched("alpha.S-12")
        try await relaunched.expectUntouched("beta.B-26")
        try await relaunched.expectUntouched("alpha.S-141")
        let history = try await RunScheduler(store: relaunched.store).history()
        #expect(history.map(\.kind) == [.scheduled, .started])
        #expect(history.last?.schedule == schedule && history.last?.at == reset.at)
        await relaunched.service.stop()
    }

    // MARK: Cancel and the menu

    @Test func cancellingBeforeTheResetLaunchesNothingAndTheMenuStartReusesTheReview() async throws {
        let bench = try await RunBench.make(rows: [
            row("alpha.S-12", lane: "BOARD"), row("alpha.S-141", lane: "WORKSPACE"), row("alpha.S-142", lane: "WORKSPACE"),
        ])
        let control = try await bench.control(ledger(at: bench.clock.now))
        // Before anything is reviewed the menu's start is the whole queue, as it always was.
        #expect(control.reviewed == nil)
        #expect(control.unattendedRequest == RunRequest(mode: .unattended, bound: .items(1)))
        control.mode = .unattended
        let snapshot = try await bench.client.snapshot()
        await control.review(lane, in: snapshot.queue)
        let reset = try #require(control.reviewResets.first)
        await control.scheduleReviewed(at: reset)
        let schedule = try #require(control.pending)
        #expect(!control.canStartUnattended)

        await control.cancel()
        #expect(control.problem == nil && control.pending == nil)
        bench.clock.advance(to: reset.at.addingTimeInterval(60))
        let idle = try #require(try await bench.client.state().hostedRun)
        #expect(idle.run == nil && idle.pending == nil && !idle.running)
        for id in ["alpha.S-12", "alpha.S-141", "alpha.S-142"] { try await bench.expectUntouched(id) }
        let history = try await RunScheduler(store: bench.store).history()
        #expect(history.map(\.kind) == [.scheduled, .cancelled])
        #expect(history.last?.schedule == schedule)

        // The menu's unattended start sends the reviewed selection and bound, never the whole queue.
        let reviewed = RunRequest(mode: .unattended, bound: .items(1), scope: lane)
        #expect(control.reviewed == reviewed && control.unattendedRequest == reviewed)
        control.itemCount = 4
        #expect(control.unattendedRequest == reviewed)
        let menu = MenuBarContent(accounts: AccountsState(), clis: [], service: .connecting, runControl: control) { _, _ in }
        #expect(control.canStartUnattended)
        await menu.startUnattended()
        #expect(control.problem == nil && control.mode == .unattended)
        await bench.service.waitForRun()
        let finished = try #require(try await bench.client.state().hostedRun)
        #expect(finished.request == reviewed)
        #expect(finished.items.map(\.item) == ["alpha.S-141"])
        #expect(finished.stop?.kind == .bound)
        try await bench.expectUntouched("alpha.S-12")
        try await bench.expectUntouched("alpha.S-142")
        await bench.service.stop()
    }

    // MARK: Ask, defer and bounds

    @Test func askAndDeferKeepTheirCountOrDeadlineAndInvalidBoundsAreRefused() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let queue = QueueState(items: [item("a"), item("b", lane: "BOARD")], currentVersion: "v1.4.0")
        let english = try localisation("en")
        let cases: [(RunControlState, RunRequest, String)] = [
            (RunControlState(mode: .attended, itemCount: 3),
             RunRequest(mode: .attended, bound: .items(3), scope: lane),
             "Questions: asked here, and the run waits for your answer"),
            (RunControlState(mode: .attended, boundKind: .until, deadline: now.addingTimeInterval(900)),
             RunRequest(mode: .attended, bound: .until(now.addingTimeInterval(900)), scope: lane),
             "Questions: asked here, and the run waits for your answer"),
            (RunControlState(mode: .unattended, itemCount: 2),
             RunRequest(mode: .unattended, bound: .items(2), scope: lane),
             "Questions: deferred to Decisions as rulings, and the run carries on"),
            (RunControlState(mode: .unattended, boundKind: .until, deadline: now.addingTimeInterval(1500)),
             RunRequest(mode: .unattended, bound: .until(now.addingTimeInterval(1500)), scope: lane),
             "Questions: deferred to Decisions as rulings, and the run carries on"),
        ]
        for (state, request, question) in cases {
            let control = RunControlModel(capture: state, now: now, ledger: ledger(at: now))
            await control.review(lane, in: queue)
            #expect(control.canStartReviewed, "\(request)")
            #expect(control.reviewRequest == request)
            let review = try #require(control.review)
            let model = RunScopeReviewModel(review: review, mode: control.reviewMode, bound: control.bound, bundle: english)
            #expect(model.questions == question)
            #expect(model.stopsAlso == "Also stops after two escalations in a row, a landing failing twice, a hard ask, "
                + "no account and no known reset, or your stop")
            // A deadline before a reset hides that reset: the run could not start there.
            let offered = control.reviewResets.map(\.provider)
            switch request.bound {
            case .items(let count):
                #expect(offered == [.codex, .claudeCode])
                #expect(model.stopRule == "Stops after \(count) items, or when this selection has nothing left")
            case .until(let end):
                #expect(offered == (end > now.addingTimeInterval(1200) ? [.codex, .claudeCode] : [.codex]))
                #expect(model.stopRule.hasPrefix("Starts nothing after ")
                    && model.stopRule.hasSuffix(", and stops when this selection has nothing left"))
            }
        }

        // No items, a passed end and Manual each start and schedule nothing.
        for state in [RunControlState(mode: .unattended, itemCount: 0),
                      RunControlState(mode: .attended, boundKind: .until, deadline: now.addingTimeInterval(-1)),
                      RunControlState(mode: .manual, itemCount: 2)] {
            let control = RunControlModel(capture: state, now: now, ledger: ledger(at: now))
            await control.review(lane, in: queue)
            #expect(!control.canStartReviewed, "\(state)")
            #expect(control.boundValid == (state.mode == .manual), "\(state)")
        }
        let past = RunControlModel(capture: RunControlState(mode: .unattended, boundKind: .until,
                                                            deadline: now.addingTimeInterval(-1)),
                                   now: now, ledger: ledger(at: now))
        #expect(past.reviewResets.isEmpty)

        // The scheduler refuses them too, and a selection that cannot run, before storing anything.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualClock(now: now)
        let store = try Store(folder: folder)
        let scheduler = RunScheduler(store: store, clock: clock)
        let reset = RunReset(provider: .codex, at: now.addingTimeInterval(600))
        await #expect(throws: RunScheduler.Refusal.invalidBound) {
            try await scheduler.schedule(RunRequest(mode: .unattended, bound: .items(0), scope: lane), at: reset)
        }
        await #expect(throws: RunScheduler.Refusal.invalidBound) {
            try await scheduler.schedule(RunRequest(mode: .attended, bound: .until(reset.at), scope: lane), at: reset)
        }
        let noWorkers = RunScope(repository: alpha, lane: "WORKSPACE", workerLimit: 0)
        await #expect(throws: RunScheduler.Refusal.invalidScope("a selected run allows at least 1 worker")) {
            try await scheduler.schedule(RunRequest(mode: .attended, bound: .items(1), scope: noWorkers), at: reset)
        }
        await #expect(throws: RunScheduler.Refusal.invalidScope("a selected run names its project")) {
            try await scheduler.start(RunRequest(mode: .attended, bound: .items(1), scope: RunScope(repository: " ")))
        }
        #expect(try await scheduler.pending() == nil)
        #expect(try await scheduler.history().isEmpty)

        // Each mode and bound comes back from the store with its selection at the reset.
        for (_, request, _) in cases {
            let schedule = try await scheduler.schedule(request, at: reset)
            #expect(try await RunScheduler(store: try Store(folder: folder), clock: clock).pending()?.request == request)
            _ = try await scheduler.cancel(schedule)
        }

        // A stored schedule whose selection no longer passes is refused at its reset; nothing starts.
        let stale = ScheduledRun(id: UUID(), request: RunRequest(mode: .unattended, bound: .items(1), scope: noWorkers),
                                 reset: reset)
        try await store.setSetting(String(decoding: JSONEncoder().encode(stale), as: UTF8.self), for: "runControl.pending")
        clock.advance(to: reset.at)
        let event = try #require(try await scheduler.waitForStart(stale))
        #expect(event.kind == .refused && event.request.scope == noWorkers)
        #expect(try await scheduler.pending() == nil)
    }

    @Test func aRefusedOrUnreadableReviewNeverCostsTheSchedule() async throws {
        let bench = try await RunBench.make(rows: [row("alpha.S-141", lane: "WORKSPACE")])
        let reset = RunReset(provider: .codex, at: bench.clock.now.addingTimeInterval(600))
        let refused = RunRequest(mode: .unattended, bound: .items(1), scope: RunScope(repository: alpha, workerLimit: 0))
        await #expect(throws: ServiceConnectionError.refused("a selected run allows at least 1 worker")) {
            try await bench.client.send(.runControl(.schedule(refused, at: reset), requestID: UUID()))
        }
        #expect(try await bench.client.state().hostedRun?.reviewed == nil)
        // A whole-queue schedule is not a review: it leaves the reviewed run alone.
        let whole = RunRequest(mode: .unattended, bound: .items(1))
        let scheduled = try await bench.client.send(.runControl(.schedule(whole, at: reset), requestID: UUID()))
        #expect(scheduled.hostedRun?.reviewed == nil)
        let schedule = try #require(scheduled.hostedRun?.pending)

        // A stored review that cannot be read is reported on relaunch; the schedule stays armed.
        try await bench.store.setSetting("{not json", for: Store.reviewedRunKey)
        let relaunched = try await bench.restart()
        let state = try #require(try await relaunched.client.state().hostedRun)
        #expect(state.pending == schedule && state.reviewed == nil)
        #expect(state.problem?.hasPrefix("could not read the reviewed run") == true)
        _ = try await relaunched.client.send(.runControl(.cancelSchedule(schedule.id), requestID: UUID()))
        await relaunched.service.stop()
    }

    // MARK: Labels

    @Test func reviewScheduleAndMenuLabelsReadInEveryLanguage() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let utc = try #require(TimeZone(identifier: "UTC"))
        let review = RunReview(queue: QueueState(items: [item("a")], currentVersion: "v1.4.0"), scope: lane, poolLimit: 2)
        let reset = RunReset(provider: .codex, at: now.addingTimeInterval(600))
        let english = try localisation("en")
        func model(_ mode: RunMode, _ bundle: Bundle, _ locale: String) -> RunScopeReviewModel {
            RunScopeReviewModel(review: review, mode: mode, bound: .items(3), bundle: bundle,
                                locale: Locale(identifier: locale), timeZone: utc)
        }
        let en = model(.attended, english, "en")
        let enDefer = model(.unattended, english, "en")
        #expect(en.resets(0) == "No reset the bound allows")
        #expect(en.resets(1) == "Start at 1 reset")
        #expect(en.resets(2) == "Start at one of 2 resets")
        let when = reset.at.formatted(
            Date.FormatStyle(locale: Locale(identifier: "en"), timeZone: utc).day().month(.abbreviated).hour().minute())
        #expect(en.reset(reset) == "When Codex resets, \(when)")
        #expect(en.manualNote == "Manual starts nothing by itself: dispatch one item at a time from the queue")
        #expect(en.invalidBound == "Choose a positive count or a later end time.")
        #expect(RunScopeReviewModel.scopeLine(lane, bundle: english) == "Project: alpha, Lane: WORKSPACE")
        let request = RunRequest(mode: .unattended, bound: .items(3), scope: lane)
        #expect(RunScopeReviewModel.reviewedLine(request, bundle: english)
            == "Reviewed: Project: alpha, Lane: WORKSPACE · 3 items")
        #expect(RunScopeReviewModel.reviewedLine(RunRequest(mode: .unattended, bound: .items(1)), bundle: english) == nil)
        #expect(RunScopeReviewModel.reviewedLine(nil, bundle: english) == nil)
        let spoken = RunIndicator.spoken(.scheduled(reset), scope: RunScopeReviewModel.scopeLine(lane, bundle: english),
                                         bundle: english, locale: Locale(identifier: "en"), timeZone: utc)
        #expect(spoken.contains("Project: alpha, Lane: WORKSPACE") && spoken.contains("Jan"))
        #expect(RunIndicator.spoken(.scheduled(reset), scope: nil, bundle: english, timeZone: utc)
            == WorkspaceStrings.openSessions(WorkspaceStrings.run(.scheduled(reset), bundle: english, timeZone: utc),
                                             bundle: english))

        for locale in ["es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            let ask = model(.attended, bundle, locale)
            let deferring = model(.unattended, bundle, locale)
            #expect(ask.questions != en.questions && deferring.questions != enDefer.questions, "\(locale)")
            #expect(ask.questions != deferring.questions, "\(locale)")
            #expect(ask.stopsAlso != en.stopsAlso && ask.manualNote != en.manualNote, "\(locale)")
            #expect(ask.invalidBound != en.invalidBound, "\(locale)")
            #expect(ask.resets(0) != en.resets(0) && ask.resets(0).allSatisfy { !$0.isNumber }, "\(locale)")
            #expect(ask.resets(1).contains("1") && ask.resets(2).contains("2"), "\(locale)")
            #expect(ask.resets(1) != en.resets(1) && ask.resets(2) != en.resets(2), "\(locale)")
            #expect(ask.reset(reset).contains("Codex") && ask.reset(reset) != en.reset(reset), "\(locale)")
            let line = try #require(RunScopeReviewModel.reviewedLine(request, bundle: bundle))
            #expect(line.contains("alpha") && line.contains("WORKSPACE") && line.contains("3"), "\(locale)")
            #expect(line != RunScopeReviewModel.reviewedLine(request, bundle: english), "\(locale)")
            let spokenHere = RunIndicator.spoken(.scheduled(reset), scope: RunScopeReviewModel.scopeLine(lane, bundle: bundle),
                                                 bundle: bundle, locale: Locale(identifier: locale), timeZone: utc)
            #expect(spokenHere.contains("WORKSPACE") && spokenHere != spoken, "\(locale)")
            for key in WorkspaceStrings.scheduleKeys where key != "workspace.runReview.resets" {
                let text = WorkspaceStrings.text(key, bundle: bundle)
                #expect(text != key && text != WorkspaceStrings.text(key, bundle: english), "\(locale) \(key)")
            }
        }
    }

    // MARK: Captures

    @Test func everyDesignedStateDrawsItsOwnFrameInBothAppearances() throws {
        let state = try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
        #expect(state.runControl?.pending?.request.scope == lane)
        #expect(state.hostedRun?.reviewed?.scope == lane)
        let views = ["workspace-141", "workspace-141-deadline", "workspace-141-no-reset", "workspace-141-invalid",
                     "workspace-141-manual", "workspace-141-scheduled", "workspace-141-menu"]
        var frames: [CaptureBitmap] = []
        for view in views {
            #expect(ViewCatalog.entry(named: view) != nil, "\(view)")
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(
                    view: view, snapshot: state, appearance: appearance, size: CGSize(width: 1180, height: 760))))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }
}
