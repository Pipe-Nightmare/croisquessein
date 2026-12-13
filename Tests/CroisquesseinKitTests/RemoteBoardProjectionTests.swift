import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

struct RemoteBoardProjectionTests {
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
}
