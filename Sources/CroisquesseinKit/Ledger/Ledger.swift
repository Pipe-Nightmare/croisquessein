import Foundation

/// Where each account's usage figures are read from. Both are settings, stored as JSON under
/// `usage.settings` in the `settings` table. A path starting `~/` is in the user's home; empty
/// means no source, and the account's windows read "no data".
public struct UsageSettings: Codable, Equatable, Sendable {
    /// The file Claude Code's status line command saves its JSON to (docs/ADAPTERS.md, Usage sources).
    public var claudeStatusFile: String
    /// Codex's sessions folder.
    public var codexSessions: String

    public static let defaultClaudeStatusFile = "~/.claude/croisquessein-status.json"
    public static let defaultCodexSessions = "~/.codex/sessions"
    /// The `settings` key the usage sources are stored under.
    public static let settingKey = "usage.settings"

    public init(
        claudeStatusFile: String = UsageSettings.defaultClaudeStatusFile,
        codexSessions: String = UsageSettings.defaultCodexSessions
    ) {
        self.claudeStatusFile = claudeStatusFile
        self.codexSessions = codexSessions
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        claudeStatusFile = try container.decodeIfPresent(String.self, forKey: .claudeStatusFile)
            ?? Self.defaultClaudeStatusFile
        codexSessions = try container.decodeIfPresent(String.self, forKey: .codexSessions) ?? Self.defaultCodexSessions
    }

    private enum CodingKeys: String, CodingKey {
        case claudeStatusFile, codexSessions
    }

    /// One source per set path. A relative path is taken from `base`, `~/` from `home`.
    public func sources(home: URL, base: URL? = nil, clock: any CroisquesseinClock) -> [any UsageSource] {
        var sources: [any UsageSource] = []
        if let file = Self.url(claudeStatusFile, home: home, base: base ?? home) {
            sources.append(ClaudeUsageSource(file: file, clock: clock))
        }
        if let folder = Self.url(codexSessions, home: home, base: base ?? home) {
            sources.append(CodexUsageSource(sessions: folder))
        }
        return sources
    }

    static func url(_ path: String, home: URL, base: URL) -> URL? {
        let path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.isEmpty { return nil }
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home.appendingPathComponent(String(path.dropFirst(2))).standardizedFileURL }
        if path.hasPrefix("/") { return URL(fileURLWithPath: path).standardizedFileURL }
        return base.appendingPathComponent(path).standardizedFileURL
    }
}

/// The usage ledger: reads each account's usage source, keeps every snapshot in the store with
/// its source and time, and holds the newest one per account as `state` (SPEC.md, Usage ledger
/// and session rules). A read that fails keeps the last good snapshot and records why.
///
/// The newest snapshot wins whole: a window it does not name reads "no data", even when an older
/// snapshot named it, because Claude Code drops a window once it resets and a weekly-only Codex
/// plan has no five-hour window at all.
public actor Ledger {
    public private(set) var state: LedgerState
    private let store: Store
    private let sources: [any UsageSource]
    private let clock: any CroisquesseinClock

    /// Opens the ledger over `store`, starting from the newest stored snapshot of each account.
    public init(store: Store, sources: [any UsageSource], clock: any CroisquesseinClock) async throws {
        self.store = store
        self.sources = sources
        self.clock = clock
        var accounts: [AccountUsage] = []
        for provider in Provider.allCases {
            var account = AccountUsage(provider: provider)
            account.snapshot = try await store.latestUsage(for: provider)
            if !sources.contains(where: { $0.provider == provider }) { account.note = "no usage source set" }
            accounts.append(account)
        }
        state = LedgerState(accounts: accounts)
    }

    /// Reads every source once. A new snapshot is stored and, when it is newer than the account's
    /// current one, replaces it; a failure keeps the current one and records why.
    @discardableResult
    public func refresh() async -> LedgerState {
        for source in sources {
            let read = await source.read()
            let now = clock.now
            update(source.provider) { account in
                switch read {
                case .snapshot(let snapshot):
                    account.readAt = now
                    account.note = nil
                    account.failure = nil
                    if account.snapshot.map({ snapshot.observedAt >= $0.observedAt }) ?? true {
                        account.snapshot = snapshot
                    }
                case .nothing(let why):
                    account.readAt = now
                    account.note = why
                    account.failure = nil
                case .failed(let why):
                    account.failure = UsageFailure(at: now, reason: why)
                }
            }
            if let snapshot = read.snapshot {
                do {
                    try await store.recordUsage(snapshot)
                } catch {
                    update(source.provider) {
                        $0.failure = UsageFailure(at: now, reason: "could not store the snapshot: \(error)")
                    }
                }
            }
        }
        return state
    }

    private func update(_ provider: Provider, _ change: (inout AccountUsage) -> Void) {
        guard let index = state.accounts.firstIndex(where: { $0.provider == provider }) else { return }
        change(&state.accounts[index])
    }
}

