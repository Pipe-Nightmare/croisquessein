import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite(.serialized, .timeLimit(.minutes(1))) struct RunHostTests {
    private let twoItems = RunRequest(mode: .unattended, bound: .items(2))

    @Test func theAgentFinishesBothItemsAfterDisconnectAndRefusesADuplicateStart() async throws {
        let wake = WakeAssertions()
        let runner = try DisconnectFixtureRunner()
        let bench = try await EngineBench.make(runner: runner, keepAwake: wake.acquire)
        defer { runner.workers.finishAll() }
        let request = ServiceRequest.runControl(.start(twoItems), requestID: UUID())
        let started = try await bench.client.send(request)
        let run = try #require(started.hostedRun?.run)
        let launches = runner.workers.launches.stream
        try #require(try await milestone(launches, "first worker launch") == "S-901")
        #expect(try await bench.store.liveLease(item: "S-901", repository: EngineBench.repository)?.run == run)
        #expect(wake.counts == [1, 0])
        #expect(try await bench.client.send(request).hostedRun?.run == run)
        await #expect(throws: ServiceConnectionError.refused("\(run) is already running")) {
            try await bench.client.send(.runControl(.start(twoItems), requestID: UUID()))
        }
        bench.connector.invalidateAll()
        await bench.client.disconnect()
        let disconnected = bench.connector.connections.allSatisfy(\.isInvalidated)
        #expect(disconnected)
        try #require(runner.workers.children["S-901"]).finish()
        try #require(try await milestone(launches, "second worker launch after disconnect") == "S-902")
        #expect(try await bench.store.liveLease(item: "S-901", repository: EngineBench.repository) == nil)
        #expect(try await bench.store.liveLease(item: "S-902", repository: EngineBench.repository)?.run == run)
        #expect(wake.counts == [1, 0])
        try #require(runner.workers.children["S-902"]).finish()
        try await milestone(wake.releases, "wake assertion release after the second worker exited")

        let reader = ServiceClient(connector: bench.connector)
        let snapshot = try await reader.snapshot()
        let finished = try #require(snapshot.hostedRun)
        #expect(snapshot.runControl == RunControlState(mode: .unattended, itemCount: 2))
        #expect(finished.run == run)
        #expect(finished.items.map(\.item) == ["S-901", "S-902"])
        #expect(finished.items.map(\.step) == ["held for acceptance", "held for acceptance"])
        #expect(finished.stop?.kind == .bound)
        #expect(finished.stop?.taken == 2)
        #expect(!finished.running)
        #expect(wake.counts == [1, 1])
        await bench.service.stop()
    }

    @Test func handAndAutomaticWorkSkipOneAnothersLeases() async throws {
        let wake = WakeAssertions()
        let runner = HostedFixtureRunner()
        var launches = runner.launches.stream.makeAsyncIterator()
        let bench = try await EngineBench.make(hold: true, runner: runner, keepAwake: wake.acquire)
        defer { try? bench.releaseWorker() }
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
        try bench.releaseWorker()
        try #require(await wake.waitForRelease())
        #expect(try await bench.store.runItems(run: run).map(\.item) == ["S-902"])
        #expect(try await bench.store.leaseCount(item: "S-901", repository: repository) == 1)
        #expect(try await bench.store.leaseCount(item: "S-902", repository: repository) == 1)
        await bench.service.stop()
    }

    @Test(arguments: [false, true])
    func eitherStopDrainsTheLeaseAndAdmitsNoOtherWork(now: Bool) async throws {
        let wake = WakeAssertions()
        let runner = HostedFixtureRunner()
        var launches = runner.launches.stream.makeAsyncIterator()
        let bench = try await EngineBench.make(hold: true, runner: runner, keepAwake: wake.acquire)
        defer { try? bench.releaseWorker() }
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
            try bench.releaseWorker()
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
        let bench = try await EngineBench.make(keepAwake: wake.acquire)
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
        let bench = try await EngineBench.make(keepAwake: wake.acquire)
        let reset = RunReset(provider: .codex, at: bench.clock.now.addingTimeInterval(60))
        let schedule = try await bench.client.send(.runControl(.schedule(twoItems, at: reset), requestID: UUID()))
        #expect(schedule.hostedRun?.pending?.reset == reset)
        #expect(wake.counts == [0, 0])
        await bench.client.disconnect()
        await bench.service.stop()

        let restarted = RunService(
            folder: bench.repo.folder.appendingPathComponent("store"), clock: bench.clock,
            home: bench.repo.folder.appendingPathComponent("home"), checkoutGit: bench.repo.git, keepAwake: wake.acquire)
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
        let bench = try await EngineBench.make(keepAwake: wake.acquire)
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

/// Keep the real service, Git and adapter requests. Hold each fake CLI at the process boundary
/// so a worker is released by identity and its progress does not depend on a shell polling a file.
private struct DisconnectFixtureRunner: ProcessRunner {
    let workers: CollisionProcesses

    init() throws {
        workers = try CollisionProcesses(items: ["S-901", "S-902"], fixtureOutcome: "built")
    }

    func start(_ request: ProcessRequest) throws -> RunningProcess {
        guard Provider.allCases.contains(where: { $0.executableName == request.executable.lastPathComponent }),
              request.arguments != ["--version"] else {
            return try SystemProcessRunner().start(request)
        }
        guard let home = request.environment["HOME"],
              request.executable.deletingLastPathComponent().path
                == URL(fileURLWithPath: home).deletingLastPathComponent().appendingPathComponent("bin").path else {
            throw RunHostError("worker did not launch from the fixture bin with its isolated home")
        }
        return try workers.start(request)
    }
}

/// The wrappers hold their processes until the fixture releases them. The runner reports the
/// launch directly so a slow parallel build cannot consume a polling deadline before a lease exists.
private struct HostedFixtureRunner: ProcessRunner {
    let launches = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingOldest(3))

    func start(_ request: ProcessRequest) throws -> RunningProcess {
        let process = try SystemProcessRunner().start(request)
        if Provider.allCases.contains(where: { $0.executableName == request.executable.lastPathComponent }),
           request.arguments != ["--version"] {
            launches.continuation.yield(())
        }
        return process
    }
}

private struct FailedExecution: HostedRunExecution {
    func run() async throws -> RunStop { throw RunHostError("fixture run failed") }
    func requestStop(now: Bool) async {}
}

private final class WakeAssertions: @unchecked Sendable {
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
