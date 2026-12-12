import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

private let fixtureBin = Repository.fixture("bin").standardizedFileURL
private let noon = try! Date("2026-12-10T12:00:00Z", strategy: .iso8601)
private let fiveHourReset = try! Date("2026-12-10T15:00:00Z", strategy: .iso8601)

/// `text` quoted for `/bin/sh`.
private func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// A reported snapshot seen at noon with the five-hour window at `used` percent, resetting at three.
private func reported(_ provider: Provider, used: Double) -> UsageSnapshot {
    UsageSnapshot(provider: provider, source: .reported, observedAt: noon, windows: [
        UsageWindow(kind: .fiveHour, usedPercent: used, resetsAt: fiveHourReset),
    ])
}

/// A repository and a store whose accounts have both passed their canary, Claude Code's five-hour
/// window at 75% against a 70% reserve and Codex's at 20%, a ledger over it, both fake CLIs, the
/// `manual-drop` queue as the work source and a run folder, on one `ManualClock` at noon.
private struct Bench {
    let repo: TempRepo
    let clock: ManualClock
    let store: Store
    let ledger: Ledger
    let runFolder: RunFolder
    let workSource: WorkSource
    var home: URL { repo.folder.appendingPathComponent("home", isDirectory: true) }

    static let rules = AccountRules(claudeCode: AccountRule(reservePercent: 70, weeklyPacing: false))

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
        try await store.setAccountRules(rules)
        try await store.recordUsage(reported(.claudeCode, used: 75))
        try await store.recordUsage(reported(.codex, used: 20))
        let clock = ManualClock(now: noon)
        let home = repo.folder.appendingPathComponent("home", isDirectory: true)
        let command = quoted(fixtureBin.appendingPathComponent("queue").path) + " "
            + quoted(Repository.fixture("queues/manual-drop.json").path)
        let source = WorkSource(settings: WorkSourceSettings(queueCommand: command), clock: clock, home: home)
        await source.refresh()
        return Bench(
            repo: repo, clock: clock, store: store,
            ledger: try await Ledger(store: store, sources: [], probes: [], clock: clock),
            runFolder: RunFolder(root: repo.folder.appendingPathComponent("runs", isDirectory: true), startedAt: noon),
            workSource: source)
    }

    func environment(_ stream: String) -> [String: String] {
        [
            "PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path,
            "CROISQUESSEIN_FIXTURE": Repository.fixture("streams/\(stream)").path,
        ]
    }

    func dispatcher(allowsTier: @escaping @Sendable (Provider, Int) -> Bool = { _, _ in true }) -> Dispatcher {
        let clone = repo.clone
        return Dispatcher(
            store: store, ledger: ledger, workSource: workSource,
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

    func row(_ id: String) async throws -> QueueItem {
        try #require(await workSource.state.items.first { $0.id == id })
    }
}

/// The queue's order as `manual-drop` gives it: the decision owed, then S-14 (next), then S-15.
private let manualDropQueue = QueueInputs(currentVersion: "v1.0.0", next: "S-14", rows: [
    QueueRowInputs(id: "D-90", tier: nil, eligible: false, skipReasons: [SkipReason(.decisionOwed)]),
    QueueRowInputs(id: "S-14", tier: 1, eligible: true),
    QueueRowInputs(id: "S-15", tier: 2, eligible: false, skipReasons: [SkipReason(.waitsOnItems, ["S-14"])]),
])

/// Both accounts as the bench leaves them: Claude Code over its reserve, Codex eligible.
private func benchAccounts(mode: DecisionInputs.Mode) -> [AccountInputs] {
    let sizing = SizeAssessment(tokens: 10_000, basis: .startingGuess, remainingTokens: nil, resetsAt: nil)
    return [
        AccountInputs(
            provider: .claudeCode,
            refusals: [.reserve(window: .fiveHour, usedPercent: 75, reservePercent: 70)],
            windows: [
                UsageWindowReading(
                    kind: .fiveHour, figure: UsageWindow(kind: .fiveHour, usedPercent: 75, resetsAt: fiveHourReset),
                    source: .reported, observedAt: noon),
                UsageWindowReading(kind: .weekly),
            ],
            nextReset: fiveHourReset, sizing: mode == .automatic ? sizing : nil),
        AccountInputs(
            provider: .codex, refusals: [],
            windows: [
                UsageWindowReading(
                    kind: .fiveHour, figure: UsageWindow(kind: .fiveHour, usedPercent: 20, resetsAt: fiveHourReset),
                    source: .reported, observedAt: noon),
                UsageWindowReading(kind: .weekly),
            ],
            nextReset: fiveHourReset, sizing: sizing),
    ]
}

private let benchSettings = SettingsInputs(
    accountRules: Bench.rules, accountOrder: .standard,
    tierRules: [TierRule(provider: .claudeCode, tiers: [1, 2, 3]), TierRule(provider: .codex, tiers: [1, 2, 3])])

@Suite struct DecisionInputsTests {
    @Test func anAutomaticDispatchStoresTheQueuesOrderEachAccountsEligibilityAndFiguresAndTheSettingsItRead() async throws {
        let bench = try await Bench.make()
        let started = try #require(try await bench.dispatcher().dispatch(item: bench.row("S-14")).dispatched)
        _ = await started.session.allEvents()
        #expect(started.account == .codex)
        let inputs = try #require(started.decision.inputs)
        #expect(inputs == DecisionInputs(
            mode: .automatic, item: ItemInputs(id: "S-14", tier: 1, itemClass: .slice), queue: manualDropQueue,
            departure: nil, accounts: benchAccounts(mode: .automatic), settings: benchSettings))
        #expect(inputs.version == DecisionInputs.currentVersion)
        #expect(inputs.account(.claudeCode)?.eligibility.description
            == "reserve: five-hour window at 75% is above the 70% reserve")
        #expect(started.decision.inputsNote == "inputs recorded")
        // The record is enough to make the same choice again, with nothing live read.
        let candidates = inputs.accounts.map { account in
            AccountCandidate(
                provider: account.provider, eligibility: account.eligibility,
                usage: AccountUsage(provider: account.provider), sizing: account.sizing)
        }
        let settings = try #require(inputs.settings)
        let again = AccountChooser.choose(
            tier: inputs.item.tier ?? 2, candidates: candidates, order: settings.accountOrder,
            allowsTier: { provider, tier in settings.tierRules.first { $0.provider == provider }?.tiers.contains(tier) ?? false },
            at: started.decision.at)
        #expect(again.chosen == started.account)
        #expect(again.reason == started.decision.reason)
        // A wait records the same: the chooser's judgement of each account and the settings.
        try await bench.store.setPaused(true, for: .codex)
        let waiting = try #require(try await bench.dispatcher().dispatch(item: bench.row("S-15")).waiting)
        let waited = try #require(waiting.decision.inputs)
        #expect(waited.mode == .automatic && waited.item == ItemInputs(id: "S-15", tier: 2, itemClass: .slice))
        #expect(waited.account(.codex)?.refusals == [.paused])
        #expect(waited.settings == benchSettings)
        #expect(waited.queue?.rows.map(\.id) == ["D-90", "S-14", "S-15"])
    }

    @Test func aManualDropStoresTheSameAndRecordsByHand() async throws {
        let bench = try await Bench.make()
        let started = try #require(try await bench.dispatcher()
            .dispatch(item: bench.row("S-14"), account: .codex, reason: .byHand).dispatched)
        _ = await started.session.allEvents()
        #expect(started.decision.line == "S-14 → Codex, chosen by hand")
        #expect(started.decision.inputs == DecisionInputs(
            mode: .byHand, item: ItemInputs(id: "S-14", tier: 1, itemClass: .slice), queue: manualDropQueue,
            departure: nil, accounts: benchAccounts(mode: .byHand), settings: benchSettings))
        let line = try String(contentsOf: bench.runFolder.url.appendingPathComponent("decisions.jsonl"), encoding: .utf8)
        #expect(line.contains(#""mode":"by hand""#), "\(line)")
        // A change by hand to the item reads no account or setting, and says so.
        let change = try await bench.dispatcher().setTier(bench.row("S-15"), to: 3)
        #expect(change.inputs == DecisionInputs(mode: .byHand, item: ItemInputs(id: "S-15", tier: 2, itemClass: .slice)))
        let parked = try await bench.dispatcher().setParked(bench.row("S-15"), true)
        #expect(parked.inputs == DecisionInputs(
            mode: .byHand, item: ItemInputs(id: "S-15", tier: 3, tierByHand: 3, itemClass: .slice)))
    }

    @Test func aDepartureFromTheOrderStoresTheOrderAndItsLoggedReason() async throws {
        let bench = try await Bench.make()
        // S-15 waits on S-14, so dropping it departs from the order, overriding the wait.
        let started = try #require(try await bench.dispatcher()
            .dispatch(item: bench.row("S-15"), account: .codex, reason: .byHand).dispatched)
        _ = await started.session.allEvents()
        let inputs = try #require(started.decision.inputs)
        #expect(inputs.queue == manualDropQueue)
        #expect(inputs.departure == OrderDeparture(
            chosen: "S-15", orderNext: "S-14", reason: "chosen by hand",
            overrides: [SkipReason(.waitsOnItems, ["S-14"])], at: noon))
        #expect(inputs.departure?.description == "S-15 ahead of S-14: chosen by hand (overrides: waits on S-14)")
        #expect(await bench.workSource.state.departures.map(\.description) == [inputs.departure?.description])
    }

    @Test func storedInputsReadBackEqualToWhatWasWritten() async throws {
        let bench = try await Bench.make()
        let started = try #require(try await bench.dispatcher().dispatch(item: bench.row("S-14")).dispatched)
        _ = await started.session.allEvents()
        #expect(try await bench.store.decisions() == [started.decision])
        #expect(try DecisionLog.read(runFolder: bench.runFolder.url) == [started.decision])
        // The record survives an encode and decode unchanged, and a time finer than the second is
        // kept as the record keeps it, so what is returned is what is stored.
        let inputs = try #require(started.decision.inputs)
        #expect(try DecisionInputs.decoded(inputs.encoded()) == inputs)
        var finer = inputs
        finer.departure = OrderDeparture(chosen: "S-14", orderNext: nil, reason: "r", at: noon + 0.25)
        let kept = try await DecisionLog(store: bench.store, runFolder: bench.runFolder).record(Decision(
            at: noon + 0.5, run: "r", item: "S-14", repository: "example/alpha", account: .codex, reason: "r",
            inputs: finer))
        #expect(try await bench.store.decisions().last == kept)
        #expect(try DecisionLog.read(runFolder: bench.runFolder.url).last == kept)
        // A record without a version is version 1's.
        let unversioned = try #require(String(data: inputs.encoded(), encoding: .utf8))
            .replacingOccurrences(of: #","version":1"#, with: "")
        #expect(!unversioned.contains(#""version""#))
        #expect(try DecisionInputs.decoded(Data(unversioned.utf8)) == inputs)
    }

    @Test func aDecisionRowWithoutInputsReadsInputsNotRecorded() async throws {
        let bench = try await Bench.make()
        // A row as S-34 stored it, before the inputs column existed.
        let file = bench.repo.folder.appendingPathComponent("store", isDirectory: true)
            .appendingPathComponent(Store.fileName)
        let connection = try SQLiteConnection(url: file, readOnly: false)
        try connection.query(
            "INSERT INTO decisions (at, run, item, repository, kind, account, reason) VALUES (?, ?, ?, ?, ?, ?, ?)",
            [
                .integer(Int64(noon.timeIntervalSince1970)), .text("run-old"), .text("S-14"), .text("example/alpha"),
                .text("dispatch"), .text("codex"), .text("chosen by hand"),
            ])
        let old = try #require(try await bench.store.decisions().first)
        #expect(old.line == "S-14 → Codex, chosen by hand")
        #expect(old.inputs == nil)
        #expect(old.inputsNote == "inputs not recorded")
        // In the run folder's file: written as the text, and a line from before S-75 reads the same.
        let encoded = try #require(String(data: DecisionLog.encoded(old), encoding: .utf8))
        #expect(encoded.contains(#""inputs":"inputs not recorded""#), "\(encoded)")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(Decision.self, from: Data(encoded.utf8)) == old)
        let before = #"{"account":"codex","at":"2026-12-10T12:00:00Z","item":"S-14","kind":"dispatch","#
            + #""line":"S-14 → Codex, chosen by hand","reason":"chosen by hand","repository":"example/alpha","run":"run-old"}"#
        #expect(try decoder.decode(Decision.self, from: Data(before.utf8)) == old)
    }

    @Test func theChoicesMadeAreTheSameAsBeforeForTheSameFixtureRun() async throws {
        let runs = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-inputs-runs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: runs) }
        let export = try await ScenarioRunner().run(
            scenarioAt: Repository.fixture("scenarios/auto-dispatch.json"), runsFolder: runs)
        let decisions = try #require(export.decisions)
        // S-37's lines for this run, unchanged.
        #expect(decisions.map(\.line) == [
            "S-14 → Codex, tier 1, cheapest eligible in the cost order; Claude Code passed over: later in the cost order",
            "S-15: parked by hand",
            "S-15: unparked by hand",
            "S-15: tier changed by hand from tier 2 to tier 3",
            "S-15 → Codex, tier 3, cheapest eligible in the cost order; Claude Code passed over: later in the cost order",
        ])
        #expect(export.dispatches?.map(\.outcome) == ["started", "refused", "started"])
        // Each decision carries its inputs in the export.
        #expect(decisions.map(\.inputs?.mode) == [.automatic, .byHand, .byHand, .byHand, .automatic])
        let last = try #require(decisions.last?.inputs)
        #expect(last.item == ItemInputs(id: "S-15", tier: 3, tierByHand: 3, itemClass: .slice))
        #expect(last.queue?.rows.map(\.id) == ["D-90", "S-14", "S-15"])
        #expect(last.accounts.map(\.provider) == [.claudeCode, .codex])
        #expect(last.settings?.accountOrder == AccountOrder(places: [.codex: 1, .claudeCode: 2]))
        let json = try #require(String(data: ScenarioRunner.encode(export), encoding: .utf8))
        #expect(json.contains(#""accountOrder""#) && json.contains(#""tierRules""#), "\(json)")
    }
}
