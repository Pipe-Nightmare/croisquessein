import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

/// A connector whose agent never starts.
private struct UnreachableConnector: ServiceConnector {
    func connect() async throws -> any ServiceConnection {
        throw ServiceConnectionError.launchFailed("no agent")
    }
}

/// S-77: the window draws the run service's live snapshot.
@Suite @MainActor struct MainWindowModelTests {
    @Test func aWindowModelGivenAClientShowsTheServicesQueue() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-window-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let row = #"{"id":"S-7","title":"Item S-7","repository":"example/alpha","class":2,"version":"v1.0.0","#
            + #""lane":"LOOP","tier":1,"landing":"origin/master","brief":"SLICES.md","skill":"do-slice"}"#
        let runner = FakeProcessRunner { _ in .exits(0, lines: [#"{"format":1,"items":["# + row + "]}"]) }
        let service = RunService(folder: folder, clock: ManualClock(), home: folder, processRunner: runner)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()
        try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: "queue")))
        await service.liveState().settled()
        let model = MainWindowModel(client: client, clock: ManualClock())
        #expect(model.snapshot == .empty)
        #expect(model.workActions == nil)
        await model.reload()
        #expect(model.snapshot.queue.items.map(\.id) == ["S-7"])
        #expect(model.unavailable == nil)

        // Every environment action supplied by MainWindow has a live service behind it.
        #expect(model.accountActions != nil)
        #expect(model.configActions != nil)
        #expect(model.sessionActions != nil)
        #expect(model.inboxActions?.handler != nil)
        #expect(model.metricsActions != nil)
        // Board and dispatch share the same service adapter.
        let actions = try #require(model.workActions)
        let item = try #require(model.snapshot.queue.items.first)
        let drop = await actions.drop(item, on: .codex)
        #expect(drop.reasons.contains("no checkout of example/alpha is known"))
        let dispatch = await actions.dispatch(item.id)
        guard case .waiting = dispatch else {
            Issue.record("Expected a wait, got \(dispatch)")
            return
        }
        #expect(model.snapshot.decisions.decisions.last?.kind == .wait)
        #expect(await actions.setTier(item.id, to: 3) == "S-7: tier changed by hand from tier 1 to tier 3")
        #expect(model.snapshot.decisions.decisions.last?.kind == .tierChange)
        #expect(await actions.setParked(item.id, true) == "S-7: parked by hand")
        #expect(model.snapshot.decisions.decisions.last?.kind == .park)
        await service.stop()
    }

    @Test func aWindowModelShowsTheServiceAsUnavailableWhenItIs() async throws {
        let model = MainWindowModel(client: ServiceClient(connector: UnreachableConnector()), clock: ManualClock())
        await model.reload()
        let reason = try #require(model.unavailable)
        #expect(reason.contains("no agent"))
        #expect(model.snapshot == .empty)
        let english = try #require(Bundle.module.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(MenuBarContent.Strings.serviceLine(.unavailable(reason), bundle: english).hasPrefix("Background service unavailable"))
    }

    @Test func sessionActionSendsStopAndTheIconUsesTheNextLiveSnapshot() async throws {
        let connection = SessionConnection()
        let client = ServiceClient(connector: connection)
        let model = MenuBarModel(client: client, defaultCLISearchPath: .init(folders: []))
        #expect(model.window.sessionActions == nil)
        await model.reload()
        #expect(model.iconState == .running)
        #expect(model.sessions.running.map(\.item) == ["S-84"])

        let actions = try #require(model.window.sessionActions)
        await actions.stopCleanly(item: "S-84", provider: .codex)
        #expect(connection.stops == 1)
        #expect(model.window.sessionActionFailure == nil)
        #expect(model.iconState == .idle)

        await actions.stopCleanly(item: "S-84", provider: .codex)
        #expect(model.window.sessionActionFailure?.contains("session already ended") == true)
    }

    @Test func theAppAsksAgainEveryInterval() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-window-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let connector = InProcessServiceConnector(service: RunService(folder: folder, clock: ManualClock()))
        let client = ServiceClient(connector: connector)
        let clock = ManualClock()
        let model = MainWindowModel(client: client, clock: clock)
        let watching = Task { await model.watch() }
        await clock.waitForSleepers(1)
        let first = try #require(model.snapshot.now)
        clock.advance(by: MainWindowModel.interval)
        await clock.waitForSleepers(1)
        #expect(model.snapshot.now == first) // the service's own clock has not moved
        #expect(model.unavailable == nil)
        connector.invalidateAll()
        clock.advance(by: MainWindowModel.interval)
        await clock.waitForSleepers(1)
        #expect(await client.connections == 2) // it asked again, and reconnected to ask
        watching.cancel()
        await watching.value
    }
}

private final class SessionConnection: ServiceConnector, ServiceConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var stops: Int { lock.withLock { count } }

    func connect() async throws -> any ServiceConnection { self }
    func invalidate() {}

    func send(_ data: Data) async throws -> Data {
        let request = try ServiceWire.decode(ServiceRequest.self, from: data)
        let state = ServiceState(
            engine: EngineIdentity(processID: 0, startedAt: .distantPast), heartbeats: 0,
            lastHeartbeat: .distantPast, accounts: AccountsState(), cliSearchPath: .init(folders: []),
            configSettings: ConfigSettings(), workSourceSettings: WorkSourceSettings())
        switch request {
        case .state: return try ServiceWire.encode(ServiceResponse.state(state))
        case .snapshot:
            let rows = stops == 0 ? [LiveSession(item: "S-84", provider: .codex, status: .running)] : []
            return try ServiceWire.encode(ServiceResponse.snapshot(CroisquesseinSnapshot(sessions: .init(sessions: rows))))
        case .stopSession(let item, let provider, _) where item == "S-84" && provider == .codex:
            let stopped = lock.withLock {
                guard count == 0 else { return false }
                count += 1
                return true
            }
            return try ServiceWire.encode(stopped ? ServiceResponse.state(state) : .refused("session already ended"))
        default:
            return try ServiceWire.encode(ServiceResponse.refused("unexpected request"))
        }
    }
}
