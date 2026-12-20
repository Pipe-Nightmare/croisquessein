import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-158.json")

/// The fixture, with each `(old, new)` text replaced first: a moved revision, or other keys.
private func workspace(_ edits: [(String, String)] = []) throws -> CroisquesseinSnapshot {
    var text = try String(contentsOf: workspaceState, encoding: .utf8)
    for (old, new) in edits {
        #expect(text.contains(old), "\(old)")
        text = text.replacingOccurrences(of: old, with: new)
    }
    return try CroisquesseinSnapshot.decode(from: Data(text.utf8))
}

/// The remote package's own tables, where the review's strings live beside the Board's.
private func remoteLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func code(port: UInt16 = 7482) throws -> String {
    try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: port), pin: Data(repeating: 1, count: 32),
                   client: UUID(), secret: Data(repeating: 2, count: 32)).code()
}

/// S-82's revision as the fixture gives it, and as it reads once the item has moved on.
private let revision = "1582a0c2b7d4e816f0a1b2c3d4e5f60718293a4b"
private let movedOn = "1582ffffb7d4e816f0a1b2c3d4e5f60718293a4b"

/// The Studio behind one fake connection, serving the fixture through its own projections. Each
/// Dispatch takes the next answer (none left: still under way); `hold` keeps the first back until
/// `release()`. Its Sessions read carries the reader's dispatch records the test gives it.
private actor Studio: StudioConnecting, StudioBoardReading, StudioSessionsReading, StudioAccountsReading, StudioActing {
    var snapshot: CroisquesseinSnapshot
    var failure: RemoteFailure?
    var records: [RemoteSessionsState.DispatchReceipt] = []
    var answers: [Result<@Sendable (RemoteActionRequest) -> RemoteActionReceipt, RemoteFailure>] = []
    var hold = false
    private var held: CheckedContinuation<Void, Never>?
    private(set) var sent: [RemoteActionRequest] = []

    init(_ snapshot: CroisquesseinSnapshot) { self.snapshot = snapshot }

    func fail(_ failure: RemoteFailure?) { self.failure = failure }
    func serve(_ snapshot: CroisquesseinSnapshot) { self.snapshot = snapshot }
    func record(_ records: [RemoteSessionsState.DispatchReceipt]) { self.records = records }
    func answer(_ answers: [Result<@Sendable (RemoteActionRequest) -> RemoteActionReceipt, RemoteFailure>],
                hold: Bool = false) {
        self.answers = answers
        self.hold = hold
    }
    func release() { held?.resume() }

    func connect(_ enrollment: Enrollment) throws -> StudioIdentity {
        if let failure { throw failure }
        return Workspace158.host
    }
    func board(_ enrollment: Enrollment) throws -> RemoteBoardState {
        if let failure { throw failure }
        return Workspace158.reads(snapshot).board
    }
    func sessions(_ enrollment: Enrollment) throws -> RemoteSessionsState {
        if let failure { throw failure }
        let read = Workspace158.reads(snapshot).sessions
        return RemoteSessionsState(host: read.host, rows: read.rows, now: read.now, dispatches: records)
    }
    func accounts(_ enrollment: Enrollment) throws -> RemoteAccountsState {
        if let failure { throw failure }
        return Workspace158.reads(snapshot).accounts
    }
    func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) async throws -> RemoteActionReceipt {
        sent.append(request)
        if hold {
            hold = false
            await withCheckedContinuation { held = $0 }
        }
        guard !answers.isEmpty else {
            return RemoteActionReceipt(host: Workspace158.host, request: request.id, result: .pending)
        }
        return try answers.removeFirst().get()(request)
    }
}

private func started(_ execution: String = Workspace158.execution) -> @Sendable (RemoteActionRequest) -> RemoteActionReceipt {
    { RemoteActionReceipt(host: Workspace158.host, request: $0.id, result: .applied,
                          dispatch: .init(account: .codex, execution: execution)) }
}

private func refused(_ reason: RemoteDispatchOutcome.Reason) -> @Sendable (RemoteActionRequest) -> RemoteActionReceipt {
    { RemoteActionReceipt(host: Workspace158.host, request: $0.id, result: .refused, dispatch: .init(reason: reason)) }
}

