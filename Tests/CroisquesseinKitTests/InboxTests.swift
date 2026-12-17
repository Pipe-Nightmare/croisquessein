import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

private struct InboxBench {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-\(UUID())")
    let store: Store
    let git: FakeProcessRunner
    let inbox: Inbox
    static let commit = String(repeating: "a", count: 40)

    init() throws {
        store = try Store(folder: folder)
        git = FakeProcessRunner { request in
            if request.arguments.first == "rev-parse" {
                if request.arguments.contains("refs/croisquessein/snapshots/S-9^{commit}") { return .exits(1) }
                return .init(lines: [Self.commit])
            }
            return .init(lines: [" Evidence.swift | 2 +-", " 1 file changed, 1 insertion(+), 1 deletion(-)"])
        }
        inbox = Inbox(store: store, git: Git(runner: git, environment: [:]))
    }

    func close() { try? FileManager.default.removeItem(at: folder) }

    func date(_ seconds: Int) -> Date { Date(timeIntervalSince1970: Double(seconds)) }

    func session(_ item: String, ending: Int, folder: String? = nil, useTail: Bool = false) async throws {
        try await store.recordSession(SessionRecord(
            item: item, account: .codex, startedAt: date(ending - 1), endedAt: date(ending), exit: .completed,
            worktree: "/fixtures/\(item)", tail: ["Last line from \(item)"],
            lastOutput: useTail ? nil : CapturedOutput(command: "swift test", output: "Tested \(item)", isError: false),
            folder: folder))
    }

    func canary(passed: Bool, at: Int) async throws {
        try await store.recordCanaryResult(CanaryResult(
            ranAt: date(at), asked: "expected", answer: passed ? "expected" : "other", passed: passed,
            reason: passed ? nil : "Wrong answer"), for: .codex)
    }

    func row(_ id: String, waitsOn: [String] = []) -> QueueItem {
        QueueItem(id: id, title: "Work on \(id)", repository: "team/tool", itemClass: .slice,
                  version: "v1", lane: "INTERFACE", waitsOnItems: waitsOn, landing: "origin/master")
    }
}

