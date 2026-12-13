import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct ReplayTests {
    private func night() throws -> [Decision] {
        try Replay.readRun(at: Repository.fixture("replay/night.json"))
    }

    private func settings(_ name: String) throws -> ReplaySettings {
        try JSONDecoder().decode(ReplaySettings.self, from: Data(contentsOf: Repository.fixture("replay/\(name).json")))
    }

    @Test func recordedSettingsKeepBothRecordedChoicesAndSetAsideTheLegacyDecision() throws {
        let decisions = try night()
        let report = Replay.compare(decisions)
        #expect(report.decisions.map(\.status) == [.unchanged, .unchanged, .notReplayable])
        #expect(report.decisions.map(\.recorded) == decisions)
        #expect(report.decisions.last?.detail == DecisionInputs.notRecorded)
        #expect(report.decisions.allSatisfy { $0.replayed == nil })
    }

    @Test func reserveChangesOneChoiceAtItsRecordedTimeAndKeepsBothReasons() throws {
        let decisions = try night()
        let report = Replay.compare(decisions, settings: try settings("reserve-70"))
        #expect(report.header.contains("not carried forward"))
        #expect(report.decisions.map(\.status) == [.changed, .unchanged, .notReplayable])
        #expect(report.decisions.map(\.recorded) == decisions)
        let changed = try #require(report.decisions.first)
        #expect(changed.recorded.account == .claudeCode)
        #expect(changed.recorded.reason == "tier 1, cheapest eligible in the cost order; Codex passed over: later in the cost order")
        #expect(changed.replayed?.account == .codex)
        #expect(changed.replayed?.reason
            == "tier 1, cheapest eligible in the cost order; Claude Code passed over: reserve: five-hour window at 75% is above the 70% reserve")
        #expect(changed.recorded.inputs?.queue?.next == "S-901")
        #expect(report.decisions[1].recorded.inputs?.account(.claudeCode)?.windows.first?.usedPercent == 45)
    }

    @Test func aTierRuleChangesOnlyTheTierItGoverns() throws {
        let report = Replay.compare(try night(), settings: try settings("tier-rule"))
        #expect(report.decisions.map(\.status) == [.changed, .unchanged, .notReplayable])
        #expect(report.decisions.first?.replayed?.account == .codex)
        #expect(report.decisions.first?.replayed?.reason.contains("Claude Code passed over: tier 1 not allowed") == true)
    }

    @Test func missingAccountInputsAndNonChooserDecisionsAreNeverGuessed() throws {
        let original = try #require(try night().first)
        var byHand = original
        byHand.inputs?.mode = .byHand
        var stop = original
        stop.kind = .stop
        var queueWait = original
        queueWait.kind = .wait
        queueWait.inputs?.settings = nil
        var future = original
        future.inputs?.version = DecisionInputs.currentVersion + 1
        var partial = original
        partial.inputs?.accounts.removeLast()
        var inconsistent = original
        inconsistent.account = .codex
        let report = Replay.compare(
            [byHand, stop, queueWait, future, partial, inconsistent], settings: try settings("reserve-70"))
        #expect(report.decisions.allSatisfy { $0.status == .notReplayable && $0.replayed == nil })
        #expect(report.decisions.map(\.detail) == [
            "not an automatic account choice", "not an automatic account choice", "account settings not recorded",
            "input version 2 is unsupported", "accounts or tier rules incompletely recorded",
            "saved inputs do not reproduce the recorded account choice",
        ])
    }

    @Test func aStoredBudgetStillRefusesCodexWhenReserveWouldOtherwiseSendItThere() throws {
        var decision = try #require(try night().first)
        let assessment = SizeAssessment(tokens: 10_000, basis: .tier, remainingTokens: 4_000, resetsAt: nil)
        try #require(decision.inputs?.accounts.last?.provider == .codex)
        decision.inputs?.accounts[1].sizing = assessment
        let result = try #require(Replay.compare([decision], settings: try settings("reserve-70")).decisions.first)
        #expect(result.status == .changed)
        #expect(result.replayed?.kind == .wait)
        #expect(result.replayed?.account == nil)
        #expect(result.replayed?.reason.contains("Codex passed over: budget does not fit") == true)
        #expect(result.recorded.inputs?.account(.codex)?.sizing == assessment)
    }

    @Test func aRelaxedReserveCanChangeAWaitOrItsFirstRelease() throws {
        var decision = try #require(try night().first)
        let date = decision.at
        decision.kind = .wait
        decision.account = nil
        decision.reason = "the original wait reason"
        decision.inputs?.settings?.accountRules.claudeCode.reservePercent = 70
        decision.inputs?.accounts[0].refusals = [
            .reserve(window: .fiveHour, usedPercent: 75, reservePercent: 70),
            .cooling(until: date + 1_800),
        ]
        decision.inputs?.accounts[1].refusals = [.paused]
        let restoredRule = try JSONDecoder().decode(
            ReplaySettings.self, from: Data(#"{"accountRules":{"claude-code":{"reservePercent":85}}}"#.utf8))
        let report = Replay.compare([decision], settings: restoredRule)
        #expect(report.decisions.first?.status == .changed)
        #expect(report.decisions.first?.replayed?.kind == .wait)
        #expect(report.decisions.first?.replayed?.reason.contains("held until 2026-12-10T22:30:00Z for claude-code") == true)
        #expect(report.decisions.first?.recorded.reason == "the original wait reason")

        decision.inputs?.accounts[0].refusals.removeLast()
        let dispatch = Replay.compare([decision], settings: restoredRule)
        #expect(dispatch.decisions.first?.replayed?.account == .claudeCode)
        #expect(dispatch.decisions.first?.replayed?.reason.contains("Codex passed over: paused") == true)
    }

    @Test func pacingAndCostOrderUseTheRecordedWindowFigures() throws {
        var decision = try #require(try night().first)
        let reset = decision.at + UsageWindowKind.weekly.length / 2
        decision.inputs?.accounts[0].windows[1] = UsageWindowReading(
            kind: .weekly, figure: UsageWindow(kind: .weekly, usedPercent: 55, resetsAt: reset), source: .reported,
            observedAt: decision.at)
        let pacing = try JSONDecoder().decode(
            ReplaySettings.self, from: Data(#"{"accountRules":{"claude-code":{"weeklyPacing":true}}}"#.utf8))
        let paced = Replay.compare([decision], settings: pacing)
        #expect(paced.decisions.first?.replayed?.reason.contains("55% is ahead of its 50% pace") == true)

        let tie = try JSONDecoder().decode(
            ReplaySettings.self, from: Data(#"{"accountOrder":{"claude-code":1,"codex":1}}"#.utf8))
        let tied = Replay.compare([decision], settings: tie)
        #expect(tied.decisions.first?.replayed?.account == .codex)
        #expect(tied.decisions.first?.replayed?.reason.contains("25% of its tightest window left, against 75%") == true)
    }


    @Test func replayOfAnActualRunLogChangesAWaitWithoutStartingTheFakeCLI() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let at = try #require(try night().first).at
        let clock = ManualClock(now: at)
        let store = try Store(folder: root.appendingPathComponent("store", isDirectory: true))
        let value = CanaryValue("cq-replay")
        try await store.recordCanaryRender(value, for: .claudeCode, at: at - 120)
        try await store.recordCanaryResult(
            CanaryResult(ranAt: at - 60, asked: value.value, answer: value.value, passed: true, reason: nil),
            for: .claudeCode)
        try await store.setAccountRules(AccountRules(claudeCode: AccountRule(reservePercent: 70)))
        try await store.recordUsage(UsageSnapshot(
            provider: .claudeCode, source: .reported, observedAt: at,
            windows: [UsageWindow(kind: .fiveHour, usedPercent: 75, resetsAt: at + 3_600)]))
        let runner = FakeProcessRunner { _ in .exits(0) }
        let folder = RunFolder(root: root, startedAt: at)
        let dispatcher = Dispatcher(
            store: store, ledger: try await Ledger(store: store, sources: [], probes: [], clock: clock),
            worktrees: WorktreeManager(
                git: Git(runner: runner, environment: [:]), store: store,
                root: root.appendingPathComponent("worktrees", isDirectory: true), clock: clock),
            adapters: [ClaudeAdapter(
                executable: Repository.fixture("bin/claude"), runner: runner, clock: clock,
                environment: [:], policy: .fixture(.claudeCode))],
            checkout: { _ in root }, runFolder: folder, clock: clock, allowsTier: { account, _ in account == .claudeCode })
        let item = QueueItem(
            id: "S-901", title: "Fixture", repository: "fixture", itemClass: .slice,
            version: "v1.0.0", lane: "DISPATCH", tier: .tier(1), landing: "master")
        guard case .waiting(let recorded, _) = try await dispatcher.dispatch(item: item) else {
            Issue.record("the original dispatcher should wait at 75% usage with a 70% reserve")
            return
        }

        let saved = try Replay.readRun(at: folder.url)
        let change = try JSONDecoder().decode(
            ReplaySettings.self, from: Data(#"{"accountRules":{"claude-code":{"reservePercent":85}}}"#.utf8))
        let report = Replay.compare(saved, settings: change)
        #expect(saved == [recorded])
        #expect(report.decisions.first?.replayed?.account == .claudeCode)
        #expect(runner.requests.isEmpty)
        #expect(runner.signals.isEmpty)
    }

    @Test(arguments: [
        #"{"accountRules":{"claude-code":{"reservePercent":101}}}"#,
        #"{"accountRules":{"unknown":{"reservePercent":70}}}"#,
        #"{"accountOrder":{"codex":0}}"#,
        #"{"tierRules":[{"provider":"codex","tiers":[4]}]}"#,
        #"{"tierRules":[{"provider":"codex","tiers":[1]},{"provider":"codex","tiers":[2]}]}"#,
    ])
    func invalidSettingsAreRejected(_ contents: String) {
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ReplaySettings.self, from: Data(contents.utf8))
        }
    }
}

extension ReplayTests {
    @Test func removalUsesSavedCapabilitiesAndInstantWithoutRewritingPolicy() throws {
        let original = try #require(Replay.readRun(at: Repository.fixture("replay/worker.json")).first)
        let changes = try settings("ordinary")
        let result = try #require(Replay.compare([original], settings: changes).decisions.first)
        #expect(result.status == .changed)
        #expect(result.recorded.inputs?.worker?.policy.revision == 7)
        #expect(result.recorded.at == original.at)
        #expect(result.recorded.inputs?.worker?.choice.units == 4)
        #expect(result.replayed?.worker?.model == "Swiftlet")
        #expect(result.replayed?.worker?.units == 6)
        #expect(result.line.contains("allowance ×3") && result.line.contains("ordinary units"))
        let encoded = try #require(original.inputs).encoded()
        #expect(try DecisionInputs.decoded(encoded) == original.inputs)
        var late = original
        late.at += 1
        #expect(Replay.compare([late], settings: changes).decisions.first?.status == .notReplayable)
        #expect(try Replay.compare(night(), settings: changes).decisions.first?.status == .notReplayable)
    }
}

extension ReplayTests {
    @Test func removingPromotionOnlyChangesAccountsWithAnActiveAllowance() throws {
        var decision = try #require(try night().first)
        var policy = WorkerPolicy()
        policy.capable = "Atlas"
        let request = WorkerPolicy.Request(tier: .default, capabilities: ["Atlas": .init(efforts: [], units: 12)])
        decision.inputs?.worker = WorkerInputs(policy: policy, request: request, at: decision.at)
        let changes = try settings("ordinary")
        #expect(Replay.compare([decision], settings: changes).decisions.first?.status == .unchanged)
        policy.allowance = .init(model: "Atlas", start: decision.at, end: decision.at + 10, factor: 3)
        decision.inputs?.worker = WorkerInputs(policy: policy, request: request, at: decision.at)
        let entry = try #require(Replay.compare([decision], settings: changes).decisions.first)
        #expect(entry.status == .changed)
        #expect(entry.replayed?.worker?.model == "Atlas")
        #expect(entry.replayed?.worker?.units == 12)
    }
}
