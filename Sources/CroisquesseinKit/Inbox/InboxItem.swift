import Foundation

/// One current request for human attention, with the evidence that was available at its source.
public struct InboxItem: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case improvementCandidate
        case deferredDecision, gateDigest, built, runawayStop, handoffLimit, tierFailure, failedCanary, awaitingMerge
    }

    public let id: String
    public let kind: Kind
    public let subject: String
    public let title: String?
    public let repository: String?
    public let at: Date?
    public let reason: String
    public let lastOutput: String?
    public let snapshotDiff: String?
    public let blockedItems: Int
    public let sightingCount: Int?

    public init(
        id: String, kind: Kind, subject: String, title: String? = nil, repository: String? = nil, at: Date? = nil,
        reason: String, lastOutput: String? = nil, snapshotDiff: String? = nil, blockedItems: Int = 0,
        sightingCount: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.subject = subject
        self.title = title
        self.repository = repository
        self.at = at
        self.reason = reason
        self.lastOutput = lastOutput
        self.snapshotDiff = snapshotDiff
        self.blockedItems = blockedItems
        self.sightingCount = sightingCount
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, subject, title, repository, at, reason, lastOutput, snapshotDiff, blockedItems, sightingCount
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            kind: try container.decode(Kind.self, forKey: .kind),
            subject: try container.decode(String.self, forKey: .subject),
            title: try container.decodeIfPresent(String.self, forKey: .title),
            repository: try container.decodeIfPresent(String.self, forKey: .repository),
            at: try container.decodeIfPresent(String.self, forKey: .at).map {
                try ISO8601Text.date($0, key: .at, in: container)
            },
            reason: try container.decode(String.self, forKey: .reason),
            lastOutput: try container.decodeIfPresent(String.self, forKey: .lastOutput),
            snapshotDiff: try container.decodeIfPresent(String.self, forKey: .snapshotDiff),
            blockedItems: try container.decodeIfPresent(Int.self, forKey: .blockedItems) ?? 0,
            sightingCount: try container.decodeIfPresent(Int.self, forKey: .sightingCount))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(subject, forKey: .subject)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(repository, forKey: .repository)
        try container.encodeIfPresent(at.map(ISO8601Text.text), forKey: .at)
        try container.encode(reason, forKey: .reason)
        try container.encodeIfPresent(lastOutput, forKey: .lastOutput)
        try container.encodeIfPresent(snapshotDiff, forKey: .snapshotDiff)
        try container.encode(blockedItems, forKey: .blockedItems)
        try container.encodeIfPresent(sightingCount, forKey: .sightingCount)
    }
}
