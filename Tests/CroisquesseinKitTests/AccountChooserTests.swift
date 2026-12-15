import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

private let fixtureBin = Repository.fixture("bin").standardizedFileURL
private let noon = try! Date("2026-12-10T12:00:00Z", strategy: .iso8601)
private let fiveHourReset = try! Date("2026-12-10T15:00:00Z", strategy: .iso8601)

private func slice(_ id: String = "S-37", tier: QueueItem.Tier = .tier(1)) -> QueueItem {
    QueueItem(
        id: id, title: "Dispatch lets Croisquessein choose the account", repository: "example/alpha",
        itemClass: .slice, version: "v1.0.0", lane: "DISPATCH", tier: tier, landing: "origin/master",
        brief: "SLICES.md#s-37", skill: "do-slice")
}

/// An account's usage with its five-hour window at `used` percent, resetting at three.
private func usage(_ provider: Provider, used: Double?) -> AccountUsage {
    AccountUsage(provider: provider, snapshot: used.map {
        UsageSnapshot(provider: provider, source: .reported, observedAt: noon, windows: [
            UsageWindow(kind: .fiveHour, usedPercent: $0, resetsAt: fiveHourReset),
        ])
    })
}

private func candidate(_ provider: Provider, _ eligibility: Eligibility = .eligible, used: Double? = nil) -> AccountCandidate {
    AccountCandidate(provider: provider, eligibility: eligibility, usage: usage(provider, used: used))
}

/// A repository, a store whose accounts have both passed their canary, a ledger, both fake CLIs and
/// a run folder on one `ManualClock` at noon.
private struct Bench {
    let repo: TempRepo
    let clock: ManualClock
    let store: Store
    let ledger: Ledger
    let runFolder: RunFolder

    static func make() async throws -> Bench {
        let repo = try await TempRepo.make()
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        let value = CanaryValue("cq-current")
        for provider in Provider.allCases {
            try await store.recordCanaryRender(value, for: provider, at: noon - 600)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: noon - 300, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
        try await store.setPromptSettings(PromptSettings(templates: [.slice: "Run /do-slice {id} ({tier})."]))
        let clock = ManualClock(now: noon)
        return Bench(
            repo: repo, clock: clock, store: store,
            ledger: try await Ledger(store: store, sources: [], probes: [], clock: clock),
            runFolder: RunFolder(root: repo.folder.appendingPathComponent("runs", isDirectory: true), startedAt: noon))
    }

    var home: URL { repo.folder.appendingPathComponent("home", isDirectory: true) }

    func environment(_ stream: String) -> [String: String] {
        [
            "PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path,
            "CROISQUESSEIN_FIXTURE": Repository.fixture("streams/\(stream)").path,
        ]
    }

    func dispatcher(allowsTier: @escaping @Sendable (Provider, Int) -> Bool = { _, _ in true }) -> Dispatcher {
        let clone = repo.clone
        return Dispatcher(
            store: store, ledger: ledger,
            worktrees: WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock),
            adapters: [
                CodexAdapter(
                    executable: fixtureBin.appendingPathComponent("codex"), runner: SystemProcessRunner(), clock: clock,
                    environment: environment("codex-resume.jsonl"), policy: .fixture(.codex)),
                ClaudeAdapter(
                    executable: fixtureBin.appendingPathComponent("claude"), runner: SystemProcessRunner(), clock: clock,
                    environment: environment("claude-complete.jsonl"), policy: .fixture(.claudeCode)),
            ],
            checkout: { _ in clone }, runFolder: runFolder, clock: clock, allowsTier: allowsTier)
    }
}

