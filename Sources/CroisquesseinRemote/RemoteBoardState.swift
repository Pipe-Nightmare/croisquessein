import Foundation

/// Ordered display data only. No work-source commands, repository metadata,
/// diagnostics, decision bodies or local action payloads cross the connection.
public struct RemoteBoardState: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Sendable {
        public let id, title, lane: String
        public let rank: Int
        public let tier: Int?
        public let placement: String?
        public let dependencies, decisions: [String]
        public let confirmed: Bool?
        public let journey: String?
        /// The opaque reference a dispatch of this row sends back (S-125), bound on the Studio to
        /// the item's repository, ID, revision and landing. Nil when the item cannot be dispatched
        /// from a client, such as one whose work source gives no revision.
        public let target: String?

        package init(id: String, title: String, lane: String, rank: Int, tier: Int?, placement: String?,
                     dependencies: [String], decisions: [String], confirmed: Bool?, journey: String?,
                     target: String? = nil) {
            self.id = id
            self.title = title
            self.lane = lane
            self.rank = rank
            self.tier = tier
            self.placement = placement
            self.dependencies = dependencies
            self.decisions = decisions
            self.confirmed = confirmed
            self.journey = journey
            self.target = target
        }
    }

    /// One recent outcome (S-101): the item, how far its landing has got, and when the Studio
    /// recorded it. A worker's report stays `reported` until the Studio's own check confirms it.
    public struct Outcome: Codable, Equatable, Sendable {
        public enum Status: String, Codable, Sendable {
            case reported, queued, held, gating, landing, rejected, confirmed
        }

        public let id: String
        public let status: Status
        public let at: Date

        package init(id: String, status: Status, at: Date) {
            self.id = id
            self.status = status
            self.at = at
        }
    }

    /// One execution a remote client dispatched, followed through landing (S-127). Every enrolled
    /// reader gets the same list, so the client that asked and any other follow the same execution
    /// after its session has left the Sessions read. Its state comes only from the Studio's record
    /// of that execution: a later attempt of the item, or a same-label item in another repository,
    /// never lends it a result.
    public struct Execution: Codable, Equatable, Sendable {
        public enum State: String, Codable, CaseIterable, Sendable {
            /// Its session is working.
            case running
            /// Its session was stopped, or stopped before it gave an outcome: nothing will land.
            case stopped
            /// The worker said it landed and the Studio could not yet check.
            case reported
            /// Waiting for its merge queue or pull request.
            case queued
            /// Held: built, waiting on a blocker, or held for one combined landing.
            case held
            case gating
            /// Merging, or merged and waiting for the Studio to find it on master.
            case landing
            /// Its merge queue or a required check rejected it: a repair item holds it.
            case rejected
            /// Parked, or its landing claim did not check out: it did not land.
            case parked
            /// The Studio's own check found it on master.
            case confirmed
            /// The merge queue's status could not be read for it, so nothing can be said.
            case unavailable
            /// The Studio holds no outcome for it: its session is gone and nothing was recorded, as
            /// after the Studio restarted mid-session.
            case unknown
        }

        /// The identity the dispatch receipt and the Sessions read gave it.
        public let execution: String
        /// The item, as the Board labels it.
        public let item: String
        public let account: RemoteSessionsState.Account
        public let state: State
        /// When the Studio recorded this state: the dispatch, then each outcome.
        public let at: Date

        package init(execution: String, item: String, account: RemoteSessionsState.Account, state: State, at: Date) {
            self.execution = execution
            self.item = item
            self.account = account
            self.state = state
            self.at = at
        }
    }

    /// The most outcomes a reply carries.
    public static let recentLimit = 8
    /// The most followed executions a reply carries: the newest dispatches.
    public static let followLimit = 8

    public let host: StudioIdentity
    public let rows: [Row]
    /// Newest first by the Studio's event time, at most `recentLimit`.
    public let outcomes: [Outcome]
    /// Newest dispatch first, at most `followLimit` (S-127).
    public let executions: [Execution]
    public let now: Date?
    public let configured: Bool
    public let readAt: Date?
    public let failedAt: Date?

    package init(host: StudioIdentity, rows: [Row], outcomes: [Outcome] = [], executions: [Execution] = [],
                 now: Date?, configured: Bool, readAt: Date?, failedAt: Date?) {
        self.host = host
        self.rows = rows
        self.outcomes = Array(outcomes.prefix(Self.recentLimit))
        self.executions = Array(executions.prefix(Self.followLimit))
        self.now = now
        self.configured = configured
        self.readAt = readAt
        self.failedAt = failedAt
    }

    private enum CodingKeys: String, CodingKey {
        case host, rows, outcomes, executions, now, configured, readAt, failedAt
    }

    /// A reply from a Studio that predates followed executions reads as following none. A reply is
    /// taken as sent; the client cuts its own lists to their limits.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        host = try container.decode(StudioIdentity.self, forKey: .host)
        rows = try container.decode([Row].self, forKey: .rows)
        outcomes = try container.decode([Outcome].self, forKey: .outcomes)
        executions = try container.decodeIfPresent([Execution].self, forKey: .executions) ?? []
        now = try container.decodeIfPresent(Date.self, forKey: .now)
        configured = try container.decode(Bool.self, forKey: .configured)
        readAt = try container.decodeIfPresent(Date.self, forKey: .readAt)
        failedAt = try container.decodeIfPresent(Date.self, forKey: .failedAt)
    }
}

public protocol StudioBoardReading: Sendable {
    func board(_ enrollment: Enrollment) async throws -> RemoteBoardState
}

extension StudioClient: StudioBoardReading {
    public func board(_ enrollment: Enrollment) async throws -> RemoteBoardState {
        let request = Hello(version: Self.version, client: enrollment.client, secret: enrollment.secret, view: .board)
        let data = try await exchange(JSONEncoder().encode(request), enrollment: enrollment, limit: 4 * 1024 * 1024)
        guard let board = try? JSONDecoder().decode(RemoteBoardState.self, from: data),
              board.host.version == Self.version else { throw RemoteFailure.incompatible }
        return board
    }
}
