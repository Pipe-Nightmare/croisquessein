import AppKit
import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

/// S-174's seed: the S-130 workspace, with rows in two projects.
private let workspaceState = Repository.fixture("state/workspace-130.json")
private let beta = "example/beta"

private func json(_ url: URL) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
}

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

/// workspace-130 with its queue's read replaced by `read` and no rows: a service that answered
/// with no queue command set, or with one set and not read yet.
private func variant(queueRead read: [String: Any]) throws -> CroisquesseinSnapshot {
    var root = try json(workspaceState)
    root["queue"] = ["items": [], "queueRead": read]
    for key in ["runControl", "hostedRun", "ledger"] { root.removeValue(forKey: key) }
    return try CroisquesseinSnapshot.decode(from: JSONSerialization.data(withJSONObject: root))
}

/// The committed capture seed: answered at workspace-130's moment, no queue command set.
private func noSource() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-174.json")))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// A service that is down until the test brings it up, then answers every snapshot with
/// `snapshot`. It records each request it is sent, so a test can see that nothing but reads went.
/// With `hold` set, a request waits until `release()` before it is answered: a delayed service.
private final class FlakyService: ServiceConnector, ServiceConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var isUp = false
    private var holding = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var sent: [ServiceRequest] = []
    let snapshot: CroisquesseinSnapshot

    init(_ snapshot: CroisquesseinSnapshot) { self.snapshot = snapshot }

    var up: Bool {
        get { lock.withLock { isUp } }
        set { lock.withLock { isUp = newValue } }
    }
    var hold: Bool {
        get { lock.withLock { holding } }
        set { lock.withLock { holding = newValue } }
    }
    var requests: [ServiceRequest] { lock.withLock { sent } }
    var waiting: Int { lock.withLock { waiters.count } }

    func release() {
        let released = lock.withLock {
            let all = waiters
            waiters.removeAll()
            holding = false
            return all
        }
        for waiter in released { waiter.resume() }
    }

    func connect() async throws -> any ServiceConnection {
        guard up else { throw ServiceConnectionError.launchFailed("the agent did not answer") }
        return self
    }

    func invalidate() {}

    func send(_ data: Data) async throws -> Data {
        let request = try ServiceWire.decode(ServiceRequest.self, from: data)
        lock.withLock { sent.append(request) }
        if hold { await withCheckedContinuation { waiter in lock.withLock { waiters.append(waiter) } } }
        guard up else { throw ServiceConnectionError.interrupted }
        switch request {
        case .snapshot: return try ServiceWire.encode(ServiceResponse.snapshot(snapshot))
        default: return try ServiceWire.encode(ServiceResponse.refused("unexpected request"))
        }
    }
}

/// A resizable AppKit window holding `view` as SwiftUI's window does under `.contentMinSize`.
/// Never ordered in, so nothing takes the pointer or the keyboard. The caller closes it.
@MainActor private final class Shell<V: View> {
    let window: NSWindow
    let host: NSHostingView<V>
    init(_ view: V, content size: CGSize) {
        host = NSHostingView(rootView: view)
        host.sizingOptions = [.minSize]
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(size)
        settle()
    }
    func settle() {
        for _ in 0..<5 {
            window.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        }
    }
    func close() { window.close() }
}

/// Waits for what a task does, until the test's time limit cancels the wait (B-35).
@MainActor private func eventually(_ condition: () -> Bool) async {
    try? await pollUntil(every: .milliseconds(10)) { condition() }
}

private let answered = WorkspaceStatus(host: "Studio", lastRefresh: Date(timeIntervalSince1970: 1_000))

