import Foundation

/// What a remote client may ask the Studio to do (S-104). Only these typed actions cross the link:
/// one that does not decode as a listed case is refused whole, with no change.
public enum RemoteAction: Codable, Equatable, Sendable {
    /// Set `account`'s pause to `paused`: a paused account takes no new work and its running
    /// sessions carry on. A desired state, so a repeat sets nothing new.
    case setPaused(account: RemoteSessionsState.Account, paused: Bool)
    /// Stop one session cleanly (S-105), named by the execution identity a Sessions read gave
    /// it. A later execution of the same item has another identity, so a stale row cannot stop it.
    case stop(execution: String)
}

/// One action under a client-chosen request ID. The Studio claims the authenticated client and
/// this ID before any effect, so a repeated delivery returns the first result and applies nothing.
public struct RemoteActionRequest: Codable, Equatable, Sendable {
    public let id: UUID
    public let action: RemoteAction

    public init(id: UUID = UUID(), action: RemoteAction) {
        self.id = id
        self.action = action
    }
}

/// The Studio's answer to one action.
public struct RemoteActionReceipt: Codable, Equatable, Sendable {
    public enum Result: String, Codable, CaseIterable, Sendable {
        /// Applied; the next read shows it.
        case applied
        /// Claimed, with no result recorded yet. The client re-reads rather than sending again.
        case pending
        /// Not a listed action, an unknown account or an unreadable one: nothing changed.
        case unlisted
        /// The request ID was already used for another action: nothing changed.
        case conflict
        /// The Studio's store could not take it: nothing changed.
        case unavailable
        /// The Studio's own rules turned it down (S-105): no running session has that execution,
        /// or its stop is already under way. Nothing changed.
        case refused
        /// The Studio ran its clean stop and it did not finish: the session did not exit, or its
        /// worker could not capture or release its lease. The next read shows where it stands.
        case failed

        public var isRefusal: Bool { self != .applied && self != .pending }
    }

    public let host: StudioIdentity
    /// The request answered; nil when the action could not be read.
    public let request: UUID?
    public let result: Result

    package init(host: StudioIdentity, request: UUID?, result: Result) {
        self.host = host
        self.request = request
        self.result = result
    }
}

public protocol StudioActing: Sendable {
    /// Sends `request` once. A lost reply throws `RemoteFailure.unavailable` and is never resent.
    func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) async throws -> RemoteActionReceipt
}

extension StudioClient: StudioActing {
    public func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) async throws -> RemoteActionReceipt {
        let hello = Hello(version: Self.version, client: enrollment.client, secret: enrollment.secret, action: request)
        let data = try await exchange(JSONEncoder().encode(hello), enrollment: enrollment)
        guard let receipt = try? JSONDecoder().decode(RemoteActionReceipt.self, from: data),
              receipt.host.version == Self.version else { throw RemoteFailure.incompatible }
        return receipt
    }
}