@Suite struct AccountChooserTests {
    @Test func withBothAccountsEligibleDispatchPicksTheFirstInTheOrderAndReorderingChangesThePick() async throws {
        let both = [candidate(.claudeCode), candidate(.codex)]
        let codexFirst = AccountChooser.choose(tier: 1, candidates: both, order: .standard, at: noon)
        #expect(codexFirst.chosen == .codex)
        #expect(codexFirst.reason == "tier 1, cheapest eligible in the cost order; Claude Code passed over: later in the cost order")
        let claudeFirst = AccountChooser.choose(
            tier: 1, candidates: both, order: AccountOrder(places: [.claudeCode: 1, .codex: 2]), at: noon)
        #expect(claudeFirst.chosen == .claudeCode)
        #expect(claudeFirst.passedOver == [PassedOver(provider: .codex, reason: "later in the cost order")])
        // Through the dispatcher, the stored order decides.
        let bench = try await Bench.make()
        let started = try #require(try await bench.dispatcher().dispatch(item: slice()).dispatched)
        _ = await started.session.allEvents()
        #expect(started.account == .codex)
        #expect(started.decision.line
            == "S-37 → Codex, tier 1, cheapest eligible in the cost order; Claude Code passed over: later in the cost order")
        try await bench.store.setAccountOrder(AccountOrder(places: [.claudeCode: 1, .codex: 2]))
        #expect(try await bench.dispatcher().choose(for: slice("S-38")).chosen == .claudeCode)
    }

    @Test func aTieInTheOrderGoesToTheAccountWithMoreOfItsTightestWindowLeft() {
        let tied = AccountOrder(places: [.claudeCode: 1, .codex: 1])
        let pick = AccountChooser.choose(
            tier: 2, candidates: [candidate(.claudeCode, used: 40), candidate(.codex, used: 70)], order: tied, at: noon)
        #expect(pick.chosen == .claudeCode)
        #expect(pick.passedOver.map(\.description)
            == ["Codex passed over: tied in the cost order with 30% of its tightest window left, against 60%"])
        let flipped = AccountChooser.choose(
            tier: 2, candidates: [candidate(.claudeCode, used: 90), candidate(.codex, used: 20)], order: tied, at: noon)
        #expect(flipped.chosen == .codex)
        // A figure whose reset has passed counts for nothing, so its window reads as untouched.
        #expect(AccountChooser.remaining(usage(.codex, used: 95), at: fiveHourReset + 1) == 100)
        #expect(AccountChooser.remaining(usage(.codex, used: nil), at: noon) == 100)
    }

    @Test func anIneligibleFirstChoiceIsSkippedAndTheLogNamesItsReasons() async throws {
        let bench = try await Bench.make()
        try await bench.store.setPaused(true, for: .codex)
        await bench.ledger.recordLimit(LimitError(provider: .codex, at: noon, resetsAt: fiveHourReset, window: .fiveHour))
        let started = try #require(try await bench.dispatcher().dispatch(item: slice()).dispatched)
        _ = await started.session.allEvents()
        #expect(started.account == .claudeCode)
        #expect(started.decision.reason
            == "tier 1, cheapest eligible in the cost order; Codex passed over: paused; cooling until 2026-12-10T15:00:00Z")
        #expect(try await bench.store.decisions().map(\.line) == [started.decision.line])
    }

    @Test func withNoEligibleAccountTheItemWaitsForTheEarliestResetAndTheLogSaysWhy() async throws {
        let bench = try await Bench.make()
        let later = fiveHourReset + 3600
        await bench.ledger.recordLimit(LimitError(provider: .claudeCode, at: noon, resetsAt: later, window: .fiveHour))
        await bench.ledger.recordLimit(LimitError(provider: .codex, at: noon, resetsAt: fiveHourReset, window: .fiveHour))
        let result = try await bench.dispatcher().dispatch(item: slice())
        let waiting = try #require(result.waiting)
        #expect(waiting.wait == .held(until: fiveHourReset, account: .codex))
        #expect(waiting.decision.kind == .wait && waiting.decision.account == nil)
        #expect(waiting.decision.line == "S-37: tier 1, no account may take it; "
            + "Claude Code passed over: cooling until 2026-12-10T16:00:00Z; "
            + "Codex passed over: cooling until 2026-12-10T15:00:00Z; held until 2026-12-10T15:00:00Z for codex")
        #expect(try await bench.store.decisions() == [waiting.decision])
        #expect(try await bench.store.worktrees().isEmpty)
        #expect(try await bench.store.liveLease(item: "S-37", repository: "example/alpha") == nil)
    }

    @Test func aTierChangeByHandIsLoggedWithOldAndNewTierAndChangesTheNextChoice() async throws {
        let bench = try await Bench.make()
        // Codex takes only tier 1 here, so the tiers differ in eligibility.
        let dispatcher = bench.dispatcher { provider, tier in provider != .codex || tier == 1 }
        #expect(try await dispatcher.choose(for: slice()).chosen == .codex)
        let change = try await dispatcher.setTier(slice(), to: 3)
        #expect(change.kind == .tierChange)
        #expect(change.line == "S-37: tier changed by hand from tier 1 to tier 3")
        #expect(try await bench.store.itemOverride(item: "S-37", repository: "example/alpha") == ItemOverride(tier: 3))
        let started = try #require(try await dispatcher.dispatch(item: slice()).dispatched)
        _ = await started.session.allEvents()
        #expect(started.account == .claudeCode)
        #expect(started.decision.reason == "tier 3, cheapest eligible in the cost order; Codex passed over: tier 3 not allowed")
        #expect(started.brief.hasPrefix("Run /do-slice S-37 (tier 3).\n\n## Prepared work"),
                "the brief reads the tier set by hand")
        #expect(started.brief.hasSuffix(HeldSettings.defaultInstruction
            + "\n\n" + ImprovementNoteSettings().briefInstruction + "\n\n" + OutcomeSettings().briefInstruction()),
                "the instructions remain last")
        // An untiered item is judged at tier 2, and a tier outside 1 to 3 is refused.
        #expect(try await dispatcher.choose(for: slice("S-39", tier: .untiered)).tier == 2)
        await #expect(throws: OverrideError.badTier(4)) { try await dispatcher.setTier(slice(), to: 4) }
        #expect(try await bench.store.decisions().map(\.kind) == [.tierChange, .dispatch])
    }

    @Test func aParkedItemIsSkippedByDispatchUntilUnparkedAndBothAreLogged() async throws {
        let bench = try await Bench.make()
        let dispatcher = bench.dispatcher()
        let parked = try await dispatcher.setParked(slice(), true)
        #expect(parked.line == "S-37: parked by hand")
        #expect(try await dispatcher.dispatch(item: slice()).refusals == [.parked])
        #expect(try await dispatcher.dispatch(item: slice(), account: .codex, reason: .byHand).refusals == [.parked])
        #expect(try await bench.store.worktrees().isEmpty)
        let unparked = try await dispatcher.setParked(slice(), false)
        #expect(unparked.line == "S-37: unparked by hand")
        let started = try #require(try await dispatcher.dispatch(item: slice()).dispatched)
        _ = await started.session.allEvents()
        #expect(try await bench.store.decisions().map(\.kind) == [.park, .unpark, .dispatch])
    }

    @Test func theBestAccountNowIsTheChoosersPickAndReadsNoneWithNothingEligible() async throws {
        let bench = try await Bench.make()
        let dispatcher = bench.dispatcher()
        #expect(try await dispatcher.bestAccount(next: [slice()]) == (try await dispatcher.choose(for: slice()).chosen))
        #expect(try await dispatcher.bestAccount(next: [slice()]) == .codex)
        #expect(try await dispatcher.bestAccount(next: []) == nil)
        // A parked first row is skipped for the next one.
        try await dispatcher.setParked(slice(), true)
        try await bench.store.setAccountOrder(AccountOrder(places: [.claudeCode: 1, .codex: 2]))
        #expect(try await dispatcher.bestAccount(next: [slice(), slice("S-38")]) == .claudeCode)
        #expect(try await dispatcher.bestAccount(next: [slice()]) == nil)
        for provider in Provider.allCases { try await bench.store.setPaused(true, for: provider) }
        #expect(try await dispatcher.bestAccount(next: [slice("S-38")]) == nil)
        // The snapshot carries it, and an older state file without it reads none.
        let state = LedgerState(bestAccount: .codex)
        let decoded = try JSONDecoder().decode(LedgerState.self, from: JSONEncoder().encode(state))
        #expect(decoded.bestAccount == .codex)
        #expect(try JSONDecoder().decode(LedgerState.self, from: Data("{}".utf8)).bestAccount == nil)
    }

    @Test func theOrderIsStoredByProviderAndDefaultsToCodexFirst() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-order-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder)
        #expect(try await store.accountOrder() == .standard)
        #expect(AccountOrder.standard.place(.codex) == 1 && AccountOrder.standard.place(.claudeCode) == 2)
        var order = AccountOrder.standard
        order[.claudeCode] = 1
        order[.codex] = 0
        #expect(order.places == [.claudeCode: 1, .codex: 1], "a place is at least 1")
        try await store.setAccountOrder(order)
        #expect(try await store.setting(AccountOrder.settingKey) == #"{"claude-code":1,"codex":1}"#)
        #expect(try await store.accountOrder() == order)
        #expect(AccountOrder(places: [.codex: 1]).place(.claudeCode) == 2, "an account with no place is last")
    }

    @Test func theAutoDispatchScenarioShowsEachChoiceAndItsLoggedReasons() async throws {
        let runs = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-auto-runs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: runs) }
        let export = try await ScenarioRunner().run(
            scenarioAt: Repository.fixture("scenarios/auto-dispatch.json"), runsFolder: runs)
        let dispatches = try #require(export.dispatches)
        #expect(dispatches.map(\.outcome) == ["started", "refused", "started"])
        #expect(dispatches[0].account == .codex)
        #expect(dispatches[1].refusals == ["parked by hand"])
        #expect(export.decisions?.map(\.line) == [
            "S-14 → Codex, tier 1, cheapest eligible in the cost order; Claude Code passed over: later in the cost order",
            "S-15: parked by hand",
            "S-15: unparked by hand",
            "S-15: tier changed by hand from tier 2 to tier 3",
            "S-15 → Codex, tier 3, cheapest eligible in the cost order; Claude Code passed over: later in the cost order",
        ])
        #expect(export.sessions.count == 2)
        #expect(export.bestAccount == .codex)
    }
}