// Its waits poll until the condition holds, bounded by this limit rather than a count of polls
// that a loaded machine spends first (B-35). The limit only stops a condition that never comes.
@MainActor @Suite(.timeLimit(.minutes(5))) struct Polish174Tests {
    // MARK: Restoring a valid destination

    @Test func aFreshLaunchOpensOverviewAndARestoredOneReturnsInPlace() {
        let store = MemoryStore()
        let fresh = Navigation()
        fresh.launch(host: "Studio", store: store)
        #expect(fresh.view == Navigation.overview && fresh.sidebarTag == Navigation.overview)
        // Leave Projects on beta at a row, then relaunch: the same place, not Overview.
        fresh.open(project: beta)
        fresh.item = "beta/B-26"
        let relaunched = Navigation()
        relaunched.launch(host: "Studio", store: store)
        #expect(relaunched.view == Navigation.projects && relaunched.project == beta && relaunched.item == "beta/B-26")
        // A window with no service behind it lands on Overview too.
        let fixed = Navigation()
        fixed.launch(host: nil, store: nil)
        #expect(fixed.view == Navigation.overview && fixed.host == nil && fixed.project == nil)
        // A notification that already chose a listed destination keeps it.
        let notified = Navigation(view: Navigation.inbox, item: "D-9")
        notified.launch(host: "Studio", store: store)
        #expect(notified.view == Navigation.inbox && notified.item == "D-9")
    }

    @Test func aLostOrObsoleteSelectionOpensOverviewEvenOnAnUpgrade() throws {
        // Memory as an older version wrote it: a destination since removed, and no newer keys.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("croisquessein-174-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("workspace-memory.json")
        let older = #"{"Studio":{"view":"timeline","project":"example/beta","pinned":[],"pinsCollapsed":false,"#
            + #""places":{"example/beta":{"tab":"queue","filters":[],"selection":"beta/B-26"}}}}"#
        try Data(older.utf8).write(to: url)
        let upgraded = Navigation()
        upgraded.launch(host: "Studio", store: FileWorkspaceMemoryStore(url: url))
        #expect(upgraded.view == Navigation.overview && upgraded.item == nil)
        // The project data stays: Overview still marks beta, and Continue returns to its row.
        #expect(upgraded.lastProject == beta)
        OverviewModel.open(.project(beta), in: upgraded)
        #expect(upgraded.view == Navigation.projects && upgraded.item == "beta/B-26")
        // The column board's old name opens Projects in place.
        let store = MemoryStore()
        store.hosts["Studio"] = WorkspaceMemory(view: Navigation.board, project: beta,
                                                places: [beta: ProjectPlace(selection: "beta/S-14")])
        let board = Navigation()
        board.launch(host: "Studio", store: store)
        #expect(board.view == Navigation.projects && board.item == "beta/S-14")
        // Every sidebar destination restores as itself; nothing else does.
        for name in ViewCatalog.mainViews.map(\.name) { #expect(Navigation.landing(for: name) == name) }
        #expect(Navigation.landing(for: nil) == Navigation.overview)
        #expect(Navigation.landing(for: "polish-175") == Navigation.overview, "a capture's name is no destination")
    }

    @Test func aWindowOpenedOnNothingShowsOverviewAndKeepsItsFrame() async throws {
        for size in [CGSize(width: 700, height: 450), CGSize(width: 1280, height: 800), CGSize(width: 1920, height: 1000)] {
            let navigation = Navigation()
            let shell = Shell(MainWindow(snapshot: try workspace(), navigation: navigation), content: size)
            defer { shell.close() }
            let chosen = shell.window.frame
            await eventually { navigation.view != nil }
            shell.settle()
            #expect(navigation.view == Navigation.overview, "\(size)")
            #expect(shell.window.frame == chosen, "\(size)")
        }
    }

    // MARK: A confirmed missing source

    @Test func onlyAnAnsweredServiceCanSayNoSourceIsSet() throws {
        let missing = try noSource()
        // Overview, Projects and no selection at all offer Connect a project once the service said so.
        for view in [nil, Navigation.overview, Navigation.projects] {
            #expect(MainWindow.recovery(for: view, status: answered, live: true, snapshot: missing) == .noSource)
        }
        // Other destinations draw themselves: their own empty states say what they lack.
        for view in ["accounts", Navigation.configuration, Navigation.settings, Navigation.sessions] {
            #expect(MainWindow.recovery(for: view, status: answered, live: true, snapshot: missing) == nil, "\(view)")
        }
        // An empty snapshot before any answer is not an answer: the window connects, it never claims absence.
        let waiting = WorkspaceStatus(host: "Studio", lastRefresh: nil)
        #expect(MainWindow.recovery(for: nil, status: waiting, live: true, snapshot: .empty) == .connecting)
        #expect(MainWindow.recovery(for: Navigation.projects, status: waiting, live: true, snapshot: .empty) == .connecting)
        // A stale reading, answered once and failing now, is a service problem, not a setup one.
        let stale = WorkspaceStatus(host: "Studio", lastRefresh: answered.lastRefresh, failure: "interrupted")
        #expect(MainWindow.recovery(for: Navigation.overview, status: stale, live: true, snapshot: missing) == nil)
        // A set command not read yet shows progress only; a populated workspace shows itself.
        let reading = try variant(queueRead: ["isSet": true])
        let state = try #require(MainWindow.recovery(for: Navigation.overview, status: answered, live: true, snapshot: reading))
        #expect(state == .readingSource && state.isProgress)
        #expect(MainWindow.recovery(for: Navigation.overview, status: answered, live: true, snapshot: try workspace()) == nil)
        // A failed read has its own message in Projects; it is not reported as a missing source.
        var failed = try variant(queueRead: ["isSet": true])
        failed.queue.queueRead = CommandRead(isSet: true, failure: CommandFailure(at: Date(), problem: .exited(2, stderr: "no")))
        #expect(MainWindow.recovery(for: Navigation.projects, status: answered, live: true, snapshot: failed) == nil)
    }

    @Test func connectAProjectOpensTheQueueCommandAndBackReturnsToOverview() throws {
        let navigation = Navigation()
        navigation.launch(host: nil, store: nil)
        navigation.follow(.queueCommand)
        #expect(navigation.view == Navigation.configuration && navigation.item == "work.queue")
        // Configuration resolves it to the queue command's own field in the work source block.
        let setup = ConfigSetupModel(config: try CroisquesseinSnapshot.decode(
            from: Data(contentsOf: Repository.fixture("state/workspace-155.json"))).config)
        #expect(setup.target(navigation.item) == .field("work.queue", block: ConfigSetupModel.workSourceAnchor))
        #expect(navigation.routeReturn?.caller.view == Navigation.overview)
        // Back is reversible: Overview again, and the route is gone.
        navigation.returnFromRoute()
        #expect(navigation.view == Navigation.overview && navigation.routeReturn == nil)
    }

    @Test func theIsolatedServiceWithNoSourceOffersConnectThenDrawsItsQueue() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-174-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let row = #"{"id":"S-7","title":"Item S-7","repository":"example/alpha","class":2,"version":"v1.0.0","#
            + #""lane":"LOOP","tier":1,"landing":"origin/master","brief":"SLICES.md","skill":"do-slice"}"#
        let runner = FakeProcessRunner { _ in .exits(0, lines: [#"{"format":1,"items":["# + row + "]}"]) }
        let service = RunService(folder: folder, clock: ManualClock(), home: folder, processRunner: runner)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()
        let model = MainWindowModel(client: client, clock: ManualClock())
        await model.reload()
        #expect(MainWindow.recovery(for: Navigation.overview, status: model.status, live: true, snapshot: model.snapshot) == .noSource)
        try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: "queue")))
        await service.liveState().settled()
        await model.reload()
        #expect(model.snapshot.queue.items.map(\.id) == ["S-7"])
        #expect(MainWindow.recovery(for: Navigation.overview, status: model.status, live: true, snapshot: model.snapshot) == nil)
        await service.stop()
    }

    // MARK: A failed service

    @Test func retryAfterAFailedServiceRestoresTheIntendedPlaceWithoutChangingConfiguration() async throws {
        let store = MemoryStore()
        store.hosts["Studio"] = WorkspaceMemory(view: Navigation.projects, project: beta,
                                                places: [beta: ProjectPlace(selection: "beta/B-26")])
        let service = FlakyService(try workspace())
        let model = MainWindowModel(client: ServiceClient(connector: service), clock: ManualClock(), host: "Studio")
        let navigation = Navigation()
        navigation.launch(host: model.host, store: store)
        await model.reload()
        let reason = try #require(model.unavailable)
        #expect(MainWindow.recovery(for: navigation.view, status: model.status, live: true, snapshot: model.snapshot)
            == .serviceFailed(reason))
        // Settings stays reachable: it needs no service.
        #expect(MainWindow.recovery(for: Navigation.settings, status: model.status, live: true, snapshot: model.snapshot) == nil)
        // A retry that fails again keeps the place and offers Retry again.
        await model.retry()
        #expect(model.unavailable != nil && !model.retrying)
        // The service comes up, slowly: Retry shows progress and a second press sends nothing more.
        service.up = true
        service.hold = true
        let first = Task { await model.retry() }
        await eventually { service.waiting == 1 }
        #expect(model.retrying)
        await model.retry()
        #expect(service.waiting == 1 && service.requests.count == 1)
        service.release()
        await first.value
        #expect(!model.retrying && model.unavailable == nil)
        #expect(MainWindow.recovery(for: navigation.view, status: model.status, live: true, snapshot: model.snapshot) == nil)
        #expect(navigation.view == Navigation.projects && navigation.project == beta && navigation.item == "beta/B-26")
        #expect(store.hosts["Studio"]?.places[beta]?.selection == "beta/B-26")
        // Only reads went to the service: configuration is as it was.
        #expect(service.requests.allSatisfy { $0 == .snapshot })
        #expect(model.snapshot.queue.items.count == 5)
        // A later failure keeps what was drawn, with Retry on the line, not the launch state.
        service.up = false
        await model.reload()
        #expect(model.unavailable != nil && model.status.lastRefresh != nil)
        #expect(MainWindow.recovery(for: navigation.view, status: model.status, live: true, snapshot: model.snapshot) == nil)
    }

    @Test func theLiveWindowKeepsItsFrameThroughConnectingFailureAndRetry() async throws {
        for size in [CGSize(width: 700, height: 450), CGSize(width: 1280, height: 800)] {
            let service = FlakyService(try workspace())
            let model = MainWindowModel(client: ServiceClient(connector: service), clock: ManualClock(), host: "Studio")
            let navigation = Navigation(view: Navigation.projects)
            let shell = Shell(MainWindow(model: model, navigation: navigation), content: size)
            defer { shell.close() }
            let chosen = shell.window.frame
            await model.reload()
            shell.settle()
            #expect(shell.window.frame == chosen, "failed at \(size)")
            service.up = true
            await model.retry()
            shell.settle()
            #expect(shell.window.frame == chosen, "retried at \(size)")
            #expect(navigation.view == Navigation.projects)
        }
    }

    // MARK: Captures

    @Test func theLaunchCaptureDrawsEachStateFromItsSeed() throws {
        let seeds: [(CroisquesseinSnapshot, EmptyWindow.State?)] = [
            (try noSource(), .noSource), (try variant(queueRead: ["isSet": true]), .readingSource),
            (.empty, .serviceFailed(MainWindow.launchFailure)), (try workspace(), nil),
        ]
        for (snapshot, expected) in seeds {
            let status = snapshot.now.map { WorkspaceStatus(host: "Studio", lastRefresh: $0) }
                ?? WorkspaceStatus(host: "Studio", lastRefresh: nil, failure: MainWindow.launchFailure)
            #expect(MainWindow.recovery(for: nil, status: status, live: true, snapshot: snapshot) == expected)
            for appearance in [CaptureAppearance.light, .dark] {
                #expect(Capture.render(view: "polish-174", snapshot: snapshot, appearance: appearance) != nil)
            }
        }
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyStateReadsAndSpeaksInEachLanguage(locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        for key in PolishShellStrings.keys {
            let value = PolishShellStrings.text(key, bundle: bundle)
            #expect(value != key && !value.isEmpty && !value.contains("%"), "\(locale): \(key)")
            if locale != "en" {
                #expect(value != PolishShellStrings.text(key, bundle: english), "\(locale): \(key) \(value)")
            }
        }
        let states: [EmptyWindow.State] = [.connecting, .serviceFailed("x"), .noSource, .readingSource]
        let titles = states.map { PolishShellStrings.title($0, bundle: bundle) }
        let details = states.map { PolishShellStrings.detail($0, bundle: bundle) }
        #expect(Set(titles).count == states.count && Set(details).count == states.count, "\(locale)")
        // The setup remedy and the service remedy are two different words, each with its own hint.
        #expect(PolishShellStrings.text("shell.connect", bundle: bundle) != PolishShellStrings.text("shell.retry", bundle: bundle))
        #expect(PolishShellStrings.text("shell.connect.hint", bundle: bundle) != PolishShellStrings.text("shell.retry.hint", bundle: bundle))
        // No source is called what the menu calls it.
        #expect(PolishShellStrings.title(.noSource, bundle: bundle) == EmptyWindow.Strings.noWorkSource(bundle: bundle))
        if locale == "en" {
            #expect(PolishShellStrings.title(.connecting, bundle: bundle) == "Connecting to the background service…")
            #expect(PolishShellStrings.text("shell.retry", bundle: bundle) == "Retry")
            #expect(PolishShellStrings.text("shell.connect", bundle: bundle) == "Connect a project")
        }
    }
}
