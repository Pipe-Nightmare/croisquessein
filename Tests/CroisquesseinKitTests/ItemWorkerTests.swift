import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI or command from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL
private let noon = try! Date("2026-12-10T12:00:00Z", strategy: .iso8601)

/// `text` quoted for `/bin/sh`.
private func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// What a test's watch saw, kept across the supervision's task.
private actor Seen {
    var providers: [Provider] = []
    var snapshotsWhileRunning: [String?] = []
    var checks = 0

    func supervised(_ provider: Provider) { providers.append(provider) }
    func snapshot(_ snapshot: String?) { snapshotsWhileRunning.append(snapshot) }
    @discardableResult
    func checked() -> Int {
        checks += 1
        return checks
    }
}

/// A repository, a store whose accounts have both passed their canary, both fake CLIs, a work
/// source over a queue file, and a run folder, on one `ManualClock` at noon: the dispatch half of
/// a run, so a test can hand `ItemWorker` a started item.
private struct Bench {
    let repo: TempRepo
    let clock: ManualClock
    let store: Store
    let runFolder: RunFolder
    let queueFile: URL

    var home: URL { repo.folder.appendingPathComponent("home", isDirectory: true) }

    static func make(order: AccountOrder = AccountOrder(places: [.claudeCode: 1, .codex: 2])) async throws -> Bench {
        let repo = try await TempRepo.make()
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        let value = CanaryValue("cq-current")
        for provider in Provider.allCases {
            try await store.recordCanaryRender(value, for: provider, at: noon - 600)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: noon - 300, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
        try await store.setPromptSettings(PromptSettings(templates: [.slice: "Run /do-slice {id} ({title})."]))
        try await store.setAccountOrder(order)
        let queueFile = repo.folder.appendingPathComponent("queue.json")
        try FileManager.default.copyItem(at: Repository.fixture("queues/unattended.json"), to: queueFile)
        try FileManager.default.createDirectory(
            at: repo.folder.appendingPathComponent("home", isDirectory: true), withIntermediateDirectories: true)
        return Bench(
            repo: repo, clock: ManualClock(now: noon), store: store,
            runFolder: RunFolder(root: repo.folder.appendingPathComponent("runs", isDirectory: true), startedAt: noon),
            queueFile: queueFile)
    }

    /// A stream file of `lines` in the bench's folder.
    func stream(_ lines: [String]) throws -> URL {
        let url = repo.folder.appendingPathComponent("stream-\(UUID().uuidString).jsonl")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    func environment(_ stream: URL) -> [String: String] {
        ["PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path, "CROISQUESSEIN_FIXTURE": stream.path]
    }

    /// The fake Claude Code and Codex, replaying the streams named, fixture names or files.
    func adapters(claude: URL, codex: URL = Repository.fixture("streams/codex-landed.jsonl")) -> [any AgentAdapter] {
        [
            ClaudeAdapter(
                executable: fixtureBin.appendingPathComponent("claude"), runner: SystemProcessRunner(), clock: clock,
                environment: environment(claude), grace: .seconds(10), policy: .fixture(.claudeCode)),
            CodexAdapter(
                executable: fixtureBin.appendingPathComponent("codex"), runner: SystemProcessRunner(), clock: clock,
                environment: environment(codex), grace: .seconds(10), policy: .fixture(.codex)),
        ]
    }

    /// Sets the runaway settings' lease status command to the fixture printing `leases/<fixture>`.
    func setLease(_ fixture: String) async throws {
        let command = [fixtureBin.appendingPathComponent("lease-status"), Repository.fixture("leases/\(fixture)")]
            .map { quoted($0.standardizedFileURL.path) }.joined(separator: " ") + " --repo {worktree}"
        try await store.setRunawaySettings(RunawaySettings(leaseStatusCommand: command))
    }

    /// Dispatches the queue's first row through Dispatch, as a run's boundary does, and returns the
    /// started item, the dispatcher and the queue read.
    func dispatch(_ adapters: [any AgentAdapter]) async throws -> (Dispatched, Dispatcher, [QueueItem]) {
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: "\(quoted(fixtureBin.appendingPathComponent("queue").path)) "
                + quoted(queueFile.path)),
            runner: SystemProcessRunner(), clock: clock, home: home)
        let clone = repo.clone
        let dispatcher = Dispatcher(
            store: store, ledger: try await Ledger(store: store, sources: [], probes: [], clock: clock),
            workSource: source,
            worktrees: WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock),
            adapters: adapters, checkout: { _ in clone }, runFolder: runFolder, clock: clock)
        let queue = await source.itemBoundary()
        let row = try #require(queue.items.first.map(Tiers.judged))
        guard case .started(let dispatched) = try await dispatcher.dispatch(item: row) else {
            Issue.record("not started")
            throw CancellationError()
        }
        return (dispatched, dispatcher, queue.items)
    }

