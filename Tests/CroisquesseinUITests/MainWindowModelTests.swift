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

    @Test func anOpenWindowAsksAgainEveryInterval() async throws {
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
