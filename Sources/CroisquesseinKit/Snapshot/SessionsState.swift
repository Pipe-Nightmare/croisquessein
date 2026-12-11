import Foundation

/// The sessions Croisquessein has started, as the views read them. S-39 adds the least the menu bar
/// needs, each session's item, account and status ([D-41](DECISIONS.md)); S-35 adds the rest of a
/// row (elapsed time, tokens, output tail, diffstat, lease state) to `LiveSession`.
public struct SessionsState: Codable, Equatable, Sendable {
    /// Newest first, as the engine lists them.
    public var sessions: [LiveSession]

    public init(sessions: [LiveSession] = []) {
        self.sessions = sessions
    }

    /// The sessions whose process is live.
    public var running: [LiveSession] {
        sessions.filter { $0.status == .running }
    }

    /// The sessions Croisquessein stopped and parked for a human (S-23's runaway stops).
    public var parked: [LiveSession] {
        sessions.filter { $0.status == .parked }
    }

    private enum CodingKeys: String, CodingKey {
        case sessions
    }

    /// Absent `sessions`: none.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessions = try container.decodeIfPresent([LiveSession].self, forKey: .sessions) ?? []
    }
}

/// One session: the item it works, the account it runs on and where it is.
public struct LiveSession: Codable, Equatable, Sendable {
    public enum Status: String, Codable, CaseIterable, Sendable {
        /// Its process is live.
        case running
        /// Stopped cleanly (S-18), by hand or at a bound.
        case stopped
        /// Stopped by Croisquessein and parked until a human looks (S-23).
        case parked
        /// Exited on its own.
        case finished
    }

    /// The item's ID, `S-14`.
    public var item: String
    public var provider: Provider
    public var status: Status

    public init(item: String, provider: Provider, status: Status) {
        self.item = item
        self.provider = provider
        self.status = status
    }
}
