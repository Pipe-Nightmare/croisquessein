import Foundation

/// An item taken out of the work until a human acts (SPEC.md: a stopped session is parked, never
/// requeued). It keeps its worktree, branch and snapshot ref; the order skips it (`Order.decide`'s
/// `parked`), and the inbox (S-51) and its answers (S-52) are later slices'.
public struct ParkedItem: Codable, Equatable, Sendable {
    public var item: String
    /// Why it was parked: the runaway rule that fired, such as `repetition` or `no progress`.
    public var reason: String
    /// What the reason saw, in words.
    public var detail: String
    /// The account its stopped session ran on, when there was one.
    public var account: Provider?
    /// Its latest snapshot commit, `refs/croisquessein/snapshots/<item>`, when it has one.
    public var snapshot: String?
    /// The stopped session's run folder, when one was written.
    public var folder: String?
    public var parkedAt: Date

    public init(
        item: String, reason: String, detail: String, account: Provider? = nil, snapshot: String? = nil,
        folder: String? = nil, parkedAt: Date
    ) {
        self.item = item
        self.reason = reason
        self.detail = detail
        self.account = account
        self.snapshot = snapshot
        self.folder = folder
        self.parkedAt = parkedAt
    }
}

// MARK: - Store

extension Store {
    /// Parks `parked.item`. Parking an item already parked adds a row, so every park is kept.
    public func park(_ parked: ParkedItem) throws {
        try open().query(
            """
            INSERT INTO parked (item, reason, detail, provider, snapshot, folder, parked_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(parked.item), .text(parked.reason), .text(parked.detail),
                parked.account.map { .text($0.rawValue) } ?? .null, parked.snapshot.map { .text($0) } ?? .null,
                parked.folder.map { .text($0) } ?? .null,
                .integer(Int64(parked.parkedAt.timeIntervalSince1970.rounded(.down))),
            ])
    }

    /// Every park, oldest first, or only `item`'s.
    public func parkedItems(item: String? = nil) throws -> [ParkedItem] {
        let select = "SELECT item, reason, detail, provider, snapshot, folder, parked_at FROM parked"
        let rows = if let item {
            try open().query(select + " WHERE item = ? ORDER BY parked_at, id", [.text(item)])
        } else {
            try open().query(select + " ORDER BY parked_at, id")
        }
        return rows.compactMap { row in
            guard row.count == 7, case .text(let item) = row[0], case .text(let reason) = row[1],
                  case .text(let detail) = row[2], case .integer(let at) = row[6]
            else { return nil }
            func text(_ value: SQLValue) -> String? {
                if case .text(let text) = value { return text }
                return nil
            }
            return ParkedItem(
                item: item, reason: reason, detail: detail, account: text(row[3]).flatMap(Provider.init(rawValue:)),
                snapshot: text(row[4]), folder: text(row[5]), parkedAt: Date(timeIntervalSince1970: TimeInterval(at)))
        }
    }

    /// Each parked item's latest reason, by item: what `Order.decide` takes as `parked`.
    public func parkedReasons() throws -> [String: String] {
        var reasons: [String: String] = [:]
        for parked in try parkedItems() { reasons[parked.item] = parked.reason }
        return reasons
    }
}
