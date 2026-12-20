import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-140.json")
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func quote(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

private let alpha = "example/alpha"
private let beta = "example/beta"

/// One queue row of the bench's file: a slice of the current version unless told otherwise.
private func row(
    _ id: String, lane: String, repository: String = alpha, itemClass: Int = 2, version: String = "v1.4.0",
    landing: String = "origin/master", paths: [String] = []
) -> [String: Any] {
    let number = String(id.split(separator: ".").last ?? "")
    var row: [String: Any] = [
        "id": id, "displayID": number, "title": "Row \(number)", "repository": repository, "class": itemClass,
        "version": version, "lane": lane, "tier": 2, "landing": landing, "brief": "docs/\(number).md",
        "skill": "do-slice",
    ]
    if !paths.isEmpty { row["ownedPaths"] = paths }
    return row
}

/// A queue row for the pure checks.
private func item(
    _ id: String, repository: String = alpha, itemClass: QueueItem.ItemClass = .slice, version: String = "v1.4.0",
    lane: String = "WORKSPACE", waitsOn: [String] = []
) -> QueueItem {
    QueueItem(id: id, title: "Row \(id)", repository: repository, itemClass: itemClass, version: version, lane: lane,
              waitsOnItems: waitsOn, landing: "origin/master", displayID: id)
}

/// Waits, in real time, until `done` holds: `what` names it for a reader. The test's time limit,
/// not a count of polls, ends a wait that never comes (B-35).
@MainActor private func eventually(_ what: String, _ done: () async throws -> Bool) async throws {
    try await pollUntil(every: .milliseconds(25), done)
}

/// The service in process over a queue file, both fake CLIs (optionally held until released) and
/// one checkout serving both projects: the isolated harness of WORKSPACE.md, running whole runs.
private struct RunBench {
    let repo: TempRepo
    let store: Store
    let clock: ManualClock
    let service: RunService
    let client: ServiceClient

    var runs: URL { repo.folder.appendingPathComponent("store/Runs") }

    func releaseWorkers() throws {
        try Data().write(to: repo.folder.appendingPathComponent("home/release-worker"))
    }

    /// Runs `body`, then releases the held workers and stops the service, whether `body` returned,
    /// threw or was cancelled, so an overrun time limit ends a clean stop waiting on a worker (B-31).
    func run(_ body: @MainActor () async throws -> Void) async throws {
        let release = repo.folder.appendingPathComponent("home/release-worker")
        let service = service
        try await FixtureWorker.run(release: { FixtureWorker.release(release) }, finally: { await service.stop() }, body)
    }

    static func make(rows: [[String: Any]], hold: Bool = false) async throws -> RunBench {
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
        return RunBench(repo: repo, store: store, clock: clock, service: service, client: client)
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

    /// Nothing the run did to `item`: no worktree, outcome, lease or decision names it.
    func expectUntouched(_ item: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        #expect(try await store.worktrees().allSatisfy { $0.item != item }, "\(item)", sourceLocation: sourceLocation)
        #expect(try await store.outcomes(item: item).isEmpty, "\(item)", sourceLocation: sourceLocation)
        #expect(try await store.liveLeases().allSatisfy { $0.item != item }, "\(item)", sourceLocation: sourceLocation)
        #expect(try await store.decisions().allSatisfy { $0.item != item }, "\(item)", sourceLocation: sourceLocation)
    }
}

/// S-140: a run started from a project, version, lane or work type takes only that selection. The
/// review and every claim the run makes use the one predicate, and an empty, collided or
/// unavailable selection stops or waits rather than spill over to other ready work.
// Its waits poll until the condition holds, bounded by this limit rather than a count of polls
// that a loaded machine spends first (B-35). The limit only stops a condition that never comes.
@Suite(.serialized, .timeLimit(.minutes(5))) @MainActor struct Workspace140Tests {
    // MARK: Done when

    @Test func aLaneRunStopsWhenTheLaneEmptiesEvenThoughOtherWorkIsReady() async throws {
        // The other lane's row ranks first, so a run that widened would take it before the lane's.
        let bench = try await RunBench.make(rows: [
            row("alpha.S-12", lane: "BOARD"), row("alpha.S-140", lane: "WORKSPACE"), row("beta.B-26", lane: "CHART", repository: beta),
        ])
        let scope = RunScope(repository: alpha, lane: "WORKSPACE")
        let before = try await bench.client.snapshot()
        let control = RunControlModel(client: bench.client, clock: bench.clock)
        control.observe(try await bench.client.state().hostedRun)
        control.mode = .unattended
        control.itemCount = 5
        await control.review(scope, in: before.queue, unavailable: ProjectsView.unavailable(in: before))
        let review = try #require(control.review)
        #expect(review.candidates.map(\.id) == ["alpha.S-140"])
        #expect(review.excluded.map(\.exclusion) == [.lane("BOARD"), .project(beta)])
        #expect(review.readyOutside == 2 && review.workerLimit == 2)
        #expect(try await bench.store.liveLeases().isEmpty)
        #expect(try await bench.store.worktrees().isEmpty)

        await control.startReviewed()
        #expect(control.problem == nil)
        #expect(control.review == nil)
        await bench.service.waitForRun()
        let finished = try #require(try await bench.client.state().hostedRun)
        #expect(finished.request?.scope == scope)
        #expect(finished.items.map(\.item) == ["alpha.S-140"])
        let stop = try #require(finished.stop)
        #expect(stop.kind == .nothingEligible && stop.taken == 1)
        #expect(stop.reason == "nothing eligible in the selected work (example/alpha, lane WORKSPACE): "
            + "no row of it is left to take; 2 ready rows outside it left alone")
        try await bench.expectUntouched("alpha.S-12")
        try await bench.expectUntouched("beta.B-26")
        #expect(bench.ledger().contains {
            $0["step"] as? String == "selected" && $0["reason"] as? String == "example/alpha, lane WORKSPACE"
        })

        // Reviewed again, the lane has nothing to take: its row has an outcome the run keeps.
        let after = try await bench.client.snapshot()
        let again = RunReview(queue: after.queue, scope: scope, poolLimit: 2, unavailable: ProjectsView.unavailable(in: after))
        #expect(again.candidates.isEmpty)
        #expect(again.held.map(\.id) == ["alpha.S-140"] && again.held.first?.unavailable == .settled)
        #expect(again.readyOutside == 2)
        let english = try localisation("en")
        #expect(RunScopeReviewModel(review: again, mode: .unattended, bound: .items(5), bundle: english).nothingToTake
            == "Nothing here can start now: the run would stop at once and take nothing else")
        await bench.service.stop()
    }

    // MARK: The one predicate

    @Test func eachSelectionIncludesItsMatchingRowAndLeavesOutTheOtherWithItsReason() throws {
        let cases: [(RunScope, QueueItem, QueueItem, RunScope.Exclusion)] = [
            (RunScope(repository: alpha), item("a"), item("b", repository: beta), .project(beta)),
            (RunScope(repository: alpha, version: "v1.4.0"), item("a"), item("b", itemClass: .chore, version: "v1.3.0"),
             .version("v1.3.0")),
            (RunScope(repository: alpha, version: ""), item("a", itemClass: .chore, version: "-"), item("b"), .version("v1.4.0")),
            (RunScope(repository: alpha, lane: "WORKSPACE"), item("a"), item("b", lane: "BOARD"), .lane("BOARD")),
            (RunScope(repository: alpha, lane: "-"), item("a", lane: " "), item("b"), .lane("WORKSPACE")),
            (RunScope(repository: alpha, workType: .urgentDefect), item("a", itemClass: .urgentDefect), item("b"),
             .workType(.slice)),
        ]
        for (scope, matching, excluded, reason) in cases {
            #expect(scope.contains(matching), "\(scope)")
            #expect(scope.exclusion(excluded) == reason, "\(scope)")
            let review = RunReview(queue: QueueState(items: [excluded, matching], currentVersion: "v1.4.0"),
                                   scope: scope, poolLimit: 2)
            #expect(review.candidates.map(\.id) == ["a"], "\(scope)")
            #expect(review.excluded.map(\.id) == ["b"] && review.excluded.first?.exclusion == reason, "\(scope)")
            #expect(review.included == 1 && review.readyOutside == 1, "\(scope)")
        }
        #expect(RunScope(repository: alpha, version: " - ", lane: "-").version == "")
        #expect(RunScope(repository: alpha, version: "", lane: "", workType: .chore, workerLimit: 1).description
            == "example/alpha, no version, no lane, class 5, at most 1 worker")

        // The order narrowed: candidates keep dispatch order, held rows keep their reasons, and the
        // next row is the selection's own.
        let rows = [item("x", lane: "BOARD"), item("a"), item("w", waitsOn: ["a"]), item("b")]
        let queue = QueueState(items: rows, currentVersion: "v1.4.0")
        let scope = RunScope(repository: alpha, lane: "WORKSPACE")
        let order = Order.decide(rows, currentVersion: "v1.4.0").within(scope, items: rows)
        #expect(order.next == NextItem(id: "a") && order.eligible == ["a", "b"] && order.skipped.map(\.id) == ["w"])
        #expect(Order.decide(rows, currentVersion: "v1.4.0").within(nil, items: rows).next?.id == "x")
        let review = RunReview(queue: queue, scope: scope, poolLimit: 3, unavailable: ["b": .running])
        #expect(review.candidates.map(\.id) == ["a"])
        #expect(review.held.map(\.id) == ["w", "b"])
        #expect(review.held[0].skipped == [SkipReason(.waitsOnItems, ["a"])] && review.held[1].unavailable == .running)
        #expect(review.first?.id == "a" && review.workerLimit == 3 && review.readyOutside == 1)

        // A request carries its selection; one from an older client or schedule has none.
        let old = try JSONDecoder().decode(RunRequest.self, from: Data(#"{"mode":"unattended","bound":{"items":2}}"#.utf8))
        #expect(old.scope == nil && old.bound == .items(2))
        let request = RunRequest(mode: .attended, bound: .items(1), scope: scope)
        #expect(try JSONDecoder().decode(RunRequest.self, from: JSONEncoder().encode(request)) == request)
        #expect(RunScope(repository: " ").problem == "a selected run names its project")
        #expect(RunScope(repository: alpha, workerLimit: 0).problem == "a selected run allows at least 1 worker")
        #expect(scope.problem == nil)
    }

    @Test func searchStateFilterAndSortNeverNarrowOrWidenTheSelection() {
        let filters = WorkFilters(lane: "WORKSPACE", version: nil, state: .eligible, kind: .slice)
        let searched = WorkQuery(search: "zzz", filters: filters, sort: WorkSort(name: "title"))
        let scope = ProjectsView.runScope(project: alpha, filters: searched.filters)
        #expect(scope == RunScope(repository: alpha, lane: "WORKSPACE", workType: .slice))
        #expect(scope == ProjectsView.runScope(project: alpha, filters: WorkQuery(filters: filters).filters))
        #expect(ProjectsView.runScope(project: nil, filters: filters) == nil)
        // An opened lane or release wins over the filter; another project's is ignored.
        #expect(ProjectsView.runScope(project: alpha, filters: WorkFilters(lane: "BOARD"),
                                      lane: LaneKey(repository: alpha, lane: "WORKSPACE"))?.lane == "WORKSPACE")
        #expect(ProjectsView.runScope(project: alpha, filters: WorkFilters(),
                                      lane: LaneKey(repository: beta, lane: "CHART"))?.lane == nil)
        #expect(ProjectsView.runScope(project: alpha, filters: WorkFilters(),
                                      release: ReleaseKey(repository: alpha, version: ""))?.version == "")
        #expect(ProjectsView.workLabel(nil) == "workspace.workProject")
        #expect(ProjectsView.workLabel(RunScope(repository: alpha)) == "workspace.workProject")
        #expect(ProjectsView.workLabel(RunScope(repository: alpha, lane: "WORKSPACE")) == "workspace.workLane")
        #expect(ProjectsView.workLabel(RunScope(repository: alpha, version: "v1.4.0")) == "workspace.workRelease")
        #expect(ProjectsView.workLabel(RunScope(repository: alpha, workType: .slice)) == "workspace.workSelection")

        // The candidates are in dispatch order whatever the list's sort.
        let rows = [item("z"), item("a")]
        let review = RunReview(queue: QueueState(items: rows, currentVersion: "v1.4.0"),
                               scope: scope ?? RunScope(repository: alpha), poolLimit: 2)
        #expect(review.candidates.map(\.id) == ["z", "a"])
    }

    // MARK: No spill

    @Test func collidedAndUnavailableWorkInTheSelectionNeverSpillsOver() async throws {
        // A-2 shares A-1's landing; A-3 is a chore no prompt template covers, so Dispatch refuses it.
        // B-1, in another lane, could run beside A-1 at once.
        let bench = try await RunBench.make(rows: [
            row("alpha.A-1", lane: "L", landing: "origin/a", paths: ["Sources/A/"]),
            row("alpha.A-2", lane: "L", landing: "origin/a", paths: ["Sources/B/"]),
            row("alpha.B-1", lane: "M", landing: "origin/b", paths: ["Sources/C/"]),
            row("alpha.A-3", lane: "L", itemClass: 5, version: "", landing: "origin/c", paths: ["Sources/D/"]),
        ], hold: true)
        try await bench.run { try await collidedAndUnavailableWorkStaysInTheSelection(on: bench) }
    }

    private func collidedAndUnavailableWorkStaysInTheSelection(on bench: RunBench) async throws {
        let scope = RunScope(repository: alpha, lane: "L")
        let request = RunRequest(mode: .unattended, bound: .items(5), scope: scope)
        _ = try await bench.client.send(.runControl(.start(request), requestID: UUID()))
        try await eventually("A-2 to wait on A-1 and A-3 to be refused") {
            let ledger = bench.ledger()
            return ledger.contains { $0["item"] as? String == "alpha.A-2" && $0["step"] as? String == "worker waiting" }
                && ledger.contains { $0["item"] as? String == "alpha.A-3" && $0["step"] as? String == "refused" }
        }
        let waiting = bench.ledger().first { $0["item"] as? String == "alpha.A-2" && $0["step"] as? String == "worker waiting" }
        #expect(waiting?["reason"] as? String == "waiting on alpha.A-1: shared landing origin/a")
        #expect(try await bench.store.liveLeases().map(\.item) == ["alpha.A-1"])
        try bench.releaseWorkers()
        await bench.service.waitForRun()
        let finished = try #require(try await bench.client.state().hostedRun)
        #expect(finished.items.map(\.item) == ["alpha.A-1", "alpha.A-2"])
        #expect(finished.stop?.kind == .nothingEligible)
        #expect(finished.stop?.reason.hasPrefix("nothing eligible in the selected work (example/alpha, lane L)") == true)
        try await bench.expectUntouched("alpha.B-1")
        await bench.service.stop()
    }

    @Test func theStricterWorkerAndCountLimitsHold() async throws {
        // D-1, in another lane, ranks first: a run that widened would start it beside C-1.
        let bench = try await RunBench.make(rows: [
            row("alpha.D-1", lane: "O", landing: "origin/d1", paths: ["Sources/D1/"]),
            row("alpha.C-1", lane: "N", landing: "origin/c1", paths: ["Sources/C1/"]),
            row("alpha.C-2", lane: "N", landing: "origin/c2", paths: ["Sources/C2/"]),
            row("alpha.C-3", lane: "N", landing: "origin/c3", paths: ["Sources/C3/"]),
        ], hold: true)
        try await bench.run { try await theStricterLimitsHold(on: bench) }
    }

    private func theStricterLimitsHold(on bench: RunBench) async throws {
        let refused = RunRequest(mode: .unattended, bound: .items(2), scope: RunScope(repository: alpha, workerLimit: 0))
        await #expect(throws: ServiceConnectionError.refused("a selected run allows at least 1 worker")) {
            try await bench.client.send(.runControl(.start(refused), requestID: UUID()))
        }
        let scope = RunScope(repository: alpha, lane: "N", workerLimit: 1)
        let snapshot = try await bench.client.snapshot()
        let review = RunReview(queue: snapshot.queue, scope: scope, poolLimit: 2)
        #expect(review.workerLimit == 1 && review.candidates.map(\.id) == ["alpha.C-1", "alpha.C-2", "alpha.C-3"])
        _ = try await bench.client.send(.runControl(.start(RunRequest(mode: .unattended, bound: .items(2), scope: scope)),
                                                    requestID: UUID()))
        try await eventually("C-2 to wait for the selection's one worker") {
            bench.ledger().contains { $0["item"] as? String == "alpha.C-2" && $0["step"] as? String == "worker waiting" }
        }
        let waiting = bench.ledger().first { $0["item"] as? String == "alpha.C-2" && $0["step"] as? String == "worker waiting" }
        #expect(waiting?["reason"] as? String == "waiting on alpha.C-1: the selection's 1-worker limit is full")
        #expect(try await bench.store.liveLeases().map(\.item) == ["alpha.C-1"])
        try bench.releaseWorkers()
        await bench.service.waitForRun()
        let finished = try #require(try await bench.client.state().hostedRun)
        #expect(finished.items.map(\.item) == ["alpha.C-1", "alpha.C-2"])
        #expect(finished.stop?.kind == .bound && finished.stop?.taken == 2)
        try await bench.expectUntouched("alpha.C-3")
        try await bench.expectUntouched("alpha.D-1")
        await bench.service.stop()
    }

    // MARK: Labels

    @Test func theReviewSaysTargetCountsOrderReasonsAndLimitsInEveryLanguage() throws {
        let rows = [
            item("alpha.S-140", lane: "WORKSPACE"), item("alpha.S-141", lane: "WORKSPACE", waitsOn: ["alpha.S-140"]),
            item("alpha.S-12", lane: "BOARD"), item("alpha.B-31", itemClass: .urgentDefect, version: "", lane: ""),
            item("beta.B-26", repository: beta, lane: "CHART"),
        ]
        let queue = QueueState(items: rows, currentVersion: "v1.4.0")
        func review(_ count: Int) -> RunReview {
            switch count {
            case 0: RunReview(queue: QueueState(items: [], currentVersion: "v1.4.0"),
                              scope: RunScope(repository: alpha, lane: "WORKSPACE", workerLimit: 1), poolLimit: 2)
            case 1: RunReview(queue: QueueState(items: Array(rows[0...1]), currentVersion: "v1.4.0"),
                              scope: RunScope(repository: alpha, lane: "WORKSPACE", workType: .slice, workerLimit: 1),
                              poolLimit: 2, unavailable: ["alpha.S-140": .parked])
            default: RunReview(queue: queue, scope: RunScope(repository: alpha, version: "v1.4.0"), poolLimit: 2)
            }
        }
        let projects = [alpha, beta]
        let english = try localisation("en")
        let en = (0...2).map {
            RunScopeReviewModel(review: review($0), mode: .unattended, bound: .items(3), projects: projects, bundle: english,
                                locale: Locale(identifier: "en"))
        }
        #expect(en[0].title == "Review run")
        #expect(en[0].target == ["Project: alpha", "Lane: WORKSPACE"])
        #expect(en[1].target == ["Project: alpha", "Lane: WORKSPACE", "Kind: Slice"])
        #expect(en[2].target == ["Project: alpha", "Version: v1.4.0"])
        #expect(en.map(\.included) == ["Nothing in this selection", "2 items included", "3 items included"])
        #expect(en.map(\.excludedCount) == ["Nothing left out", "Nothing left out", "2 items left out"])
        #expect(en.map(\.outside) == ["No ready work outside it", "No ready work outside it", "2 ready items outside stay untouched"])
        #expect(en.map(\.workers) == ["Up to 1 worker at once", "Up to 1 worker at once", "Up to 2 workers at once"])
        #expect(en[0].nothingToTake != nil && en[2].nothingToTake == nil)
        #expect(en[2].candidates.map(\.text) == ["1. alpha.S-140 Row alpha.S-140", "2. alpha.S-12 Row alpha.S-12"])
        #expect(en[2].held.map(\.text) == ["alpha.S-141: waits on alpha.S-140"])
        #expect(en[1].held.map(\.text) == ["alpha.S-140: parked", "alpha.S-141: waits on alpha.S-140"])
        #expect(en[2].excluded.map(\.text) == ["alpha.B-31: No version", "beta.B-26: in beta"])
        #expect(en[2].stopRule == "Stops after 3 items, or when this selection has nothing left")
        #expect(en[2].modeLine == "Mode: Unattended")
        #expect(en[2].note == "Search, the state filter and sort change only the list, never what the run takes")
        #expect(en[2].accessibilityLabel == "Review a run of Project: alpha, Version: v1.4.0")
        let laneOut = RunReview(queue: queue, scope: RunScope(repository: alpha, lane: "WORKSPACE"), poolLimit: 2)
        let laneModel = RunScopeReviewModel(review: laneOut, mode: .attended, bound: .items(1), projects: projects, bundle: english)
        #expect(laneModel.excluded.map(\.text) == ["alpha.B-31: No lane", "alpha.S-12: lane BOARD", "beta.B-26: in beta"])
        #expect(laneModel.stopRule == "Stops after 1 item, or when this selection has nothing left")
        #expect(laneModel.modeLine == "Mode: Attended")
        let versionOut = RunReview(queue: QueueState(items: [item("v", version: "v1.3.0"), item("u", version: "")],
                                                    currentVersion: "v1.4.0"),
                                   scope: RunScope(repository: alpha, version: "", workType: .urgentDefect), poolLimit: 2)
        #expect(RunScopeReviewModel(review: versionOut, mode: .unattended, bound: .items(1), bundle: english)
            .excluded.map(\.text) == ["v: version v1.3.0", "u: Slice"])
        #expect(RunScopeReviewModel(review: versionOut, mode: .unattended, bound: .items(1), bundle: english).target
            == ["Project: alpha", "Version: No version", "Kind: Urgent defect"])
        let settled = RunReview(queue: QueueState(items: [item("r")], currentVersion: "v1.4.0"),
                                scope: RunScope(repository: alpha), poolLimit: 2, unavailable: ["r": .settled])
        #expect(RunScopeReviewModel(review: settled, mode: .unattended, bound: .items(1), bundle: english).held.map(\.text)
            == ["r: already has an outcome"])
        #expect(WorkspaceStrings.text("workspace.workLane", bundle: english) == "Work lane")
        #expect(WorkspaceStrings.text("workspace.runReview.open", bundle: english) == "Review…")

        // Plural keys read as their variation's format name; their counts are checked through the model.
        let plurals: Set = ["workspace.runReview.included", "workspace.runReview.excluded", "workspace.runReview.outside",
                            "workspace.runReview.workers"]
        // Pure formats: the same punctuation in several languages.
        let formats: Set = ["workspace.runReview.candidate", "workspace.runReview.reason"]
        for locale in ["es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            let models = (0...2).map {
                RunScopeReviewModel(review: review($0), mode: .unattended, bound: .items(3), projects: projects,
                                    bundle: bundle, locale: Locale(identifier: locale))
            }
            for (index, model) in models.enumerated() {
                #expect(model.included != en[index].included, "\(locale) \(index)")
                #expect(model.excludedCount != en[index].excludedCount, "\(locale) \(index)")
                #expect(model.outside != en[index].outside, "\(locale) \(index)")
                #expect(model.workers != en[index].workers, "\(locale) \(index)")
                #expect(model.stopRule != en[index].stopRule && model.modeLine != en[index].modeLine, "\(locale)")
                #expect(model.accessibilityLabel.contains("alpha"), "\(locale)")
                #expect(model.title != en[index].title && model.note != en[index].note, "\(locale)")
            }
            #expect(models[0].included.allSatisfy { !$0.isNumber }, "\(locale): \(models[0].included)")
            #expect(models[1].included.contains("2") && models[2].included.contains("3"), "\(locale)")
            #expect(models[2].outside.contains("2") && models[2].excludedCount.contains("2"), "\(locale)")
            #expect(models[0].workers.contains("1") && models[2].workers.contains("2"), "\(locale)")
            #expect(models[2].stopRule.contains("3"), "\(locale)")
            for key in WorkspaceStrings.runReviewKeys where !plurals.contains(key) && !formats.contains(key) {
                let text = WorkspaceStrings.text(key, bundle: bundle)
                #expect(text != key && text != WorkspaceStrings.text(key, bundle: english), "\(locale) \(key)")
            }
        }
    }

    // MARK: Run control and captures

    @Test func theRunControlReviewsASelectionBeforeItStartsAndCancellingClaimsNothing() async throws {
        let state = try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
        let control = RunControlModel(capture: RunControlState(mode: .attended, itemCount: 2), now: state.now)
        #expect(control.review == nil && !control.canStartReviewed)
        let scope = try #require(ProjectsView.runScope(project: alpha, filters: WorkFilters(),
                                                        lane: LaneKey(repository: alpha, lane: "WORKSPACE")))
        await control.review(scope, in: state.queue, unavailable: ProjectsView.unavailable(in: state))
        let review = try #require(control.review)
        #expect(review.candidates.map(\.number) == ["S-140"])
        #expect(review.held.map(\.number) == ["S-141"])
        #expect(review.excluded.map(\.number) == ["B-31", "B-26", "S-12", "C-07"])
        #expect(review.readyOutside == 4 && review.workerLimit == 2)
        #expect(control.canStartReviewed && control.reviewMode == .attended)
        control.mode = .manual
        #expect(control.reviewMode == .unattended)
        await control.startReviewed()
        control.dismissReview()
        #expect(control.review == nil)
        #expect(state.hostedRun?.stop?.reason.contains("4 ready rows outside it left alone") == true)
        #expect(state.hostedRun?.request?.scope == scope)
    }

    @Test func everyDesignedStateDrawsItsOwnFrameInBothAppearances() throws {
        let state = try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
        let views = ["workspace-140", "workspace-140-empty", "workspace-140-stopped", "workspace-140-release"]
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
    }
}
