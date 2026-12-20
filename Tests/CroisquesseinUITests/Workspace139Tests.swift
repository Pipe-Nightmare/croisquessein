import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-139.json")
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func quote(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// One queue row of the bench's file. Two projects show `B-26`; their queue keys differ.
private func row(
    _ id: String, _ number: String, repository: String = ReviewBench.alpha, title: String? = nil,
    paths: [String] = []
) -> [String: Any] {
    var row: [String: Any] = [
        "id": id, "displayID": number, "title": title ?? "Row \(number)", "repository": repository, "class": 2,
        "version": "v1.4.0", "lane": "WORKSPACE", "tier": 2, "landing": "origin/master",
        "brief": "docs/slices/\(number).md", "skill": "do-slice",
    ]
    if !paths.isEmpty { row["ownedPaths"] = paths }
    return row
}

/// The service in process over a queue file the test rewrites, both fake CLIs (optionally held
/// until released) and one checkout serving both projects: the isolated harness of WORKSPACE.md.
private struct ReviewBench {
    static let alpha = "example/alpha"
    static let beta = "example/beta"

    let repo: TempRepo
    let store: Store
    let clock: ManualClock
    let service: RunService
    let client: ServiceClient
    let queueFile: URL

    var runs: URL { repo.folder.appendingPathComponent("store/Runs") }

    static var rows: [[String: Any]] {
        [
            row("alpha.S-139", "S-139", title: "Review a single local start",
                paths: ["Sources/Board/DispatchReview.swift"]),
            row("alpha.S-12", "S-12", paths: ["Sources/Board/"]),
            row("alpha.B-26", "B-26"),
            row("beta.B-26", "B-26", repository: beta),
        ]
    }

    func writeQueue(_ rows: [[String: Any]] = ReviewBench.rows) throws {
        let queue: [String: Any] = ["format": 1, "currentVersion": "v1.4.0", "items": rows]
        try JSONSerialization.data(withJSONObject: queue, options: [.sortedKeys]).write(to: queueFile)
    }

    func releaseWorker() throws {
        try Data().write(to: repo.folder.appendingPathComponent("home/release-worker"))
    }

    /// Runs `body`, then releases the held workers and stops the service, whether `body` returned,
    /// threw or was cancelled, so an overrun time limit ends a clean stop waiting on a worker (B-31).
    func run(_ body: @MainActor () async throws -> Void) async throws {
        let release = repo.folder.appendingPathComponent("home/release-worker")
        let service = service
        try await FixtureWorker.run(release: { FixtureWorker.release(release) }, finally: { await service.stop() }, body)
    }

    static func make(hold: Bool = false) async throws -> ReviewBench {
        let repo = try await TempRepo.make()
        let home = repo.folder.appendingPathComponent("home")
        let bin = repo.folder.appendingPathComponent("bin")
        let folder = repo.folder.appendingPathComponent("store")
        let store = try Store(folder: folder)
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for provider in Provider.allCases {
            let executable = provider.executableName
            let fixture = provider == .codex ? "codex-landed" : "claude-landed"
            let stream = repo.folder.appendingPathComponent("\(executable).jsonl")
            let text = try String(contentsOf: Repository.fixture("streams/\(fixture).jsonl"), encoding: .utf8)
                .replacingOccurrences(of: "Outcome: landed", with: "Outcome: built")
            try Data(text.utf8).write(to: stream)
            let wait = hold ? FixtureWorker.hold(until: #""$HOME/release-worker""#) : ""
            let script = """
                #!/bin/sh
                if [ "${1:-}" != "--version" ]; then
                    :
                    \(wait)
                fi
                export CROISQUESSEIN_FIXTURE=\(quote(stream.path))
                exec \(quote(fixtureBin.appendingPathComponent(executable).path)) "$@"
                """
            let wrapper = bin.appendingPathComponent(executable)
            try Data(script.utf8).write(to: wrapper)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
            let value = CanaryValue("cq-fixture")
            try await store.recordCanaryRender(value, for: provider, at: clock.now - 600)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: clock.now - 300, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
        let queueFile = repo.folder.appendingPathComponent("queue.json")
        let service = RunService(folder: folder, clock: clock, home: home, checkoutGit: repo.git)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        let bench = ReviewBench(
            repo: repo, store: store, clock: clock, service: service, client: client, queueFile: queueFile)
        try bench.writeQueue()
        let command = quote(fixtureBin.appendingPathComponent("queue").path) + " " + quote(queueFile.path)
        _ = try await client.send(.setCLISearchPath(CLISearchPath(folders: [bin.path])))
        _ = try await client.send(.setWorktreeSettings(WorktreeSettings(root: repo.worktreeRoot.path)))
        _ = try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: command)))
        _ = try await client.send(.setCheckout(repository: alpha, folder: repo.clone.path))
        _ = try await client.send(.setCheckout(repository: beta, folder: repo.clone.path))
        _ = try await client.send(.setPromptSettings(PromptSettings(templates: [.slice: "Work on {id}: {title}."])))
        await service.start()
        await service.liveState().settled()
        return bench
    }

    func review(_ item: String, in repository: String = alpha, on account: Provider? = nil) async throws
        -> DispatchPreview
    {
        let answer = try await client.work(.review(item: item, repository: repository, account: account))
        guard case .reviewed(let preview) = answer else {
            Issue.record("Expected a review of \(item), got \(answer)")
            throw CancellationError()
        }
        return preview
    }

    func confirm(_ preview: DispatchPreview, requestID: UUID = UUID()) async throws -> WorkAnswer {
        try await client.work(.confirm(
            item: preview.target.item, repository: preview.target.repository, account: preview.choice.account,
            review: preview.review), requestID: requestID)
    }

    /// Nothing a start leaves behind: no lease, decision, worktree or run folder.
    func expectNothingClaimed(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        #expect(try await store.decisions().isEmpty, sourceLocation: sourceLocation)
        #expect(try await store.worktrees().isEmpty, sourceLocation: sourceLocation)
        #expect(try await store.liveLeases().isEmpty, sourceLocation: sourceLocation)
        #expect(!FileManager.default.fileExists(atPath: runs.path), sourceLocation: sourceLocation)
    }
}

