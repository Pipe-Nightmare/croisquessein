import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let landingState = Repository.fixture("state/board-landing.json")
private let unconfirmedState = Repository.fixture("state/board-unconfirmed.json")
/// The distance between two columns' leading edges, in points.
private let pitch = Double(BoardLayout.columnWidth + BoardLayout.columnGap)

private func snapshot(_ url: URL) throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: url))
}

private func model(_ url: URL, focus: String? = nil) throws -> BoardViewModel {
    let state = try snapshot(url)
    return BoardViewModel(queue: state.queue, now: state.now, focus: focus)
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

@Suite struct LandingMotionTests {
    @Test func aConfirmedLandingMovesTheCardFromItsColumnToTheLandedPlaceOnTheLandingCurve() throws {
        let board = try model(landingState)
        // S-16 has left its column for the landed place, the board's last column.
        #expect(board.columns.map(\.id) == ["0/FOUNDATION", "2/AGENTS", "2/INTERFACE", "5/FOUNDATION", "landed"])
        #expect(board.columns[1].cards.map(\.id) == ["S-14", "S-17"])
        let landed = try #require(board.columns.last)
        #expect(landed.isLanded && landed.cards.map(\.id) == ["S-16"])
        // It starts three columns to the left, in 2/AGENTS, and travels on S-05's landing curve.
        let move = try #require(board.landing("S-16"))
        #expect(move.columns == 3)
        // Its slot in 2/AGENTS, first, stays open until the landing rests.
        #expect(move.origin?.column == "2/AGENTS" && move.origin?.index == 0)
        #expect(move.offset(at: 0, pitch: pitch) == -3 * pitch)
        #expect(move.offset(at: 1, pitch: pitch) == 0)
        for phase in stride(from: 0.0, through: 1.0, by: 0.05) {
            #expect(move.offset(at: phase, pitch: pitch) == Motion.landingOffset(phase, from: -3 * pitch))
        }
        // A card whose column is gone starts where that column would stand.
        let alone = BoardViewModel(queue: QueueState(
            items: [
                QueueItem(id: "S-1", title: "a", repository: "r", itemClass: .slice, version: "v1", lane: "ALPHA",
                          landing: "origin/master"),
                QueueItem(id: "S-2", title: "b", repository: "r", itemClass: .slice, version: "v1", lane: "BRAVO",
                          landing: "origin/master"),
                QueueItem(id: "S-3", title: "c", repository: "r", itemClass: .slice, version: "v1", lane: "CHARLIE",
                          landing: "origin/master"),
            ],
            landings: [ItemLanding(item: "S-2", state: .confirmed)]))
        #expect(alone.columns.map(\.id) == ["2/ALPHA", "2/CHARLIE", "landed"])
        #expect(alone.landing("S-2")?.columns == 1)
        #expect(alone.landing("S-2")?.origin == nil, "no column left to hold its slot")
    }

    @Test func atPhaseOneTheCardRestsInTheLandedRoleAndOvershootsExactlyOnceOnTheWay() throws {
        let board = try model(landingState)
        let card = try #require(board.card("S-16"))
        #expect(card.status == .landed)
        #expect(card.status.role == StatusRole.landed.role)
        #expect(card.status.symbol == StatusRole.landed.symbol)
        let move = try #require(board.landing("S-16"))
        let phases = stride(from: 0.0, through: 1.0, by: 0.01).map { $0 }
        let offsets = phases.map { move.offset(at: $0, pitch: pitch) }
        // It passes its place (an offset beyond 0) in one run of phases, then comes back to rest.
        var runs = 0
        var past = false
        for offset in offsets {
            if offset > 1e-9, !past { runs += 1 }
            past = offset > 1e-9
        }
        #expect(runs == 1)
        #expect(offsets.max()! > 0)
        #expect(offsets.last == 0)
        // One settle, no loop: past the end it stays at rest.
        #expect(move.offset(at: 1.5, pitch: pitch) == 0)
        #expect(board.statusCounts.contains(BoardStatusCount(status: .landed, count: 1)))
    }

    @Test func anUnconfirmedLandedReportProducesNoMotionAndShowsItsWaitingWord() throws {
        let board = try model(unconfirmedState)
        #expect(board.columns.map(\.id) == ["0/FOUNDATION", "2/AGENTS", "2/INTERFACE", "5/FOUNDATION"])
        #expect(board.columns[1].cards.map(\.id) == ["S-16", "S-14", "S-17"])
        #expect(board.landing("S-16") == nil)
        #expect(board.landings.isEmpty)
        let card = try #require(board.card("S-16"))
        #expect(card.status == .landingUnconfirmed)
        #expect(card.status.word(bundle: try localisation("en")) == "Landing unconfirmed")
        #expect(card.status.role != StatusRole.landed.role)
    }

    @Test func aLandingConfirmedWhileTheCardIsFocusedKeepsTheFocusOnIt() throws {
        let before = try model(unconfirmedState, focus: "S-16")
        let after = try model(landingState, focus: "S-16")
        #expect(after.focus == "S-16")
        #expect(after.emphasis(of: "S-16") == .focused)
        #expect(after.lines == before.lines)
        #expect(after.lines.map(\.to).sorted() == ["S-14", "S-17"])
        #expect(after.emphasis(of: "S-14") == .related)
    }

    @Test func everyNewBoardStringHasAllFiveLocales() throws {
        for locale in requiredLocales {
            let bundle = try localisation(locale)
            for key in ["board.status.landed", "board.status.landingUnconfirmed", "board.column.landed"] {
                let value = BoardStrings.string(key, bundle: bundle)
                #expect(value != key && !value.isEmpty, "\(locale): \(key)")
            }
        }
        // A state file without landings reads none.
        #expect(try snapshot(Repository.fixture("state/board-mixed.json")).queue.landings.isEmpty)
        let state = QueueState(landings: [ItemLanding(item: "S-16", state: .confirmed)])
        #expect(try JSONDecoder().decode(QueueState.self, from: JSONEncoder().encode(state)) == state)
    }

    @MainActor @Test func theLandingStripMovesTheCardAndTheUnconfirmedBoardStandsStill() throws {
        let size = CGSize(width: 1280, height: 800)
        let landing = try snapshot(landingState)
        let start = try #require(Capture.render(view: "board", snapshot: landing, appearance: .dark, size: size, phase: 0))
        let mid = try #require(Capture.render(view: "board", snapshot: landing, appearance: .dark, size: size, phase: 0.5))
        let rest = try #require(Capture.render(view: "board", snapshot: landing, appearance: .dark, size: size, phase: 1))
        #expect(start != mid && mid != rest && start != rest)
        // A plain capture draws the landing at rest.
        #expect(try #require(Capture.render(view: "board", snapshot: landing, appearance: .dark, size: size)) == rest)
        let unconfirmed = try snapshot(unconfirmedState)
        let a = try #require(Capture.render(view: "board", snapshot: unconfirmed, appearance: .dark, size: size, phase: 0))
        let b = try #require(Capture.render(view: "board", snapshot: unconfirmed, appearance: .dark, size: size, phase: 1))
        #expect(a == b)
    }
}
