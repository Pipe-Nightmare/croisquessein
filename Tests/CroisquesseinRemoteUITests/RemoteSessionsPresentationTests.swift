import CroisquesseinRemote
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinRemoteUI

@Suite @MainActor struct RemoteSessionsPresentationTests {
    private let host = StudioIdentity(version: StudioClient.version, name: "Fixture Studio")
    private let now = Date(timeIntervalSince1970: 200)

    private func board() -> RemoteBoardState {
        .init(host: host, rows: [], now: now, configured: true, readAt: now, failedAt: nil)
    }

    private func sessions(_ tokens: Int?...) -> RemoteSessionsState {
        .init(host: host, rows: tokens.enumerated().map { index, tokens in
            .init(execution: "e\(index)", item: "S-\(index)", provider: .codex, status: .running, elapsed: 90,
                  tokens: tokens, diffstat: .init(files: 1, insertions: 2), lease: .init(state: .holding, kind: "build"))
        }, now: now)
    }

    /// Reads a Board and, beside it, the sessions, failing the same way for both.
    private actor Client: StudioConnecting, StudioBoardReading, StudioSessionsReading {
        let board: RemoteBoardState
        var replies: [Result<RemoteSessionsState, RemoteFailure>]
        init(board: RemoteBoardState, _ replies: [Result<RemoteSessionsState, RemoteFailure>]) {
            self.board = board
            self.replies = replies
        }
        func connect(_ enrollment: Enrollment) -> StudioIdentity { board.host }
        func board(_ enrollment: Enrollment) -> RemoteBoardState { board }
        func sessions(_ enrollment: Enrollment) throws -> RemoteSessionsState { try replies.removeFirst().get() }
    }

    @Test func sessionsArriveBesideTheBoardGoStaleThenClearWithTheHost() async throws {
        let active = sessions(25), grown = sessions(52), none = sessions()
        let client = Client(board: board(), [.success(active), .success(grown), .failure(.unavailable),
                                             .success(none), .failure(.refused)])
        let mode = RemoteMode(storage: MemoryStorage(), client: client, reader: client, now: { self.now },
                              pause: { throw CancellationError() })
        let enrollment = Enrollment(address: .init(ip: "127.0.0.1", port: 7482), pin: Data(repeating: 1, count: 32),
                                    client: UUID(), secret: Data(repeating: 2, count: 32))
        await mode.connect(code: try enrollment.code())
        #expect(mode.sessions == nil)
        await mode.refresh()
        #expect(mode.sessions == active && mode.status == .connected)
        await mode.refresh()
        #expect(mode.sessions?.rows.first?.tokens == 52)
        // Link loss keeps the last sessions, marked stale.
        await mode.refresh()
        #expect(mode.sessions == grown && mode.status == .stale)
        await mode.refresh()
        #expect(mode.sessions == none && mode.status == .connected)
        #expect(SessionsViewModel(remote: none).rows.isEmpty)
        // A refused credential clears the sessions with the Board.
        await mode.refresh()
        #expect(mode.sessions == nil && mode.board == nil && mode.status == .refused)
    }

    @Test func aRemoteRowHasFiguresButNoTailWorktreeOrControls() throws {
        let model = SessionsViewModel(remote: sessions(182_340))
        let row = try #require(model.rows.first)
        let english = Locale(identifier: "en")
        #expect(model.isRemote && !model.showsLocalDetail)
        #expect(row.id == "e0" && row.tail.isEmpty && row.worktree == nil && row.canStop)
        #expect(row.tokensText(locale: english) == "182,340")
        #expect(row.linesText == "+2 \u{2212}0")
        #expect(row.hue == Palette.accountCodex && row.breathes)
        #expect(model.runningCount == 1)
    }

    @Test func thePaneDrawsRegularCompactStaleAndEmptyDifferently() throws {
        func draw(_ state: RemoteSessionsState, stale: Bool = false, compact: Bool = false) throws -> Data {
            let pane = RemoteSessionsPane(sessions: state, updated: now, stale: stale, compact: compact)
                .frame(width: compact ? 390 : 834, height: 500)
            let image = try #require(ImageRenderer(content: pane).cgImage)
            return try #require(image.dataProvider?.data as Data?)
        }
        let frames = try [draw(sessions(25)), draw(sessions(25), compact: true), draw(sessions(25), stale: true),
                          draw(sessions())]
        #expect(Set(frames).count == frames.count)
        #expect(StudioPane.allCases.map(\.title).prefix(2) == [BoardStrings.string("board.title"), SessionsStrings.string("sessions.title")])
    }

