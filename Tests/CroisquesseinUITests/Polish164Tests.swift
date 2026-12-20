import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

/// S-164's seed: S-157's two-project queue, each item with a source revision so the Studio offers it.
private let polishState = Repository.fixture("state/polish-164.json")

private func polish() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: polishState))
}

/// The remote package's own tables, where both clients' connection strings live.
private func remoteLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func enrollment(port: UInt16, ip: String = "127.0.0.1") -> Enrollment {
    Enrollment(address: StudioAddress(ip: ip, port: port), pin: Data(repeating: 1, count: 32), client: UUID(),
               secret: Data(repeating: 2, count: 32))
}

private func code(port: UInt16) throws -> String { try enrollment(port: port).code() }

/// The fake hosts' ports: the active Studio, a working replacement and one per failure.
private enum Port {
    static let studio: UInt16 = 7482
    static let mini: UInt16 = 7483
    static let refused: UInt16 = 7490
    static let offline: UInt16 = 7491
    static let untrusted: UInt16 = 7492
    static let incompatible: UInt16 = 7493
}

/// Hosts behind one fake connection, told apart by the enrollment's port: "Studio" serves the seed
/// through the Studio's own projections and "Mini" an empty queue, and each failure port fails the
/// connect as its name says. A connect to Mini or a Studio Board read can be held until released, and
/// every connect, read and action is counted per host.
private actor Hosts: StudioConnecting, StudioBoardReading, StudioSessionsReading, StudioAccountsReading, StudioActing {
    let snapshot: CroisquesseinSnapshot
    private(set) var connects: [UInt16: Int] = [:]
    private(set) var boardReads: [UInt16: Int] = [:]
    private(set) var sent: [UInt16: [RemoteActionRequest]] = [:]
    var holdConnect = false
    var holdRead = false
    var holdAction = false
    var miniOffline = false
    private var connectWait: CheckedContinuation<Void, Never>?
    private var readWait: CheckedContinuation<Void, Never>?
    private var actionWait: CheckedContinuation<Void, Never>?
    private(set) var connectHeld = false
    private(set) var readHeld = false
    private(set) var actionHeld = false

    init(_ snapshot: CroisquesseinSnapshot) { self.snapshot = snapshot }

    func hold(connect: Bool = false, read: Bool = false, action: Bool = false) {
        holdConnect = connect
        holdRead = read
        holdAction = action
    }
    func setMini(offline: Bool) { miniOffline = offline }
    func releaseConnect() { connectWait?.resume(); connectWait = nil }
    func releaseRead() { readWait?.resume(); readWait = nil }
    func releaseAction() { actionWait?.resume(); actionWait = nil }

    nonisolated static let studio = StudioIdentity(version: StudioClient.version, name: "Studio")
    nonisolated static let mini = StudioIdentity(version: StudioClient.version, name: "Mini")

    private func reads(_ enrollment: Enrollment) throws
        -> (board: RemoteBoardState, sessions: RemoteSessionsState, accounts: RemoteAccountsState) {
        switch enrollment.address.port {
        case Port.studio:
            return (RemoteBoardState(snapshot: snapshot, host: Self.studio),
                    RemoteSessionsState(snapshot: snapshot, host: Self.studio),
                    RemoteAccountsState(snapshot: snapshot, host: Self.studio))
        case Port.mini:
            if miniOffline { throw RemoteFailure.unavailable }
            var empty = snapshot
            empty.queue.items = []
            empty.sessions.sessions = []
            return (RemoteBoardState(snapshot: empty, host: Self.mini), RemoteSessionsState(snapshot: empty, host: Self.mini),
                    RemoteAccountsState(snapshot: empty, host: Self.mini))
        case Port.refused: throw RemoteFailure.refused
        case Port.untrusted: throw RemoteFailure.untrusted
        case Port.incompatible: throw RemoteFailure.incompatible
        default: throw RemoteFailure.unavailable
        }
    }

    func connect(_ enrollment: Enrollment) async throws -> StudioIdentity {
        let port = enrollment.address.port
        connects[port, default: 0] += 1
        if holdConnect, port == Port.mini {
            holdConnect = false
            connectHeld = true
            await withCheckedContinuation { connectWait = $0 }
        }
        return try reads(enrollment).board.host
    }
    func board(_ enrollment: Enrollment) async throws -> RemoteBoardState {
        let port = enrollment.address.port
        boardReads[port, default: 0] += 1
        let read = try reads(enrollment).board
        if holdRead, port == Port.studio {
            holdRead = false
            readHeld = true
            await withCheckedContinuation { readWait = $0 }
        }
        return read
    }
    func sessions(_ enrollment: Enrollment) throws -> RemoteSessionsState { try reads(enrollment).sessions }
    func accounts(_ enrollment: Enrollment) throws -> RemoteAccountsState { try reads(enrollment).accounts }
    func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) async throws -> RemoteActionReceipt {
        sent[enrollment.address.port, default: []].append(request)
        if holdAction {
            holdAction = false
            actionHeld = true
            await withCheckedContinuation { actionWait = $0 }
        }
        return RemoteActionReceipt(host: try reads(enrollment).board.host, request: request.id, result: .pending)
    }
}

