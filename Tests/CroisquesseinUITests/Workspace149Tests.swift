import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let stopsState = Repository.fixture("state/workspace-149.json")
private let run = "run-20261218T110000Z"
private let runawayAttempt = "00000000-0000-4000-8000-000000000381"
private let handoffAttempt = "00000000-0000-4000-8000-000000000391"

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func fixture() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: stopsState))
}

private func stops(_ snapshot: CroisquesseinSnapshot) -> SessionStops {
    SessionStops(snapshot: snapshot, sessions: SessionRunsModel(snapshot: snapshot))
}

private func worker(_ item: String, in snapshot: CroisquesseinSnapshot) throws -> SessionRunsModel.Worker {
    try #require(SessionRunsModel(snapshot: snapshot).workers.first { $0.item == item })
}

private func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

@MainActor private func wait(_ condition: @MainActor () async throws -> Bool) async throws {
    for _ in 0..<250 {
        if try await condition() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("the condition never held")
}

/// The isolated harness of WORKSPACE.md for live workers: the service in process over a temporary
/// repository, with fixture CLIs for both accounts that hold until released, so two workers run at
/// once and a stop reaches a real session, its capture and its lease.
private struct WorkerBench: Sendable {
    static let repository = "example/alpha"

    /// How a fixture worker takes the clean stop's interrupt.
    enum Interrupt: Sendable {
        /// It ends, as both CLIs do. The trap ends the wrapper however the interrupt finds its wait
        /// loop: without it the shell carries on when its `sleep` has just exited, and the stop then
        /// waits on a grace period the bench's clock never lets pass (B-30).
        case ends
        /// It carries on, as the held worker did once under load (B-30), and notes each interrupt
        /// in its home folder, so a test sees the clean stop begin however late it looks (B-32).
        case survives

        func trap(_ executable: String) -> String {
            switch self {
            case .ends: "trap 'trap - INT; kill -INT $$' INT"
            case .survives: "trap ': >> \"$HOME/\(executable)-interrupted\"' INT"
            }
        }
    }

    let repo: TempRepo
    let store: Store
    let clock: ManualClock
    let service: RunService
    let client: ServiceClient

    static func make(interrupt: Interrupt = .ends) async throws -> WorkerBench {
        let repo = try await TempRepo.make()
        let home = repo.folder.appendingPathComponent("home")
        let bin = repo.folder.appendingPathComponent("bin")
        let store = try Store(folder: repo.folder.appendingPathComponent("store"))
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for provider in Provider.allCases {
            let executable = provider.executableName
            let fixture = provider == .codex ? "codex-landed" : "claude-landed"
            let original = try String(contentsOf: Repository.fixture("streams/\(fixture).jsonl"), encoding: .utf8)
            let stream = repo.folder.appendingPathComponent("\(executable).jsonl")
            try Data(original.replacingOccurrences(of: "Outcome: landed", with: "Outcome: built").utf8).write(to: stream)
            let wrapper = bin.appendingPathComponent(executable)
            let script = """
                #!/bin/sh
                \(interrupt.trap(executable))
                if [ "${1:-}" != "--version" ]; then
                    : > "$HOME/\(executable)-held"
                    while [ ! -f "$HOME/release-worker" ]; do
                        /bin/sleep 0.025
                    done
                fi
                export CROISQUESSEIN_FIXTURE=\(quoted(stream.path))
                exec \(quoted(Repository.fixture("bin/\(executable)").standardizedFileURL.path)) "$@"
                """
            try Data(script.utf8).write(to: wrapper)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
            let value = CanaryValue("cq-fixture")
            try await store.recordCanaryRender(value, for: provider, at: clock.now - 600)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: clock.now - 300, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
        let queue = quoted(Repository.fixture("bin/queue").standardizedFileURL.path) + " "
            + quoted(Repository.fixture("queues/unattended.json").standardizedFileURL.path)
        let service = RunService(
            folder: repo.folder.appendingPathComponent("store"), clock: clock, home: home,
            processRunner: SystemProcessRunner(), checkoutGit: repo.git)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        _ = try await client.send(.setCLISearchPath(CLISearchPath(folders: [bin.path])))
        _ = try await client.send(.setWorktreeSettings(WorktreeSettings(root: repo.worktreeRoot.path)))
        _ = try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: queue)))
        _ = try await client.send(.setCheckout(repository: repository, folder: repo.clone.path))
        _ = try await client.send(.setPromptSettings(PromptSettings(templates: [.slice: "Work on {id}: {title}."])))
        await service.start()
        await service.liveState().settled()
        return WorkerBench(repo: repo, store: store, clock: clock, service: service, client: client)
    }

    func release() throws {
        try Data().write(to: repo.folder.appendingPathComponent("home/release-worker"))
    }

    /// Whether `provider`'s worker has set its trap and holds. An interrupt that comes sooner finds
    /// the shell's default and ends the worker, however it was told to take one (B-32).
    func holds(_ provider: Provider) -> Bool { marked(provider, "held") }

    /// Whether a `.survives` worker of `provider` has taken an interrupt.
    func wasInterrupted(_ provider: Provider) -> Bool { marked(provider, "interrupted") }

    private func marked(_ provider: Provider, _ marker: String) -> Bool {
        FileManager.default.fileExists(
            atPath: repo.folder.appendingPathComponent("home/\(provider.executableName)-\(marker)").path)
    }

    /// Runs `body`, then releases the workers and stops the service, whether `body` returned, threw
    /// or was cancelled. A cancellation, such as an overrun time limit, releases the workers at once,
    /// so a start or clean stop waiting on one of them returns and the serialized suite goes on to
    /// its next test instead of holding the run (B-30).
    @MainActor func run(_ body: @MainActor () async throws -> Void) async throws {
        let outcome: Result<Void, any Error>
        do {
            try await withTaskCancellationHandler(operation: body, onCancel: { try? release() })
            outcome = .success(())
        } catch {
            outcome = .failure(error)
        }
        try? release()
        await service.stop()
        try outcome.get()
    }

    func start(_ item: String, on account: Provider) async throws {
        let answer = try await client.work(.drop(item: item, repository: Self.repository, account: account))
        guard case .started = answer else { throw RunHostError("could not start \(item): \(answer)") }
    }

    /// The snapshot once exactly `items` run.
    func snapshot(running items: Set<String>) async throws -> CroisquesseinSnapshot {
        for _ in 0..<250 {
            let snapshot = try await client.snapshot()
            if Set(snapshot.sessions.running.map(\.item)) == items { return snapshot }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw RunHostError("the running sessions never became \(items.sorted())")
    }
}

