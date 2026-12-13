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

        package init(id: String, title: String, lane: String, rank: Int, tier: Int?, placement: String?,
                     dependencies: [String], decisions: [String], confirmed: Bool?, journey: String?) {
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
        }
    }

    public let host: StudioIdentity
    public let rows: [Row]
    public let now: Date?
    public let configured: Bool
    public let readAt: Date?
    public let failedAt: Date?

    package init(host: StudioIdentity, rows: [Row], now: Date?, configured: Bool, readAt: Date?, failedAt: Date?) {
        self.host = host
        self.rows = rows
        self.now = now
        self.configured = configured
        self.readAt = readAt
        self.failedAt = failedAt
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