/// The fixture Codex CLI under a version whose model and effort options are known, so routing
/// resolves a real choice. A review never launches it.
private struct VersionedAdapter: AgentAdapter {
    let base: any AgentAdapter
    var cliVersion: String? { "0.173.0" }
    var provider: Provider { base.provider }
    var limitPatterns: LimitPatterns { base.limitPatterns }
    func arguments(for request: SessionRequest) -> [String] { base.arguments(for: request) }
    func launch(_ request: SessionRequest) throws -> AgentSession { try base.launch(request) }
    func canaryArguments() -> [String] { base.canaryArguments() }
    func canary(in folder: URL) throws -> AgentSession { try base.canary(in: folder) }
    func classifyExit(_ events: [SessionEvent], stopRequested: Bool) -> ExitClass {
        base.classifyExit(events, stopRequested: stopRequested)
    }
    func stop(_ session: AgentSession) async -> StopReport { await base.stop(session) }
    func readUsage() async -> UsageSnapshot? { await base.readUsage() }
}

/// S-139: Work this item previews eligibility and the account before anything starts. One
/// side-effect-free review through the real dispatcher serves the item's action, its menu and a
/// drop on an account; confirming reads the row and its policy again and starts at most once.
@Suite(.serialized) @MainActor struct Workspace139Tests {
    // MARK: Done when

