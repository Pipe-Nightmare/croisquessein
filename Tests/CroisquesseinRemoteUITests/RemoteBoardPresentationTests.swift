import CroisquesseinRemote
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinRemoteUI

@Suite @MainActor struct RemoteBoardPresentationTests {
    private let host = StudioIdentity(version: 1, name: "Fixture Studio")
    private let now = Date(timeIntervalSince1970: 200)

    private func row(_ id: String, waits: [String] = [], confirmed: Bool? = nil,
                     journey: String? = nil, decisions: [String] = []) -> RemoteBoardState.Row {
        .init(id: id, title: "Title " + id, lane: "UI", rank: 2, tier: 2, placement: "first",
              dependencies: waits, decisions: decisions, confirmed: confirmed, journey: journey)
    }

    private func board(_ rows: [RemoteBoardState.Row], read: Bool = true, failed: Bool = false) -> RemoteBoardState {
        .init(host: host, rows: rows, now: now, configured: true, readAt: read ? now : nil, failedAt: failed ? now : nil)
    }

    private actor Client: StudioConnecting, StudioBoardReading {
        var replies: [Result<RemoteBoardState, RemoteFailure>]
        var reads = 0
        init(_ replies: [Result<RemoteBoardState, RemoteFailure>]) { self.replies = replies }
        func connect(_ enrollment: Enrollment) -> StudioIdentity { StudioIdentity(version: 1, name: "Fixture Studio") }
        func board(_ enrollment: Enrollment) throws -> RemoteBoardState {
            reads += 1
            return try replies.removeFirst().get()
        }
    }

    @Test(arguments: [RemoteFailure.untrusted, .incompatible, .refused])
    func sceneReadsOnlyInForegroundAndClearsRejectedHost(_ error: RemoteFailure) async throws {
        let full = board([row("A")]), empty = board([])
        let client = Client([.success(full), .failure(.unavailable), .success(empty), .failure(error)])
        let mode = RemoteMode(storage: MemoryStorage(), client: client, reader: client, now: { self.now },
                              pause: { throw CancellationError() })
        let enrollment = Enrollment(address: .init(ip: "127.0.0.1", port: 7482), pin: Data(repeating: 1, count: 32),
                                    client: UUID(), secret: Data(repeating: 2, count: 32))
        await mode.connect(code: try enrollment.code())
        await mode.watchScene(active: true)
        #expect(mode.board == full && mode.host == host.name && mode.status == .connected)
        await mode.watchScene(active: false)
        #expect(await client.reads == 1)
        await mode.watchScene(active: true)
        #expect(mode.board == full && mode.updated == now && mode.status == .stale)
        await mode.watchScene(active: true)
        #expect(mode.board == empty && mode.status == .connected)
        await mode.watchScene(active: true)
        #expect(mode.board == nil && mode.updated == nil && mode.pollID == nil && mode.host == nil)
        #expect(mode.status == (error == .refused ? .refused : error == .untrusted ? .untrusted : .incompatible))
    }

    @Test func selectionFollowsLiveDependenciesAndConfirmedCardsLoseWaits() {
        let full = board([row("B", waits: ["A"]), row("A"), row("C", waits: ["A"], confirmed: true),
                          row("D", waits: ["B"], confirmed: false)])
        let model = RemoteBoardPresentation(full, selected: "B")
        #expect(model.selection?.waitsOn == ["A"])
        #expect(model.dependents == ["D"])
        #expect(model.statuses == [.eligible, .waitingOnItem, .landingUnconfirmed, .landed])
        #expect(model.counts[.eligible] == 1)
        #expect(model.emphasis("A") == .related && model.emphasis("B") == .focused)
        #expect(model.emphasis("D") == .related && model.emphasis("C") == .none)
        #expect(model.columns.flatMap { model.groups[$0]!.map(\.id) } == ["B", "A", "D", "C"])
        #expect(full.rows.map(\.status) == [.waitingOnItem, .eligible, .landed, .landingUnconfirmed])
        #expect(full.rows[2].waitsOn.isEmpty)
        #expect(RemoteBoardPresentation(board([]), selected: "B").selection == nil)
        #expect(row("E", decisions: ["D-1"]).status == .waitingOnDecision)
        #expect(row("F", confirmed: true, journey: "gating").status == .landed)
        #expect(row("G", confirmed: false, journey: "gating").status == .gating)
    }

