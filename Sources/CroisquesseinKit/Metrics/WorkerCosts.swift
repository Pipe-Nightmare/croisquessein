import Foundation

/// One closure cohort, with every observed component of its items, including earlier attempts.
/// No counterfactual savings are inferred from routing hints or unlike workloads.
public struct WorkerCosts: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case landed, pending, abandoned, failed }

    public struct Group: Hashable, Codable, Sendable {
        public let status: Status
        public let startingTier: QueueItem.WorkerTier?
        public let launchTier: QueueItem.WorkerTier?
        public let skill: String?
        public let model: String?
        public let effort: String?
        public let config: String?
        public let stage: String
    }

    public struct Total: Codable, Equatable, Sendable {
        public let items: Int
        public let executions: Int
        public let completeExecutions: Int
        public let observedTokens: Int?
        public let allowanceUnits: Double?
        public let currency: Money?

        public struct Money: Codable, Equatable, Sendable {
            public let code: String
            public let amount: Double
        }

        init(_ rows: [Row]) {
            items = Set(rows.map(\.key)).count
            executions = Set(rows.map(\.execution)).count
            completeExecutions = executions - Set(rows.filter { !$0.complete }.map(\.execution)).count
            let values = rows.compactMap(\.tokens)
            var sum = 0
            observedTokens = !values.isEmpty && values.allSatisfy {
                guard $0 >= 0, $0 <= Int.max - sum else { return false }
                sum += $0
                return true
            } ? sum : nil
            let estimates = rows.compactMap(\.units)
            let units = estimates.reduce(0, +)
            allowanceUnits = estimates.count == rows.count && units.isFinite ? units : nil
            let amounts = rows.compactMap(\.money)
            let amount = amounts.map(\.amount).reduce(0, +)
            if let code = amounts.first?.code, amounts.count == rows.count, amount.isFinite,
               amounts.allSatisfy({ $0.code == code }) {
                currency = Money(code: code, amount: amount)
            } else { currency = nil }
        }
    }

    public struct Component: Codable, Equatable, Sendable {
        public let group: Group
        public let total: Total
    }

    public struct Cohort: Codable, Equatable, Sendable {
        public let status: Status
        public let startingTier: QueueItem.WorkerTier?
        public let total: Total
        public let tokensPerLanding: Double?
        public let unitsPerLanding: Double?
    }

    public struct Overhead: Codable, Equatable, Sendable {
        public let run: String
        public let model: String?
        public let inclusive: Bool
        public let observedTokens: Int?
        public let complete: Bool
    }

    public let days: Int
    public let cohorts: [Cohort]
    public let components: [Component]
    public let overhead: [Overhead]

    struct Row {
        let key: StageOutcomes.Key
        let execution: UUID
        let group: Group
        let tokens: Int?
        let complete: Bool
        let units: Double?
        let money: Total.Money?
    }
}

extension WorkerCosts {
    private struct Bucket: Hashable {
        let status: Status
        let tier: QueueItem.WorkerTier?
    }

