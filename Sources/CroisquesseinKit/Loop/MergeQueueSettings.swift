import Foundation

/// Settings → Runs → Merge queues (D-56). Repository is the exact name from the work source.
public struct MergeQueueSettings: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Sendable {
        public var repository: String
        public var key: String
        public var home: String

        public init(repository: String, key: String, home: String) {
            self.repository = repository
            self.key = key
            self.home = home
        }
    }

    public enum Refusal: String, Error, CaseIterable, CustomStringConvertible {
        case repositoryName, emptyKey, relativeHome, duplicateRepository, duplicateKey

        public var description: String {
            switch self {
            case .repositoryName: "Enter the repository as owner/name."
            case .emptyKey: "Enter a Lockkeeper key."
            case .relativeHome: "Start the status folder with / or ~/."
            case .duplicateRepository: "Each repository can have only one status folder."
            case .duplicateKey: "Each Lockkeeper key can be used only once."
            }
        }
    }

    public static let settingKey = "runs.mergeQueues"
    public var rows: [Row]

    public init(rows: [Row] = []) {
        self.rows = rows
    }

    public func validated() throws(Refusal) -> Self {
        var repositories = Set<String>()
        var keys = Set<String>()
        var rows: [Row] = []
        for row in self.rows {
            let repository = row.repository.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = row.key.trimmingCharacters(in: .whitespacesAndNewlines)
            let home = row.home.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = repository.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }),
                  !repository.contains(where: \.isWhitespace) else { throw .repositoryName }
            guard !key.isEmpty else { throw .emptyKey }
            guard home.hasPrefix("/") || home.hasPrefix("~/") || home == "~",
                  !home.utf8.contains(0) else { throw .relativeHome }
            guard repositories.insert(repository).inserted else { throw .duplicateRepository }
            guard keys.insert(key).inserted else { throw .duplicateKey }
            rows.append(Row(repository: repository, key: key, home: home))
        }
        return Self(rows: rows)
    }

    func locations(home: URL) -> [String: QueueStatusLocation] {
        Dictionary(uniqueKeysWithValues: rows.map { row in
            (row.repository, QueueStatusLocation(key: row.key, home: CheckoutSettings.resolve(row.home, home: home)))
        })
    }

    func issues(home: URL, at date: Date) -> [String: QueueStatusIssue] {
        var issues: [String: QueueStatusIssue] = [:]
        for (repository, location) in locations(home: home) {
            do {
                _ = try QueueObservation.read(location, at: date)
            } catch {
                issues[repository] = error
            }
        }
        return issues
    }
}

extension Store {
    public func mergeQueueSettings() throws -> MergeQueueSettings {
        guard let text = try setting(MergeQueueSettings.settingKey) else { return MergeQueueSettings() }
        return try JSONDecoder().decode(MergeQueueSettings.self, from: Data(text.utf8)).validated()
    }

    public func setMergeQueueSettings(_ settings: MergeQueueSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let rows = try settings.validated()
        let text = String(decoding: try encoder.encode(rows), as: UTF8.self)
        try setSetting(text, for: MergeQueueSettings.settingKey)
    }
}
