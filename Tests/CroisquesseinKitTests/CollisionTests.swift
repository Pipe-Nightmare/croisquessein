import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// Controls when each worker finishes through the adapters' normal process interface.
struct CollisionProcesses: ProcessRunner {
    struct Child: Sendable {
        let group: Int32
        let lines = AsyncStream.makeStream(of: String.self)
        let exit = ProcessExitPromise()

        func finish(_ result: ProcessExit = ProcessExit(.exited(0))) {
            lines.continuation.finish()
            exit.resolve(result)
        }
    }

    let launches = AsyncStream.makeStream(of: String.self)
    let children: [String: Child]
    private let codexOutput: [String]
    private let claudeOutput: [String]

    init(items: [String], claude: String = "claude-landed.jsonl", fixtureOutcome: String = "landed") throws {
        children = Dictionary(uniqueKeysWithValues: items.enumerated().map {
            ($0.element, Child(group: Int32(90_001 + $0.offset)))
        })
        codexOutput = try Self.output("codex-landed.jsonl", fixtureOutcome: fixtureOutcome)
        claudeOutput = try Self.output(claude, fixtureOutcome: fixtureOutcome)
    }

    private static func output(_ file: String, fixtureOutcome: String) throws -> [String] {
        try String(contentsOf: Repository.fixture("streams/\(file)"), encoding: .utf8)
            .split(separator: "\n").filter { $0 != "#worker-gate" }
            .map { $0.replacingOccurrences(of: "Outcome: landed", with: "Outcome: \(fixtureOutcome)") }
    }

    func adapters(clock: ManualClock) -> [any AgentAdapter] {
        [
            CodexAdapter(executable: Repository.fixture("bin/codex"), runner: self, clock: clock, environment: [:]),
            ClaudeAdapter(executable: Repository.fixture("bin/claude"), runner: self, clock: clock, environment: [:]),
        ]
    }

    func start(_ request: ProcessRequest) throws -> RunningProcess {
        guard let folder = request.workingDirectory?.lastPathComponent,
              let (item, child) = children.first(where: { folder.hasSuffix("-" + $0.key) }) else {
            throw ProcessRunnerError.couldNotStart(path: request.executable.path, reason: "unexpected worker")
        }
        let output = request.executable.lastPathComponent == "claude" ? claudeOutput : codexOutput
        output.forEach { child.lines.continuation.yield($0) }
        launches.continuation.yield(item)
        return RunningProcess(
            processID: child.group, processGroup: child.group, lines: child.lines.stream,
            exit: { await child.exit.value() }, signal: { child.finish(ProcessExit(.signalled($0))) })
    }

    func finishAll() {
        for child in children.values { child.finish() }
    }

    func run(_ loop: UnattendedRun) async throws -> RunStop {
        defer { launches.continuation.finish() }
        return try await loop.run()
    }
}

