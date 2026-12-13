import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL
private let noon = try! Date("2026-12-10T12:00:00Z", strategy: .iso8601)

/// `text` quoted for `/bin/sh`.
private func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

private func row(_ id: String = "S-911", tier: QueueItem.Tier = .tier(1)) -> QueueItem {
    QueueItem(
        id: id, title: "An item that may fail", repository: "example/alpha", itemClass: .slice, version: "v1.0.0",
        lane: "LOOP", tier: tier, landing: "origin/master", brief: "SLICES.md#\(id.lowercased())", skill: "do-slice")
}

/// A repository, a store whose accounts have both passed their canary, both fake CLIs and a run
/// folder, on one `ManualClock` at noon.
private struct Bench {
    let repo: TempRepo
    let clock: ManualClock
    let store: Store
    let runFolder: RunFolder

    var home: URL { repo.folder.appendingPathComponent("home", isDirectory: true) }
    var log: DecisionLog { DecisionLog(store: store, runFolder: runFolder) }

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
        return Bench(
            repo: repo, clock: ManualClock(now: noon), store: store,
            runFolder: RunFolder(root: repo.folder.appendingPathComponent("runs", isDirectory: true), startedAt: noon))
    }

    func environment(_ stream: String) -> [String: String] {
        [
            "PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path,
            "CROISQUESSEIN_FIXTURE": Repository.fixture("streams/\(stream)").path,
        ]
    }

    func dispatcher(
        tiers: AccountTiers = .standard, claude: String = "claude-landed.jsonl", codex: String = "codex-landed.jsonl",
        queue: URL? = nil
    ) async throws -> Dispatcher {
        let clone = repo.clone
        let source = queue.map { file in
            WorkSource(
                settings: WorkSourceSettings(
                    queueCommand: "\(quoted(fixtureBin.appendingPathComponent("queue").path)) \(quoted(file.path))"),
                runner: SystemProcessRunner(), clock: clock, home: home)
        }
        return Dispatcher(
            store: store, ledger: try await Ledger(store: store, sources: [], probes: [], clock: clock),
            workSource: source,
            worktrees: WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock),
            adapters: [
                ClaudeAdapter(
                    executable: fixtureBin.appendingPathComponent("claude"), runner: SystemProcessRunner(), clock: clock,
                    environment: environment(claude), cliVersion: "2.1.334", policy: .fixture(.claudeCode)),
                CodexAdapter(
                    executable: fixtureBin.appendingPathComponent("codex"), runner: SystemProcessRunner(), clock: clock,
                    environment: environment(codex), cliVersion: "0.173.0", policy: .fixture(.codex)),
            ],
            checkout: { _ in clone }, runFolder: runFolder, clock: clock, allowsTier: Tiers.rule(tiers))
    }

    /// A queue file holding `rows`.
    func queue(_ rows: [[String: Any]]) throws -> URL {
        let file = repo.folder.appendingPathComponent("queue.json")
        try JSONSerialization.data(withJSONObject: ["format": 1, "currentVersion": "v1.0.0", "items": rows])
            .write(to: file)
        return file
    }
}

private func queueRow(_ id: String, tier: Int?) -> [String: Any] {
    var row: [String: Any] = [
        "id": id, "title": "An item that may fail", "repository": "example/alpha", "class": 2, "version": "v1.0.0",
        "lane": "LOOP", "landing": "origin/master", "brief": "SLICES.md#\(id.lowercased())", "skill": "do-slice",
    ]
    if let tier { row["tier"] = tier }
    return row
}

