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
    /// The item and repository a dispatch's target resolved to (S-125), recorded before the start.
    public internal(set) var item: String? = nil
    public internal(set) var repository: String? = nil
    /// A dispatch's settled outcome, which a repeat answers with.
    public internal(set) var dispatch: RemoteDispatchOutcome? = nil

    /// The account or session the action names: `codex`, or an execution identity.
    public var target: String { action.target }
}

extension RemoteAction {
    /// The account or session the action names: `codex`, or an execution identity.
    var target: String {
        switch self {
        case .setPaused(let account, _): account.rawValue
        case .stop(let execution): execution
        case .dispatch(let target): target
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
            "SELECT client, request, action, result, claimed_at, item, repository, detail FROM remote_actions "
                + condition, arguments
        ).map { row in
            guard case .text(let client) = row[0], let clientID = UUID(uuidString: client),
                  case .text(let request) = row[1], let requestID = UUID(uuidString: request),
                  case .text(let action) = row[2],
                  case .integer(let claimed) = row[4] else { throw StoreError.sqlite(code: 0, message: "an unreadable remote action record") }
            var result: RemoteActionReceipt.Result?
            if case .text(let value) = row[3] { result = RemoteActionReceipt.Result(rawValue: value) }
            var record = RemoteActionRecord(
                client: clientID, request: requestID,
                action: try JSONDecoder().decode(RemoteAction.self, from: Data(action.utf8)),
                result: result, claimedAt: Date(timeIntervalSince1970: TimeInterval(claimed)))
            if case .text(let item) = row[5] { record.item = item }
            if case .text(let repository) = row[6] { record.repository = repository }
            if case .text(let detail) = row[7] {
                record.dispatch = try JSONDecoder().decode(RemoteDispatchOutcome.self, from: Data(detail.utf8))
            }
            return record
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

    /// Records the claimed action's result once, with a dispatch's outcome; a later write cannot
    /// change it.
    func settleRemoteAction(client: UUID, request: UUID, result: RemoteActionReceipt.Result,
                            dispatch: RemoteDispatchOutcome? = nil) throws {
        let detail: SQLValue = try dispatch.map { .text(String(decoding: try JSONEncoder().encode($0), as: UTF8.self)) }
            ?? .null
        try open().query(
            "UPDATE remote_actions SET result = ?, detail = ? WHERE client = ? AND request = ? AND result IS NULL",
            [.text(result.rawValue), detail, .text(client.uuidString), .text(request.uuidString)])
    }

    /// Binds an unsettled dispatch claim to the item its target resolved to (S-125), before the
    /// start, so a claim interrupted after this point is settled from that item's lease.
    func bindRemoteDispatch(client: UUID, request: UUID, item: String, repository: String) throws {
        try open().query(
            "UPDATE remote_actions SET item = ?, repository = ? WHERE client = ? AND request = ? AND result IS NULL",
            [.text(item), .text(repository), .text(client.uuidString), .text(request.uuidString)])
    }

    /// Every dispatch claim with no recorded result, oldest first (S-125): each is either under way
    /// in this process or was interrupted, and is settled before another start is attempted.
    func unsettledRemoteDispatches() throws -> [RemoteActionRecord] {
        try remoteActions(#"WHERE result IS NULL AND action LIKE '{"dispatch":%' ORDER BY claimed_at, rowid"#)
    }

    /// The item's leases taken at or after `since`, oldest first: the evidence an interrupted
    /// dispatch is settled from.
    func leases(item: String, repository: String, since: Date) throws -> [ItemLease] {
        try open().query(
            """
            SELECT item, repository, account, run, taken_at, released_at FROM leases
            WHERE item = ? AND repository = ? AND taken_at >= ? ORDER BY taken_at, id
            """,
            [.text(item), .text(repository), .integer(Int64(since.timeIntervalSince1970.rounded(.down)))]
        ).compactMap { row in
            guard row.count == 6, case .text(let item) = row[0], case .text(let repository) = row[1],
                  case .text(let name) = row[2], let account = Provider(rawValue: name), case .text(let run) = row[3],
                  case .integer(let taken) = row[4] else { return nil }
            var released: Date?
            if case .integer(let seconds) = row[5] { released = Date(timeIntervalSince1970: TimeInterval(seconds)) }
            return ItemLease(item: item, repository: repository, account: account, run: run,
                             takenAt: Date(timeIntervalSince1970: TimeInterval(taken)), releasedAt: released)
        }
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

    /// `client`'s own most recent dispatches, newest first, at most `limit` (S-126): what its
    /// Sessions read carries so a start whose reply was lost is confirmed from the record.
    func remoteDispatches(client: UUID, limit: Int = 20) throws -> [RemoteSessionsState.DispatchReceipt] {
        try remoteActions(
            #"WHERE client = ? AND action LIKE '{"dispatch":%' ORDER BY claimed_at DESC, rowid DESC LIMIT ?"#,
            [.text(client.uuidString), .integer(Int64(limit))]
        ).compactMap { record in
            guard case .dispatch = record.action else { return nil }
            return .init(request: record.request, result: record.result, dispatch: record.dispatch)
        }
    }

    /// The newest remote dispatches, from every client, that started an execution the Studio
    /// named, newest first, at most `limit` (S-127), each with the latest outcome recorded for that
    /// very execution of its item in its repository. A start known only from its lease names no
    /// execution, so nothing could follow it, and it is left out.
    func followedExecutions(limit: Int = RemoteBoardState.followLimit) throws -> [FollowedExecution] {
        try remoteActions(
            #"WHERE result = 'applied' AND action LIKE '{"dispatch":%' AND item IS NOT NULL "#
                + "AND json_extract(detail, '$.execution') IS NOT NULL "
                + "AND json_extract(detail, '$.account') IS NOT NULL "
                + "ORDER BY claimed_at DESC, rowid DESC LIMIT ?",
            [.integer(Int64(limit))]
        ).compactMap { record in
            guard let item = record.item, let execution = record.dispatch?.execution,
                  let account = record.dispatch?.account else { return nil }
            // The first lease of the item since the claim is this start's own, as when an
            // interrupted claim is settled (S-125); a later attempt's lease is never it.
            let lease = try record.repository.flatMap {
                try leases(item: item, repository: $0, since: record.claimedAt).first
            }
            return FollowedExecution(
                execution: execution, item: item, repository: record.repository, account: account,
                dispatchedAt: record.claimedAt, leaseHeld: lease.map { $0.releasedAt == nil } ?? false,
                latest: try latestOutcome(item: item, execution: execution, repository: record.repository))
        }
    }

    /// Every remote action the host has recorded, oldest first.
    public func remoteActionRecords() throws -> [RemoteActionRecord] {
        try remoteActions("ORDER BY claimed_at, rowid")
    }
}

/// One execution a remote client dispatched and the evidence the Studio holds for it (S-127): the
/// receipt's execution and account, the item and repository its target resolved to, whether its
/// lease is held, and the latest outcome recorded for that execution. Never a path, command or output.
package struct FollowedExecution: Equatable, Sendable {
    package let execution: String
    package let item: String
    package let repository: String?
    package let account: RemoteSessionsState.Account
    package let dispatchedAt: Date
    /// The start's own lease is still held: its session is under way, even before a Sessions read
    /// lists it.
    package var leaseHeld = false
    package let latest: OutcomeAction?
}
