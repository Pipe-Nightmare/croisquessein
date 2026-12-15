import CroisquesseinRemote
import Darwin
import Foundation

/// The screen-free face of Settings → Remote access (H-03). `croisquessein-dev remote` sends one
/// `StudioAdmin` to the installed agent, exactly as the Settings sheet does, and reports only what may
/// be printed. A new client's code goes to a file created for it with mode 0600, never to output, to
/// arguments or to a log.
public enum RemoteAdministration {
    /// What the agent answered, without the invitation.
    public struct Report: Codable, Equatable, Sendable {
        public let address: StudioAddress?
        public let name: String
        public let clients: [UUID]
        public let ready: Bool
        /// The client whose code was written, after `enroll`.
        public let enrolled: UUID?

        init(_ status: StudioStatus, enrolled: UUID? = nil) {
            address = status.address
            name = status.name
            clients = status.clients
            ready = status.ready
            self.enrolled = enrolled
        }
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        /// The agent answered without a status: remote access is off or not ready, or it is busy issuing a certificate.
        case refused
        /// `enroll` needs a new file to write the code to.
        case needsFile
        /// The code file could not be created: it exists, or its folder does not.
        case cannotCreate(String)
        /// The code file could not be written. The new client was revoked.
        case cannotWrite(String)

        public var description: String {
            switch self {
            case .refused: "the agent refused the request: remote access is off, not ready yet, or busy"
            case .needsFile: "enroll writes the new code only to a file: give --out <file>"
            case .cannotCreate(let path): "cannot create \(path): it must be a new file in an existing folder"
            case .cannotWrite(let path): "cannot write \(path); the new client was revoked"
            }
        }
    }

    /// Sends one action and answers the agent's status, or nil when it refused.
    public typealias Submit = @Sendable (StudioAdmin) async throws -> StudioStatus?

    /// The installed app's agent, over the same XPC service as the Settings sheet.
    public static func agent(label: String = ServiceIdentity.label) -> Submit {
        { action in
            let connection = XPCServiceConnection(machServiceName: label)
            defer { connection.invalidate() }
            let reply = try await connection.send(JSONEncoder().encode(action))
            return try JSONDecoder().decode(StudioStatus?.self, from: reply)
        }
    }

    /// Sends `action`. `enroll` creates `out` first, with mode 0600, so no client is added whose
    /// code has nowhere to go; the code is written there once the agent answers. `enable` waits
    /// briefly for the listener to report ready, as the Settings sheet does.
    public static func run(_ action: StudioAdmin, out: URL? = nil, submit: Submit,
                           pause: @Sendable () async throws -> Void = { try await Task.sleep(for: .milliseconds(250)) })
        async throws -> Report {
        guard action == .enroll else {
            var status = try await answer(action, submit)
            if case .enable = action {
                for _ in 0..<12 where !status.ready {
                    try await pause()
                    status = try await answer(.status, submit)
                }
            }
            return Report(status)
        }
        guard let out else { throw Failure.needsFile }
        let descriptor = open(out.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw Failure.cannotCreate(out.path) }
        let status: StudioStatus
        let client: UUID
        let code: String
        do {
            guard fchmod(descriptor, 0o600) == 0 else { throw Failure.cannotCreate(out.path) }
            status = try await answer(.enroll, submit)
            guard let invitation = status.invitation else { throw Failure.refused }
            client = invitation.client
            code = try invitation.code()
        } catch {
            close(descriptor)
            unlink(out.path)
            throw error
        }
        let written = Array(code.utf8).withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) == $0.count }
        let kept = written && fsync(descriptor) == 0
        close(descriptor)
        guard kept else {
            // Nobody can ever hold this client's code: take it back.
            unlink(out.path)
            _ = try? await submit(.revoke(client))
            throw Failure.cannotWrite(out.path)
        }
        return Report(status, enrolled: client)
    }

    private static func answer(_ action: StudioAdmin, _ submit: Submit) async throws -> StudioStatus {
        guard let status = try await submit(action) else { throw Failure.refused }
        return status
    }
}
