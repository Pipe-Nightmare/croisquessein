import CroisquesseinRemote
import Foundation

/// The host's record of one remote action (S-104): which enrolled client asked, under which
/// request ID, for what on which target, and the result once there is one. It never holds the
/// client's credential.
public struct RemoteActionRecord: Equatable, Sendable {
    public let client: UUID
    public let request: UUID
    public let action: RemoteAction
    /// Nil while the action is claimed but not yet settled.
    public let result: RemoteActionReceipt.Result?
    public let claimedAt: Date

    /// The account or session the action names: `codex`, or an execution identity.
    public var target: String { action.target }
}

extension RemoteAction {
    /// The account or session the action names: `codex`, or an execution identity.
    var target: String {
        switch self {
        case .setPaused(let account, _): account.rawValue
        case .stop(let execution): execution
        }
    }
}

extension Store {
    private static func actionJSON(_ action: RemoteAction) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(action), as: UTF8.self)
    }

    private func remoteActions(_ condition: String, _ arguments: [SQLValue] = []) throws -> [RemoteActionRecord] {
        try open().query(
            "SELECT client, request, action, result, claimed_at FROM remote_actions " + condition, arguments
        ).map { row in
            guard case .text(let client) = row[0], let clientID = UUID(uuidString: client),
                  case .text(let request) = row[1], let requestID = UUID(uuidString: request),
                  case .text(let action) = row[2],
                  case .integer(let claimed) = row[4] else { throw StoreError.sqlite(code: 0, message: "an unreadable remote action record") }
            var result: RemoteActionReceipt.Result?
            if case .text(let value) = row[3] { result = RemoteActionReceipt.Result(rawValue: value) }
            return RemoteActionRecord(
                client: clientID, request: requestID,
                action: try JSONDecoder().decode(RemoteAction.self, from: Data(action.utf8)),
                result: result, claimedAt: Date(timeIntervalSince1970: TimeInterval(claimed)))
        }
    }

    /// Claims `request` for `client` before any effect. Nil when this caller claimed it; otherwise
    /// the record already there, which the caller answers from and never applies again.
    func claimRemoteAction(client: UUID, request: RemoteActionRequest, at date: Date) throws -> RemoteActionRecord? {
        let inserted = try open().query("""
            INSERT INTO remote_actions(client, request, action, target, claimed_at) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(client, request) DO NOTHING RETURNING request
            """, [.text(client.uuidString), .text(request.id.uuidString), .text(try Self.actionJSON(request.action)),
                  .text(RemoteActionRecord(client: client, request: request.id, action: request.action, result: nil,
                                           claimedAt: date).target),
                  .integer(Int64(date.timeIntervalSince1970))])
        if !inserted.isEmpty { return nil }
        guard let existing = try remoteActions(
            "WHERE client = ? AND request = ?", [.text(client.uuidString), .text(request.id.uuidString)]).first
        else { throw StoreError.sqlite(code: 0, message: "no remote action record after a claim conflict") }
        return existing
    }

    /// Records the claimed action's result once; a later write cannot change it.
    func settleRemoteAction(client: UUID, request: UUID, result: RemoteActionReceipt.Result) throws {
        try open().query(
            "UPDATE remote_actions SET result = ? WHERE client = ? AND request = ? AND result IS NULL",
            [.text(result.rawValue), .text(client.uuidString), .text(request.uuidString)])
    }

    /// `client`'s own most recent stops, newest first, at most `limit` (S-105): what its Sessions
    /// read carries so a lost reply can be confirmed from the record.
    func remoteStops(client: UUID, limit: Int = 20) throws -> [RemoteSessionsState.StopReceipt] {
        try remoteActions(
            #"WHERE client = ? AND action LIKE '{"stop":%' ORDER BY claimed_at DESC, rowid DESC LIMIT ?"#,
            [.text(client.uuidString), .integer(Int64(limit))]
        ).compactMap { record in
            guard case .stop(let execution) = record.action else { return nil }
            return .init(request: record.request, execution: execution, result: record.result)
        }
    }

    /// Every remote action the host has recorded, oldest first.
    public func remoteActionRecords() throws -> [RemoteActionRecord] {
        try remoteActions("ORDER BY claimed_at, rowid")
    }
}
