import CroisquesseinTestSupport
import Darwin
import Foundation
import Testing
@testable import CroisquesseinKit

// Its waits poll until the condition holds, bounded by this limit rather than a count of polls
// that a loaded machine spends first (B-35). The limit only stops a condition that never comes.
@Suite(.timeLimit(.minutes(5))) struct EngineTests {
    @Test func saturationPreservesTheRunningWorkerAndANewDropRequiresExplicitOverride() async throws {
        let bench = try await EngineBench.make(hold: true)
        try await bench.run { try await saturationPreservesTheRunningWorker(on: bench) }
    }

    private func saturationPreservesTheRunningWorker(on bench: EngineBench) async throws {
        let repository = EngineBench.repository
        let first = try await bench.client.work(.drop(item: "S-901", repository: repository, account: .codex))
        guard case .started(let initial) = first else {
            Issue.record("Could not start the fixture worker: \(first)")
            return
        }
        #expect(initial.reason.contains("remote CI unknown"))
        let command = "cat '\(Repository.fixture("forge/ci-saturated.json").path)'"
        let settings = RemoteCISettings(command: command, threshold: 6, repositoryRunners: [repository: "macos-latest"])
        _ = try await bench.client.send(.setRemoteCISettings(settings))
        await bench.service.liveState().settled()
        #expect(try await bench.store.remoteCISettings() == settings)
        let snapshot = try await bench.client.snapshot()
        #expect(snapshot.remoteCI.threshold == 6)
        #expect(snapshot.remoteCI.runnerKind("macos-latest", at: snapshot.now).queued == 12)
        #expect(try await bench.store.liveLease(item: "S-901", repository: repository) != nil)

        let drop = WorkAction.drop(item: "S-902", repository: repository, account: .claudeCode)
        let refusal = try await bench.client.work(drop)
        guard case .remoteCIOverrideRequired(let reason) = refusal else {
            Issue.record("Expected an override prompt, got \(refusal)")
            return
        }
        #expect(reason.contains("remote CI saturated"))
        #expect(try await bench.store.leaseCount(item: "S-902", repository: repository) == 0)
        let override = try await bench.client.work(.drop(
            item: "S-902", repository: repository, account: .claudeCode, overridingRemoteCI: true))
        guard case .started(let decision) = override else {
            Issue.record("Expected the explicit override to start, got \(override)")
            return
        }
        #expect(decision.reason.contains("overriding remote CI saturated"))
        #expect(try await bench.store.decisions(item: "S-902").map(\.kind) == [.wait, .dispatch])
        #expect(try await bench.store.liveLease(item: "S-901", repository: repository) != nil)
        try bench.releaseWorker()
        await bench.service.stop()
    }

    @Test(.timeLimit(.minutes(3)))
    func aDropIsCapturedAfterDisconnectAndRetriesReuseTheFirstAnswer() async throws {
        let runner = RecordingWorkerRunner()
        let bench = try await EngineBench.make(hold: true, runner: runner)
        try await bench.run { try await aDropIsCapturedAfterDisconnect(on: bench, runner: runner) }
    }

    private func aDropIsCapturedAfterDisconnect(on bench: EngineBench, runner: RecordingWorkerRunner) async throws {
        var queueReads = runner.queueReads.stream.makeAsyncIterator()
        try #require(await queueReads.next() != nil)
        let requestID = UUID()
        let action = WorkAction.drop(item: "S-902", repository: EngineBench.repository, account: .codex)
        let second = ServiceClient(connector: bench.connector)
        async let firstAnswer = bench.client.work(action, requestID: requestID)
        async let secondAnswer = second.work(action, requestID: requestID)
        let (first, repeatWhileStarting) = try await (firstAnswer, secondAnswer)
        #expect(first == repeatWhileStarting)
        guard case .started(let decision) = first else {
            Issue.record("Expected a started item, got \(first)")
            return
        }
        #expect(decision.line == "S-902 → Codex, chosen by hand, remote CI unknown (macos-latest)")

        let worktrees = try await bench.store.worktrees()
        let worktree = try #require(worktrees.first)
        let checkout = URL(fileURLWithPath: worktree.path)
        #expect(try await bench.repo.head(of: checkout) == bench.repo.head(of: bench.repo.clone))

        let brief = bench.runs.appendingPathComponent(decision.run).appendingPathComponent("S-902/brief-1.md")
        let briefText = try String(contentsOf: brief, encoding: .utf8)
        #expect(briefText.split(separator: "\n").first == "Work on S-902: The second item of an unattended run.")
        let snapshot = try await bench.client.snapshot()
        #expect(snapshot.queue.departures.map(\.chosen) == ["S-902"])
        #expect(snapshot.decisions.decisions.first == LoggedDecision(decision))
        #expect(try await bench.store.liveLease(item: "S-902", repository: EngineBench.repository) != nil)
        #expect(try await bench.store.sessions(item: "S-902").isEmpty)
        bench.connector.invalidateAll()
        try bench.releaseWorker()
        // With the fixture clock still, the queue is reread only at the item boundary.
        // The worker has captured the session and released its lease before that read starts.
        try #require(await queueReads.next() != nil)
        #expect(try await bench.store.liveLease(item: "S-902", repository: EngineBench.repository) == nil)

        let sessions = try await bench.store.sessions(item: "S-902")
        let session = try #require(sessions.first)
        #expect(sessions.count == 1)
        #expect(try await bench.store.friction().contains { $0.item == "S-902" })
        #expect(session.session == "0199a213-81c0-7800-8aa1-fixture00001")
        #expect(session.exit == .completed)
        #expect(session.receipt?.contains("Outcome: built") == true)
        let files = try #require(session.folder)
        #expect(try RunFolder.read(sessionFolder: URL(fileURLWithPath: files)) == session)
        #expect(try await bench.client.work(action, requestID: requestID) == first)
        #expect(await bench.client.connections == 2)
        #expect(try await bench.store.leaseCount(item: "S-902", repository: EngineBench.repository) == 1)
        #expect(try DecisionLog.read(runFolder: brief.deletingLastPathComponent().deletingLastPathComponent())
            .filter { $0.kind == .dispatch } == [decision])
        await bench.service.stop()
    }

    @Test func stopsTheLiveSessionThroughTheServiceAndWaitsForCaptureAndRelease() async throws {
        let bench = try await EngineBench.make(hold: true)
        try await bench.run { try await stopsTheLiveSession(on: bench) }
    }

    private func stopsTheLiveSession(on bench: EngineBench) async throws {
        let item = "S-902"
        let answer = try await bench.client.work(.drop(item: item, repository: EngineBench.repository, account: .codex))
        guard case .started = answer else {
            Issue.record("Expected a started item, got \(answer)")
            return
        }
        let row = try await pollFor { try await bench.client.snapshot().sessions.running.first }
        #expect(row.item == item)
        #expect(row.provider == .codex)
        #expect(row.startedAt == bench.clock.now)
        #expect(row.worktree == (try await bench.store.worktrees()).first?.path)
        let wrongAccount = ServiceRequest.stopSession(item: item, provider: .claudeCode, requestID: UUID())
        await #expect(throws: ServiceConnectionError.refused("no stoppable session for S-902 on Claude Code")) {
            try await bench.client.send(wrongAccount)
        }
        #expect(try await bench.store.liveLease(item: item, repository: EngineBench.repository) != nil)

        let stop = ServiceRequest.stopSession(item: item, provider: .codex, requestID: UUID())
        try await bench.client.send(stop)
        #expect(try await bench.client.snapshot().sessions.running.isEmpty)
        #expect(try await bench.store.sessions(item: item).map(\.exit) == [.killed])
        #expect(try await bench.store.liveLease(item: item, repository: EngineBench.repository) == nil)

        bench.connector.invalidateAll()
        try await bench.client.send(stop)
        let secondStop = ServiceRequest.stopSession(item: item, provider: .codex, requestID: UUID())
        await #expect(throws: ServiceConnectionError.refused("no stoppable session for S-902 on Codex")) {
            try await bench.client.send(secondStop)
        }
        await bench.service.stop()
    }

    @Test func dispatchUsesConfiguredCostOrderAndReportsTheWaitWhenNeitherAccountCanStart() async throws {
        let bench = try await EngineBench.make()
        _ = try await bench.client.send(.setAccountOrder(AccountOrder(places: [.claudeCode: 1, .codex: 2])))
        #expect(try await bench.client.snapshot().ledger.bestAccount == .claudeCode)
        let first = try await bench.client.work(.dispatch(item: "S-901"))
        guard case .started(let chosen) = first else {
            Issue.record("Expected a started item, got \(first)")
            return
        }
        #expect(chosen.account == .claudeCode)
        #expect(chosen.inputs?.mode == .automatic)
        _ = try await bench.client.send(.setPaused(.claudeCode, paused: true))
        _ = try await bench.client.send(.setPaused(.codex, paused: true))
        let requestID = UUID()
        let action = WorkAction.dispatch(item: "S-902")
        let answer = try await bench.client.work(action, requestID: requestID)
        guard case .waiting(let decision, let wait) = answer else {
            Issue.record("Expected a wait, got \(answer)")
            return
        }
        #expect(wait == ItemWait.noKnownReset.description)
        #expect(decision.kind == .wait)
        #expect(decision.reason.contains("paused"))
        #expect(decision.run == chosen.run)
        #expect(try await bench.client.snapshot().ledger.bestAccount == nil)
        #expect(try await bench.store.leaseCount(item: "S-902", repository: EngineBench.repository) == 0)
        #expect(try await bench.client.work(action, requestID: requestID) == answer)
        #expect(try await bench.store.decisions(item: "S-902") == [decision])
        await bench.service.stop()
    }

    @Test func aRefusedDropReturnsEveryReasonAndWritesNothing() async throws {
        let bench = try await EngineBench.make()
        _ = try await bench.client.send(.setCheckout(repository: EngineBench.repository, folder: ""))
        _ = try await bench.client.send(.setPromptSettings(PromptSettings()))
        _ = try await bench.client.send(.setPaused(.codex, paused: true))
        try await bench.store.recordCanaryRender(CanaryValue("cq-new"), for: .codex, at: bench.clock.now)
        let action = WorkAction.drop(item: "S-901", repository: EngineBench.repository, account: .codex)
        let answer = try await bench.client.work(action)
        #expect(answer == .refused(["paused", "canary due", "no checkout of example/alpha is known",
                                   "no prompt template for class slice"]))
        let stale = try await bench.client.work(.drop(item: "S-901", repository: "different/repo", account: .codex))
        #expect(stale == .refused(["S-901 is not in the queue for different/repo"]))
        #expect(try await bench.client.work(.dispatch(item: "S-999")) == .refused(["S-999 is not in the queue"]))
        #expect(try await bench.store.decisions().isEmpty)
        #expect(try await bench.store.worktrees().isEmpty)
        #expect(try await bench.store.leaseCount(item: "S-901", repository: EngineBench.repository) == 0)
        #expect(!FileManager.default.fileExists(atPath: bench.runs.path))
        await bench.service.stop()
    }

    @Test func tierAndParkChangeTheNextAccountAndAreInTheDecisionSnapshot() async throws {
        let bench = try await EngineBench.make()
        try await bench.store.setAccountTiers(AccountTiers(allowed: [.codex: [1]]))
        #expect(try await bench.client.snapshot().ledger.bestAccount == .codex)
        let tierAnswer = try await bench.client.work(.setTier(item: "S-901", tier: 3))
        guard case .changed(let tier) = tierAnswer else {
            Issue.record("Expected a tier change, got \(tierAnswer)")
            return
        }
        let afterTier = try await bench.client.snapshot()
        #expect(afterTier.decisions.decisions.last == LoggedDecision(tier))
        #expect(afterTier.ledger.bestAccount == .claudeCode)

        let action = WorkAction.drop(item: "S-901", repository: EngineBench.repository, account: .codex)
        let tierRefusal = try await bench.client.work(action)
        #expect(tierRefusal == .refused([TierRefusal(account: .codex, tier: 3, allowed: [1]).description]))
        let parkAnswer = try await bench.client.work(.setParked(item: "S-901", parked: true))
        guard case .changed(let park) = parkAnswer else {
            Issue.record("Expected a park, got \(parkAnswer)")
            return
        }
        #expect(park.kind == .park)
        let afterPark = try await bench.client.snapshot()
        #expect(afterPark.decisions.decisions.last == LoggedDecision(park))
        #expect(afterPark.ledger.bestAccount == .codex)
        #expect(try await bench.client.work(.dispatch(item: "S-901")) == .refused(["parked by hand"]))
        let saved = try await bench.store.itemOverride(item: "S-901", repository: EngineBench.repository)
        #expect(saved == ItemOverride(tier: 3, parked: true))
        #expect(try await bench.store.worktrees().isEmpty)
        await bench.service.stop()
    }

    @Test func aDecisionFileFailureStopsTheLaunchedProcessAndReleasesTheLease() async throws {
        let runner = RecordingWorkerRunner()
        let bench = try await EngineBench.make(hold: true, runner: runner)
        try await bench.run { try await aDecisionFileFailureStops(on: bench, runner: runner) }
    }

    private func aDecisionFileFailureStops(on bench: EngineBench, runner: RecordingWorkerRunner) async throws {
        let answer = try await bench.client.work(.setTier(item: "S-901", tier: 1))
        guard case .changed(let decision) = answer else {
            Issue.record("Expected a tier change, got \(answer)")
            return
        }
        let file = bench.runs.appendingPathComponent(decision.run).appendingPathComponent(DecisionLog.fileName)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let result = try await bench.client.work(.drop(item: "S-901", repository: EngineBench.repository, account: .codex))
        guard case .failed = result else {
            Issue.record("Expected a failed log write, got \(result)")
            return
        }
        let worker = try #require(runner.worker)
        #expect(kill(worker.processID, 0) == -1)
        #expect(try await bench.store.leaseCount(item: "S-901", repository: EngineBench.repository) == 1)
        #expect(try await bench.store.liveLease(item: "S-901", repository: EngineBench.repository) == nil)
        #expect(try await bench.store.sessions(item: "S-901").isEmpty)
        await bench.service.stop()
    }

}

