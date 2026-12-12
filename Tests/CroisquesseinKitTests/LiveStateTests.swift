import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

/// The queue command's answer, changed by the test while the service runs.
private final class QueueAnswers: @unchecked Sendable {
    private let lock = NSLock()
    private var scripts: [String: FakeProcessRunner.Script] = [:]

    subscript(command: String) -> FakeProcessRunner.Script {
        get { lock.withLock { scripts[command] ?? .exits(127, stderr: "\(command): not found") } }
        set { lock.withLock { scripts[command] = newValue } }
    }

    /// A runner that answers `/bin/sh -c <command>` with the command's script.
    var runner: FakeProcessRunner {
        FakeProcessRunner { request in self[request.arguments.last ?? ""] }
    }
}

/// A work-source answer holding one slice row for each id, in rank order.
private func queue(_ ids: [String]) -> FakeProcessRunner.Script {
    let items = ids.map { id in
        #"{"id":"\#(id)","title":"Item \#(id)","repository":"example/alpha","class":2,"version":"v1.0.0","#
            + #""lane":"LOOP","tier":1,"landing":"origin/master","brief":"SLICES.md","skill":"do-slice"}"#
    }
    return .exits(0, lines: [#"{"format":1,"items":["# + items.joined(separator: ",") + "]}"])
}

private func ids(_ state: QueueState) -> [String] { state.items.map(\.id) }

/// S-77: the agent assembles the window's snapshot from what the store and the work source know.
@Suite struct LiveStateTests {
    @Test func aSetQueueCommandsRowsAreInTheSnapshot() async throws {
        let home = try TemporaryFolder()
        let answers = QueueAnswers()
        answers["queue"] = queue(["S-1", "S-2"])
        let clock = ManualClock()
        let live = LiveState(settings: WorkSourceSettings(queueCommand: "queue"), runner: answers.runner, clock: clock, home: home.url)
        await live.start()
        await live.settled()
        let snapshot = await live.snapshot(accounts: AccountsState(), config: ConfigState(), decisions: DecisionsState())
        #expect(ids(snapshot.queue) == ["S-1", "S-2"])
        #expect(snapshot.queue.queueRead.status == .fresh)
        #expect(snapshot.now == clock.now)
        await live.stop()
    }

    @Test func aChangedAnswerShowsAfterTheIntervalNotBefore() async throws {
        let home = try TemporaryFolder()
        let answers = QueueAnswers()
        answers["queue"] = queue(["S-1"])
        let clock = ManualClock()
        let runner = answers.runner
        let live = LiveState(settings: WorkSourceSettings(queueCommand: "queue"), runner: runner, clock: clock, home: home.url)
        await live.start()
        await live.settled()
        answers["queue"] = queue(["S-1", "S-2"])
        await clock.waitForSleepers(1)
        clock.advance(by: LiveState.queueInterval - .seconds(1))
        #expect(ids(await live.queueState) == ["S-1"])
        #expect(runner.requests.count == 1)
        clock.advance(by: .seconds(1))
        await clock.waitForSleepers(1)
        await live.settled()
        #expect(ids(await live.queueState) == ["S-1", "S-2"])
        #expect(runner.requests.count == 2)
        await live.stop()
    }

    @Test func theSameSettingsSetAgainReadAtOnceAndKeepTheRowsUntilTheAnswer() async throws {
        let home = try TemporaryFolder()
        let answers = QueueAnswers()
        answers["queue"] = queue(["S-1"])
        let runner = answers.runner
        let settings = WorkSourceSettings(queueCommand: "queue")
        let live = LiveState(settings: settings, runner: runner, clock: ManualClock(), home: home.url)
        await live.start()
        await live.settled()
        answers["queue"] = queue(["S-1", "S-2"])
        await live.update(settings)
        await live.settled()
        #expect(ids(await live.queueState) == ["S-1", "S-2"])
        #expect(runner.requests.count == 2)
        await live.stop()
    }

    @Test func changingTheCommandDropsTheOldRowsAndReadsTheNewOne() async throws {
        let home = try TemporaryFolder()
        let answers = QueueAnswers()
        answers["queue"] = queue(["S-1", "S-2"])
        answers["other"] = queue(["S-9"])
        let live = LiveState(settings: WorkSourceSettings(queueCommand: "queue"), runner: answers.runner, clock: ManualClock(), home: home.url)
        await live.start()
        await live.settled()
        await live.update(WorkSourceSettings(queueCommand: "other"))
        #expect(ids(await live.queueState) == [])
        await live.settled()
        #expect(ids(await live.queueState) == ["S-9"])
        await live.stop()
    }

    @Test func aFailingCommandKeepsTheLastGoodRowsAndCarriesItsError() async throws {
        let home = try TemporaryFolder()
        let answers = QueueAnswers()
        answers["queue"] = queue(["S-1", "S-2"])
        let clock = ManualClock()
        let live = LiveState(settings: WorkSourceSettings(queueCommand: "queue"), runner: answers.runner, clock: clock, home: home.url)
        await live.start()
        await live.settled()
        answers["queue"] = .exits(3, stderr: "backlog is locked")
        await clock.waitForSleepers(1)
        clock.advance(by: LiveState.queueInterval)
        await clock.waitForSleepers(1)
        await live.settled()
        let state = await live.queueState
        #expect(ids(state) == ["S-1", "S-2"])
        #expect(state.queueRead.status == .stale)
        #expect(state.queueRead.failure?.problem == .exited(3, stderr: "backlog is locked"))
        await live.stop()
    }

    @Test(.timeLimit(.minutes(1)))
    func aQueueCommandThatHasNotAnsweredDoesNotDelayASnapshotRequest() async throws {
        let folder = try TemporaryFolder()
        let home = try TemporaryFolder()
        let answers = QueueAnswers()
        answers["hangs"] = FakeProcessRunner.Script(ending: .hangs)
        let service = RunService(folder: folder.url, clock: ManualClock(), home: home.url, processRunner: answers.runner)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()
        try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: "hangs")))
        let snapshot = try await client.snapshot()
        #expect(snapshot.queue.items.isEmpty)
        #expect(snapshot.queue.queueRead.isSet)
        #expect(snapshot.queue.queueRead.status == .notRead)
        await service.stop()
    }

    @Test func theServicesSnapshotCarriesTheStoreAndTheQueue() async throws {
        let folder = try TemporaryFolder()
        let home = try TemporaryFolder()
        let decision = Decision(
            at: Date(timeIntervalSince1970: 1_800_000_000), run: "run-20270115T080000Z", item: "S-1",
            repository: "example/alpha", account: .codex, reason: "chosen by hand")
        let store = try Store(folder: folder.url)
        try await store.recordDecision(decision)
        await store.close()
        let answers = QueueAnswers()
        answers["queue"] = queue(["S-1"])
        let clock = ManualClock()
        let service = RunService(folder: folder.url, clock: clock, home: home.url, processRunner: answers.runner)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()
        try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: "queue")))
        await service.liveState().settled()
        let snapshot = try await client.snapshot()
        let state = await service.state()
        #expect(ids(snapshot.queue) == ["S-1"])
        #expect(snapshot.accounts == state.accounts)
        #expect(snapshot.accounts.accounts.count == 2)
        #expect(snapshot.config == state.config)
        #expect(snapshot.decisions == DecisionsState([decision]))
        #expect(snapshot.now == clock.now)
        await service.stop()
    }

    /// A snapshot part nobody connected fails here: each property is filled by `LiveState` or
    /// named, with the slice that fills it, in `LiveState.unconnected`.
    @Test func everySnapshotPropertyIsFilledOrNamedWithTheSliceThatFillsIt() {
        let properties = Set(Mirror(reflecting: CroisquesseinSnapshot()).children.compactMap(\.label))
        let named = Set(LiveState.unconnected.keys)
        #expect(LiveState.filled.isDisjoint(with: named))
        #expect(properties.subtracting(LiveState.filled).subtracting(named) == [], "connected by no slice")
        #expect(LiveState.filled.union(named).subtracting(properties) == [], "not a snapshot property")
        #expect(LiveState.unconnected == [
            "ledger": "S-78", "remoteCI": "S-78", "sessions": "S-84", "rules": "S-89", "metrics": "S-91",
        ])
    }
}
