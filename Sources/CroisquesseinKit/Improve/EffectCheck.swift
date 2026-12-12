import Foundation

/// Compares the stored acceptance baseline with the records captured after the change went in.
public struct EffectCheck: Sendable {
    private let store: Store
    private let clock: any CroisquesseinClock

    public init(store: Store, clock: any CroisquesseinClock = SystemClock()) {
        self.store = store
        self.clock = clock
    }

    public func state() async throws -> ImprovementState {
        try await store.improvementEffects(at: clock.now)
    }

    /// Starts a change the queue and config source cannot confirm. Repeating the mark has no effect.
    @discardableResult
    public func markLanded(_ fingerprint: String) async throws -> Bool {
        try await store.markImprovementLanded(fingerprint, at: clock.now)
    }
}

private struct AcceptedEffect: Codable {
    let category: ImprovementCategory
    let target: String
    let acceptedAt: Date
    let baseline: ImprovementEffect.Sample
    var seenInQueue = false
    var landedAt: Date?
    var landedSHA: String?

    var canMarkLanded: Bool {
        landedAt == nil && !seenInQueue && category != .rulesAndSkills
    }
}

extension Store {
    /// Runs inside the filing transaction, so an accepted improvement always has its original baseline.
    func recordImprovementBaseline(_ candidate: ImprovementCandidate, at acceptedAt: Date, queue: QueueState) throws {
        let fingerprint = candidate.fingerprint
        let sha = fingerprint.category == .rulesAndSkills ? try configState().tools.compactMap(\.target)
            .filter(\.written).max(by: { $0.renderedAt < $1.renderedAt })?.commit?.sha : nil
        let baseline = EffectCheck.sample(
            fingerprint.category, target: fingerprint.target, configSHA: sha, records: try metricsRecords(),
            from: acceptedAt - 30 * 86_400, through: acceptedAt)
        var effect = AcceptedEffect(
            category: fingerprint.category, target: fingerprint.target, acceptedAt: acceptedAt, baseline: baseline)
        if let filed = try filedImprovements().first(where: { $0.fingerprint == fingerprint.key }),
           queue.queueRead.status == .fresh {
            effect.seenInQueue = Self.isListed(filed, in: queue)
        }
        try saveEffect(effect, fingerprint: fingerprint.key)
    }

    /// A good item-boundary read can start the clock for a filed row the work source used to list.
    /// A stale reply or an unread row that might be the filing cannot prove that the row has left.
    func observeImprovementBoundary(_ queue: QueueState) throws {
        guard queue.queueRead.status == .fresh, let readAt = queue.queueRead.readAt else { return }
        try inboxTransaction {
            for (filed, stored) in try effects() {
                guard var effect = stored, effect.landedAt == nil, effect.category != .rulesAndSkills,
                      readAt >= effect.acceptedAt else { continue }
                if Self.isListed(filed, in: queue) {
                    guard !effect.seenInQueue else { continue }
                    effect.seenInQueue = true
                } else {
                    guard effect.seenInQueue,
                          !queue.refusedItems.contains(where: { $0.id == nil || $0.id == filed.rowID }) else { continue }
                    effect.landedAt = readAt
                }
                try saveEffect(effect, fingerprint: filed.fingerprint)
            }
        }
    }

    /// Observed within the successful render transaction. A repeat render of the same hash is not a change.
    func observeImprovementConfig(_ sha: String, at date: Date) throws {
        for (filed, stored) in try effects() {
            guard var effect = stored, effect.category == .rulesAndSkills, effect.landedAt == nil,
                  date >= effect.acceptedAt, sha != effect.baseline.configSHA else { continue }
            effect.landedSHA = sha
            effect.landedAt = date
            try saveEffect(effect, fingerprint: filed.fingerprint)
        }
    }

