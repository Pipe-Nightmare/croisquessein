import Foundation

/// The sessions Croisquessein has started, as the views read them. S-39 adds the least the menu bar
/// needs, each session's item, account and status ([D-41](DECISIONS.md)); S-35 adds the rest of a
/// Sessions row to `LiveSession`: its start and end, tokens, output tail, diffstat, lease state and
/// worktree. S-38 adds the hand-off a session is part of.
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
    /// When the session's CLI started. Nil when not recorded.
    public var startedAt: Date?
    /// When it stopped, was parked or finished. Nil while it runs.
    public var endedAt: Date?
    /// Tokens used so far, every kind added up (S-16's `TokenCounts.total`). Nil when the CLI has
    /// reported none yet.
    public var tokens: Int?
    /// The last lines the CLI printed, oldest first, exactly as printed (S-21's stream tail).
    public var tail: [String]
    /// What the session has changed in its worktree so far. Nil when not yet read.
    public var diffstat: SessionDiffstat?
    /// How the session stands with the build lease or UI gate. Absent: no lease.
    public var lease: SessionLease
    /// The session's worktree folder. Nil when not recorded.
    public var worktree: String?
    /// The hand-off S-22 recorded for this session, moving its item to another account (S-38).
    /// Nil when the session is not being handed off.
    public var handoff: SessionHandoff?

    public init(
        item: String, provider: Provider, status: Status, startedAt: Date? = nil, endedAt: Date? = nil,
        tokens: Int? = nil, tail: [String] = [], diffstat: SessionDiffstat? = nil,
        lease: SessionLease = .none, worktree: String? = nil, handoff: SessionHandoff? = nil
    ) {
        self.item = item
        self.provider = provider
        self.status = status
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.tokens = tokens
        self.tail = tail
        self.diffstat = diffstat
        self.lease = lease
        self.worktree = worktree
        self.handoff = handoff
    }

    private enum CodingKeys: String, CodingKey {
        case item, provider, status, startedAt, endedAt, tokens, tail, diffstat, lease, worktree, handoff
    }

    /// `item`, `provider` and `status` are required; the rest is optional, so S-39's state files
    /// still decode. Times are ISO 8601 text.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        item = try container.decode(String.self, forKey: .item)
        provider = try container.decode(Provider.self, forKey: .provider)
        status = try container.decode(Status.self, forKey: .status)
        startedAt = try container.decodeIfPresent(String.self, forKey: .startedAt).map {
            try ISO8601Text.date($0, key: CodingKeys.startedAt, in: container)
        }
        endedAt = try container.decodeIfPresent(String.self, forKey: .endedAt).map {
            try ISO8601Text.date($0, key: CodingKeys.endedAt, in: container)
        }
        tokens = try container.decodeIfPresent(Int.self, forKey: .tokens)
        tail = try container.decodeIfPresent([String].self, forKey: .tail) ?? []
        diffstat = try container.decodeIfPresent(SessionDiffstat.self, forKey: .diffstat)
        lease = try container.decodeIfPresent(SessionLease.self, forKey: .lease) ?? .none
        worktree = try container.decodeIfPresent(String.self, forKey: .worktree)
        handoff = try container.decodeIfPresent(SessionHandoff.self, forKey: .handoff)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(item, forKey: .item)
        try container.encode(provider, forKey: .provider)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(startedAt.map(ISO8601Text.text), forKey: .startedAt)
        try container.encodeIfPresent(endedAt.map(ISO8601Text.text), forKey: .endedAt)
        try container.encodeIfPresent(tokens, forKey: .tokens)
        if !tail.isEmpty { try container.encode(tail, forKey: .tail) }
        try container.encodeIfPresent(diffstat, forKey: .diffstat)
        if lease != .none { try container.encode(lease, forKey: .lease) }
        try container.encodeIfPresent(worktree, forKey: .worktree)
        try container.encodeIfPresent(handoff, forKey: .handoff)
    }
}

/// A session's changes so far: the summary line of `git diff --stat`.
public struct SessionDiffstat: Codable, Equatable, Sendable {
    public var files: Int
    public var insertions: Int
    public var deletions: Int

    public init(files: Int, insertions: Int = 0, deletions: Int = 0) {
        self.files = files
        self.insertions = insertions
        self.deletions = deletions
    }

    private enum CodingKeys: String, CodingKey {
        case files, insertions, deletions
    }

    /// `files` is required; absent insertions or deletions are 0.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        files = try container.decode(Int.self, forKey: .files)
        insertions = try container.decodeIfPresent(Int.self, forKey: .insertions) ?? 0
        deletions = try container.decodeIfPresent(Int.self, forKey: .deletions) ?? 0
    }
}

/// How a session stands with a lease (a build lease or UI gate), as S-23's lease status reads it:
/// holding it, waiting for it, or neither.
public struct SessionLease: Codable, Equatable, Sendable {
    public enum State: String, Codable, CaseIterable, Sendable {
        case none
        case holding
        case waiting
    }

    public var state: State
    /// What the lease guards, as the lease command names it (`build`, `ui-gate`). Nil when unnamed.
    public var kind: String?

    public init(state: State, kind: String? = nil) {
        self.state = state
        self.kind = kind
    }

    /// No lease held or waited for.
    public static let none = SessionLease(state: .none)
}

/// A hand-off of a session's item to another account (S-22), as the views draw it (S-38): on its
/// way, arrived, or failed and parked.
public struct SessionHandoff: Codable, Equatable, Sendable {
    public enum State: String, Codable, CaseIterable, Sendable {
        /// S-22 recorded the hand-off and the item is on its way to `to`.
        case travelling
        /// The item has relaunched on `to`.
        case arrived
        /// The hand-off could not be made: the item does not travel, it parks.
        case failed
    }

    /// The account the item is handed to.
    public var to: Provider
    public var state: State
    /// When S-22 recorded the hand-off: the travel's start. Nil when not recorded.
    public var startedAt: Date?

    public init(to: Provider, state: State, startedAt: Date? = nil) {
        self.to = to
        self.state = state
        self.startedAt = startedAt
    }

    private enum CodingKeys: String, CodingKey {
        case to, state, startedAt
    }

    /// `to` and `state` are required; `startedAt` is ISO 8601 text.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        to = try container.decode(Provider.self, forKey: .to)
        state = try container.decode(State.self, forKey: .state)
        startedAt = try container.decodeIfPresent(String.self, forKey: .startedAt).map {
            try ISO8601Text.date($0, key: CodingKeys.startedAt, in: container)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(to, forKey: .to)
        try container.encode(state, forKey: .state)
        try container.encodeIfPresent(startedAt.map(ISO8601Text.text), forKey: .startedAt)
    }
}
