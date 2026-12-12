import CroisquesseinTestSupport
import Foundation
import Testing

@testable import CroisquesseinKit

/// A fresh temporary folder, removed when the test ends. It stands in for the home folder the
/// queue command runs in, so no test reads the real one.
private struct TempFolder: ~Copyable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-order-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// `text` quoted for `/bin/sh`, so a checkout path with spaces still works.
private func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// The command line that runs the fake `queue` on the fixture queue `name`.
private func queueCommand(_ name: String) -> String {
    quoted(Repository.fixture("bin/queue").path) + " " + quoted(Repository.fixture("queues/\(name)").path)
}

/// The work source over the fixture queue `name`, read once through the real fake command.
private func readFixture(_ name: String, clock: ManualClock = ManualClock(), home: URL) async -> (WorkSource, QueueState) {
    let source = WorkSource(settings: WorkSourceSettings(queueCommand: queueCommand(name)), clock: clock, home: home)
    return (source, await source.refresh())
}

/// The snapshot export of `state`, encoded and read back as an export reader would.
private func export(_ state: QueueState) throws -> QueueState {
    try CroisquesseinSnapshot.decode(from: JSONEncoder().encode(CroisquesseinSnapshot(queue: state))).queue
}

/// A row with only what the order reads; the rest is filler.
private func row(
    _ id: String, _ itemClass: QueueItem.ItemClass, version: String = "v1.0.0", waitsOnItems: [String] = [],
    waitsOnDecisions: [String] = [], placement: QueueItem.Placement? = nil
) -> QueueItem {
    QueueItem(
        id: id, title: id, repository: "example/alpha", itemClass: itemClass, version: version, lane: "LOOP",
        waitsOnItems: waitsOnItems, waitsOnDecisions: waitsOnDecisions, landing: "origin/master",
        placement: placement, skill: "fix-issue")
}

@Suite struct OrderTests {
    @Test func theDefaultAndOldSettingsAllowOneTurnAndTheSavedZeroPersists() async throws {
        let home = try TempFolder()
        let store = try Store(folder: home.url)
        #expect(try await store.improvementSettings().turnsPerMilestone == 1)
        try await store.setSetting("{\"muteDays\":14}", for: ImprovementSettings.settingKey)
        let old = try await store.improvementSettings()
        #expect(old.turnsPerMilestone == 1 && old.muteDays == 14)
        try await store.setImprovementSettings(ImprovementSettings(turnsPerMilestone: 0))
        #expect(try await store.improvementSettings().turnsPerMilestone == 0)
    }

    @Test func theTurnUsesStoredIDsAndLeavesEveryKindOfWaitingRowOut() throws {
        var decoy = row("B-900", .chore)
        decoy.title = "Filed improvement"
        var otherRepo = row("B-901", .chore)
        otherRepo.repository = "example/beta"
        let waitingItem = row("B-902", .chore, waitsOnItems: ["S-901"])
        let waitingDecision = row("B-903", .chore, waitsOnDecisions: ["D-91"])
        let timing = row("B-904", .chore, placement: .lastAlone)
        let parked = row("B-905", .chore)
        let filed = ["B-901", "B-902", "B-903", "B-904", "B-905"].map { filedRow($0) }
        let queue = [row("S-901", .slice), decoy, otherRepo, waitingItem, waitingDecision, timing, parked]
        let ranked = Order.decide(queue, currentVersion: "v1.0.0", parked: [parked.id: "held"])
        let eligible = ranked.eligible.compactMap { id in queue.first { $0.id == id } }
        #expect(eligible.map(\.id) == ["S-901", "B-900", "B-901", "B-904"])
        #expect(Order.improvementDeparture(in: eligible, filed: filed, recent: [], at: .distantPast) == nil)
        #expect(Order.decide([timing], currentVersion: nil).next == NextItem(id: timing.id, runsAlone: true))
    }