/// One test at a time: each runs fake CLIs and git, and the suite beside time-limited ones (`ConfigPipelineTests`)
/// must not crowd them on CI's runner.
@Suite(.serialized) struct TierTests {
    private func configure(_ bench: Bench) async throws -> QueueItem {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let scenario = try decoder.decode(Scenario.self, from: Data(contentsOf: Repository.fixture("scenarios/tier-escalation.json")))
        try await bench.store.setWorkerSettings(try #require(scenario.workerSettings))
        return try await refresh(bench)
    }

    private func refresh(_ bench: Bench) async throws -> QueueItem {
        let dispatcher = try await bench.dispatcher(queue: Repository.fixture("queues/tier-escalation.json"))
        return try #require(await dispatcher.workSource?.refresh().items.first)
    }

    @Test func failureSurvivesAQueueRefreshAndStoreRestartButNotAcrossRepositories() async throws {
        let bench = try await Bench.make()
        let item = try await configure(bench)
        let dispatcher = try await bench.dispatcher(codex: "codex-failed.jsonl")
        let start = try #require(try await dispatcher.dispatch(item: item, account: .codex, reason: .byHand).dispatched)
        #expect(start.request.worker?.inputs.choice.model == "fixture-small")
        let worker = ItemWorker(dispatcher: dispatcher, git: bench.repo.git, home: bench.home)
        _ = try await worker.work(start, startedAt: noon, queue: [item])
        let receipt = try #require(try await bench.store.attempts().first)
        #expect(receipt.lockedDefault == true)
        #expect(receipt.missing.contains("observedModel"))
        #expect(!receipt.missing.contains("selectedModel"))
        #expect(try await bench.store.tierFailures(item: item.id, repository: item.repository).isEmpty)
        await bench.store.close()
        let reopened = try Store(folder: bench.repo.folder.appendingPathComponent("store", isDirectory: true))
        let next = Bench(repo: bench.repo, clock: bench.clock, store: reopened, runFolder: bench.runFolder)
        let refreshed = try await refresh(next)
        let manual = try await next.dispatcher()
        let retry = try #require(try await manual.dispatch(item: refreshed, account: .codex, reason: .byHand).dispatched)
        _ = await retry.session.allEvents()
        #expect(retry.request.worker?.requestedModel == "fixture-small")
        #expect(retry.request.worker?.inputs.choice.model == "fixture-large")
        #expect(retry.decision.reason.contains("locked_default"))
        try await manual.release(item)
        var other = refreshed
        other.repository = "example/other"
        let independent = try #require(try await manual.dispatch(item: other, account: .codex, reason: .byHand).dispatched)
        _ = await independent.session.allEvents()
        #expect(independent.request.worker?.inputs.choice.model == "fixture-small")
    }

    @Test func rejectionForcesCapableDespiteFreshCheapAdvice() async throws {
        let bench = try await Bench.make()
        let item = try await configure(bench)
        let repair = RepairItem(id: "repair-1", item: item.id, branch: WorktreeManager.branch(for: item.id),
                                blocker: "conflict", log: "check", createdAt: noon)
        try await bench.store.recordOutcomes([OutcomeAction(
            item: item.id, outcome: .queued, step: .repair, reason: "rejected", repair: repair,
            repository: item.repository, at: noon)])
        let retry = try #require(try await bench.dispatcher().dispatch(item: item).dispatched)
        _ = await retry.session.allEvents()
        #expect(retry.request.worker?.inputs.choice.model == "fixture-large")
        #expect(retry.request.worker?.lockedDefault == true)
    }

    @Test func limitAndLiveWaitDoNotEscalateAndHandoffUsesReceivingPolicy() async throws {
        let bench = try await Bench.make()
        let item = try await configure(bench)
        let dispatcher = try await bench.dispatcher(codex: "codex-limit.jsonl")
        let start = try #require(try await dispatcher.dispatch(item: item).dispatched)
        #expect(try await dispatcher.dispatch(item: item).refusals == [.leaseHeld(start.lease)])
        var dependent = row()
        dependent.waitsOnItems = [item.id]
        let worker = ItemWorker(dispatcher: dispatcher, git: bench.repo.git, home: bench.home)
        _ = try await worker.work(start, startedAt: noon, queue: [item, dependent])
        let attempts = try await bench.store.attempts()
        #expect(attempts.map(\.lockedDefault) == [false, false])
        #expect(attempts.map { $0.identity.worker?.inputs.choice.model } == ["fixture-small", "claude-fixture-1"])
        #expect(attempts.last?.identity.stage == "handoff")
        #expect(try await bench.store.tierFailures(item: item.id, repository: item.repository).isEmpty)
    }

    @Test func riskOrConflictingAdviceRulesOutFast() async throws {
        let bench = try await Bench.make()
        var item = try await configure(bench)
        let policy = try await bench.store.workerSettings()[.codex].policy
        func selected(_ row: QueueItem) -> String? {
            WorkerLaunch(provider: .codex, version: "0.173.0", policy: policy,
                         item: row, locked: false, fresh: true, at: noon).inputs.choice.model
        }
        #expect(selected(item) == "fixture-small")
        item.itemClass = .urgentDefect
        #expect(selected(item) == "fixture-large")
        item.itemClass = .slice
        item.ownedPaths = ["Sources/**"]
        #expect(selected(item) == "fixture-large")
        item.ownedPaths = ["README.md"]
        let text = String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
        let conflict = try JSONDecoder().decode(QueueItem.self, from: Data(text.replacingOccurrences(of: "low", with: "standard").utf8))
        #expect(selected(conflict) == "fixture-large")
    }

    @Test func anUntieredItemIsTreatedAsTierTwoEverywhereATierIsRead() async throws {
        let untiered = row(tier: .untiered)
        #expect(Tiers.tier(untiered) == 2)
        #expect(Tiers.judged(untiered).tier == .tier(2))
        #expect(Tiers.judged(row(tier: .tier(3))).tier == .tier(3))
        let bench = try await Bench.make()
        // The chooser judges it at tier 2, so an account allowing only tier 1 is passed over.
        let tiers = AccountTiers(allowed: [.codex: [1]])
        let pick = try await bench.dispatcher(tiers: tiers).choose(for: untiered)
        #expect(pick.tier == 2)
        #expect(pick.chosen == .claudeCode)
        // A failure counts at tier 2.
        try await Tiers.recordFailure(untiered, reason: "red", store: bench.store, log: bench.log, at: noon)
        #expect(try await bench.store.tierFailures(item: "S-911", repository: "example/alpha").map(\.tier) == [2])
        // An unattended run reads it as tier 2 in its decision and in the brief it writes.
        let queue = try bench.queue([queueRow("S-912", tier: nil)])
        let run = UnattendedRun(
            dispatcher: try await bench.dispatcher(tiers: tiers, queue: queue), git: bench.repo.git, bound: .items(1),
            home: bench.home)
        let taken = try #require(await { () async throws -> RunItem? in
            if case .took(let item) = try await run.next() { return item }
            return nil
        }())
        #expect(taken.accounts == [.claudeCode])
        let decision = try #require(try await bench.store.decisions(item: "S-912").first)
        #expect(decision.reason.hasPrefix("tier 2, cheapest eligible in the cost order; Codex passed over: tier 2 not allowed"))
        let brief = try String(contentsOf: bench.runFolder.url.appendingPathComponent(taken.briefFile), encoding: .utf8)
        #expect(brief.hasPrefix("Run /do-slice S-912 (tier 2)."))
    }

    @Test func anItemFailingTwiceAtTierOneMovesToTierTwoAndTheLogGivesBothFailuresAsTheReason() async throws {
        let bench = try await Bench.make()
        let item = row()
        #expect(try await Tiers.recordFailure(item, reason: "the tests fail", store: bench.store, log: bench.log, at: noon) == nil)
        bench.clock.advance(by: .seconds(600))
        let escalation = try await Tiers.recordFailure(
            item, reason: "the build fails", store: bench.store, log: bench.log, at: bench.clock.now)
        guard case .movedUp(let from, let to, let decision) = escalation else {
            Issue.record("expected a move up, got \(String(describing: escalation))")
            return
        }
        #expect(from == 1 && to == 2)
        #expect(decision.kind == .tierChange)
        #expect(decision.reason == "escalated from tier 1 to tier 2 after two failures at tier 1: failure 1 at tier 1: "
            + "the tests fail; failure 2 at tier 1: the build fails")
        #expect(try await bench.store.itemOverride(item: "S-911", repository: "example/alpha") == ItemOverride(tier: 2))
        #expect(try await bench.store.decisions(item: "S-911") == [decision])
        // The next failure counts at tier 2, from none.
        #expect(try await Tiers.recordFailure(item, reason: "again", store: bench.store, log: bench.log, at: noon) == nil)
        #expect(try await bench.store.tierFailures(item: "S-911", repository: "example/alpha", tier: 2).count == 1)
    }

    @Test func oneFailureThenASuccessDoesNotEscalate() async throws {
        let bench = try await Bench.make()
        // Codex fails the item once; its retry lands on Claude Code, cheaper once Codex is paused.
        let queue = try bench.queue([queueRow("S-911", tier: 1)])
        let run = UnattendedRun(
            dispatcher: try await bench.dispatcher(codex: "codex-failed.jsonl", queue: queue), git: bench.repo.git,
            bound: .items(3), home: bench.home)
        guard case .took(let failed) = try await run.next() else { Issue.record("not taken"); return }
        #expect(failed.step == "marked")
        try await bench.store.setPaused(true, for: .codex)
        guard case .took(let landed) = try await run.next() else { Issue.record("not retried"); return }
        #expect(landed.accounts == [.claudeCode])
        #expect(landed.step == "closed")
        guard case .stopped(let stop) = try await run.next() else { Issue.record("not stopped"); return }
        #expect(stop.kind == .nothingEligible)
        #expect(try await bench.store.itemOverride(item: "S-911", repository: "example/alpha") == .none)
        #expect(try await bench.store.decisions(item: "S-911").map(\.kind) == [.dispatch, .outcome, .dispatch, .outcome])
    }

    @Test func anAccountAllowedOnlyTierOneIsNeverChosenForATierTwoItemAndTheLogSaysWhy() async throws {
        let bench = try await Bench.make()
        let tiers = AccountTiers(allowed: [.codex: [1]])
        let dispatcher = try await bench.dispatcher(tiers: tiers)
        let started = try #require(try await dispatcher.dispatch(item: row(tier: .tier(2))).dispatched)
        _ = await started.session.allEvents()
        #expect(started.account == .claudeCode)
        #expect(started.decision.line
            == "S-911 → Claude Code, tier 2, cheapest eligible in the cost order; Codex passed over: tier 2 not allowed")
        // With Claude Code paused, the item waits rather than go to Codex.
        try await bench.store.setPaused(true, for: .claudeCode)
        let waiting = try #require(try await dispatcher.dispatch(item: row("S-913", tier: .tier(2))).waiting)
        #expect(waiting.decision.reason.contains("Codex passed over: tier 2 not allowed"))
        #expect(waiting.decision.account == nil)
        // Tier 1 still goes to Codex, first in the cost order.
        try await bench.store.setPaused(false, for: .claudeCode)
        #expect(try await dispatcher.choose(for: row("S-914", tier: .tier(1))).chosen == .codex)
        #expect(tiers.tiers(.claudeCode) == [1, 2, 3])
    }

    @Test func aTierThreeItemFailingTwiceIsParkedForTheInboxInsteadOfEscalating() async throws {
        let bench = try await Bench.make()
        let item = row(tier: .tier(3))
        try await Tiers.recordFailure(item, reason: "too wide", store: bench.store, log: bench.log, at: noon)
        let escalation = try await Tiers.recordFailure(item, reason: "still too wide", store: bench.store, log: bench.log, at: noon)
        guard case .parked(let parked, let decision) = escalation else {
            Issue.record("expected a park, got \(String(describing: escalation))")
            return
        }
        #expect(parked.reason == Tiers.parkReason)
        #expect(parked.detail == "failure 1 at tier 3: too wide; failure 2 at tier 3: still too wide")
        #expect(try await bench.store.parkedItems(item: "S-911") == [parked])
        #expect(decision.kind == .park)
        #expect(decision.reason.hasPrefix("parked for the inbox, as tier 3 cannot move up: failure 1 at tier 3: too wide"))
        #expect(try await bench.store.itemOverride(item: "S-911", repository: "example/alpha").tier == nil)

        // An unattended run takes a parked item no more.
        let queue = try bench.queue([queueRow("S-911", tier: 3)])
        let run = UnattendedRun(
            dispatcher: try await bench.dispatcher(queue: queue), git: bench.repo.git, bound: .items(1), home: bench.home)
        guard case .stopped(let stop) = try await run.next() else { Issue.record("not stopped"); return }
        #expect(stop.kind == .nothingEligible)
    }

    @Test func aHandDispatchToADisallowedAccountNeedsTheExplicitOverrideAndIsLogged() async throws {
        let bench = try await Bench.make()
        let tiers = AccountTiers(allowed: [.codex: [1]])
        let dispatcher = try await bench.dispatcher(tiers: tiers)
        let item = row(tier: .tier(2))
        guard case .refused(let refusal) = try await Tiers.dispatchByHand(
            item, to: .codex, through: dispatcher, tiers: tiers) else {
            Issue.record("not refused")
            return
        }
        #expect(refusal.description == "Codex allows tier 1, not tier 2; dispatching it there overrides the tier rule")
        #expect(try await bench.store.decisions().isEmpty)
        #expect(try await bench.store.liveLease(item: "S-911", repository: "example/alpha") == nil)
        let overridden = try #require(try await Tiers.dispatchByHand(
            item, to: .codex, through: dispatcher, tiers: tiers, overridingTierRule: true).result?.dispatched)
        _ = await overridden.session.allEvents()
        #expect(overridden.account == .codex)
        #expect(overridden.decision.line == "S-911 → Codex, chosen by hand, overriding the tier rule: Codex allows tier 1, not tier 2")
        // An allowed account needs no override and logs a plain hand dispatch.
        let allowed = try #require(try await Tiers.dispatchByHand(
            row("S-916", tier: .tier(1)), to: .codex, through: dispatcher, tiers: tiers).result?.dispatched)
        _ = await allowed.session.allEvents()
        #expect(allowed.decision.line == "S-916 → Codex, chosen by hand")
    }

    @Test func eachAccountsTiersReadAndWriteAndDefaultToEveryTier() async throws {
        let decoded = try JSONDecoder().decode(AccountTiers.self, from: Data(#"{"codex":[1,7],"other":[2]}"#.utf8))
        #expect(decoded == AccountTiers(allowed: [.codex: [1]]))
        #expect(decoded.allows(.codex, 1) && !decoded.allows(.codex, 2) && decoded.allows(.claudeCode, 3))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(String(decoding: try encoder.encode(AccountTiers(allowed: [.codex: [2, 1]])), as: UTF8.self)
            == #"{"codex":[1,2]}"#)
        let bench = try await Bench.make()
        #expect(try await bench.store.accountTiers() == .standard)
        try await bench.store.setAccountTiers(decoded)
        #expect(try await bench.store.accountTiers() == decoded)
        #expect(TierRefusal(account: .codex, tier: 2, allowed: []).rule == "Codex allows no tier, not tier 2")
    }

    @Test func theTierEscalationScenarioShowsTwoFailuresTheMoveUpAndTheLoggedReason() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/tier-escalation.json"))
        let run = try #require(export.unattended?.first)
        #expect(run.items.map(\.step) == ["marked", "marked", "closed"])
        #expect(run.items.map(\.accounts) == [[.codex], [.codex], [.claudeCode]])
        let decisions = try #require(export.decisions?.filter { $0.kind != .outcome && $0.kind != .stop })
        #expect(decisions.map(\.kind) == [.dispatch, .dispatch, .tierChange, .dispatch])
        #expect(decisions.compactMap { $0.inputs?.worker?.choice.model } ==
            ["fixture-small", "fixture-large", "claude-fixture-1"])
        #expect(decisions[1].reason.contains("locked_default"))
        #expect(decisions[2].reason == "escalated from tier 1 to tier 2 after two failures at tier 1: failure 1 at "
            + "tier 1: the tests still fail; failure 2 at tier 1: the tests still fail")
        #expect(decisions[3].reason.hasPrefix("tier 2, cheapest eligible in the cost order; Codex passed over: tier 2 not allowed"))
    }
}
