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
            "sessions": "S-84", "runControl": "S-87", "runCheckpoint": "S-88", "inbox": "S-88", "rules": "S-89", "metrics": "S-91",
            "journeys": "S-92",
            "improvements": "S-91",
        ])
    }
}

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }
private let noon = date("2026-12-10T12:00:00Z")

private func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// A running service over a fresh store and home, on a manual clock at noon, with the real
/// process runner so the fixture CI command runs.
private struct LiveService {
    let folder: TemporaryFolder
    let home: TemporaryFolder
    let clock: ManualClock
    let service: RunService
    let client: ServiceClient
    /// Claude Code's status file in the temporary home.
    var statusFile: URL { home.url.appendingPathComponent("status.json") }

    init(folder: TemporaryFolder? = nil) throws {
        self.folder = try folder ?? TemporaryFolder()
        home = try TemporaryFolder()
        clock = ManualClock(now: noon)
        service = RunService(folder: self.folder.url, clock: clock, home: home.url)
        client = ServiceClient(connector: InProcessServiceConnector(service: service))
    }

    /// Puts the usage fixture `name` where Claude Code's status line would write it.
    func writeStatus(_ name: String) throws {
        try? FileManager.default.removeItem(at: statusFile)
        try FileManager.default.copyItem(at: Repository.fixture("usage/\(name)"), to: statusFile)
    }

    /// Both fixture sources: the status file above and the fixture Codex sessions folder.
    var fixtureUsage: UsageSettings {
        UsageSettings(claudeStatusFile: statusFile.path, codexSessions: Repository.fixture("usage/codex-sessions").path)
    }

    /// Moves the clock one heartbeat on and waits for the beat and any ledger read it started.
    func beat() async {
        await clock.waitForSleepers(1)
        clock.advance(by: RunService.heartbeatInterval)
        await clock.waitForSleepers(1)
        await service.liveState().settled()
    }

    func ledger() async throws -> LedgerState {
        try await client.snapshot().ledger
    }
}

/// S-78: the agent owns one usage ledger and one remote CI queue, and the window's snapshot
/// carries what each last read.
@Suite struct LiveUsageTests {
    @Test func bothAccountsReportedWindowsAreInTheSnapshotWithTheirSourceAndAge() async throws {
        let live = try LiveService()
        try live.writeStatus("claude-status-forty.json")
        try await live.client.send(.setUsageSettings(live.fixtureUsage))
        await live.service.start()
        await live.service.liveState().settled()
        let snapshot = try await live.client.snapshot()
        let claude = try #require(snapshot.ledger.account(.claudeCode))
        #expect(claude.window(.fiveHour).usedPercent == 40)
        #expect(claude.window(.weekly).usedPercent == 20)
        #expect(claude.windows.map(\.sourceName) == ["reported", "reported"])
        #expect(claude.window(.fiveHour).observedAt == noon)
        let codex = try #require(snapshot.ledger.account(.codex))
        #expect(codex.windows.map(\.sourceName) == ["reported", "reported"])
        #expect(codex.window(.fiveHour).usedPercent == 37.5)
        #expect(snapshot.ledger.bestAccount == nil) // S-83 gives it a dispatcher
        // The age is the snapshot's now less the time each figure was observed.
        await live.beat()
        let later = try await live.client.snapshot()
        let observed = try #require(later.ledger.account(.claudeCode)?.window(.fiveHour).observedAt)
        #expect(try #require(later.now).timeIntervalSince(observed) == RunService.heartbeatInterval.timeInterval)
        await live.service.stop()
    }

    @Test func aChangedStatusFileChangesTheFigureAfterTheIntervalNotBefore() async throws {
        let live = try LiveService()
        try live.writeStatus("claude-status-forty.json")
        try await live.client.send(.setUsageSettings(live.fixtureUsage))
        await live.service.start()
        await live.service.liveState().settled()
        try live.writeStatus("claude-status-five-hour.json")
        await live.beat() // 30 seconds: not yet due
        #expect(try await live.ledger().account(.claudeCode)?.window(.fiveHour).usedPercent == 40)
        await live.beat() // a minute since the last read
        let claude = try #require(try await live.ledger().account(.claudeCode))
        #expect(claude.window(.fiveHour).usedPercent == 64)
        #expect(claude.window(.fiveHour).observedAt == noon.addingTimeInterval(LiveState.ledgerInterval.timeInterval))
        await live.service.stop()
    }

    @Test func theSameSettingsSetAgainReadTheSourcesAtOnce() async throws {
        let live = try LiveService()
        try live.writeStatus("claude-status-forty.json")
        try await live.client.send(.setUsageSettings(live.fixtureUsage))
        await live.service.start()
        await live.service.liveState().settled()
        try live.writeStatus("claude-status-five-hour.json")
        try await live.client.send(.setUsageSettings(live.fixtureUsage))
        await live.service.liveState().settled()
        #expect(try await live.ledger().account(.claudeCode)?.window(.fiveHour).usedPercent == 64)
        await live.service.stop()
    }

