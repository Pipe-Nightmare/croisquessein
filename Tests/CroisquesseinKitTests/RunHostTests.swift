import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite(.serialized, .timeLimit(.minutes(1))) struct RunHostTests {
    private let twoItems = RunRequest(mode: .unattended, bound: .items(2))

    @Test func theAgentFinishesBothItemsAfterDisconnectAndRefusesADuplicateStart() async throws {
        let clock = ContinuousClock()
        let entry = clock.now
        func stamp(_ phase: String) {
            FileHandle.standardError.write(Data("S87_PHASE \(entry.duration(to: clock.now)) \(phase)\n".utf8))
        }
        stamp("entered")
        let wake = WakeAssertions()
        let runner = try DisconnectFixtureRunner()
        stamp("fixture setup began")
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git, keepAwake: wake.acquire)
        stamp("fixture setup finished")
        defer { runner.workers.finishAll() }
        let request = ServiceRequest.runControl(.start(twoItems), requestID: UUID())
        let started = try await bench.client.send(request)
        stamp("start replied")
        let run = try #require(started.hostedRun?.run)
        let launches = runner.workers.launches.stream
        try #require(try await milestone(launches, "first worker launch") == "S-901")
        stamp("first worker launched")
        #expect(try await bench.store.liveLease(item: "S-901", repository: EngineBench.repository)?.run == run)
        #expect(wake.counts == [1, 0])
        #expect(try await bench.client.send(request).hostedRun?.run == run)
        await #expect(throws: ServiceConnectionError.refused("\(run) is already running")) {
            try await bench.client.send(.runControl(.start(twoItems), requestID: UUID()))
        }
        stamp("duplicate refused")
        bench.connector.invalidateAll()
        await bench.client.disconnect()
        let disconnected = bench.connector.connections.allSatisfy(\.isInvalidated)
        #expect(disconnected)
        stamp("client disconnected")
        try #require(runner.workers.children["S-901"]).finish()
        try #require(try await milestone(launches, "second worker launch after disconnect") == "S-902")
        stamp("second worker launched")
        #expect(try await bench.store.liveLease(item: "S-901", repository: EngineBench.repository) == nil)
        #expect(try await bench.store.liveLease(item: "S-902", repository: EngineBench.repository)?.run == run)
        #expect(wake.counts == [1, 0])
        try #require(runner.workers.children["S-902"]).finish()
        stamp("second worker released")
        try await milestone(wake.releases, "wake assertion release after the second worker exited")

        stamp("wake released")
        let reader = ServiceClient(connector: bench.connector)
        let snapshot = try await reader.snapshot()
        stamp("snapshot read")
        let finished = try #require(snapshot.hostedRun)
        #expect(snapshot.runControl == RunControlState(mode: .unattended, itemCount: 2))
        #expect(finished.run == run)
        #expect(finished.items.map(\.item) == ["S-901", "S-902"])
        #expect(finished.items.map(\.step) == ["held for acceptance", "held for acceptance"])
        #expect(finished.stop?.kind == .bound)
        #expect(finished.stop?.taken == 2)
        #expect(!finished.running)
        #expect(wake.counts == [1, 1])
        stamp("service teardown began")
        await bench.service.stop()
        stamp("service teardown finished")
    }

    @Test func handAndAutomaticWorkSkipOneAnothersLeases() async throws {
        let wake = WakeAssertions()
        let runner = try DisconnectFixtureRunner()
        var launches = runner.workers.launches.stream.makeAsyncIterator()
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git, keepAwake: wake.acquire)
        defer { runner.workers.finishAll() }
        let repository = EngineBench.repository
        let hand = try await bench.client.work(.drop(item: "S-901", repository: repository, account: .codex))
        guard case .started = hand else { Issue.record("Hand dispatch did not start: \(hand)"); return }
        let one = RunRequest(mode: .unattended, bound: .items(1))
        let run = try #require(try await bench.client.send(.runControl(.start(one), requestID: UUID())).hostedRun?.run)
        try #require(await launches.next() != nil)
        try #require(await launches.next() != nil)
        #expect(try await bench.store.liveLease(item: "S-902", repository: repository)?.run == run)
        let duplicate = try await bench.client.work(.drop(item: "S-902", repository: repository, account: .codex))
        guard case .refused(let reasons) = duplicate else { Issue.record("Hand dispatch duplicated a lease"); return }
        #expect(reasons.contains { $0.contains("its lease is held") })
        runner.workers.finishAll()
        try #require(await wake.waitForRelease())
        #expect(try await bench.store.runItems(run: run).map(\.item) == ["S-902"])
        #expect(try await bench.store.leaseCount(item: "S-901", repository: repository) == 1)
        #expect(try await bench.store.leaseCount(item: "S-902", repository: repository) == 1)
        await bench.service.stop()
    }

    @Test(arguments: [false, true])
    func eitherStopDrainsTheLeaseAndAdmitsNoOtherWork(now: Bool) async throws {
        let wake = WakeAssertions()
        let runner = try DisconnectFixtureRunner()
        var launches = runner.workers.launches.stream.makeAsyncIterator()
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git, keepAwake: wake.acquire)
        defer { runner.workers.finishAll() }
        try await bench.client.send(.setStopSettings(StopSettings(gracePeriod: 0)))
        let run = try #require(try await bench.client.send(.runControl(.start(twoItems), requestID: UUID())).hostedRun?.run)
        try #require(await launches.next() != nil)
        let sessions = await bench.service.liveState().sessions
        try await wait { await sessions.state.running.first?.item == "S-901" }
        try await bench.client.send(.runControl(.stop(run: run, now: now), requestID: UUID()))
        if !now {
            #expect(try await bench.client.state().hostedRun?.stopping == true)
            #expect(try await bench.store.liveLease(item: "S-901", repository: EngineBench.repository) != nil)
            #expect(wake.counts == [1, 0])
            runner.workers.finishAll()
        }
        try #require(await wake.waitForRelease())
        let stopped = try #require(try await bench.client.state().hostedRun)
        #expect(stopped.stop?.kind == .maintainer)
        #expect(stopped.items.map(\.item) == ["S-901"])
        #expect(try await bench.store.sessions(item: "S-901").map(\.exit) == [now ? .killed : .completed])
        #expect(try await bench.store.liveLease(item: "S-901", repository: EngineBench.repository) == nil)
        #expect(try await bench.store.leaseCount(item: "S-902", repository: EngineBench.repository) == 0)
        #expect(wake.counts == [1, 1])
        await bench.service.stop()
    }

    @Test func boundaryStopInterruptsARecheckWithoutMovingTheClock() async throws {
        let wake = WakeAssertions()
        let runner = try DisconnectFixtureRunner(queueFixture: "stop-ruling")
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git, keepAwake: wake.acquire)
        let settings = WorkSourceSettings(queueCommand: EngineBench.queueCommand(for: "stop-ruling"))
        try await bench.client.send(.setWorkSourceSettings(settings))
        let run = try #require(try await bench.client.send(.runControl(.start(twoItems), requestID: UUID())).hostedRun?.run)
        try await wait { try await bench.store.decisions(item: run).last?.kind == .wait }
        let stoppedAt = bench.clock.now
        try await bench.client.send(.runControl(.stop(run: run, now: false), requestID: UUID()))
        try #require(await wake.waitForRelease())
        let stop = await bench.service.state().hostedRun?.stop
        #expect(stop?.kind == .maintainer)
        #expect(stop?.at == stoppedAt)
        #expect(stop?.taken == 0)
        #expect(wake.counts == [1, 1])
        await bench.service.stop()
    }

    @Test func aResetSurvivesTheAgentsRelaunchAndStartsWithNoClient() async throws {
        let wake = WakeAssertions()
        let runner = try DisconnectFixtureRunner()
        runner.workers.finishAll()
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git, keepAwake: wake.acquire)
        let reset = RunReset(provider: .codex, at: bench.clock.now.addingTimeInterval(60))
        let schedule = try await bench.client.send(.runControl(.schedule(twoItems, at: reset), requestID: UUID()))
        #expect(schedule.hostedRun?.pending?.reset == reset)
        #expect(wake.counts == [0, 0])
        await bench.client.disconnect()
        await bench.service.stop()

        let restarted = RunService(
            folder: bench.repo.folder.appendingPathComponent("store"), clock: bench.clock,
            home: bench.repo.folder.appendingPathComponent("home"), processRunner: runner,
            checkoutGit: bench.repo.git, keepAwake: wake.acquire)
        await restarted.start()
        #expect(await restarted.state().hostedRun?.pending == schedule.hostedRun?.pending)
        bench.clock.advance(to: reset.at)
        try #require(await wake.waitForRelease())
        let client = ServiceClient(connector: InProcessServiceConnector(service: restarted))
        let finished = try #require(try await client.state().hostedRun)
        #expect(finished.pending == nil)
        #expect(finished.stop?.kind == .bound)
        #expect(wake.counts == [1, 1])
        #expect(try await RunScheduler(store: bench.store).history().map(\.kind) == [.scheduled, .started])
        await restarted.stop()
    }

    @Test func anExecutionErrorReleasesTheAssertionAndClearsTheActiveRun() async throws {
        let wake = WakeAssertions()
        let runner = try DisconnectFixtureRunner()
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git, keepAwake: wake.acquire)
        let host = RunHost(store: bench.store, clock: bench.clock, acquireAssertion: wake.acquire) { _, _ in
            FailedExecution()
        }
        #expect(await host.perform(.start(twoItems), requestID: UUID()) == nil)
        try #require(await wake.waitForRelease())
        #expect(await !host.read().running)
        #expect(await host.read().problem == "fixture run failed")
        #expect(wake.counts == [1, 1])
        await host.finish()
        await bench.service.stop()
    }

    private func wait(for predicate: () async throws -> Bool) async throws {
        for _ in 0..<500 {
            if try await predicate() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw RunHostError("fixture milestone was not reached")
    }

    @discardableResult
    private func milestone<Event: Sendable>(_ stream: AsyncStream<Event>, _ phase: String) async throws -> Event {
        try await withThrowingTaskGroup(of: Event.self) { group in
            group.addTask {
                var events = stream.makeAsyncIterator()
                guard let event = await events.next() else {
                    try Task.checkCancellation()
                    throw RunHostError("fixture ended while waiting for \(phase)")
                }
                return event
            }
            group.addTask {
                try await Task.sleep(for: .seconds(20))
                throw RunHostError("fixture timed out waiting for \(phase)")
            }
            defer { group.cancelAll() }
            return try #require(try await group.next())
        }
    }
}

