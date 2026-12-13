import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

actor GateFixture {
    static let key = GateKey(repository: "example/alpha", tree: "tree-A", command: "fixture-test",
                             plan: "full", destination: "Mac", toolchain: "Swift", configuration: "revision-A",
                             stages: ["build", "test"], suites: ["hosted"])
    private(set) var starts: [UUID] = []

    nonisolated func gate(in folder: URL, key: GateKey = GateFixture.key, reuse: Bool = true) -> DirectGate {
        DirectGate(key: key, folder: folder, permitsReuse: reuse) { ticket in try await self.start(ticket) }
    }

    private func start(_ ticket: GateTicket) throws {
        starts.append(ticket.id)
        try Data("fixture log".utf8).write(to: ticket.log)
        try publish(ticket) { $0.state = .running; $0.exit = nil }
    }

    nonisolated func publish(_ ticket: GateTicket, edit: (inout GateReport) -> Void = { _ in }) throws {
        var report = GateReport(ticket: ticket.id, key: ticket.key, state: .finished, exit: 0,
                                stages: ["build": true, "test": true], tests: ["hosted": 1])
        edit(&report)
        try JSONEncoder().encode(report).write(to: ticket.status, options: .atomic)
    }
}

@Suite struct VerificationEvidenceTests {
    @Test func missingConfigurationCannotReserveOrLaunch() async throws {
        let folder = try TemporaryFolder()
        let store = try Store(folder: folder.url)
        let fixture = GateFixture()
        var key = GateFixture.key
        key.command = " "
        for gate in [fixture.gate(in: folder.url, key: key),
                     fixture.gate(in: folder.url.appendingPathComponent("missing"))] {
            await #expect(throws: Store.GateError.self) {
                _ = try await ItemWorker.verify(gate, store: store)
            }
        }
        #expect(try await store.gateAttempts().isEmpty)
        #expect(await fixture.starts.isEmpty)
    }

    @Test func concurrentStoresAndRestartShareOneLaunch() async throws {
        let folder = try TemporaryFolder()
        let first = try Store(folder: folder.url)
        let second = try Store(folder: folder.url)
        let fixture = GateFixture()
        let gate = fixture.gate(in: folder.url)
        async let a = ItemWorker.verify(gate, store: first)
        async let b = ItemWorker.verify(gate, store: second)
        let (one, two) = try await (a, b)
        #expect(one.0.ticket == two.0.ticket)
        await first.close()
        await second.close()
        let reopened = try Store(folder: folder.url)
        let (current, verdict) = try await ItemWorker.verify(gate, store: reopened)
        #expect(verdict == .pending)
        #expect(current.ticket == one.0.ticket)
        #expect(await fixture.starts == [current.ticket.id])
    }

    @Test func unchangedPassRequiresPermissionAndOriginalLog() async throws {
        let folder = try TemporaryFolder()
        let store = try Store(folder: folder.url)
        let fixture = GateFixture()
        let gate = fixture.gate(in: folder.url)
        let ticket = try await ItemWorker.verify(gate, store: store).0.ticket
        try fixture.publish(ticket)
        #expect(try await ItemWorker.verify(gate, store: store).1 == .passed)
        #expect(try await ItemWorker.verify(fixture.gate(in: folder.url, reuse: false), store: store).1 == .inconclusive)
        #expect(try await ItemWorker.verify(gate, store: store).1 == .passed)
        try Data("replacement log".utf8).write(to: ticket.log)
        #expect(try await ItemWorker.verify(gate, store: store).1 == .inconclusive)
        #expect(await fixture.starts.count == 1)
    }

    @Test func changedRequirementsNeverConsumeAnotherResultOrLoseLiveTickets() async throws {
        let folder = try TemporaryFolder()
        let store = try Store(folder: folder.url)
        let fixture = GateFixture()
        let gate = fixture.gate(in: folder.url)
        let original = try await ItemWorker.verify(gate, store: store).0.ticket
        try fixture.publish(original)
        #expect(try await ItemWorker.verify(gate, store: store).1 == .passed)
        for field in [\GateKey.tree, \.plan, \.destination, \.command, \.toolchain, \.configuration, \.repository] {
            var key = gate.key
            key[keyPath: field] += "-changed"
            let (other, verdict) = try await ItemWorker.verify(fixture.gate(in: folder.url, key: key), store: store)
            #expect(other.ticket != original)
            #expect(verdict == .pending)
        }
        #expect(try await store.gateAttempts(pendingOnly: true).count == 7)
        #expect(try await store.gateAttempts().count == 8)
    }

    @Test func synchronousCompletionIsNotACachedPass() async throws {
        let folder = try TemporaryFolder()
        let store = try Store(folder: folder.url)
        let fixture = GateFixture()
        let gate = DirectGate(key: GateFixture.key, folder: folder.url, permitsReuse: false) { ticket in
            try Data("completed".utf8).write(to: ticket.log)
            try fixture.publish(ticket)
        }
        #expect(try await ItemWorker.verify(gate, store: store).1 == .passed)
        #expect(try await ItemWorker.verify(gate, store: store).1 == .inconclusive)
    }

    enum Gap: CaseIterable { case zero, timeout, exit, stage, log, identity, suite }

    @Test(arguments: Gap.allCases)
    func incompleteProofCannotPass(_ gap: Gap) async throws {
        let folder = try TemporaryFolder()
        let store = try Store(folder: folder.url)
        let fixture = GateFixture()
        let gate = fixture.gate(in: folder.url)
        let ticket = try await ItemWorker.verify(gate, store: store).0.ticket
        if gap == .log { try FileManager.default.moveItem(at: ticket.log, to: folder.url.appendingPathComponent("old")) }
        try fixture.publish(ticket) {
            switch gap {
            case .zero: $0.tests["hosted"] = 0
            case .timeout: $0.state = .timedOut
            case .exit: $0.exit = nil
            case .stage: $0.stages["build"] = nil
            case .suite: $0.tests = [:]
            case .identity: $0 = GateReport(ticket: UUID(), key: ticket.key, state: .running)
            case .log: break
            }
        }
        #expect(try await ItemWorker.verify(gate, store: store).1 == .inconclusive)
        #expect(await fixture.starts.count == 1)
    }

    @Test func launchUncertaintyBlocksAnotherStartAndFailureKeepsItsFirstDiagnostic() async throws {
        let folder = try TemporaryFolder()
        let store = try Store(folder: folder.url)
        let fixture = GateFixture()
        let broken = DirectGate(key: GateFixture.key, folder: folder.url, permitsReuse: true) { _ in
            throw CancellationError()
        }
        let (unknown, verdict) = try await ItemWorker.verify(broken, store: store)
        #expect(verdict == .inconclusive)
        let gate = fixture.gate(in: folder.url)
        #expect(try await ItemWorker.verify(gate, store: store).1 == .inconclusive)
        let ticket = unknown.ticket
        try Data("failure".utf8).write(to: ticket.log)
        try fixture.publish(ticket) { $0.exit = 1; $0.firstDiagnostic = "first error" }
        #expect(try await ItemWorker.verify(gate, store: store).1 == .failed("first error"))
        try fixture.publish(ticket)
        #expect(try await ItemWorker.verify(gate, store: store).1 == .failed("first error"))
        #expect(await fixture.starts.isEmpty)
    }
}