// MARK: - Store

extension Store {
    /// Settings → usage sources, or the defaults until the user sets them.
    public func usageSettings() throws -> UsageSettings {
        guard let text = try setting(UsageSettings.settingKey) else { return UsageSettings() }
        return try JSONDecoder().decode(UsageSettings.self, from: Data(text.utf8))
    }

    public func setUsageSettings(_ settings: UsageSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: UsageSettings.settingKey)
    }

    /// Stores `snapshot`, one row per window. Storing the same account, source and time again
    /// replaces that snapshot's rows.
    public func recordUsage(_ snapshot: UsageSnapshot) throws {
        let connection = try open()
        let key: [SQLValue] = [
            .text(snapshot.provider.rawValue), .text(snapshot.source.rawValue),
            .integer(UsageUnits.milliseconds(snapshot.observedAt)),
        ]
        try connection.execute("BEGIN IMMEDIATE")
        do {
            try connection.query(
                "DELETE FROM usage_windows WHERE provider = ? AND source = ? AND observed_at = ?", key)
            for window in snapshot.windows {
                try connection.query(
                    """
                    INSERT INTO usage_windows (provider, source, observed_at, window, used_hundredths, resets_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    key + [
                        .text(window.kind.rawValue), .integer(UsageUnits.hundredths(window.usedPercent)),
                        window.resetsAt.map { .integer(UsageUnits.milliseconds($0)) } ?? .null,
                    ])
            }
            try connection.execute("COMMIT")
        } catch {
            try? connection.execute("ROLLBACK")
            throw error
        }
    }

    /// Every stored snapshot of `provider`, oldest first.
    public func usageHistory(for provider: Provider) throws -> [UsageSnapshot] {
        try usageSnapshots(provider, newestOnly: false)
    }

    /// The newest stored snapshot of `provider`, or nil when none is stored.
    public func latestUsage(for provider: Provider) throws -> UsageSnapshot? {
        try usageSnapshots(provider, newestOnly: true).last
    }

    private func usageSnapshots(_ provider: Provider, newestOnly: Bool) throws -> [UsageSnapshot] {
        let newest = newestOnly
            ? " AND observed_at = (SELECT MAX(observed_at) FROM usage_windows WHERE provider = ?1)" : ""
        let rows = try open().query(
            """
            SELECT source, observed_at, window, used_hundredths, resets_at FROM usage_windows
            WHERE provider = ?1\(newest) ORDER BY observed_at, source, window
            """,
            [.text(provider.rawValue)])
        var snapshots: [UsageSnapshot] = []
        for row in rows {
            guard row.count == 5, case .text(let sourceName) = row[0],
                  let source = UsageSnapshot.Source(rawValue: sourceName),
                  case .integer(let observed) = row[1], case .text(let windowName) = row[2],
                  let kind = UsageWindowKind(rawValue: windowName), case .integer(let hundredths) = row[3]
            else { continue }
            var reset: Date?
            if case .integer(let milliseconds) = row[4] { reset = UsageUnits.date(milliseconds: milliseconds) }
            let window = UsageWindow(kind: kind, usedPercent: UsageUnits.percent(hundredths: hundredths), resetsAt: reset)
            let observedAt = UsageUnits.date(milliseconds: observed)
            if let last = snapshots.last, last.source == source, last.observedAt == observedAt {
                snapshots[snapshots.count - 1] = UsageSnapshot(
                    provider: provider, source: source, observedAt: observedAt, windows: last.windows + [window])
            } else {
                snapshots.append(UsageSnapshot(
                    provider: provider, source: source, observedAt: observedAt, windows: [window]))
            }
        }
        return snapshots
    }
}