    @Test func suspendingAnOutstandingReadDiscardsItsResult() async throws {
        actor Delayed: StudioConnecting, StudioBoardReading {
            var continuation: CheckedContinuation<RemoteBoardState, Never>?
            func connect(_ enrollment: Enrollment) -> StudioIdentity { .init(version: 1, name: "Studio") }
            func board(_ enrollment: Enrollment) async -> RemoteBoardState {
                await withCheckedContinuation { continuation = $0 }
            }
            func finish(_ value: RemoteBoardState) { continuation?.resume(returning: value) }
        }
        let client = Delayed()
        let mode = RemoteMode(storage: MemoryStorage(), client: client, reader: client)
        let enrollment = Enrollment(address: .init(ip: "127.0.0.1", port: 7482), pin: Data(repeating: 1, count: 32),
                                    client: UUID(), secret: Data(repeating: 2, count: 32))
        await mode.connect(code: try enrollment.code())
        let foreground = Task { await mode.watchScene(active: true) }
        while await client.continuation == nil { await Task.yield() }
        foreground.cancel()
        await client.finish(board([row("Late")]))
        await foreground.value
        #expect(mode.board == nil)
    }

    @Test func journeyAndTierEdges() {
        let cases: [(String, BoardStatus)] = [
            ("submitted", .queued), ("queued", .queued), ("batched", .queued), ("unknown", .queued),
            ("held", .held), ("landing", .landing), ("landed", .landed), ("rejected", .rejected),
            ("conflict", .rejected), ("withdrawn", .parked), ("needs-intervention", .parked)
        ]
        for (journey, status) in cases {
            let item = row("A", journey: journey)
            #expect(item.status == status)
            if ["submitted", "unknown", "conflict", "withdrawn", "needs-intervention"].contains(journey) {
                #expect(item.journeyLine != nil)
            } else {
                #expect(item.journeyLine == nil)
            }
        }
        #expect(Palette.tier(Int.min) == nil)
    }