/// Returns once `condition` holds, read every 20 ms. It has no wall-clock bound of its own, which a
/// loaded machine can outrun (B-32): the test's time limit bounds it, and the cancellation of an
/// overrun ends the wait by throwing `CancellationError`.
@MainActor private func until(_ condition: @MainActor () async throws -> Bool) async throws {
    while try await !condition() {
        try await Task.sleep(for: .milliseconds(20))
    }
}

/// Raised once, from another task.
private actor Flag {
    private(set) var raised = false
    func raise() { raised = true }
}

/// What the window's Stop cleanly reports back, in order.
private actor Failures {
    private(set) var reported: [String?] = []
    func add(_ failure: String?) { reported.append(failure) }
}

/// Records which stop a Sessions row asked for: by execution, or, for a double without one, by item.
private actor RecordingStops: SessionActions {
    private(set) var stops: [String] = []
    func stopCleanly(item: String, provider: Provider) async { stops.append("item \(item) on \(provider.rawValue)") }
    func stopCleanly(execution: String, item: String, provider: Provider) async { stops.append("execution \(execution)") }
}

/// A double with only the item stop, as the engine's own actions have.
private actor ItemOnlyStops: SessionActions {
    private(set) var stops: [String] = []
    func stopCleanly(item: String, provider: Provider) async { stops.append("\(item) on \(provider.rawValue)") }
}