    @Test func automaticAndExplicitReviewsShowTargetReadinessAndExclusionsAndClaimNothing() async throws {
        let bench = try await ReviewBench.make()
        _ = try await bench.client.send(.setPaused(.claudeCode, paused: true))

        let automatic = try await bench.review("alpha.S-139")
        #expect(automatic.target.item == "alpha.S-139")
        #expect(automatic.target.number == "S-139")
        #expect(automatic.target.repository == ReviewBench.alpha)
        #expect(automatic.target.title == "Review a single local start")
        #expect(automatic.choice == .automatic)
        #expect(automatic.account == .codex)
        #expect(automatic.ready)
        #expect(automatic.refusals.isEmpty)
        #expect(automatic.accounts.map(\.provider) == Provider.allCases)
        let paused = try #require(automatic.accounts.first { $0.provider == .claudeCode })
        #expect(paused.excluded && !paused.chosen && paused.note == "paused")
        #expect(automatic.accounts.first { $0.provider == .codex }?.chosen == true)

        // A drop on the paused account reviews that account, and every reason it cannot start.
        let dropped = try await bench.review("alpha.S-139", on: .claudeCode)
        #expect(dropped.choice == .explicit(.claudeCode))
        #expect(dropped.account == .claudeCode)
        #expect(!dropped.ready)
        #expect(dropped.refusals == ["paused"])
        #expect(dropped.accounts.first { $0.provider == .claudeCode }.map { $0.chosen && $0.excluded } == true)

        let english = try localisation("en")
        let model = DispatchReviewModel(preview: dropped, projects: [ReviewBench.alpha], bundle: english)
        #expect(model.readiness == "Not ready to start")
        #expect(model.choice == "You chose Claude Code")
        #expect(!model.canStart)
        #expect(DispatchReviewModel(preview: automatic, bundle: english).readiness == "Ready to start on Codex")

        // No account free: Dispatch would wait, and the review says what for.
        _ = try await bench.client.send(.setPaused(.codex, paused: true))
        let waiting = try await bench.review("alpha.S-139")
        #expect(waiting.account == nil && !waiting.ready)
        #expect(waiting.wait == ItemWait.noKnownReset.description)
        #expect(DispatchReviewModel(preview: waiting, bundle: english).readiness
            == "No account can take it now: \(ItemWait.noKnownReset.description)")

