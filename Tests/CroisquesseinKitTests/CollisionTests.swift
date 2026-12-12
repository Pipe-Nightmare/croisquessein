import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// Controls when each Codex child finishes, through the adapter's normal process interface.
private struct CollisionProcesses: ProcessRunner {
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
    let output: [String]

    init(items: [String]) throws {
        children = Dictionary(uniqueKeysWithValues: items.enumerated().map {
            ($0.element, Child(group: Int32(90_001 + $0.offset)))
        })
        output = try String(contentsOf: Repository.fixture("streams/codex-landed.jsonl"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
    }

    func start(_ request: ProcessRequest) throws -> RunningProcess {
        guard let folder = request.workingDirectory?.lastPathComponent,
              let (item, child) = children.first(where: { folder.hasSuffix("-" + $0.key) }) else {
            throw ProcessRunnerError.couldNotStart(path: request.executable.path, reason: "unexpected worker")
        }
        output.forEach { child.lines.continuation.yield($0) }
        launches.continuation.yield(item)
        return RunningProcess(
            processID: child.group, processGroup: child.group, lines: child.lines.stream,
            exit: { await child.exit.value() }, signal: { child.finish(ProcessExit(.signalled($0))) })
    }

    func finishAll() {
        for child in children.values { child.finish() }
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
        let codex = CodexAdapter(
            executable: Repository.fixture("bin/codex"), runner: processes, clock: bench.clock, environment: [:])
        let adapters = [codex] + bench.adapters().filter { $0.provider != .codex }
        let loop = try await bench.loop(.items(3), adapters: adapters)
        async let result: RunStop = {
            defer { processes.launches.continuation.finish() }
            return try await loop.run()
        }()
        defer { processes.finishAll() }
        var launches = processes.launches.stream.makeAsyncIterator()
        try #require(await launches.next() == "S-901")
        try #require(await launches.next() == "S-902")

        // Wait for the run to record its admission decision while both processes are held open.
        // The adapter has already launched both children, so Git and CLI startup are off this path.
        while await loop.workerWaitReason(item: "S-903") == nil {
            try #require(await loop.activeSessions.count <= 2)
            try await Task.sleep(for: .milliseconds(5))
        }
        let live = await loop.activeSessions
        #expect(live.map(\.item) == ["S-901", "S-902"])
        #expect(Set(live.map(\.processGroup)).count == 2)
        #expect(Set(live.compactMap(\.worktree)).count == 2)
        for item in ["S-901", "S-902"] {
            let lease = try await bench.store.liveLease(item: item, repository: "example/alpha")
            #expect(lease?.account == .codex)
        }
        #expect(try await bench.store.liveLease(item: "S-903", repository: "example/alpha") == nil)
        #expect(await loop.workerWaitReason(item: "S-903")?.contains("2-worker") == true)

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

    @Test func explicitThirdWorkerRequestStartsThreeButTheFourthWaits() async throws {
        let bench = try await RunLoopBench.make(queue: "queues/two-workers.json")
        #expect(try await bench.store.workerPoolSettings() == WorkerPoolSettings())
        let requested = WorkerPoolSettings(allowThirdWorker: true)
        let loop = try await bench.loop(.items(4), adapters: bench.adapters(codex: "codex-worker-gate.jsonl"))
        async let result = loop.run()
        _ = try await FixtureWorkerGate.ready(.init(items: ["S-901", "S-902"], waiting: "S-903"), in: loop)
        try await bench.store.setWorkerPoolSettings(requested)
        #expect(try await bench.store.workerPoolSettings() == requested)
        try await FixtureWorkerGate.release([
            .init(items: ["S-901", "S-902", "S-903"], waiting: "S-904"),
            .init(items: ["S-904"]),
        ], in: loop)
        let stop = try await result
        #expect(stop.taken == 4)
        let ledger = try RunFolder.ledger(runFolder: bench.runFolder.url)
        #expect(ledger.contains { $0.item == "S-903" && $0.reason.contains("explicit third-worker request") })
        #expect(ledger.contains { $0.item == "S-904" && $0.reason.contains("3-worker limit") })
    }

    @Test func theCollidingWorkerWaitsForTheFirstOutcomeAndLeaseRelease() async throws {
        let bench = try await RunLoopBench.make(queue: "queues/collision.json")
        let loop = try await bench.loop(.items(2), adapters: bench.adapters(codex: "codex-worker-gate.jsonl"))
        async let result = loop.run()
        let first = try await FixtureWorkerGate.ready(.init(items: ["S-901"], waiting: "S-902"), in: loop)
        #expect(await loop.activeSessions.map(\.item) == ["S-901"])
        #expect(await loop.workerWaitReason(item: "S-902")?.contains("waiting on S-901: overlapping owned paths") == true)
        try openGate(first[0])
        let second = try await FixtureWorkerGate.ready(.init(items: ["S-902"]), in: loop)
        #expect(try await bench.store.liveLease(item: "S-901", repository: "example/alpha") == nil)
        try openGate(second[0])
        let stop = try await result
        #expect(stop.taken == 2)
        let ledger = try RunFolder.ledger(runFolder: bench.runFolder.url)
        #expect(ledger.map(\.step) == ["worker started", "worker waiting", "closed", "worker started", "closed", "stopped"])
    }

    @Test func aHardAskStopsRefillingSlotsAndDrainsStartedWorkersBeforeTheDigest() async throws {
        let bench = try await RunLoopBench.make(
            queue: "queues/two-workers.json", order: AccountOrder(places: [.claudeCode: 1, .codex: 2]))
        let loop = try await bench.loop(.items(4), adapters: bench.adapters(claude: "claude-worker-hard-ask.jsonl"))
        async let first = loop.next()
        let pending = try await FixtureWorkerGate.ready(.init(items: ["S-901", "S-902"], waiting: "S-903"), in: loop)
        try openGate(pending[0])
        guard case .took(let item) = try await first else { Issue.record("no first worker outcome"); return }
        #expect(item.item == "S-901")
        #expect(await loop.stop == nil)
        #expect(await loop.activeSessions.map(\.item) == ["S-902"])
        try openGate(pending[1])
        let stop = try await loop.run()
        #expect(stop.kind == .hardAsk && stop.taken == 2)
        #expect(stop.reason.contains("S-901"))
        #expect(try await bench.store.decisions(item: "S-903").isEmpty)
        #expect(try RunFolder.digests(runFolder: bench.runFolder.url).last?.imminentStop == stop)
    }

    @Test func theWallClockBoundDrainsWorkersWithoutStartingAnother() async throws {
        let bench = try await RunLoopBench.make(queue: "queues/two-workers.json")
        let deadline = bench.clock.now.addingTimeInterval(60)
        let loop = try await bench.loop(.until(deadline), adapters: bench.adapters(codex: "codex-worker-gate.jsonl"))
        async let result = loop.run()
        let pending = try await FixtureWorkerGate.ready(.init(items: ["S-901", "S-902"], waiting: "S-903"), in: loop)
        bench.clock.advance(to: deadline)
        for gate in pending { try openGate(gate) }
        let stop = try await result
        #expect(stop.kind == .bound && stop.taken == 2 && stop.at == deadline)
        #expect(try await bench.store.decisions(item: "S-903").isEmpty)
    }

    @Test func theAttendedGateAndDueDigestBothBlockAdmission() async throws {
        let bench = try await RunLoopBench.make(queue: "queues/two-workers.json")
        try await bench.store.setMilestoneSettings(MilestoneSettings(itemInterval: 1))
        let loop = try await bench.loop(.items(3), adapters: bench.adapters(codex: "codex-worker-gate.jsonl"), mode: .attended)
        guard case .checkpoint(let gate) = try await loop.next() else { Issue.record("missing gate"); return }
        #expect(await loop.activeSessions.isEmpty)
        #expect(try await bench.store.decisions().isEmpty)
        #expect(await loop.answer(.proceed, at: gate.number))
        async let first = loop.next()
        let pending = try await FixtureWorkerGate.ready(.init(items: ["S-901"]), in: loop)
        try openGate(pending[0])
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

    @Test func bothScenarioExportsShowTheirAdmissionOrder() async throws {
        let runner = ScenarioRunner()
        for (name, overlap) in [("two-workers", true), ("collision", false)] {
            let export = try await runner.run(scenarioAt: Repository.fixture("scenarios/\(name).json"))
            let record = try #require(export.unattended?.first)
            let ledger = record.ledger
            let secondStart = try #require(ledger.firstIndex { $0.item == "S-902" && $0.step == "worker started" })
            let firstFinish = try #require(ledger.firstIndex { $0.item == "S-901" && $0.step == "closed" })
            #expect((secondStart < firstFinish) == overlap)
            #expect(record.stop.kind == .bound && record.stop.taken == 2)
        }
    }

    private func row(paths: [String], landing: String, placement: QueueItem.Placement? = nil) -> QueueItem {
        QueueItem(
            id: "S-1", title: "fixture", repository: "example/alpha", itemClass: .slice, version: "v1.0.0",
            lane: "LOOP", ownedPaths: paths, landing: landing, placement: placement, skill: "do-slice")
    }

    private func openGate(_ gate: FileHandle) throws {
        try gate.write(contentsOf: Data("\n".utf8))
        try gate.close()
    }
}
