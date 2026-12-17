import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-137.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private let alpha = "example/alpha"
private let beta = "example/beta"

/// The fixture's attempt `number`'s execution and selection key.
private func execution(_ number: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", number) }
private func key(_ number: Int) -> String { Navigation.resultKey(execution(number)) }

/// Workspace memory kept in the test.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]

    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// Which queue the fake work-source command answers with next.
private final class Responses: @unchecked Sendable {
    private let lock = NSLock()
    private var queue: String

    init(_ queue: String) { self.queue = queue }

    func set(_ queue: String) { lock.withLock { self.queue = queue } }
    func next() -> String { lock.withLock { queue } }
}

/// One row of a queue command's output.
private func row(_ id: String) -> String {
    #"{"id":"\#(id)","title":"Item \#(id)","repository":"example/alpha","class":2,"version":"v1.4.0","lane":"L","landing":"origin/master","skill":"do-slice"}"#
}

/// A session and its attempt receipt as capture stores them, for `item` in `example/alpha`.
private func capture(
    _ item: String, attempt: Int, run: String, start: Date, minutes: Double, exit: ExitClass = .completed,
    outcome: Outcome?, folder: URL
) -> (SessionRecord, AttemptReceipt) {
    let end = start.addingTimeInterval(minutes * 60)
    let session = folder.appendingPathComponent("\(run)/\(item)/session-\(attempt)/session.jsonl").path
    let record = SessionRecord(item: item, account: .codex, startedAt: start, endedAt: end, exit: exit,
                               worktree: "/fixture", folder: session)
    let identity = AttemptIdentity(
        repository: alpha, item: item, lifecycle: UUID(), run: run, stage: "single", attempt: attempt,
        execution: UUID(), previous: nil, skill: "do-slice", sourceRevision: nil, config: nil)
    let receipt = AttemptReceipt(
        identity: identity, provider: .codex, session: "s\(attempt)", startedAt: start, endedAt: end,
        baseCommit: nil, snapshot: nil, exit: exit.name, reportedOutcome: outcome,
        evidence: "\(item)/session-\(attempt)/session.jsonl", usage: nil, usageSource: nil,
        missing: outcome == nil ? ["outcome"] : [], next: "check reported outcome")
    return (record, receipt)
}

/// S-137: work stays reachable after it leaves the queue. The store's attempts and the steps taken
/// on them reach the window as history; Projects' Results filter lists them, a selected row that
/// leaves the queue keeps its place and shows its saved result, the decision log links each entry
/// to the attempt it speaks of, and every state says where it leads next or that nothing was saved.
@Suite @MainActor struct Workspace137Tests {
    // MARK: Relaunch

    @Test func aClosedItemOpensItsRecordedResultFromHistoryAfterRelaunch() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-137-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        // Two attempts at S-7 and one at S-8, each with the steps taken on it, as capture and the
        // outcome handler store them. A same-named item in another repository is not S-7's.
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let store = try Store(folder: folder)
        let first = capture("S-7", attempt: 1, run: "run-a", start: start, minutes: 20, outcome: .failed, folder: folder)
        let second = capture("S-7", attempt: 2, run: "run-b", start: start + 3_600, minutes: 30, outcome: .landed, folder: folder)
        let stopped = capture("S-8", attempt: 1, run: "run-b", start: start + 7_200, minutes: 5, exit: .killed,
                              outcome: nil, folder: folder)
        for (record, receipt) in [first, second, stopped] {
            try await store.recordSession(record, leaseUpdate: nil, attempt: receipt)
        }
        try await store.recordOutcomes([
            OutcomeAction(item: "S-7", outcome: .failed, step: .marked, reason: "the build does not compile",
                          repository: alpha, at: start + 1_260),
            OutcomeAction(item: "S-7", outcome: .landed, step: .landingUnconfirmed, reason: "fetch failed",
                          repository: alpha, at: start + 5_460),
            OutcomeAction(item: "S-7", outcome: .landed, step: .closed, reason: "counts 0 after a fetch",
                          repository: alpha, at: start + 5_500),
            OutcomeAction(item: "S-7", outcome: .failed, step: .marked, reason: "another repository's S-7",
                          repository: "example/other", at: start + 5_600),
        ])

        // The queue no longer holds S-7 or S-8: both have closed.
        let responses = Responses(#"{"format":1,"items":[\#(row("S-9"))]}"#)
        let runner = FakeProcessRunner { _ in .exits(0, lines: [responses.next()]) }
        for launch in 1...2 {
            // Each launch is a fresh service and window over the same store folder.
            let service = RunService(folder: folder, clock: ManualClock(), home: folder, processRunner: runner)
            let client = ServiceClient(connector: InProcessServiceConnector(service: service))
            await service.start()
            try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: "queue")))
            await service.liveState().settled()
            let window = MainWindowModel(client: client, clock: ManualClock())
            await window.reload()
            let snapshot = window.snapshot
            #expect(snapshot.queue.items.map(\.id) == ["S-9"], "launch \(launch)")
            let history = try #require(snapshot.results, "launch \(launch)")
            #expect(history.failure == nil)
            #expect(history.results.map(\.item) == ["S-7", "S-7", "S-8"])
            #expect(history.results.map(\.attempt) == [1, 2, 1])
            #expect(Set(history.results.map(\.execution)).count == 3)

            // Each attempt keeps its own steps: the first failed, the second's landing was confirmed
            // after an unconfirmed check, and another repository's S-7 is never either's.
            let attempts = history.results(item: "S-7", repository: alpha)
            #expect(attempts.map(\.attempt) == [2, 1])
            #expect(attempts[0].state == .outcome(.landed) && attempts[0].step == .closed)
            #expect(attempts[0].landingCheck == .confirmed && attempts[0].reason == "counts 0 after a fetch")
            #expect(attempts[1].state == .outcome(.failed) && attempts[1].reason == "the build does not compile")
            let stop = try #require(history.results(item: "S-8").first)
            #expect(stop.state == .stopped && stop.exit == "killed" && stop.step == nil)

            // The closed item, still selected, opens its recorded result; each attempt opens alone.
            let navigation = Navigation(view: Navigation.projects, item: "S-7")
            #expect(ItemInspectorModel(snapshot: snapshot, item: navigation.item) == nil)
            let detail = try #require(ResultDetailModel(snapshot: snapshot, selection: navigation.item))
            #expect(detail.result?.execution == attempts[0].execution && !detail.inQueue)
            #expect(detail.attempts.map(\.execution) == attempts.map(\.execution))
            navigation.open(result: attempts[1].execution, project: alpha)
            let older = try #require(ResultDetailModel(snapshot: snapshot, selection: navigation.item))
            #expect(older.result?.state == .outcome(.failed) && older.attempts.count == 2)
            await service.stop()
        }
    }

    // MARK: Two attempts, from the log and from Results

    @Test func twoAttemptsAtTheSameItemOpenIndependentlyFromTheLogAndResultsAfterRemoval() throws {
        let state = try workspace()
        #expect(!state.queue.items.contains { $0.id == "alpha/S-120" })

        // Results lists both attempts, newest first, each its own row and key.
        let all = ProjectResultsModel(snapshot: state)
        #expect(all.total == 14 && all.rows.count == 14 && all.unavailable == nil)
        let s120 = all.rows.filter { $0.result.item == "alpha/S-120" }
        #expect(s120.map(\.id) == [key(2), key(1)] && s120.map(\.result.attempt) == [2, 1])
        #expect(s120.allSatisfy { !$0.inQueue && $0.number == "alpha/S-120" })
        let blocked = try #require(all.rows.first { $0.id == key(7) })
        #expect(blocked.inQueue && blocked.number == "S-140" && blocked.title == "Keep a run inside its selected work")
        // One project's results, and a search, narrow the list without touching the history.
        #expect(ProjectResultsModel(snapshot: state, project: beta).rows.map(\.result.item)
            == ["beta/B-34", "beta/B-33", "beta/B-32", "beta/B-31", "beta/B-30"])
        let searched = ProjectResultsModel(snapshot: state, project: alpha, search: "s-120")
        #expect(searched.rows.map(\.id) == [key(2), key(1)] && searched.total == 9)
        #expect(ProjectResultsModel(snapshot: state, search: "nothing like it").rows.isEmpty)

        // Each opens on its own, naming the other.
        let newer = try #require(ResultDetailModel(snapshot: state, selection: key(2)))
        let older = try #require(ResultDetailModel(snapshot: state, selection: key(1)))
        #expect(newer.result?.state == .outcome(.landed) && older.result?.state == .outcome(.failed))
        #expect(newer.attempts.map(\.execution) == [execution(2), execution(1)] && older.attempts == newer.attempts)
        #expect(newer.otherAttempts.map(\.execution) == [execution(1)])
        #expect(older.otherAttempts.map(\.execution) == [execution(2)])
        #expect(newer.item == "alpha/S-120" && newer.repository == alpha)

        // The log links each entry to the attempt it speaks of: its run's, or for an outcome, the
        // newest that ended before it. A decision with no attempt in its run links nowhere.
        let log = state.decisions.decisions
        let links = log.map { ActivityResultLink.result(for: $0, in: state.results)?.execution }
        #expect(links == [execution(1), execution(1), execution(2), execution(2), nil])
        var later = log[3]
        later.run = "inbox"
        #expect(ActivityResultLink.result(for: later, in: state.results)?.execution == execution(2))
        var unrelated = log[2]
        unrelated.run = "inbox"
        #expect(ActivityResultLink.result(for: unrelated, in: state.results) == nil)
        #expect(ActivityResultLink.result(for: log[0], in: nil) == nil)

        // Opening one from the log lands on Projects, its project, the Results filter and that
        // attempt; the other project's place is untouched.
        let store = MemoryStore()
        let navigation = Navigation()
        navigation.attach(host: "studio", store: store)
        navigation.open(project: beta)
        navigation.item = "beta/B-26"
        navigation.show(Navigation.activity)
        navigation.open(result: execution(1), project: alpha)
        #expect(navigation.view == Navigation.projects && navigation.project == alpha)
        #expect(navigation.item == key(1) && navigation.showsResults && navigation.place.selection == key(1))
        navigation.open(result: execution(2), project: alpha)
        #expect(navigation.item == key(2) && navigation.place.selection == key(2))
        #expect(store.hosts["studio"]?.places[beta]?.selection == "beta/B-26")
        #expect(store.hosts["studio"]?.places[beta]?.results == nil)
    }

    // MARK: Every outcome and its next step

    @Test func everyOutcomeLeadsToTheNextStepInTheDesignTable() throws {
        let state = try workspace()
        let expected: [(Int, ResultState, ResultDestination, ResultAction)] = [
            (2, .outcome(.landed), .itemResult, .history),
            (3, .outcome(.queued), .itemLanding, .history),
            (4, .outcome(.pullRequest), .itemLanding, .history),
            (5, .outcome(.held), .projectResults, .results),
            (6, .outcome(.built), .inboxAcceptance, .inbox),
            (7, .outcome(.blocked), .itemBlockers, .openItem),
            (8, .outcome(.deferred), .decisionsQuestion, .inbox),
            (9, .outcome(.escalated), .sessionsAttempt, .sessions),
            (1, .outcome(.failed), .activityAttempt, .history),
        ]
        for (number, state_, destination, action) in expected {
            let detail = try #require(ResultDetailModel(snapshot: state, selection: key(number)))
            #expect(detail.state == state_, "\(number)")
            #expect(detail.destination == destination, "\(number)")
            #expect(detail.primary == action, "\(number)")
        }
        // A landing or blocker opens the item while the queue still holds it, and its history once
        // it has gone.
        var gone = state
        gone.queue.items.removeAll { $0.id == "alpha/S-140" }
        #expect(ResultDetailModel(snapshot: gone, selection: key(7))?.primary == .history)
        var stillQueued = state
        stillQueued.queue.items.append(QueueItem(
            id: "alpha/S-121", title: "Follow the queue", repository: alpha, itemClass: .slice, version: "v1.4.0",
            lane: "L", tier: .tier(2), landing: "origin/master", skill: "do-slice"))
        #expect(ResultDetailModel(snapshot: stillQueued, selection: key(3))?.primary == .openItem)

        // The next step names the question a deferral waits on and the pull request followed.
        let english = try localisation("en")
        let deferred = try #require(state.results?.result(execution: execution(8)))
        #expect(WorkspaceStrings.resultNext(deferred, bundle: english, locale: Locale(identifier: "en"))
            == "Resumes once the project confirms the answer to D-12.")
        let pull = try #require(state.results?.result(execution: execution(4)))
        #expect(WorkspaceStrings.resultNext(pull, bundle: english).contains("#41"))

        // A worker's landing report is never a landing: only the remote's check confirms it, and an
        // unconfirmed, refused or failed check stays visible.
        #expect(state.results?.result(execution: execution(2))?.landingCheck == .confirmed)
        #expect(state.results?.result(execution: execution(10))?.landingCheck == .unconfirmed)
        let base = try #require(state.results?.result(execution: execution(2)))
        for (step, check) in [(OutcomeAction.Step?.some(.landingRefused), ResultLandingCheck.refused),
                              (.failedLanding, .failed), (nil, .reportOnly)] {
            var result = base
            result.step = step
            #expect(result.landingCheck == check)
            #expect(result.state == .outcome(.landed))
        }
        #expect(state.results?.result(execution: execution(1))?.landingCheck == nil)
        #expect(WorkspaceStrings.text("workspace.result.check.reportOnly", bundle: english)
            == "Worker report only: nothing has checked the landing yet")
    }

    // MARK: States with no outcome

    @Test func parkedWithdrawnStoppedOrMissingEvidenceStaysExplicitWithAHistoryLink() throws {
        let state = try workspace()
        for (number, expected) in [(11, ResultState.parked), (12, .withdrawn), (13, .stopped), (14, .unknown)] {
            let detail = try #require(ResultDetailModel(snapshot: state, selection: key(number)))
            #expect(detail.state == expected, "\(number)")
            #expect(detail.destination == .history && detail.primary == .history, "\(number)")
        }
        let unknown = try #require(state.results?.result(execution: execution(14)))
        #expect(!unknown.hasEvidence && unknown.evidence == nil && unknown.missing.contains("receipt"))
        #expect(state.results?.result(execution: execution(13))?.hasEvidence == true)

        // A selected row that left the queue with nothing saved says so, offers its history, and
        // never falls back to another row.
        let missing = try #require(ResultDetailModel(snapshot: state, selection: "alpha/S-127"))
        #expect(missing.result == nil && missing.attempts.isEmpty && missing.item == "alpha/S-127")
        #expect(missing.state == nil && missing.destination == .history && missing.primary == .history)
        #expect(missing.unavailable == nil && missing.number == "alpha/S-127")
        // A result key whose attempt the store no longer holds names no item and offers nothing.
        let gone = try #require(ResultDetailModel(snapshot: state, selection: Navigation.resultKey("nowhere")))
        #expect(gone.item == nil && gone.result == nil && gone.primary == nil)
        // A row still in the queue is the item inspector's, and nothing selected is nobody's.
        #expect(ResultDetailModel(snapshot: state, selection: "beta/B-26") == nil)
        #expect(ResultDetailModel(snapshot: state, selection: nil) == nil)

        // With no history at all, or a history the store could not read, both views say so.
        let closed = CroisquesseinSnapshot.withoutResults(state)
        #expect(ResultDetailModel(snapshot: closed, selection: "alpha/S-120")?.unavailable == "")
        #expect(ProjectResultsModel(snapshot: closed).unavailable == "" && ProjectResultsModel(snapshot: closed).rows.isEmpty)
        var failed = state
        failed.results = ResultHistory(failure: "database disk image is malformed")
        #expect(ProjectResultsModel(snapshot: failed).unavailable == "database disk image is malformed")

        // The list keeps a selection it does not show, so a vanished row stays selected; any other
        // choice, and clearing a shown row, still go through.
        let navigation = Navigation(view: Navigation.projects, item: "alpha/S-127")
        let binding = ProjectsView.selection(in: navigation, shown: ["beta/B-26", "alpha/S-150"])
        binding.wrappedValue = nil
        #expect(navigation.item == "alpha/S-127")
        binding.wrappedValue = "beta/B-26"
        #expect(navigation.item == "beta/B-26")
        binding.wrappedValue = nil
        #expect(navigation.item == nil)

        // The history link opens the decision log filtered to the item.
        navigation.openHistory(item: "alpha/S-120")
        #expect(navigation.view == Navigation.activity && navigation.item == "item:alpha/S-120")
        #expect(Navigation.historyItem(in: navigation.item) == "alpha/S-120" && Navigation.historyItem(in: "run-a") == nil)
        let log = DecisionLogViewModel(decisions: state.decisions, filter: DecisionLogFilter(item: "alpha/S-120"))
        #expect(log.entries.count == 4)
    }

    // MARK: History in a state file and in memory

    @Test func historyDecodesSuppliedMissingAndMalformedFields() throws {
        let state = try workspace()
        let encoder = JSONEncoder()
        let again = try CroisquesseinSnapshot.decode(from: encoder.encode(state))
        #expect(again.results == state.results)
        // Absent: no history; an empty object: an empty one; optional fields absent read as none.
        #expect(try CroisquesseinSnapshot.decode(from: Data(#"{"version":1}"#.utf8)).results == nil)
        #expect(try CroisquesseinSnapshot.decode(from: Data(#"{"version":1,"results":{}}"#.utf8)).results == ResultHistory())
        let minimal = try CroisquesseinSnapshot.decode(from: Data(#"""
            {"version":1,"results":{"results":[{"execution":"e","item":"S-1","run":"r","attempt":1,
              "startedAt":"2026-12-17T07:00:00Z","endedAt":"2026-12-17T07:10:00Z","exit":"completed"}]}}
            """#.utf8))
        let result = try #require(minimal.results?.results.first)
        #expect(result.stage == "single" && result.repository == nil && result.missing.isEmpty && result.state == .unknown)
        // A bad time names its field.
        #expect(throws: SnapshotDecodingError.self) {
            try CroisquesseinSnapshot.decode(from: Data(#"""
                {"version":1,"results":{"results":[{"execution":"e","item":"S-1","run":"r","attempt":1,
                  "startedAt":"yesterday","endedAt":"2026-12-17T07:10:00Z","exit":"completed"}]}}
                """#.utf8))
        }
        do {
            _ = try CroisquesseinSnapshot.decode(from: Data(#"{"version":1,"results":{"results":[{"item":"S-1"}]}}"#.utf8))
            Issue.record("a result with no execution decoded")
        } catch {
            #expect(error.field == "results.results[0].execution")
        }
    }

    @Test func theResultsFilterIsRememberedPerProject() throws {
        let store = MemoryStore()
        let navigation = Navigation()
        navigation.attach(host: "studio", store: store)
        navigation.open(project: alpha)
        #expect(!navigation.showsResults)
        navigation.showsResults = true
        navigation.open(project: beta)
        #expect(!navigation.showsResults)
        navigation.open(project: alpha)
        #expect(navigation.showsResults)
        navigation.showsResults = false
        #expect(store.hosts["studio"]?.places[alpha]?.results == nil)

        // Memory written before S-137 reads as off.
        let old = try JSONDecoder().decode(ProjectPlace.self, from: Data(#"{"tab":"queue","filters":[]}"#.utf8))
        #expect(old.results == nil)
        #expect(Navigation.execution(in: key(3)) == execution(3) && Navigation.execution(in: "alpha/S-120") == nil)
    }

    // MARK: Strings

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func visibleAndAccessibleLabelsCarryEveryLocale(_ locale: String) throws {
        let bundle = try localisation(locale)
        let language = Locale(identifier: locale)
        let english = try localisation("en")
        let plural: Set<String> = ["workspace.results.count", "workspace.results.attempts"]
        for key in WorkspaceStrings.resultKeys {
            let text = WorkspaceStrings.text(key, bundle: bundle)
            #expect(text != key, "\(locale) \(key)")
            if locale != "en", !plural.contains(key) {
                #expect(text != WorkspaceStrings.text(key, bundle: english), "\(locale) \(key) is translated")
            }
        }

        // Zero, singular and plural counts.
        let counts: [(Int) -> String] = [
            { WorkspaceStrings.resultCount($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.attempts($0, bundle: bundle, locale: language) },
        ]
        for (index, count) in counts.enumerated() {
            let zero = count(0)
            let one = count(1)
            let many = count(3)
            #expect(!zero.isEmpty && !zero.contains("0") && !zero.contains("%"), "\(locale) \(index) zero: \(zero)")
            #expect(one.contains("1") && many.contains("3") && !one.contains("%") && !many.contains("%"), "\(locale) \(index)")
            if locale != "ja" {
                #expect(one.replacingOccurrences(of: "1", with: "") != many.replacingOccurrences(of: "3", with: ""),
                        "\(locale) has a plural form: \(one) / \(many)")
            }
        }

        // Every visible and spoken sentence with its values filled and no format left over.
        let state = try workspace()
        let history = try #require(state.results)
        let rows = ProjectResultsModel(snapshot: state).rows
        var sentences = history.results.flatMap { result in
            [WorkspaceStrings.resultNext(result, bundle: bundle, locale: language),
             WorkspaceStrings.resultReported(result, bundle: bundle, locale: language),
             WorkspaceStrings.resultAttemptLine(result, bundle: bundle, locale: language),
             WorkspaceStrings.attemptLink(result, bundle: bundle, locale: language),
             WorkspaceStrings.resultDestination(ResultDestination(result.state), bundle: bundle)]
        }
        sentences += rows.map { WorkspaceStrings.resultRow($0, bundle: bundle, locale: language) }
        sentences += ResultState.all.map { WorkspaceStrings.resultState($0, bundle: bundle) }
        sentences += [ResultAction.openItem, .results, .inbox, .sessions, .history].map {
            WorkspaceStrings.resultAction($0, bundle: bundle)
        }
        sentences += [
            WorkspaceStrings.resultMissing(["receipt", "outcome"], bundle: bundle, locale: language),
            WorkspaceStrings.resultMissingTitle("alpha/S-127", bundle: bundle, locale: language),
            WorkspaceStrings.resultInspector("S-120", bundle: bundle, locale: language),
            WorkspaceStrings.attempt(2, bundle: bundle, locale: language),
        ]
        for sentence in sentences {
            #expect(!sentence.contains("%") && !sentence.isEmpty, "\(locale): \(sentence)")
        }
        let deferred = try #require(history.result(execution: execution(8)))
        #expect(WorkspaceStrings.resultNext(deferred, bundle: bundle, locale: language).contains("D-12"))
        let stopped = try #require(history.result(execution: execution(13)))
        #expect(WorkspaceStrings.resultNext(stopped, bundle: bundle, locale: language).contains("killed"))
        let line = WorkspaceStrings.resultAttemptLine(try #require(history.result(execution: execution(2))), bundle: bundle,
                                                      locale: language)
        #expect(line.contains("2") && line.contains("run-20261217T070000Z") && line.contains("2026-12-17 07:45:00Z"))
        let spoken = try #require(rows.first { $0.id == key(7) })
        #expect(WorkspaceStrings.resultRow(spoken, bundle: bundle, locale: language).contains("S-140"))
        #expect(WorkspaceStrings.resultMissingTitle("alpha/S-127", bundle: bundle, locale: language).contains("alpha/S-127"))
    }

    // MARK: Captures

    static let views = [
        "workspace-137", "workspace-137-first", "workspace-137-removed", "workspace-137-missing", "workspace-137-project",
        "workspace-137-unavailable", "workspace-137-activity", "workspace-137-queued", "workspace-137-pull-request",
        "workspace-137-held", "workspace-137-built", "workspace-137-blocked", "workspace-137-deferred",
        "workspace-137-escalated", "workspace-137-unconfirmed", "workspace-137-parked", "workspace-137-withdrawn",
        "workspace-137-stopped", "workspace-137-unknown",
    ]

    @Test func theWorkspaceCapturesDrawEachStateInBothAppearances() throws {
        let state = try workspace()
        for view in Self.views {
            #expect(ViewCatalog.names.contains(view))
            #expect(!ViewCatalog.mainViews.map(\.name).contains(view))
        }
        var frames: [CaptureBitmap] = []
        for view in Self.views {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(
                    view: view, snapshot: state, appearance: appearance, size: CGSize(width: 1180, height: 900))))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }

    @Test func theCaptureCommandWritesAWorkspacePairFromTheFixture() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-137-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for appearance in ["light", "dark"] {
            let result = Capture.run(arguments: [
                "--view", "workspace-137-removed", "--state", workspaceState.path, "--appearance", appearance,
                "--out", out.path, "--size", "1180x900",
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("workspace-137-removed-\(appearance).png").path))
        }
    }
}
