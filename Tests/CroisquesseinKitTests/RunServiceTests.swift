import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

/// S-10: the run service is the long-lived owner of engine state, with or without clients.
@Suite struct RunServiceTests {
    @Test func theServiceAdvancesOnTheClockWithNoClientConnected() async throws {
        let folder = try TemporaryFolder()
        let home = try TemporaryFolder() // S-78: a started service reads the usage sources in its home
        let clock = ManualClock()
        let service = RunService(folder: folder.url, clock: clock, home: home.url)
        await service.start()
        await service.start() // a second start adds no second heartbeat
        let started = clock.now
        for beat in 1...3 {
            await clock.waitForSleepers()
            #expect(clock.sleeperCount == 1)
            clock.advance(by: RunService.heartbeatInterval)
            await clock.waitForSleepers()
            let state = await service.state()
            #expect(state.heartbeats == beat)
            #expect(state.lastHeartbeat == clock.now)
        }
        let state = await service.state()
        #expect(state.engine.startedAt == started)
        #expect(state.lastHeartbeat == started.addingTimeInterval(3 * RunService.heartbeatInterval.timeInterval))
        await service.stop()
    }

    @Test func aPausedAccountReadsPausedBeforeAndAfterEveryClientDisconnects() async throws {
        let folder = try TemporaryFolder()
        let service = RunService(folder: folder.url, clock: ManualClock())
        let connector = InProcessServiceConnector(service: service)
        let first = ServiceClient(connector: connector)
        let second = ServiceClient(connector: connector)
        let paused = [Account(provider: .claudeCode, paused: false), Account(provider: .codex, paused: true)]
        #expect(try await first.send(.setPaused(.codex, paused: true)).accounts.accounts == paused)
        #expect(try await second.state().accounts.accounts == paused)

        await first.disconnect()
        await second.disconnect()
        connector.invalidateAll()
        #expect(connector.connections.allSatisfy { $0.isInvalidated })
        #expect(await service.state().accounts.accounts == paused)

        let later = ServiceClient(connector: connector)
        #expect(try await later.state().accounts.accounts == paused)
    }

    @Test func aNewerDatabaseIsReportedAndNoRequestWritesIt() async throws {
        let folder = try TemporaryFolder()
        let file = folder.url.appendingPathComponent(Store.fileName)
        let store = try Store(folder: folder.url, migrations: Schema.migrations + [Migration("future") { _ in }])
        await store.close()
        let before = try Data(contentsOf: file)
        let service = RunService(folder: folder.url, clock: ManualClock())
        let answer = await service.handle(.setPaused(.codex, paused: true))
        let expected = AccountsState(store: .newerDatabase(
            found: Schema.migrations.count + 1, supported: Schema.migrations.count))
        guard case .state(let state) = answer else {
            Issue.record("expected a state, got \(answer)")
            return
        }
        #expect(state.accounts == expected)
        #expect(try Data(contentsOf: file) == before)
    }

    @Test func anUnreadableRequestIsRefusedWithoutChangingAnything() async throws {
        let folder = try TemporaryFolder()
        let service = RunService(folder: folder.url, clock: ManualClock())
        let before = await service.state()
        let answer = try ServiceWire.decode(
            ServiceResponse.self, from: await service.handle(wire: Data(#"{"launch":{}}"#.utf8)))
        guard case .refused(let reason) = answer else {
            Issue.record("expected a refusal, got \(answer)")
            return
        }
        #expect(reason.hasPrefix("unreadable request"))
        #expect(await service.state() == before)
    }
}

/// A temporary folder removed when the value goes away.
final class TemporaryFolder: @unchecked Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-service-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
