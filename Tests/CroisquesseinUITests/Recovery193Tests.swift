import AppKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI
/// S-193: a confirmed one-item bound runs only the named fixture work and stops at the limit.
/// recovery-193.json is workspace-140.json with polish-172.json's setup and best account, no past
/// run, the run control at one item, and alpha's WORKSPACE lane holding two eligible rows, S-140 and
/// S-141, and S-142, which waits on S-141.
private let alpha = "example/alpha"
private let beta = "example/beta"
private let fixtureBin = Repository.fixture("bin").standardizedFileURL
private let lane = RunScope(repository: alpha, lane: "WORKSPACE")
private func snapshot() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/recovery-193.json")))
}
private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}
private func boardLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}
/// alpha's queue filtered to WORKSPACE and searched to S-140, as the `recovery-193` captures show it.
private let filtered = ProjectPlace(filters: ["lane=WORKSPACE"], selection: "alpha/S-140", search: "S-140")
private func listed(_ state: CroisquesseinSnapshot, _ place: ProjectPlace = filtered) -> ProjectsListModel {
    ProjectsListModel(snapshot: state, project: alpha, query: WorkQuery(place: place))
}
private func quote(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}
/// The probed frames of `view` drawn at `size` in a borderless window.
@MainActor private func frames(_ view: some View, size: CGSize = CGSize(width: 1180, height: 760)) -> [String: CGRect] {
    let probe = LayoutProbe()
    let host = NSHostingView(rootView: view.environment(\.layoutProbe, probe).frame(width: size.width, height: size.height))
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.close() }
    for _ in 0..<6 {
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    return probe.frames
}
/// One queue row of the bench's file: a slice of the current version in `lane`.
private func row(_ id: String, lane: String, repository: String = alpha, landing: String) -> [String: Any] {
    let number = String(id.split(separator: ".").last ?? "")
    return [
        "id": id, "displayID": number, "title": "Row \(number)", "repository": repository, "class": 2,
        "version": "v1.4.0", "lane": lane, "tier": 2, "landing": landing, "brief": "docs/\(number).md",
        "skill": "do-slice", "ownedPaths": ["Sources/\(number)/"],
    ]
}

/// The service in process over a queue file and both fixture CLIs, with one checkout serving both
/// projects: the isolated harness of WORKSPACE.md. No real provider is ever called.
private struct Bench {
    let repo: TempRepo
    let store: Store
    let clock: ManualClock
    let service: RunService
    let client: ServiceClient

    var runs: URL { repo.folder.appendingPathComponent("store/Runs") }

    /// Runs `body`, then stops the service, whether `body` returned or threw (B-31).
    func run(_ body: @MainActor () async throws -> Void) async throws {
        let release = repo.folder.appendingPathComponent("home/release-worker")
        let service = service
        try await FixtureWorker.run(release: { FixtureWorker.release(release) }, finally: { await service.stop() }, body)
    }

