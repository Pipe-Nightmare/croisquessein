import Foundation

/// One logical item may span runs, workers and config changes. Only the
/// service's closed action confirms delivery, never text in a worker receipt.
struct StageOutcomes {
    struct Key: Hashable {
        let repository: String?
        let item: String
        let lifecycle: UUID
    }

    struct Launch: Equatable, Sendable {
        let identity: AttemptIdentity
        let start: Date
        var end: Date?
        var outcome: Outcome?
        var exit: String?
        var prepared = false
        var observedModel: String?
        var usage: AttemptUsage?
        var tokens: TokenCounts?

        var key: Key {
            Key(repository: identity.repository, item: identity.item, lifecycle: identity.lifecycle)
        }

        var fast: Bool { identity.worker?.inputs.choice.reason == .lowerCost }

        var fallback: Bool {
            guard let inputs = identity.worker?.inputs else { return false }
            return inputs.request.tier == .fast && !fast && inputs.choice.model != nil
        }
    }

    struct Item {
        let first: Launch
        let launches: [Launch]
        let actions: [OutcomeAction]

        var closure: Date? { actions.first { $0.step == .closed }?.at }

        var finish: Launch? { launches.first { $0.identity.stage == "finish" } }

        var repaired: Bool {
            launches.contains { $0.identity.stage == "repair" }
                || actions.contains { $0.step == .repair }
                || launches.dropFirst().contains {
                    $0.identity.stage != "handoff" && $0.identity.stage != "finish"
                }
        }

        var firstPass: Bool {
            guard let closure, let end = first.end, end <= closure, first.exit == "completed",
                  first.outcome != .failed, first.outcome != .escalated, first.identity.attempt == 1, !repaired,
                  !actions.contains(where: { $0.step == .failedLanding || $0.outcome == .escalated })
            else { return false }
            switch first.identity.stage {
            case "single": return launches.count == 1
            case "implement": return launches.count == 2 && finishPassed
            default: return false
            }
        }

        var finishPassed: Bool {
            guard first.identity.stage == "implement", let finish, let closure, let end = finish.end, end <= closure,
                  finish.identity.previous == first.identity.execution,
                  finish.identity.attempt == first.identity.attempt,
                  finish.exit == "completed", finish.outcome != .failed,
                  launches.last == finish else { return false }
            return !actions.contains { $0.step == .failedLanding || $0.step == .repair }
        }

        var failed: Bool {
            guard closure == nil, let last = launches.last else { return false }
            return last.outcome == .failed || last.exit == "failed" || last.exit == "crashed"
                || actions.last?.step == .failedLanding
        }

        var unknown: Bool {
            if failed { return false }
            if first.identity.repository == nil { return true }
            guard closure == nil, let last = launches.last else { return false }
            return last.end != nil && !last.prepared && last.outcome == nil && last.exit == "completed"
        }
    }

    let items: [Item]

    init(records: MetricsRecords, now: Date) {
        // Receipt order breaks ties when two stages share a timestamp.
        var seen = Set<UUID>()
        let launches = records.launches.filter {
            $0.start <= now && ["single", "implement", "finish", "handoff", "repair"].contains($0.identity.stage)
                && seen.insert($0.identity.execution).inserted
        }.map { launch in
            if let end = launch.end, end > now { return Launch(identity: launch.identity, start: launch.start) }
            return launch
        }
        let grouped = Dictionary(grouping: launches, by: \.key)
        let starts = grouped.compactMapValues { $0.first?.start }
        let named = Dictionary(grouping: starts.keys, by: \.item)
        var byKey: [Key: [OutcomeAction]] = [:]
        for action in records.stageActions where action.at <= now {
            // Old direct landings have no repository. Never assign ambiguous
            // evidence to two repositories or infer stages from old sessions.
            let candidates = (named[action.item] ?? []).filter { key in
                key.repository != nil && (action.repository == nil || key.repository == action.repository)
                    && starts[key, default: .distantFuture] <= action.at
            }
            guard Set(candidates.map(\.repository)).count == 1,
                  let key = candidates.max(by: { starts[$0, default: .distantPast] < starts[$1, default: .distantPast] })
            else { continue }
            byKey[key, default: []].append(action)
        }
        items = grouped.map { key, launches in
            let actions = (byKey[key] ?? []).sorted { $0.at < $1.at }
            return Item(first: launches[0], launches: launches, actions: actions)
        }
    }

    func period(days: Int, now: Date, minimum: Int) -> ItemPeriod {
        let start = now - Double(days) * 86_400
        let cohort = items.filter { $0.first.start > start }
        let cheap = cohort.filter { $0.first.fast }
        let finishes = cohort.filter { $0.finish != nil }
        let workers = items.flatMap(\.launches).filter { $0.start > start }
        func rate<T>(_ items: [T], _ matches: (T) -> Bool) -> MetricsRatio {
            MetricsRatio(count: items.filter(matches).count, of: items.count, tooFewItems: items.count < minimum)
        }
        return ItemPeriod(
            days: days, firstPass: rate(cohort, \.firstPass), repair: rate(cohort, \.repaired),
            cheapEscalation: rate(cheap) { item in
                item.launches.dropFirst().contains { $0.identity.worker?.lockedDefault == true }
                    || item.actions.contains { $0.outcome == .escalated }
            },
            firstFinish: rate(finishes, \.finishPassed),
            fastLaunch: rate(workers, \.fast), fallbacks: workers.filter(\.fallback).count,
            unconfirmed: workers.filter { $0.observedModel == nil }.count,
            pending: cohort.filter { $0.closure == nil && !$0.unknown && !$0.failed }.count,
            failed: cohort.filter(\.failed).count,
            unknown: cohort.filter(\.unknown).count,
            delivered: items.compactMap(\.closure).filter { $0 > start }.count)
    }
}
