import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-157.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// The remote package's own tables, where both clients' sidebar and connection strings live.
private func remoteLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// A code for the fixture host at `port`: each port is another host.
private func code(port: UInt16 = 7482) throws -> String {
    try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: port), pin: Data(repeating: 1, count: 32),
                   client: UUID(), secret: Data(repeating: 2, count: 32)).code()
}

/// Two hosts behind one fake connection, told apart by the enrollment's port. Port 7482 is
/// "Studio", serving the fixture through the Studio's own projections; 7483 is "Mini" with an
/// empty queue. Each read can be made to fail, and a pause or resume is answered as pending, so
/// its outcome stays open on the client.
private actor Hosts: StudioConnecting, StudioBoardReading, StudioSessionsReading, StudioAccountsReading, StudioActing {
    let snapshot: CroisquesseinSnapshot
    var failure: RemoteFailure?
    private(set) var boardReads = 0

    init(_ snapshot: CroisquesseinSnapshot) { self.snapshot = snapshot }

    func fail(_ failure: RemoteFailure?) { self.failure = failure }

    private func reads(_ enrollment: Enrollment) throws
        -> (board: RemoteBoardState, sessions: RemoteSessionsState, accounts: RemoteAccountsState) {
        if let failure { throw failure }
        guard enrollment.address.port == 7483 else {
            return (RemoteBoardState(snapshot: snapshot, host: Workspace157.host),
                    RemoteSessionsState(snapshot: snapshot, host: Workspace157.host),
                    RemoteAccountsState(snapshot: snapshot, host: Workspace157.host))
        }
        var empty = snapshot
        empty.queue.items = []
        empty.sessions.sessions = []
        let mini = StudioIdentity(version: StudioClient.version, name: "Mini")
        return (RemoteBoardState(snapshot: empty, host: mini), RemoteSessionsState(snapshot: empty, host: mini),
                RemoteAccountsState(snapshot: empty, host: mini))
    }

    func connect(_ enrollment: Enrollment) throws -> StudioIdentity { try reads(enrollment).board.host }
    func board(_ enrollment: Enrollment) throws -> RemoteBoardState {
        boardReads += 1
        return try reads(enrollment).board
    }
    func sessions(_ enrollment: Enrollment) throws -> RemoteSessionsState { try reads(enrollment).sessions }
    func accounts(_ enrollment: Enrollment) throws -> RemoteAccountsState { try reads(enrollment).accounts }
    func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) throws -> RemoteActionReceipt {
        RemoteActionReceipt(host: try reads(enrollment).board.host, request: request.id, result: .pending)
    }
}

@MainActor private func client(_ hosts: Hosts, pause: @escaping () async throws -> Void = { throw CancellationError() })
    -> RemoteMode {
    RemoteMode(storage: MemoryStorage(), client: hosts, reader: hosts, pause: pause)
}

/// The in-process service as a Studio, listening on loopback with its real TLS identity, the way
/// a client meets one: enable, enroll, revoke and restart are its local Connected devices.
private struct LoopbackStudio {
    let folder: URL
    let service: RunService
    let vault: MemoryStorage
    var listener: RemoteListener

