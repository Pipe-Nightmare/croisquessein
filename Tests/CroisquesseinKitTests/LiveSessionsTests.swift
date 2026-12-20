import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

// Its waits poll until the condition holds, bounded by this limit rather than a count of polls
// that a loaded machine spends first (B-35). The limit only stops a condition that never comes.
@Suite(.timeLimit(.minutes(5))) struct LiveSessionsTests {
    @Test(.timeLimit(.minutes(1)))
    func readsGrowingOutputAndUsesOnlyMonitorChecksForGitAndLeaseStatus() async throws {
        let bench = try SessionBench()
        let live = LiveSessions(git: bench.git)
        let initial = bench.clock.now
        let id = UUID()
        let supervision = bench.supervise()
        defer { bench.events.continuation.finish() }
        await live.begin(
            id: id, session: bench.session, supervision: supervision, provider: .codex,
            startedAt: initial, worktree: bench.folder.url, tailLength: 2)
        let watching = Task {
            await live.observe(id: id, supervision: supervision, worktree: bench.folder.url, baseCommit: nil)
        }
        #expect(await live.state.running == [
            LiveSession(item: "S-84", provider: .codex, status: .running, startedAt: initial, worktree: bench.folder.url.path)
        ])

        bench.transcript.append("first")
        bench.tokens.set(TokenCounts(input: 5))
        #expect(await live.state.running.first?.tokens == 5)
        bench.transcript.append("second")
        bench.transcript.append("third")
        bench.tokens.set(TokenCounts(input: 10, output: 3))
        #expect(await live.state.running.first?.tokens == 13)
        #expect(await live.state.running.first?.tail == ["second", "third"])
        #expect(await live.state.running.first?.diffstat == nil)
        #expect(bench.diffRequests.count == 0)

        await bench.clock.waitForSleepers()
        bench.clock.advance(by: RunawayMonitor.checkInterval)
        let first = try #require(try await eventually {
            await live.state.running.first.flatMap { $0.diffstat != nil ? $0 : nil }
        })
        #expect(first.diffstat == SessionDiffstat(files: 0))
        #expect(first.lease == SessionLease(state: .holding, kind: "build"))

        try "A new line\n".write(to: bench.editedFile, atomically: true, encoding: .utf8)
        // S-182: when the wait began travels with it, so Sessions can time it.
        let queued = Date(timeIntervalSince1970: 1_800_000_000)
        await bench.lease.set([Lease(kind: "ui-gate", state: .waiting, since: queued)])
        let repeated = await live.state
        #expect(repeated.running == [first])
        #expect(await live.state == repeated)
        #expect(bench.diffRequests.count == 1)

        await bench.clock.waitForSleepers()
        bench.clock.advance(by: RunawayMonitor.checkInterval)
        let second = try #require(try await eventually {
            await live.state.running.first.flatMap { $0.diffstat?.files == 1 ? $0 : nil }
        })
        #expect(second.diffstat == SessionDiffstat(files: 1, insertions: 1))
        #expect(second.lease == SessionLease(state: .waiting, kind: "ui-gate", since: queued))
        #expect(bench.diffRequests == [
            ["diff", "--shortstat", "--no-color", "HEAD", "base-tree"],
            ["diff", "--shortstat", "--no-color", "HEAD", "edited-tree"],
        ])

        bench.events.continuation.finish()
        _ = try await supervision.outcome()
        await watching.value
        await live.finish(id: id)
        #expect(await live.state.sessions.isEmpty)
    }

    @Test func aHandOffKeepsItsDestinationAndParksWhenItFails() async throws {
        let bench = try SessionBench()
        let live = LiveSessions(git: bench.git)
        let start = bench.clock.now
        let id = UUID()
        let first = bench.supervise()
        defer { bench.events.continuation.finish() }
        await live.begin(
            id: id, session: bench.session, supervision: first, provider: .codex,
            startedAt: start, worktree: bench.folder.url, tailLength: 5)
        bench.events.continuation.finish()
        let record = try await first.outcome().record

        await live.handoff(id: id, to: .claudeCode, record: record, at: start)
        let outgoing = try #require(await live.state.sessions.first)
        #expect(outgoing.provider == .codex)
        #expect(outgoing.status == .stopped)
        #expect(outgoing.handoff == SessionHandoff(to: .claudeCode, state: .travelling, startedAt: start))
        #expect(await live.stop(item: "S-84", provider: .codex) == nil)

        await live.begin(
            id: id, session: bench.session, supervision: first, provider: .claudeCode,
            startedAt: start, worktree: bench.folder.url, tailLength: 5)
        let arrived = try #require(await live.state.running.first)
        #expect(arrived.provider == .claudeCode)
        #expect(arrived.handoff == SessionHandoff(to: .claudeCode, state: .arrived, startedAt: start))
        #expect(await live.stop(item: "S-84", provider: .claudeCode) == nil)

        await live.handoff(id: id, to: .codex, record: record, at: start)
        await live.park(id: id, record: record)
        await live.finish(id: id)
        let parked = try #require(await live.state.parked.first)
        #expect(parked.lease == .none)
        #expect(parked.handoff == SessionHandoff(to: .codex, state: .failed, startedAt: start))
    }
}

