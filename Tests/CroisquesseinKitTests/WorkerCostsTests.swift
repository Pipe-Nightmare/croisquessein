import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct WorkerCostsTests {
    private let now = Date(timeIntervalSince1970: 100)
    private let lifecycle = UUID()

    private func launch(_ start: Double, model: String? = "large", partial: Bool = false) -> StageOutcomes.Launch {
        let date = Date(timeIntervalSince1970: start)
        var policy = WorkerPolicy()
        policy.capable = "large"
        policy.allowance = .init(model: "large", start: .distantPast, end: now, factor: 2)
        policy.prices = ["large": .init(currency: "TEST", perToken: 0.25)]
        let worker = WorkerLaunch(provider: .codex, version: "0.173.0", policy: policy,
                                  item: nil, locked: false, fresh: true, at: date)
        let identity = AttemptIdentity(repository: "repo", item: "A", lifecycle: lifecycle, run: "run",
                                       stage: "single", attempt: 1, execution: UUID(), previous: nil,
                                       skill: "check", sourceRevision: nil, config: nil, worker: worker)
        let counts = UsageCounts(input: 3, output: 4, cacheWrite: partial ? nil : 1, cacheRead: 2, reasoning: 2)
        let usage = AttemptUsage(source: .codexThread, observations: [.init(model: model, counts: counts)],
                                 calls: 1, uncertain: false)
        return .init(identity: identity, start: date, end: date, usage: usage)
    }

    private func costs(_ rows: [StageOutcomes.Launch], parent: ParentUsage? = nil) -> WorkerCosts {
        var records = MetricsRecords()
        records.launches = rows
        records.parents["run"] = parent
        return WorkerCosts(days: 7, now: now, stages: StageOutcomes(records: records, now: now), records: records)
    }

    @Test func pricesStayAtDispatchAndReimportDoesNotChargeTwice() throws {
        let old = launch(99)
        let current = launch(100)
        let result = costs([old, current, old])
        #expect(result == costs([old, current]))
        let total = try #require(result.cohorts.first?.total)
        #expect(total.executions == 2 && total.items == 1)
        #expect(total.observedTokens == 20)
        #expect(total.allowanceUnits == 15)
        #expect(total.currency?.code == "TEST" && total.currency?.amount == 5)
        #expect(result.cohorts.first?.unitsPerLanding == nil)
    }

    @Test func missingIdentityUnknownPriceAndPartialUsageNeverBecomeFree() throws {
        for row in [launch(99, model: nil), launch(99, model: "other"), launch(99, partial: true)] {
            let result = costs([row])
            let total = try #require(result.cohorts.first?.total)
            #expect(total.currency == nil && total.allowanceUnits == nil)
            #expect(total.observedTokens != nil)
            #expect(result.components.first?.group.model == row.usage?.observations.first?.model)
        }
    }

    @Test func inclusiveSourceSubtractsEachKnownChildOnceAndKeepsGaps() throws {
        let parent = ParentUsage(run: "run", coverage: .includingChildren,
                                 counts: .init(input: 8, output: 4, cacheWrite: 1, cacheRead: 2), model: nil)
        let row = launch(99)
        let result = costs([row, row], parent: parent)
        #expect(result.cohorts.first?.total.observedTokens == 10)
        let overhead = try #require(result.overhead.first)
        #expect(overhead.observedTokens == 5 && overhead.inclusive && !overhead.complete)
        var missing = row
        missing.usage = nil
        let unknown = costs([missing], parent: parent)
        #expect(unknown.overhead.first?.observedTokens == nil)
        #expect(unknown.cohorts.first?.total.observedTokens == nil)
        #expect(unknown.cohorts.first?.total.completeExecutions == 0)
    }
}
