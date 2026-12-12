import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct SizingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func row(
        _ id: String = "S-49", tier: QueueItem.Tier = .tier(2), size: QueueItem.Size? = .medium,
        repository: String = "example/alpha"
    ) -> QueueItem {
        QueueItem(
            id: id, title: "Fits the budget", repository: repository, itemClass: .slice, version: "v1.0.0",
            lane: "DISPATCH", tier: tier, size: size, landing: "origin/master", skill: "do-slice")
    }

    private func record(
        _ item: QueueItem, tokens: Int, store: Store, offset: TimeInterval,
        account: Provider = .codex, exit: ExitClass = .completed
    ) async throws {
        try await store.recordSession(SessionRecord(
            item: item.id, account: account, startedAt: now + offset - 30, endedAt: now + offset,
            exit: exit, worktree: "/fixture", tokens: TokenCounts(input: tokens)), sizingItem: item)
    }

    @Test func queueSizeIsOptionalAndUsesTheThreeDeclaredClasses() throws {
        for size in [QueueItem.Size.small, .medium, .large, nil] {
            let item = row(size: size)
            let data = try JSONEncoder().encode(item)
            #expect(try JSONDecoder().decode(QueueItem.self, from: data) == item)
        }
        let data = try JSONEncoder().encode(row())
        var fields = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields["size"] = "giant"
        let malformed = try JSONSerialization.data(withJSONObject: fields)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(QueueItem.self, from: malformed) }
    }

    @Test func recentCompletionsRefineTheAccountTierAndSizeMedian() async throws {
        let repo = try await TempRepo.make()
        let store = try Store(folder: repo.folder.appendingPathComponent("store"))
        let usage = AccountUsage(provider: .codex)
        for (index, tokens) in [100, 200, 500].enumerated() {
            try await record(row("S-\(index)"), tokens: tokens, store: store, offset: Double(index) - 12)
        }
        try await record(row("S-1"), tokens: 900, store: store, offset: -20)
        try await record(row("S-4", size: .large), tokens: 900, store: store, offset: -9)
        try await record(row("S-5", tier: .tier(3)), tokens: 900, store: store, offset: -8)
        try await record(row("S-6"), tokens: 900, store: store, offset: -7, account: .claudeCode)
        try await record(row("S-7"), tokens: 900, store: store, offset: -6, exit: .failed(reason: "fixture"))
        try await record(row("S-8"), tokens: 900, store: store, offset: 2)
        try await record(row("S-9"), tokens: 0, store: store, offset: -1)
        let before = try await store.assessSize(of: row(tier: .untiered), usage: usage, at: now)
        #expect(before.basis == .tierAndSize)
        #expect(before.tokens == 200)

        try await record(row("S-1", repository: "example/beta"), tokens: 601, store: store, offset: 0)
        let after = try await store.assessSize(of: row(), usage: usage, at: now)
        #expect(after.tokens == 350)
        #expect(after.remainingTokens == nil)
        #expect(after.fits)
        #expect(after.reason.contains("remaining token budget unknown"))
    }

    @Test func missingSizeHistoryFallsBackToTierThenConfiguredGuess() async throws {
        let repo = try await TempRepo.make()
        let store = try Store(folder: repo.folder.appendingPathComponent("store"))
        let usage = AccountUsage(provider: .codex)
        try await record(row("S-1", size: .large), tokens: 200, store: store, offset: -2)
        try await record(row("S-2", size: nil), tokens: 401, store: store, offset: -1)
        for size in [QueueItem.Size.small, nil] {
            let estimate = try await store.assessSize(of: row(size: size), usage: usage, at: now)
            #expect(estimate.basis == .tier)
            #expect(estimate.tokens == 300.5)
        }
        try await store.setSetting("512", for: Sizing.startingGuessKey)
        let guess = try await store.assessSize(of: row(tier: .tier(3)), usage: usage, at: now)
        #expect(guess.basis == .startingGuess)
        #expect(guess.tokens == 512)
        try await store.setSetting("0", for: Sizing.startingGuessKey)
        #expect(try await store.assessSize(of: row(tier: .tier(3)), usage: usage, at: now).tokens == 10_000)
    }

    @Test func allBlockingWindowsMustResetAndAFullWindowMustBeAbleToFit() {
        let usage = AccountUsage(
            provider: .codex, snapshot: UsageSnapshot(provider: .codex, source: .reported, observedAt: now, windows: [
                UsageWindow(kind: .fiveHour, usedPercent: 75, resetsAt: now + 60),
                UsageWindow(kind: .weekly, usedPercent: 60, resetsAt: now + 120),
            ]), capacity: [
                CapacityWindow(window: .fiveHour, since: now - 60,
                               capacity: Capacity(window: .fiveHour, tokens: 1_000, basis: .guess, evidence: "fixture")),
                CapacityWindow(window: .weekly, since: now - 120,
                               capacity: Capacity(window: .weekly, tokens: 1_200, basis: .guess, evidence: "fixture")),
            ])
        let exact = Sizing.assess(tokens: 250, basis: .tier, usage: usage, at: now)
        #expect(exact.remainingTokens == 250 && exact.fits && exact.percentOfRemaining == 100)
        let large = Sizing.assess(tokens: 500, basis: .tier, usage: usage, at: now)
        #expect(!large.fits && large.resetsAt == now + 120 && large.percentOfRemaining == 200)
        let impossible = Sizing.assess(tokens: 1_050, basis: .tier, usage: usage, at: now)
        #expect(!impossible.fits && impossible.resetsAt == nil)
        let choice = AccountChooser.choose(
            tier: 2, candidates: [AccountCandidate(provider: .codex, eligibility: .eligible, usage: usage, sizing: large)],
            order: .standard, at: now)
        #expect(choice.wait == .held(until: now + 120, account: .codex))
        let otherUsage = AccountUsage(provider: .claudeCode, capacity: [
            CapacityWindow(window: .fiveHour, since: now - 60,
                           capacity: Capacity(window: .fiveHour, tokens: 600, basis: .guess, evidence: "fixture")),
        ])
        let otherSize = Sizing.assess(tokens: 500, basis: .tier, usage: otherUsage, at: now)
        let alternate = AccountChooser.choose(
            tier: 2, candidates: [
                AccountCandidate(provider: .codex, eligibility: .eligible, usage: usage, sizing: large),
                AccountCandidate(provider: .claudeCode, eligibility: .eligible, usage: otherUsage, sizing: otherSize),
            ], order: .standard, at: now)
        #expect(alternate.chosen == .claudeCode)
        #expect(alternate.passedOver.first?.reason.contains("budget does not fit") == true)
    }

    @Test func aHandDropCannotBypassTheBudgetAndRecordsTheRefusal() async throws {
        let repo = try await TempRepo.make()
        let store = try Store(folder: repo.folder.appendingPathComponent("store"))
        let canary = CanaryValue("sizing")
        try await store.recordCanaryRender(canary, for: .codex, at: now)
        try await store.recordCanaryResult(
            CanaryResult(ranAt: now, asked: canary.value, answer: canary.value, passed: true, reason: nil), for: .codex)
        try await store.setAccountRules(AccountRules(codex: AccountRule(fiveHourCapacityGuess: 1_000)))
        try await store.setSetting("500", for: Sizing.startingGuessKey)
        try await record(row("S-1", tier: .tier(1)), tokens: 750, store: store, offset: -1)
        try await store.setPromptSettings(PromptSettings(templates: [.slice: "Run {id}."]))
        let clock = ManualClock(now: now)
        let ledger = try await Ledger(store: store, sources: [], clock: clock)
        let clone = repo.clone
        let dispatcher = Dispatcher(
            store: store, ledger: ledger,
            worktrees: WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock),
            adapters: [CodexAdapter(
                executable: Repository.fixture("bin/codex"), runner: SystemProcessRunner(), clock: clock,
                environment: ["CROISQUESSEIN_FIXTURE": Repository.fixture("streams/codex-landed.jsonl").path],
                policy: .fixture(.codex))],
            checkout: { _ in clone },
            runFolder: RunFolder(root: repo.folder.appendingPathComponent("runs"), startedAt: now), clock: clock)
        let item = row()
        let result = try await dispatcher.dispatch(item: item, account: .codex, reason: .byHand)
        #expect(result.refusals.count == 1)
        #expect(result.refusals.first?.description.contains("200% of remaining budget") == true)
        #expect(try await store.liveLease(item: item.id, repository: item.repository) == nil)
        #expect(try await store.worktrees().isEmpty)
        let decision = try #require(try await store.decisions().first)
        #expect(decision.kind == .wait && decision.account == nil)
        #expect(decision.reason.hasPrefix("Codex, chosen by hand, budget does not fit"))
        #expect(decision.inputs?.item.size == .medium)
        #expect(decision.inputs?.account(.codex)?.sizing?.remainingTokens == 250)
    }

    @Test func unattendedDispatchLearnsWaitsAndStartsOnlyAfterReset() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/sizing.json"))
        let run = try #require(export.unattended?.first)
        #expect(run.items.map(\.item) == ["S-951", "S-952"])
        #expect(run.items.map(\.accounts) == [[.codex], [.codex]])
        let decisions = try #require(export.decisions)
        let first = try #require(decisions.first { $0.item == "S-951" && $0.kind == .dispatch })
        #expect(first.reason.contains("estimate 10000 tokens (configured starting guess), remaining token budget unknown"))
        let wait = try #require(decisions.first { $0.item == "S-952" && $0.kind == .wait })
        let start = try #require(decisions.first { $0.item == "S-952" && $0.kind == .dispatch })
        let refused = try #require(wait.inputs?.account(.codex)?.sizing)
        let accepted = try #require(start.inputs?.account(.codex)?.sizing)
        #expect(!refused.fits && accepted.fits)
        #expect(refused.basis == .tierAndSize && accepted.basis == .tierAndSize)
        #expect(refused.tokens == accepted.tokens && refused.tokens != 10_000)
        #expect(wait.reason.contains("budget does not fit") && wait.reason.contains("of remaining budget"))
        let reset = try #require(refused.resetsAt)
        #expect(start.reason.contains("of remaining budget") && start.at == reset + 60)
        #expect(run.files.contains("S-952/20261210T170000Z-codex/session.json"))
    }
}