/// A run whose current work holds until it is released or stopped now, then yields what follows it
/// (`after`, such as the checkpoint where the next item would be admitted), then stops with the
/// maintainer's reason. It records each stop it is asked for.
private actor HeldExecution: HostedRunExecution {
    private var gate: CheckedContinuation<Void, Never>?
    private var held = true
    private var after: [RunStep]
    private(set) var stopRequests: [Bool] = []
    private(set) var answered: [RunCheckpoint.Answer] = []
    private let at: Date

    init(after: [RunStep] = [], at: Date) {
        self.after = after
        self.at = at
    }

    /// Holds until the work is released, stopped now or its task is cancelled.
    func next() async throws -> RunStep {
        if held {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    gate = continuation
                    if Task.isCancelled { finishCurrent() }
                }
            } onCancel: {
                Task { await self.finishCurrent() }
            }
        }
        if !after.isEmpty { return after.removeFirst() }
        return .stopped(RunStop(kind: .maintainer, reason: "the maintainer stopped the run", at: at, taken: 1))
    }

    @discardableResult func answer(_ answer: RunCheckpoint.Answer, at number: Int) async -> Bool {
        answered.append(answer)
        return true
    }

    func requestStop(now: Bool) async {
        stopRequests.append(now)
        if now { finishCurrent() }
    }

    /// The current work is done.
    func finishCurrent() {
        held = false
        gate?.resume()
        gate = nil
    }

    var waiting: Bool { gate != nil }
    var digests: [Inbox.Digest] { [] }
}

/// The service's own `RunHost` on a fresh store, driving a held execution in place of the engine.
private struct RunBench {
    let folder: URL
    let host: RunHost
    let execution: HeldExecution

    init(_ execution: HeldExecution) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-149-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = try Store(folder: folder.appendingPathComponent("store", isDirectory: true))
        self.execution = execution
        host = RunHost(store: store, clock: ManualClock(), acquireAssertion: { { } }) { _, _ in execution }
    }

    /// The fixture's two workers under the hosted run as the host reports it now.
    func snapshot() async throws -> CroisquesseinSnapshot {
        var snapshot = try fixture()
        let hosted = await host.read()
        snapshot.hostedRun = hosted
        snapshot.sessions.sessions = snapshot.sessions.sessions.map {
            var session = $0
            session.run = hosted.run
            return session
        }
        return snapshot
    }

    func close() async {
        await host.finish()
        try? FileManager.default.removeItem(at: folder)
    }
}

@MainActor @Suite(.serialized) struct Workspace149Tests {
    // MARK: One worker, by its execution

    @Test(.timeLimit(.minutes(2)))
    func aCleanStopEndsOneExecutionAndNeverItsPeerOrALaterReplacement() async throws {
        let bench = try await WorkerBench.make()
        try await bench.run { try await aCleanStopEndsOneExecution(on: bench) }
    }

