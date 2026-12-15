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
    /// Start one existing Board item (S-125), named only by the opaque target its Board row
    /// carried. The Studio chooses the account; the client supplies no command, prompt, checkout,
    /// account or override.
    case dispatch(target: String)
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

    private enum CodingKeys: String, CodingKey { case id, action }

    /// A dispatch reads strictly (S-125): any field beyond the request ID and the target, such as a
    /// command, account or override, makes the whole request unreadable, so it starts nothing.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        action = try container.decode(RemoteAction.self, forKey: .action)
        if case .dispatch(let target) = action {
            let named = try container.nestedContainer(keyedBy: StrictKeys.self, forKey: .action)
            let payload = try named.nestedContainer(keyedBy: StrictKeys.self, forKey: StrictKeys(stringValue: "dispatch"))
            guard RemoteDispatchTarget.isWellFormed(target), try StrictKeys.names(decoder) == ["action", "id"],
                  Set(named.allKeys.map(\.stringValue)) == ["dispatch"],
                  Set(payload.allKeys.map(\.stringValue)) == ["target"]
            else {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: decoder.codingPath, debugDescription: "a dispatch carries only its request and target"))
            }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(action, forKey: .action)
    }
}

/// Every key an object holds, for decoders that refuse fields they do not list.
struct StrictKeys: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }

    static func names(_ decoder: any Decoder) throws -> Set<String> {
        Set(try decoder.container(keyedBy: Self.self).allKeys.map(\.stringValue))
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
    /// What became of a dispatch (S-125): the Studio's chosen account and execution, or its safe
    /// reason for starting nothing. Nil for every other action.
    public let dispatch: RemoteDispatchOutcome?

    package init(host: StudioIdentity, request: UUID?, result: Result, dispatch: RemoteDispatchOutcome? = nil) {
        self.host = host
        self.request = request
        self.result = result
        self.dispatch = dispatch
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