/// A keychain stand-in whose writes can be made to fail, as a locked or unavailable keychain does.
private final class Vault: CredentialStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    var refuses = false
    func read() -> Data? { lock.withLock { data } }
    func write(_ value: Data) throws {
        try lock.withLock {
            if refuses { throw RemoteFailure.storage }
            data = value
        }
    }
    var client: UUID? { read().flatMap { try? JSONDecoder().decode(Enrollment.self, from: $0) }?.client }
}

/// The pause hook: each pause waits until the test lets the watch take its next read.
private actor Ticker {
    private var waiting: CheckedContinuation<Void, Never>?
    private(set) var pauses = 0
    func pause() async {
        pauses += 1
        await withCheckedContinuation { waiting = $0 }
    }
    func tick() { waiting?.resume(); waiting = nil }
}

/// Waits for what a task does, until the test's time limit cancels the wait (B-35).
@MainActor private func eventually(_ condition: @MainActor () async -> Bool) async {
    try? await pollUntil(every: .milliseconds(2)) { await condition() }
}

@MainActor private func connected(_ hosts: Hosts, vault: Vault = Vault(), ticker: Ticker? = nil) async throws -> RemoteMode {
    let mode = RemoteMode(storage: vault, client: hosts, reader: hosts, pause: {
        if let ticker { await ticker.pause() } else { throw CancellationError() }
    })
    await mode.connect(code: try code(port: Port.studio))
    await mode.refresh()
    #expect(mode.state == .fresh && mode.host == "Studio")
    return mode
}

/// Where a person was on the active host: what Cancel must give back unchanged.
private struct Place: Equatable {
    let host: String?
    let destination: RemoteDestination
    let shown: RemoteDestination
    let review: String?
    let poll: UUID?
    let status: RemoteText
    let rows: [String]
    let dispatches: [String: BoardDispatch.Outcome]
    let stored: UUID?

    @MainActor init(_ mode: RemoteMode, _ vault: Vault) {
        host = mode.host
        destination = mode.destination
        shown = mode.shown
        review = mode.selectedItem
        poll = mode.pollID
        status = mode.status
        rows = mode.board?.rows.map(\.id) ?? []
        dispatches = mode.boardDispatches.mapValues(\.outcome)
        stored = vault.client
    }
}

/// The in-process service as a Studio on loopback with its real TLS identity, as a client meets one.
private struct LoopbackStudio {
    let folder: URL
    let service: RunService
    let vault: MemoryStorage
    var listener: RemoteListener
    let address: StudioAddress

