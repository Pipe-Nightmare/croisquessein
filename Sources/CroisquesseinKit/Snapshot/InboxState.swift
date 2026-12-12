import Foundation

/// The inbox at the instant of the enclosing snapshot, most recent first.
public struct InboxState: Codable, Equatable, Sendable {
    public let entries: [InboxItem]

    public init(entries: [InboxItem] = []) {
        self.entries = entries.sorted {
            let left = $0.at ?? .distantPast
            let right = $1.at ?? .distantPast
            if left == right { return $0.id < $1.id }
            return left > right
        }
    }

    private enum CodingKeys: String, CodingKey { case entries }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(entries: try container.decodeIfPresent([InboxItem].self, forKey: .entries) ?? [])
    }
}
