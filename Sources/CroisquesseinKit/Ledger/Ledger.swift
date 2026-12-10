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
/// The newest reported snapshot wins whole: a window it does not name reads "no data", even when
/// an older snapshot named it, because Claude Code drops a window once it resets and a weekly-only
/// Codex plan has no five-hour window at all.
///
/// A limit error (S-27) outranks any report: its window reads 100% *inferred* and the account
/// cools until the reset. At or after the reset one usage probe runs, the first time the ledger
/// is refreshed or asked whether the account may work; a clear probe returns it to work, and one
/// still showing the limit cools it until the next reset. Cooldowns are stored, so a relaunch
/// keeps them.
///
/// Each account's usage eligibility (S-28: cooling, reserve, weekly pacing) and next reset (S-30)
/// are judged under the stored account rules at every read, limit error and question, and kept in
/// `state`.
public actor Ledger {
    public private(set) var state: LedgerState
    private let store: Store
    private let sources: [any UsageSource]
    private let probes: [Provider: UsageProbe]
    private let clock: any CroisquesseinClock
    private var probing: Set<Provider> = []

    /// Opens the ledger over `store`, starting from the newest stored reported snapshot and the
    /// stored cooldown of each account. `probes` defaults to one per source, reading it once.
    public init(
        store: Store, sources: [any UsageSource], probes: [UsageProbe]? = nil, clock: any CroisquesseinClock
    ) async throws {
        self.store = store
        self.sources = sources
        self.clock = clock
        var byProvider: [Provider: UsageProbe] = [:]
        for probe in probes ?? sources.map(UsageProbe.init(source:)) where byProvider[probe.provider] == nil {
            byProvider[probe.provider] = probe
        }
        self.probes = byProvider
        let cooldowns = try await store.cooldowns()
        var accounts: [AccountUsage] = []
        for provider in Provider.allCases {
            var account = AccountUsage(provider: provider)
            account.snapshot = try await store.latestUsage(for: provider, sources: Self.reportedSources)
            account.cooldown = cooldowns[provider]
            if !sources.contains(where: { $0.provider == provider }) { account.note = "no usage source set" }
            accounts.append(account)
        }
        state = LedgerState(accounts: accounts)
    }

    /// The sources whose snapshots are read whole as the account's figures. An inferred figure is
    /// a cooldown's, never a snapshot to read.
    private static let reportedSources: Set<UsageSnapshot.Source> = [.reported, .estimated]

    /// Reads every source once, then runs any probe now due. A new snapshot is stored and, when it
    /// is newer than the account's current one, replaces it; a failure keeps the current one and
    /// records why.
    @discardableResult
    public func refresh() async -> LedgerState {
        for source in sources {
            let read = await source.read()
            await take(read, for: source.provider, at: clock.now)
        }
        for provider in Provider.allCases {
            await probeIfDue(provider)
        }
        await assessAll()
        return state
    }

    /// Records a limit error: the window it names (or the best match) reads 100% inferred and the
    /// account cools until the stated reset, or the estimate when none was stated. The inferred
    /// figure is stored like any snapshot.
    @discardableResult
    public func recordLimit(_ error: LimitError) async -> Cooldown {
        let history = (try? await store.usageHistory(for: error.provider, sources: Self.reportedSources)) ?? []
        let cooldown = Cooldown.start(error, history: history)
        await cool(error.provider, cooldown, reason: "limit error; reset \(cooldown.basis.rawValue)")
        await assessAll()
        return cooldown
    }

    /// Whether `provider`'s usage lets it take new work now: cooling, the reserve and weekly
    /// pacing under the stored account rules. Once a cooldown's reset has passed, the probe runs
    /// first, once, so the answer never sends work to an account still at its limit.
    public func eligibility(for provider: Provider) async -> Eligibility {
        await probeIfDue(provider)
        await assessAll()
        return state.account(provider)?.eligibility ?? .eligible
    }

    /// Every reason `provider` may not take new work now: its pause and canary from the store,
    /// then its usage (`eligibility(for:)`). A pause or canary the store cannot give refuses the
    /// account, naming why, rather than guessing.
    public func accountEligibility(for provider: Provider) async -> Eligibility {
        let usage = await eligibility(for: provider)
        do {
            let paused = try await store.accounts().first { $0.provider == provider }?.paused ?? false
            let canary = try await store.canaryRecord(provider).eligibility
            return Eligibility.decide(paused: paused, canary: canary, usage: usage)
        } catch {
            return Eligibility([.unreadable("\(error)")] + usage.refusals)
        }
    }

    /// What a ready item waits for (S-30), among `accounts`, the ones that could take it: those
    /// `accountEligibility(for:)` lets take it now, or the earliest moment one would be.
    public func itemWait(accounts: [Provider] = Provider.allCases) async -> ItemWait {
        var judged: [(provider: Provider, eligibility: Eligibility, usage: AccountUsage)] = []
        for provider in accounts {
            let eligibility = await accountEligibility(for: provider)
            judged.append((provider, eligibility, state.account(provider) ?? AccountUsage(provider: provider)))
        }
        return ResetSchedule.wait(judged, at: clock.now)
    }

    /// Judges every account's usage under the stored rules, or the defaults when they cannot be
    /// read, and finds each next reset (S-30).
    private func assessAll() async {
        let rules = (try? await store.accountRules()) ?? AccountRules()
        let now = clock.now
        for provider in Provider.allCases {
            update(provider) {
                $0.eligibility = Eligibility.usage($0, rule: rules[provider], at: now)
                $0.nextReset = ResetSchedule.nextReset($0, at: now)
            }
        }
    }

    /// Runs the probe for `provider` when its cooldown's reset has passed and no probe for it is
    /// running. With no probe, the reset alone returns the account to work.
    private func probeIfDue(_ provider: Provider) async {
        guard let cooldown = state.account(provider)?.cooldown, clock.now >= cooldown.until,
              !probing.contains(provider) else { return }
        probing.insert(provider)
        defer { probing.remove(provider) }
        guard let probe = probes[provider] else {
            await clear(provider, cooldown, reason: "the reset has passed; no usage probe is set")
            return
        }
        let read = await probe.run()
        let now = clock.now
        await take(read, for: provider, at: now)
        if let next = cooldown.probed(read, at: now) {
            await cool(provider, next, reason: "the probe still showed the limit")
        } else {
            let found: String
            switch read {
            case .snapshot(let snapshot):
                if let figure = snapshot.window(cooldown.window), snapshot.observedAt >= cooldown.until {
                    found = "found \(Self.percent(figure.usedPercent)) \(snapshot.source.rawValue)"
                } else {
                    found = "found no figure for the window since the reset"
                }
            case .nothing(let why): found = "gave no figure: \(why)"
            case .failed(let why): found = "failed: \(why)"
            }
            await clear(provider, cooldown, reason: "the probe \(found)")
        }
    }

    /// `40%`, `37.5%`: a percentage as the cooldown log writes it, the same in every locale.
    static func percent(_ value: Double) -> String {
        value.rounded() == value ? "\(Int(value))%" : "\(value)%"
    }

    private func take(_ read: UsageRead, for provider: Provider, at now: Date) async {
        update(provider) { account in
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
        if let snapshot = read.snapshot { await record(snapshot, for: provider, at: now) }
    }

    private func cool(_ provider: Provider, _ cooldown: Cooldown, reason: String) async {
        update(provider) {
            $0.cooldown = cooldown
            $0.cooldownLog.append(CooldownEvent(
                at: cooldown.since, kind: .cooling, window: cooldown.window, until: cooldown.until, reason: reason))
        }
        await record(
            UsageSnapshot(provider: provider, source: .inferred, observedAt: cooldown.since, windows: [cooldown.figure]),
            for: provider, at: cooldown.since)
        await saveCooldowns(at: cooldown.since)
    }

    private func clear(_ provider: Provider, _ cooldown: Cooldown, reason: String) async {
        let now = clock.now
        update(provider) {
            $0.cooldown = nil
            $0.cooldownLog.append(CooldownEvent(at: now, kind: .backAtWork, window: cooldown.window, reason: reason))
        }
        await saveCooldowns(at: now)
    }

    private func record(_ snapshot: UsageSnapshot, for provider: Provider, at now: Date) async {
        do {
            try await store.recordUsage(snapshot)
        } catch {
            update(provider) { $0.failure = UsageFailure(at: now, reason: "could not store the snapshot: \(error)") }
        }
    }

    private func saveCooldowns(at now: Date) async {
        var cooldowns: [Provider: Cooldown] = [:]
        for account in state.accounts { cooldowns[account.provider] = account.cooldown }
        do {
            try await store.setCooldowns(cooldowns)
        } catch {
            for provider in Provider.allCases {
                update(provider) { $0.failure = UsageFailure(at: now, reason: "could not store the cooldown: \(error)") }
            }
        }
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

    /// The `settings` key each account's cooldown is stored under (S-27).
    public static let cooldownsKey = "usage.cooldowns"

    /// Each cooling account's cooldown, as last stored.
    public func cooldowns() throws -> [Provider: Cooldown] {
        guard let text = try setting(Self.cooldownsKey) else { return [:] }
        let stored = try JSONDecoder().decode([String: Cooldown].self, from: Data(text.utf8))
        var cooldowns: [Provider: Cooldown] = [:]
        for (name, cooldown) in stored {
            if let provider = Provider(rawValue: name) { cooldowns[provider] = cooldown }
        }
        return cooldowns
    }

    public func setCooldowns(_ cooldowns: [Provider: Cooldown]) throws {
        guard !cooldowns.isEmpty else { return try setSetting(nil, for: Self.cooldownsKey) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let stored = Dictionary(uniqueKeysWithValues: cooldowns.map { ($0.key.rawValue, $0.value) })
        try setSetting(String(decoding: try encoder.encode(stored), as: UTF8.self), for: Self.cooldownsKey)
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

    /// Every stored snapshot of `provider` from `sources` (all of them by default), oldest first.
    public func usageHistory(
        for provider: Provider, sources: Set<UsageSnapshot.Source> = Store.allUsageSources
    ) throws -> [UsageSnapshot] {
        try usageSnapshots(provider, sources: sources, newestOnly: false)
    }

    /// The newest stored snapshot of `provider` from `sources`, or nil when none is stored.
    public func latestUsage(
        for provider: Provider, sources: Set<UsageSnapshot.Source> = Store.allUsageSources
    ) throws -> UsageSnapshot? {
        try usageSnapshots(provider, sources: sources, newestOnly: true).last
    }

    public static let allUsageSources: Set<UsageSnapshot.Source> = [.reported, .estimated, .inferred]

    private func usageSnapshots(
        _ provider: Provider, sources: Set<UsageSnapshot.Source>, newestOnly: Bool
    ) throws -> [UsageSnapshot] {
        let names = sources.map(\.rawValue).sorted()
        let list = names.indices.map { "?\($0 + 2)" }.joined(separator: ", ")
        let newest = newestOnly
            ? " AND observed_at = (SELECT MAX(observed_at) FROM usage_windows WHERE provider = ?1 AND source IN (\(list)))"
            : ""
        let rows = try open().query(
            """
            SELECT source, observed_at, window, used_hundredths, resets_at FROM usage_windows
            WHERE provider = ?1 AND source IN (\(list))\(newest) ORDER BY observed_at, source, window
            """,
            [.text(provider.rawValue)] + names.map { .text($0) })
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