    static func make(_ name: String) async throws -> LoopbackStudio {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-164-\(UUID().uuidString)", isDirectory: true)
        let service = RunService(
            folder: folder.appendingPathComponent("store"), clock: ManualClock(), home: folder.appendingPathComponent("home"),
            processRunner: FakeProcessRunner { _ in .exits(64) })
        await service.start()
        let vault = MemoryStorage()
        let listener = RemoteListener(service: service, storage: vault)
        // The kernel picks a port nothing holds (B-17); another socket can still take it first.
        // The third port is waited on until the test's limit (B-35).
        for attempt in 1...3 {
            let address = StudioAddress(ip: "127.0.0.1", port: LoopbackPort.free())
            _ = try await listener.administer(.enable(address, name))
            let studio = LoopbackStudio(folder: folder, service: service, vault: vault, listener: listener, address: address)
            if attempt == 3 { try await studio.waitUntilReady() } else if try await !studio.readySoon() { continue }
            return studio
        }
        throw RemoteFailure.unavailable
    }
    /// Whether the listener is ready within about three seconds. A port another socket took never
    /// is, so a false answer only moves `make` to another port; it fails nothing.
    func readySoon() async throws -> Bool {
        for _ in 0..<150 {
            if try await listener.administer(.status).ready { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        return false
    }
    /// Returns once the listener is ready, bounded by the test's time limit (B-35).
    func waitUntilReady() async throws {
        try await pollUntil { try await listener.administer(.status).ready }
    }
    func enroll() async throws -> Enrollment { try #require(try await listener.administer(.enroll).invitation) }
    func revoke(_ client: UUID) async throws { _ = try await listener.administer(.revoke(client)) }
    func drop() async { await listener.shutdown() }
    mutating func restore() async throws {
        listener = RemoteListener(service: service, storage: vault)
        try await listener.start()
        try await waitUntilReady()
    }
    func close() async {
        await listener.shutdown()
        await service.stop()
        try? FileManager.default.removeItem(at: folder)
    }
}

// Its waits poll until the condition holds, bounded by this limit rather than a count of polls
// that a loaded machine spends first (B-35). The limit only stops a condition that never comes.
@MainActor @Suite(.timeLimit(.minutes(5))) struct Polish164Tests {
    // MARK: Cancel keeps the place

    @Test func cancelEscapeAndBackKeepTheSamePlaceRequestsAndReadsWithoutReconnecting() async throws {
        let hosts = Hosts(try polish())
        let vault = Vault()
        let mode = try await connected(hosts, vault: vault)
        // A review open on B-64, with a Dispatch sent whose answer has not come back.
        mode.destination = .projects
        mode.selectedItem = "B-64"
        let row = try #require(mode.board?.rows.first { $0.id == "B-64" })
        await hosts.hold(action: true)
        mode.dispatchControl(for: row).act()
        await eventually { await hosts.actionHeld }
        #expect(mode.boardDispatches["B-64"]?.outcome == .pending && mode.openRequests == 1)
        let before = Place(mode, vault)
        let connects = await hosts.connects[Port.studio]

        // Cancel, Escape and Back to the host all close the chooser through the same call.
        for round in 1...3 {
            mode.beginHostChange()
            #expect(mode.hostChange == .choosing)
            // Behind the chooser the host keeps refreshing, and nothing of the place moves.
            let reads = await hosts.boardReads[Port.studio] ?? 0
            await mode.refresh()
            #expect(await hosts.boardReads[Port.studio] == reads + 1, "round \(round)")
            #expect(Place(mode, vault) == before && mode.canDispatch, "round \(round)")
            mode.cancelHostChange()
            #expect(mode.hostChange == nil && Place(mode, vault) == before, "round \(round)")
        }
        #expect(await hosts.connects[Port.studio] == connects, "nothing reconnects")
        #expect(await hosts.connects[Port.mini] == nil)

        // The open request is still this host's and settles from its own answer.
        await hosts.releaseAction()
        await eventually { mode.boardDispatches["B-64"]?.outcome == .unknown }
        #expect(await hosts.sent[Port.studio]?.count == 1)

        // A read under way when the chooser opens and closes still lands, from the same host.
        await hosts.hold(read: true)
        let reading = Task { await mode.refresh() }
        await eventually { await hosts.readHeld }
        mode.beginHostChange()
        mode.cancelHostChange()
        let earlier = try #require(mode.updated)
        await hosts.releaseRead()
        await reading.value
        let landed = try #require(mode.updated)
        #expect(mode.state == .fresh && mode.host == "Studio" && landed >= earlier)
        #expect(mode.selectedItem == "B-64")
    }

    // MARK: A failed replacement stays recoverable

    @Test(arguments: [HostChange.Failure.malformed, .refused, .offline, .untrusted, .incompatible, .invalidAddress,
                      .unsavable])
    func aFailedReplacementOffersRetryAndReturnWithTheStoredIdentityKept(_ failure: HostChange.Failure) async throws {
        let hosts = Hosts(try polish())
        let vault = Vault()
        let mode = try await connected(hosts, vault: vault)
        mode.destination = .sessions
        mode.selectedItem = "S-642"
        let before = Place(mode, vault)
        let candidate: String = switch failure {
        case .malformed: "not a pairing code"
        case .refused: try code(port: Port.refused)
        case .offline: try code(port: Port.offline)
        case .untrusted: try code(port: Port.untrusted)
        case .incompatible: try code(port: Port.incompatible)
        case .invalidAddress: try enrollment(port: 7482, ip: "8.8.8.8").code()
        case .unsavable: try code(port: Port.mini)
        }
        vault.refuses = failure == .unsavable

        mode.beginHostChange()
        await mode.changeHost(code: candidate)
        #expect(mode.hostChange == .failed(failure))
        #expect(Place(mode, vault) == before, "the active host, its place and the stored identity are kept")
        await mode.refresh()
        #expect(mode.state == .fresh && mode.host == "Studio")
        // Retry checks the same code again and fails the same way; Return closes on the same place.
        await mode.retryHostChange()
        #expect(mode.hostChange == .failed(failure) && Place(mode, vault) == before)
        mode.cancelHostChange()
        #expect(mode.hostChange == nil && Place(mode, vault) == before)
        // Retry after Return has nothing to check.
        await mode.retryHostChange()
        #expect(mode.hostChange == nil)
    }

    @Test func retryAfterTheNewHostComesBackSwitches() async throws {
        let hosts = Hosts(try polish())
        let vault = Vault()
        let mode = try await connected(hosts, vault: vault)
        await hosts.setMini(offline: true)
        mode.beginHostChange()
        let mini = try code(port: Port.mini)
        await mode.changeHost(code: mini)
        #expect(mode.hostChange == .failed(.offline) && mode.host == "Studio")
        await hosts.setMini(offline: false)
        await mode.retryHostChange()
        let saved = try Enrollment(code: mini).client
        #expect(mode.hostChange == nil && mode.host == "Mini" && vault.client == saved)
    }

    @Test func aLateReplyAfterCancelChangesNothing() async throws {
        let hosts = Hosts(try polish())
        let vault = Vault()
        let mode = try await connected(hosts, vault: vault)
        mode.selectedItem = "S-643"
        let before = Place(mode, vault)
        await hosts.hold(connect: true)
        mode.beginHostChange()
        let checking = Task { await mode.changeHost(code: try code(port: Port.mini)) }
        await eventually { await hosts.connectHeld }
        #expect(mode.hostChange == .checking && Place(mode, vault) == before)
        mode.cancelHostChange()
        await hosts.releaseConnect()
        try await checking.value
        #expect(mode.hostChange == nil && Place(mode, vault) == before, "Mini's late acceptance is ignored")

        // A late failure after Cancel opens nothing either.
        await hosts.setMini(offline: true)
        await hosts.hold(connect: true)
        mode.beginHostChange()
        let failing = Task { await mode.changeHost(code: try code(port: Port.mini)) }
        await eventually { await hosts.connectHeld }
        mode.cancelHostChange()
        await hosts.releaseConnect()
        try await failing.value
        #expect(mode.hostChange == nil && Place(mode, vault) == before)
    }

    // MARK: Only a validated, saved replacement switches

    @Test func aSavedReplacementClearsTheOldHostAndStartsOneNewWatch() async throws {
        let hosts = Hosts(try polish())
        let vault = Vault()
        let ticker = Ticker()
        let mode = try await connected(hosts, vault: vault, ticker: ticker)
        mode.destination = .sessions
        mode.selectedItem = "B-64"
        let row = try #require(mode.board?.rows.first { $0.id == "B-64" })
        await hosts.hold(action: true)
        mode.dispatchControl(for: row).act()
        await eventually { await hosts.actionHeld }
        let old = try #require(mode.pollID)

        // The Studio's watch runs: one read, then its pause.
        let studioReads = await hosts.boardReads[Port.studio] ?? 0
        let studioWatch = Task { await mode.watch() }
        await eventually { await ticker.pauses == 1 }
        #expect(await hosts.boardReads[Port.studio] == studioReads + 1)
        // A Studio read is under way when the switch is saved.
        await hosts.hold(read: true)
        let late = Task { await mode.refresh() }
        await eventually { await hosts.readHeld }

        mode.beginHostChange()
        let mini = try code(port: Port.mini)
        await mode.changeHost(code: mini)
        // Saved, then the old host's data, review and open request are cleared before anything new shows.
        #expect(mode.hostChange == nil && mode.host == "Mini" && mode.status == .connected)
        let saved = try Enrollment(code: mini).client
        #expect(vault.client == saved && mode.pollID != old)
        #expect(mode.board == nil && mode.sessions == nil && mode.accounts == nil && mode.destinations == [.settings])
        #expect(mode.selectedItem == nil && mode.destination == .projects && mode.boardDispatches.isEmpty)
        #expect(mode.openRequests == 0)

        // The old read lands late and is dropped: no Studio rows under Mini.
        await hosts.releaseRead()
        await late.value
        #expect(mode.board == nil && mode.host == "Mini")
        // The Studio's watch ends at its next turn, without another Studio read.
        await ticker.tick()
        await studioWatch.value
        #expect(await hosts.boardReads[Port.studio] == studioReads + 2, "only the read already under way")

        // One new watch reads Mini.
        let miniWatch = Task { await mode.watch() }
        await eventually { await ticker.pauses == 2 }
        #expect(await hosts.boardReads[Port.mini] == 1 && mode.host == "Mini" && mode.board?.host.name == "Mini")
        #expect(mode.state == .empty && mode.destinations.contains(.projects))
        miniWatch.cancel()
        await ticker.tick()
        await miniWatch.value

        // The Studio's open request is never replayed to Mini, and its late answer changes nothing.
        await hosts.releaseAction()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await hosts.sent[Port.mini] == nil && mode.boardDispatches.isEmpty)
        #expect(await hosts.sent[Port.studio]?.count == 1)
    }

    @Test func pairingFromSettingsWhileConnectedGoesThroughTheSameCheck() async throws {
        let hosts = Hosts(try polish())
        let vault = Vault()
        let mode = try await connected(hosts, vault: vault)
        #expect(mode.paired)
        // Without a host the code pairs directly, as before; with one, a refusal keeps it.
        let fresh = RemoteMode(storage: Vault(), client: hosts, reader: hosts)
        #expect(!fresh.paired)
        mode.beginHostChange()
        await mode.changeHost(code: try code(port: Port.refused))
        #expect(mode.hostChange == .failed(.refused) && mode.host == "Studio" && mode.board != nil)
    }

    // MARK: Two real hosts

    @Test func cancelFailReturnAndSwitchBetweenTwoLoopbackStudios() async throws {
        var mini = try await LoopbackStudio.make("Mini")
        let studio = try await LoopbackStudio.make("Studio")
        defer { Task { [studio, mini] in await studio.close(); await mini.close() } }
        let vault = Vault()
        let mode = RemoteMode(storage: vault, client: StudioClient(), reader: StudioClient(),
                              pause: { throw CancellationError() })
        let first = try await studio.enroll()
        await mode.connect(code: try first.code())
        await mode.refresh()
        #expect(mode.state == .fresh && mode.host == "Studio")

        // Open and cancel: the next read is a real one from the same host.
        mode.beginHostChange()
        mode.cancelHostChange()
        let stamp = try #require(mode.updated)
        try await Task.sleep(for: .milliseconds(5))
        await mode.refresh()
        let read = try #require(mode.updated)
        #expect(mode.state == .fresh && mode.host == "Studio" && read > stamp)

        // A revoked code is refused by Mini; then Mini goes offline. Each time Studio stays.
        let revoked = try await mini.enroll()
        try await mini.revoke(revoked.client)
        mode.beginHostChange()
        await mode.changeHost(code: try revoked.code())
        #expect(mode.hostChange == .failed(.refused) && vault.client == first.client)
        let second = try await mini.enroll()
        await mini.drop()
        await mode.changeHost(code: try second.code())
        #expect(mode.hostChange == .failed(.offline) && vault.client == first.client)
        await mode.refresh()
        #expect(mode.state == .fresh && mode.host == "Studio")

        // Mini returns: Retry switches, and the next read comes from Mini alone.
        try await mini.restore()
        await mode.retryHostChange()
        #expect(mode.hostChange == nil && mode.host == "Mini" && vault.client == second.client && mode.board == nil)
        await mode.refresh()
        #expect(mode.state == .fresh && mode.board?.host.name == "Mini")
    }

    // MARK: Languages

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyChooserLabelReadsInEachLanguageWithItsCounts(locale: String) throws {
        let remote = try remoteLocalisation(locale)
        let language = Locale(identifier: locale)
        for key in PolishClientsText.keys {
            let value = PolishClientsText.text(key, bundle: remote)
            #expect(value != key && !value.isEmpty, "\(locale): \(key)")
        }
        // Each failure says its own reason.
        let reasons = HostChange.Failure.allCases.map { $0.text(remote) }
        #expect(Set(reasons).count == reasons.count, "\(locale): \(reasons)")
        // The saved pairing and a new code are labelled apart, and apart from Change host.
        let ways = ["polish.clients.reconnectSaved", "polish.clients.connectCode"].map { PolishClientsText.text($0, bundle: remote) }
            + [RemoteText.changeHost.text(remote)]
        #expect(Set(ways).count == 3, "\(locale): \(ways)")
        // Retry, Cancel and Return read apart; Return and the host lines name the host.
        let back = PolishClientsText.back("Studio", bundle: remote)
        #expect(back.contains("Studio") && back != PolishClientsText.text("polish.clients.cancel", bundle: remote))
        #expect(PolishClientsText.back(nil, bundle: remote) == PolishClientsText.text("polish.clients.cancel", bundle: remote))
        #expect(PolishClientsText.text("polish.clients.retry", bundle: remote)
            != PolishClientsText.text("polish.clients.retry.label", bundle: remote))
        let lines = [back, PolishClientsText.current("Studio", bundle: remote), PolishClientsText.kept("Studio", bundle: remote)]
        for line in lines { #expect(line.contains("Studio") && !line.contains("%@"), "\(locale): \(line)") }
        #expect(!PolishClientsText.current(nil, bundle: remote).contains("%@"))
        // Zero, one and many open requests read apart, the zero form without a numeral.
        let open = [0, 1, 3].map { PolishClientsText.open($0, bundle: remote, locale: language) }
        #expect(Set(open).count == 3 && !open[0].contains("0") && open[1].contains("1") && open[2].contains("3"),
                "\(locale): \(open)")
        for line in open { #expect(!line.contains("%lld") && !line.contains("%#@"), "\(locale): \(line)") }
    }

    // MARK: Captures

    @Test func everyChooserStateIsRegisteredAndDrawsApartInLightAndDark() throws {
        let state = try polish()
        let names = Set(ViewCatalog.entries.map(\.name))
        var drawn: [[UInt8]] = []
        for (name, size) in Polish164.captures {
            #expect(names.contains(name), "\(name)")
            for appearance in [CaptureAppearance.light, .dark] {
                let bitmap = try #require(Capture.render(view: name, snapshot: state, appearance: appearance, size: size),
                                          "\(name)")
                drawn.append(bitmap.pixels)
            }
        }
        #expect(drawn.count == Polish164.captures.count * 2)
        #expect(Set(drawn).count == drawn.count, "every state and appearance draws apart")
        // The chooser opens over the review it leaves untouched, with the open request counted.
        #expect(Polish164.review == "B-64" && Polish164.open(.choosing) == 1)
        #expect(Polish164.change(.failed) == .failed(.offline) && Polish164.change(.checking) == .checking)
    }
}