/// This service-lifecycle test uses the real dispatch, capture and outcome code. Its external
/// commands see a clean checkout and a fixed queue. The signed agent also runs the actual tools.
struct DisconnectFixtureRunner: ProcessRunner {
    let workers: CollisionProcesses
    let git = FakeProcessRunner(Self.gitResponse)
    private let commands: FakeProcessRunner

    init(queueFixture: String = "unattended") throws {
        workers = try CollisionProcesses(items: ["S-901", "S-902"], fixtureOutcome: "built")
        let defaultQueue = try String(contentsOf: Repository.fixture("queues/unattended.json"), encoding: .utf8)
        let defaultCommand = EngineBench.queueCommand
        let customQueue = try String(contentsOf: Repository.fixture("queues/\(queueFixture).json"), encoding: .utf8)
        let customCommand = EngineBench.queueCommand(for: queueFixture)
        commands = FakeProcessRunner { request in
            switch (request.executable.lastPathComponent, request.arguments) {
            case ("sh", ["-c", customCommand]): return .exits(0, lines: [customQueue])
            case ("sh", ["-c", defaultCommand]): return .exits(0, lines: [defaultQueue])
            case ("codex", ["--version"]): return .exits(0, lines: ["codex-cli 0.0.2-fixture"])
            case ("claude", ["--version"]): return .exits(0, lines: ["0.0.1-fixture (Claude Code)"])
            default: return Self.unexpected(request)
            }
        }
    }

