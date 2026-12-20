import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

/// S-198: recovering a remote review. Two fake hosts with distinct queues: "Studio" serves
/// polish-164.json's four items and "Mini" only S-643. A review open on Studio's B-64 has to survive
/// Cancel, Escape and a failed change, whether the code was typed into the chooser or dropped beside
/// the app at launch, and a successful switch has to show Mini's queue alone, a late Studio reply included.
private func polish() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-164.json")))
}

private enum Port {
    static let studio: UInt16 = 7482
    static let mini: UInt16 = 7483
    static let refused: UInt16 = 7490
    static let offline: UInt16 = 7491
}

private func code(port: UInt16) throws -> String {
    try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: port), pin: Data(repeating: 1, count: 32),
                   client: UUID(), secret: Data(repeating: 2, count: 32)).code()
}

/// Both hosts behind one fake connection, told apart by port. A Studio Board read can be held until
/// released, and each host's connects and Board reads are counted.
private actor Hosts: StudioConnecting, StudioBoardReading, StudioSessionsReading, StudioAccountsReading, StudioActing {
    let studio: CroisquesseinSnapshot
    let mini: CroisquesseinSnapshot
    private(set) var connects: [UInt16: Int] = [:]
    private(set) var boardReads: [UInt16: Int] = [:]
    private var holdRead = false
    private var readWait: CheckedContinuation<Void, Never>?
    private(set) var readHeld = false

    static let studioIdentity = StudioIdentity(version: StudioClient.version, name: "Studio")
    static let miniIdentity = StudioIdentity(version: StudioClient.version, name: "Mini")

    init(_ snapshot: CroisquesseinSnapshot) {
        studio = snapshot
        var other = snapshot
        other.queue.items = snapshot.queue.items.filter { $0.id == "S-643" }
        other.sessions.sessions = []
        mini = other
    }

    func holdNextStudioRead() { holdRead = true }
    func releaseRead() { readWait?.resume(); readWait = nil }

    private func reads(_ port: UInt16) throws -> (CroisquesseinSnapshot, StudioIdentity) {
        switch port {
        case Port.studio: (studio, Self.studioIdentity)
        case Port.mini: (mini, Self.miniIdentity)
        case Port.refused: throw RemoteFailure.refused
        default: throw RemoteFailure.unavailable
        }
    }

    func connect(_ enrollment: Enrollment) async throws -> StudioIdentity {
        connects[enrollment.address.port, default: 0] += 1
        return try reads(enrollment.address.port).1
    }
    func board(_ enrollment: Enrollment) async throws -> RemoteBoardState {
        let port = enrollment.address.port
        boardReads[port, default: 0] += 1
        let (snapshot, host) = try reads(port)
        if holdRead, port == Port.studio {
            holdRead = false
            readHeld = true
            await withCheckedContinuation { readWait = $0 }
        }
        return RemoteBoardState(snapshot: snapshot, host: host)
    }
    func sessions(_ enrollment: Enrollment) throws -> RemoteSessionsState {
        let (snapshot, host) = try reads(enrollment.address.port)
        return RemoteSessionsState(snapshot: snapshot, host: host)
    }
    func accounts(_ enrollment: Enrollment) throws -> RemoteAccountsState {
        let (snapshot, host) = try reads(enrollment.address.port)
        return RemoteAccountsState(snapshot: snapshot, host: host)
    }
    func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) async throws -> RemoteActionReceipt {
        RemoteActionReceipt(host: try reads(enrollment.address.port).1, request: request.id, result: .pending)
    }
}

/// A keychain stand-in that can refuse writes, as a locked keychain does.
private final class Vault: CredentialStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    func read() -> Data? { lock.withLock { data } }
    func write(_ value: Data) throws { lock.withLock { data = value } }
    var port: UInt16? { read().flatMap { try? JSONDecoder().decode(Enrollment.self, from: $0) }?.address.port }
}