    /// Rewrites the queue file with the rows of the fixture whose ids are in `ids`, in that order.
    func writeQueue(_ ids: [String], waits: [String: [String]] = [:]) throws {
        var object = try #require(try JSONSerialization.jsonObject(
            with: Data(contentsOf: Repository.fixture("queues/unattended.json"))) as? [String: Any])
        let rows = try #require(object["items"] as? [[String: Any]])
        object["items"] = ids.compactMap { id -> [String: Any]? in
            guard var row = rows.first(where: { $0["id"] as? String == id }) else { return nil }
            if let waiting = waits[id] { row["waitsOnItems"] = waiting }
            return row
        }
        try JSONSerialization.data(withJSONObject: object).write(to: queueFile)
    }
}

/// Reads `supervision`'s progress and, once the session's first message is in, moves the clock to
/// each check in turn, calling `onCheck` after each, until `checks` checks are in; then stops the
/// session cleanly and reads the progress to its end. A session that ends first just ends.
private func drive(
    _ supervision: RunawaySupervision, clock: ManualClock, checks: Int, onCheck: @Sendable () async -> Void = {}
) async {
    var sawMessage = false
    var pending: Date?
    var seen = 0
    for await progress in supervision.progress {
        switch progress {
        case .message: sawMessage = true
        case .waiting(let until): pending = until
        case .check:
            seen += 1
            await onCheck()
            if seen == checks { await supervision.stop() }
        case .fired, .ended: break
        }
        guard sawMessage, seen < checks, let until = pending else { continue }
        pending = nil
        clock.advance(to: until)
    }
}

private let claudeInit = #"{"type":"system","subtype":"init","session_id":"t-82","model":"claude-fixture-1"}"#