    @Test func theTurnTakesTheFirstStoredRowUnlessOneRanAlreadyOrGateWorkComesFirst() throws {
        let slice = row("S-901", .slice)
        let first = row("B-901", .chore)
        let second = row("B-902", .chore)
        let filed = [filedRow(second.id), filedRow(first.id), filedRow("B-900")]
        let now = Date(timeIntervalSince1970: 123)
        let eligible = [slice, first, second]
        #expect(Order.improvementDeparture(in: eligible, filed: filed, recent: [], at: now)
            == OrderDeparture(chosen: first.id, orderNext: slice.id, reason: "improvement turn", at: now))

        // A filed improvement that already ran at its ordinary rank uses this milestone's turn.
        let prior = RunItem(item: "B-900", repository: slice.repository, number: 5, accounts: [.codex],
                            briefFile: "", sessions: [], resumes: [], outcomes: [], step: "closed", reason: "", at: now)
        #expect(Order.improvementDeparture(in: eligible, filed: filed, recent: [prior], at: now) == nil)
        #expect(Order.improvementDeparture(in: [first, second], filed: filed, recent: [], at: now) == nil)
        let gate = row("GATE-01", .chore, placement: .first)
        #expect(Order.improvementDeparture(in: [gate] + eligible, filed: filed, recent: [], at: now) == nil)
    }

    @Test func theFixturePromotesTheStoredChoreAtFiveAndZeroKeepsItsRank() async throws {
        let home = try TempFolder()
        for (scenario, expectedIndex) in [("improvement-turn", 5), ("improvement-turn-disabled", 10)] {
            let result = try await ScenarioRunner().run(
                scenarioAt: Repository.fixture("scenarios/\(scenario).json"),
                runsFolder: home.url.appendingPathComponent(scenario))
            let run = try #require(result.unattended?.first)
            #expect(run.digests?.first?.sinceGate == 5)
            #expect(run.items.count == 11)
            #expect(run.items.firstIndex { $0.item == "B-901" } == expectedIndex)
            #expect(run.items.filter { $0.item != "B-901" }.map(\.item) == (901...910).map { "S-\($0)" })
            let dispatch = try #require(result.decisions?.first { $0.kind == .dispatch && $0.item == "B-901" })
            let departure = dispatch.inputs?.departure
            #expect((departure?.reason == "improvement turn") == (expectedIndex == 5))
            #expect(dispatch.reason.contains("improvement turn") == (expectedIndex == 5))
            if expectedIndex == 5 {
                #expect(departure?.orderNext == "S-906")
                #expect(departure?.overrides.isEmpty == true)
            }
        }
    }

    @Test func aPendingRepairRunsBeforeAnImprovementTurn() async throws {
        let fixture = "queues/improvement-turn.json"
        let bench = try await RunLoopBench.make(queue: fixture)
        try bench.writeQueue(["S-901", "S-902", "S-903", "S-904", "B-901"], from: fixture)
        try await bench.store.setMilestoneSettings(MilestoneSettings(itemInterval: 2))
        try await bench.store.setPromptSettings(PromptSettings(templates: [.slice: "Run {id}", .chore: "Run {id}"]))
        try await UnattendedScenario.seedFiling(.init(id: "B-901", repository: "example/alpha"),
                                               store: bench.store, clock: ScenarioClock(now: bench.clock.now))
        let loop = try await bench.loop(.items(5))
        for _ in 0..<2 {
            guard case .took = try await loop.next() else {
                Issue.record("Expected one of the two pre-milestone slices to finish")
                return
            }
        }
        let date = bench.clock.now
        let repair = RepairItem(id: "repair-S-903-1", item: "S-903", branch: "croisquessein/S-903",
                                blocker: "check failed", log: "/fixture/log", createdAt: date)
        try await bench.store.recordOutcomes([
            OutcomeAction(item: repair.item, outcome: .queued, step: .repair, reason: repair.blocker,
                          branch: repair.branch, repair: repair, repository: "example/alpha", at: date),
        ])
        _ = try await loop.run()
        #expect(await loop.items.map(\.item) == ["S-901", "S-902", "S-903", "B-901", "S-904"])
        let decisions = try await bench.store.decisions(item: "B-901")
        #expect(decisions.first { $0.kind == .dispatch }?.inputs?.departure?.reason == "improvement turn")
    }

    private func filedRow(_ id: String) -> FiledImprovement {
        FiledImprovement(fingerprint: id, rowID: id, repository: "example/alpha", filedAt: .distantPast)
    }

    @Test func theNextItemIsTheHighestRankedEligibleRow() async throws {
        let home = try TempFolder()
        let (_, state) = await readFixture("order-ranked.json", home: home.url)
        #expect(state.queueRead.status == .fresh, "\(String(describing: state.queueRead.failure))")
        #expect(state.currentVersion == "v1.0.0")
        let order = try #require(state.order)
        #expect(order.next == NextItem(id: "GATE-02", runsAlone: false))
        #expect(state.nextItem?.id == "GATE-02")
        #expect(order.eligible == ["GATE-02", "I-07", "S-22", "CH-03", "CH-04"])
        #expect(order.skipped.map(\.id) == ["D-91", "S-21", "S-23", "S-60"])
        #expect(order.newCutOwed == nil)
        // With the first row gone, rank 1 comes next, ahead of a slice and a chore.
        let rest = Order.decide(state.items.filter { $0.id != "GATE-02" }, currentVersion: state.currentVersion)
        #expect(rest.next?.id == "I-07")
    }

    @Test func aRowWaitingOnAnItemAndOneWaitingOnADecisionAreSkippedEachWithItsReason() async throws {
        let home = try TempFolder()
        let (_, state) = await readFixture("order-ranked.json", home: home.url)
        let order = try #require(state.order)
        #expect(order.skip("S-21") == OrderSkip(id: "S-21", reasons: [SkipReason(.waitsOnItems, ["S-20"])]))
        #expect(order.skip("S-21")?.description == "S-21: waits on S-20")
        #expect(order.skip("S-23") == OrderSkip(id: "S-23", reasons: [SkipReason(.waitsOnDecisions, ["D-91"])]))
        #expect(order.skip("S-23")?.description == "S-23: waits on decision D-91")
        // Both kinds of wait on one row are each named.
        let both = Order.decide(
            [row("S-14", .slice, waitsOnItems: ["S-12", "S-13"], waitsOnDecisions: ["D-90", "D-94"])],
            currentVersion: "v1.0.0")
        #expect(both.next == nil)
        #expect(both.skip("S-14")?.description == "S-14: waits on S-12, S-13; waits on decisions D-90, D-94")
    }

    @Test func aFirstFlaggedRowGoesBeforeRankOneAndATimingRowGoesLastMarkedToRunAlone() async throws {
        let home = try TempFolder()
        let (_, ranked) = await readFixture("order-ranked.json", home: home.url)
        let order = try #require(ranked.order)
        // GATE-02 is a chore (rank 5) flagged first; I-07 is rank 1.
        #expect(ranked.items.first { $0.id == "GATE-02" }?.itemClass == .chore)
        #expect(order.eligible.prefix(2) == ["GATE-02", "I-07"])
        // CH-04 is timing work: a chore like CH-03, but last.
        #expect(order.eligible.last == "CH-04")
        // With every other row waiting, the timing row is next, and runs alone.
        let (_, waiting) = await readFixture("order-waiting.json", home: home.url)
        let alone = try #require(waiting.order)
        #expect(alone.next == NextItem(id: "CH-05", runsAlone: true))
        #expect(alone.skipped.map(\.description) == [
            "D-92: a decision owed goes to the gate, never to a worker",
            "S-30: waits on S-28, S-29",
            "S-31: waits on decision D-92",
        ])
    }

    @Test func aDecisionOwedIsNeverReturnedAsWork() async throws {
        // Even flagged first and alone in the queue, a decision owed is skipped.
        let owed = Order.decide([row("D-95", .decisionOwed, placement: .first)], currentVersion: "v1.0.0")
        #expect(owed.next == nil)
        #expect(owed.eligible.isEmpty)
        #expect(owed.skip("D-95")?.reasons == [SkipReason(.decisionOwed)])
        // A hand dispatch of one is refused, and nothing is logged.
        let home = try TempFolder()
        let (source, state) = await readFixture("order-ranked.json", home: home.url)
        #expect(state.order?.eligible.contains("D-91") == false)
        await #expect(throws: DispatchRefusal.decisionOwed("D-91")) { try await source.dispatch("D-91") }
        #expect(await source.state.departures.isEmpty)
    }

    @Test func withTheCurrentVersionsSlicesAllDoneTheAnswerIsNewCutOwedNeverASliceOfTheNextVersion() async throws {
        let home = try TempFolder()
        let (_, state) = await readFixture("order-emptied.json", home: home.url)
        let order = try #require(state.order)
        #expect(order.newCutOwed == "v1.0.0")
        #expect(order.next == nil)
        #expect(state.nextItem == nil)
        #expect(order.skip("S-60")?.reasons == [SkipReason(.otherVersion, ["v1.1.0", "v1.0.0"])])
        #expect(order.skip("S-60")?.description == "S-60: a slice of v1.1.0, not of the current version v1.0.0")
        #expect(order.skip("S-61")?.reasons.map(\.kind) == [.waitsOnItems, .otherVersion])
        // Other work still goes on while the cut is owed; the next version's slices never do.
        let withChore = Order.decide(state.items + [row("CH-06", .chore)], currentVersion: "v1.0.0")
        #expect(withChore.next?.id == "CH-06")
        #expect(withChore.newCutOwed == "v1.0.0")
        // A current-version slice still in the queue, even one waiting, means the version has not emptied.
        let waiting = Order.decide([row("S-59", .slice, waitsOnItems: ["S-10"])], currentVersion: "v1.0.0")
        #expect(waiting.newCutOwed == nil)
        // A queue naming no current version places no slice and owes no cut.
        let (_, unnamed) = await readFixture("mixed.json", home: home.url)
        #expect(unnamed.currentVersion == nil)
        #expect(unnamed.order?.newCutOwed == nil)
        #expect(unnamed.order?.skip("S-14")?.reasons.last == SkipReason(.noCurrentVersion))
        #expect(unnamed.order?.next?.id == "GATE-01")
    }

    @Test func aHandDispatchOutOfOrderIsLoggedWithItsReason() async throws {
        let home = try TempFolder()
        let clock = ManualClock()
        let (source, _) = await readFixture("order-ranked.json", clock: clock, home: home.url)
        // The order's own next row needs no reason.
        #expect(try await source.dispatch("GATE-02") == nil)
        #expect(await source.state.departures.isEmpty)
        let byHand = try #require(try await source.dispatch("S-22"))
        #expect(byHand == OrderDeparture(chosen: "S-22", orderNext: "GATE-02", reason: "chosen by hand", at: clock.now))
        #expect(byHand.description == "S-22 ahead of GATE-02: chosen by hand")
        clock.advance(by: .seconds(30))
        let overriding = try #require(try await source.dispatch("S-21", reason: "Greg asked for it first"))
        #expect(overriding.overrides == [SkipReason(.waitsOnItems, ["S-20"])])
        #expect(overriding.at == clock.now)
        #expect(overriding.description == "S-21 ahead of GATE-02: Greg asked for it first (overrides: waits on S-20)")
        await #expect(throws: DispatchRefusal.notInQueue("X-99")) { try await source.dispatch("X-99") }
        let state = await source.state
        #expect(state.departures == [byHand, overriding])
        // The log survives an item boundary, which re-derives the order.
        #expect(await source.itemBoundary().departures == [byHand, overriding])
        #expect(DispatchRefusal.notInQueue("X-99").description == "X-99 is not in the queue")
        #expect(DispatchRefusal.decisionOwed("D-91").description
            == "D-91 is a decision owed; it goes to the gate, never to a worker")
    }

    @Test func aHandDispatchWithNothingEligibleSaysSoAndOneBeforeAnyReadIsRefused() async throws {
        let home = try TempFolder()
        let unread = WorkSource(settings: WorkSourceSettings(queueCommand: queueCommand("order-emptied.json")), home: home.url)
        await #expect(throws: DispatchRefusal.notInQueue("S-60")) { try await unread.dispatch("S-60") }
        let (source, _) = await readFixture("order-emptied.json", home: home.url)
        let departure = try #require(try await source.dispatch("S-60"))
        #expect(departure.orderNext == nil)
        #expect(departure.description
            == "S-60 with nothing eligible: chosen by hand (overrides: a slice of v1.1.0, not of the current version v1.0.0)")
        #expect(SkipReason(.noCurrentVersion).description == "a slice, and the queue names no current version")
    }

    /// One fixture queue of the `order` demonstration and what its export must say.
    struct Demonstration: Sendable, CustomTestStringConvertible {
        let fixture: String
        let next: String?
        let skips: [String]
        let cut: String?
        var testDescription: String { fixture }
    }

    static let demonstrations = [
        Demonstration(fixture: "order-ranked.json", next: "GATE-02", skips: [
            "D-91: a decision owed goes to the gate, never to a worker",
            "S-21: waits on S-20",
            "S-23: waits on decision D-91",
            "S-60: a slice of v1.1.0, not of the current version v1.0.0",
        ], cut: nil),
        Demonstration(fixture: "order-waiting.json", next: "CH-05", skips: [
            "D-92: a decision owed goes to the gate, never to a worker",
            "S-30: waits on S-28, S-29",
            "S-31: waits on decision D-92",
        ], cut: nil),
        Demonstration(fixture: "order-emptied.json", next: nil, skips: [
            "D-93: a decision owed goes to the gate, never to a worker",
            "S-60: a slice of v1.1.0, not of the current version v1.0.0",
            "S-61: waits on S-60; a slice of v1.1.0, not of the current version v1.0.0",
        ], cut: "v1.0.0"),
    ]

    /// The `order` demonstration (D-15: no scenario runner before S-16): for each fixture queue the
    /// snapshot export lists the next item and every skip reason, in rank order, and reads back unchanged.
    @Test(arguments: demonstrations)
    func theExportListsTheNextItemAndEverySkipReason(_ demonstration: Demonstration) async throws {
        let home = try TempFolder()
        let (_, state) = await readFixture(demonstration.fixture, home: home.url)
        let exported = try export(state)
        #expect(exported == state)
        #expect(exported.order?.next?.id == demonstration.next)
        #expect(exported.order?.skipped.map(\.description) == demonstration.skips)
        #expect(exported.order?.newCutOwed == demonstration.cut)
        // Each reason's text is in the export itself, beside its kind.
        let json = String(decoding: try JSONEncoder().encode(CroisquesseinSnapshot(queue: state)), as: UTF8.self)
        for skip in try #require(state.order).skipped {
            for reason in skip.reasons {
                let text = String(decoding: try JSONEncoder().encode(reason.description), as: UTF8.self)
                #expect(json.contains("\"text\":\(text)"))
            }
        }
    }

    @Test func aStateFileWithoutAnOrderDecodesWithNoneAndNoDepartures() throws {
        let state = try CroisquesseinSnapshot.decode(from: Data(#"{"version": 1, "queue": {}}"#.utf8)).queue
        #expect(state.order == nil)
        #expect(state.currentVersion == nil)
        #expect(state.departures.isEmpty)
        #expect(state.nextItem == nil)
        let partial = try JSONDecoder().decode(OrderDecision.self, from: Data(#"{"newCutOwed": "v1.0.0"}"#.utf8))
        #expect(partial == OrderDecision(newCutOwed: "v1.0.0"))
    }

    @Test func aChangedQueueCommandDropsTheOrderWithTheQueue() async throws {
        let home = try TempFolder()
        let (source, state) = await readFixture("order-ranked.json", home: home.url)
        #expect(state.order != nil)
        await source.update(WorkSourceSettings(queueCommand: queueCommand("order-emptied.json")))
        #expect(await source.state.order == nil)
        #expect(await source.state.currentVersion == nil)
        #expect(await source.refresh().order?.newCutOwed == "v1.0.0")
    }

    @Test(arguments: [#""currentVersion": "  ","#, #""currentVersion": null,"#, ""])
    func aBlankOrMissingCurrentVersionReadsNone(field: String) throws {
        let output = #"{"format": 1, \#(field) "items": []}"#
        guard case .success(let reading) = WorkSourceAdapter.parse(output) else {
            Issue.record("\(output) did not parse")
            return
        }
        #expect(reading.currentVersion == nil)
    }
}
