import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct RemoteListenerTests {
    @Test func refusesPublicAndUnspecifiedEndpoints() throws {
        for ip in ["example.test", "0.0.0.0", "1.2.3.4", "172.32.0.1", "100.128.0.1"] {
            #expect(throws: RemoteFailure.invalidAddress) { try StudioAddress(ip: ip, port: 3456).endpoint() }
        }
        for ip in ["10.1.0.2", "172.31.0.1", "192.168.0.1", "100.100.0.1"] {
            _ = try StudioAddress(ip: ip, port: 3456).endpoint()
        }
        #expect(throws: RemoteFailure.invalidAddress) { try StudioAddress(ip: "127.0.0.1", port: 0).endpoint() }
        #expect(throws: RemoteFailure.refused) { try Enrollment(code: "invalid") }
    }

    @Test func certificateFailureLeavesAccessDisabled() async throws {
        let folder = try TemporaryFolder()
        let host = RemoteListener(service: RunService(folder: folder.url), storage: MemoryStorage(),
                                  runner: FakeProcessRunner { _ in .exits(1) })
        await #expect(throws: RemoteFailure.storage) {
            try await host.administer(.enable(.init(ip: "127.0.0.1", port: 7482), "Studio"))
        }
        #expect(try await host.administer(.status).address == nil)
    }

    @Test func onlyEnrolledClientsSeeIdentityOverTLS() async throws {
        let folder = try TemporaryFolder()
        let vault = MemoryStorage()
        let home = try TemporaryFolder()
        // A single label crosses the 4 KiB handshake limit.
        let title = String(repeating: "x", count: 4096)
        let fixture = """
            {"format":1,"items":[{"id":"S-1","title":"\(title)","class":2,"repository":"example/alpha",
            "version":"v1","lane":"UI","landing":"origin/master","skill":"do-slice"}]}
            """
        let runner = FakeProcessRunner { _ in .exits(0, lines: [fixture]) }
        let service = RunService(folder: folder.url, clock: ManualClock(), home: home.url, processRunner: runner)
        await service.start()
        let server = RemoteListener(service: service, storage: vault)
        let address = StudioAddress(ip: "127.0.0.1", port: .random(in: 49152...65535))
        let client = StudioClient()
        let initial = try await server.administer(.status)
        #expect(initial.address == nil)
        await #expect(throws: RemoteFailure.unavailable) { try await server.administer(.enroll) }
        _ = try await server.administer(.enable(address, "Fixture Studio"))
        try await waitForHost(server)
        let first = try await #require(server.administer(.enroll).invitation)
        let second = try await #require(server.administer(.enroll).invitation)
        #expect(first.secret != second.secret)
        #expect(!String(reflecting: first).contains(first.secret.base64EncodedString()))
        let code = try first.code()
        let identity = try await client.connect(Enrollment(code: code))
        #expect(identity == StudioIdentity(version: StudioClient.version, name: "Fixture Studio"))
        let raw = try await client.exchange(JSONEncoder().encode(Hello(version: StudioClient.version, client: first.client,
                                                                       secret: first.secret)), enrollment: first)
        let fields = try #require(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        #expect(Set(fields.keys) == ["name", "version"])
        // A peer on the previous version gets only the identity reply.
        await #expect(throws: RemoteFailure.incompatible) { try await client.hello(first, version: StudioClient.version - 1) }
        // An older client asks for the Board and gets only the identity reply (S-101).
        let older = try await client.exchange(JSONEncoder().encode(Hello(
            version: StudioClient.version - 1, client: first.client, secret: first.secret, view: .board)), enrollment: first)
        #expect(try JSONDecoder().decode(StudioIdentity.self, from: older) == identity)
        let changed = Enrollment(address: address, pin: Data(repeating: 1, count: 32),
                                 client: first.client, secret: first.secret)
        await #expect(throws: RemoteFailure.untrusted) { try await client.connect(changed) }
        let absent = Enrollment(address: address, pin: second.pin, client: UUID(), secret: first.secret)
        await #expect(throws: RemoteFailure.refused) { try await client.connect(absent) }
        let wrong = Enrollment(address: address, pin: second.pin, client: second.client, secret: first.secret)
        await #expect(throws: RemoteFailure.refused) { try await client.connect(wrong) }
        for data in [try JSONEncoder().encode(ServiceRequest.state), try JSONEncoder().encode(StudioAdmin.enroll)] {
            await #expect(throws: RemoteFailure.refused) { try await client.exchange(data, enrollment: first) }
        }
        // Reuse the enrolled TLS endpoint and the same revocation for the Board.
        let board = try await client.board(first)
        #expect(board.host == identity)
        #expect(board.rows.isEmpty && board.outcomes.isEmpty)
        let local = ServiceClient(connector: InProcessServiceConnector(service: service))
        try await local.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: "fixture")))
        await service.liveState().settled()
        let refreshed = try await client.board(first)
        #expect(refreshed.rows.map(\.id) == ["S-1"])
        #expect(refreshed.rows.first?.title == title)
        // Sessions reuse the same endpoint, credential and host identity.
        let sessions = try await client.sessions(first)
        #expect(sessions.host == identity && sessions.rows.isEmpty)
        // So do accounts: both, in order, with the host's read time and no figures yet.
        let accounts = try await client.accounts(first)
        #expect(accounts.host == identity && accounts.accounts.map(\.provider) == [.claudeCode, .codex])
        #expect(accounts.accounts.allSatisfy { $0.windows.allSatisfy { $0.usedPercent == nil } && $0.workers == 0 })
        let remaining = try await server.administer(.revoke(first.client))
        await #expect(throws: RemoteFailure.refused) { try await client.board(first) }
        await #expect(throws: RemoteFailure.refused) { try await client.sessions(first) }
        await #expect(throws: RemoteFailure.refused) { try await client.accounts(first) }
        #expect(remaining.clients == [second.client])
        await #expect(throws: RemoteFailure.refused) { try await client.connect(first) }
        #expect(try await client.connect(second) == identity)
        await server.shutdown()
        let restored = RemoteListener(service: service, storage: vault)
        try await restored.start()
        try await waitForHost(restored)
        #expect(try await client.connect(second) == identity)
        await #expect(throws: RemoteFailure.refused) { try await client.connect(first) }
        _ = try await restored.administer(.disable)
        await #expect(throws: RemoteFailure.unavailable) { try await client.connect(second) }
        await service.stop()
    }

    private func waitForHost(_ host: RemoteListener, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<100 {
            if try await host.administer(.status).ready { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("The listener did not become ready", sourceLocation: sourceLocation)
        throw RemoteFailure.unavailable
    }
}
