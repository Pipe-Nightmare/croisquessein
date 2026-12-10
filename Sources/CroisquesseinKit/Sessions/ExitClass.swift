import Foundation

/// How a session ended, as an adapter's `classifyExit` reads it (SPEC.md, Adapter interface).
/// Provider-neutral: every adapter returns one of these.
public enum ExitClass: Equatable, Sendable {
    /// The CLI finished the run and reported success.
    case completed
    /// The CLI ended the run with a failure of its own, `reason` as it gave it.
    case failed(reason: String)
    /// The account ran out of quota. `resetsAt` is the absolute time the limit resets, when the
    /// output stated one.
    case limitReached(resetsAt: Date?)
    /// The process ended without the CLI finishing the run, and nobody asked it to stop: a signal
    /// Croisquessein did not send, or output that stopped short.
    case crashed(reason: String)
    /// Croisquessein stopped the session (S-18's clean stop).
    case killed

    /// The class as an export and the board name it.
    public var name: String {
        switch self {
        case .completed: "completed"
        case .failed: "failed"
        case .limitReached: "limit reached"
        case .crashed: "crashed"
        case .killed: "killed"
        }
    }
}

extension ExitClass: Codable {
    /// Encodes as `{"class": "limit reached", "resetsAt": …}`, `{"class": "failed", "reason": …}`.
    private enum CodingKeys: String, CodingKey {
        case `class`, reason, resetsAt
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .class)
        switch self {
        case .failed(let reason), .crashed(let reason):
            try container.encode(reason, forKey: .reason)
        case .limitReached(let resetsAt):
            try container.encodeIfPresent(resetsAt, forKey: .resetsAt)
        case .completed, .killed:
            break
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .class)
        switch name {
        case "completed": self = .completed
        case "failed": self = .failed(reason: try container.decode(String.self, forKey: .reason))
        case "limit reached": self = .limitReached(resetsAt: try container.decodeIfPresent(Date.self, forKey: .resetsAt))
        case "crashed": self = .crashed(reason: try container.decode(String.self, forKey: .reason))
        case "killed": self = .killed
        default:
            throw DecodingError.dataCorruptedError(forKey: .class, in: container, debugDescription: "unknown exit class '\(name)'")
        }
    }
}