/// A Codex stream calling the same command six times in a row, then hanging.
private let codexRepeating: [String] = [#"{"type":"thread.started","thread_id":"0199a213-81c0-7800-8aa1-fixture00082"}"#,
    #"{"type":"turn.started"}"#,
    #"{"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"Picking up where Claude Code stopped."}}"#]
    + (1...6).map {
        #"{"type":"item.started","item":{"id":"item_\#($0)","type":"command_execution","command":"bash -lc 'git status --short'","aggregated_output":"","exit_code":null,"status":"in_progress"}}"#
    } + ["#hang"]

/// One test at a time: each runs fake CLIs and git beside time-limited suites.
@Suite(.serialized) struct ItemWorkerTests {
    @Test func aNormalWorkerConfirmsLandedThroughTheConfiguredRepositorysPublication() async throws {
        let bench = try await Bench.make()
        let (dispatched, dispatcher, queue) = try await bench.dispatch(
            bench.adapters(claude: Repository.fixture("streams/claude-landed.jsonl")))
        let branch = WorktreeManager.branch(for: dispatched.item.id)
        let at = bench.clock.now.timeIntervalSince1970
        try lockkeeperFixture("idle") {
            $0["observed_at"] = at
            $0["expires_at"] = at + 60
            $0["items"] = [["branch": branch, "state": "landed", "status_code": 0, "detail": ""]]
        }.write(to: bench.home.appendingPathComponent(QueueObservation.filename))
        try await bench.store.setMergeQueueSettings(MergeQueueSettings(rows: [
            .init(repository: dispatched.item.repository, key: "example", home: "~"),
        ]))

        let result = try await ItemWorker(dispatcher: dispatcher, git: bench.repo.git, home: bench.home)
            .work(dispatched, startedAt: noon, queue: queue)
        #expect(result.action?.step == .closed)
        #expect(result.action?.reason == "Lockkeeper says landed")
        #expect(result.action?.journey?.state == .landed)
    }

    @Test func aSessionRepeatingACallIsStoppedParkedWithTheRuleAndItsLeaseReleased() async throws {
        let bench = try await Bench.make()
        let (dispatched, dispatcher, queue) = try await bench.dispatch(
            bench.adapters(claude: Repository.fixture("streams/runaway-repeat.jsonl")))
        #expect(try await bench.store.liveLease(item: "S-901", repository: "example/alpha") != nil)
        let worked = try await ItemWorker(dispatcher: dispatcher, git: bench.repo.git, home: bench.home)
            .work(dispatched, startedAt: noon, queue: queue)

        #expect(worked.step == "park")
        #expect(worked.reason.hasPrefix("repetition: "))
        #expect(worked.sessions.count == 1)
        #expect(worked.sessions.first?.runaway?.rule == "repetition")
        #expect(worked.sessions.first?.exit == .killed)
        let parked = try await bench.store.parkedItems(item: "S-901")
        #expect(parked.map(\.reason) == ["repetition"])
        #expect(worked.parked == parked.first)
        #expect(worked.outcomes == ["S-901: parked by the repetition rule (\(parked.first?.detail ?? ""))"])
        #expect(try await bench.store.liveLease(item: "S-901", repository: "example/alpha") == nil)
        // A runaway stop never reaches S-41's outcomes: the log has the dispatch and the park only.
        #expect(try await bench.store.latestOutcome(item: "S-901") == nil)
        let decisions = try await bench.store.decisions(item: "S-901")
        #expect(decisions.map(\.kind) == [.dispatch, .park])
        #expect(decisions[1].reason.hasPrefix("stopped by the repetition rule on Claude Code: "))
    }

    @Test func aSessionQuietWhileTheFixtureLeaseIsWaitedOnKeepsRunning() async throws {
        let bench = try await Bench.make()
        try await bench.setLease("waiting.json")
        let (dispatched, dispatcher, queue) = try await bench.dispatch(
            bench.adapters(claude: Repository.fixture("streams/lease-wait.jsonl")))
        let clock = bench.clock
        let seen = Seen()
        // Twenty quiet minutes, five past the no-progress period, then a stop from outside the rules.
        let worked = try await ItemWorker(
            dispatcher: dispatcher, git: bench.repo.git, home: bench.home,
            watch: { supervision in await drive(supervision, clock: clock, checks: 20, onCheck: { await seen.checked() }) }
        ).work(dispatched, startedAt: noon, queue: queue)

        #expect(await seen.checks == 20)
        #expect(bench.clock.now == noon + 1200)
        let session = try #require(worked.sessions.first)
        #expect(session.runaway == nil)
        #expect(session.lease?.use == .waitedOn)
        #expect(worked.parked == nil)
        #expect(try await bench.store.parkedItems(item: "S-901").isEmpty)
        #expect(try await bench.store.liveLease(item: "S-901", repository: "example/alpha") == nil)
    }

    @Test func anIntervalSnapshotExistsWhileASessionOfTwoIntervalsIsStillRunning() async throws {
        let bench = try await Bench.make()
        try await bench.setLease("waiting.json")
        let (dispatched, dispatcher, queue) = try await bench.dispatch(
            bench.adapters(claude: Repository.fixture("streams/lease-wait.jsonl")))
        let worktree = URL(fileURLWithPath: dispatched.worktree.path, isDirectory: true)
        let repo = bench.repo
        let clock = bench.clock
        let seen = Seen()
        let worked = try await ItemWorker(
            dispatcher: dispatcher, git: repo.git, home: bench.home,
            watch: { supervision in
                await drive(supervision, clock: clock, checks: 2, onCheck: {
                    await seen.snapshot(try? await Snapshotter(git: repo.git, clock: clock).latest("S-901", in: worktree))
                    // The agent edits a file between the first check and the second.
                    if await seen.checked() == 1 { try? repo.write("WIP.md", "Half done.\n", in: worktree) }
                })
            }
        ).work(dispatched, startedAt: noon, queue: queue)

        let snapshots = await seen.snapshotsWhileRunning
        #expect(snapshots.count == 2)
        #expect(snapshots.first == .some(nil), "nothing changed by the first check, so no snapshot yet")
        let second = try #require(snapshots.last ?? nil, "the second check's interval snapshot, the session still running")
        let files = try await repo.git.run(["ls-tree", "-r", "--name-only", second], in: worktree)
        #expect(files.contains("WIP.md"))
        #expect(worked.sessions.count == 1)
        #expect(worked.sessions.first?.runaway == nil)
    }

    @Test func aSessionResumedOnTheOtherAccountIsSupervisedThere() async throws {
        let bench = try await Bench.make()
        // S-902 waits on S-901, so S-901 blocks others and resumes at once on Codex, which repeats a call.
        try bench.writeQueue(["S-901", "S-902"], waits: ["S-902": ["S-901"]])
        let (dispatched, dispatcher, queue) = try await bench.dispatch(bench.adapters(
            claude: Repository.fixture("streams/claude-limit.jsonl"), codex: try bench.stream(codexRepeating)))
        let seen = Seen()
        let worked = try await ItemWorker(
            dispatcher: dispatcher, git: bench.repo.git, home: bench.home,
            watch: { supervision in
                for await _ in supervision.progress {}
                if let outcome = try? await supervision.outcome() { await seen.supervised(outcome.record.account) }
            }
        ).work(dispatched, startedAt: noon, queue: queue)

        #expect(await seen.providers == [.claudeCode, .codex])
        #expect(worked.accounts == [.claudeCode, .codex])
        #expect(worked.resumes.count == 1)
        #expect(worked.sessions.map(\.exit.name) == ["limit reached", "killed"])
        #expect(worked.sessions.last?.runaway?.rule == "repetition")
        #expect(worked.step == "park")
        #expect(try await bench.store.parkedItems(item: "S-901").map(\.account) == [.codex])
        #expect(try await bench.store.decisions(item: "S-901").map(\.kind) == [.dispatch, .resume, .park])
        #expect(try await bench.store.liveLease(item: "S-901", repository: "example/alpha") == nil)
    }

    @Test func eachSessionIsStoredOnce() async throws {
        let bench = try await Bench.make()
        try bench.writeQueue(["S-901", "S-902"], waits: ["S-902": ["S-901"]])
        let (dispatched, dispatcher, queue) = try await bench.dispatch(
            bench.adapters(claude: Repository.fixture("streams/claude-limit.jsonl")))
        let worked = try await ItemWorker(dispatcher: dispatcher, git: bench.repo.git, home: bench.home)
            .work(dispatched, startedAt: noon, queue: queue)

        #expect(worked.sessions.map(\.exit.name) == ["limit reached", "completed"])
        #expect(worked.step == "closed")
        let stored = try await bench.store.sessions(item: "S-901")
        #expect(stored.count == 2)
        #expect(stored.map(\.account) == [.claudeCode, .codex])
        #expect(Set(stored.compactMap(\.folder)).count == 2)
        // Each was supervised: its lease use is recorded, read as not read with no command set.
        #expect(stored.allSatisfy { $0.lease == LeaseRecord(use: .notRead) })
    }

    @Test func aFailureAfterLaunchStillReleasesTheLease() async throws {
        let bench = try await Bench.make()
        let (dispatched, dispatcher, queue) = try await bench.dispatch(
            bench.adapters(claude: Repository.fixture("streams/claude-landed.jsonl")))
        // Outcome settings that cannot be read make acting on the outcome throw, after the session ended.
        try await bench.store.setSetting("not json", for: OutcomeSettings.settingKey)
        await #expect(throws: (any Error).self) {
            try await ItemWorker(dispatcher: dispatcher, git: bench.repo.git, home: bench.home)
                .work(dispatched, startedAt: noon, queue: queue)
        }
        #expect(try await bench.store.liveLease(item: "S-901", repository: "example/alpha") == nil)
        #expect(try await bench.store.sessions(item: "S-901").count == 1)
        let attempt = try #require(try await bench.store.attempts().first)
        #expect(attempt.reportedOutcome == nil)
        #expect(attempt.missing.contains("outcome"))
        #expect(try await bench.store.sessions(item: "S-901").first?.receipt?.contains("Outcome: landed") == true)
    }
}