@Suite struct InboxTests {
    @Test func projectsCurrentSourcesWithEvidenceAndDropsClearedOnes() async throws {
        let bench = try InboxBench()
        defer { bench.close() }
        for item in 1...6 { try await bench.session("S-\(item)", ending: 1) }
        try await bench.store.recordOutcomes([
            OutcomeAction(item: "S-1", outcome: .deferred, step: .parked, reason: "Need a ruling",
                          decision: "D-51", at: bench.date(7)),
            OutcomeAction(item: "S-3", outcome: .built, step: .heldForAcceptance, reason: "Needs acceptance",
                          at: bench.date(5)),
            OutcomeAction(item: "S-5", outcome: nil, step: .parked, reason: "hand-off limit: three used",
                          at: bench.date(3)),
        ])
        try await bench.store.park(ParkedItem(
            item: "S-4", reason: "repetition", detail: "Repeated the same tool call", parkedAt: bench.date(4)))
        try await bench.store.park(ParkedItem(
            item: "S-6", reason: Tiers.parkReason, detail: "No higher tier", parkedAt: bench.date(2)))
        try await bench.canary(passed: false, at: 1)
        var queue = QueueState(
            items: (1...6).map { bench.row("S-\($0)") } + [bench.row("S-7", waitsOn: ["S-5"])],
            decisions: [OwedDecision(id: "D-51", title: "Choose a default", repository: "team/tool", citedBy: ["S-1"])])
        let digest = Inbox.Digest(
            run: "run-1", number: 1, at: bench.date(6), digest: MilestoneDigest(
                taken: 5, sinceGate: 5, intervalReached: true, emptiedVersion: "v1",
                imminentStop: RunStop(kind: .bound, reason: "Bound reached.", at: bench.date(6), taken: 5),
                decisions: [], awaitingAcceptance: []), item: "S-2")

        // Ranked by blocked work, then the longest waiting first (S-142).
        let entries = try await bench.inbox.state(queue: queue, digests: [digest]).entries
        #expect(entries.map(\.kind) == [.handoffLimit, .deferredDecision, .failedCanary, .tierFailure, .runawayStop, .built, .gateDigest])
        #expect(entries.map(\.subject) == ["S-5", "D-51", "Codex", "S-6", "S-4", "S-3", "run-1"])
        #expect(entries.map(\.reason) == [
            "hand-off limit: three used", "Need a ruling", "Wrong answer", "failed twice at tier 3 · No higher tier",
            "repetition · Repeated the same tool call", "Needs acceptance",
            "Milestone interval reached after 5 items. No work remains in v1. Bound reached.",
        ])
        #expect(entries.map(\.lastOutput) == ["Tested S-5", "Tested S-1", "other", "Tested S-6", "Tested S-4", "Tested S-3", "Tested S-2"])
        #expect(entries.filter { $0.kind != .failedCanary }.allSatisfy { $0.snapshotDiff?.contains("Evidence.swift | 2 +-") == true })
        #expect(entries.first { $0.kind == .failedCanary }?.snapshotDiff == nil)
        #expect(entries.map(\.blockedItems) == [1, 1, 0, 0, 0, 0, 0])

        queue.decisions = []
        try await bench.canary(passed: true, at: 10)
        try await bench.store.recordOutcomes([
            OutcomeAction(item: "S-3", outcome: .landed, step: .closed, reason: "Accepted", at: bench.date(10)),
        ])
        try await bench.store.execute("DELETE FROM parked WHERE item = 'S-4'")
        #expect(try await bench.inbox.state(queue: queue).entries.map(\.kind) == [.handoffLimit, .tierFailure])
    }

    @Test func latestParkWinsAndUsesTheExactSessionAndSnapshot() async throws {
        let bench = try InboxBench()
        defer { bench.close() }
        try await bench.session("S-4", ending: 1, folder: "chosen", useTail: true)
        try await bench.session("S-4", ending: 2, folder: "other")
        try await bench.store.park(ParkedItem(item: "S-4", reason: "no progress", detail: "Old", parkedAt: bench.date(3)))
        try await bench.store.park(ParkedItem(
            item: "S-4", reason: "repetition", detail: "New", snapshot: InboxBench.commit,
            folder: "chosen", parkedAt: bench.date(3)))
        try await bench.store.recordOutcomes([
            OutcomeAction(item: "S-4", outcome: .built, step: .heldForAcceptance, reason: "Earlier build", at: bench.date(2)),
        ])
        let entries = try await bench.inbox.state(queue: QueueState()).entries
        #expect(entries.count == 1)
        #expect(entries.first?.reason == "repetition · New")
        #expect(entries.first?.lastOutput == "Last line from S-4")
        #expect(bench.git.requests.first?.arguments.contains(InboxBench.commit + "^{commit}") == true)
        #expect(bench.git.requests.last?.arguments == ["show", "--format=", "--no-color", "--no-ext-diff", "--no-textconv", "--stat", "--patch",
             InboxBench.commit, "--"])
    }

    @Test func undecidedRowsKeepRepositoryIdentityAndUnavailableEvidenceStaysAbsent() async throws {
        let bench = try InboxBench()
        defer { bench.close() }
        try await bench.session("S-9", ending: 2)
        try await bench.session("S-9", ending: 5, useTail: true)
        let alpha = OwedDecision(id: "D-1", title: "Alpha", repository: "team/alpha", citedBy: ["S-9", "S-9"])
        let beta = OwedDecision(id: "D-1", title: "Beta", repository: "team/beta")
        let state = try await bench.inbox.state(queue: QueueState(
            decisions: [beta, alpha, alpha], decisionsRead: CommandRead(isSet: true, readAt: bench.date(3))))
        #expect(state.entries.map(\.reason) == ["Alpha", "Beta"])
        #expect(state.entries.map(\.at) == [bench.date(3), bench.date(3)])
        #expect(state.entries.map(\.blockedItems) == [1, 0])
        #expect(state.entries.map(\.lastOutput) == ["Tested S-9", nil])
        #expect(state.entries.allSatisfy { $0.snapshotDiff == nil })
    }

    @Test func theDiffComesFromTheSnapshotEvenWhenTheCheckoutHasChangedAgain() async throws {
        let repo = try await TempRepo.make()
        let store = try Store(folder: repo.folder.appendingPathComponent("inbox-store"))
        let clock = ManualClock()
        let snapshotter = Snapshotter(git: repo.git, clock: clock)
        try repo.write("README.md", "Saved in the snapshot.\n", in: repo.clone)
        _ = try await snapshotter.snapshot("S-1", worktree: repo.clone, reason: .exit)
        try repo.write("README.md", "Unsaved on the checkout.\n", in: repo.clone)
        try await store.recordSession(SessionRecord(
            item: "S-1", account: .codex, startedAt: clock.now, endedAt: clock.now, exit: .completed,
            worktree: repo.clone.path))
        try await store.recordOutcomes([
            OutcomeAction(item: "S-1", outcome: .built, step: .heldForAcceptance, reason: "Review", at: clock.now),
        ])

        let state = try await Inbox(store: store, git: repo.git).state(queue: QueueState())
        let diff = try #require(state.entries.first?.snapshotDiff)
        #expect(diff.contains("-# Fixture"))
        #expect(diff.contains("+Saved in the snapshot."))
        #expect(!diff.contains("Unsaved on the checkout."))
        #expect(state.entries.first?.lastOutput == nil)
    }

    @Test func capturesDecodeOlderSnapshotsAndRoundTripEvidence() throws {
        let empty = try CroisquesseinSnapshot.decode(from: Data(#"{"version":1}"#.utf8))
        #expect(empty.inbox.entries.isEmpty)
        let path = Repository.fixture("state/inbox-all.json")
        let state = try CroisquesseinSnapshot.decode(from: Data(contentsOf: path))
        #expect(state.inbox.entries.map(\.kind) == [.deferredDecision, .runawayStop, .failedCanary, .handoffLimit, .built, .gateDigest])
        #expect(try CroisquesseinSnapshot.decode(from: JSONEncoder().encode(state)) == state)
    }
}
