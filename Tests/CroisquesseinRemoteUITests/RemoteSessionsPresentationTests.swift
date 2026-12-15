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
}