        // Cancel is closing the review: three reviews left nothing behind.
        try await bench.expectNothingClaimed()
        #expect(try await bench.client.work(.review(item: "alpha.S-404", repository: ReviewBench.alpha, account: nil))
            == .refused(["alpha.S-404 is not in the queue"]))
        await bench.service.stop()
    }

    @Test func theReviewShowsCollisionWorkerLimitStopRuleAndFirstItem() async throws {
        let bench = try await ReviewBench.make(hold: true)
        try await bench.run { try await theReviewShowsTheRunningCollision(on: bench) }
    }

    private func theReviewShowsTheRunningCollision(on bench: ReviewBench) async throws {
        let started = try await bench.client.work(.dispatch(item: "alpha.S-12"))
        guard case .started = started else {
            Issue.record("Could not start the colliding fixture worker: \(started)")
            return
        }
        _ = try await bench.client.work(.setTier(item: "alpha.S-139", tier: 3))
        let preview = try await bench.review("alpha.S-139")
        #expect(preview.running == 1)
        #expect(preview.workerLimit == 2)
        #expect(preview.collisions.count == 1)
        // The run loop's own collision rule: two rows landing on one target never run together.
        #expect(preview.collisions == ["S-12: shared landing origin/master"])
        #expect(preview.firstItem == "S-139")
        #expect(DispatchPreview.itemLimit == 1)
        #expect(preview.tier == 3 && preview.tierOverride == 3)
        #expect(preview.worker?.cliDefault == true)

        let english = try localisation("en")
        let model = DispatchReviewModel(preview: preview, bundle: english)
        #expect(model.collisionCount == "Collides with 1 running item")
        #expect(model.running == "1 worker running")
        #expect(model.limit == "A run allows 2 workers at once")
        #expect(model.stopRule == "Stops after 1 item")
        #expect(model.firstItem == "First item: S-139")
        #expect(model.details.contains("The CLI's own default model and effort"))
        #expect(model.details.contains("Override: tier 3 set by hand"))
        #expect(model.details.contains("Fallback: none needed"))

        // Running S-12 still holds its lease, so its own review refuses a second start.
        let again = try await bench.review("alpha.S-12")
        #expect(again.refusals.contains { $0.hasPrefix("already dispatched to") })
        try bench.releaseWorker()
        await bench.service.stop()
    }

    @Test func theDisclosureShowsModelEffortCostFallbackAndAllowedOverrides() async throws {
        let repo = try await TempRepo.make()
        let clock = ManualClock()
        let store = try Store(folder: repo.folder.appendingPathComponent("store", isDirectory: true))
        let value = CanaryValue("cq-current")
        for provider in Provider.allCases {
            try await store.recordCanaryRender(value, for: provider, at: clock.now)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: clock.now, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
        try await store.setPromptSettings(PromptSettings(templates: [.slice: "Run /do-slice {id}."]))
        var settings = WorkerSettings()
        var policy = WorkerPolicy()
        policy.capable = "gpt-capable"
        policy.effort = "high"
        policy.prices = ["gpt-capable": WorkerPolicy.Price(currency: "USD", perToken: 0.5)]
        settings[.codex].policy = policy
        try await store.setWorkerSettings(settings)
        let codex = CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: SystemProcessRunner(), clock: clock,
            environment: ["PATH": "\(fixtureBin.path):/usr/bin:/bin"], policy: EnvironmentPolicy(provider: .codex))
        let clone = repo.clone
        let dispatcher = Dispatcher(
            store: store, ledger: try await Ledger(store: store, sources: [], probes: [], clock: clock),
            worktrees: WorktreeManager(git: repo.git, store: store, root: repo.worktreeRoot, clock: clock),
            adapters: [VersionedAdapter(base: codex)], checkout: { _ in clone },
            runFolder: RunFolder(root: repo.folder.appendingPathComponent("runs", isDirectory: true), startedAt: clock.now),
            clock: clock)
        let item = QueueItem(
            id: "S-139", title: "Review a single local start", repository: ReviewBench.alpha, itemClass: .slice,
            version: "v1.4.0", lane: "WORKSPACE", landing: "origin/master", skill: "do-slice")

        let preview = try await dispatcher.preview(item: Tiers.judged(item), account: .codex)
        let worker = try #require(preview.worker)
        #expect(!worker.cliDefault)
        #expect(worker.model == "gpt-capable")
        #expect(worker.effort == "high")
        #expect(worker.units == 1)
        #expect(worker.route == "capable")
        #expect(worker.price == WorkerPolicy.Price(currency: "USD", perToken: 0.5))
        #expect(!worker.effortFallback)
        #expect(preview.ready)
        let english = try localisation("en")
        let lines = DispatchReviewModel(preview: preview, bundle: english, locale: Locale(identifier: "en_US")).details
        #expect(lines.contains("Model: gpt-capable"))
        #expect(lines.contains("Effort: high"))
        #expect(lines.contains("Estimated cost in units: 1"))
        #expect(lines.contains("Price: 0.5 USD per token"))
        #expect(lines.contains("Route: capable"))
        #expect(lines.contains("Overrides: none"))

        // An unsupported effort falls back to the CLI's default, and the review says so.
        policy.effort = "ultra"
        settings[.codex].policy = policy
        try await store.setWorkerSettings(settings)
        let fallback = try #require(try await dispatcher.preview(item: Tiers.judged(item), account: .codex).worker)
        #expect(fallback.effortFallback && fallback.effort == nil)
        #expect(DispatchReviewModel(preview: try await dispatcher.preview(item: Tiers.judged(item), account: .codex),
                                    bundle: english).details.contains {
            $0.hasPrefix("Fallback: the effort is unsupported")
        })

        // A model the CLI cannot run refuses the start, in the launch's own words.
        policy.capable = "not a model"
        settings[.codex].policy = policy
        try await store.setWorkerSettings(settings)
        let refused = try await dispatcher.preview(item: Tiers.judged(item), account: .codex)
        #expect(refused.worker?.model == nil)
        #expect(refused.refusals.contains { $0.contains("refused (unavailable)") })
        #expect(!refused.ready)

        // A busy runner on a named account is an override the review offers, not a silent one.
        let busy = DispatchPreview(
            target: preview.target, choice: .explicit(.codex), account: .codex, accounts: preview.accounts,
            refusals: ["remote CI saturated"], remoteCIOverride: "remote CI saturated")
        let busyModel = DispatchReviewModel(preview: busy, bundle: english)
        #expect(busyModel.offersRemoteCIOverride && !busyModel.canStart)
        #expect(busyModel.details.contains("Allowed override: start despite a busy runner (remote CI saturated)"))
        #expect(try await store.decisions().isEmpty)
        #expect(try await store.liveLeases().isEmpty)
    }

    @Test func confirmingOneOfTwoSameNumberedRowsSendsOnlyThatRepositoryAndKey() async throws {
        let bench = try await ReviewBench.make()
        let actions = ServiceWorkActions(client: bench.client, refresh: {})
        guard case .reviewed(let preview) = await actions.review("beta.B-26", repository: ReviewBench.beta, account: nil)
        else {
            Issue.record("Expected a review of beta's B-26")
            return
        }
        #expect(preview.target.number == "B-26")
        #expect(preview.target.item == "beta.B-26" && preview.target.repository == ReviewBench.beta)
        let projects = [ReviewBench.alpha, ReviewBench.beta]
        let english = try localisation("en")
        let model = DispatchReviewModel(preview: preview, projects: projects, bundle: english)
        #expect(model.target == "B-26 in beta")
        #expect(model.key == "Sends beta.B-26 from example/beta")

        // A review naming the wrong project for the key is no review of it.
        #expect(await actions.review("beta.B-26", repository: ReviewBench.alpha, account: nil)
            == .refused(["beta.B-26 is not in the queue for example/alpha"]))

        let outcome = await actions.confirm(preview, overridingRemoteCI: false)
        guard case .started(let line) = outcome else {
            Issue.record("Expected beta's B-26 to start, got \(outcome)")
            return
        }
        #expect(line.hasPrefix("beta.B-26 → Codex"))
        await bench.service.stop()
        #expect(try await bench.store.leaseCount(item: "beta.B-26", repository: ReviewBench.beta) == 1)
        #expect(try await bench.store.leaseCount(item: "alpha.B-26", repository: ReviewBench.alpha) == 0)
        #expect(try await bench.store.leaseCount(item: "beta.B-26", repository: ReviewBench.alpha) == 0)
        let decisions = try await bench.store.decisions().filter { $0.kind == .dispatch }
        #expect(decisions.map(\.item) == ["beta.B-26"])
        #expect(decisions.map(\.repository) == [ReviewBench.beta])
        #expect(try await bench.store.worktrees().map(\.item) == ["beta.B-26"])
    }

    @Test func aChangedTargetOrPolicyRefusesAndRepeatedConfirmationStartsOneWorker() async throws {
        let bench = try await ReviewBench.make(hold: true)
        try await bench.run { try await aChangedTargetOrPolicyRefuses(on: bench) }
    }

    private func aChangedTargetOrPolicyRefuses(on bench: ReviewBench) async throws {
        let changed = StartRefusal.changedSinceReview.description

        // A new revision of the row: its title changed after the review.
        let first = try await bench.review("alpha.S-139")
        var rows = ReviewBench.rows
        rows[0]["title"] = "Review a single local start, revised"
        try bench.writeQueue(rows)
        #expect(try await bench.confirm(first) == .refused([changed]))
        try await bench.expectNothingClaimed()

        // The policy changed: the reviewed account was paused after the review.
        let second = try await bench.review("alpha.S-139")
        #expect(second.account == .codex)
        _ = try await bench.client.send(.setPaused(.codex, paused: true))
        #expect(try await bench.confirm(second) == .refused([changed]))
        _ = try await bench.client.send(.setPaused(.codex, paused: false))
        try await bench.expectNothingClaimed()

        // A row that has left the queue refuses too.
        try bench.writeQueue(Array(rows.dropFirst()))
        #expect(try await bench.confirm(second) == .refused(["alpha.S-139 is not in the queue"]))
        try bench.writeQueue(rows)
        try await bench.expectNothingClaimed()

        // The same confirmation twice, and a second one, start one fixture worker.
        let third = try await bench.review("alpha.S-139")
        let requestID = UUID()
        let started = try await bench.confirm(third, requestID: requestID)
        guard case .started(let decision) = started else {
            Issue.record("Expected the reviewed item to start, got \(started)")
            return
        }
        #expect(decision.item == "alpha.S-139")
        #expect(try await bench.confirm(third, requestID: requestID) == started)
        #expect(try await bench.confirm(third) == .refused([changed]))
        let late = try await bench.review("alpha.S-139")
        #expect(!late.ready && late.refusals.contains { $0.hasPrefix("already dispatched to Codex") })
        guard case .refused = try await bench.confirm(late) else {
            Issue.record("A confirmation of a running item must start nothing")
            return
        }
        #expect(try await bench.store.leaseCount(item: "alpha.S-139", repository: ReviewBench.alpha) == 1)
        #expect(try await bench.store.decisions(item: "alpha.S-139").filter { $0.kind == .dispatch }.count == 1)
        try bench.releaseWorker()
        await bench.service.stop()
    }

    // MARK: Strings

    @Test func everyReviewLineIsLocalizedWithZeroSingularAndPluralCounts() throws {
        let state = try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
        let item = try #require(state.queue.items.first { $0.id == "beta/B-26" })
        func preview(_ count: Int) -> DispatchPreview {
            DispatchPreview(
                target: DispatchPreview.Target(item), choice: .explicit(.codex), account: .codex,
                accounts: [DispatchPreview.Account(provider: .codex, chosen: true, excluded: false, note: nil)],
                collisions: Array(repeating: "S-12: shared landing origin/master", count: count), running: count,
                workerLimit: max(count, 1), worker: DispatchPreview.Worker(cliDefault: true))
        }
        let english = try localisation("en")
        let en = (0...2).map { DispatchReviewModel(preview: preview($0), bundle: english) }
        #expect(en.map(\.collisionCount) == [
            "No collisions with running work", "Collides with 1 running item", "Collides with 2 running items",
        ])
        #expect(en.map(\.running) == ["No workers running", "1 worker running", "2 workers running"])
        #expect(en.map(\.limit) == [
            "A run allows 1 worker at once", "A run allows 1 worker at once", "A run allows 2 workers at once",
        ])
        #expect(en[0].accessibilityLabel == "Review starting B-26")
        #expect(en[0].title == "Review start")
        for locale in ["es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            let models = (0...2).map {
                DispatchReviewModel(preview: preview($0), bundle: bundle, locale: Locale(identifier: locale))
            }
            for (index, model) in models.enumerated() {
                #expect(model.collisionCount != en[index].collisionCount, "\(locale) \(index)")
                #expect(model.running != en[index].running, "\(locale) \(index)")
                #expect(model.accessibilityLabel.contains("B-26"), "\(locale)")
                #expect(model.target.contains("B-26") && model.target.contains("beta"), "\(locale)")
                #expect(model.choice.contains("Codex"), "\(locale)")
                #expect(model.readiness.contains("Codex"), "\(locale)")
            }
            #expect(models[2].collisionCount.contains("2") && models[1].running.contains("1"), "\(locale)")
            #expect(models[0].collisionCount.allSatisfy { !$0.isNumber }, "\(locale): \(models[0].collisionCount)")
            // Plural keys read as their variation's format name; their counts are checked above.
            let plurals: Set = ["workspace.review.collisions", "workspace.review.running", "workspace.review.limit",
                                "workspace.review.stop"]
            #expect(models[1].limit != en[1].limit && models[1].stopRule != en[1].stopRule, "\(locale)")
            for key in WorkspaceStrings.reviewKeys where !plurals.contains(key) {
                let text = WorkspaceStrings.text(key, bundle: bundle)
                #expect(text != key && text != WorkspaceStrings.text(key, bundle: english), "\(locale) \(key)")
            }
        }
    }

    @Test func everyDesignedStateDrawsItsOwnFrameInBothAppearances() throws {
        let state = try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
        #expect(state.queue.items.filter { $0.shownID == "B-26" }.map(\.repository) == [ReviewBench.alpha, ReviewBench.beta])
        let views = ["workspace-139", "workspace-139-paused", "workspace-139-collision", "workspace-139-duplicate",
                     "workspace-139-waiting", "workspace-139-remote-ci", "workspace-139-started", "workspace-139-changed"]
        var frames: [CaptureBitmap] = []
        for view in views {
            #expect(ViewCatalog.entry(named: view) != nil, "\(view)")
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(
                    view: view, snapshot: state, appearance: appearance, size: CGSize(width: 1180, height: 760))))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
        let english = try localisation("en")
        let model = DispatchReviewModel(preview: DispatchPreview(
            target: DispatchPreview.Target(try #require(state.queue.items.first)), choice: .automatic, account: .codex,
            accounts: []), bundle: english)
        #expect(model.outcome(.started(decision: "S-139 → Codex")).headline == "Started")
        #expect(model.outcome(.refused(reasons: ["x"])).role == .failed)
        #expect(model.outcome(.waiting(decision: "w")).role == .attention)
        #expect(model.outcome(.failed("f")).lines == ["f"])
    }
}