    fileprivate func markImprovementLanded(_ fingerprint: String, at date: Date) throws -> Bool {
        try inboxTransaction {
            guard let (filed, stored) = try effects().first(where: { $0.0.fingerprint == fingerprint }),
                  var effect = stored, effect.canMarkLanded, date >= effect.acceptedAt else { return false }
            effect.landedAt = date
            try saveEffect(effect, fingerprint: fingerprint)
            try recordDecision(Decision(
                at: date, run: "inbox", item: filed.rowID, repository: filed.repository ?? "", kind: .outcome,
                account: nil, reason: "improvement marked landed by the person at the Mac"))
            return true
        }
    }

    fileprivate func improvementEffects(at now: Date) throws -> ImprovementState {
        let accepted = try effects()
        guard !accepted.isEmpty else { return ImprovementState() }
        let settings = try improvementSettings()
        let records = try metricsRecords()
        let checks = accepted.compactMap { filed, effect -> ImprovementEffect? in
            guard let category = effect?.category ?? ImprovementCategory(rawValue: filed.categoryKey) else { return nil }
            let after = effect?.landedAt.map { start in
                EffectCheck.sample(category, target: effect?.target ?? "", configSHA: effect?.landedSHA,
                                   records: records, from: start, through: now, startedAfterChange: true)
            }
            let verdict: ImprovementEffect.Verdict = if let effect {
                after.map { EffectCheck.verdict(category, baseline: effect.baseline, after: $0, settings: settings) }
                    ?? .waitingForChange
            } else {
                .tooFewItems
            }
            return ImprovementEffect(
                fingerprint: filed.fingerprint, rowID: filed.rowID, repository: filed.repository, category: category,
                target: effect?.target ?? filed.targetKey, acceptedAt: effect?.acceptedAt ?? filed.filedAt,
                landedAt: effect?.landedAt, baseline: effect?.baseline, after: after, verdict: verdict,
                canMarkLanded: effect?.canMarkLanded ?? false)
        }
        return ImprovementState(checks: checks)
    }

    private static func isListed(_ filed: FiledImprovement, in queue: QueueState) -> Bool {
        queue.items.contains { $0.id == filed.rowID && $0.repository == filed.repository }
            || queue.maintainerRows.contains { $0.id == filed.rowID && $0.repository == filed.repository }
    }

    private func effects() throws -> [(FiledImprovement, AcceptedEffect?)] {
        try open().query("""
            SELECT fingerprint, row_id, repository, filed_at, effect_check
            FROM filed_improvements ORDER BY filed_at, fingerprint
            """).compactMap { row in
                guard case .text(let fingerprint) = row[0], case .text(let rowID) = row[1],
                      case .integer(let time) = row[3] else { return nil }
                let repository: String? = if case .text(let value) = row[2] { value } else { nil }
                let effect: AcceptedEffect? = if case .text(let record) = row[4] {
                    try JSONDecoder().decode(AcceptedEffect.self, from: Data(record.utf8))
                } else { nil }
                return (FiledImprovement(fingerprint: fingerprint, rowID: rowID, repository: repository,
                                         filedAt: Date(timeIntervalSince1970: Double(time))), effect)
            }
    }

    private func saveEffect(_ effect: AcceptedEffect, fingerprint: String) throws {
        let record = String(decoding: try JSONEncoder().encode(effect), as: UTF8.self)
        try open().query("UPDATE filed_improvements SET effect_check = ? WHERE fingerprint = ?",
                         [.text(record), .text(fingerprint)])
    }
}

private extension FiledImprovement {
    var categoryKey: String { String(fingerprint.prefix { $0 != "|" }) }
    var targetKey: String { fingerprint.split(separator: "|", maxSplits: 1).dropFirst().first.map(String.init) ?? "" }
}

