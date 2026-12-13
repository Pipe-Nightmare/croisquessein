import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

private let date = Date(timeIntervalSince1970: 1_800_000_000)

private func policy(at date: Date) -> WorkerPolicy {
    var policy = WorkerPolicy()
    policy.capable = "Atlas"
    policy.fast = "Swiftlet"
    policy.allowance = .init(model: policy.fast, start: date - 60, end: date + 3600, factor: 2)
    return policy
}

@Suite struct StagePlanTests {
    @Test func onlyPredictableHeavyDirectWorkWithoutJudgmentOrRepairsCanSplit() {
        let row = QueueItem(id: "S-1", title: "Work", repository: "alpha", itemClass: .slice, version: "v1",
                            lane: "LOOP", ownedPaths: ["Code.swift"], landing: "origin/master", skill: "do-slice")
        func splits(_ item: QueueItem, heavy: Bool = true, predictable: Bool = true, mechanical: Bool = true,
                    repair: Bool = false, equal: Bool = false, locked: Bool = false) -> Bool {
            let plan = StagePlan(heavy: heavy, predictable: predictable, mechanical: mechanical) { _ in nil }
            var settings = policy(at: date)
            if equal { settings.fast = settings.capable }
            let worker = WorkerLaunch(provider: .codex, version: "0.173.0", policy: settings, item: item,
                                      locked: locked, fresh: true, at: date, finishing: true)
            return plan.allows(item, repair: repair, worker: worker)
        }
        #expect(splits(row))
        #expect(!splits(row, heavy: false))
        #expect(!splits(row, predictable: false))
        #expect(!splits(row, mechanical: false))
        #expect(!splits(row, repair: true))
        #expect(!splits(row, equal: true))
        #expect(!splits(row, locked: true))
        var other = row
        other.ownedPaths = ["README.md"]
        #expect(!splits(other))
        other = row
        other.skill = "survey"
        #expect(!splits(other))
        for landing in ["queue", "pull request"] {
            other = row
            other.landing = landing
            #expect(!splits(other))
        }
    }

    @Test func readinessCannotBeConfiguredAsALanding() {
        let text = "ready-for-verification"
        #expect(OutcomeSettings(landed: text).read(text).outcome == nil)
        #expect(StagePlan.Transition(text) == .ready)
        #expect(StagePlan.Transition(text + " with caveats") == nil)
    }

    @Test func rejectedDeliveryCannotBeRetriedByTheFinisher() async throws {
        let operation = StageDelivery { .notOnRemote(ahead: 1) }
        #expect(try await operation.deliver() == .notOnRemote(ahead: 1))
        await #expect(throws: BriefRefusal.changedScope) { try await operation.deliver() }
    }
}

/// The staged-direct scenario. Only this fixture can grant an exact push to
/// TempRepo's private origin. Neither stage invokes a provider CLI.
struct StagedDirect: FinishAdapter {
    enum Variant { case direct, queue, rejected, failed, pending, stale, dirty, drift }
    let bench: RunLoopBench
    let variant: Variant
    let fixture = GateFixture()
    let provider = Provider.codex
    var cliVersion: String? { "0.173.0" }
    var limitPatterns: LimitPatterns { LimitPatterns() }
    func arguments(for request: SessionRequest) -> [String] { [] }
    func canaryArguments() -> [String] { [] }
    func canary(in folder: URL) throws -> AgentSession { throw BriefRefusal.changedScope }
    func readUsage() async -> UsageSnapshot? { nil }
    func stop(_ session: AgentSession) async -> StopReport { await CleanStop(clock: bench.clock).stop(session) }
    func classifyExit(_ events: [SessionEvent], stopRequested: Bool) -> ExitClass {
        SessionClassifier.classify(events, stopRequested: stopRequested, patterns: limitPatterns) { _ in nil }
    }

    func launch(_ request: SessionRequest) throws -> AgentSession {
        session(request) {
            if variant == .queue { return "Outcome: queued" }
            if request.worker?.lockedDefault == true { return "Outcome: blocked" }
            let head = try await bench.repo.commit("Code.swift", "// candidate\n", message: "Work", in: request.worktree)
            try Data(head.utf8).write(to: proof)
            if variant == .dirty { try bench.repo.write("unexpected", "dirty", in: request.worktree) }
            if variant == .drift { _ = try await bench.repo.advanceRemote() }
            return "ready-for-verification"
        }
    }

    func launchFinish(_ request: SessionRequest, delivery: StageDelivery) throws -> AgentSession {
        session(request) {
            if variant == .failed { return "Outcome: failed" }
            if variant == .stale { try Data("other".utf8).write(to: proof) }
            return try await delivery.deliver() == .confirmed ? "Outcome: landed" : "Outcome: failed"
        }
    }

    private func session(_ request: SessionRequest, body: @escaping @Sendable () async throws -> String) -> AgentSession {
        let (stream, writer) = AsyncStream.makeStream(of: SessionEvent.self)
        Task {
            writer.yield(.started(session: UUID().uuidString, model: request.worker?.inputs.choice.model))
            do {
                writer.yield(.message(try await body()))
                writer.yield(.result(isError: false, text: nil))
            } catch {
                writer.yield(.result(isError: true, text: String(describing: error)))
            }
            writer.yield(.exit(SessionExit(status: 0)))
            writer.finish()
        }
        return AgentSession(item: request.item, processGroup: 0, events: stream, worktree: request.worktree)
    }

    private var proof: URL { bench.repo.folder.appendingPathComponent("scoped-proof") }

    func loop() async throws -> UnattendedRun {
        var settings = WorkerSettings()
        settings[provider].policy = policy(at: bench.clock.now)
        try await bench.store.setWorkerSettings(settings)
        let row = QueueItem(id: "S-901", title: "Fixture", repository: "example/alpha", itemClass: .slice,
                            version: "v1.0.0", lane: "LOOP", tier: .tier(1), ownedPaths: ["Code.swift"],
                            landing: variant == .queue ? "queue" : "origin/master", skill: "do-slice")
        if variant == .queue {
            try await bench.store.setMergeQueueSettings(MergeQueueSettings(rows: [
                .init(repository: row.repository, key: "fixture", home: bench.home.path),
            ]))
        }
        let item = try JSONSerialization.jsonObject(with: JSONEncoder().encode(row))
        try JSONSerialization.data(withJSONObject: [
            "format": 1, "currentVersion": "v1.0.0", "items": [item],
        ]).write(to: bench.queueFile)
        let plan = StagePlan(heavy: true, predictable: true, mechanical: true) { candidate in
            guard try Data(contentsOf: proof) == Data(candidate.commit.utf8) else { return nil }
            var key = GateFixture.key
            key.tree = candidate.tree
            let gate = fixture.gate(in: bench.repo.folder, key: key)
            let controlled = DirectGate(key: key, folder: gate.folder, permitsReuse: true) { ticket in
                try await gate.launch(ticket)
                if variant != .pending { try fixture.publish(ticket) }
            }
            return StagePlan.Authorization(gate: controlled) {
                if variant == .rejected { throw BriefRefusal.changedBase }
                try await bench.repo.git.run(["push", "origin", "\(candidate.commit):refs/heads/master"],
                                             in: URL(fileURLWithPath: candidate.worktree.path))
                // Simulate a transport error after origin accepted the exact commit.
                throw BriefRefusal.changedBase
            }
        }
        return try await bench.loop(.items(1), adapters: [self], plan: plan)
    }
}
