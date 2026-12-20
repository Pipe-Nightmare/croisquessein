@testable import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let mixedState = Repository.fixture("state/board-mixed.json")
private let journeyState = Repository.fixture("state/board-journey.json")
private let emptyState = Repository.fixture("state/board-empty.json")

private func snapshot(_ url: URL) throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: url))
}

private func item(
    _ id: String, _ itemClass: QueueItem.ItemClass = .slice, lane: String = "LOOP", tier: QueueItem.Tier = .tier(2),
    items: [String] = [], decisions: [String] = []
) -> QueueItem {
    QueueItem(
        id: id, title: "Item \(id)", repository: "example/alpha", itemClass: itemClass, version: "v1.0.0",
        lane: lane, tier: tier, waitsOnItems: items, waitsOnDecisions: decisions, landing: "origin/master",
        skill: "do-slice")
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

@Suite struct BoardViewModelTests {
    // MARK: Columns

    @Test func columnsAreOrderedByClassRankThenLaneAndCardsKeepQueueOrder() throws {
        let model = BoardViewModel(queue: try snapshot(mixedState).queue)
        #expect(model.columns.map(\.id) == ["0/FOUNDATION", "1/AGENTS", "2/AGENTS", "2/INTERFACE", "2/LOOP", "5/FOUNDATION"])
        #expect(model.columns.map { $0.cards.map(\.id) } == [
            ["D-90"], ["B-01"], ["S-16", "S-14", "S-17"], ["S-32", "S-15", "S-33"], ["S-40", "S-37"],
            ["GATE-01", "CH-02"],
        ])
        #expect(model.itemCount == 12)
    }

    @Test func aLaterLaneOfALowerClassStillComesAfterEveryLaneOfAHigherOne() {
        let queue = QueueState(items: [
            item("A", .chore, lane: "AGENTS"), item("B", .slice, lane: "ZULU"), item("C", .slice, lane: "ALPHA"),
            item("D", .slice, lane: "ZULU"),
        ])
        let model = BoardViewModel(queue: queue)
        #expect(model.columns.map(\.id) == ["2/ALPHA", "2/ZULU", "5/AGENTS"])
        #expect(model.columns[1].cards.map(\.id) == ["B", "D"])
    }

    // MARK: Tier colour

    @Test func eachCardsColourRoleFollowsItsTierAndAnUntieredCardCarriesTheMark() throws {
        let model = BoardViewModel(queue: try snapshot(mixedState).queue)
        let expected: [String: PaletteRole] = [
            "B-01": Palette.tier1, "S-14": Palette.tier1, "S-17": Palette.tier2, "S-32": Palette.tier2,
            "S-16": Palette.tier3, "GATE-01": Palette.tier3,
        ]
        for (id, role) in expected {
            let card = try #require(model.card(id))
            #expect(card.tierRole == role, "\(id)")
            #expect(!card.isUntiered, "\(id)")
        }
        for id in ["D-90", "S-15", "CH-02"] {
            let card = try #require(model.card(id))
            #expect(card.isUntiered, "\(id)")
            #expect(card.tierRole == BoardCard.untieredRole)
        }
        #expect(!Palette.tiers.contains(BoardCard.untieredRole))
        #expect(BoardStrings.tier(.untiered) == "Untiered")
        #expect(BoardStrings.tier(.tier(3)) == "Tier 3")
    }

    // MARK: Status

    @Test(arguments: [
        (BoardStatus.eligible, "textPrimary", "arrow.right.circle.fill", "Eligible"),
        (.waitingOnItem, "statusWaiting", "link.circle.fill", "Waiting on an item"),
        (.waitingOnDecision, "statusAttention", "questionmark.circle.fill", "Waiting on a decision"),
        (.running, "statusRunning", "play.circle.fill", "Running"),
        (.built, "statusBuilt", "hammer.fill", "Built"),
        (.parked, "statusFailed", "parkingsign.circle.fill", "Parked"),
        (.queued, "statusWaiting", "clock.fill", "Queued"),
        (.held, "statusWaiting", "pause.circle.fill", "Held"),
        (.gating, "statusRunning", "checklist", "Gating"),
        (.landing, "statusWaiting", "arrow.down.circle.fill", "Landing"),
        (.landingPending, "statusWaiting", "arrow.triangle.merge", "Landing pending"),
        (.landed, "statusLanded", "checkmark.circle.fill", "Landed"),
        (.rejected, "statusFailed", "xmark.octagon.fill", "Rejected"),
    ])
    func eachStatusGivesItsRoleSymbolAndWord(status: BoardStatus, role: String, symbol: String, word: String) throws {
        #expect(status.role.name == role)
        #expect(status.symbol == symbol)
        #expect(status.word(bundle: try localisation("en")) == word)
        #expect(NSImage(systemSymbolName: status.symbol, accessibilityDescription: nil) != nil, "\(symbol)")
    }

    @Test func everyStatusHasItsOwnSymbolAndWordInEveryLocale() throws {
        #expect(Set(BoardStatus.allCases.map(\.symbol)).count == BoardStatus.allCases.count)
        for locale in requiredLocales {
            let bundle = try localisation(locale)
            let words = BoardStatus.allCases.map { $0.word(bundle: bundle) }
            #expect(Set(words).count == words.count, "\(locale): \(words)")
            #expect(!words.contains { $0.hasPrefix("board.") }, "\(locale): \(words)")
        }
    }

    @Test func theQueueGivesEligibleOrWaitingAndADecisionWinsOverAnItem() throws {
        let model = BoardViewModel(queue: try snapshot(mixedState).queue)
        let statuses = Dictionary(uniqueKeysWithValues: model.columns.flatMap(\.cards).map { ($0.id, $0.status) })
        #expect(statuses["S-16"] == .eligible)
        #expect(statuses["S-17"] == .waitingOnItem)
        #expect(statuses["S-14"] == .waitingOnDecision)
        #expect(statuses["S-37"] == .waitingOnItem)
        #expect(model.statusCounts == [
            BoardStatusCount(status: .eligible, count: 7), BoardStatusCount(status: .waitingOnItem, count: 4),
            BoardStatusCount(status: .waitingOnDecision, count: 1),
        ])
    }

    @Test func croisquesseinsOwnProgressWinsOverTheQueuesWaits() {
        let queue = QueueState(items: [item("A"), item("B", items: ["A"]), item("C", decisions: ["D-01"])])
        let model = BoardViewModel(queue: queue, progress: ["A": .running, "B": .built, "C": .parked])
        #expect(model.columns[0].cards.map(\.status) == [.running, .built, .parked])
    }

    // MARK: Merge queue journeys

    @Test(arguments: [
        (QueueJourney.State.submitted, BoardStatus.queued, "Submitted to the queue"),
        (.queued, .queued, "Queued · position 3"),
        (.held, .held, "Held behind croisquessein/S-42"),
        (.batched, .queued, "Batch B-284"),
        (.gating, .gating, "Batch B-284 · gating: Tests · 4 min"),
        (.landing, .landing, nil),
        (.landed, .landed, nil),
        (.rejected, .rejected, "Rejected · 2 failing tests"),
        (.conflict, .rejected, "Merge conflict"),
        (.withdrawn, .parked, "Withdrawn"),
        (.needsIntervention, .parked, "Needs attention"),
        (.unknown, .queued, "Queue status unknown"),
    ] as [(QueueJourney.State, BoardStatus, String?)])
    func eachJourneyGivesItsStatusAndDetail(
        state: QueueJourney.State, status: BoardStatus, line: String?
    ) throws {
        let tests = state == .conflict ? [] : ["QueueOrderTests/testReady", "SnapshotTests/testRead"]
        let journey = QueueJourney(
            state: state, position: 3, behind: "croisquessein/S-42", batch: "B-284", tier: nil,
            stage: "Tests", elapsedSeconds: 241)
        let model = BoardViewModel(
            queue: QueueState(items: [item("A")]), journeys: ["A": .followed(journey: journey, failingTests: tests)])
        let card = try #require(model.card("A"))
        #expect(card.status == status)
        #expect(card.journey?.line(bundle: try localisation("en"), locale: Locale(identifier: "en")) == line)
        #expect(card.journey?.failingTests == (status == .rejected ? tests : []))
        #expect(model.columns[0].isLanded == (state == .landed))
    }

    @Test(arguments: [
        ("en", "Rejected · 1 failing test", "Rejected · 2 failing tests"),
        ("es", "Rechazado · 1 prueba fallida", "Rechazado · 2 pruebas fallidas"),
        ("de", "Abgelehnt · 1 fehlgeschlagener Test", "Abgelehnt · 2 fehlgeschlagene Tests"),
        ("fr", "Rejeté · 1 test en échec", "Rejeté · 2 tests en échec"),
        ("ja", "却下・失敗したテスト 1 件", "却下・失敗したテスト 2 件"),
    ])
    func theRejectionCountsAndListsTheNamedTests(locale: String, one: String, two: String) throws {
        let state = try snapshot(journeyState)
        let model = BoardViewModel(queue: state.queue, now: state.now, journeys: state.journeys)
        let rejected = try #require(model.card("S-96")?.journey)
        let bundle = try localisation(locale)
        let locale = Locale(identifier: locale)
        #expect(rejected.line(bundle: bundle, locale: locale) == two)
        #expect(rejected.failingTests == ["QueueOrderTests/testReady", "SnapshotTests/testRead"])

        let only = BoardJourney(.followed(journey: QueueJourney(state: .rejected), failingTests: ["testReady"]), now: nil)
        #expect(only.line(bundle: bundle, locale: locale) == one)
        #expect(only.failingTests == ["testReady"])
        let none = BoardJourney(.followed(journey: QueueJourney(state: .rejected)), now: nil)
        #expect(none.line(bundle: bundle, locale: locale) == nil)
        #expect(none.failingTests.isEmpty)
    }

    @Test func gateMinutesComeFromTheSnapshotsClock() throws {
        let state = try snapshot(journeyState)
        let journeys = try #require(state.journeys)
        let fixture = BoardViewModel(queue: state.queue, now: state.now, journeys: journeys)
        let later = BoardViewModel(queue: state.queue, now: date("2026-12-10T15:01:59Z"), journeys: journeys)
        let earlier = BoardViewModel(queue: state.queue, now: date("2026-12-10T14:55:59Z"), journeys: journeys)
        let withoutClock = BoardViewModel(queue: state.queue, journeys: journeys)
        #expect(fixture.card("S-86")?.journey?.gateMinutes == 4)
        #expect(later.card("S-86")?.journey?.gateMinutes == 5)
        #expect(earlier.card("S-86")?.journey?.gateMinutes == 0)
        #expect(withoutClock.card("S-86")?.journey?.gateMinutes == nil)
        #expect(withoutClock.card("S-86")?.journey?.line() == "Batch B-284 · gating: Tests")
        let observed = QueueJourney(state: .gating, elapsedSeconds: 121)
        #expect(BoardJourney(.followed(journey: observed), now: nil).gateMinutes == 2)
    }

    @Test func sparseObservationsKeepTheBadgeWithoutInventingDetail() throws {
        for state in [QueueJourney.State.queued, .held, .batched, .gating] {
            let journey = BoardJourney(.followed(journey: QueueJourney(state: state)), now: nil)
            #expect(journey.line() == nil)
        }
    }

    @Test func anUnusableObservationLeavesTheCardWaitingWhereItWas() throws {
        let english = try localisation("en")
        let items = [item("A"), item("B"), item("C")]
        let queue = QueueState(items: items)
        let journeys: [String: JourneyState] = [
            "A": .unavailable(reason: "Lockkeeper status file has expired"), "B": .notFollowed,
        ]
        let model = BoardViewModel(queue: queue, journeys: journeys)
        #expect(model.columns[0].cards.map(\.id) == ["A", "B", "C"])
        #expect(model.columns[0].cards.map(\.status) == [.queued, .queued, .eligible])
        #expect(model.card("A")?.journey?.line(bundle: english) == "Lockkeeper status file has expired")
        #expect(model.card("B")?.journey?.line(bundle: english) == "Not followed: not on Lockkeeper")
        #expect(model.card("C") == BoardViewModel(queue: queue).card("C"))
        #expect(model.landings.isEmpty)
    }

    @Test func aJourneyLandingReusesTheExistingLandingPlaceAndMove() throws {
        let state = try snapshot(journeyState)
        var queue = state.queue
        queue.landings = [ItemLanding(item: "S-94", state: .confirmed)]
        let model = BoardViewModel(queue: state.queue, now: state.now, journeys: state.journeys)
        let confirmed = BoardViewModel(queue: queue)
        #expect(model.landings == confirmed.landings)
        #expect(model.columns.last?.id == BoardColumn.landedID)
        #expect(model.columns.last?.cards.map(\.id) == ["S-94"])

        let expired = BoardViewModel(queue: queue, journeys: ["S-94": .unavailable(reason: "Queue status expired")])
        #expect(expired.card("S-94") == confirmed.card("S-94"))
    }

    @Test func theSnapshotPreservesOptionalJourneys() throws {
        let state = try snapshot(journeyState)
        let encoded = try JSONEncoder().encode(state)
        #expect(try CroisquesseinSnapshot.decode(from: encoded).journeys == state.journeys)
        #expect(state.journeys?.count == 5)
        #expect(try snapshot(mixedState).journeys == nil)
        let empty = try JSONEncoder().encode(CroisquesseinSnapshot.empty)
        #expect(!String(decoding: empty, as: UTF8.self).contains("journeys"))
    }

    @Test func onlyConfirmedLandingsClearTheCardsOwnWaits() throws {
        let queue = QueueState(items: [
            item("A"), item("B", items: ["A"], decisions: ["D-1"]), item("C", items: ["B"]),
        ], landings: [ItemLanding(item: "C", state: .reported)])
        let model = BoardViewModel(queue: queue, focus: "B", journeys: [
            "B": .followed(journey: QueueJourney(state: .landed)),
        ])
        #expect(try #require(model.card("B")).waitsOn.isEmpty)
        #expect(model.card("C")?.waitsOn == ["B"])
        #expect(model.lines == [DependencyLine(from: "B", to: "C")])
    }

    // MARK: Pending landings (B-27)

    @MainActor @Test func aPendingLandingNeverReadsAsEligibleOrOffersAStart() throws {
        let state = try snapshot(Repository.fixture("state/workspace-138.json"))
        // A pull request awaiting merge, three held for a combined landing, and one following the
        // queue before any journey was read.
        for item in ["S-163", "S-165", "S-166", "S-167", "S-174"] {
            let inspector = try #require(ItemInspectorModel(snapshot: state, item: "alpha/\(item)"))
            #expect(inspector.status != .eligible, "\(item)")
            #expect(!inspector.canWork, "\(item)")
            #expect(inspector.status == .landingPending, "\(item)")
        }
        // The projection's next row skips them, and a run's review knows they are already settled.
        let rows = ProjectsListModel(snapshot: state).rows
        for item in ["S-163", "S-165", "S-174"] {
            #expect(rows.first { $0.id == "alpha/\(item)" }?.status == .landingPending, "\(item)")
            #expect(ProjectsView.unavailable(in: state)["alpha/\(item)"] == .settled, "\(item)")
        }
        // A merge queue journey, a confirmed landing and a reported one still say more.
        let board = BoardViewModel(queue: state.queue, now: state.now, journeys: state.journeys, landing: state.landing)
        #expect(board.card("alpha/S-160")?.status == .gating)
        #expect(board.card("alpha/S-164")?.status == .landed)
        #expect(board.card("alpha/S-168")?.status == .landingUnconfirmed)
    }

    @Test(arguments: [
        (LandingFollow.Evidence.awaiting, BoardStatus.landingPending),
        (.unconfirmed, .landingPending),
        (.refused, .landingPending),
        (.failed, .eligible),
        (.confirmed, .eligible),
    ])
    func eachFollowsEvidenceDecidesWhetherItsLandingIsPending(evidence: LandingFollow.Evidence, status: BoardStatus) {
        let queue = QueueState(items: [item("A"), item("B", items: ["A"])])
        let follows = [LandingFollow.Route.pullRequest, .held, .mergeQueue, .direct].map { route in
            LandingState(follows: [LandingFollow(
                item: "A", repository: "example/alpha", route: route, evidence: evidence, reason: "",
                checkedAt: date("2026-12-17T09:00:00Z"))])
        }
        for landing in follows {
            let model = BoardViewModel(queue: queue, landing: landing)
            #expect(model.card("A")?.status == status, "\(landing.follows[0].route)")
            #expect(model.card("B")?.status == .waitingOnItem)
        }
    }

    @Test func aPendingLandingWinsOverProgressAndWaitsButNotOverTheQueuesLandingOrAJourney() {
        let pending = LandingState(follows: ["A", "B", "C", "D"].map {
            LandingFollow(item: $0, route: .pullRequest, evidence: .awaiting, reason: "", checkedAt: date("2026-12-17T09:00:00Z"))
        } + [LandingFollow(item: "E", repository: "example/beta", route: .held, evidence: .awaiting, reason: "",
                           checkedAt: date("2026-12-17T09:00:00Z"))])
        let queue = QueueState(
            items: [item("A", decisions: ["D-1"]), item("B"), item("C"), item("D"), item("E")],
            landings: [ItemLanding(item: "C", state: .reported)])
        let model = BoardViewModel(
            queue: queue, progress: ["B": .built], journeys: ["D": .followed(journey: QueueJourney(state: .gating))],
            landing: pending)
        #expect(model.columns[0].cards.map(\.status) == [.landingPending, .landingPending, .landingUnconfirmed, .gating, .eligible])
        #expect(model.statusCounts.first { $0.status == .landingPending }?.count == 2)
    }

    // MARK: Focus and lines

    @Test func theFocusedItemsLinesConnectExactlyItsDependenciesAndDependents() throws {
        let queue = try snapshot(mixedState).queue
        let model = BoardViewModel(queue: queue, focus: "S-14")
        #expect(model.focus == "S-14")
        #expect(model.lines == [
            DependencyLine(from: "S-16", to: "S-14"), DependencyLine(from: "D-90", to: "S-14"),
            DependencyLine(from: "S-14", to: "S-15"),
        ])
        #expect(model.emphasis(of: "S-14") == .focused)
        for id in ["S-16", "D-90", "S-15"] { #expect(model.emphasis(of: id) == .related, "\(id)") }
        for id in ["S-17", "S-32", "B-01"] { #expect(model.emphasis(of: id) == .none, "\(id)") }

        let s32 = BoardViewModel(queue: queue, focus: "S-32")
        #expect(Set(s32.lines) == [DependencyLine(from: "S-32", to: "S-33"), DependencyLine(from: "S-32", to: "S-37")])
    }

    @Test func noLineShowsWithoutFocusOrForAnIdNotOnTheBoard() throws {
        let queue = try snapshot(mixedState).queue
        for focus in [nil, "S-99"] as [String?] {
            let model = BoardViewModel(queue: queue, focus: focus)
            #expect(model.lines.isEmpty)
            #expect(model.focus == nil)
            #expect(model.emphasis(of: "S-14") == .none)
        }
    }

    @Test func aDependencyThatIsNotOnTheBoardDrawsNoLineButIsStillListed() {
        let queue = QueueState(items: [item("A", items: ["GONE"]), item("A2", items: ["A", "A"])])
        let model = BoardViewModel(queue: queue, focus: "A")
        #expect(model.lines == [DependencyLine(from: "A", to: "A2")])
        #expect(model.card("A")?.waitsOn == ["GONE"])
        #expect(BoardStrings.waitsOn(["S-16", "D-90"], locale: Locale(identifier: "en")) == "Waits on S-16, D-90")
    }

    @Test func aLineBetweenColumnsJoinsFacingEdgesAndOneInAColumnBowsOutOnTheLeft() {
        let left = CGRect(x: 0, y: 0, width: 100, height: 40)
        let right = CGRect(x: 150, y: 100, width: 100, height: 40)
        let forward = DependencyRoute(from: left, to: right)
        #expect(forward.start == CGPoint(x: 100, y: 20))
        #expect(forward.end == CGPoint(x: 150, y: 120))
        #expect(forward.arrival.dx > 0.99)
        let backward = DependencyRoute(from: right, to: left)
        #expect(backward.start == CGPoint(x: 150, y: 120))
        #expect(backward.end == CGPoint(x: 100, y: 20))
        #expect(backward.arrival.dx < -0.99)

        let below = CGRect(x: 0, y: 100, width: 100, height: 40)
        let column = DependencyRoute(from: left, to: below)
        #expect(column.start == CGPoint(x: 0, y: 20))
        #expect(column.end == CGPoint(x: 0, y: 120))
        let bounds = column.path.boundingRect
        #expect(abs(bounds.minX + DependencyRoute.sameColumnBow) < 0.5, "\(bounds)")
        #expect(column.arrival.dx > 0.99, "arrives pointing into the card")
        #expect(column.arrowhead.boundingRect.maxX <= column.end.x + 0.001)
    }

    // MARK: Empty and stale

    @Test func anEmptyQueueGivesTheEmptyStateForWhyItIsEmpty() throws {
        let board = BoardViewModel(queue: try snapshot(emptyState).queue)
        #expect(board.emptyState == .emptyQueue)
        #expect(board.staleMark == nil)
        #expect(board.columns.isEmpty)
        #expect(BoardViewModel(queue: QueueState()).emptyState == .noWorkSource)
        #expect(BoardViewModel(queue: QueueState(queueRead: CommandRead(isSet: true))).emptyState == .notRead)
        let failure = CommandFailure(at: date("2026-12-10T14:00:00Z"), problem: .exited(2, stderr: "no remote"))
        let failed = BoardViewModel(queue: QueueState(queueRead: CommandRead(isSet: true, failure: failure)))
        #expect(failed.emptyState == .failed("exited 2: no remote"))
        #expect(failed.staleMark == nil)
        #expect(BoardViewModel(queue: try snapshot(mixedState).queue).emptyState == nil)
    }

    @Test func aStaleQueueGivesTheStaleMarkWithItsAgeFromTheSnapshotsNow() throws {
        let state = try snapshot(mixedState)
        #expect(state.now == date("2026-12-10T15:00:00Z"))
        #expect(state.queue.queueRead.status == .stale)
        let model = BoardViewModel(queue: state.queue, now: state.now)
        let mark = try #require(model.staleMark)
        #expect(mark.age == 2 * 3600 + 48 * 60)
        #expect(mark.failure.hasPrefix("exited 128: fatal: unable to access"))
        let english = try localisation("en")
        #expect(BoardStrings.stale(age: mark.age, bundle: english, locale: Locale(identifier: "en"))
            == "Stale: read 2 hours, 48 minutes ago")

        let withoutNow = try #require(BoardViewModel(queue: state.queue).staleMark)
        #expect(withoutNow.age == 2 * 3600 + 46 * 60, "taken at the failure, never the wall clock")
        #expect(BoardViewModel(queue: state.queue, now: date("2026-12-10T12:00:00Z")).staleMark?.age == 0)
    }

    @Test func aFreshQueueHasNoStaleMark() throws {
        let read = CommandRead(isSet: true, readAt: date("2026-12-10T14:00:00Z"))
        #expect(BoardViewModel(queue: QueueState(items: [item("A")], queueRead: read)).staleMark == nil)
    }

    @Test func theSnapshotsNowIsISO8601AndABadOneNamesItsField() throws {
        let encoded = try JSONEncoder().encode(CroisquesseinSnapshot(now: date("2026-12-10T15:00:00Z")))
        let text = try #require(String(data: encoded, encoding: .utf8))
        #expect(text.contains("\"now\":\"2026-12-10T15:00:00Z\""), "\(text)")
        #expect(try CroisquesseinSnapshot.decode(from: encoded).now == date("2026-12-10T15:00:00Z"))
        #expect(throws: SnapshotDecodingError.self) {
            try CroisquesseinSnapshot.decode(from: Data(#"{"version": 1, "now": "tomorrow"}"#.utf8))
        }
        do {
            _ = try CroisquesseinSnapshot.decode(from: Data(#"{"version": 1, "now": "tomorrow"}"#.utf8))
        } catch {
            #expect(error.field == "now")
        }
        #expect(CroisquesseinSnapshot.empty.now == nil)
    }

    // MARK: Plurals

    @Test(arguments: [
        ("en", [0: "0 items", 1: "1 item", 2: "2 items", 12: "12 items"]),
        ("es", [0: "0 elementos", 1: "1 elemento", 2: "2 elementos", 12: "12 elementos"]),
        ("de", [0: "0 Einträge", 1: "1 Eintrag", 2: "2 Einträge", 12: "12 Einträge"]),
        ("fr", [0: "0 élément", 1: "1 élément", 2: "2 éléments", 12: "12 éléments"]),
        ("ja", [0: "0件", 1: "1件", 2: "2件", 12: "12件"]),
    ])
    func countsUsePluralFormsInAllFiveLocales(locale: String, expected: [Int: String]) throws {
        let bundle = try localisation(locale)
        for (count, text) in expected {
            #expect(BoardStrings.itemCount(count, bundle: bundle, locale: Locale(identifier: locale)) == text)
        }
    }

    @Test(arguments: [
        ("en", "1 hour", "2 hours"), ("es", "1 hora", "2 horas"), ("de", "1 Stunde", "2 Stunden"),
        ("fr", "1 heure", "2 heures"), ("ja", "1時間", "2時間"),
    ])
    func theStaleAgeUsesEachLocalesPluralForms(locale: String, one: String, two: String) throws {
        let bundle = try localisation(locale)
        let at = Locale(identifier: locale)
        // Some locales put a no-break space between the number and its unit; compare plain spaces.
        let stale = { (age: TimeInterval) in
            BoardStrings.stale(age: age, bundle: bundle, locale: at)
                .replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
        }
        #expect(stale(3600).contains(one), "\(stale(3600))")
        #expect(stale(7200).contains(two), "\(stale(7200))")
        #expect(!stale(7200).contains("board."))
    }

    @Test func everyClassHasAColumnNameInEveryLocale() throws {
        for locale in requiredLocales {
            let bundle = try localisation(locale)
            let names = QueueItem.ItemClass.allCases.map { BoardStrings.className($0, bundle: bundle) }
            #expect(Set(names).count == names.count, "\(locale): \(names)")
            #expect(!names.contains { $0.hasPrefix("board.") }, "\(locale)")
        }
    }
}

/// The board as captured: `--focus`, the catalog entry, and the pixels the tier and status roles draw.
@MainActor @Suite struct BoardCaptureTests {
    /// How many pixels are exactly `color`, at full opacity.
    private func count(_ color: HexColor, in bitmap: CaptureBitmap) -> Int {
        var total = 0
        for i in stride(from: 0, to: bitmap.pixels.count, by: 4)
        where bitmap.pixels[i] == color.red && bitmap.pixels[i + 1] == color.green && bitmap.pixels[i + 2] == color.blue
            && bitmap.pixels[i + 3] == 255 {
            total += 1
        }
        return total
    }

    /// S-130: Projects took the board's sidebar place; the column board keeps its capture name.
    @Test func theBoardIsACaptureAndProjectsIsTheMainView() throws {
        let entry = try #require(ViewCatalog.entry(named: "board"))
        if case .sidebar = entry.placement { Issue.record("the column board left the sidebar") }
        let projects = try #require(ViewCatalog.entry(named: "projects"))
        guard case .sidebar(let title, _) = projects.placement else {
            Issue.record("Projects is a main view")
            return
        }
        #expect(title() == "Projects")
    }

    @Test func aFocusNamingNoItemInTheQueueExitsWithUsageAndWritesNothing() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("board-\(UUID().uuidString)")
        let result = Capture.run(arguments: [
            "--view", "board", "--state", mixedState.path, "--appearance", "light", "--out", out.path,
            "--focus", "S-99",
        ])
        #expect(result.status == Capture.Status.usage)
        #expect(result.error.contains("--focus 'S-99' is not an item"))
        #expect(result.written == nil)
        #expect(!FileManager.default.fileExists(atPath: out.path))
        let blank = Capture.run(arguments: [
            "--view", "board", "--state", mixedState.path, "--appearance", "light", "--out", out.path, "--focus", " ",
        ])
        #expect(blank.status == Capture.Status.usage)
    }

    @Test(arguments: [CaptureAppearance.light, .dark])
    func theFocusedCaptureDrawsLinesInTheFocusedTiersColourAndTheBoardItsRoles(appearance: CaptureAppearance) throws {
        let state = try snapshot(mixedState)
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        let plain = try #require(Capture.render(view: "board", snapshot: state, appearance: appearance))
        let focused = try #require(Capture.render(view: "board", snapshot: state, appearance: appearance, focus: "S-14"))
        #expect(plain != focused)
        // Every tier's stripe, the untiered dashes and the stale banner's symbol are drawn.
        for role in Palette.tiers + [BoardCard.untieredRole, StatusRole.attention.role, StatusRole.waiting.role] {
            #expect(count(role.value(in: scheme), in: plain) > 200, "\(role) in \(appearance)")
        }
        // The lines, in S-14's tier 1 green, add to the stripes, rings and dots already there.
        let tier1 = Palette.tier1.value(in: scheme)
        #expect(count(tier1, in: focused) > count(tier1, in: plain) + 2000, "lines in \(appearance)")
        #expect(count(Palette.raised.value(in: scheme), in: focused) > count(Palette.raised.value(in: scheme), in: plain))
        // The ground is the board's ground.
        let corner = plain.rgba(x: 4, y: plain.height - 4)
        let ground = Palette.ground.value(in: scheme)
        #expect(Int((corner.r * 255).rounded()) == Int(ground.red) && Int((corner.b * 255).rounded()) == Int(ground.blue))
    }

    @Test(arguments: [CaptureAppearance.light, .dark])
    func theEmptyBoardDrawsItsCardAndNoTierColour(appearance: CaptureAppearance) throws {
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        let bitmap = try #require(Capture.render(view: "board", snapshot: try snapshot(emptyState), appearance: appearance))
        #expect(count(Palette.surface.value(in: scheme), in: bitmap) > 100_000)
        for role in Palette.tiers { #expect(count(role.value(in: scheme), in: bitmap) == 0, "\(role)") }
    }

    @Test func theMixedBoardsColumnsFitTheCaptureWidthWithoutClipping() throws {
        let columns = CGFloat(BoardViewModel(queue: try snapshot(mixedState).queue).columns.count)
        let width = 2 * BoardLayout.margin + columns * BoardLayout.columnWidth + (columns - 1) * BoardLayout.columnGap
        #expect(width <= Renderer.defaultSize.width, "\(width) points of columns in \(Renderer.defaultSize.width)")
        // The rightmost column's cards draw on the surface, so its far edge is not ground.
        let state = try snapshot(mixedState)
        let bitmap = try #require(Capture.render(view: "board", snapshot: state, appearance: .light))
        let right = Int((width - BoardLayout.margin) * Renderer.scale) - 8
        let surface = Palette.surface.value(in: .light)
        let hits = (0..<bitmap.height).filter { y in
            let p = bitmap.rgba(x: right, y: y)
            return Int((p.r * 255).rounded()) == Int(surface.red) && Int((p.b * 255).rounded()) == Int(surface.blue)
        }
        #expect(hits.count > 100, "the last column is drawn at x = \(right)")
        // A card takes its content's height: below the first column's one card is ground, not card.
        let ground = Palette.ground.value(in: .light)
        let below = bitmap.rgba(x: Int((BoardLayout.margin + BoardLayout.columnWidth / 2) * Renderer.scale), y: 700 * 2)
        #expect(Int((below.r * 255).rounded()) == Int(ground.red) && Int((below.b * 255).rounded()) == Int(ground.blue),
                "\(below)")
    }

    @Test(arguments: [CaptureAppearance.light, .dark])
    func queueJourneysRenderOnTheirCards(appearance: CaptureAppearance) throws {
        var state = try snapshot(journeyState)
        let withJourneys = try #require(Capture.render(view: "board", snapshot: state, appearance: appearance))
        state.journeys = nil
        let withoutJourneys = try #require(Capture.render(view: "board", snapshot: state, appearance: appearance))
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        for status in [BoardStatus.queued, .gating, .landed, .rejected] {
            let color = status.role.value(in: scheme)
            #expect(count(color, in: withJourneys) > count(color, in: withoutJourneys))
        }
    }

    @Test(arguments: [CaptureAppearance.light, .dark])
    func aWaitLabelDisappearsOnlyOnConfirmation(appearance: CaptureAppearance) throws {
        func render(_ row: QueueItem, _ landing: ItemLanding) throws -> CaptureBitmap {
            let state = CroisquesseinSnapshot(queue: QueueState(items: [row], landings: [landing]))
            return try #require(Capture.render(view: "board", snapshot: state, appearance: appearance))
        }
        let stale = item("B", items: ["A"], decisions: ["D-1"])
        let clean = item("B")
        let confirmed = ItemLanding(item: "B", state: .confirmed)
        let reported = ItemLanding(item: "B", state: .reported)
        #expect(try render(stale, confirmed) == render(clean, confirmed))
        #expect(try render(stale, reported) != render(clean, reported))
    }

    @Test func theSameFocusedStateCapturedTwiceIsPixelIdentical() throws {
        let state = try snapshot(mixedState)
        let first = Capture.render(view: "board", snapshot: state, appearance: .dark, focus: "S-14")
        let second = Capture.render(view: "board", snapshot: state, appearance: .dark, focus: "S-14")
        #expect(first != nil && first == second)
    }
}