/// A private drop folder for one test, removed by the caller.
private struct Drop {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("croisquessein-198-\(UUID().uuidString)", isDirectory: true)
    var drop: CodeDrop { CodeDrop(file: folder.appendingPathComponent(CodeDrop.fileName), requirePrivate: true) }
    func place(_ code: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(code.utf8).write(to: drop.file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: drop.file.path)
    }
    var result: String? { try? String(contentsOf: drop.result, encoding: .utf8) }
    var left: Bool { FileManager.default.fileExists(atPath: drop.file.path) }
    func remove() { try? FileManager.default.removeItem(at: folder) }
}

/// A client saved to Studio, as a previous launch leaves it, then relaunched with `drop`.
@MainActor private func relaunched(_ hosts: Hosts, _ vault: Vault, drop: CodeDrop?) async throws -> RemoteMode {
    let first = RemoteMode(storage: vault, client: hosts, reader: hosts, pause: { throw CancellationError() })
    await first.connect(code: try code(port: Port.studio))
    #expect(vault.port == Port.studio)
    let mode = RemoteMode(storage: vault, client: hosts, reader: hosts, pause: { throw CancellationError() })
    await mode.restore(from: drop)
    return mode
}

/// The rows, review and host a person sees.
private struct Seen: Equatable {
    let host: String?
    let rows: [String]
    let review: String?
    let boardHost: String?
    @MainActor init(_ mode: RemoteMode) {
        host = mode.host
        rows = mode.board?.rows.map(\.id) ?? []
        review = mode.selectedItem
        boardHost = mode.board?.host.name
    }
}