private extension EffectCheck {
    static func sample(
        _ category: ImprovementCategory, target: String, configSHA: String?, records: MetricsRecords,
        from start: Date, through end: Date, startedAfterChange: Bool = false
    ) -> ImprovementEffect.Sample {
        var records = records
        records.sessions = records.sessions.filter { $0.endedAt <= end }
        func inPeriod(_ session: MetricsRecords.Session) -> Bool {
            session.endedAt > start && (!startedAfterChange || session.startedAt >= start)
        }
        records.closes = records.closes.filter { $0.at <= end }
        records.handoffs = records.handoffs.filter { $0.at <= end }
        records.escalations = records.escalations.filter { $0.at <= end }

        if category == .codeHealth {
            let touching = Set(records.sessions.filter {
                inPeriod($0) && touches(target, diffstat: $0.diffstat)
            }.map(\.item))
            records.sessions = records.sessions.filter { touching.contains($0.item) }
        }

        let commit = category == .rulesAndSkills ? configSHA ?? MetricsQuery.commitName(nil) : nil
        if commit != nil {
            records.sessions = records.sessions.map { session in
                var session = session
                session.commit = session.sourceSHA ?? MetricsQuery.commitName(nil)
                return session
            }
        }
        let metrics = Metrics(records: records, now: end)
        let figures = metrics.figures(from: start, commit: commit, startedAtOrAfter: startedAfterChange ? start : nil)
        let sessions = records.sessions.filter(inPeriod)
        let values: [Double]? = if figures.tooFewItems {
            nil
        } else {
            switch category {
            case .tokens, .codeHealth: figures.tokensPerCompletedItem.map { [Double($0)] }
            case .brief, .rulesAndSkills: figures.firstAttempt.rate.map { [$0] }
            case .tooling: [Double(sessions.filter(\.failedOrCrashed).count) / Double(figures.items)]
            case .dispatch:
                if let escalations = figures.escalation.rate, let handoffs = figures.handoff.rate {
                    [escalations, handoffs]
                } else { nil }
            case .testsAndBuilds:
                if figures.completedItems > 0, sessions.allSatisfy({ $0.leaseHeldSeconds != nil }) {
                    [sessions.compactMap(\.leaseHeldSeconds).reduce(0, +) / Double(figures.completedItems)]
                } else { nil }
            }
        }
        return ImprovementEffect.Sample(items: figures.items, figures: values, configSHA: configSHA)
    }

    static func verdict(
        _ category: ImprovementCategory, baseline: ImprovementEffect.Sample, after: ImprovementEffect.Sample,
        settings: ImprovementSettings
    ) -> ImprovementEffect.Verdict {
        guard after.items >= max(settings.effectItems, MetricsQuery.minimumCount),
              let before = baseline.figures, let after = after.figures else { return .tooFewItems }

        let higherIsBetter = category == .brief || category == .rulesAndSkills
        let margin = Double(settings.effectMarginPercent) / 100
        var improved = false
        for (old, new) in zip(before, after) {
            let better = higherIsBetter ? new - old : old - new
            let threshold = old * margin
            // Include a small rounding allowance so decimal rates exactly on the boundary stay inside it.
            let limit = threshold + max(old.ulp, new.ulp) * 2
            if better < -limit { return .wrongWay }
            if better > limit { improved = true }
        }
        return improved ? .moved : .notMoved
    }

    /// A stat row starts with the path and ends in a padded separator and counts, or "Bin …".
    /// Compact git renames can put the changing segment in braces.
    static func touches(_ target: String, diffstat: String) -> Bool {
        diffstat.split(whereSeparator: \.isNewline).contains { line in
            guard let delimiter = line.range(of: " | ", options: .backwards) else { return false }
            let path = line[..<delimiter.lowerBound].trimmingCharacters(in: .whitespaces).lowercased()
            if path == target { return true }
            if let open = path.firstIndex(of: "{"), let close = path.lastIndex(of: "}"), open < close {
                let names = path[path.index(after: open)..<close].components(separatedBy: " => ")
                if names.count == 2 {
                    let prefix = path[..<open]
                    let suffix = path[path.index(after: close)...]
                    return names.contains { "\(prefix)\($0)\(suffix)" == target }
                }
            }
            return path.components(separatedBy: " => ").contains(target)
        }
    }
}