    static func make() async throws -> LoopbackStudio {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-157-\(UUID().uuidString)", isDirectory: true)
        let service = RunService(
            folder: folder.appendingPathComponent("store"), clock: ManualClock(), home: folder.appendingPathComponent("home"),
            processRunner: FakeProcessRunner { _ in .exits(64) })
        await service.start()
        let vault = MemoryStorage()
        let studio = LoopbackStudio(folder: folder, service: service, vault: vault,
                                    listener: RemoteListener(service: service, storage: vault))
        // The kernel picks a port nothing holds (B-17); another socket can still take it first.
        // The third port is waited on until the test's limit (B-35).
        for attempt in 1...3 {
            _ = try await studio.listener.administer(.enable(StudioAddress(ip: "127.0.0.1", port: LoopbackPort.free()), "Studio"))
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

    /// The link drops: the listener goes, as when the Studio leaves the network.
    func drop() async { await listener.shutdown() }

    /// The link returns on the same address, with the same identity and enrolled clients.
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
@MainActor @Suite(.timeLimit(.minutes(5))) struct Workspace157Tests {
    // MARK: Only permitted destinations

    @Test func bothClientsOfferOnlyWhatTheSelectedHostPermits() throws {
        let read = Workspace157.reads(try workspace())
        #expect(RemoteDestination.permitted(board: nil, sessions: read.sessions, accounts: read.accounts) == [.settings])
        #expect(RemoteDestination.permitted(board: read.board, sessions: nil, accounts: nil) == [.projects, .settings])
        #expect(RemoteDestination.permitted(board: read.board, sessions: read.sessions, accounts: nil)
            == [.projects, .sessions, .settings])
        let all = RemoteDestination.permitted(board: read.board, sessions: read.sessions, accounts: read.accounts)
        #expect(all == [.projects, .sessions, .accounts, .settings])
        // A destination the host does not permit falls back, never to an empty window.
        #expect(RemoteDestination.accounts.shown(in: [.projects, .settings]) == .projects)
        #expect(RemoteDestination.sessions.shown(in: [.settings]) == .settings)
        #expect(RemoteDestination.sessions.shown(in: all) == .sessions)
        // Settings reads nothing from the host; the rest each read their own view.
        #expect(all.map(\.pane) == [.board, .sessions, .accounts, nil])
        // Nothing local crosses: the client's sidebar has no Overview, Inbox, Decisions, Activity,
        // Metrics or Configuration, and says how many views stay on the Studio.
        let english = try remoteLocalisation("en")
        #expect(Set(all.map { $0.title(english) }) == ["Projects", "Sessions", "Accounts", "Settings"])
        #expect(ClientText.scope(all, bundle: english, locale: Locale(identifier: "en"))[1] == "6 views stay on the Studio")
        #expect(ClientText.scope([.settings], bundle: english, locale: Locale(identifier: "en"))[1]
            == "9 views stay on the Studio")
    }

    @Test func theLabelledSidebarCollapsesOnIPad() {
        // Landscape at full width keeps the labelled sidebar beside the detail, before and after a choice.
        #expect(PadSidebar.visibility(width: 1194, chosen: false) == .all)
        #expect(PadSidebar.visibility(width: 1194, chosen: true) == .all)
        // Portrait, Split View or Slide Over: the system decides at first, and a choice collapses it.
        #expect(PadSidebar.visibility(width: 834, chosen: false) == .automatic)
        #expect(PadSidebar.visibility(width: 834, chosen: true) == .detailOnly)
        #expect(PadSidebar.visibility(width: 375, chosen: true) == .detailOnly)
        #expect(PadSidebar.visibility(width: PadSidebar.sideBySide - 1, chosen: true) == .detailOnly)
    }

    // MARK: Changing host

    @Test func changingHostClearsTheOldSnapshotSelectionsAndPendingControls() async throws {
        let hosts = Hosts(try workspace())
        let mode = client(hosts)
        await mode.connect(code: try code())
        await mode.refresh()
        #expect(mode.host == "Studio" && mode.board?.rows.count == 4 && mode.state == .fresh)
        #expect(mode.destinations == [.projects, .sessions, .accounts, .settings])

        // A card selected, Sessions chosen and a pause whose outcome is still open.
        mode.selectedItem = "S-71"
        mode.destination = .sessions
        let card = try #require(mode.accounts?.accounts.first { !$0.paused })
        await mode.setPaused(card.provider, paused: true)
        #expect(mode.accountActions[card.provider]?.outcome == .unknown)
        #expect(mode.shown == .sessions)

        // Another host's code: nothing of the first survives, even before the new host is read.
        await mode.connect(code: try code(port: 7483))
        #expect(mode.host == "Mini" && mode.status == .connected)
        #expect(mode.board == nil && mode.sessions == nil && mode.accounts == nil)
        #expect(mode.selectedItem == nil && mode.destination == .projects && mode.shown == .settings)
        #expect(mode.accountActions.isEmpty && mode.sessionStops.isEmpty && mode.boardDispatches.isEmpty)
        #expect(mode.destinations == [.settings])
        await mode.refresh()
        #expect(mode.board?.host.name == "Mini" && mode.board?.rows.isEmpty == true && mode.state == .empty)
        #expect(mode.shown == .projects)

        // Change host alone, from Settings: the same clearing, and only Settings is left.
        mode.selectedItem = "S-1"
        mode.disconnect()
        #expect(mode.board == nil && mode.selectedItem == nil && mode.host == nil && mode.state == .never)
        #expect(mode.destinations == [.settings])
    }

    // MARK: Refresh policy

    @Test func theBackgroundReadsNothingAndAReturnReadsAtOnce() async throws {
        let hosts = Hosts(try workspace())
        // Nothing to read without a host, whatever the scene.
        let unpaired = client(hosts)
        await unpaired.scene(active: true)
        #expect(await hosts.boardReads == 0)

        let mode = client(hosts)
        await mode.connect(code: try code())
        await mode.scene(active: false)
        #expect(await hosts.boardReads == 0, "a client in the background stops polling")
        await mode.scene(active: true)
        #expect(await hosts.boardReads == 1, "its return reads at once")
        #expect(mode.state == .fresh)

        // Polling while active; backgrounding cancels the loop and keeps the last success shown.
        let polling = client(hosts) { try await Task.sleep(for: .seconds(60)) }
        await polling.connect(code: try code())
        let before = await hosts.boardReads
        let foreground = Task { await polling.scene(active: true) }
        // The first read completes before the pause, which the background then cancels.
        while polling.board == nil { await Task.yield() }
        foreground.cancel()
        await foreground.value
        let after = await hosts.boardReads
        #expect(after == before + 1)
        await polling.scene(active: false)
        #expect(await hosts.boardReads == after)
        #expect(polling.board?.rows.count == 4 && polling.state == .fresh)
    }

    @Test func aDroppedLinkKeepsTheLastSuccessVisibleWithoutActions() async throws {
        let hosts = Hosts(try workspace())
        let mode = client(hosts)
        await mode.connect(code: try code())
        await mode.refresh()
        let card = try #require(mode.accounts?.accounts.first)
        let accounts = try #require(mode.accounts)
        let capacity = try #require(RemoteAccountsViewModel(remote: accounts).cards.first)
        let row = try #require(mode.board?.rows.first)
        #expect(mode.canAct && mode.canStop && mode.control(for: capacity).enabled)
        let updated = mode.updated

        await hosts.fail(.unavailable)
        await mode.refresh()
        #expect(mode.status == .stale && mode.state == .stale)
        // The last success stays, with every destination it permitted…
        #expect(mode.board?.rows.count == 4 && mode.accounts?.accounts.first == card && mode.updated == updated)
        #expect(mode.destinations == [.projects, .sessions, .accounts, .settings])
        // …and no action is offered on it.
        #expect(!mode.canAct && !mode.canStop && !mode.canDispatch)
        #expect(!mode.control(for: capacity).enabled && !mode.dispatchControl(for: row).enabled)

        // A fresh authenticated read turns the controls back on.
        await hosts.fail(nil)
        await mode.refresh()
        #expect(mode.state == .fresh && mode.canAct && mode.control(for: capacity).enabled)
    }

    // MARK: Trust and distinct states

    @Test(arguments: [RemoteFailure.untrusted, .refused])
    func trustLossOrRefusalClearsTheData(_ failure: RemoteFailure) async throws {
        let hosts = Hosts(try workspace())
        let mode = client(hosts)
        await mode.connect(code: try code())
        await mode.refresh()
        mode.selectedItem = "S-72"
        mode.destination = .accounts
        #expect(mode.board != nil)

        await hosts.fail(failure)
        await mode.refresh()
        #expect(mode.state == (failure == .untrusted ? .untrusted : .refused))
        #expect(mode.board == nil && mode.sessions == nil && mode.accounts == nil && mode.host == nil)
        #expect(mode.selectedItem == nil && mode.updated == nil)
        #expect(mode.destinations == [.settings] && mode.shown == .settings)
        #expect(!mode.state.showsData && !mode.state.offersReconnect)
    }

    @Test func incompatibleNeverConnectedAndFreshEmptyReadApart() async throws {
        let english = try remoteLocalisation("en")
        let never = client(Hosts(try workspace()))
        #expect(never.state == .never && never.destinations == [.settings])

        let old = Hosts(try workspace())
        await old.fail(.incompatible)
        let incompatible = client(old)
        await incompatible.connect(code: try code())
        #expect(incompatible.state == .incompatible && incompatible.board == nil)

        let empty = client(Hosts(try workspace()))
        await empty.connect(code: try code(port: 7483))
        await empty.refresh()
        #expect(empty.state == .empty && empty.destinations.contains(.projects))

        let states = [never.state, incompatible.state, empty.state]
        #expect(Set(states.map { $0.text(english) }).count == 3)
        #expect(states.map(\.showsData) == [false, false, true])
        #expect(Set(states.map(\.symbol)).count == 3)
        // A failed Board read is not an empty one.
        var failed = Workspace157.reads(try workspace(), empty: true).board
        #expect(ClientState(status: .connected, board: failed) == .empty)
        failed = RemoteBoardState(host: failed.host, rows: [], now: failed.now, configured: true, readAt: failed.readAt,
                                  failedAt: failed.now)
        #expect(ClientState(status: .connected, board: failed) == .fresh)
    }

    @Test func remoteModeStartsNoLocalAgent() throws {
        let suite = "croisquessein-157-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!MacMode.isRemote(defaults))
        defaults.set(true, forKey: MacMode.key)
        #expect(MacMode.isRemote(defaults))
        var launches = 0
        #expect(MacMode.local(remote: MacMode.isRemote(defaults)) { launches += 1 } == nil)
        #expect(launches == 0, "no service, menu model or login item in remote mode")
        #expect(MacMode.client(remote: true) != nil && MacMode.client(remote: false) == nil)
    }

    // MARK: A real host

    @Test func pairDisconnectReconnectAndRevokeAgainstALoopbackStudio() async throws {
        var studio = try await LoopbackStudio.make()
        defer { Task { [studio] in await studio.close() } }

        // Pair: the host enrolls a client, whose code the client pastes.
        let enrollment = try await studio.enroll()
        let mode = RemoteMode(storage: MemoryStorage(), client: StudioClient(), reader: StudioClient(),
                              pause: { throw CancellationError() })
        await mode.connect(code: try enrollment.code())
        await mode.refresh()
        #expect(mode.state == .fresh && mode.host == "Studio")
        #expect(mode.destinations == [.projects, .sessions, .accounts, .settings])

        // Disconnect: the link drops, the last read stays without actions.
        await studio.drop()
        await mode.refresh()
        #expect(mode.state == .stale && mode.board != nil && !mode.canAct)

        // Reconnect: the link returns, and Settings' Reconnect uses the saved enrollment.
        try await studio.restore()
        await mode.connect(code: "")
        await mode.refresh()
        #expect(mode.state == .fresh && mode.canAct)

        // Revoke from the host's Connected devices: the next read is refused and clears the data.
        let status = try await studio.listener.administer(.revoke(enrollment.client))
        #expect(status.clients.isEmpty)
        await mode.refresh()
        #expect(mode.state == .refused && mode.board == nil && mode.destinations == [.settings])
    }

    // MARK: Languages

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyLabelReadsInEachLanguageWithItsCounts(locale: String) throws {
        let remote = try remoteLocalisation(locale)
        let mac = try localisation(locale)
        let language = Locale(identifier: locale)
        for key in ClientText.keys {
            let value = ClientText.text(key, bundle: remote)
            #expect(value != key && !value.isEmpty, "\(locale): \(key)")
        }
        for key in WorkspaceStrings.devicesKeys {
            let value = WorkspaceStrings.text(key, bundle: mac)
            #expect(value != key && !value.isEmpty, "\(locale): \(key)")
        }
        // The sidebar's labels, which are also the rows' spoken names, each read apart.
        let titles = RemoteDestination.allCases.map { $0.title(remote) }
        #expect(Set(titles).count == titles.count, "\(locale): \(titles)")
        // Every connection state in its own words.
        let states = ClientState.allCases.map { $0.text(remote) }
        #expect(Set(states).count == states.count, "\(locale): \(states)")
        // The host's spoken name carries the name.
        #expect(ClientText.host("Studio", bundle: remote).contains("Studio") && !ClientText.host("Studio", bundle: remote).contains("%@"))

        // Zero, one and many views kept on the Studio, and enrolled devices, read apart.
        let kept = [0, 1, 6].map { ClientText.kept($0, bundle: remote, locale: language) }
        #expect(Set(kept).count == 3 && !kept[0].contains("0") && kept[2].contains("6"), "\(locale): \(kept)")
        let devices = [0, 1, 3].map { WorkspaceStrings.devices($0, bundle: mac, locale: language) }
        #expect(Set(devices).count == 3 && !devices[0].contains("0") && devices[2].contains("3"), "\(locale): \(devices)")
        for line in kept + devices + [ClientText.text("client.scope", bundle: remote)] {
            #expect(!line.contains("%lld") && !line.contains("%#@"), "\(locale): \(line)")
        }
    }

    // MARK: Captures

    @Test func everyStateIsRegisteredAndDrawsApartInLightAndDark() throws {
        let state = try workspace()
        let mac = ["workspace-157", "workspace-157-stale", "workspace-157-settings", "workspace-157-never",
                   "workspace-157-empty", "workspace-157-incompatible", "workspace-157-refused", "workspace-157-host"]
        let pad = ["workspace-157-pad", "workspace-157-pad-collapsed", "workspace-157-pad-settings"]
        let names = Set(ViewCatalog.entries.map(\.name))
        var drawn: [[UInt8]] = []
        for name in mac + pad {
            #expect(names.contains(name), "\(name)")
            for appearance in [CaptureAppearance.light, .dark] {
                let size = pad.contains(name) ? CGSize(width: 1194, height: 834) : Renderer.defaultSize
                let bitmap = try #require(Capture.render(view: name, snapshot: state, appearance: appearance, size: size),
                                          "\(name)")
                drawn.append(bitmap.pixels)
            }
        }
        #expect(Set(drawn).count == drawn.count, "every state and appearance draws apart")

        // What each capture holds: the stale one keeps its reads with pause off, the cleared ones none.
        #expect(Workspace157.client(state, .stale).accounts != nil && Workspace157.client(state, .stale).status == .stale)
        for cleared in [Workspace157.Variant.never, .incompatible, .refused] {
            #expect(Workspace157.client(state, cleared).board == nil)
        }
        #expect(Workspace157.client(state, .empty).board?.rows.isEmpty == true)
        #expect(Workspace157.client(state, .fresh).board?.rows.count == 4)
    }
}
