import Foundation

/// The inbox at the instant of the enclosing snapshot, most recent first.
public struct InboxState: Codable, Equatable, Sendable {
    public let entries: [InboxItem]
    public let actionStatus: [String: InboxActionStatus]

    public init(entries: [InboxItem] = [], actionStatus: [String: InboxActionStatus] = [:]) {
        self.entries = entries.sorted {
            let left = $0.at ?? .distantPast
            let right = $1.at ?? .distantPast
            if left == right { return $0.id < $1.id }
            return left > right
        }
        self.actionStatus = actionStatus
    }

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
