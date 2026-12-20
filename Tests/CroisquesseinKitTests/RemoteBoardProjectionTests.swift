import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

// Its waits poll until the condition holds, bounded by this limit rather than a count of polls
// that a loaded machine spends first (B-35). The limit only stops a condition that never comes.
@Suite(.timeLimit(.minutes(5))) struct RemoteBoardProjectionTests {
    private let host = StudioIdentity(version: StudioClient.version, name: "Studio")

    @Test func onlyCardFieldsLeaveTheHost() throws {
        let now = ManualClock().now
        var item = QueueItem(id: "S-2", title: "Second", repository: "private-repo", itemClass: .slice,
                             version: "private-version", lane: "UI", tier: .tier(3), waitsOnItems: ["S-1"],
                             waitsOnDecisions: ["D-4"], ownedPaths: ["/private-file"], landing: "private-branch",
                             placement: .lastAlone, brief: "/private-brief", skill: "private-command")
        var first = item
        first.id = "/private-id"
        first.title = "Read /private-folder/file"
        item.waitsOnItems = [first.id]
        let read = CommandRead(isSet: true, readAt: now, failure: CommandFailure(
            at: now, problem: .exited(1, stderr: "private-credential")))
        let queue = QueueState(items: [first, item], queueRead: read,
                               decisions: [.init(id: "D-4", title: "private-decision", repository: "repo", citedBy: [])],
                               landings: [.init(item: first.id, state: .confirmed), .init(item: "S-2", state: .reported)])
        let snapshot = CroisquesseinSnapshot(queue: queue, now: now, journeys: [
            first.id: .unavailable(reason: "private-error"),
            "S-2": .followed(journey: QueueJourney(state: .gating, stage: "private-command"),
                             failingTests: ["private-output"])
        ])
        let board = RemoteBoardState(snapshot: snapshot, host: host)
        let data = try JSONEncoder().encode(board)
        #expect(!String(decoding: data, as: UTF8.self).contains("private-"))
        let received = try JSONDecoder().decode(RemoteBoardState.self, from: data)
        #expect(received.displayQueue.items.map(\.id) == ["#1", "S-2"])
        #expect(received.displayQueue.landings.map(\.isConfirmed) == [true, false])
        #expect(received.displayQueue.items.last?.waitsOnItems == ["#1"])
        #expect(received.displayQueue.items.last?.tier == .tier(3))
        #expect(received.displayQueue.items.last?.placement == .lastAlone)
        #expect(received.displayQueue.items.last?.waitsOnDecisions == ["D-4"])
        #expect(received.displayJourneys["S-2"] == .followed(journey: QueueJourney(state: .gating)))
        #expect(received.failedAt == now && received.readAt == now)
    }

    // MARK: - B-33: a merged queue's rows keep their project numbers
    /// A merged work source keys rows `alpha/B-26`; clients see the safe `displayID` instead, a
    /// repeated number gets a counter, and a row with no safe number keeps its position. Waits,
    /// outcomes and followed executions name each row the same way.
    @Test func aMergedQueuesRowsReachClientsByTheirProjectNumbers() throws {
        func item(_ id: String, _ display: String?, repository: String, waits: [String] = []) -> QueueItem {
            QueueItem(id: id, title: "Item", repository: repository, itemClass: .urgentDefect, version: "v1",
                      lane: "REMOTE-HOST", tier: .untiered, waitsOnItems: waits, landing: "origin/master",
                      displayID: display)
        }
        let queue = QueueState(items: [
            item("B-26", nil, repository: "example/gamma"),
            item("alpha/B-26", "B-26", repository: "example/alpha"),
            item("beta/B-26", "B-26", repository: "example/beta", waits: ["alpha/B-26", "delta/S-3"]),
            item("delta/S-3", "/private-number", repository: "example/delta"),
            item("epsilon/S-4", nil, repository: "example/epsilon"),
        ], queueRead: CommandRead(isSet: true, readAt: t0),
           landings: [.init(item: "beta/B-26", state: .confirmed)])
        let snapshot = CroisquesseinSnapshot(queue: queue, now: t0, outcomeTimes: ["beta/B-26": t0])
        let followed = FollowedExecution(execution: "e-1", item: "alpha/B-26", repository: "example/alpha",
                                         account: .codex, dispatchedAt: t0, latest: nil)
        let board = RemoteBoardState(snapshot: snapshot, host: host, followed: [followed])
        #expect(board.rows.map(\.id) == ["B-26", "B-26 (2)", "B-26 (3)", "#4", "#5"])
        #expect(board.rows[2].dependencies == ["B-26 (2)", "#4"])
        #expect(board.outcomes.map(\.id) == ["B-26 (3)"])
        #expect(board.executions.map(\.item) == ["B-26 (2)"])
        let text = String(decoding: try JSONEncoder().encode(board), as: UTF8.self)
        #expect(!text.contains("example") && !text.contains("private-") && !text.contains("alpha"))
    }

    // MARK: - B-24: no Dispatch offer for a class with no prompt template
    private static func dispatchable(_ id: String, _ itemClass: QueueItem.ItemClass) throws -> QueueItem {
        let fields: [String: Any] = [
            "id": id, "title": "Item \(id)", "repository": "example/alpha", "class": itemClass.rawValue,
            "version": "v1.0.0", "lane": "REMOTE-HOST", "tier": 1, "landing": "origin/master",
            "brief": "ISSUES.md#\(id.lowercased())", "sourceRevision": String(repeating: "a1", count: 20)]
        return try JSONDecoder().decode(QueueItem.self, from: JSONSerialization.data(withJSONObject: fields))
    }
    /// A defect row whose class has no prompt template carries no dispatch target, so no client
    /// offers a Dispatch the Studio could only refuse as not configured. A templated chore does.
    @Test func aRowWhoseClassHasNoPromptTemplateIsNotOfferedToClients() throws {
        let defect = try Self.dispatchable("B-26", .urgentDefect)
        let chore = try Self.dispatchable("H-3", .chore)
        let queue = QueueState(items: [defect, chore], queueRead: CommandRead(isSet: true, readAt: t0))
        let setup = ConfigSetup(prompts: PromptSettings(templates: [.chore: "Run {id}.", .urgentDefect: "  \n"]),
                                checkouts: [Checkout(repository: "example/alpha", folder: "/alpha")])
        let board = RemoteBoardState(snapshot: CroisquesseinSnapshot(
            queue: queue, now: t0, config: ConfigState(setup: setup)), host: host)
        #expect(board.rows.map(\.id) == ["B-26", "H-3"])
        #expect(board.rows[0].target == nil)
        #expect(board.rows[1].target == chore.remoteTarget && chore.remoteTarget != nil)
        // With no setup read the prompts are unknown: the row keeps its target and the Studio decides.
        let unread = RemoteBoardState(snapshot: CroisquesseinSnapshot(queue: queue, now: t0), host: host)
        #expect(unread.rows.map(\.target) == [defect.remoteTarget, chore.remoteTarget])
    }
    // MARK: - S-101: recent outcomes

    private typealias Outcome = RemoteBoardState.Outcome
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func board(landings: [ItemLanding] = [], journeys: [String: JourneyState]? = nil,
                       times: [String: Date]?, items: [QueueItem] = []) -> RemoteBoardState {
        let queue = QueueState(items: items, queueRead: CommandRead(isSet: true, readAt: t0), landings: landings)
        return RemoteBoardState(snapshot: CroisquesseinSnapshot(queue: queue, now: t0, journeys: journeys,
                                                                outcomeTimes: times), host: host)
    }

    @Test func outcomesAreNewestFirstAndKeepReportQueueAndConfirmationApart() throws {
        let gating = QueueJourney(state: .gating, stage: "private-stage")
        let board = board(
            landings: [.init(item: "S-1", state: .reported), .init(item: "S-2", state: .confirmed),
                       .init(item: "/private-folder/S-9", state: .reported)],
            journeys: ["S-3": .followed(journey: gating, failingTests: ["private-test"]),
                       "S-4": .notFollowed,
                       "S-5": .followed(journey: QueueJourney(state: .landed)),
                       "S-6": .unavailable(reason: "private-reason"),
                       "S-7": .followed(journey: QueueJourney(state: .withdrawn))],
            times: ["S-1": t0 - 50, "S-2": t0 - 10, "S-3": t0 - 30, "S-4": t0 - 20, "S-5": t0 - 40,
                    "S-6": t0 - 60, "S-7": t0, "/private-folder/S-9": t0 - 70, "S-8": t0])
        #expect(board.outcomes == [
            Outcome(id: "S-2", status: .confirmed, at: t0 - 10), Outcome(id: "S-4", status: .queued, at: t0 - 20),
            Outcome(id: "S-3", status: .gating, at: t0 - 30), Outcome(id: "S-5", status: .landing, at: t0 - 40),
            Outcome(id: "S-1", status: .reported, at: t0 - 50), Outcome(id: "S-6", status: .queued, at: t0 - 60),
            Outcome(id: "…", status: .reported, at: t0 - 70)
        ])
        let text = String(decoding: try JSONEncoder().encode(board), as: UTF8.self)
        #expect(!text.contains("private-"))
        #expect(try JSONDecoder().decode(RemoteBoardState.self, from: Data(text.utf8)) == board)
    }

    @Test func aConfirmedLandingOutranksItsJourneyAndOnlyTimedOutcomesShow() {
        let board = board(
            landings: [.init(item: "S-1", state: .confirmed), .init(item: "S-2", state: .reported)],
            journeys: ["S-1": .followed(journey: QueueJourney(state: .gating)),
                       "S-2": .followed(journey: QueueJourney(state: .rejected))],
            times: ["S-1": t0])
        #expect(board.outcomes == [Outcome(id: "S-1", status: .confirmed, at: t0)])
        #expect(self.board(landings: [.init(item: "S-1", state: .confirmed)], times: nil).outcomes.isEmpty)
        #expect(self.board(times: [:]).outcomes.isEmpty)
        let statuses: [QueueJourney.State: Outcome.Status?] = [
            .submitted: .queued, .queued: .queued, .batched: .queued, .unknown: .queued, .held: .held,
            .gating: .gating, .landing: .landing, .landed: .landing, .rejected: .rejected,
            .conflict: .rejected, .withdrawn: nil, .needsIntervention: nil
        ]
        for (state, status) in statuses {
            #expect(Outcome.Status(landing: nil, journey: .followed(journey: QueueJourney(state: state))) == status)
        }
        #expect(Outcome.Status(landing: .init(item: "S-1", state: .reported),
                               journey: .followed(journey: QueueJourney(state: .withdrawn))) == .reported)
        #expect(Outcome.Status(landing: .init(item: "S-1", state: .reported), journey: .notFollowed) == .reported)
    }

    @Test func overflowKeepsTheNewestAndQueueIdentifiersCarryOver() {
        var landings: [ItemLanding] = []
        var times: [String: Date] = [:]
        for index in 1...(RemoteBoardState.recentLimit + 4) {
            landings.append(.init(item: "S-\(index)", state: .confirmed))
            times["S-\(index)"] = t0 + Double(index)
        }
        landings.append(.init(item: "/private-id", state: .reported))
        times["/private-id"] = t0 + 100
        let item = QueueItem(id: "/private-id", title: "Title", repository: "r", itemClass: .slice, version: "v",
                             lane: "UI", tier: .untiered, waitsOnItems: [], waitsOnDecisions: [], landing: "")
        let board = board(landings: landings, times: times, items: [item])
        #expect(board.outcomes.count == RemoteBoardState.recentLimit)
        #expect(board.outcomes.first == Outcome(id: "#1", status: .reported, at: t0 + 100))
        #expect(board.outcomes.dropFirst().map(\.id) == (6...12).reversed().map { "S-\($0)" })
    }

    @Test func aRepliesShapeFromAnOlderHostIsIncompatible() throws {
        let board = board(landings: [.init(item: "S-1", state: .confirmed)], times: ["S-1": t0])
        var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(board)) as? [String: Any])
        fields["outcomes"] = nil
        let old = try JSONSerialization.data(withJSONObject: fields)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(RemoteBoardState.self, from: old) }
        // Outcomes arrived in version 3; later views (S-103) only raise it.
        #expect(StudioClient.version >= 3)
    }

    @Test func outcomeTimesSurviveAStateFile() throws {
        let snapshot = CroisquesseinSnapshot(now: t0, outcomeTimes: ["S-1": t0 - 60])
        let data = try JSONEncoder().encode(snapshot)
        #expect(String(decoding: data, as: UTF8.self).contains("2027-01-15T07:59:00Z"))
        #expect(try JSONDecoder().decode(CroisquesseinSnapshot.self, from: data) == snapshot)
        let bad = Data(#"{"version":1,"outcomeTimes":{"S-1":"yesterday"}}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(CroisquesseinSnapshot.self, from: bad) }
        #expect(try JSONDecoder().decode(CroisquesseinSnapshot.self, from: Data(#"{"version":1}"#.utf8))
            .outcomeTimes == nil)
    }

    /// The Done when: the Studio's own merge queue check, not the worker's word, confirms a landing.
    @Test func confirmationAdvancesOnlyWhenTheStudioChecks() async throws {
        let folder = try TemporaryFolder(), home = try TemporaryFolder(), lockkeeper = try TemporaryFolder()
        let clock = ManualClock(now: t0)
        let store = try Store(folder: folder.url)
        try await store.setMergeQueueSettings(MergeQueueSettings(rows: [
            .init(repository: "example/beta", key: "example", home: lockkeeper.url.path)
        ]))
        let branch = WorktreeManager.branch(for: "S-2")
        func lockkeeperSays(_ scenario: String) throws {
            var text = try String(contentsOf: Repository.fixture(
                "lockkeeper/scenarios/\(scenario)/queue-observation-v2.json"), encoding: .utf8)
            let now = Int(clock.now.timeIntervalSince1970)
            text = text.replacingOccurrences(of: #""observed_at": 1100"#, with: #""observed_at": \#(now - 10)"#)
                .replacingOccurrences(of: #""expires_at": 1220"#, with: #""expires_at": \#(now + 600)"#)
                .replacingOccurrences(of: "croisquessein/S-921", with: branch)
                .replacingOccurrences(of: "croisquessein/S-922", with: branch)
            try Data(text.utf8).write(to: lockkeeper.url.appendingPathComponent("queue-observation-v2.json"))
        }
        try lockkeeperSays("gating")
        _ = try await store.recordOutcomes([
            OutcomeAction(item: "S-1", outcome: .landed, step: .landingUnconfirmed,
                          reason: "could not reach /private-remote", at: t0 - 60),
            OutcomeAction(item: "S-2", outcome: .queued, step: .followingQueue, reason: "waiting for Lockkeeper status",
                          branch: branch, repository: "example/beta", at: t0 - 30)
        ])
        let service = RunService(folder: folder.url, clock: clock, home: home.url, processRunner: SystemProcessRunner())
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()
        await service.landingWatch()?.settled()
        let before = RemoteBoardState(snapshot: try await client.snapshot(), host: host)
        #expect(before.outcomes.map(\.id) == ["S-2", "S-1"])
        #expect(before.outcomes.map(\.status) == [.gating, .reported])

        try lockkeeperSays("landed")
        await clock.waitForSleepers()
        clock.advance(by: LandingWatch.queuePollInterval)
        try await pollUntil { try await store.latestOutcome(item: "S-2")?.step == .closed }
        await service.landingWatch()?.settled()
        let after = RemoteBoardState(snapshot: try await client.snapshot(), host: host)
        #expect(after.outcomes == [Outcome(id: "S-2", status: .confirmed, at: clock.now),
                                   Outcome(id: "S-1", status: .reported, at: t0 - 60)])
        #expect(!String(decoding: try JSONEncoder().encode(after), as: UTF8.self).contains("private-"))
        await service.stop()
        await store.close()
    }
}