    func start(_ request: ProcessRequest) throws -> RunningProcess {
        guard Provider.allCases.contains(where: { $0.executableName == request.executable.lastPathComponent }),
              request.arguments != ["--version"] else {
            return try commands.start(request)
        }
        guard let home = request.environment["HOME"],
              request.executable.deletingLastPathComponent().path
                == URL(fileURLWithPath: home).deletingLastPathComponent().appendingPathComponent("bin").path else {
            throw RunHostError("worker did not launch from the fixture bin with its isolated home")
        }
        return try workers.start(request)
    }

    /// Both lifecycle fixtures use TempRepo's repository and sibling worktrees folders.
    static func preparedCheckout(_ arguments: [String], in directory: URL) -> FakeProcessRunner.Script? {
        switch arguments {
        case ["rev-parse", "--path-format=absolute", "--git-common-dir"]:
            return .exits(0, lines: [directory.appendingPathComponent(".git").path])
        case ["rev-parse", "--show-toplevel", "--path-format=absolute", "--git-common-dir",
              "HEAD", "refs/remotes/origin/master", "--abbrev-ref", "HEAD"]:
            let common = directory.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("repository/.git")
            let item = directory.lastPathComponent.dropFirst("repository-".count)
            guard ["S-901", "S-902"].contains(String(item)) else { return nil }
            return .exits(0, lines: [directory.path, common.path, "fixture-head", "fixture-head", "croisquessein/\(item)"])
        default: return nil
        }
    }

