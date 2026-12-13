import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct StageOutcomesTests {
    private let now = Date(timeIntervalSince1970: 3_000_000)
    private let day: TimeInterval = 86_400

    private func launch(_ stage: String, in repo: String = "repo", after prior: StageOutcomes.Launch? = nil,
                        at time: Date, outcome: Outcome? = .landed) -> StageOutcomes.Launch {
        let identity = AttemptIdentity(
            repository: repo, item: "A", lifecycle: prior?.identity.lifecycle ?? UUID(), run: "run",
            stage: stage, attempt: (prior?.identity.attempt ?? 0) + (stage == "finish" ? 0 : 1),
            execution: UUID(), previous: prior?.identity.execution, skill: nil, sourceRevision: nil, config: nil)
        return .init(identity: identity, start: time, end: time, outcome: outcome, exit: "completed")
    }

    private func closed(_ repository: String? = "repo", at time: Date) -> OutcomeAction {
        .init(item: "A", outcome: .landed, step: .closed, reason: "", repository: repository, at: time)
    }

    @Test func firstFailedFinishCannotBecomeAPassThroughRepairOrReplay() throws {
        let build = launch("implement", at: now - 4)
        let finish = launch("finish", after: build, at: now - 3, outcome: .failed)
        let repair = launch("single", after: finish, at: now - 2)
        let retry = launch("single", after: repair, at: now)
        var records = MetricsRecords()
        records.launches = [launch("scout", at: now - 5), build, finish, finish, repair, retry,
                            launch("watch", at: now)]
        records.stageActions = [closed(at: now), closed(at: now)]
        let period = try #require(Metrics(records: records, now: now).state.itemPeriods.first)
        #expect(period.delivered == 1)
        #expect(period.firstFinish == MetricsRatio(count: 0, of: 1, tooFewItems: true))
        #expect(period.firstPass == period.firstFinish)
        #expect(period.repair == MetricsRatio(count: 1, of: 1, tooFewItems: true))
    }

    @Test func startAndClosureUseIndependentOpenLowerAndInclusiveUpperBounds() throws {
        var records = MetricsRecords()
        records.launches = [launch("single", at: now - 30 * day), launch("single", at: now - 7 * day),
                            launch("single", in: "other", at: now), launch("single", in: "later", at: now + 1)]
        records.stageActions = [closed(at: now - 8 * day), closed(at: now - 1), closed("other", at: now),
                                closed("later", at: now + 1)]
        let state = Metrics(records: records, now: now).state
        #expect(state.itemPeriods.map(\.delivered) == [2, 3])
        #expect(state.itemPeriods.map(\.firstPass.count) == [1, 2])
        #expect(state.itemPeriods.map(\.firstPass.of) == [1, 2])
    }

    @Test func oldSessionsAndUnscopedOrFutureClaimsAreNotProof() throws {
        var records = MetricsRecords(closes: [.init(item: "A", at: now)])
        #expect(Metrics(records: records, now: now).state.itemPeriods.isEmpty)
        records.launches = [launch("single", at: now - 2, outcome: nil), launch("single", in: "other", at: now)]
        records.stageActions = [closed(nil, at: now), closed("other", at: now + 1)]
        let period = try #require(Metrics(records: records, now: now).state.itemPeriods.first)
        #expect(period.unknown == 1 && period.pending == 1)
        #expect(period.firstPass.count == 0 && period.firstPass.of == 2 && period.delivered == 0)
    }

    @Test func unplannedHandoffDoesNotPassOrRequireARepair() throws {
        let first = launch("single", at: now - 1)
        var records = MetricsRecords()
        records.launches = [first, launch("handoff", after: first, at: now)]
        records.stageActions = [closed(nil, at: now)]
        let period = try #require(Metrics(records: records, now: now).state.itemPeriods.first)
        #expect(period.delivered == 1 && period.firstPass.count == 0 && period.repair.count == 0)
    }
}

extension StageOutcomesTests {
    @Test func failureAndPendingFinishStayInTheirDenominators() throws {
        let build = launch("implement", at: now - 1)
        var finish = launch("finish", after: build, at: now)
        finish.end = now + 1
        var records = MetricsRecords()
        records.launches = [build, finish, launch("single", in: "failed", at: now, outcome: .failed)]
        records.stageActions = [closed(at: now + 1)]
        let period = try #require(Metrics(records: records, now: now).state.itemPeriods.first)
        #expect(period.pending == 1 && period.failed == 1)
        #expect(period.firstPass.of == 2 && period.firstPass.count == 0)
        #expect(period.firstFinish.of == 1 && period.firstFinish.count == 0)
    }
}
