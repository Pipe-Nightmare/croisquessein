import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct RemoteActionsTests {
    private func pause(_ account: RemoteSessionsState.Account, _ paused: Bool, id: UUID = UUID()) -> RemoteActionRequest {
        RemoteActionRequest(id: id, action: .setPaused(account: account, paused: paused))
    }

    @Test(.timeLimit(.minutes(2)))
    func aRemotePauseBarsTheNextDispatchThereAndLeavesTheRunningWorker() async throws {
        let bench = try await EngineBench.make(hold: true)
        defer { try? bench.releaseWorker() }
        let client = UUID()
        _ = try await bench.client.send(.setAccountOrder(AccountOrder(places: [.claudeCode: 1, .codex: 2])))
        let first = try await bench.client.work(.drop(item: "S-901", repository: EngineBench.repository,
                                                      account: .claudeCode))
        guard case .started(let running) = first else {
            Issue.record("Could not start the fixture worker: \(first)")
            return
        }
        #expect(running.account == .claudeCode)
        #expect(try await bench.client.snapshot().ledger.bestAccount == .claudeCode)

        #expect(await bench.service.remoteAction(pause(.claudeCode, true), client: client) == .applied)
        #expect(try await bench.store.accounts().first { $0.provider == .claudeCode }?.paused == true)
        #expect(try await bench.client.snapshot().ledger.bestAccount == .codex)
        // The next dispatch goes elsewhere; the paused account's worker keeps its lease.
        let next = try await bench.client.work(.dispatch(item: "S-902"))
        guard case .started(let chosen) = next else {
            Issue.record("Expected the next item to start, got \(next)")
            return
        }
        #expect(chosen.account == .codex)
        #expect(try await bench.store.liveLease(item: "S-901", repository: EngineBench.repository) != nil)

        // Resume restores normal eligibility.
        #expect(await bench.service.remoteAction(pause(.claudeCode, false), client: client) == .applied)
        #expect(try await bench.store.accounts().allSatisfy { !$0.paused })
        let ledger = try #require(await bench.service.liveState().dispatchContext.1)
        #expect(!(await ledger.accountEligibility(for: .claudeCode)).refusals.contains(.paused))
        try bench.releaseWorker()
        await bench.service.stop()
        // A stopping service takes no action and records none.
        #expect(await bench.service.remoteAction(pause(.codex, true), client: client) == .unavailable)
    }

    @Test func aRepeatedRequestRecordsOneEffectAcrossReconnectsAndAListenerRestart() async throws {
        var host = try await Host.make()
        let first = try await host.enroll(), second = try await host.enroll()
        let request = pause(.codex, true)
        #expect(try await host.perform(request, first) == .init(
            host: host.identity, request: request.id, result: .applied))
        #expect(try await host.paused(.codex))
        // A second delivery on a new connection changes nothing more.
        #expect(try await host.perform(request, first).result == .applied)
        // The Studio resumes locally; replaying the old pause, even after a relaunch, never re-applies it.
        _ = try await host.local.send(.setPaused(.codex, paused: false))
        try await host.restart()
        #expect(try await host.perform(request, first).result == .applied)
        #expect(try await !host.paused(.codex))
        // The same request ID for another action is a conflict and applies nothing.
        let reused = pause(.claudeCode, true, id: request.id)
        #expect(try await host.perform(reused, first).result == .conflict)
        #expect(try await !host.paused(.claudeCode))
        // Another client's request IDs are its own.
        #expect(try await host.perform(pause(.claudeCode, true, id: request.id), second).result == .applied)
        #expect(try await host.paused(.claudeCode))

        let records = try await host.store.remoteActionRecords()
        #expect(records.map(\.client) == [first.client, second.client])
        #expect(records.map(\.target) == ["codex", "claude-code"])
        #expect(records.map(\.result) == [.applied, .applied])
        #expect(records.map(\.action) == [request.action, reused.action])
        await host.stop()
    }

    @Test func anUnlistedMalformedOrUnknownActionAndARevokedCredentialChangeNothing() async throws {
        let host = try await Host.make()
        let enrolled = try await host.enroll()
        func raw(_ action: String, version: Int = StudioClient.version) async throws -> Data {
            let hello = """
                {"version":\(version),"client":"\(enrolled.client.uuidString)",\
                "secret":"\(enrolled.secret.base64EncodedString())","action":\(action)}
                """
            return try await host.client.exchange(Data(hello.utf8), enrollment: enrolled)
        }
        let id = UUID().uuidString
        for action in [#"{"id":"\#(id)","action":{"stopEverything":{}}}"#,
                       #"{"id":"\#(id)","action":{"setPaused":{"account":"gemini","paused":true}}}"#,
                       #"{"id":"\#(id)","action":{"setPaused":{"account":"codex"}}}"#,
                       "5"] {
            let receipt = try JSONDecoder().decode(RemoteActionReceipt.self, from: try await raw(action))
            #expect(receipt == .init(host: host.identity, request: nil, result: .unlisted), "\(action)")
        }
        // A client on a version before the oldest answered gets only the identity, even with a listed action.
        let listed = #"{"id":"\#(id)","action":{"setPaused":{"account":"codex","paused":true}}}"#
        let older = try await raw(listed, version: StudioClient.oldest - 1)
        #expect(try JSONDecoder().decode(StudioIdentity.self, from: older) == host.identity)
        // A revoked credential is refused before anything is read.
        _ = try await host.listener.administer(.revoke(enrolled.client))
        await #expect(throws: RemoteFailure.refused) { try await host.client.perform(pause(.codex, true), enrolled) }
        #expect(try await host.store.accounts().allSatisfy { !$0.paused })
        #expect(try await host.store.remoteActionRecords().isEmpty)
        await host.stop()
    }

    @Test func aClaimWithNoResultAnswersPendingAndTheAuditNamesNoCredential() async throws {
        let host = try await Host.make()
        let enrolled = try await host.enroll()
        // A claim whose effect never settled, as after a crash between the two.
        let interrupted = pause(.codex, true)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(try await host.store.claimRemoteAction(client: enrolled.client, request: interrupted, at: date) == nil)
        #expect(try await host.perform(interrupted, enrolled).result == .pending)
        #expect(try await !host.paused(.codex))

        let resume = pause(.claudeCode, false)
        #expect(try await host.perform(resume, enrolled).result == .applied)
        let records = try await host.store.remoteActionRecords()
        #expect(records.map(\.result) == [nil, .applied])
        #expect(records.first?.claimedAt == date)
        let secret = enrolled.secret
        for text in [String(reflecting: records), AccountLog.remote(
            resume.action, client: enrolled.client, request: resume.id, result: .applied)] {
            #expect(!text.contains(secret.base64EncodedString()))
            #expect(!text.contains(secret.map { String(format: "%02x", $0) }.joined()))
        }
        #expect(AccountLog.remote(resume.action, client: enrolled.client, request: resume.id, result: .applied)
            == "Claude Code resumed from remote client \(enrolled.client.uuidString.prefix(8))"
            + " (request \(resume.id.uuidString.prefix(8))): applied")
        #expect(AccountLog.remote(interrupted.action, client: enrolled.client, request: interrupted.id, result: .conflict)
            .hasPrefix("Codex paused from remote client "))
        await host.stop()
    }

    // MARK: Clean stop (S-105)

    private func stop(_ execution: String, id: UUID = UUID()) -> RemoteActionRequest {
        RemoteActionRequest(id: id, action: .stop(execution: execution))
    }

    /// The bench's running rows as a remote Sessions read names them, by item.
    private func executions(_ bench: EngineBench, running items: Set<String>) async throws -> [String: String] {
        for _ in 0..<250 {
            let snapshot = try await bench.client.snapshot()
            if Set(snapshot.sessions.running.map(\.item)) == items {
                let host = StudioIdentity(version: StudioClient.version, name: "Fixture Studio")
                let rows = RemoteSessionsState(snapshot: snapshot, host: host).rows.filter { $0.status == .running }
                return Dictionary(uniqueKeysWithValues: rows.map { ($0.item, $0.execution) })
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("The running sessions never became \(items.sorted())")
        return [:]
    }

    @Test(.timeLimit(.minutes(2)))
    func aRemoteStopEndsThatExecutionOnceThroughTheCleanStopAndNeverItsReplacement() async throws {
        let bench = try await EngineBench.make(hold: true)
        defer { try? bench.releaseWorker() }
        let client = UUID()
        for (item, account) in [("S-901", Provider.claudeCode), ("S-902", .codex)] {
            let answer = try await bench.client.work(.drop(item: item, repository: EngineBench.repository,
                                                           account: account))
            guard case .started = answer else {
                Issue.record("Could not start \(item): \(answer)")
                return
            }
        }
        let first = try await executions(bench, running: ["S-901", "S-902"])
        let old = try #require(first["S-902"])

        let request = stop(old)
        #expect(await bench.service.remoteAction(request, client: client) == .applied)
        // The existing clean stop ran: the session was stopped, captured, and its lease released.
        #expect(try await bench.store.sessions(item: "S-902").map(\.exit) == [.killed])
        #expect(try await bench.store.liveLease(item: "S-902", repository: EngineBench.repository) == nil)
        // The other session carries on with its lease.
        #expect(try await bench.client.snapshot().sessions.running.map(\.item) == ["S-901"])
        #expect(try await bench.store.liveLease(item: "S-901", repository: EngineBench.repository) != nil)
        // A repeat delivery answers from the record and stops nothing more.
        #expect(await bench.service.remoteAction(request, client: client) == .applied)
        #expect(try await bench.store.sessions(item: "S-902").count == 1)

        // A later execution of the same item on the same account has another identity, and the
        // old one, from a stale row, cannot reach it.
        bench.clock.advance(by: .seconds(90))
        let again = try await bench.client.work(.drop(item: "S-902", repository: EngineBench.repository,
                                                      account: .codex))
        guard case .started = again else {
            Issue.record("Could not start the replacement: \(again)")
            return
        }
        let replacement = try #require(try await executions(bench, running: ["S-901", "S-902"])["S-902"])
        #expect(replacement != old)
        #expect(await bench.service.remoteAction(stop(old), client: client) == .refused)
        #expect(try await bench.client.snapshot().sessions.running.count == 2)
        #expect(try await bench.store.liveLease(item: "S-902", repository: EngineBench.repository) != nil)
        // An identity nobody was shown changes nothing either.
        #expect(await bench.service.remoteAction(stop("0000000000000000"), client: client) == .refused)

        let records = try await bench.store.remoteActionRecords()
        #expect(records.map(\.target) == [old, old, "0000000000000000"])
        #expect(records.map(\.result) == [.applied, .refused, .refused])
        try bench.releaseWorker()
        await bench.service.stop()
    }

    @Test func aSessionsReadCarriesOnlyTheReadersOwnStopsSoALostReplyIsConfirmedWithoutAReplay() async throws {
        let host = try await Host.make()
        let mine = try await host.enroll(), theirs = try await host.enroll()
        // Nothing runs on this host, so the stop is refused by the engine's own lookup.
        let refused = stop("1a2b3c4d5e6f7a8b")
        #expect(try await host.perform(refused, mine).result == .refused)
        // A stop claimed but not yet settled, as while one is under way.
        let underWay = stop("9f8e7d6c5b4a3921")
        #expect(try await host.store.claimRemoteAction(client: mine.client, request: underWay, at: Date()) == nil)
        _ = try await host.perform(pause(.codex, true), mine)
        _ = try await host.perform(stop("1a2b3c4d5e6f7a8b"), theirs)

        // Re-reading, as after a lost reply, is a read: it sends no action and changes nothing.
        for _ in 0..<2 {
            let read = try await host.sessions(mine)
            #expect(Set(read.stops) == [
                .init(request: refused.id, execution: "1a2b3c4d5e6f7a8b", result: .refused),
                .init(request: underWay.id, execution: "9f8e7d6c5b4a3921", result: nil)])
        }
        #expect(try await host.sessions(theirs).stops.map(\.result) == [.refused])
        #expect(try await host.store.remoteActionRecords().count == 4)
        #expect(AccountLog.remote(refused.action, client: mine.client, request: refused.id, result: .refused)
            == "Session 1a2b3c4d5e6f7a8b stopped from remote client \(mine.client.uuidString.prefix(8))"
            + " (request \(refused.id.uuidString.prefix(8))): refused")
        await host.stop()
    }

    /// A service with its store, behind an enabled listener on a loopback port.
    private struct Host {
        let folder: TemporaryFolder
        let service: RunService
        let store: Store
        let local: ServiceClient
        let vault: MemoryStorage
        let address: StudioAddress
        let client = StudioClient()
        let identity = StudioIdentity(version: StudioClient.version, name: "Fixture Studio")
        var listener: RemoteListener

        static func make() async throws -> Host {
            let folder = try TemporaryFolder()
            let service = RunService(folder: folder.url, clock: ManualClock())
            await service.start()
            let vault = MemoryStorage()
            let listener = RemoteListener(service: service, storage: vault)
            // The kernel picks a port nothing holds (B-17); a random one could already be taken.
            let address = StudioAddress(ip: "127.0.0.1", port: LoopbackPort.free())
            _ = try await listener.administer(.enable(address, "Fixture Studio"))
            try await waitForHost(listener)
            return Host(folder: folder, service: service, store: try Store(folder: folder.url),
                        local: ServiceClient(connector: InProcessServiceConnector(service: service)),
                        vault: vault, address: address, listener: listener)
        }

        func enroll() async throws -> Enrollment {
            try #require(try await listener.administer(.enroll).invitation)
        }

        func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) async throws -> RemoteActionReceipt {
            try await naming("The \(request.action) exchange") { try await client.perform(request, enrollment) }
        }

        func sessions(_ enrollment: Enrollment) async throws -> RemoteSessionsState {
            try await naming("The Sessions read") { try await client.sessions(enrollment) }
        }

        /// A transport failure names its exchange, how long it took and whether the listener was
        /// still ready, so a lost reply on a slow runner says which of them it was (B-17).
        private func naming<T>(_ exchange: String, _ body: () async throws -> T) async throws -> T {
            let started = ContinuousClock.now
            do {
                return try await body()
            } catch {
                let ready = (try? await listener.administer(.status).ready).map(String.init) ?? "unknown"
                Issue.record("\(exchange) failed after \(ContinuousClock.now - started): \(error); listener ready: \(ready)")
                throw error
            }
        }

        func paused(_ provider: Provider) async throws -> Bool {
            try await store.accounts().first { $0.provider == provider }?.paused == true
        }

        /// A relaunched listener reads the same enrolled clients.
        mutating func restart() async throws {
            await listener.shutdown()
            listener = RemoteListener(service: service, storage: vault)
            try await listener.start()
            try await Self.waitForHost(listener)
        }

        func stop() async {
            await listener.shutdown()
            await service.stop()
            await store.close()
        }

        private static func waitForHost(_ host: RemoteListener) async throws {
            for _ in 0..<100 {
                if try await host.administer(.status).ready { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            Issue.record("The listener did not become ready")
            throw RemoteFailure.unavailable
        }
    }
}