    static func make(rows: [[String: Any]]) async throws -> Bench {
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
            let script = """
                #!/bin/sh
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
        let queue: [String: Any] = ["format": 1, "currentVersion": "v1.4.0", "items": rows]
        try JSONSerialization.data(withJSONObject: queue, options: [.sortedKeys]).write(to: queueFile)
        let service = RunService(folder: folder, clock: clock, home: home, checkoutGit: repo.git)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        let command = quote(fixtureBin.appendingPathComponent("queue").path) + " " + quote(queueFile.path)
        _ = try await client.send(.setCLISearchPath(CLISearchPath(folders: [bin.path])))
        _ = try await client.send(.setWorktreeSettings(WorktreeSettings(root: repo.worktreeRoot.path)))
        _ = try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: command)))
        _ = try await client.send(.setCheckout(repository: alpha, folder: repo.clone.path))
        _ = try await client.send(.setCheckout(repository: beta, folder: repo.clone.path))
        _ = try await client.send(.setPromptSettings(PromptSettings(templates: [.slice: "Work on {id}: {title}."])))
        await service.start()
        await service.liveState().settled()
        return Bench(repo: repo, store: store, clock: clock, service: service, client: client)
    }

    /// Every line the runs wrote to their ledgers, as JSON objects.
    func ledger() -> [[String: Any]] {
        guard let files = FileManager.default.enumerator(at: runs, includingPropertiesForKeys: nil) else { return [] }
        var lines: [[String: Any]] = []
        for case let file as URL in files where file.lastPathComponent == RunFolder.ledgerFile {
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            for line in text.split(separator: "\n") {
                if let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] { lines.append(entry) }
            }
        }
        return lines
    }

    /// Nothing has been sent anywhere: no run, ledger line, worktree, lease or outcome.
    func expectNothingSent(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        #expect(try await client.state().hostedRun?.run == nil, sourceLocation: sourceLocation)
        #expect(ledger().isEmpty, sourceLocation: sourceLocation)
        #expect(try await store.worktrees().isEmpty, sourceLocation: sourceLocation)
        #expect(try await store.liveLeases().isEmpty, sourceLocation: sourceLocation)
    }

    /// Nothing the run did to `item`: no worktree, outcome, lease or decision names it.
    func expectUntouched(_ item: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        #expect(try await store.worktrees().allSatisfy { $0.item != item }, "\(item)", sourceLocation: sourceLocation)
        #expect(try await store.outcomes(item: item).isEmpty, "\(item)", sourceLocation: sourceLocation)
        #expect(try await store.liveLeases().allSatisfy { $0.item != item }, "\(item)", sourceLocation: sourceLocation)
        #expect(try await store.decisions().allSatisfy { $0.item != item }, "\(item)", sourceLocation: sourceLocation)
    }

    /// The window's refresh: the queue's next timed read, then a snapshot of the service.
    func refresh() async throws -> CroisquesseinSnapshot {
        await clock.waitForSleepers(1)
        clock.advance(by: LiveState.queueInterval)
        await service.liveState().settled()
        return try await client.snapshot()
    }
}

@Suite(.serialized) @MainActor struct Recovery193Tests {
    // MARK: The fixture and captures

    @Test func theCapturesAreRegisteredOverTwoEligibleLaneRowsAndOneThatWaits() throws {
        for name in ["recovery-193-setup", "recovery-193", "recovery-193-moved"] {
            #expect(ViewCatalog.entry(named: name) != nil, "\(name)")
        }
        let state = try snapshot()
        let rows = listed(state, ProjectPlace(filters: ["lane=WORKSPACE"])).shown
        #expect(rows.map(\.id) == ["alpha/S-140", "alpha/S-141", "alpha/S-142"])
        #expect(rows.map(\.status) == [.eligible, .eligible, .waitingOnItem])
        #expect(state.hostedRun == nil)
        #expect(ProjectsView.bound(try #require(state.runControl)) == .items(1))
    }

    // MARK: Filtered to one match, the confirmation keeps the whole selection

    @Test func filteringToOneMatchKeepsTheWholeLaneItsWaitingCountAndTheLimitInTheConfirmation() async throws {
        let state = try snapshot()
        let english = try localisation("en")
        let model = listed(state)
        #expect(model.shown.map(\.id) == ["alpha/S-140"])
        // Search never narrows the run; the lane filter does, so the selection is the lane.
        let scope = try #require(ProjectsView.runScope(project: alpha, filters: model.query.filters))
        #expect(scope == lane)
        #expect(ProjectsView.listScopeWarning(model, scope: scope, queue: state.queue, bundle: english,
                                              locale: Locale(identifier: "en"))?.text
            == "Work lane takes from all 3 items, not only those listed")

        let control = RunControlModel(capture: try #require(state.runControl), now: state.now)
        await control.review(scope, in: state.queue, unavailable: ProjectsView.unavailable(in: state))
        let review = try #require(control.review)
        #expect(review.candidates.map(\.id) == ["alpha/S-140", "alpha/S-141"])
        #expect(review.held.map(\.id) == ["alpha/S-142"])
        let confirmation = RunScopeReviewModel(
            review: review, mode: control.reviewMode, bound: control.bound, projects: model.projects,
            check: RunScopeCheck.check(review, in: state, within: scope), bundle: english,
            locale: Locale(identifier: "en"))
        #expect(confirmation.summary == ["Lane: WORKSPACE", "2 can start", "1 waiting", "At most 1 item"])
        #expect(confirmation.promisesStart && !confirmation.isStale)
        #expect(confirmation.startableCandidates.map(\.number) == ["S-140", "S-141"])
        #expect(confirmation.waiting.map(\.number) == ["S-142"])
        #expect(confirmation.stopRule == "Stops after 1 item, or when this selection has nothing left")

        // The actual confirmation is drawn with that summary and an enabled Start.
        let drawn = frames(try #require(ViewCatalog.entry(named: "recovery-193")).makeView(state))
        #expect(drawn["runReview.summary"] != nil && drawn["runReview.start"] != nil)
        #expect(drawn["runReview.again"] == nil)
    }

    // MARK: Item, lane and project before setup opens

    @Test func beforeSetupOpensEachActionSaysHowFarItReaches() throws {
        let state = try snapshot()
        let english = try localisation("en")
        let en = Locale(identifier: "en")
        let model = listed(state)
        #expect(ProjectsView.workReach(model, scope: lane, queue: state.queue, bound: .items(1), selected: "alpha/S-140",
                                       bundle: english, locale: en)
            == ["Work lane reviews all 3 items in Lane: WORKSPACE · At most 1 item",
                "Work this item starts only S-140, then stops"])
        // The whole project, with nothing selected, says only how far Work project goes.
        let whole = listed(state, ProjectPlace())
        #expect(ProjectsView.workReach(whole, scope: RunScope(repository: alpha), queue: state.queue, bound: .items(3),
                                       selected: nil, bundle: english, locale: en)
            == ["Work project reviews all 6 items in Project: alpha · At most 3 items"])
        // A selected row that cannot start is never offered as a one-item start.
        let waiting = listed(state, ProjectPlace(filters: ["lane=WORKSPACE"]))
        #expect(ProjectsView.workReach(waiting, scope: lane, queue: state.queue, bound: .items(1),
                                       selected: "alpha/S-142", bundle: english, locale: en).count == 1)
        // A lane with nothing in it, and all projects, which select nothing.
        let empty = RunScope(repository: alpha, lane: "NONE")
        #expect(ProjectsView.workReach(model, scope: empty, queue: state.queue, bound: .items(1), selected: nil,
                                       bundle: english, locale: en)
            == ["Work lane has nothing to take in Lane: NONE · At most 1 item"])
        #expect(ProjectsView.workReach(model, scope: nil, queue: state.queue, bound: .items(1), selected: "alpha/S-140",
                                       bundle: english).isEmpty)

        let drawn = frames(try #require(ViewCatalog.entry(named: "recovery-193-setup")).makeView(state))
        #expect(drawn["runSetup.reach"] != nil)
        #expect(drawn["runReview.summary"] == nil)
    }

    // MARK: Changing scope invalidates the confirmation, not the selection

    @Test func changingTheOpenSelectionInvalidatesTheConfirmationAndKeepsTheSelectedRow() async throws {
        let state = try snapshot()
        let english = try localisation("en")
        let navigation = Navigation(item: "alpha/S-140", memory: .capture132(filtered, project: alpha))
        let reviewed = try #require(ProjectsView.runScope(project: alpha, filters: WorkFilters(names: navigation.place.filters)))
        #expect(reviewed == lane)
        let review = RunReview(queue: state.queue, scope: reviewed, poolLimit: 2,
                               unavailable: ProjectsView.unavailable(in: state))

        navigation.filter(.lane, nil)
        #expect(navigation.item == "alpha/S-140")
        let current = ProjectsView.runScope(project: alpha, filters: WorkFilters(names: navigation.place.filters))
        #expect(current == RunScope(repository: alpha))
        let check = RunScopeCheck.check(review, in: state, within: current)
        #expect(check.verdict == .moved(RunScope(repository: alpha)))
        let moved = RunScopeReviewModel(review: review, mode: .unattended, bound: .items(1), projects: [alpha, beta],
                                        check: check, bundle: english, locale: Locale(identifier: "en"))
        #expect(moved.isStale && !moved.promisesStart)
        #expect(moved.verdict?.text == "The open selection is now Project: alpha, not the one reviewed. Nothing was sent")
        // The review itself is unchanged: the same lane, counts and limit.
        #expect(moved.summary == ["Lane: WORKSPACE", "2 can start", "1 waiting", "At most 1 item"])
        let closed = RunScopeReviewModel(review: review, mode: .unattended, bound: .items(1),
                                         check: RunScopeCheck.check(review, in: state, within: nil), bundle: english)
        #expect(closed.verdict?.text == "No project is open now, so the reviewed run cannot start. Nothing was sent")
        // The same selection still checks as before.
        #expect(RunScopeCheck.check(review, in: state, within: lane) == RunScopeCheck.check(review, in: state))

        let drawn = frames(try #require(ViewCatalog.entry(named: "recovery-193-moved")).makeView(state))
        #expect(drawn["runReview.again"] != nil && drawn["runReview.verdict"] != nil)
    }

    // MARK: Cancel sends nothing; one confirmed item runs and the run stops

    @Test func cancelSendsNothingAndAConfirmedOneItemBoundRunsOnlyTheFirstRowThenStops() async throws {
        // X-1, in another lane, ranks first: a run that widened would take it.
        let bench = try await Bench.make(rows: [
            row("alpha.X-1", lane: "OTHER", landing: "origin/x1"),
            row("alpha.S-1", lane: "WORKSPACE", landing: "origin/s1"),
            row("alpha.S-2", lane: "WORKSPACE", landing: "origin/s2"),
        ])
        try await bench.run { try await oneItemRun(on: bench) }
    }

    private func oneItemRun(on bench: Bench) async throws {
        let before = try await bench.client.snapshot()
        let control = RunControlModel(client: bench.client, clock: bench.clock)
        control.observe(try await bench.client.state().hostedRun)
        control.mode = .unattended
        control.itemCount = 1
        #expect(control.bound == .items(1))

        // Escape and Cancel close the review; nothing is claimed or sent.
        await control.review(lane, in: before.queue, unavailable: ProjectsView.unavailable(in: before))
        #expect(try #require(control.review).candidates.map(\.id) == ["alpha.S-1", "alpha.S-2"])
        control.dismissReview()
        #expect(control.review == nil)
        try await bench.expectNothingSent()

        // Reviewed again, then the open selection changes: Start sends nothing and the review stays.
        await control.review(lane, in: before.queue, unavailable: ProjectsView.unavailable(in: before))
        await control.startReviewed(within: RunScope(repository: alpha))
        await control.startReviewed(within: nil)
        #expect(control.review?.scope == lane)
        try await bench.expectNothingSent()

        // Confirmed for the reviewed lane: one fixture execution, then the bound stops the run.
        await control.startReviewed(within: lane)
        #expect(control.problem == nil && control.review == nil)
        await bench.service.waitForRun()
        let finished = try #require(try await bench.client.state().hostedRun)
        let run = try #require(finished.run)
        #expect(finished.request == RunRequest(mode: .unattended, bound: .items(1), scope: lane))
        #expect(finished.items.map(\.item) == ["alpha.S-1"])
        let stop = try #require(finished.stop)
        #expect(stop.kind == .bound && stop.taken == 1)
        #expect(stop.reason == "the bound is reached: 1 of 1 item taken")
        #expect(bench.ledger().filter { $0["step"] as? String == "claimed" }.compactMap { $0["item"] as? String }
            .allSatisfy { $0 == "alpha.S-1" })

        // Two refreshes later the same run has stopped, with the same reason, and nothing else started.
        for _ in 0..<2 {
            let after = try await bench.refresh()
            let hosted = try #require(after.hostedRun)
            #expect(hosted.run == run && !hosted.running)
            #expect(hosted.items.map(\.item) == ["alpha.S-1"])
            #expect(hosted.stop == stop)
            #expect(try await bench.store.liveLeases().isEmpty)
            control.observe(hosted)
            #expect(control.active?.stop?.reason == stop.reason)
        }
        #expect(try await bench.store.worktrees().map(\.item) == ["alpha.S-1"])
        try await bench.expectUntouched("alpha.S-2")
        try await bench.expectUntouched("alpha.X-1")
    }

    // MARK: Every locale

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func theReachAndMovedLinesSayZeroOneAndManyInEveryLocale(locale: String) throws {
        let bundle = try localisation(locale)
        let language = Locale(identifier: locale)
        let work = WorkspaceStrings.text("workspace.workLane", bundle: bundle)
        let counts = [0, 1, 3].map { RecoveryStrings.reachScope(work, count: $0, in: "WORKSPACE", bundle: bundle, locale: language) }
        #expect(Set(counts).count == 3, "\(locale): \(counts)")
        #expect(counts.allSatisfy { $0.contains(work) && $0.contains("WORKSPACE") }, "\(locale): \(counts)")
        #expect(!counts[0].contains("0") && counts[1].contains("1") && counts[2].contains("3"), "\(locale): \(counts)")
        let item = RecoveryStrings.reachItem("S-140", bundle: bundle)
        #expect(item.contains("S-140") && item.contains(WorkspaceStrings.text("workspace.inspector.work", bundle: bundle)),
                "\(locale): \(item)")
        let moved = RecoveryStrings.moved(lane, projects: [alpha, beta], bundle: bundle, boardBundle: try boardLocalisation(locale))
        #expect(moved.contains("alpha") && moved.contains("WORKSPACE"), "\(locale): \(moved)")
        let closed = RecoveryStrings.moved(nil, bundle: bundle)
        #expect(closed != moved && closed != "recovery.scope.closed", "\(locale)")
        let english = try localisation("en")
        // A plural key reads as its variation's format name; its counts are checked above.
        for key in RecoveryStrings.reachKeys where key != "recovery.reach.scope" {
            let text = RecoveryStrings.text(key, bundle: bundle)
            #expect(text != key, "\(locale): \(key)")
            if locale != "en" { #expect(text != RecoveryStrings.text(key, bundle: english), "\(locale): \(key)") }
        }
        let englishCounts = [0, 1, 3].map {
            RecoveryStrings.reachScope(WorkspaceStrings.text("workspace.workLane", bundle: english), count: $0,
                                       in: "WORKSPACE", bundle: english, locale: Locale(identifier: "en"))
        }
        if locale != "en" { #expect(counts != englishCounts, "\(locale)") }
        // The spoken hint is the visible lines joined, so VoiceOver hears the same words.
        let state = try snapshot()
        let lines = ProjectsView.workReach(listed(state), scope: lane, queue: state.queue, bound: .items(1),
                                           selected: "alpha/S-140", bundle: bundle, locale: language)
        #expect(lines.count == 2 && lines[0].contains("3") && lines[1].contains("S-140"), "\(locale): \(lines)")
    }

    @Test func theCatalogHasEveryLocaleAndCountForm() throws {
        let catalog = Repository.url("Sources/CroisquesseinUI/Resources/Recovery.xcstrings")
        #expect(try missingValues(in: catalog).isEmpty)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        for key in RecoveryStrings.reachKeys { #expect(strings[key] != nil, "\(key)") }
    }
}
