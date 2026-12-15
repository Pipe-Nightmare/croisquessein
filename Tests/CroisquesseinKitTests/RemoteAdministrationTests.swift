import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// H-03: Settings → Remote access without the window. A new client's code goes only to a new 0600 file, which a
/// client takes as its drop and enrolls with.
@Suite struct RemoteAdministrationTests {
    private final class Sent: @unchecked Sendable {
        private let lock = NSLock()
        private var actions: [StudioAdmin] = []
        func append(_ action: StudioAdmin) { lock.withLock { actions.append(action) } }
        var all: [StudioAdmin] { lock.withLock { actions } }
    }

    private let invitation = Enrollment(address: StudioAddress(ip: "127.0.0.1", port: 7482),
                                        pin: Data(repeating: 1, count: 32), client: UUID(),
                                        secret: Data(repeating: 7, count: 32))

    private func status(ready: Bool = true, invitation: Enrollment? = nil) -> StudioStatus {
        StudioStatus(address: StudioAddress(ip: "127.0.0.1", port: 7482), name: "Studio",
                     clients: invitation.map { [$0.client] } ?? [], invitation: invitation, ready: ready)
    }

    @Test func enrollWritesTheCodeOnlyToANewPrivateFile() async throws {
        let folder = try TemporaryFolder()
        let out = folder.url.appendingPathComponent("code")
        let sent = Sent()
        let answer = status(invitation: invitation)
        let report = try await RemoteAdministration.run(.enroll, out: out) { action in
            sent.append(action)
            return answer
        }
        #expect(sent.all == [.enroll])
        #expect(report.enrolled == invitation.client && report.clients == [invitation.client])
        let mode = try FileManager.default.attributesOfItem(atPath: out.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let written = try String(contentsOf: out, encoding: .utf8)
        #expect(try Enrollment(code: written).secret == invitation.secret)
        let printed = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        #expect(!printed.contains(written) && !printed.contains(invitation.secret.base64EncodedString()))
    }

    @Test func enrollSendsNothingWithoutANewFileAndLeavesNoFileWhenRefused() async throws {
        let folder = try TemporaryFolder()
        let sent = Sent()
        let answer = status(invitation: invitation)
        let submit: RemoteAdministration.Submit = { action in
            sent.append(action)
            return answer
        }
        await #expect(throws: RemoteAdministration.Failure.needsFile) {
            try await RemoteAdministration.run(.enroll, submit: submit)
        }
        let existing = folder.url.appendingPathComponent("existing")
        try Data("keep".utf8).write(to: existing)
        await #expect(throws: RemoteAdministration.Failure.cannotCreate(existing.path)) {
            try await RemoteAdministration.run(.enroll, out: existing, submit: submit)
        }
        #expect(try String(contentsOf: existing, encoding: .utf8) == "keep")
        let missing = folder.url.appendingPathComponent("absent/code")
        await #expect(throws: RemoteAdministration.Failure.cannotCreate(missing.path)) {
            try await RemoteAdministration.run(.enroll, out: missing, submit: submit)
        }
        #expect(sent.all.isEmpty)
        let refused = folder.url.appendingPathComponent("refused")
        await #expect(throws: RemoteAdministration.Failure.refused) {
            try await RemoteAdministration.run(.enroll, out: refused) { _ in nil }
        }
        #expect(!FileManager.default.fileExists(atPath: refused.path))
    }

    @Test func enableWaitsForTheListenerToBeReady() async throws {
        let sent = Sent()
        let answers = Sent()
        let report = try await RemoteAdministration.run(.enable(.init(ip: "127.0.0.1", port: 7482), "Studio"),
                                                        submit: { action in
            sent.append(action)
            answers.append(.status)
            return self.status(ready: answers.all.count >= 3)
        }, pause: {})
        #expect(report.ready)
        #expect(sent.all.count == 3 && sent.all.dropFirst().allSatisfy { $0 == .status })
    }

    /// The file `remote enroll` writes is a drop a client takes once and enrolls with over TLS.
    @Test func theWrittenCodeEnrollsAClientThroughItsDrop() async throws {
        let folder = try TemporaryFolder()
        let service = RunService(folder: folder.url)
        let host = RemoteListener(service: service, storage: MemoryStorage())
        let submit: RemoteAdministration.Submit = { try await host.administer($0) }
        let address = StudioAddress(ip: "127.0.0.1", port: .random(in: 49152...65535))
        let enabled = try await RemoteAdministration.run(.enable(address, "Fixture Studio"), submit: submit)
        #expect(enabled.ready && enabled.address == address)
        let drop = CodeDrop(file: folder.url.appendingPathComponent(CodeDrop.fileName), requirePrivate: true)
        let report = try await RemoteAdministration.run(.enroll, out: drop.file, submit: submit)
        guard case .code(let code) = drop.take() else {
            Issue.record("the written code was not taken")
            return
        }
        #expect(drop.take() == .none)
        let enrollment = try Enrollment(code: code)
        #expect(enrollment.client == report.enrolled)
        #expect(try await StudioClient().connect(enrollment).name == "Fixture Studio")
        let revoked = try await RemoteAdministration.run(.revoke(enrollment.client), submit: submit)
        #expect(revoked.clients.isEmpty)
        await #expect(throws: RemoteFailure.refused) { try await StudioClient().connect(enrollment) }
        await host.shutdown()
        #expect(CodeDrop.folderName == AppIdentity.name)
    }
}