@MainActor private func connected(_ studio: Studio) async throws -> RemoteMode {
    let mode = RemoteMode(storage: MemoryStorage(), client: studio, reader: studio, pause: { throw CancellationError() })
    await mode.connect(code: try code())
    await mode.refresh()
    return mode
}

@MainActor private extension RemoteMode {
    /// The selected item's review, as both shells build it from the latest read.
    var review: RemoteReview? {
        guard let board else { return nil }
        let model = RemoteBoardPresentation(board, selected: selectedItem)
        return model.selection.map {
            RemoteReview(row: $0, host: host ?? "", dependents: model.dependents, control: dispatchControl(for: $0))
        }
    }

    func row(_ id: String) -> RemoteBoardState.Row? { board?.rows.first { $0.id == id } }
}

/// Lets each tapped Dispatch's task reach the Studio, or not: for checking that nothing was sent.
private func settle() async {
    for _ in 0..<40 { await Task.yield() }
    try? await Task.sleep(for: .milliseconds(30))
}

/// Waits for what a task does, until the test's time limit cancels the wait (B-35).
@MainActor private func eventually(_ condition: @MainActor () async -> Bool) async {
    try? await pollUntil(every: .milliseconds(2)) { await condition() }
}

// Its waits poll until the condition holds, bounded by this limit rather than a count of polls
// that a loaded machine spends first (B-35). The limit only stops a condition that never comes.
@MainActor @Suite(.timeLimit(.minutes(5))) struct Workspace158Tests {
    // MARK: Browse and select

    @Test func searchKeepsTheBoardsOrderAndFindsItemsByLabelTitleOrLane() throws {
        let board = Workspace158.reads(try workspace()).board
        #expect(board.rows.map(\.id) == ["S-81", "S-82", "S-83", "S-84", "B-26"])
        func found(_ query: String) -> [String] { RemoteBoardPresentation(board, selected: nil, query: query).matches.map(\.id) }
        #expect(found("") == board.rows.map(\.id) && found("   ") == board.rows.map(\.id))
        // By item, in any case; by title; by lane; every word must be found, accents and width aside.
        #expect(found("b-26") == ["B-26"])
        #expect(found("client") == ["S-81", "S-82", "S-83", "S-84"], "the lane and S-81's title, in the Board's order")
        #expect(found("search") == ["B-26"])
        #expect(found("REVIEW item") == ["S-82"] && found("révïew") == ["S-82"] && found("ＳＥＡＲＣＨ") == ["B-26"])
        #expect(found("Z-99").isEmpty)
        let none = RemoteBoardPresentation(board, selected: nil, query: "Z-99")
        #expect(none.searching && none.columns.isEmpty && none.emptyMessage != nil)
        #expect(RemoteBoardPresentation(board, selected: nil).emptyMessage == nil)
        // A search hides rows; it never drops the open review or its dependents, nor recounts the Board.
        let hidden = RemoteBoardPresentation(board, selected: "S-81", query: "b-26")
        #expect(hidden.selection?.id == "S-81" && hidden.dependents == ["S-83"])
        #expect(hidden.counts.values.reduce(0, +) == board.rows.count)
    }

    @Test func twoProjectsWithOneNumberAreSelectedAndSentApartWithoutHostDetails() async throws {
        // Two repositories each hold a B-26; the work source keys them apart and the Studio shows neither path.
        let snapshot = try workspace([
            ("\"id\": \"B-26\"", "\"id\": \"beta/B-26\", \"displayID\": \"B-26\""),
            ("\"id\": \"S-84\"", "\"id\": \"alpha/B-26\", \"displayID\": \"B-26\""),
            ("\"skill\": \"do-slice\" }", "\"skill\": \"do-slice\", \"sourceRevision\": \"a026a0c2b7d4e816f0a1b2c3d4e5f60718293a4b\" }"),
        ])
        let studio = Studio(snapshot)
        await studio.answer([.success(started())])
        let mode = try await connected(studio)
        let board = try #require(mode.board)
        let twins = board.rows.filter { !["S-81", "S-82", "S-83"].contains($0.id) }
        #expect(twins.count == 2 && Set(twins.map(\.id)).count == 2 && Set(twins.compactMap(\.target)).count == 2)
        // B-33: each twin reads as its project number, the repeat told apart by a counter, never a
        // position or a repository, and a search for the number finds both.
        #expect(twins.map(\.id) == ["B-26", "B-26 (2)"])
        #expect(RemoteBoardPresentation(board, selected: nil, query: "b-26").matches.map(\.id) == twins.map(\.id))
        for row in board.rows {
            for field in [row.id, row.title, row.lane] + row.dependencies {
                #expect(!field.contains("/") && !field.contains("example"), "\(field)")
            }
        }
        // Selecting the second opens its own review, and its confirmation sends its own reference only.
        let second = try #require(twins.last)
        let target = try #require(second.target)
        mode.selectedItem = second.id
        let review = try #require(mode.review)
        #expect(review.row == second && review.subject.hasPrefix(second.id))
        for line in review.lines {
            #expect(!line.contains("/") && !line.contains(target), "\(line)")
        }
        review.control?.act()
        await eventually { await studio.sent.count == 1 }
        await settle()
        #expect(await studio.sent.map(\.action) == [.dispatch(target: target)])
    }

    // MARK: One review

    @Test func selectingAFreshItemOpensOneReviewWithStudioAccountChoice() async throws {
        let english = try remoteLocalisation("en")
        let studio = Studio(try workspace())
        let mode = try await connected(studio)
        #expect(mode.state == .fresh && mode.canDispatch && mode.review == nil)

        mode.selectedItem = "S-82"
        let review = try #require(mode.review)
        let shown = RemoteReview(row: review.row, host: review.host, control: review.control, bundle: english,
                                 locale: Locale(identifier: "en"))
        #expect(shown.title == "Review dispatch" && shown.subject == "S-82 · Review one item before it starts")
        #expect(shown.hostLine == "Starts on Studio")
        #expect(shown.account == "Studio chooses the account under its own rules")
        #expect(shown.scope.hasPrefix("This item only."))
        #expect(shown.lane == "Lane CLIENTS" && shown.readiness == "Ready to dispatch" && shown.readinessRole == .landed)
        #expect(review.dispatchable && review.control?.canTap == true)
        // Opening the review, and going Back, start nothing.
        mode.selectedItem = nil
        #expect(mode.review == nil)
        await settle()
        #expect(await studio.sent.isEmpty)

        // Neither shell offers a broader start: one item per review, and no list sends on its own.
        #expect(RemoteDestination.allCases.count == 4)
        mode.selectedItem = "S-83"
        let waiting = try #require(mode.review)
        #expect(!waiting.dispatchable && waiting.control?.canTap == false)
        #expect(RemoteReview(row: waiting.row, host: "Studio", control: waiting.control, bundle: english,
                             locale: Locale(identifier: "en")).waits == "Waits on S-81")
        mode.selectedItem = "S-84"
        let unoffered = try #require(mode.review)
        #expect(unoffered.row.target == nil && !unoffered.dispatchable)
        #expect(RemoteReview(row: unoffered.row, host: "Studio", control: unoffered.control, bundle: english)
            .readiness == "The Studio doesn't offer this item to clients.")
        waiting.control?.act()
        unoffered.control?.act()
        await settle()
        #expect(await studio.sent.isEmpty)
    }

    @Test func oneConfirmationSendsOneEligibleReferenceAndRepeatsSendNothing() async throws {
        let studio = Studio(try workspace())
        await studio.answer([.success(started())], hold: true)
        let mode = try await connected(studio)
        mode.selectedItem = "S-82"
        let target = try #require(mode.row("S-82")?.target)
        let confirm = try #require(mode.review?.control)
        confirm.act()
        await eventually { await studio.sent.count == 1 }
        // Pending: the review's Dispatch is off, and the same or a fresh confirmation sends nothing.
        #expect(mode.boardDispatches["S-82"]?.outcome == .pending && mode.review?.control?.canTap == false)
        confirm.act()
        mode.review?.control?.act()
        await settle()
        #expect(await studio.sent.map(\.action) == [.dispatch(target: target)])
        // Another item is untouched while it waits.
        #expect(mode.dispatchControl(for: try #require(mode.row("S-81"))).canTap)

        await studio.release()
        await eventually { mode.boardDispatches["S-82"]?.outcome.isSettled == true }
        await mode.refresh()
        let review = try #require(mode.review)
        #expect(review.control?.outcome == .started(account: .codex, execution: Workspace158.execution))
        #expect(review.readiness == nil && review.control?.noteText()?.contains("Codex") == true)
        mode.review?.control?.act()
        await settle()
        #expect(await studio.sent.count == 1, "a start is never sent again")
        #expect(Set(await studio.sent.map(\.id)).count == 1)
    }

    @Test func staleRefusedAndChangedActionsCannotLaunchDuplicateWork() async throws {
        let studio = Studio(try workspace())
        let mode = try await connected(studio)
        mode.selectedItem = "S-82"
        let before = try #require(mode.review?.control)
        let old = try #require(mode.row("S-82")?.target)

        // Stale: the link drops, the review stays and its Dispatch is off.
        await studio.fail(.unavailable)
        await mode.refresh()
        #expect(mode.state == .stale && mode.review != nil && mode.review?.control?.enabled == false)
        #expect(mode.review?.control?.note == .dispatchOffline)
        before.act()
        mode.review?.control?.act()
        await settle()
        #expect(await studio.sent.isEmpty)

        // Changed: the item's revision moved on while the review was open. The old confirmation
        // names a row the Board no longer has and sends nothing; the fresh one sends the new target.
        await studio.fail(nil)
        await studio.serve(try workspace([(revision, movedOn)]))
        await mode.refresh()
        let fresh = try #require(mode.row("S-82"))
        #expect(fresh.target != nil && fresh.target != old)
        before.act()
        await settle()
        #expect(await studio.sent.isEmpty, "a review of a changed row starts nothing")

        // Refused: the Studio says it already runs. Nothing is sent again on its own, and the next
        // confirmation is a new request the Studio judges again.
        await studio.answer([.success(refused(.alreadyStarted)), .success(refused(.alreadyStarted))])
        mode.review?.control?.act()
        await eventually { mode.boardDispatches["S-82"]?.outcome.isSettled == true }
        #expect(mode.review?.control?.outcome == .refused(.alreadyStarted))
        await mode.refresh()
        await mode.refresh()
        #expect(await studio.sent.count == 1)
        mode.review?.control?.act()
        await eventually { await studio.sent.count == 2 }
        await settle()
        let sent = await studio.sent
        #expect(sent.count == 2 && Set(sent.map(\.id)).count == 2)
        #expect(sent.allSatisfy { $0.action == .dispatch(target: fresh.target!) })
    }

    // MARK: Lost replies

    @Test func aLostReplyStaysUnknownAcrossReconnectAndALaterAttemptCannotReplaceIt() async throws {
        let studio = Studio(try workspace())
        await studio.answer([.failure(.unavailable)])
        let mode = try await connected(studio)
        mode.selectedItem = "S-82"
        // The link drops with the reply.
        await studio.fail(.unavailable)
        mode.review?.control?.act()
        await eventually { mode.boardDispatches["S-82"]?.outcome == .unknown }
        let request = try #require(mode.boardDispatches["S-82"]?.request)
        #expect(mode.boardDispatches["S-82"]?.outcome == .unknown && mode.status == .stale)

        // Reconnect with the saved enrollment: the open Dispatch is kept, still unknown, and the
        // item's new attempt (another revision) is not offered in its place.
        await studio.fail(nil)
        await studio.serve(try workspace([(revision, movedOn)]))
        await mode.connect(code: "")
        await mode.refresh()
        #expect(mode.state == .fresh && mode.boardDispatches["S-82"]?.request == request)
        #expect(mode.selectedItem == "S-82", "the same review reopens")
        let review = try #require(mode.review)
        #expect(review.control?.outcome == .unknown && review.control?.canTap == false)
        review.control?.act()
        await settle()
        #expect(await studio.sent.count == 1)

        // Another request's record for the same item (a later attempt, elsewhere) settles nothing.
        await studio.record([.init(request: UUID(), result: .refused, dispatch: .init(reason: .alreadyStarted)),
                             .init(request: request, result: nil)])
        await mode.refresh()
        #expect(mode.boardDispatches["S-82"]?.outcome == .unknown)

        // The Studio's record of this request settles it; only then may the new attempt be sent.
        await studio.record([.init(request: request, result: .applied,
                                   dispatch: .init(account: .codex, execution: Workspace158.execution))])
        await mode.refresh()
        #expect(mode.boardDispatches["S-82"]?.outcome == .started(account: .codex, execution: Workspace158.execution))
        #expect(mode.review?.control?.outcome == nil && mode.review?.control?.canTap == true)
        #expect(await studio.sent.count == 1)

        // A new pairing is another client: nothing of the old one is kept.
        mode.review?.control?.act()
        await settle()
        await mode.connect(code: try code())
        #expect(mode.boardDispatches.isEmpty && mode.selectedItem == nil)
    }

    // MARK: Languages

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyReviewLabelReadsInEachLanguageWithItsCounts(locale: String) throws {
        let remote = try remoteLocalisation(locale)
        let language = Locale(identifier: locale)
        for key in ReviewText.keys {
            let value = ReviewText.text(key, bundle: remote)
            #expect(value != key && !value.isEmpty, "\(locale): \(key)")
        }
        let board = Workspace158.reads(try workspace()).board
        for id in ["S-82", "S-83", "S-84"] {
            let row = try #require(board.rows.first { $0.id == id })
            let control = DispatchControl(enabled: true, dispatchable: row.status == .eligible && row.target != nil,
                                          outcome: nil) {}
            let review = RemoteReview(row: row, host: "Studio", control: control, bundle: remote, locale: language)
            #expect(review.hostLine.contains("Studio") && review.account.contains("Studio"), "\(locale)")
            #expect(review.accessibilityLabel.contains(id) && review.lane?.contains("CLIENTS") == true, "\(locale)")
            #expect(review.readiness != nil, "\(locale): \(id)")
            for line in review.lines {
                #expect(!line.isEmpty && !line.contains("%@") && !line.contains("%lld") && !line.contains("review."),
                        "\(locale): \(line)")
            }
        }
        // The three readinesses read apart, as do the spoken Review names of two items.
        let readiness = ["review.ready", "review.notReady", "review.noTarget"].map { ReviewText.text($0, bundle: remote) }
        #expect(Set(readiness).count == 3, "\(locale)")
        #expect(ReviewText.open(item: "S-82", bundle: remote, locale: language).contains("S-82"))
        // Zero, one and many matches read apart, the zero form without a numeral.
        let matches = [0, 1, 3].map { ReviewText.matches($0, bundle: remote, locale: language) }
        #expect(Set(matches).count == 3 && !matches[0].contains("0") && matches[2].contains("3"), "\(locale): \(matches)")
        for line in matches { #expect(!line.contains("%lld") && !line.contains("%#@"), "\(locale): \(line)") }
    }

    // MARK: Captures

    @Test func everyStateIsRegisteredAndDrawsApartInLightAndDark() throws {
        let state = try workspace()
        let mac = ["workspace-158", "workspace-158-search", "workspace-158-none", "workspace-158-review",
                   "workspace-158-pending", "workspace-158-unknown", "workspace-158-started", "workspace-158-refused",
                   "workspace-158-waiting", "workspace-158-notarget", "workspace-158-stale"]
        let pad = ["workspace-158-pad": CGSize(width: 1194, height: 834),
                   "workspace-158-pad-search": CGSize(width: 1194, height: 834),
                   "workspace-158-pad-compact": CGSize(width: 390, height: 844)]
        let names = Set(ViewCatalog.entries.map(\.name))
        var drawn: [[UInt8]] = []
        for name in mac + pad.keys.sorted() {
            #expect(names.contains(name), "\(name)")
            for appearance in [CaptureAppearance.light, .dark] {
                let bitmap = try #require(Capture.render(view: name, snapshot: state, appearance: appearance,
                                                         size: pad[name] ?? Renderer.defaultSize), "\(name)")
                drawn.append(bitmap.pixels)
            }
        }
        #expect(Set(drawn).count == drawn.count, "every state and appearance draws apart")
        // What each review holds: only S-82's carries an outcome, and only the stale one is off.
        let board = Workspace158.reads(state).board
        let s82 = try #require(board.rows.first { $0.id == "S-82" })
        #expect(Workspace158.control(s82, .review).canTap && !Workspace158.control(s82, .stale).canTap)
        #expect(Workspace158.control(s82, .unknown).outcome == .unknown)
        #expect(Workspace158.control(try #require(board.rows.first { $0.id == "S-81" }), .started).outcome == nil)
    }
}
