import CroisquesseinKit
import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

@Suite @MainActor struct RemoteBoardModelTests {
    private actor Client: StudioConnecting, StudioBoardReading {
        var responses: [Result<RemoteBoardState, RemoteFailure>]
        var delay: ManualClock?
        init(_ responses: [Result<RemoteBoardState, RemoteFailure>]) {
            self.responses = responses
        }
        func pause(_ clock: ManualClock) { delay = clock }
        func connect(_ enrollment: Enrollment) -> StudioIdentity {
            StudioIdentity(version: 1, name: enrollment.address.ip)
        }
        func board(_ enrollment: Enrollment) async throws -> RemoteBoardState {
            let response = responses.removeFirst()
            if let delay { try await delay.sleep(for: .seconds(1)) }
            return try response.get()
        }
    }

    private func code(_ ip: String = "127.0.0.1") throws -> String {
        try Enrollment(address: .init(ip: ip, port: 7482), pin: Data(repeating: 1, count: 32),
                       client: UUID(), secret: Data(repeating: 2, count: 32)).code()
    }

    private func board(_ ids: [String], failed: Bool = false) -> RemoteBoardState {
        let now = ManualClock().now
        let items = ids.map { QueueItem(id: $0, title: $0, repository: "", itemClass: .slice,
                                        version: "", lane: "UI", landing: "") }
        let read = CommandRead(isSet: true, readAt: now,
                               failure: failed ? CommandFailure(at: now, problem: .timedOut) : nil)
        return RemoteBoardState(snapshot: .init(queue: QueueState(items: items, queueRead: read), now: now),
                                host: .init(version: 1, name: "Studio"))
    }

    @Test func pollingKeepsSourceAndLinkFailuresSeparateAndResumesOnReturn() async throws {
        let clock = ManualClock()
        let empty = board([]), old = board(["B", "A"], failed: true), new = board(["A", "C"])
        let client = Client([.success(empty), .success(old), .failure(.unavailable), .success(new)])
        let mode = RemoteMode(storage: MemoryStorage(), client: client, reader: client,
                              now: { clock.now }, pause: { try await clock.sleep(for: MainWindowModel.interval) })
        await mode.connect(code: try code())
        let watch = Task { await mode.watch() }
        await clock.waitForSleepers()
        #expect(mode.board == empty)
        #expect(BoardViewModel(queue: empty.displayQueue).emptyState == .emptyQueue)
        clock.advance(by: MainWindowModel.interval)
        await clock.waitForSleepers()
        #expect(mode.status == .connected && mode.board?.failedAt != nil)
        #expect(mode.board?.rows.map(\.id) == ["B", "A"])
        let last = clock.now
        clock.advance(by: MainWindowModel.interval)
        await clock.waitForSleepers()
        #expect(mode.status == .stale && mode.updated == last && mode.board == old)
        watch.cancel()
        await watch.value
        clock.advance(by: .seconds(30))
        #expect(mode.updated == last)
        let resumed = Task { await mode.watch() }
        await clock.waitForSleepers()
        #expect(mode.board == new && mode.updated == clock.now && mode.status == .connected)
        resumed.cancel()
        await resumed.value
    }

    @Test(arguments: [RemoteFailure.untrusted, .refused, .incompatible])
    func identityFailuresClearRowsAndStopPolling(_ failure: RemoteFailure) async throws {
        let client = Client([.success(board(["A"])), .failure(failure)])
        let mode = RemoteMode(storage: MemoryStorage(), client: client, reader: client)
        await mode.connect(code: try code())
        await mode.refresh()
        #expect(mode.board != nil)
        await mode.refresh()
        #expect(mode.host == nil && mode.board == nil && mode.updated == nil && mode.pollID == nil)
        await mode.refresh()
    }

    @Test func aPreviousHostCannotReturnAfterAChange() async throws {
        let clock = ManualClock()
        let client = Client([.success(board(["A"])), .success(board(["B"]))])
        let mode = RemoteMode(storage: MemoryStorage(), client: client, reader: client)
        await mode.connect(code: try code())
        await mode.refresh()
        await client.pause(clock)
        let late = Task { await mode.refresh() }
        await clock.waitForSleepers()
        await mode.connect(code: try code("127.0.0.2"))
        #expect(mode.board == nil)
        clock.advance(by: .seconds(1))
        await late.value
        #expect(mode.host == "127.0.0.2" && mode.board == nil)
    }

    @Test func onlyLocalCardsInstallMenusShortcutsAndDragPayloads() throws {
        #expect(BoardView(snapshot: .empty).allowsMutations)
        #expect(!BoardView(remote: board(["A"])).allowsMutations)
        let fresh = try #require(Capture.render(view: "remote-board", snapshot: .empty, appearance: .dark))
        let stale = try #require(Capture.render(view: "remote-board-stale", snapshot: .empty, appearance: .dark))
        #expect(fresh.pixels != stale.pixels)
    }

    /// S-101: the Mac Board gains the Studio's recent outcomes beside its columns.
    @Test func theMacBoardShowsRecentOutcomes() throws {
        let now = ManualClock().now
        var queue = QueueState(queueRead: CommandRead(isSet: true, readAt: now))
        queue.landings = [ItemLanding(item: "S-1", state: .reported)]
        let reported = CroisquesseinSnapshot(queue: queue, now: now, outcomeTimes: ["S-1": now])
        queue.landings = [ItemLanding(item: "S-1", state: .confirmed)]
        let confirmed = CroisquesseinSnapshot(queue: queue, now: now, outcomeTimes: ["S-1": now])
        let none = try #require(Capture.render(view: "remote-board", snapshot: .init(queue: queue, now: now),
                                               appearance: .light))
        let before = try #require(Capture.render(view: "remote-board", snapshot: reported, appearance: .light))
        let after = try #require(Capture.render(view: "remote-board", snapshot: confirmed, appearance: .light))
        #expect(Set([none.pixels, before.pixels, after.pixels]).count == 3)
        #expect(RemoteBoardPanel.capture(confirmed, stale: false).board.outcomes.map(\.status) == [.confirmed])
    }
}