    @Test(arguments: [390, 834])
    func drawsTheTabletSessionsTab(_ width: Int) {
        for state in [sessions(25), sessions(), nil] {
            let view = PadSessions(sessions: state, updated: now, stale: state == nil, refresh: {})
            let image = ImageRenderer(content: view.frame(width: CGFloat(width), height: 820)).cgImage
            #expect(image?.width == width)
        }
    }

    // MARK: Clean stop (S-105)

    /// Reads the Board and sessions as queued, and answers each action as queued, counting them.
    private actor Acting: StudioConnecting, StudioBoardReading, StudioSessionsReading, StudioActing {
        let board: RemoteBoardState
        var reads: [Result<RemoteSessionsState, RemoteFailure>]
        var answers: [Result<RemoteActionReceipt.Result, RemoteFailure>]
        private(set) var sent: [RemoteActionRequest] = []
        private(set) var connects = 0
        func queue(_ read: Result<RemoteSessionsState, RemoteFailure>) { reads.append(read) }
        init(board: RemoteBoardState, reads: [Result<RemoteSessionsState, RemoteFailure>],
             answers: [Result<RemoteActionReceipt.Result, RemoteFailure>]) {
            self.board = board
            self.reads = reads
            self.answers = answers
        }
        func connect(_ enrollment: Enrollment) -> StudioIdentity {
            connects += 1
            return board.host
        }
        func board(_ enrollment: Enrollment) -> RemoteBoardState { board }
        func sessions(_ enrollment: Enrollment) throws -> RemoteSessionsState { try reads.removeFirst().get() }
        func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) throws -> RemoteActionReceipt {
            sent.append(request)
            return RemoteActionReceipt(host: board.host, request: request.id, result: try answers.removeFirst().get())
        }
    }

    /// S-901 on Claude Code and S-902 on Codex, both running, unless listed as `gone`; `stops` are
    /// the reader's own receipts.
    private func running(gone: Set<String> = [], stopped: Set<String> = [],
                         stops: [RemoteSessionsState.StopReceipt] = []) -> RemoteSessionsState {
        let rows: [RemoteSessionsState.Row] = [("x901", "S-901", RemoteSessionsState.Account.claudeCode),
                                               ("x902", "S-902", .codex)]
            .filter { !gone.contains($0.1) }
            .map { execution, item, account in
                .init(execution: execution, item: item, provider: account,
                      status: stopped.contains(item) ? .stopped : .running, elapsed: 120, tokens: 900,
                      diffstat: nil, lease: .init(state: .holding, kind: "build"))
            }
        return .init(host: host, rows: rows, now: now, stops: stops)
    }

    private func connected(_ client: Acting) async throws -> RemoteMode {
        let mode = RemoteMode(storage: MemoryStorage(), client: client, reader: client, now: { self.now },
                              pause: { throw CancellationError() })
        let enrollment = Enrollment(address: .init(ip: "127.0.0.1", port: 7482), pin: Data(repeating: 1, count: 32),
                                    client: UUID(), secret: Data(repeating: 2, count: 32))
        await mode.connect(code: try enrollment.code())
        await mode.refresh()
        return mode
    }

    private func row(_ mode: RemoteMode, _ item: String) throws -> SessionRowModel {
        try #require(mode.sessions.map(SessionsViewModel.init(remote:))?.row(item))
    }

    @Test func oneStopIsSentForThatExecutionAndItsOutcomeOutlivesTheRow() async throws {
        let client = Acting(board: board(), reads: [.success(running()), .success(running(gone: ["S-902"]))],
                            answers: [.success(.applied)])
        let mode = try await connected(client)
        let target = try row(mode, "S-902")
        #expect(mode.canStop && mode.stopControl(for: target).canTap && mode.stopControl(for: target).noteKey == nil)
        await mode.stop(target)
        // Only that execution was named; the other session's row and control are untouched.
        #expect(await client.sent.map(\.action) == [.stop(execution: "x902")])
        #expect(mode.sessions?.rows.map(\.item) == ["S-901"])
        #expect(mode.stopControl(for: try row(mode, "S-901")).canTap)
        // The row has gone; the Studio's answer is what says it stopped.
        #expect(mode.stopNotices.map(\.outcome) == [.stopped] && mode.stopNotices.first?.item == "S-902")
        // Asking again for the same execution sends nothing.
        await mode.stop(target)
        #expect(await client.sent.count == 1)
    }

    @Test func aLostReplyIsUnknownBlocksStaleControlsAndIsConfirmedOnlyByTheHostsRecord() async throws {
        let client = Acting(board: board(), reads: [
            .success(running()), .failure(.unavailable),
            // Back: the row has gone, but nothing yet says how. Then the record arrives.
            .success(running(gone: ["S-902"])),
            .success(running(gone: ["S-902"], stops: [.init(request: UUID(), execution: "x902", result: .refused)])),
        ], answers: [.failure(.unavailable)])
        let mode = try await connected(client)
        let target = try row(mode, "S-902")
        await mode.stop(target)
        #expect(mode.sessionStops["x902"]?.outcome == .unknown && mode.status == .stale && !mode.canStop)
        // Every row's control is off while the view is stale; this one says no answer came.
        #expect(!mode.stopControl(for: target).canTap)
        #expect(mode.stopControl(for: target).noteKey == "sessions.remote.stop.unknown")
        #expect(mode.stopControl(for: try row(mode, "S-901")).noteKey == "sessions.remote.stop.offline")
        await mode.stop(target)
        // Reconnecting reads fresh state; a vanished row confirms nothing, nor does another request's record.
        await mode.refresh()
        #expect(mode.status == .connected && mode.stopNotices.map(\.outcome) == [.unknown])
        await mode.refresh()
        #expect(mode.stopNotices.map(\.outcome) == [.unknown])
        #expect(await client.sent.count == 1)
        #expect(await client.connects == 1)
    }

    @Test func aReadCarryingTheRecordConfirmsAStopThatWasStillUnderWay() async throws {
        let client = Acting(board: board(), reads: [.success(running()), .success(running())],
                            answers: [.success(.pending)])
        let mode = try await connected(client)
        await mode.stop(try row(mode, "S-902"))
        #expect(mode.sessionStops["x902"]?.outcome == .unknown)
        let request = try #require(mode.sessionStops["x902"]?.request)
        // A read whose record is still open keeps it unknown; the settled one confirms it.
        await client.queue(.success(running(stops: [.init(request: request, execution: "x902", result: nil)])))
        await client.queue(.success(running(stopped: ["S-902"],
                                            stops: [.init(request: request, execution: "x902", result: .applied)])))
        await mode.refresh()
        #expect(mode.sessionStops["x902"]?.outcome == .unknown)
        await mode.refresh()
        #expect(mode.sessionStops["x902"]?.outcome == .stopped)
        #expect(!mode.stopControl(for: try row(mode, "S-902")).canTap)
        #expect(await client.sent.count == 1)
    }

    @Test func refusedAndFailedStopsShowAndMayBeAskedAgain() async throws {
        let client = Acting(board: board(), reads: [.success(running()), .success(running()), .success(running()),
                                                    .success(running())],
                            answers: [.success(.refused), .success(.failed), .success(.unavailable)])
        let mode = try await connected(client)
        let target = try row(mode, "S-902")
        for expected in [SessionStop.Outcome.refused, .failed, .refused] {
            await mode.stop(target)
            #expect(mode.sessionStops["x902"]?.outcome == expected)
            #expect(mode.stopControl(for: target).canTap)
        }
        #expect(Set(await client.sent.map(\.id)).count == 3)
        #expect(mode.stopControl(for: target).noteKey == "sessions.remote.stop.refused")
    }

    @Test(arguments: [RemoteFailure.refused, .untrusted])
    func trustLossOrARefusedCredentialClearsTheSessionsAndTheirStops(_ failure: RemoteFailure) async throws {
        let client = Acting(board: board(), reads: [.success(running())], answers: [.failure(failure)])
        let mode = try await connected(client)
        let target = try row(mode, "S-902")
        await mode.stop(target)
        #expect(mode.sessions == nil && mode.sessionStops.isEmpty && !mode.canStop)
        #expect(mode.status == (failure == .refused ? .refused : .untrusted))
        await mode.stop(target)
        #expect(await client.sent.count == 1)
    }

    @Test func aStoppedOrParkedRowOffersNoStopAndAReaderWithoutActionsNone() async throws {
        let client = Acting(board: board(), reads: [.success(running(stopped: ["S-902"]))], answers: [])
        let mode = try await connected(client)
        let stopped = try row(mode, "S-902")
        #expect(!stopped.canStop && !mode.stopControl(for: stopped).canTap)
        #expect(mode.stopControl(for: stopped).noteKey == nil)
        await mode.stop(stopped)
        #expect(await client.sent.isEmpty)
        // A reader that cannot act (a capture, an older client) never enables Stop.
        let reading = Client(board: board(), [.success(running())])
        let readOnly = RemoteMode(storage: MemoryStorage(), client: reading, reader: reading, now: { self.now },
                                  pause: { throw CancellationError() })
        let enrollment = Enrollment(address: .init(ip: "127.0.0.1", port: 7482), pin: Data(repeating: 1, count: 32),
                                    client: UUID(), secret: Data(repeating: 2, count: 32))
        await readOnly.connect(code: try enrollment.code())
        await readOnly.refresh()
        #expect(readOnly.sessions != nil && !readOnly.canStop)
    }

    private func localisation(_ locale: String) throws -> Bundle {
        try #require(SessionsStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
    }

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func stopProgressRefusedAndFinishedStatesResolveInEachLocale(_ locale: String) throws {
        let bundle = try localisation(locale)
        let outcomes: [SessionStop.Outcome] = [.pending, .unknown, .refused, .failed, .stopped]
        let keys = outcomes.map(SessionStopControl.noteKey) + ["sessions.remote.stop.offline"]
        let words = keys.map { SessionsStrings.string($0, bundle: bundle) }
        #expect(zip(keys, words).allSatisfy { $0 != $1 && !$1.isEmpty }, "\(locale): \(words)")
        #expect(Set(words).count == words.count, "\(locale): \(words)")
        let label = SessionsStrings.stopLabel(item: "S-902", account: "Codex", bundle: bundle,
                                              locale: Locale(identifier: locale))
        let subject = SessionsStrings.stopSubject(item: "S-902", account: "Codex", bundle: bundle,
                                                  locale: Locale(identifier: locale))
        for text in [label, subject] {
            #expect(text.contains("S-902") && text.contains("Codex") && !text.contains("%"), "\(locale): \(text)")
        }
        #expect(label != subject)
    }

    @Test func eachStopStateDrawsDifferentlyOnRowsNoticesAndTheTabletTab() throws {
        let target = SessionRowModel(running().rows[1])
        func draw(_ control: SessionStopControl?, compact: Bool = false) throws -> Data {
            let view = SessionRow(row: target, actions: nil, compact: compact, remoteStop: control)
                .frame(width: compact ? 390 : 834, height: 320)
            let image = try #require(ImageRenderer(content: view).cgImage)
            return try #require(image.dataProvider?.data as Data?)
        }
        let states: [SessionStopControl?] = [nil, .init(enabled: true, outcome: nil) {},
                                              .init(enabled: false, outcome: nil) {}]
            + [SessionStop.Outcome.pending, .unknown, .refused, .failed, .stopped].map {
                SessionStopControl(enabled: true, outcome: $0) {}
            }
        let frames = try states.map { try draw($0) }
        // A row that is not running has no button, and offline says nothing about it.
        let idle = SessionStopControl(enabled: false, stoppable: false, outcome: nil) {}
        #expect(!idle.canTap && idle.noteKey == nil)
        #expect(Set(frames).count == frames.count)
        #expect(try draw(states[1], compact: true) != frames[1])
        // A list draws notices for stops whose rows have gone, and hands each remote row its control.
        var asked: [String] = []
        let notice = SessionStop(execution: "gone", item: "S-903", account: .claudeCode, request: UUID(),
                                 outcome: .stopped)
        let list = SessionsList(model: SessionsViewModel(remote: running()), stop: { row in
            asked.append(row.id)
            return SessionStopControl(enabled: true, outcome: nil) {}
        }, notices: [notice])
        let withNotice = ImageRenderer(content: list.frame(width: 834, height: 700)).cgImage
        let without = ImageRenderer(content: SessionsList(model: SessionsViewModel(remote: running()))
            .frame(width: 834, height: 700)).cgImage
        #expect(withNotice?.dataProvider?.data as Data? != without?.dataProvider?.data as Data?)
        #expect(Set(asked) == ["x901", "x902"], "\(asked)")
        for width in [390, 834] {
            let tab = PadSessions(sessions: running(), updated: now, stale: false, stop: { _ in
                SessionStopControl(enabled: true, outcome: .pending) {}
            }, notices: [notice], refresh: {})
            #expect(ImageRenderer(content: tab.frame(width: CGFloat(width), height: 820)).cgImage?.width == width)
        }
    }
}