@MainActor @Suite(.timeLimit(.minutes(2))) struct Recovery198Tests {
    // MARK: Cancel, Escape and a failed change keep the review

    @Test func cancelEscapeAndAFailedChangeKeepTheReviewAndTheFirstHostKeepsReading() async throws {
        let hosts = Hosts(try polish())
        let vault = Vault()
        let mode = RemoteMode(storage: vault, client: hosts, reader: hosts, pause: { throw CancellationError() })
        await mode.connect(code: try code(port: Port.studio))
        await mode.refresh()
        mode.selectedItem = "B-64"
        let before = Seen(mode)
        #expect(before.rows.count == 4 && before.boardHost == "Studio")

        // Cancel and Escape both close the chooser through cancelHostChange; then two failed checks.
        let failing = [try code(port: Port.refused), try code(port: Port.offline)]
        for round in 0..<4 {
            mode.beginHostChange()
            if round >= 2 {
                await mode.changeHost(code: failing[round - 2])
                #expect(mode.hostChange == .failed(round == 2 ? .refused : .offline), "round \(round)")
            }
            mode.cancelHostChange()
            let reads = await hosts.boardReads[Port.studio] ?? 0
            await mode.refresh()
            #expect(await hosts.boardReads[Port.studio] == reads + 1, "round \(round): Studio is read again")
            #expect(Seen(mode) == before && mode.state == .fresh, "round \(round)")
        }
        let miniConnects = await hosts.connects[Port.mini]
        #expect(vault.port == Port.studio && miniConnects == nil)
    }

    // MARK: A dropped code is checked as a change

    @Test(arguments: ["refused", "offline", "malformed"])
    func aDroppedCodeThatFailsKeepsTheSavedHostWithTheChooserOpenOnItsReason(_ failure: String) async throws {
        let hosts = Hosts(try polish())
        let vault = Vault()
        let drop = Drop()
        defer { drop.remove() }
        try drop.place(failure == "refused" ? try code(port: Port.refused)
                       : failure == "offline" ? try code(port: Port.offline) : "not a pairing code")
        let mode = try await relaunched(hosts, vault, drop: drop.drop)

        // The saved Studio stays connected and keeps its identity; the chooser says why nothing changed.
        #expect(mode.status == .connected && mode.host == "Studio" && mode.paired)
        #expect(mode.hostChange?.failure?.rawValue == failure)
        #expect(vault.port == Port.studio && !drop.left)
        #expect(drop.result == "failed \(failure) kept Studio\n")
        // Its next read is Studio's, a review opens on it, and Return closes the chooser on that review.
        await mode.refresh()
        mode.selectedItem = "B-64"
        let kept = Seen(mode)
        #expect(kept.rows.count == 4 && kept.boardHost == "Studio")
        await mode.retryHostChange()
        #expect(mode.hostChange?.failure?.rawValue == failure && Seen(mode) == kept)
        mode.cancelHostChange()
        await mode.refresh()
        #expect(mode.hostChange == nil && Seen(mode) == kept && mode.state == .fresh)
    }

    @Test func aDroppedCodeForTheSecondHostSwitchesAndShowsOnlyItsQueue() async throws {
        let hosts = Hosts(try polish())
        let vault = Vault()
        let drop = Drop()
        defer { drop.remove() }
        try drop.place(try code(port: Port.mini))
        let mode = try await relaunched(hosts, vault, drop: drop.drop)
        #expect(mode.hostChange == nil && mode.host == "Mini" && vault.port == Port.mini)
        #expect(drop.result == "connected Mini\n" && mode.board == nil)
        await mode.refresh()
        #expect(Seen(mode) == Seen(host: "Mini", rows: ["S-643"], review: nil, boardHost: "Mini"))
    }

    @Test func withNoSavedHostADroppedCodeStillEnrollsDirectly() async throws {
        let hosts = Hosts(try polish())
        let vault = Vault()
        let drop = Drop()
        defer { drop.remove() }
        try drop.place(try code(port: Port.refused))
        let mode = RemoteMode(storage: vault, client: hosts, reader: hosts, pause: { throw CancellationError() })
        await mode.restore(from: drop.drop)
        // Nothing to keep: the refusal shows as the connection's own state, as before, with no chooser.
        #expect(mode.status == .refused && mode.hostChange == nil && vault.port == nil)
        #expect(drop.result == "refused\n")
    }

    // MARK: A successful switch shows only the second host

    @Test func aSwitchClearsTheReviewAndALateStudioReplyLeavesOnlyMini() async throws {
        let hosts = Hosts(try polish())
        let vault = Vault()
        let mode = RemoteMode(storage: vault, client: hosts, reader: hosts, pause: { throw CancellationError() })
        await mode.connect(code: try code(port: Port.studio))
        await mode.refresh()
        mode.selectedItem = "B-64"
        mode.destination = .sessions

        // A failed change first, then a Studio read is under way when Mini is checked and saved.
        mode.beginHostChange()
        await mode.changeHost(code: try code(port: Port.offline))
        #expect(mode.selectedItem == "B-64" && mode.host == "Studio")
        await hosts.holdNextStudioRead()
        let late = Task { await mode.refresh() }
        try await pollUntil(every: .milliseconds(2)) { await hosts.readHeld }
        await mode.changeHost(code: try code(port: Port.mini))
        #expect(mode.hostChange == nil && mode.host == "Mini" && mode.selectedItem == nil && mode.board == nil)
        #expect(mode.destination == .projects && mode.destinations == [.settings])

        // Studio's reply lands after the switch and is dropped; Mini's first read is all that shows.
        await hosts.releaseRead()
        await late.value
        #expect(mode.board == nil && mode.host == "Mini")
        await mode.refresh()
        #expect(Seen(mode) == Seen(host: "Mini", rows: ["S-643"], review: nil, boardHost: "Mini"))
        #expect(mode.sessions?.host.name == "Mini" && mode.accounts?.host.name == "Mini")
        // An item only Studio has cannot be selected into Mini's review by a stale control.
        #expect(mode.board?.rows.contains { $0.id == "B-64" } == false)
    }
}

private extension Seen {
    init(host: String?, rows: [String], review: String?, boardHost: String?) {
        self.host = host
        self.rows = rows
        self.review = review
        self.boardHost = boardHost
    }
}