private struct SessionBench {
    let folder: TemporaryFolder
    let git: Git
    let runner: FakeProcessRunner
    let editedFile: URL
    let store: Store
    let clock = ManualClock()
    let transcript = SessionTranscript()
    let tokens = TokenMeter()
    let lease = FixtureLease()
    let events = AsyncStream.makeStream(of: SessionEvent.self)

    var session: AgentSession {
        AgentSession(item: "S-84", processGroup: 0, events: events.stream, transcript: transcript, usage: tokens)
    }

    /// The monitor gets a content tree from git, and the live model asks for its shortstat.
    /// The signed-agent check covers real git and snapshot creation.
    init() throws {
        let folder = try TemporaryFolder()
        self.folder = folder
        store = try Store(folder: folder.url.appendingPathComponent("store", isDirectory: true))
        let editedFile = folder.url.appendingPathComponent("WIP.txt")
        self.editedFile = editedFile
        let runner = FakeProcessRunner { request in
            let edited = FileManager.default.fileExists(atPath: editedFile.path)
            switch request.arguments {
            case ["rev-parse", "--verify", "--quiet", "HEAD^{commit}"]:
                return .exits(0, lines: ["head"])
            case ["rev-parse", "--verify", "--quiet", "refs/croisquessein/snapshots/S-84^{commit}"]:
                return edited ? .exits(0, lines: ["snapshot"]) : .exits(1)
            case ["rev-parse", "head^{tree}"]:
                return .exits(0, lines: ["base-tree"])
            case ["rev-parse", "snapshot^{tree}"]:
                return .exits(0, lines: ["edited-tree"])
            case ["write-tree"]:
                return .exits(0, lines: [edited ? "edited-tree" : "base-tree"])
            case ["diff", "--shortstat", "--no-color", "HEAD", "edited-tree"]:
                return .exits(0, lines: [" 1 file changed, 1 insertion(+)"])
            default:
                return .exits(0)
            }
        }
        self.runner = runner
        git = Git(runner: runner, environment: Git.environment(home: folder.url))
    }

    var diffRequests: [[String]] {
        runner.requests.map(\.arguments).filter { $0.starts(with: ["diff", "--shortstat"]) }
    }

    func supervise() -> RunawaySupervision {
        let capture = ExitCapture(
            git: git, store: store, clock: clock, settings: CaptureSettings(),
            runFolder: RunFolder(root: folder.url.appendingPathComponent("runs"), startedAt: clock.now))
        let monitor = RunawayMonitor(capture: capture, lease: lease)
        let adapter = CodexAdapter(
            executable: Repository.fixture("bin/codex"), runner: SystemProcessRunner(), clock: clock,
            environment: Git.environment(home: folder.url), policy: .fixture(.codex))
        return monitor.supervise(session, adapter: adapter, worktree: folder.url, baseCommit: nil, startedAt: clock.now)
    }
}

private actor FixtureLease: LeaseStatusAdapter {
    var leases = [Lease(kind: "build", state: .holding), Lease(kind: "ui-gate", state: .waiting)]
    func set(_ leases: [Lease]) { self.leases = leases }
    func status(worktree: URL) async -> LeaseStatus { .read(leases) }
}

private func eventually<Value: Sendable>(_ read: () async throws -> Value?) async throws -> Value? {
    try await pollFor(read)
}
