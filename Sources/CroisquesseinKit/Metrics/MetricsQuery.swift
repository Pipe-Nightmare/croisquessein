import Foundation

/// Reads the records the figures come from out of the store and works them out (S-55): sessions
/// (S-21), outcomes (S-41), hand-offs (S-22), tier failures (S-48), dispatch decisions with the tier
/// their inputs read (S-75), and each cooldown's inferred usage figure (S-27). Later slices take
/// their median and their minimum count from here too, so two views never disagree (S-60).
public struct MetricsQuery: Sendable {
    /// The fewest items a set of figures needs before it shows a rate ([D-54](../../../DECISIONS.md)).
    public static let minimumCount = 3

    public let store: Store
    public let clock: any CroisquesseinClock
    public let minimumItems: Int

    public init(store: Store, clock: any CroisquesseinClock, minimumItems: Int = MetricsQuery.minimumCount) {
        self.store = store
        self.clock = clock
        self.minimumItems = minimumItems
    }

    /// Every account's figures now.
    public func state() async throws -> MetricsState {
        Metrics(records: try await records(), now: clock.now, minimumItems: minimumItems).state
    }

    /// The stored records the figures are worked out from.
    public func records() async throws -> MetricsRecords {
        try await store.metricsRecords()
    }

    /// The name a session's commit is split under: its sha, with ` (dirty)`, or `no commit`.
    public static func commitName(_ commit: SourceCommit?) -> String {
        commit?.description ?? "no commit"
    }

    /// Each failure that made an item's second at one tier (`Tiers.failuresToMoveUp`): the move up,
    /// or the park at tier 3.
    static func escalations(_ failures: [(item: String, tier: Int, at: Date)]) -> [MetricsRecords.Event] {
        var counts: [String: Int] = [:]
        var escalations: [MetricsRecords.Event] = []
        for failure in failures {
            let key = "\(failure.item)\u{0}\(failure.tier)"
            counts[key, default: 0] += 1
            if counts[key] == Tiers.failuresToMoveUp { escalations.append(.init(item: failure.item, at: failure.at)) }
        }
        return escalations
    }

    /// The middle of `values`, or the mean of the middle two; nil when there are none.
    public static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}

extension Store {
    /// A consistent read that can also participate in the transaction that accepts an improvement.
    func metricsRecords() throws -> MetricsRecords {
        let stored = try sessions()
        var records = MetricsRecords()
        records.launches = try attempts().map {
            .init(identity: $0.identity, start: $0.startedAt, end: $0.endedAt, outcome: $0.reportedOutcome,
                  exit: $0.exit, prepared: $0.preparedCommit != nil,
                  observedModel: $0.attemptUsage?.observations.compactMap(\.model).first,
                  usage: $0.attemptUsage, tokens: $0.usage)
        }
        for lease in try interruptedLeases() where !lease.captured {
            if let running = lease.running, let identity = running.attempt {
                records.launches.append(.init(identity: identity, start: running.startedAt))
            }
        }
        // The usage command stores one validated observation alongside the run.
        // Read it once regardless of how many sessions share that folder.
        let runs = Set(records.launches.map { $0.identity.run })
        let folders = Set(stored.compactMap { session in
            session.folder.map { URL(fileURLWithPath: $0).deletingLastPathComponent().deletingLastPathComponent() }
        })
        for folder in folders where runs.contains(folder.lastPathComponent) {
            let file = folder.appendingPathComponent("parent-usage.json")
            if FileManager.default.fileExists(atPath: file.path) {
                let parent = try ParentUsage.read(file, run: folder.lastPathComponent)
                if let previous = records.parents[parent.run], parent != previous { throw CocoaError(.coderReadCorrupt) }
                records.parents[parent.run] = parent
            }
        }
        records.sessions = stored.map { session in
            MetricsRecords.Session(
                item: session.item, account: session.account, startedAt: session.startedAt, endedAt: session.endedAt,
                tokens: session.tokens.total, commit: MetricsQuery.commitName(session.configCommit),
                runaway: session.runaway != nil, sourceSHA: session.configCommit?.sha,
                diffstat: session.diffstat, failedOrCrashed: session.exit.name == "failed" || session.exit.name == "crashed",
                leaseHeldSeconds: session.leaseHeldSeconds)
        }
        var items: [String] = []
        for session in stored where !items.contains(session.item) { items.append(session.item) }
        for item in items {
            let actions = try outcomes(item: item)
            records.stageActions += actions
            for action in actions where action.step == .closed {
                records.closes.append(.init(item: item, at: action.at))
            }
            for handoff in try handoffs(item: item) {
                records.handoffs.append(.init(item: item, at: handoff.createdAt, account: handoff.from))
            }
            let history = try decisions(item: item)
            records.dispositions += history.filter { ($0.run == "inbox" && $0.kind == .park) || $0.kind == .unpark }
            for decision in history where decision.kind == .dispatch {
                records.dispatches.append(.init(item: item, at: decision.at, tier: decision.inputs?.item.tier))
            }
        }
        records.escalations = MetricsQuery.escalations(try allTierFailures())
        for account in Provider.allCases {
            for snapshot in try usageHistory(for: account, sources: [.inferred]) {
                for window in snapshot.windows where window.usedPercent >= 100 {
                    guard let until = window.resetsAt, until > snapshot.observedAt else { continue }
                    records.cooldowns.append(.init(account: account, since: snapshot.observedAt, until: until))
                }
            }
        }
        return records
    }

    /// Every tier failure (S-48) in every repository, oldest first.
    func allTierFailures() throws -> [(item: String, tier: Int, at: Date)] {
        try open().query("SELECT item, tier, at FROM tier_failures ORDER BY at, id").compactMap { row in
            guard row.count == 3, case .text(let item) = row[0], case .integer(let tier) = row[1],
                  case .integer(let at) = row[2] else { return nil }
            return (item, Int(tier), Date(timeIntervalSince1970: TimeInterval(at)))
        }
    }
}