    init(days: Int, now: Date, stages: StageOutcomes, records: MetricsRecords) {
        self.days = days
        let start = now - Double(days) * 86_400
        var rows: [Row] = []
        var runs = Set<String>()
        var seen = Set<UUID>()
        let scouts = Dictionary(grouping: records.launches.filter {
            $0.identity.stage == "scout" && $0.start <= now && seen.insert($0.identity.execution).inserted
        }, by: \.key)
        let ordered = stages.items.sorted {
            if $0.first.start != $1.first.start { return $0.first.start < $1.first.start }
            return $0.first.identity.execution.uuidString < $1.first.identity.execution.uuidString
        }
        for item in ordered {
            let last = item.launches.last ?? item.first
            let drop = records.dispositions.last {
                $0.item == last.identity.item && $0.repository == last.identity.repository
                    && $0.at >= last.start && $0.at <= now
            }
            guard (item.closure ?? drop?.at ?? last.end ?? last.start) > start else { continue }
            let status: Status = if item.closure != nil { .landed }
                else if drop?.kind == .park { .abandoned }
                else if item.failed { .failed }
                else { .pending }
            for launch in (scouts[item.first.key] ?? []) + item.launches {
                let id = launch.identity
                runs.insert(id.run)
                let choice = id.worker?.inputs.choice
                let finished = launch.end.map { $0 <= now } == true
                let usage = finished ? launch.usage : nil
                let fallback = finished ? launch.tokens : nil
                func append(_ model: String?, tokens: Int?, complete: Bool, parent: Bool = false) {
                    let group = Group(status: status, startingTier: item.first.tier,
                                      launchTier: parent ? nil : launch.tier, skill: id.skill, model: model,
                                      effort: parent ? nil : choice?.effort, config: id.config?.description,
                                      stage: parent ? "parent" : id.stage)
                    let confirmed = complete && model != nil && model == choice?.model && !parent
                    let units = confirmed ? choice?.units.flatMap { rate in tokens.map { Double($0) * rate } } : nil
                    var money: Total.Money?
                    if confirmed, let model, let tokens, let price = id.worker?.inputs.policy.prices?[model],
                       price.perToken > 0, !price.currency.isEmpty {
                        money = .init(code: price.currency, amount: Double(tokens) * price.perToken)
                    }
                    rows.append(Row(key: launch.key, execution: id.execution, group: group,
                                    tokens: tokens, complete: complete, units: units, money: money))
                }
                if let usage, !usage.observations.isEmpty {
                    for observation in usage.observations {
                        append(observation.model, tokens: observation.counts.observedTokens, complete: usage.complete)
                    }
                } else {
                    append(nil, tokens: fallback?.total, complete: false)
                }
                if finished, let parent = records.parents[id.run], parent.execution == id.execution,
                   parent.coverage == .exclusive {
                    append(parent.model, tokens: parent.counts.observedTokens, complete: parent.counts.full, parent: true)
                }
            }
        }
        // A share belonging to an older closure must not reappear as
        // overhead when another item from that run lands this week.
        var executions = Set<UUID>()
        let byRun = Dictionary(grouping: records.launches.filter {
            records.parents[$0.identity.run] != nil && executions.insert($0.identity.execution).inserted
        }, by: { $0.identity.run })
        overhead = runs.sorted().compactMap { run in
            guard let parent = records.parents[run] else { return nil }
            let launches = byRun[run] ?? []
            if parent.coverage == .exclusive, let execution = parent.execution,
               launches.contains(where: { $0.identity.execution == execution && ($0.end ?? .distantFuture) <= now }) {
                return nil
            }
            let children = launches.map { launch -> AttemptUsage? in
                guard let end = launch.end, end <= now else { return nil }
                return launch.usage
            }
            let remainder = RunUsage.remainder(of: parent, children: children)
            return Overhead(run: run, model: parent.model, inclusive: parent.coverage == .includingChildren,
                            observedTokens: remainder.observedTokens, complete: parent.coverage == .exclusive && remainder.full)
        }
        var groups = Dictionary(grouping: rows, by: \.group)
        components = rows.compactMap { row in
            groups.removeValue(forKey: row.group).map { Component(group: row.group, total: Total($0)) }
        }
        func bucket(_ row: Row) -> Bucket { Bucket(status: row.group.status, tier: row.group.startingTier) }
        var buckets = Dictionary(grouping: rows, by: bucket)
        cohorts = rows.compactMap { row in
            guard let part = buckets.removeValue(forKey: bucket(row)) else { return nil }
            let total = Total(part)
            let landed = row.group.status == .landed
            let full = total.completeExecutions == total.executions
            return Cohort(status: row.group.status, startingTier: row.group.startingTier, total: total,
                          tokensPerLanding: landed && full ? total.observedTokens.map { Double($0) / Double(total.items) } : nil,
                          unitsPerLanding: landed ? total.allowanceUnits.map { $0 / Double(total.items) } : nil)
        }
    }
}

extension WorkerCosts {
    /// One recorded model's share of the period's worker attempts (S-160): the model each attempt's
    /// usage reported it ran on, nil when none named one. A parent's overhead is not an attempt.
    public struct ModelShare: Equatable, Sendable {
        public let model: String?
        public let executions: Int
        /// Every token observed on it, or nil when none was or a count cannot be added: a missing
        /// cost stays unknown rather than reading as zero.
        public let observedTokens: Int?
        /// Whether every attempt on it reported complete usage, so `observedTokens` is the whole cost
        /// rather than the least it could be.
        public let complete: Bool
    }

    /// The models the period's attempts ran on, in the order the components first name them.
    public var models: [ModelShare] {
        var order: [String?] = []
        var totals: [String?: [Total]] = [:]
        for component in components where component.group.stage != "parent" {
            if totals[component.group.model] == nil { order.append(component.group.model) }
            totals[component.group.model, default: []].append(component.total)
        }
        return order.map { model in
            let parts = totals[model] ?? []
            var sum = 0
            let known = parts.allSatisfy { part in
                guard let tokens = part.observedTokens, tokens <= Int.max - sum else { return false }
                sum += tokens
                return true
            }
            return ModelShare(model: model, executions: parts.reduce(0) { $0 + $1.executions },
                              observedTokens: known ? sum : nil,
                              complete: parts.allSatisfy { $0.completeExecutions == $0.executions })
        }
    }
}

private extension StageOutcomes.Launch {
    var tier: QueueItem.WorkerTier? { identity.worker == nil ? nil : fast ? .fast : .default }
}

private extension UsageCounts {
    var full: Bool { !components.prefix(4).contains(nil) }
    var observedTokens: Int? { inclusiveInput != nil || components.prefix(4).contains { $0 != nil } ? tokens.total : nil }
}
