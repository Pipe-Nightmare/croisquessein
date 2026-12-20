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

    // MARK: - S-126: Dispatch from either Board

    private static let targetA = String(repeating: "a", count: RemoteDispatchTarget.length)
    private static let targetB = String(repeating: "b", count: RemoteDispatchTarget.length)

    private func eligible(_ id: String = "S-201", target: String? = targetA, waits: [String] = []) -> RemoteBoardState.Row {
        .init(id: id, title: "Title " + id, lane: "UI", rank: 2, tier: 2, placement: nil, dependencies: waits,
              decisions: [], confirmed: nil, journey: nil, target: target)
    }

    private func sessions(_ executions: [String] = [], dispatches: [RemoteSessionsState.DispatchReceipt] = [])
        -> RemoteSessionsState {
        .init(host: host, rows: executions.map {
            .init(execution: $0, item: "S-201", provider: .codex, status: .running, elapsed: 5, tokens: nil,
                  diffstat: nil, lease: .none)
        }, now: now, dispatches: dispatches)
    }

    private nonisolated static func started(_ request: RemoteActionRequest, host: StudioIdentity,
                                            execution: String? = "x201") -> RemoteActionReceipt {
        RemoteActionReceipt(host: host, request: request.id, result: .applied,
                            dispatch: .init(account: .codex, execution: execution))
    }

    private func answer(_ result: RemoteActionReceipt.Result, _ reason: RemoteDispatchOutcome.Reason?)
        -> @Sendable (RemoteActionRequest) -> RemoteActionReceipt {
        { [host] in RemoteActionReceipt(host: host, request: $0.id, result: result, dispatch: reason.map { .init(reason: $0) }) }
    }

    /// Reads the Board and Sessions it is given in turn (the last one repeats) and answers each
    /// Dispatch with the next answer. `hold` keeps the first answer back until `release()`.
    private actor Dispatching: StudioConnecting, StudioBoardReading, StudioSessionsReading, StudioActing {
        var boards: [Result<RemoteBoardState, RemoteFailure>]
        var reads: [Result<RemoteSessionsState, RemoteFailure>]
        var answers: [Result<@Sendable (RemoteActionRequest) -> RemoteActionReceipt, RemoteFailure>]
        private(set) var sent: [RemoteActionRequest] = []
        private(set) var boardReads = 0
        var held: CheckedContinuation<Void, Never>?
        var hold: Bool
        init(boards: [Result<RemoteBoardState, RemoteFailure>], reads: [Result<RemoteSessionsState, RemoteFailure>],
             answers: [Result<@Sendable (RemoteActionRequest) -> RemoteActionReceipt, RemoteFailure>], hold: Bool = false) {
            self.boards = boards
            self.reads = reads
            self.answers = answers
            self.hold = hold
        }
        func connect(_ enrollment: Enrollment) -> StudioIdentity { StudioIdentity(version: 1, name: "Fixture Studio") }
        func board(_ enrollment: Enrollment) throws -> RemoteBoardState {
            boardReads += 1
            return try (boards.count > 1 ? boards.removeFirst() : boards[0]).get()
        }
        func sessions(_ enrollment: Enrollment) throws -> RemoteSessionsState {
            try (reads.count > 1 ? reads.removeFirst() : reads[0]).get()
        }
        func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) async throws -> RemoteActionReceipt {
            sent.append(request)
            if hold {
                hold = false
                await withCheckedContinuation { held = $0 }
            }
            return try answers.removeFirst().get()(request)
        }
        func then(board: RemoteBoardState? = nil, sessions: RemoteSessionsState? = nil) {
            if let board { boards = [.success(board)] }
            if let sessions { reads = [.success(sessions)] }
        }
        /// The next Board reads fail as a lost link would.
        func failBoard() { boards = [.failure(.unavailable)] }
        func release() { held?.resume() }
    }

    private func connected(_ client: Dispatching) async throws -> RemoteMode {
        let mode = RemoteMode(storage: MemoryStorage(), client: client, reader: client, now: { self.now },
                              pause: { throw CancellationError() })
        let enrollment = Enrollment(address: .init(ip: "127.0.0.1", port: 7482), pin: Data(repeating: 1, count: 32),
                                    client: UUID(), secret: Data(repeating: 2, count: 32))
        await mode.connect(code: try enrollment.code())
        await mode.refresh()
        return mode
    }

    @Test func aFreshEligibleCardSendsOneTargetAndRepeatedTapsWhilePendingSendNothing() async throws {
        let card = eligible(), other = eligible("S-203", target: Self.targetB)
        let client = Dispatching(boards: [.success(board([card, other]))], reads: [.success(sessions())],
                                 answers: [.success { [host] in Self.started($0, host: host) }], hold: true)
        let mode = try await connected(client)
        #expect(mode.canDispatch && mode.dispatchControl(for: card).canTap)
        #expect(mode.dispatchEntries.map(\.id) == ["S-201", "S-203"])
        let first = Task { await mode.dispatch(card) }
        while await client.sent.isEmpty { await Task.yield() }
        // Pending: the control is busy, and further taps (or the control's own action) send nothing.
        #expect(mode.boardDispatches["S-201"]?.outcome == .pending)
        #expect(!mode.dispatchControl(for: card).canTap && mode.dispatchControl(for: card).note == .dispatchPending)
        await mode.dispatch(card)
        mode.dispatchControl(for: card).act()
        for _ in 0..<20 { await Task.yield() }
        #expect(await client.sent.count == 1)
        // Only that card's target was sent, under one request; the other card is untouched.
        #expect(await client.sent.map(\.action) == [.dispatch(target: Self.targetA)])
        #expect(mode.dispatchControl(for: other).canTap && mode.dispatchControl(for: other).outcome == nil)
        await client.then(sessions: sessions(["x201"]))
        await client.release()
        await first.value
        // Started: the returned account is named and the matching session is linked.
        let control = mode.dispatchControl(for: card)
        #expect(control.outcome == .started(account: .codex, execution: "x201") && control.sessionListed)
        #expect(control.noteText()?.contains("Codex") == true && !control.canTap)
        // A start is not dispatched again from the same row.
        await mode.dispatch(card)
        #expect(await client.sent.count == 1)
    }

    @Test func aStartWhoseSessionIsNotListedSaysSoAndLinksNothing() async throws {
        let card = eligible()
        let client = Dispatching(boards: [.success(board([card]))], reads: [.success(sessions())],
                                 answers: [.success { [host] in Self.started($0, host: host, execution: nil) }])
        let mode = try await connected(client)
        await mode.dispatch(card)
        let control = mode.dispatchControl(for: card)
        #expect(control.outcome == .started(account: .codex, execution: nil) && !control.sessionListed)
        #expect(control.note == .dispatchStartedUnlisted)
    }

    @Test func aReplyThatTheStartIsStillUnderWayStaysUnknownAndIsNotSentAgain() async throws {
        let card = eligible()
        let client = Dispatching(boards: [.success(board([card]))], reads: [.success(sessions())],
                                 answers: [.success(answer(.pending, nil))])
        let mode = try await connected(client)
        await mode.dispatch(card)
        #expect(mode.status == .connected && mode.boardDispatches["S-201"]?.outcome == .unknown)
        #expect(!mode.dispatchControl(for: card).canTap)
        await mode.dispatch(card)
        await mode.refresh()
        #expect(await client.sent.count == 1)
    }

    @Test func waitsAndRefusalsShowTheirReasonAndAWaitMayBeSentAgain() async throws {
        let card = eligible()
        let client = Dispatching(boards: [.success(board([card]))], reads: [.success(sessions())], answers: [
            .success(answer(.refused, .noAccount)), .success(answer(.refused, .remoteCISaturated)),
            .success(answer(.refused, .alreadyStarted)), .success(answer(.unavailable, nil)),
        ])
        let mode = try await connected(client)
        let expected: [(BoardDispatch.Outcome, RemoteText)] = [
            (.waiting(.noAccount), .reasonNoAccount), (.waiting(.remoteCISaturated), .reasonRemoteCISaturated),
            (.refused(.alreadyStarted), .reasonAlreadyStarted), (.refused(nil), .dispatchRefused),
        ]
        for (outcome, text) in expected {
            await mode.dispatch(card)
            let control = mode.dispatchControl(for: card)
            #expect(control.outcome == outcome && control.note == text && control.canTap)
            #expect(!control.sessionListed)
        }
        // Each was a new request, never a replay of the last.
        #expect(Set(await client.sent.map(\.id)).count == 4)
    }

    @Test func everyReceiptReadsAsOneOutcome() {
        #expect(BoardDispatch.Outcome(.pending, nil) == nil)
        #expect(BoardDispatch.Outcome(.applied, nil) == .started(account: nil, execution: nil))
        for result in RemoteActionReceipt.Result.allCases where result.isRefusal {
            #expect(BoardDispatch.Outcome(result, nil) == .refused(nil))
        }
        for reason in RemoteDispatchOutcome.Reason.allCases {
            let outcome = BoardDispatch.Outcome(.refused, .init(reason: reason))
            #expect(outcome == (reason.isWait ? .waiting(reason) : .refused(reason)))
            #expect(outcome?.isSettled == true && outcome?.allowsAnother == true)
        }
        for open in [BoardDispatch.Outcome.pending, .unknown] { #expect(!open.isSettled && !open.allowsAnother) }
        #expect(Set(RemoteDispatchOutcome.Reason.allCases.map { RemoteText($0) }).count
                == RemoteDispatchOutcome.Reason.allCases.count)
        // B-22: a canary wait keeps when the Studio runs the canary, and only a canary wait does.
        let at = Date(timeIntervalSince1970: 1_797_179_100)
        #expect(BoardDispatch.Outcome(.refused, .init(reason: .canaryDue, canaryAt: at)) == .waiting(.canaryDue, at: at))
        #expect(BoardDispatch.Outcome(.refused, .init(reason: .noAccount, canaryAt: at)) == .waiting(.noAccount))
    }

    @Test func missingStaleOrFailedSourceReadsDisableDispatch() async throws {
        let card = eligible()
        for unread in [board([card], read: false), board([card], failed: true)] {
            let client = Dispatching(boards: [.success(unread)], reads: [.success(sessions())], answers: [])
            let mode = try await connected(client)
            #expect(mode.status == .connected && !mode.canDispatch)
            #expect(!mode.dispatchControl(for: card).canTap && mode.dispatchControl(for: card).note == .dispatchOffline)
            await mode.dispatch(card)
            #expect(await client.sent.isEmpty)
        }
        // Link loss keeps the Board but not its Dispatch.
        let client = Dispatching(boards: [.success(board([card])), .failure(.unavailable)],
                                 reads: [.success(sessions())], answers: [])
        let mode = try await connected(client)
        #expect(mode.canDispatch)
        await mode.refresh()
        #expect(mode.status == .stale && mode.board != nil && !mode.canDispatch)
        await mode.dispatch(card)
        // A card without a target, waiting on others, or not from this read offers nothing.
        let fresh = try await connected(Dispatching(boards: [.success(board([card]))], reads: [.success(sessions())],
                                                    answers: []))
        for row in [eligible(target: nil), eligible(waits: ["S-200"])] {
            #expect(!fresh.dispatchControl(for: row).dispatchable && fresh.dispatchControl(for: row).note == nil)
        }
        await fresh.dispatch(eligible(target: nil))
        await fresh.dispatch(eligible(target: Self.targetB))
        #expect(fresh.boardDispatches.isEmpty && fresh.dispatchEntries.map(\.id) == ["S-201"])
        // A reader that cannot act never offers Dispatch.
        let reading = Client([.success(board([card]))])
        let readOnly = RemoteMode(storage: MemoryStorage(), client: reading, reader: reading, now: { self.now },
                                  pause: { throw CancellationError() })
        await readOnly.connect(code: try Enrollment(address: .init(ip: "127.0.0.1", port: 7482),
                                                    pin: Data(repeating: 1, count: 32), client: UUID(),
                                                    secret: Data(repeating: 2, count: 32)).code())
        await readOnly.refresh()
        #expect(readOnly.board != nil && !readOnly.canDispatch)
        #expect(await client.sent.isEmpty)
    }

    @Test(arguments: [RemoteFailure.refused, .untrusted])
    func trustLossOrAHostSwitchClearsDispatchState(_ failure: RemoteFailure) async throws {
        let card = eligible()
        let client = Dispatching(boards: [.success(board([card]))], reads: [.success(sessions())],
                                 answers: [.success(answer(.refused, .noAccount)), .failure(failure)])
        let mode = try await connected(client)
        await mode.dispatch(card)
        #expect(mode.boardDispatches.count == 1)
        // Switching host starts over with nothing of the last host's.
        await mode.connect(code: try Enrollment(address: .init(ip: "127.0.0.2", port: 7482),
                                                pin: Data(repeating: 3, count: 32), client: UUID(),
                                                secret: Data(repeating: 4, count: 32)).code())
        #expect(mode.boardDispatches.isEmpty && mode.dispatchEntries.isEmpty)
        await mode.refresh()
        // A refused credential on the action clears the view and its Dispatches.
        await mode.dispatch(card)
        #expect(mode.board == nil && mode.boardDispatches.isEmpty && !mode.canDispatch)
        #expect(mode.status == (failure == .refused ? .refused : .untrusted))
        #expect(await client.sent.count == 2)
    }

    @Test func aDroppedReplyStaysUnknownUntilAMatchingReceiptArrivesAndIsNeverResent() async throws {
        let card = eligible()
        let client = Dispatching(boards: [.success(board([card])), .failure(.unavailable)],
                                 reads: [.success(sessions())], answers: [.failure(.unavailable)])
        let mode = try await connected(client)
        await mode.dispatch(card)
        let request = try #require(mode.boardDispatches["S-201"]?.request)
        #expect(mode.boardDispatches["S-201"]?.outcome == .unknown && mode.status == .stale && !mode.canDispatch)
        #expect(mode.dispatchControl(for: card).note == .dispatchUnknown)
        // Back, the card has gone and a session for the item runs: neither confirms anything, nor
        // does another request's record or this one's while still under way.
        let others: [RemoteSessionsState.DispatchReceipt] = [
            .init(request: UUID(), result: .applied, dispatch: .init(account: .codex, execution: "x201")),
            .init(request: request, result: nil),
        ]
        await client.then(board: board([]), sessions: sessions(["x201"], dispatches: others))
        for _ in 0..<2 {
            await mode.refresh()
            #expect(mode.status == .connected && mode.boardDispatches["S-201"]?.outcome == .unknown)
        }
        // The card has gone, so the notice says what is known: nothing yet.
        #expect(mode.dispatchEntries.map(\.id) == ["S-201"] && mode.dispatchNotices.count == 1)
        #expect(mode.dispatchEntries.first?.control.dispatchable == false)
        // Reopening the scene reads again and sends nothing.
        await mode.watchScene(active: true)
        await mode.watchScene(active: false)
        #expect(await client.sent.count == 1)
        // The host's record of this request settles it.
        await client.then(sessions: sessions(["x201"], dispatches: [
            .init(request: request, result: .applied, dispatch: .init(account: .codex, execution: "x201")),
        ]))
        await mode.refresh()
        #expect(mode.boardDispatches["S-201"]?.outcome == .started(account: .codex, execution: "x201"))
        #expect(mode.dispatchNotices.first?.control.sessionListed == true)
        #expect(await client.sent.count == 1)
    }

    @Test func aLaterAttemptOnTheSameItemNeverInheritsTheEarlierResult() async throws {
        let card = eligible()
        let client = Dispatching(boards: [.success(board([card]))], reads: [.success(sessions())],
                                 answers: [.success { [host] in Self.started($0, host: host) }, .success(answer(.refused, .ineligible))])
        let mode = try await connected(client)
        await mode.dispatch(card)
        #expect(mode.dispatchControl(for: card).outcome != nil)
        // The item's revision moved on: its new attempt shows no outcome and may be sent.
        let next = eligible(target: Self.targetB)
        await client.then(board: board([next]))
        await mode.refresh()
        #expect(mode.dispatchControl(for: next).outcome == nil && mode.dispatchControl(for: next).canTap)
        await mode.dispatch(next)
        #expect(await client.sent.map(\.action) == [.dispatch(target: Self.targetA), .dispatch(target: Self.targetB)])
        #expect(mode.dispatchControl(for: next).outcome == .refused(.ineligible))
    }

    @Test func aSessionsReplyFromAStudioWithoutDispatchRecordsReadsAsNone() throws {
        var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(sessions())) as? [String: Any])
        fields.removeValue(forKey: "dispatches")
        let wire = try JSONDecoder().decode(RemoteSessionsState.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(wire.dispatches.isEmpty && wire.host == host)
    }

    @Test(arguments: ["en", "de", "es", "fr", "ja"])
    func dispatchStringsAndLabelsResolveInEachLocale(_ language: String) throws {
        let url = try #require(BoardStrings.resources.url(forResource: language, withExtension: "lproj"))
        let bundle = try #require(Bundle(url: url))
        let locale = Locale(identifier: language)
        let outcomes: [BoardDispatch.Outcome] = [.pending, .unknown, .started(account: .codex, execution: "x"),
                                                 .started(account: .claudeCode, execution: nil), .refused(nil)]
            + RemoteDispatchOutcome.Reason.allCases.map { $0.isWait ? .waiting($0) : .refused($0) }
        let notes = try outcomes.map { outcome in
            try #require(DispatchControl(enabled: true, outcome: outcome) {}.noteText(bundle: bundle, locale: locale))
        } + [try #require(DispatchControl(enabled: false, outcome: nil) {}.noteText(bundle: bundle, locale: locale))]
        #expect(Set(notes).count == notes.count, "\(language): \(notes)")
        for note in notes { #expect(!note.isEmpty && !note.contains("%") && !note.contains("remote."), "\(note)") }
        #expect(notes[2].contains("Codex") && notes[3].contains("Claude Code"))
        // B-22: the canary wait names the time the Studio runs it, in the reader's own format.
        let at = Date(timeIntervalSince1970: 1_797_179_100)
        let canary = try #require(DispatchControl(enabled: true, outcome: .waiting(.canaryDue, at: at)) {}
            .noteText(bundle: bundle, locale: locale))
        let time = at.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        #expect(canary.contains(time) && !canary.contains("%") && !notes.contains(canary), "\(language): \(canary)")
        let label = RemoteText.dispatchLabel(item: "S-201", bundle: bundle, locale: locale)
        #expect(label.contains("S-201") && !label.contains("%"))
        for key in [RemoteText.dispatch, .dispatchTitle, .dispatchNone, .showSession] {
            #expect(!key.text(bundle).isEmpty && key.text(bundle) != "remote." + key.rawValue)
        }
    }

    @Test func eachDispatchStateDrawsDifferentlyInBothShells() throws {
        let card = eligible()
        let states: [DispatchControl] = [
            .init(enabled: true, outcome: nil) {}, .init(enabled: false, outcome: nil) {},
            .init(enabled: true, outcome: .pending) {}, .init(enabled: true, outcome: .unknown) {},
            .init(enabled: true, outcome: .started(account: .codex, execution: "x201"), sessionListed: true) {},
            .init(enabled: true, outcome: .refused(.alreadyStarted)) {}, .init(enabled: true, outcome: .waiting(.noAccount)) {},
            .init(enabled: true, outcome: .waiting(.canaryDue, at: Date(timeIntervalSince1970: 1_797_179_100))) {},
        ]
        func pixels<V: View>(_ view: V) throws -> Data {
            let image = try #require(ImageRenderer(content: view).cgImage)
            return try #require(image.dataProvider?.data as Data?)
        }
        // The Mac panel's column and the iPad's selected card.
        let column = try states.map { try pixels(DispatchList(entries: [.init(id: "S-201", title: "T", control: $0)]) {}
            .frame(width: 250, height: 260)) }
        let pad = try states.map { try pixels(PadSelection(row: card, dependents: [], dispatch: $0) {}
            .frame(width: 834, height: 300)) }
        #expect(Set(column).count == states.count && Set(pad).count == states.count)
        #expect(try pixels(DispatchList(entries: []) {}.frame(width: 250, height: 260)) != column[0])
        // A selected card without Dispatch draws as it did before, and the queue carries notices.
        #expect(try pixels(PadSelection(row: card, dependents: [], dispatch: nil) {}.frame(width: 834, height: 300))
                != pad[0])
        for width in [390, 834] {
            let queue = PadQueue(board: board([card]), updated: now, stale: false, selected: .constant("S-201"),
                                 dispatch: { _ in states[2] },
                                 notices: [.init(id: "S-209", title: "Gone", control: states[3])],
                                 changeHost: {}, refresh: {})
            #expect(ImageRenderer(content: queue.frame(width: CGFloat(width), height: 820)).cgImage?.width == width)
        }
    }

    // MARK: - S-127: follow the same execution through landing

    private func followed(_ executions: [(String, RemoteBoardState.Execution.State)], rows: [RemoteBoardState.Row]? = nil)
        -> RemoteBoardState {
        .init(host: host, rows: rows ?? [eligible()], executions: executions.map {
            .init(execution: $0.0, item: "S-201", account: .codex, state: $0.1, at: now)
        }, now: now, configured: true, readAt: now, failedAt: nil)
    }

    @Test func bothReadersFollowTheSameExecutionFromRunningThroughReportedToConfirmed() async throws {
        let card = eligible()
        let mac = Dispatching(boards: [.success(board([card]))], reads: [.success(sessions())],
                              answers: [.success { [host] in Self.started($0, host: host) }])
        let pad = Dispatching(boards: [.success(board([card]))], reads: [.success(sessions())], answers: [])
        let asker = try await connected(mac), other = try await connected(pad)
        await mac.then(board: followed([("x201", .running)]), sessions: sessions(["x201"]))
        await asker.dispatch(card)
        // Running: the asker links its listed session and follows nothing more yet; the other
        // client follows the same execution from the Studio's list.
        await pad.then(board: followed([("x201", .running)]), sessions: sessions(["x201"]))
        await other.refresh()
        #expect(asker.dispatchControl(for: card).sessionListed && asker.dispatchControl(for: card).follow == nil)
        #expect(asker.followNotices.isEmpty && other.followNotices.map(\.execution) == ["x201"])
        // The session leaves the Sessions read; each Studio state reaches both readers alike.
        for state in [RemoteBoardState.Execution.State.reported, .landing, .confirmed] {
            for client in [mac, pad] { await client.then(board: followed([("x201", state)]), sessions: sessions()) }
            await asker.refresh()
            await other.refresh()
            let control = asker.dispatchControl(for: card)
            #expect(!control.sessionListed && control.follow == state && asker.followNotices.isEmpty)
            #expect(other.followNotices.map(\.state) == [state] && other.dispatchEntries.allSatisfy { $0.control.follow == nil })
        }
        // Nothing was sent again by following it.
        let asked = await mac.sent.count, otherAsked = await pad.sent.count
        #expect(asked == 1 && otherAsked == 0)
    }

    @Test func aClientThatLostItsLinkFollowsTheSameExecutionAfterReconnectingAndNoOtherAttemptLendsItAResult()
        async throws {
        let card = eligible()
        let client = Dispatching(boards: [.success(board([card]))], reads: [.success(sessions())],
                                 answers: [.success { [host] in Self.started($0, host: host) }])
        let mode = try await connected(client)
        await client.then(board: followed([("x201", .running)]), sessions: sessions(["x201"]))
        await mode.dispatch(card)
        // The link drops while the worker finishes: the view and the started outcome stay.
        await client.then(board: nil)
        await client.failBoard()
        await mode.refresh()
        #expect(mode.status == .stale && mode.dispatchControl(for: card).outcome
            == .started(account: .codex, execution: "x201"))
        // Back before the Studio confirmed it: still landing, though a later attempt of the item
        // and another repository's same-label item are confirmed in the same list.
        await client.then(board: followed([("y201", .confirmed), ("x201", .landing), ("z201", .confirmed)]),
                          sessions: sessions())
        await mode.refresh()
        #expect(mode.status == .connected && mode.dispatchControl(for: card).follow == .landing)
        #expect(mode.followNotices.map(\.execution) == ["y201", "z201"])
        // The fixture merge advances: now it, and only it, is confirmed.
        await client.then(board: followed([("y201", .confirmed), ("x201", .confirmed)]))
        await mode.refresh()
        #expect(mode.dispatchControl(for: card).follow == .confirmed)
        // Evicted from the bounded list, or gone after a host restart: unknown, never confirmed.
        await client.then(board: followed([]))
        await mode.refresh()
        #expect(mode.dispatchControl(for: card).follow == .unknown)
        #expect(await client.sent.count == 1)
    }

    @Test func aDroppedReplyIsResolvedFromItsReceiptAndThenFollowsThatExecution() async throws {
        let card = eligible()
        let client = Dispatching(boards: [.success(board([card])), .failure(.unavailable)],
                                 reads: [.success(sessions())], answers: [.failure(.unavailable)])
        let mode = try await connected(client)
        await mode.dispatch(card)
        let request = try #require(mode.boardDispatches["S-201"]?.request)
        #expect(mode.boardDispatches["S-201"]?.outcome == .unknown && mode.dispatchControl(for: card).follow == nil)
        // The Studio's record of this very request names the execution; the Board follows it.
        await client.then(board: followed([("x201", .gating)], rows: []), sessions: sessions(dispatches: [
            .init(request: request, result: .applied, dispatch: .init(account: .codex, execution: "x201"))]))
        await mode.refresh()
        let entry = try #require(mode.dispatchEntries.first { $0.id == "S-201" })
        #expect(entry.control.outcome == .started(account: .codex, execution: "x201"))
        #expect(entry.control.follow == .gating && mode.followNotices.isEmpty)
        #expect(await client.sent.count == 1)
    }

    @Test func onlyTheStudiosConfirmationReadsAsLanded() throws {
        for state in RemoteBoardState.Execution.State.allCases {
            #expect((state.boardStatus == .landed) == (state == .confirmed), "\(state)")
        }
        let words = RemoteBoardState.Execution.State.allCases.map { $0.word() }
        #expect(Set(words).count == words.count, "\(words)")
        let symbols = Set(RemoteBoardState.Execution.State.allCases.map(\.symbol))
        #expect(symbols.count >= 10)
        // A reply from a Studio before S-127 follows nothing; one from after round-trips.
        let old = #"{"host":{"version":1,"name":"S"},"rows":[],"outcomes":[],"configured":true}"#
        #expect(try JSONDecoder().decode(RemoteBoardState.self, from: Data(old.utf8)).executions.isEmpty)
        let wire = followed([("x201", .confirmed)])
        #expect(try JSONDecoder().decode(RemoteBoardState.self, from: JSONEncoder().encode(wire)) == wire)
        // The list is bounded on the wire.
        let many = followed((0..<12).map { ("x\($0)", .queued) })
        #expect(many.executions.count == RemoteBoardState.followLimit)
    }

    @Test(arguments: ["en", "de", "es", "fr", "ja"])
    func followStatesAndLabelsResolveInEachLocale(_ language: String) throws {
        let url = try #require(BoardStrings.resources.url(forResource: language, withExtension: "lproj"))
        let bundle = try #require(Bundle(url: url))
        let locale = Locale(identifier: language)
        let words = RemoteBoardState.Execution.State.allCases.map { $0.word(bundle: bundle) }
        #expect(Set(words).count == words.count, "\(language): \(words)")
        for word in words { #expect(!word.isEmpty && !word.contains("remote.") && !word.contains("board.")) }
        for state in RemoteBoardState.Execution.State.allCases {
            let text = RemoteBoardState.Execution(execution: "x", item: "S-201", account: .claudeCode, state: state,
                                                  at: now).accessibilityText(bundle: bundle, locale: locale)
            #expect(text.contains("S-201") && text.contains("Claude Code") && text.contains(state.word(bundle: bundle)))
            #expect(!text.contains("%"))
        }
        #expect(!RemoteText.followTitle.text(bundle).isEmpty
            && RemoteText.followTitle.text(bundle) != "remote." + RemoteText.followTitle.rawValue)
    }

    @Test func eachFollowStateDrawsDifferentlyInBothShells() throws {
        func pixels<V: View>(_ view: V) throws -> Data {
            let image = try #require(ImageRenderer(content: view).cgImage)
            return try #require(image.dataProvider?.data as Data?)
        }
        let states = RemoteBoardState.Execution.State.allCases
        let started = BoardDispatch.Outcome.started(account: .codex, execution: "x201")
        let column = try states.map { state in
            try pixels(DispatchList(entries: [.init(id: "S-201", title: "T", control: .init(
                enabled: true, outcome: started, follow: state) {})]) {}.frame(width: 250, height: 300))
        }
        let list = try states.map { state in
            try pixels(FollowedList(executions: [.init(execution: "x201", item: "S-201", account: .codex,
                                                       state: state, at: now)]).frame(width: 300, height: 120))
        }
        #expect(Set(column).count == states.count && Set(list).count == states.count)
        #expect(try pixels(FollowedList(executions: []).frame(width: 300, height: 120)) != list[0])
        for width in [390, 834] {
            let queue = PadQueue(board: board([eligible()]), updated: now, stale: false, selected: .constant(nil),
                                 followed: followed([("x201", .landing)]).executions, changeHost: {}, refresh: {})
            #expect(ImageRenderer(content: queue.frame(width: CGFloat(width), height: 820)).cgImage?.width == width)
        }
    }
}
