import Foundation

/// The review at an item boundary. More than one reason can apply to the same boundary.
public struct MilestoneDigest: Codable, Equatable, Sendable {
    /// The number taken across the run and since the previous checkpoint, respectively.
    public var taken: Int
    public var sinceGate: Int
    /// The first position after the preceding checkpoint, in the zero-based run history.
    var previousBoundaryCount: Int { taken - sinceGate }
    public var intervalReached: Bool
    public var emptiedVersion: String?
    public var imminentStop: RunStop?
    public var decisions: [OwedDecision]
    public var awaitingAcceptance: [GateRow]

    // Historic digests and milestones without candidates omit this field.
    public var improvementCandidates: [ImprovementCandidate.Summary]?

    public init(
        taken: Int, sinceGate: Int, intervalReached: Bool, emptiedVersion: String? = nil, imminentStop: RunStop? = nil,
        decisions: [OwedDecision], awaitingAcceptance: [GateRow],
        improvementCandidates: [ImprovementCandidate.Summary] = []
    ) {
        self.taken = taken
        self.sinceGate = sinceGate
        self.intervalReached = intervalReached
        self.emptiedVersion = emptiedVersion
        self.imminentStop = imminentStop
        self.decisions = decisions
        self.awaitingAcceptance = awaitingAcceptance
        self.improvementCandidates = improvementCandidates.isEmpty ? nil : improvementCandidates
    }
}

public struct MilestoneSettings: Codable, Equatable, Sendable {
    public static let settingKey = "runs.milestones"
    public static let defaultItemInterval = 5
    public var itemInterval: Int

    public init(itemInterval: Int = Self.defaultItemInterval) {
        self.itemInterval = max(1, itemInterval)
    }

    private enum CodingKeys: String, CodingKey { case itemInterval }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(itemInterval: try container.decodeIfPresent(Int.self, forKey: .itemInterval) ?? Self.defaultItemInterval)
    }
}

extension Store {
    public func milestoneSettings() throws -> MilestoneSettings {
        guard let text = try setting(MilestoneSettings.settingKey) else { return MilestoneSettings() }
        return try JSONDecoder().decode(MilestoneSettings.self, from: Data(text.utf8))
    }

    public func setMilestoneSettings(_ settings: MilestoneSettings) throws {
        let data = try JSONEncoder().encode(settings)
        try setSetting(String(decoding: data, as: UTF8.self), for: MilestoneSettings.settingKey)
    }
}

extension RunFolder {
    public static let digestFile = "digests.jsonl"

    /// Each milestone in one typed line, beside the run's item and stop ledger.
    func append(digest: MilestoneDigest) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let path = url.appendingPathComponent(Self.digestFile)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let line = try encoder.encode(digest) + Data("\n".utf8)
        guard FileManager.default.fileExists(atPath: path.path) else {
            try line.write(to: path, options: .atomic)
            return
        }
        let handle = try FileHandle(forWritingTo: path)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }

    public static func digests(runFolder: URL) throws -> [MilestoneDigest] {
        let path = runFolder.appendingPathComponent(digestFile)
        guard FileManager.default.fileExists(atPath: path.path) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try String(contentsOf: path, encoding: .utf8).split(separator: "\n")
            .map { try decoder.decode(MilestoneDigest.self, from: Data($0.utf8)) }
    }
}