    private func aCleanStopEndsOneExecution(on bench: WorkerBench) async throws {
        try await bench.start("S-901", on: .claudeCode)
        try await bench.start("S-902", on: .codex)
        let both = try await bench.snapshot(running: ["S-901", "S-902"])
        let target = try worker("S-902", in: both)
        let peer = try worker("S-901", in: both)
        let failures = Failures()
        let window = ServiceSessionActions(client: bench.client) { await failures.add($0) }

        // The window's Stop cleanly names the row's execution, and the clean stop runs on it alone.
        await SessionsViewModel.stop(target.current.row, with: window)
        let reported = await failures.reported
        #expect(reported == [nil], "\(reported)")
        #expect(try await bench.store.sessions(item: "S-902").map(\.exit) == [.killed])
        #expect(try await bench.store.liveLease(item: "S-902", repository: WorkerBench.repository) == nil)
        let after = try await bench.snapshot(running: ["S-901"])
        #expect(try await bench.store.liveLease(item: "S-901", repository: WorkerBench.repository) != nil)
        // The peer keeps its own stop, under the same identity it was shown with.
        let stillRunning = try worker("S-901", in: after)
        #expect(stillRunning.id == peer.id)
        #expect(SessionStops.choice(for: stillRunning) == .worker(execution: peer.id, item: "S-901", provider: .claudeCode))

        // A later execution of the same item on the same account has another identity; a stop read
        // from the old row is refused and leaves the replacement running.
        bench.clock.advance(by: .seconds(90))
        try await bench.start("S-902", on: .codex)
        let replaced = try await bench.snapshot(running: ["S-901", "S-902"])
        let replacement = try worker("S-902", in: replaced)
        #expect(replacement.id != target.id)
        await window.stopCleanly(execution: target.id, item: "S-902", provider: .codex)
        #expect(await failures.reported.last??.contains("no longer running") == true)
        // A repeat of one request answers from the first and stops nothing more.
        let request = UUID()
        for _ in 0..<2 {
            await #expect(throws: ServiceConnectionError.refused("that session is no longer running")) {
                try await bench.client.send(.stopExecution(target.id, requestID: request))
            }
        }
        _ = try await bench.snapshot(running: ["S-901", "S-902"])
        #expect(try await bench.store.sessions(item: "S-902").count == 1)
    }

    @Test func sessionsAsksForTheRowsExecutionAndAnEngineWithoutOneStopsTheItem() async throws {
        let snapshot = try fixture()
        let row = try worker("alpha/S-42", in: snapshot).current.row
        let recording = RecordingStops()
        await SessionsViewModel.stop(row, with: recording)
        #expect(await recording.stops == ["execution \(row.id)"])
        let itemOnly = ItemOnlyStops()
        await SessionsViewModel.stop(row, with: itemOnly)
        #expect(await itemOnly.stops == ["alpha/S-42 on codex"])
        // An ended worker offers no stop and asks for none.
        let ended = try worker("alpha/S-42", in: ViewCatalog.stoppedWorker149(snapshot))
        #expect(SessionStops.choice(for: ended) == nil)
        await SessionsViewModel.stop(ended.current.row, with: recording)
        #expect(await recording.stops.count == 1)
    }

    // MARK: Pause leaves existing work alone

    @Test(.timeLimit(.minutes(2)))
    func pausingNewWorkLeavesTheRunningWorkerAndBarsTheNext() async throws {
        let bench = try await WorkerBench.make()
        try await bench.run { try await pausingLeavesTheRunningWorker(on: bench) }
    }

    private func pausingLeavesTheRunningWorker(on bench: WorkerBench) async throws {
        try await bench.start("S-901", on: .codex)
        let running = try await bench.snapshot(running: ["S-901"])
        let before = stops(running)
        #expect(before.pauseChoice == .pause && !before.paused)
        #expect(Set(before.pause.providers) == [.claudeCode, .codex])

        // Pause new work presses every account's pause, as the menu's Pause all does.
        for provider in before.pause.providers {
            _ = try await bench.client.send(.setPaused(provider, paused: true))
        }
        let paused = try await bench.snapshot(running: ["S-901"])
        #expect(try await bench.store.liveLease(item: "S-901", repository: WorkerBench.repository) != nil)
        let after = stops(paused)
        #expect(after.paused && after.pauseChoice == .resume)
        let next = try await bench.client.work(.drop(item: "S-902", repository: WorkerBench.repository, account: .claudeCode))
        if case .started = next { Issue.record("a paused account took new work") }
        _ = try await bench.snapshot(running: ["S-901"])
    }

    // MARK: A cancelled test returns (B-30)

    @Test(.timeLimit(.minutes(1)))
    func aCancelledCleanStopReleasesItsWorkerAndReturnsInsteadOfHoldingTheSuite() async throws {
        // The worker carries on after the interrupt, and the bench's clock never lets the stop's grace
        // period pass, so only the cancellation can end this stop: as an overrun time limit must.
        let bench = try await WorkerBench.make(interrupt: .survives)
        _ = try await bench.client.send(.setStopSettings(StopSettings(gracePeriod: 17)))
        let failures = Failures()
        let stopping = Task { @MainActor in
            try await bench.run {
                try await bench.start("S-901", on: .codex)
                let row = try worker("S-901", in: try await bench.snapshot(running: ["S-901"])).current.row
                // A running row can come before the worker's shell has set its trap, and an interrupt
                // then ends the worker, so the stop never waits on it (B-32): stop once it holds.
                try await until { bench.holds(.codex) }
                await SessionsViewModel.stop(
                    row, with: ServiceSessionActions(client: bench.client) { await failures.add($0) })
            }
        }
        let ended = Flag()
        Task { _ = await stopping.result; await ended.raise() }
        // What the stop and its worker had done, for an issue that says why.
        let state: @MainActor () async -> String = {
            let outcome: String
            if await ended.raised {
                switch await stopping.result {
                case .success: outcome = "returned"
                case .failure(let error): outcome = "threw \(error)"
                }
            } else {
                outcome = "still running"
            }
            let reported = await failures.reported.map { $0 ?? "none" }
            let exits = ((try? await bench.store.sessions(item: "S-901")) ?? []).map { "\($0.exit)" }
            return "the stop \(outcome); failures reported \(reported); worker held \(bench.holds(.codex)), "
                + "interrupted \(bench.wasInterrupted(.codex)); \(bench.clock.sleeperCount) asleep on the clock; "
                + "session exits \(exits)"
        }
        // Cancel once the clean stop has interrupted the worker and sleeps out its grace period. Both
        // signals stay set once given, so a loaded machine reaches them late but cannot miss them;
        // only the time limit bounds the wait, and an overrun cancels the stop with the test (B-32).
        do {
            try await until {
                if bench.wasInterrupted(.codex), bench.clock.sleeperCount > 0 { return true }
                return await ended.raised
            }
        } catch {
            Issue.record(Comment(rawValue: "the clean stop never began: \(await state())"))
            stopping.cancel()
            _ = await stopping.result
            throw error
        }
        if await ended.raised {
            Issue.record(Comment(rawValue: "the stop ended without the clean stop beginning: \(await state())"))
            return
        }
        stopping.cancel()
        // The cancelled stop returns. Were it to wait on its worker instead, as before B-30, the time
        // limit ends the test: say so, then release the worker so the suite is never held.
        do {
            try await until { await ended.raised }
        } catch {
            let state = await state()
            Issue.record(Comment(rawValue: "when the time limit cancelled the test, the stop still waited on its worker: \(state)"))
            try? bench.release()
            _ = await stopping.result
            throw error
        }
        #expect(try await bench.store.sessions(item: "S-901").count == 1)
    }

    // MARK: The run's stops

    @Test(.timeLimit(.minutes(1)))
    func stopAfterCurrentKeepsTheWorkAndStopNowSignalsItThenTheRunSaysWhy() async throws {
        let execution = HeldExecution(at: Date(timeIntervalSince1970: 1_800_000_000))
        let bench = try RunBench(execution)
        defer { Task { await bench.close() } }
        #expect(await bench.host.perform(.start(RunRequest(mode: .unattended, bound: .items(3))), requestID: UUID()) == nil)
        try await wait { await execution.waiting }
        let started = try await bench.snapshot()
        let name = try #require(started.hostedRun?.run)
        #expect(stops(started).runChoices == [.afterCurrent(run: name), .now(run: name)])
        #expect(stops(started).run?.running == 2)

        // A stop for any other run changes nothing.
        #expect(await bench.host.perform(.stop(run: "run-other", now: true), requestID: UUID()) != nil)
        #expect(await execution.stopRequests.isEmpty)

        // After current: the work under way carries on, and only Stop now is left to offer.
        #expect(await bench.host.perform(.stop(run: name, now: false), requestID: UUID()) == nil)
        #expect(await execution.stopRequests == [false])
        let stopping = try await bench.snapshot()
        #expect(stopping.hostedRun?.running == true && stopping.hostedRun?.stopRequest == .afterCurrent)
        #expect(await execution.waiting)
        #expect(stops(stopping).runChoices == [.now(run: name)])
        #expect(stops(stopping).run?.request == .afterCurrent)

        // Now: the work under way is signalled and the run ends with its reason.
        #expect(await bench.host.perform(.stop(run: name, now: true), requestID: UUID()) == nil)
        #expect(await execution.stopRequests == [false, true])
        try await wait { await !bench.host.read().running }
        let ended = try await bench.snapshot()
        #expect(ended.hostedRun?.stopRequest == .now)
        #expect(ended.hostedRun?.stop?.reason == "the maintainer stopped the run")
        let shown = try #require(stops(ended).ended)
        #expect(shown == .init(run: name, request: .now, reason: "the maintainer stopped the run"))
        #expect(stops(ended).runChoices.isEmpty && stops(ended).run == nil)
        let english = try localisation("en")
        #expect(SessionStopsStrings.ended(shown, bundle: english) == "Stopped now: the maintainer stopped the run")

        // A new run starts with no stop asked of it.
        #expect(await bench.host.perform(.start(RunRequest(mode: .unattended, bound: .items(1))), requestID: UUID()) == nil)
        #expect(await bench.host.read().stopRequest == nil)
        await execution.finishCurrent()
    }

    @Test(.timeLimit(.minutes(1)))
    func stopAfterCurrentRefusesTheNextAdmissionWithoutWaitingOnIt() async throws {
        let digest = MilestoneDigest(taken: 1, sinceGate: 1, intervalReached: true, decisions: [], awaitingAcceptance: [])
        let execution = HeldExecution(
            after: [.checkpoint(RunCheckpoint(number: 1, content: .digest(digest)))],
            at: Date(timeIntervalSince1970: 1_800_000_000))
        let bench = try RunBench(execution)
        defer { Task { await bench.close() } }
        #expect(await bench.host.perform(.start(RunRequest(mode: .attended, bound: .items(3))), requestID: UUID()) == nil)
        try await wait { await execution.waiting }
        let name = try #require(await bench.host.read().run)
        #expect(await bench.host.perform(.stop(run: name, now: false), requestID: UUID()) == nil)

        // The current item finishes; the next admission point is answered Stop at once, never
        // opened as a review, and the run ends after current.
        await execution.finishCurrent()
        try await wait { await !bench.host.read().running }
        #expect(await execution.answered == [.stop])
        #expect(await bench.host.openReview() == nil)
        #expect(await execution.stopRequests == [false])
        let ended = await bench.host.read()
        #expect(ended.stopRequest == .afterCurrent)
        let english = try localisation("en")
        var endedSnapshot = try fixture()
        endedSnapshot.hostedRun = ended
        let shown = try #require(stops(endedSnapshot).ended)
        #expect(SessionStopsStrings.ended(shown, bundle: english)
            == "Stopped after current work: the maintainer stopped the run")
    }

    @Test func aRunStopConfirmedForOneRunIsRefusedOnceThatRunIsNoLongerCurrent() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-149-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualClock()
        let service = RunService(folder: folder, clock: clock, keepAwake: { {} })
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        try await client.send(.setCLISearchPath(CLISearchPath(folders: [])))
        await service.start()
        let model = RunControlModel(client: client, clock: clock)
        // The confirmation named a run the service is not running: it is refused, and said so.
        await model.stop(run: "run-stale", now: true)
        #expect(model.problem == "the background service refused the request: run-stale is no longer running")
        #expect(model.active?.stopping != true)
        await service.stop()
    }

    // MARK: Two workers, one stop each, and the run's apart

    @Test func twoWorkersEachOfferTheirOwnStopBesideTheRunsAndThePause() throws {
        let snapshot = try fixture()
        let model = SessionRunsModel(snapshot: snapshot)
        let stops = SessionStops(snapshot: snapshot, sessions: model)
        #expect(stops.run == .init(run: run, running: 2, request: nil))
        #expect(stops.runChoices == [.afterCurrent(run: run), .now(run: run)])
        #expect(stops.pauseChoice == .pause && stops.running == 2 && !stops.isEmpty)
        let choices = model.workers.compactMap(SessionStops.choice(for:))
        #expect(choices.count == 2)
        #expect(Set(choices).count == 2)
        #expect(choices.allSatisfy { $0.confirms })
        #expect(!SessionStops.Choice.pause.confirms && !SessionStops.Choice.resume.confirms)

        // One worker stopped: its peer keeps its stop, and so does the run.
        let stopped = ViewCatalog.stoppedWorker149(snapshot)
        let after = SessionStops(snapshot: stopped, sessions: SessionRunsModel(snapshot: stopped))
        #expect(after.runChoices == [.afterCurrent(run: run), .now(run: run)])
        #expect(after.run?.running == 1)
        #expect(SessionStops.choice(for: try worker("alpha/S-41", in: stopped)) != nil)
        #expect(SessionStops.choice(for: try worker("alpha/S-42", in: stopped)) == nil)

        // A run stopping after current offers Stop now only; a run stopping now, nothing more.
        #expect(SessionStops(snapshot: ViewCatalog.stopping149(snapshot, .afterCurrent),
                             sessions: model).runChoices == [.now(run: run)])
        #expect(SessionStops(snapshot: ViewCatalog.stopping149(snapshot, .now), sessions: model).runChoices.isEmpty)
        // Paused accounts offer resume; no accounts and nothing running leave the panel empty.
        #expect(SessionStops(snapshot: ViewCatalog.paused149(snapshot), sessions: model).pauseChoice == .resume)
        var idle = CroisquesseinSnapshot.empty
        idle.accounts = AccountsState(accounts: [], store: .open)
        let empty = SessionStops(snapshot: idle, sessions: SessionRunsModel(snapshot: idle))
        #expect(empty.isEmpty && empty.pauseChoice == nil && empty.run == nil && empty.ended == nil)
        // A run that ended on its own says so without naming a stop.
        var bounded = snapshot
        bounded.hostedRun?.running = false
        bounded.hostedRun?.stop = RunStop(kind: .bound, reason: "the bound is reached: 3 of 3 items taken",
                                          at: snapshot.now ?? Date(), taken: 3)
        let boundedEnd = try #require(SessionStops(snapshot: bounded, sessions: model).ended)
        #expect(boundedEnd.request == nil)
        #expect(SessionStopsStrings.ended(boundedEnd, bundle: try localisation("en"))
            == "Run ended: the bound is reached: 3 of 3 items taken")
    }

    // MARK: Runaway and hand-off limit requests

    @Test func aRunawayOrHandOffLimitRequestOpensWithItsEvidenceAndItsRetryOrDrop() throws {
        let snapshot = try fixture()
        for (id, attempt) in [("item:alpha/S-38", runawayAttempt), ("item:alpha/S-39", handoffAttempt)] {
            let entry = try #require(snapshot.inbox.entries.first { $0.id == id })
            let navigation = ViewCatalog.request149(snapshot, id)
            #expect(navigation.view == Navigation.sessions)
            #expect(navigation.item == Navigation.resultKey(attempt))
            let linked = try #require(SessionStops.request(in: snapshot, focus: navigation.item, opened: navigation.request))
            #expect(linked == entry)
            #expect(linked.lastOutput != nil && !linked.reason.isEmpty)
            #expect(SessionStops.actions(for: linked) == [.requeue, .drop])
            // Its attempt opens beside it, from the store.
            guard case .stored(let result) = SessionRunsModel(snapshot: snapshot, focus: navigation.item).focus else {
                Issue.record("expected the stored attempt for \(id)")
                continue
            }
            #expect(result.execution == attempt)
        }
        // The item's key finds the request too; nothing else links one.
        #expect(SessionStops.request(in: snapshot, focus: "alpha/S-39")?.kind == .handoffLimit)
        #expect(SessionStops.request(in: snapshot, focus: "alpha/S-41") == nil)
        #expect(SessionStops.request(in: snapshot, focus: nil) == nil)
        // A request that no longer matches its queue row offers neither.
        let stale = InboxItem(id: "item:alpha/S-40", kind: .runawayStop, subject: "alpha/S-38", reason: "stale",
                              attempt: runawayAttempt)
        #expect(SessionStops.actions(for: stale).isEmpty)
        let tier = InboxItem(id: "item:alpha/S-37", kind: .tierFailure, subject: "alpha/S-37",
                             repository: "example/alpha", reason: "tier", attempt: "x")
        var withTier = snapshot
        withTier.inbox = InboxState(entries: snapshot.inbox.entries + [tier])
        #expect(SessionStops.request(in: withTier, focus: Navigation.resultKey("x")) == nil)
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func stopWordsAndCountsReadInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let english = try localisation("en")
        let locale = Locale(identifier: language)
        let worker = SessionStops.Choice.worker(execution: "1a2b", item: "alpha/S-42", provider: .codex)
        let choices: [SessionStops.Choice] = [worker, .afterCurrent(run: run), .now(run: run), .pause, .resume]
        let labels = choices.map { SessionStopsStrings.label($0, bundle: bundle) }
        #expect(Set(labels).count == choices.count)
        for key in SessionStopsStrings.keys {
            let text = SessionStopsStrings.text(key, bundle: bundle)
            #expect(!text.isEmpty && !text.hasPrefix("workspace."), "\(language) \(key)")
            // A counted key's raw text is its plural selector, the same in every table: compare what
            // it reads as for one worker instead.
            let counted = SessionStopsStrings.counted.contains(key)
            if language != "en", !["workspace.stops.target.worker", "workspace.stops.target.run"].contains(key) {
                let shown = counted ? String(format: text, locale: locale, 1) : text
                let source = counted ? String(format: SessionStopsStrings.text(key, bundle: english), locale: locale, 1)
                    : SessionStopsStrings.text(key, bundle: english)
                #expect(shown != source, "\(language) \(key)")
            }
        }
        // Each control names its target and says what it does before it is pressed.
        #expect(SessionStopsStrings.target(worker, bundle: bundle, locale: locale).contains("alpha/S-42"))
        #expect(SessionStopsStrings.target(worker, bundle: bundle, locale: locale).contains("Codex"))
        #expect(SessionStopsStrings.target(.now(run: run), bundle: bundle, locale: locale).contains("20261218T110000Z"))
        #expect(SessionStopsStrings.consequence(worker, running: 0, bundle: bundle, locale: locale).contains("alpha/S-42"))
        #expect(SessionStopsStrings.spoken(.now(run: run), bundle: bundle, locale: locale)
            .contains(SessionStopsStrings.label(.now(run: run), bundle: bundle)))
        #expect(SessionStopsStrings.spoken(.now(run: run), bundle: bundle, locale: locale).contains("20261218T110000Z"))
        #expect(SessionStopsStrings.confirmation(worker, bundle: bundle, locale: locale).contains("alpha/S-42"))
        #expect(!SessionStopsStrings.consequence(.resume, running: 2, bundle: bundle, locale: locale).isEmpty)
        // Zero, one and two workers read differently, and only the counted forms show the count.
        for choice in [SessionStops.Choice.afterCurrent(run: run), .now(run: run), .pause] {
            let counted = [0, 1, 2].map { SessionStopsStrings.consequence(choice, running: $0, bundle: bundle, locale: locale) }
            #expect(Set(counted).count == 3, "\(language) \(choice)")
            #expect(!counted[0].contains("0") && counted[1].contains("1") && counted[2].contains("2"))
            if language != "ja" {
                #expect(counted[1].replacingOccurrences(of: "1", with: "2") != counted[2], "\(language) \(choice)")
            }
        }
        let reason = "the maintainer stopped the run"
        let endings = [RunStopRequest.afterCurrent, .now, nil].map {
            SessionStopsStrings.ended(.init(run: run, request: $0, reason: reason), bundle: bundle, locale: locale)
        }
        #expect(Set(endings).count == 3 && endings.allSatisfy { $0.contains(reason) })
        #expect(SessionStopsStrings.stopping(.afterCurrent, bundle: bundle) != SessionStopsStrings.stopping(.now, bundle: bundle))
        #expect(SessionStopsStrings.request(.runawayStop, bundle: bundle) != SessionStopsStrings.request(.handoffLimit, bundle: bundle))
        #expect(SessionStopsStrings.action(.requeue, bundle: bundle) != SessionStopsStrings.action(.drop, bundle: bundle))
    }

    // MARK: Captures

    @Test func everyDesignedStateDraws() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-149-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let views = ViewCatalog.names.filter { $0 == "workspace-149" || $0.hasPrefix("workspace-149-") }
        #expect(views.count == 7)
        for view in views {
            let result = Capture.run(arguments: [
                "--view", view, "--state", stopsState.path, "--appearance", "light", "--out", folder.path,
                "--size", "1100x900",
            ])
            #expect(result.status == 0, "\(view): \(result.error)")
            #expect(result.written == folder.appendingPathComponent("\(view)-light.png"))
        }
    }

    @Test func theCaptureStatesAreTheOnesTheyName() throws {
        let snapshot = try fixture()
        let confirm = try #require(ViewCatalog.workerStop149(snapshot))
        #expect(confirm == SessionStops.choice(for: try worker(ViewCatalog.stopped149, in: snapshot)))
        let stopped = try worker(ViewCatalog.stopped149, in: ViewCatalog.stoppedWorker149(snapshot))
        #expect(stopped.current.ended && stopped.current.exit == "killed")
        #expect(stops(ViewCatalog.paused149(snapshot)).paused)
        #expect(ViewCatalog.stopping149(snapshot, .afterCurrent).hostedRun?.stopRequest == .afterCurrent)
        let ended = ViewCatalog.ended149(snapshot)
        #expect(stops(ended).ended?.request == .now && SessionRunsModel(snapshot: ended).workers.isEmpty)
        #expect(ViewCatalog.request149(snapshot, ViewCatalog.runaway149).request == ViewCatalog.runaway149)
    }
}