    @Test func anUnreadableSourceKeepsTheLastFigureWithItsFailure() async throws {
        let live = try LiveService()
        try live.writeStatus("claude-status-forty.json")
        try await live.client.send(.setUsageSettings(live.fixtureUsage))
        await live.service.start()
        await live.service.liveState().settled()
        try live.writeStatus("claude-status-malformed.json")
        await live.beat()
        await live.beat()
        let claude = try #require(try await live.ledger().account(.claudeCode))
        #expect(claude.window(.fiveHour).usedPercent == 40)
        #expect(claude.window(.fiveHour).sourceName == "reported")
        let failure = try #require(claude.failure)
        #expect(failure.reason.contains("is not Claude Code's status JSON"))
        await live.service.stop()
    }

    @Test func anUnsetSourceReadsNoDataNeverZero() async throws {
        let live = try LiveService()
        try await live.client.send(.setUsageSettings(UsageSettings(claudeStatusFile: "", codexSessions: "")))
        await live.service.start()
        await live.service.liveState().settled()
        for account in try await live.ledger().accounts {
            #expect(account.windows.map(\.sourceName) == ["no data", "no data"])
            #expect(account.windows.allSatisfy { $0.usedPercent == nil })
            #expect(account.note == "no usage source set")
        }
        await live.service.stop()
    }

    @Test func aMissingStatusFileReadsNoDataAndSaysWhy() async throws {
        let live = try LiveService()
        try await live.client.send(.setUsageSettings(live.fixtureUsage))
        await live.service.start()
        await live.service.liveState().settled()
        let claude = try #require(try await live.ledger().account(.claudeCode))
        #expect(claude.windows.map(\.sourceName) == ["no data", "no data"])
        #expect(claude.note?.hasPrefix("no status file at") == true)
        await live.service.stop()
    }

    @Test func aRelaunchedServiceKeepsACoolingAccountCoolingFromTheStore() async throws {
        let folder = try TemporaryFolder()
        let until = noon.addingTimeInterval(3600)
        let store = try Store(folder: folder.url)
        try await store.setUsageSettings(UsageSettings(claudeStatusFile: "", codexSessions: ""))
        try await store.setCooldowns([
            .codex: Cooldown(window: .fiveHour, since: noon.addingTimeInterval(-600), until: until, basis: .stated),
        ])
        await store.close()
        let live = try LiveService(folder: folder)
        await live.service.start()
        await live.service.liveState().settled()
        let codex = try #require(try await live.ledger().account(.codex))
        #expect(codex.cooldown?.until == until)
        #expect(codex.eligibility == .cooling(until: until))
        #expect(codex.window(.fiveHour).sourceName == "inferred")
        #expect(codex.window(.fiveHour).usedPercent == 100)
        await live.service.stop()
    }

    @Test func theFixtureCICommandsQueueIsInTheSnapshot() async throws {
        let live = try LiveService()
        let command = quoted(Repository.fixture("bin/ci-queue").path) + " "
            + quoted(Repository.fixture("forge/ci-saturated.json").path)
        await live.service.start()
        try await live.client.send(.setRemoteCISettings(RemoteCISettings(command: command)))
        await live.service.liveState().settled() // the read a changed command starts with
        let snapshot = try await live.client.snapshot()
        #expect(snapshot.remoteCI.read.status == .fresh, "\(String(describing: snapshot.remoteCI.read.failure))")
        #expect(snapshot.remoteCI.runnerKinds(at: snapshot.now).map(\.name) == ["macos-latest", "ubuntu-latest"])
        let macOS = snapshot.remoteCI.runnerKind("macos-latest", at: snapshot.now)
        #expect((macOS.running, macOS.queued, macOS.sourceName) == (5, 12, "reported"))
        await live.service.stop()
    }

    @Test func noCICommandReadsNoDataNeverZero() async throws {
        let live = try LiveService()
        await live.service.start()
        let snapshot = try await live.client.snapshot()
        #expect(!snapshot.remoteCI.read.isSet)
        #expect(snapshot.remoteCI.runnerKinds(at: snapshot.now).isEmpty)
        let kind = snapshot.remoteCI.runnerKind("macos-latest", at: snapshot.now)
        #expect(kind.running == nil && kind.queued == nil)
        #expect(kind.sourceName == "no data")
        await live.clock.waitForSleepers(1)
        #expect(live.clock.sleeperCount == 1) // only the heartbeat waits on the clock
        await live.service.stop()
    }
}
