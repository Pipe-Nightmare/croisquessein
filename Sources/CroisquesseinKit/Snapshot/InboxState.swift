import Foundation

/// The inbox at the instant of the enclosing snapshot (S-142): each request once, by its id, ranked
/// by the work it blocks, then by age, the longest waiting first. A request with no time follows
/// the dated ones. The window's list, its sidebar badge and the menu all count these entries.
public struct InboxState: Codable, Equatable, Sendable {
    public let entries: [InboxItem]
    public let actionStatus: [String: InboxActionStatus]

    public init(entries: [InboxItem] = [], actionStatus: [String: InboxActionStatus] = [:]) {
        let ranked = entries.sorted { left, right in
            if left.blockedItems != right.blockedItems { return left.blockedItems > right.blockedItems }
            switch (left.at, right.at) {
            case let (l?, r?) where l != r: return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            default: return left.id < right.id
            }
        }
        // A request listed twice keeps its higher-ranked listing.
        var seen: Set<String> = []
        self.entries = ranked.filter { seen.insert($0.id).inserted }
        self.actionStatus = actionStatus
    }

    /// How many distinct requests are owed: the Inbox badge and the menu's count.
    public var count: Int { entries.count }

    private enum CodingKeys: String, CodingKey { case entries, actionStatus }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            entries: try container.decodeIfPresent([InboxItem].self, forKey: .entries) ?? [],
            actionStatus: try container.decodeIfPresent([String: InboxActionStatus].self, forKey: .actionStatus) ?? [:])
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(entries, forKey: .entries)
        if !actionStatus.isEmpty { try container.encode(actionStatus, forKey: .actionStatus) }
    }
}