@Suite(.serialized) struct CollisionTests {
    @Test func collisionClaimsComparePathComponentsAndLandings() {
        let alpha = row(paths: ["Sources/Alpha/**"], landing: "first")
        #expect(CollisionTest.reason(row(paths: ["Sources/Alphabets/File"], landing: "second"), against: alpha) == nil)
        #expect(CollisionTest.reason(row(paths: ["Sources/Beta/**"], landing: "second"), against: alpha) == nil)
        #expect(CollisionTest.reason(row(paths: ["/repo/Sources/Alpha/Child"], landing: "second"), against: alpha) != nil)
        #expect(CollisionTest.reason(row(paths: ["/repo/Beta"], landing: "second"),
            against: row(paths: ["/repo/Alpha"], landing: "first")) == nil)
        #expect(CollisionTest.reason(row(paths: ["./sources/ALPHA/File"], landing: "second"), against: alpha)?
            .contains("overlapping owned paths") == true)
        #expect(CollisionTest.reason(alpha, against: row(paths: ["Sources/Alpha/File"], landing: "second"))?
            .contains("overlapping owned paths") == true)
        #expect(CollisionTest.reason(row(paths: ["Sources/Beta"], landing: " first "), against: alpha)
            == "shared landing first")
        #expect(CollisionTest.reason(row(paths: ["Sources/Beta"], landing: ""), against: alpha)
            == "one item has no landing claim")
        #expect(CollisionTest.reason(row(paths: ["Sources/Beta"], landing: "second", placement: .lastAlone), against: alpha)
            == "one item is marked to run alone")
    }

    @Test(arguments: [[], [""], ["Sources/*/File"], ["Sources/../Beta"]])
    func absentOrAmbiguousPathClaimsRunAlone(_ paths: [String]) {
        let unknown = row(paths: paths, landing: "first")
        let known = row(paths: ["Sources/Beta/**"], landing: "second")
        #expect(CollisionTest.reason(unknown, against: known) == "one item has no usable owned paths")
        #expect(CollisionTest.reason(known, against: unknown) == "one item has no usable owned paths")
    }

    @Test(.timeLimit(.minutes(3))) func defaultTwoShareTheSameAccountAndTheThirdWaits() async throws {
        let bench = try await RunLoopBench.make(queue: "queues/two-workers.json")
        let ids = ["S-901", "S-902", "S-903"]
        let processes = try CollisionProcesses(items: ids)
        let loop = try await bench.loop(.items(3), adapters: processes.adapters(clock: bench.clock))
        async let result = processes.run(loop)
        defer { processes.finishAll() }
        var launches = processes.launches.stream.makeAsyncIterator()
        try #require(await launches.next() == "S-901")
        try #require(await launches.next() == "S-902")

        try await waitForBlockedWorker("S-903", blockedBy: "2-worker", running: 2, in: loop)
        let live = await loop.activeSessions
        #expect(live.map(\.item) == ["S-901", "S-902"])
        #expect(Set(live.map(\.processGroup)).count == 2)
        #expect(Set(live.compactMap(\.worktree)).count == 2)
        for item in ["S-901", "S-902"] {
            let lease = try await bench.store.liveLease(item: item, repository: "example/alpha")
            #expect(lease?.account == .codex)
        }
        #expect(try await bench.store.liveLease(item: "S-903", repository: "example/alpha") == nil)

        // The later start exits first. The next launch event follows exit capture and lease release.
        let first = try #require(processes.children["S-901"])
        let second = try #require(processes.children["S-902"])
        #expect(first.exit.current == nil && second.exit.current == nil)
        second.finish()
        try #require(await launches.next() == "S-903")
        #expect(await loop.items.map(\.item) == ["S-902"])
        #expect(try await bench.store.liveLease(item: "S-902", repository: "example/alpha") == nil)
        #expect(try await bench.store.liveLease(item: "S-903", repository: "example/alpha")?.account == .codex)
        #expect(first.exit.current == nil)
        let third = try #require(processes.children["S-903"])
        third.finish()
        first.finish()
        let stop = try await result
        #expect(stop.kind == .bound && stop.taken == 3)
        #expect(await loop.items.map(\.item) == ids)
        #expect(await loop.items.map(\.number) == [1, 2, 3])
        #expect(try await bench.store.runItems(run: await loop.run).map(\.item) == ids)
        #expect(try await bench.store.decisions(item: "S-904").isEmpty)
        #expect(try await bench.store.decisions() == DecisionLog.read(runFolder: bench.runFolder.url))
    }

    @Test(.timeLimit(.minutes(1))) func explicitThirdWorkerRequestStartsThreeButTheFourthWaits() async throws {
        let bench = try await RunLoopBench.make(queue: "queues/two-workers.json")
        #expect(try await bench.store.workerPoolSettings() == WorkerPoolSettings())
        let requested = WorkerPoolSettings(allowThirdWorker: true)
        let processes = try CollisionProcesses(items: ["S-901", "S-902", "S-903", "S-904"])
        let loop = try await bench.loop(.items(4), adapters: processes.adapters(clock: bench.clock))
        async let result = processes.run(loop)
        defer { processes.finishAll() }
        var launches = processes.launches.stream.makeAsyncIterator()
        try #require(await launches.next() == "S-901")
        try #require(await launches.next() == "S-902")
        try await waitForBlockedWorker("S-903", blockedBy: "2-worker", running: 2, in: loop)
        try await bench.store.setWorkerPoolSettings(requested)
        #expect(try await bench.store.workerPoolSettings() == requested)
        try #require(await launches.next() == "S-903")
        try await waitForBlockedWorker("S-904", blockedBy: "3-worker", running: 3, in: loop)
        #expect(await loop.activeSessions.map(\.item) == ["S-901", "S-902", "S-903"])
        for item in ["S-901", "S-902", "S-903"] {
            try #require(processes.children[item]).finish()
        }
        try #require(await launches.next() == "S-904")
        try #require(processes.children["S-904"]).finish()
        let stop = try await result
        #expect(stop.taken == 4)
        let ledger = try RunFolder.ledger(runFolder: bench.runFolder.url)
        #expect(ledger.contains { $0.item == "S-903" && $0.reason.contains("explicit third-worker request") })
        #expect(ledger.contains { $0.item == "S-904" && $0.reason.contains("3-worker limit") })
    }

    @Test(.timeLimit(.minutes(1))) func theCollidingWorkerWaitsForTheFirstOutcomeAndLeaseRelease() async throws {
        let bench = try await RunLoopBench.make(queue: "queues/collision.json")
        let processes = try CollisionProcesses(items: ["S-901", "S-902"])
        let loop = try await bench.loop(.items(2), adapters: processes.adapters(clock: bench.clock))
        async let result = processes.run(loop)
        defer { processes.finishAll() }
        var launches = processes.launches.stream.makeAsyncIterator()
        try #require(await launches.next() == "S-901")
        try await waitForBlockedWorker(
            "S-902", blockedBy: "waiting on S-901: overlapping owned paths", running: 1, in: loop)
        #expect(await loop.activeSessions.map(\.item) == ["S-901"])
        try #require(processes.children["S-901"]).finish()
        try #require(await launches.next() == "S-902")
        #expect(try await bench.store.liveLease(item: "S-901", repository: "example/alpha") == nil)
        try #require(processes.children["S-902"]).finish()
        let stop = try await result
        #expect(stop.taken == 2)
        let ledger = try RunFolder.ledger(runFolder: bench.runFolder.url)
        #expect(ledger.map(\.step) == ["worker started", "worker waiting", "closed", "worker started", "closed", "stopped"])
    }

    @Test(.timeLimit(.minutes(1))) func aHardAskStopsRefillingSlotsAndDrainsStartedWorkersBeforeTheDigest() async throws {
        let bench = try await RunLoopBench.make(
            queue: "queues/two-workers.json", order: AccountOrder(places: [.claudeCode: 1, .codex: 2]))
        let processes = try CollisionProcesses(items: ["S-901", "S-902"], claude: "claude-worker-hard-ask.jsonl")
        let loop = try await bench.loop(.items(4), adapters: processes.adapters(clock: bench.clock))
        async let first: RunStep = {
            defer { processes.launches.continuation.finish() }
            return try await loop.next()
        }()
        defer { processes.finishAll() }
        var launches = processes.launches.stream.makeAsyncIterator()
        try #require(await launches.next() == "S-901")
        try #require(await launches.next() == "S-902")
        try await waitForBlockedWorker("S-903", blockedBy: "2-worker", running: 2, in: loop)
        try #require(processes.children["S-901"]).finish()
        guard case .took(let item) = try await first else { Issue.record("no first worker outcome"); return }
        #expect(item.item == "S-901")
        #expect(await loop.stop == nil)
        #expect(await loop.activeSessions.map(\.item) == ["S-902"])
        try #require(processes.children["S-902"]).finish()
        let stop = try await loop.run()
        #expect(stop.kind == .hardAsk && stop.taken == 2)
        #expect(stop.reason.contains("S-901"))
        #expect(try await bench.store.decisions(item: "S-903").isEmpty)
        #expect(try RunFolder.digests(runFolder: bench.runFolder.url).last?.imminentStop == stop)
    }

    @Test(.timeLimit(.minutes(1))) func theWallClockBoundDrainsWorkersWithoutStartingAnother() async throws {
        let bench = try await RunLoopBench.make(queue: "queues/two-workers.json")
        let deadline = bench.clock.now.addingTimeInterval(60)
        let processes = try CollisionProcesses(items: ["S-901", "S-902"])
        let loop = try await bench.loop(.until(deadline), adapters: processes.adapters(clock: bench.clock))
        async let result = processes.run(loop)
        defer { processes.finishAll() }
        var launches = processes.launches.stream.makeAsyncIterator()
        try #require(await launches.next() == "S-901")
        try #require(await launches.next() == "S-902")
        try await waitForBlockedWorker("S-903", blockedBy: "2-worker", running: 2, in: loop)
        bench.clock.advance(to: deadline)
        processes.finishAll()
        let stop = try await result
        #expect(stop.kind == .bound && stop.taken == 2 && stop.at == deadline)
        #expect(try await bench.store.decisions(item: "S-903").isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func theAttendedGateAndDueDigestBothBlockAdmission() async throws {
        let bench = try await RunLoopBench.make(queue: "queues/two-workers.json")
        try await bench.store.setMilestoneSettings(MilestoneSettings(itemInterval: 1))
        let processes = try CollisionProcesses(items: ["S-901"])
        let loop = try await bench.loop(.items(3), adapters: processes.adapters(clock: bench.clock), mode: .attended)
        guard case .checkpoint(let gate) = try await loop.next() else { Issue.record("missing gate"); return }
        #expect(await loop.activeSessions.isEmpty)
        #expect(try await bench.store.decisions().isEmpty)
        #expect(await loop.answer(.proceed, at: gate.number))
        async let first: RunStep = {
            defer { processes.launches.continuation.finish() }
            return try await loop.next()
        }()
        defer { processes.finishAll() }
        var launches = processes.launches.stream.makeAsyncIterator()
        try #require(await launches.next() == "S-901")
        try #require(processes.children["S-901"]).finish()
        guard case .took = try await first,
              case .checkpoint(let digest) = try await loop.next(),
              case .digest(let content) = digest.content else {
            Issue.record("missing first outcome or due digest")
            return
        }
        #expect(content.taken == 1)
        #expect(await loop.activeSessions.isEmpty)
        #expect(try await bench.store.decisions(item: "S-902").isEmpty)
        #expect(await loop.answer(.stop, at: digest.number))
        let stop = try await loop.run()
        #expect(stop.kind == .maintainer && stop.taken == 1)
    }

    @Test(arguments: ["claude", "codex"])
    func fakeCLIConsumesAReleaseWrittenBeforeLaunch(_ name: String) async throws {
        let files = FileManager.default
        let worktree = files.temporaryDirectory.appendingPathComponent("worker-release-\(UUID())")
        try files.createDirectory(at: worktree, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: worktree) }
        let release = worktree.appendingPathComponent(".fixture-worker-release")
        try Data().write(to: release, options: .withoutOverwriting)

        let result = try await SystemProcessRunner().run(ProcessRequest(
            executable: Repository.fixture("bin/\(name)"),
            environment: [
                "PATH": "/usr/bin:/bin",
                "CROISQUESSEIN_FIXTURE": Repository.fixture("streams/codex-worker-gate.jsonl").path,
            ],
            workingDirectory: worktree))

        #expect(result.exit.succeeded)
        #expect(result.lines.contains { $0.contains("Outcome: landed") })
        #expect(!files.fileExists(atPath: release.path))
    }

    @Test func bothScenarioExportsShowTheirAdmissionOrder() async throws {
        let runner = ScenarioRunner()
        for (name, overlap) in [("two-workers", true), ("collision", false)] {
            let export = try await runner.run(scenarioAt: Repository.fixture("scenarios/\(name).json"))
            let record = try #require(export.unattended?.first)
            let ledger = record.ledger
            let secondStart = try #require(ledger.firstIndex { $0.item == "S-902" && $0.step == "worker started" })
            let firstFinish = try #require(ledger.firstIndex { $0.item == "S-901" && $0.step == "closed" })
            #expect((secondStart < firstFinish) == overlap)
            #expect(record.items.count == 2)
            #expect(record.items.allSatisfy { $0.exits == ["completed"] })
            if overlap {
                #expect(ledger[secondStart].reason == "started alongside S-901")
            } else {
                let wait = try #require(ledger.firstIndex { $0.item == "S-902" && $0.step == "worker waiting" })
                #expect(wait < firstFinish)
                #expect(ledger[wait].reason.contains("S-901"))
                #expect(ledger[wait].reason.contains("overlapping owned paths"))
            }
            #expect(record.stop.kind == .bound && record.stop.taken == 2)
        }
    }

    private func row(paths: [String], landing: String, placement: QueueItem.Placement? = nil) -> QueueItem {
        QueueItem(
            id: "S-1", title: "fixture", repository: "example/alpha", itemClass: .slice, version: "v1.0.0",
            lane: "LOOP", ownedPaths: paths, landing: landing, placement: placement, skill: "do-slice")
    }

    /// A launch precedes registration in the pool. Wait for the recorded decision while the
    /// controlled children are still live. Swift Testing bounds a missing decision.
    private func waitForBlockedWorker(
        _ item: String, blockedBy reason: String, running expectedCount: Int, in loop: UnattendedRun
    ) async throws {
        while await loop.workerWaitReason(item: item)?.contains(reason) != true {
            try #require(await loop.stop == nil)
            try #require(await loop.activeSessions.count <= expectedCount)
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
