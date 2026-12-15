import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

struct RemoteSessionProjectionTests {
    private let host = StudioIdentity(version: StudioClient.version, name: "Studio")
    private let start = Date(timeIntervalSince1970: 1_797_177_600)

    private func state(_ sessions: [LiveSession], at minutes: Double) -> RemoteSessionsState {
        RemoteSessionsState(snapshot: CroisquesseinSnapshot(now: start.addingTimeInterval(minutes * 60),
                                                            sessions: SessionsState(sessions: sessions)), host: host)
    }

    @Test func oneActiveSessionsCountersFollowTheHostThenTheListEmpties() throws {
        var session = LiveSession(item: "S-902", provider: .codex, status: .running, startedAt: start, tokens: 25,
                                  tail: ["Checking the worktree."], worktree: "/private/worktrees/s-902")
        let first = try #require(state([session], at: 1).rows.first)
        #expect(first.item == "S-902" && first.provider == .codex && first.status == .running)
        #expect(first.elapsed == 60 && first.tokens == 25 && first.diffstat == nil && first.lease == .none)
        session.tokens = 52
        session.diffstat = SessionDiffstat(files: 1, insertions: 1)
        session.lease = SessionLease(state: .holding, kind: "build")
        let second = try #require(state([session], at: 3).rows.first)
        #expect(second.execution == first.execution)
        #expect(second.elapsed == 180 && second.tokens == 52)
        #expect(second.diffstat == .init(files: 1, insertions: 1, deletions: 0))
        #expect(second.lease == .init(state: .holding, kind: "build"))
        session.lease = SessionLease(state: .waiting, kind: "ui-gate")
        #expect(state([session], at: 4).rows.first?.lease == .init(state: .waiting, kind: "ui-gate"))
        // A finished session leaves the active list, as the engine drops it once captured.
        session.status = .finished
        session.endedAt = start.addingTimeInterval(300)
        #expect(state([session], at: 6).rows.isEmpty)
        #expect(state([], at: 7).rows.isEmpty)
    }

    @Test func aStoppedOrParkedSessionNeverReadsRunning() throws {
        let ended = start.addingTimeInterval(600)
        var handedOff = LiveSession(item: "S-3", provider: .claudeCode, status: .running, startedAt: start)
        handedOff.handoff = SessionHandoff(to: .codex, state: .failed)
        var travelling = LiveSession(item: "S-4", provider: .claudeCode, status: .stopped, startedAt: start, endedAt: ended)
        travelling.handoff = SessionHandoff(to: .codex, state: .travelling)
        var arrived = LiveSession(item: "S-5", provider: .claudeCode, status: .running, startedAt: start)
        arrived.handoff = SessionHandoff(to: .codex, state: .arrived)
        let rows = state([
            LiveSession(item: "S-1", provider: .codex, status: .stopped, startedAt: start, endedAt: ended),
            LiveSession(item: "S-2", provider: .codex, status: .parked, startedAt: start, endedAt: ended),
            handedOff, travelling, arrived,
        ], at: 30).rows
        #expect(rows.map(\.status) == [.stopped, .parked, .parked, .stopped, .running])
        // An ended session's elapsed time stops at its end.
        #expect(rows[0].elapsed == 600)
        #expect(rows[3].handoffTo == .codex && rows[3].provider == .claudeCode)
        #expect(rows[4].provider == .codex && rows[4].handoffTo == nil)
    }

    @Test func twoExecutionsOfOneItemHaveDistinctStableIdentities() throws {
        let earlier = LiveSession(item: "S-22", provider: .codex, status: .stopped, startedAt: start)
        let later = LiveSession(item: "S-22", provider: .codex, status: .running, startedAt: start.addingTimeInterval(90))
        let relaunch = LiveSession(item: "S-22", provider: .claudeCode, status: .running, startedAt: start)
        let rows = state([later, earlier, relaunch], at: 5).rows
        #expect(Set(rows.map(\.execution)).count == 3)
        // The same execution keeps its identity from read to read, whatever moves around it.
        #expect(state([later], at: 9).rows.first?.execution == rows[0].execution)
        #expect(state([relaunch, earlier], at: 9).rows.last?.execution == rows[1].execution)
        // Even an indistinguishable pair, or two unrecorded starts, stays apart.
        let twins = state([later, later], at: 5).rows
        let unrecorded = state([LiveSession(item: "S-22", provider: .codex, status: .running),
                                LiveSession(item: "S-22", provider: .codex, status: .running)], at: 5).rows
        #expect(twins[0].execution != twins[1].execution)
        #expect(unrecorded[0].execution != unrecorded[1].execution)
        #expect(!rows[0].execution.contains("S-22"))
    }

    @Test func theReplyHoldsNoOutputWorktreeOrCommand() throws {
        let snapshot = try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/sessions-live.json")))
        var sessions = snapshot.sessions.sessions
        sessions[0].lease = SessionLease(state: .holding, kind: "/private/lease")
        sessions[1].item = "/private/item"
        let reply = RemoteSessionsState(
            snapshot: CroisquesseinSnapshot(now: snapshot.now, sessions: SessionsState(sessions: sessions)), host: host)
        let data = try JSONEncoder().encode(reply)
        let text = String(decoding: data, as: UTF8.self)
        for line in sessions.flatMap(\.tail) + sessions.compactMap(\.worktree) {
            #expect(!text.contains(line), "\(line)")
        }
        #expect(!text.contains("/private") && !text.contains("swift test") && !text.contains("Users"))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let row = try #require((json["rows"] as? [[String: Any]])?.first)
        #expect(Set(row.keys).isSubset(of: ["execution", "item", "provider", "status", "elapsed", "tokens",
                                            "diffstat", "lease", "handoffTo"]))
        let received = try JSONDecoder().decode(RemoteSessionsState.self, from: data)
        // The finished S-15 stays on the host; the path-like item and lease are hidden, not dropped.
        #expect(received.rows.map(\.item) == ["S-36", "…", "S-31"])
        #expect(received.rows[0].lease == .init(state: .holding, kind: "…"))
        #expect(received.rows[0].tokens == 182_340 && received.rows[0].elapsed == 48 * 60)
        #expect(received.host == host && received.now == snapshot.now)
    }
}