    private static func gitResponse(_ request: ProcessRequest) -> FakeProcessRunner.Script {
        guard let directory = request.workingDirectory else { return unexpected(request) }
        let arguments = request.arguments
        if let prepared = DisconnectFixtureRunner.preparedCheckout(arguments, in: directory) { return prepared }
        switch arguments {
        case ["rev-parse", "--path-format=absolute", "--show-toplevel", "--git-dir", "--git-common-dir"]:
            let git = directory.appendingPathComponent(".git").path
            return .exits(0, lines: [directory.path, git, git])
        case ["rev-parse", "--abbrev-ref", "HEAD"]:
            switch directory.lastPathComponent {
            case "repository-S-901": return .exits(0, lines: ["croisquessein/S-901"])
            case "repository-S-902": return .exits(0, lines: ["croisquessein/S-902"])
            default: return unexpected(request)
            }
        case ["config", "--get", "remote.origin.url"]:
            return .exits(0, lines: ["https://example.invalid/example/alpha.git"])
        case ["rev-parse", "HEAD"],
             ["rev-parse", "--verify", "--quiet", "HEAD^{commit}"],
             ["rev-parse", "--verify", "--quiet", "origin/master^{commit}"]:
            return .exits(0, lines: ["fixture-head"])
        case ["rev-parse", "--verify", "--quiet", "refs/heads/croisquessein/S-901^{commit}"],
             ["rev-parse", "--verify", "--quiet", "refs/heads/croisquessein/S-902^{commit}"],
             ["rev-parse", "--verify", "--quiet", "refs/croisquessein/snapshots/S-901^{commit}"],
             ["rev-parse", "--verify", "--quiet", "refs/croisquessein/snapshots/S-902^{commit}"]:
            return .exits(1)
        case ["rev-parse", "fixture-head^{tree}"], ["write-tree"]:
            return .exits(0, lines: ["fixture-tree"])
        case ["rev-parse", "--path-format=absolute", "--git-path", "index"],
             ["add", "README.md"], ["add", "--all"], ["read-tree", "fixture-head"],
             ["commit", "--quiet", "--no-verify", "--no-gpg-sign", "-m", "Start"],
             ["push", "--quiet", "origin", "HEAD:master"], ["fetch", "--quiet", "origin"],
             ["-c", "core.quotePath=false", "diff", "--stat=4096,4096", "--no-color", "fixture-head", "fixture-head"]:
            return .exits(0)
        default: break
        }
        if arguments.count == 5, arguments.starts(with: ["init", "--quiet", "--bare", "--initial-branch=master"]) {
            return .exits(0)
        }
        let checkoutPath: String
        if arguments.count == 4, arguments.starts(with: ["clone", "--quiet"]) {
            checkoutPath = arguments[3]
        } else if arguments.count == 7, arguments.starts(with: ["worktree", "add", "--quiet", "-b"]) {
            checkoutPath = arguments[5]
        } else {
            return unexpected(request)
        }
        do {
            try FileManager.default.createDirectory(atPath: checkoutPath, withIntermediateDirectories: true)
            return .exits(0)
        } catch {
            return .exits(1, stderr: String(describing: error))
        }
    }

    private static func unexpected(_ request: ProcessRequest) -> FakeProcessRunner.Script {
        Issue.record("Unexpected fixture command: \(request.executable.lastPathComponent) \(request.arguments)")
        return .exits(127)
    }
}

private struct FailedExecution: HostedRunExecution {
    func next() async throws -> RunStep { throw RunHostError("fixture run failed") }
    @discardableResult func answer(_ answer: RunCheckpoint.Answer, at number: Int) async -> Bool { false }
    func requestStop(now: Bool) async {}
    var digests: [Inbox.Digest] { [] }
}

final class WakeAssertions: @unchecked Sendable {
    private let lock = NSLock()
    private var acquired = 0
    private var released = 0
    private let events = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
    var releases: AsyncStream<Void> { events.stream }

    var counts: [Int] { lock.withLock { [acquired, released] } }

    func acquire() -> @Sendable () -> Void {
        lock.withLock { acquired += 1 }
        return {
            self.lock.withLock { self.released += 1 }
            self.events.continuation.yield(())
        }
    }

    func waitForRelease() async -> Bool {
        var releases = events.stream.makeAsyncIterator()
        return await releases.next() != nil
    }
}