struct EngineBench {
    static let repository = "example/alpha"
    static var queueCommand: String { queueCommand(for: "unattended") }

    static func queueCommand(for fixture: String) -> String {
        quote(Repository.fixture("bin/queue").standardizedFileURL.path) + " "
            + quote(Repository.fixture("queues/\(fixture).json").standardizedFileURL.path)
    }
    let repo: TempRepo
    let store: Store
    let clock: ManualClock
    let service: RunService
    let connector: InProcessServiceConnector
    let client: ServiceClient

    var runs: URL { repo.folder.appendingPathComponent("store/Runs") }

    /// The file is safe to write even if the spawned wrapper has yet to start executing.
    func releaseWorker() throws {
        try Data().write(to: repo.folder.appendingPathComponent("home/release-worker"))
    }

    /// Runs `body`, then releases the held workers and stops the service, whether `body` returned,
    /// threw or was cancelled, so an overrun time limit ends a clean stop waiting on a worker (B-31).
    func run(isolation: isolated (any Actor)? = #isolation, _ body: () async throws -> Void) async throws {
        let release = repo.folder.appendingPathComponent("home/release-worker")
        let service = service
        try await FixtureWorker.run(release: { FixtureWorker.release(release) }, finally: { await service.stop() }, body)
    }

    static func make(
        hold: Bool = false, runner: any ProcessRunner = SystemProcessRunner(),
        gitRunner: any ProcessRunner = SystemProcessRunner(), keepAwake: RunWakeAssertion? = nil,
        start: Bool = true
    ) async throws -> EngineBench {
        let repo = try await TempRepo.make(runner: gitRunner)
        let home = repo.folder.appendingPathComponent("home")
        let bin = repo.folder.appendingPathComponent("bin")
        let folder = repo.folder.appendingPathComponent("store")
        let store = try Store(folder: folder)
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let manager = FileManager.default
        try manager.createDirectory(at: bin, withIntermediateDirectories: true)
        for provider in Provider.allCases {
            let executable = provider.executableName
            let fixture = provider == .codex ? "codex-landed" : "claude-landed"
            let original = try String(contentsOf: Repository.fixture("streams/\(fixture).jsonl"), encoding: .utf8)
            let stream = repo.folder.appendingPathComponent("\(executable).jsonl")
            let text = original.replacingOccurrences(of: "Outcome: landed", with: "Outcome: built")
            try Data(text.utf8).write(to: stream)
            let wrapper = bin.appendingPathComponent(executable)
            let waitForRelease = hold ? FixtureWorker.hold(until: #""$HOME/release-worker""#) : ""
            let script = """
                #!/bin/sh
                if [ "${1:-}" != "--version" ]; then
                    :
                    \(waitForRelease)
                fi
                export CROISQUESSEIN_FIXTURE=\(quote(stream.path))
                exec \(quote(Repository.fixture("bin/\(executable)").standardizedFileURL.path)) "$@"
                """
            try Data(script.utf8).write(to: wrapper)
            try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
            let value = CanaryValue("cq-fixture")
            try await store.recordCanaryRender(value, for: provider, at: clock.now - 600)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: clock.now - 300, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }

        let service = RunService(
            folder: folder, clock: clock, home: home, processRunner: runner, checkoutGit: repo.git, keepAwake: keepAwake)
        let connector = InProcessServiceConnector(service: service)
        let client = ServiceClient(connector: connector)
        _ = try await client.send(.setCLISearchPath(CLISearchPath(folders: [bin.path])))
        _ = try await client.send(.setWorktreeSettings(WorktreeSettings(root: repo.worktreeRoot.path)))
        _ = try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: queueCommand)))
        _ = try await client.send(.setCheckout(repository: repository, folder: repo.clone.path))
        _ = try await client.send(.setPromptSettings(PromptSettings(templates: [.slice: "Work on {id}: {title}."])))
        if start {
            await service.start()
            await service.liveState().settled()
        }
        return EngineBench(repo: repo, store: store, clock: clock, service: service, connector: connector, client: client)
    }

    private static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}

/// Records the fixture worker and the queue reads that bracket its lifetime.
private final class RecordingWorkerRunner: ProcessRunner, @unchecked Sendable {
    let queueReads = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    private let lock = NSLock()
    private var started: RunningProcess?

    var worker: RunningProcess? { lock.withLock { started } }

    func start(_ request: ProcessRequest) throws -> RunningProcess {
        let process = try SystemProcessRunner().start(request)
        if request.executable.lastPathComponent == "codex", request.arguments.first == "exec" {
            lock.withLock { started = process }
        }
        if request.executable.path == "/bin/sh", request.arguments == ["-c", EngineBench.queueCommand] {
            queueReads.continuation.yield(())
        }
        return process
    }
}