    @Test func emptyAndFailedReadsAreDistinct() {
        #expect(RemoteBoardPresentation(board([]), selected: nil).emptyMessage == RemoteText.empty.text())
        let failed = board([], read: false, failed: true)
        #expect(RemoteBoardPresentation(failed, selected: nil).emptyMessage == RemoteText.sourceFailed.text())
        #expect(RemoteBoardPresentation(board([], read: false), selected: nil).emptyMessage
                == BoardStrings.string("board.empty.notRead"))
    }

    @Test(arguments: ["en", "de", "es", "fr", "ja"])
    func touchStrings(_ language: String) throws {
        let url = try #require(BoardStrings.resources.url(forResource: language, withExtension: "lproj"))
        let bundle = try #require(Bundle(url: url))
        for key in [RemoteText.details, .dependents, .changeHost, .update, .close, .code, .connect] {
            #expect(!key.text(bundle).isEmpty && key.text(bundle) != "remote." + key.rawValue)
        }
    }

    @Test(arguments: [390, 834])
    func drawsTheTouchLayout(_ width: Int) {
        let view = PadQueue(board: board([row("A"), row("B", waits: ["A"])]), updated: now, stale: false,
                            selected: .constant("B"), changeHost: {}, refresh: {})
        let image = ImageRenderer(content: view.frame(width: CGFloat(width), height: 820)).cgImage
        #expect(image?.width == width)
    }

    // MARK: - S-101: recent outcomes

    private func outcome(_ id: String, _ status: RemoteBoardState.Outcome.Status, _ seconds: Double)
        -> RemoteBoardState.Outcome {
        .init(id: id, status: status, at: now + seconds)
    }

    private func board(outcomes: [RemoteBoardState.Outcome], rows: [RemoteBoardState.Row] = []) -> RemoteBoardState {
        .init(host: host, rows: rows, outcomes: outcomes, now: now, configured: true, readAt: now, failedAt: nil)
    }

    @Test func outcomesReadNewestFirstAndEachStageKeepsItsOwnCardStatus() throws {
        let older = outcome("S-1", .reported, 10), newer = outcome("S-2", .confirmed, 20)
        let model = RemoteBoardPresentation(board(outcomes: [older, newer]), selected: nil)
        #expect(model.recent.map(\.id) == ["S-2", "S-1"])
        let tie = RemoteBoardPresentation(board(outcomes: [outcome("S-4", .queued, 5), outcome("S-3", .gating, 5)]),
                                          selected: nil)
        #expect(tie.recent.map(\.id) == ["S-3", "S-4"])
        let stages: [(RemoteBoardState.Outcome.Status, BoardStatus)] = [
            (.reported, .landingUnconfirmed), (.queued, .queued), (.held, .held), (.gating, .gating),
            (.landing, .landing), (.rejected, .rejected), (.confirmed, .landed)
        ]
        for (status, card) in stages { #expect(outcome("S-1", status, 0).boardStatus == card) }
        let shown = [RemoteBoardState.Outcome.Status.reported, .queued, .gating, .confirmed]
            .map { outcome("S-1", $0, 0).boardStatus }
        #expect(Set(shown.map(\.word)).count == 4 && Set(shown.map(\.symbol)).count == 4)
        // A report never reads as landed until the Studio sends the confirmed stage.
        #expect(older.boardStatus != .landed && newer.boardStatus == .landed)
    }

    @Test func emptyAndOverflowingRepliesStayWithinTheRecentLimit() throws {
        #expect(RemoteBoardPresentation(board([]), selected: nil).recent.isEmpty)
        let many = (1...(RemoteBoardState.recentLimit + 3)).map { outcome("S-\($0)", .confirmed, Double($0)) }
        #expect(board(outcomes: many).outcomes.count == RemoteBoardState.recentLimit)
        // A reply that arrives over the limit is still cut to the newest on the client.
        var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(board([]))) as? [String: Any])
        fields["outcomes"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(many))
        let wire = try JSONDecoder().decode(RemoteBoardState.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(wire.outcomes.count == many.count)
        let recent = RemoteBoardPresentation(wire, selected: nil).recent
        #expect(recent.count == RemoteBoardState.recentLimit && recent.first?.id == "S-\(many.count)")
    }

    @Test(arguments: ["en", "de", "es", "fr", "ja"])
    func outcomeStrings(_ language: String) throws {
        let url = try #require(BoardStrings.resources.url(forResource: language, withExtension: "lproj"))
        let bundle = try #require(Bundle(url: url))
        let title = BoardStrings.string("board.recent.title", bundle: bundle)
        #expect(!title.isEmpty && title != "board.recent.title")
        for status in [RemoteBoardState.Outcome.Status.reported, .queued, .gating, .confirmed] {
            let item = outcome("S-7", status, 0)
            let text = item.accessibilityText(bundle: bundle, locale: Locale(identifier: language))
            #expect(text.contains("S-7") && text.contains(item.boardStatus.word(bundle: bundle)))
            #expect(text.contains(item.dateText(locale: Locale(identifier: language))))
            #expect(!text.contains("%") && !text.contains("board."))
        }
    }

    @Test func bothLayoutsDrawRecentOutcomes() {
        let outcomes = [outcome("S-1", .reported, 10), outcome("S-2", .confirmed, 20)]
        let recent = PadQueue(board: board(outcomes: outcomes, rows: [row("A")]), updated: now, stale: false,
                              selected: .constant(nil), changeHost: {}, refresh: {})
        for width in [390, 834] {
            let image = ImageRenderer(content: recent.frame(width: CGFloat(width), height: 900)).cgImage
            #expect(image?.width == width)
        }
        // ImageRenderer leaves a scroll view's content undrawn, so the list is measured on its own.
        #expect(ImageRenderer(content: RecentOutcomes([])).cgImage == nil)
        let one = ImageRenderer(content: RecentOutcomes([outcomes[0]]).frame(width: 260)).cgImage
        let two = ImageRenderer(content: RecentOutcomes(outcomes).frame(width: 260)).cgImage
        #expect((one?.height ?? 0) > 0 && (two?.height ?? 0) > (one?.height ?? 0))
    }
}
