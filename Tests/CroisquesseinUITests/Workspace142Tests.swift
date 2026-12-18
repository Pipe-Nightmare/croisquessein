import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let inboxState = Repository.fixture("state/workspace-142.json")
private let alpha = "example/alpha"

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func fixture() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: inboxState))
}

/// The isolated harness of WORKSPACE.md for the Inbox: a real store, a fake git that answers every
/// snapshot ref with one commit and diff, and the Inbox and its actions over them. It seeds one
/// request of each of the nine kinds from the sources the service reads.
private struct InboxBench {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-142-\(UUID())")
    let store: Store
    let clock = ScenarioClock(now: Date(timeIntervalSince1970: 1_800_000_000))
    let inbox: Inbox
    let actions: InboxActions
    static let commit = String(repeating: "b", count: 40)

    init() throws {
        store = try Store(folder: folder)
        let git = FakeProcessRunner { request in
            if request.arguments.first == "rev-parse" { return .init(lines: [Self.commit]) }
            return .init(lines: [" Change.swift | 2 +-", " 1 file changed, 1 insertion(+), 1 deletion(-)"])
        }
        inbox = Inbox(store: store, git: Git(runner: git, environment: [:]))
        let shell = WorkSourceCommand(runner: FakeProcessRunner { _ in .init() }, clock: clock, home: folder)
        actions = InboxActions(inbox: inbox, tool: DecisionToolAdapter(command: shell), clock: clock)
    }

    func close() { try? FileManager.default.removeItem(at: folder) }

    func date(_ minutes: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(minutes * 60)) }

    func row(_ id: String, waitsOn: [String] = []) -> QueueItem {
        QueueItem(id: id, title: "Row \(id)", repository: alpha, itemClass: .slice, version: "v1.4.0",
                  lane: "WORKSPACE", waitsOnItems: waitsOn, landing: "origin/master")
    }

    /// The queue: six rows with requests, one waiting on the built S-3, and D-9 listed twice, once
    /// cited by S-8 and once by S-8 and S-9, so it blocks two items.
    var queue: QueueState {
        QueueState(
            items: ["S-1", "S-2", "S-3", "S-4", "S-5", "S-6"].map { row($0) } + [row("S-7", waitsOn: ["S-3"])],
            decisions: [
                OwedDecision(id: "D-9", title: "Keep receipts", repository: alpha, citedBy: ["S-8"]),
                OwedDecision(id: "D-9", title: "Keep receipts again", repository: alpha, citedBy: ["S-9", "S-8"]),
            ],
            decisionsRead: CommandRead(isSet: true, readAt: date(30)))
    }

    var digest: Inbox.Digest {
        Inbox.Digest(run: "run-7", number: 2, at: date(25), digest: MilestoneDigest(
            taken: 5, sinceGate: 5, intervalReached: true, emptiedVersion: nil, imminentStop: nil,
            decisions: [], awaitingAcceptance: []))
    }

    /// One request of each kind, at minutes 1 to 9 apart from the decision read at 30 and the
    /// digest at 25, so age alone orders those that block nothing.
    func seedNineKinds() async throws {
        for item in ["S-1", "S-2", "S-3", "S-4", "S-5", "S-6"] {
            try await store.recordSession(SessionRecord(
                item: item, account: .codex, startedAt: date(0), endedAt: date(1), exit: .completed,
                worktree: "/fixtures/\(item)",
                lastOutput: CapturedOutput(command: "swift test", output: "Tested \(item)", isError: false)))
        }
        var follow = PullRequestFollow(number: 212, worktree: "/fixtures/S-6", nextPollAt: date(9))
        follow.needsAutoMerge = true
        var built = OutcomeAction(item: "S-3", outcome: .built, step: .heldForAcceptance, reason: "Needs acceptance",
                                  repository: alpha, at: date(6))
        built.execution = "exec-built"
        var limit = OutcomeAction(item: "S-5", outcome: nil, step: .parked, reason: "hand-off limit: three used",
                                  repository: alpha, at: date(2))
        limit.execution = "exec-limit"
        try await store.recordOutcomes([
            built, limit,
            OutcomeAction(item: "S-6", outcome: .pullRequest, step: .awaitingMerge, reason: "Enable auto-merge",
                          repository: alpha, pullRequest: follow, at: date(9)),
        ])
        try await store.park(ParkedItem(item: "S-4", reason: "repetition", detail: "Same call", parkedAt: date(4)))
        try await store.park(ParkedItem(item: "S-2", reason: Tiers.parkReason, detail: "No higher tier", parkedAt: date(7)))
        try await store.recordCanaryResult(CanaryResult(
            ranAt: date(3), asked: "expected", answer: "other", passed: false, reason: "Wrong answer"), for: .codex)
        try await store.setImprovementSettings(ImprovementSettings(noteSightings: 1))
        clock.advance(by: 300)
        let scenario = FilingScenario(repository: alpha, acceptTarget: "Sources/Picker.swift", dropTarget: "",
                                      proposal: "Name the account", evidence: ["Picked silently"], dropReason: "")
        try await scenario.recordSightings(scenario.evidence, prefix: "S-80", target: scenario.acceptTarget,
                                           store: store, clock: clock)
    }

    func state() async throws -> InboxState {
        try await actions.state(queue: queue, digests: [digest])
    }
}

/// Where opening a request left the window: its destination, selection, open project and whether
/// Projects shows Results.
private struct Opened: Equatable {
    let view: String?
    let item: String?
    let project: String?
    let results: Bool

    init(_ view: String?, _ item: String?, _ project: String?, _ results: Bool) {
        self.view = view
        self.item = item
        self.project = project
        self.results = results
    }
}

@MainActor @Suite struct Workspace142Tests {
    // MARK: One request each, ranked

    @Test func nineKindsAppearOnceRankedByBlockedWorkThenAgeAndCountTheSameEverywhere() async throws {
        let bench = try InboxBench()
        defer { bench.close() }
        try await bench.seedNineKinds()

        let state = try await bench.state()
        #expect(Set(state.entries.map(\.kind)) == Set(InboxItem.Kind.allCases))
        #expect(state.count == 9)
        #expect(Set(state.entries.map(\.id)).count == state.count)
        // D-9 blocks S-8 and S-9 across both listings; the built S-3 holds S-7. Then oldest first.
        #expect(state.entries.map(\.kind) == [
            .deferredDecision, .built, .handoffLimit, .failedCanary, .runawayStop, .improvementCandidate,
            .tierFailure, .awaitingMerge, .gateDigest,
        ])
        #expect(state.entries.map(\.blockedItems) == [2, 1, 0, 0, 0, 0, 0, 0, 0])
        let decision = try #require(state.entries.first)
        #expect(decision.id == "decision:\(alpha):D-9")
        #expect(decision.title == nil && decision.reason == "Keep receipts")
        // Every request keeps its reason, and the outcomes their attempt.
        #expect(state.entries.allSatisfy { !$0.reason.isEmpty })
        #expect(state.entries.first { $0.kind == .built }?.attempt == "exec-built")
        #expect(state.entries.first { $0.kind == .handoffLimit }?.attempt == "exec-limit")

        // A refresh names the same requests in the same order, so the selection, the badge and the
        // menu stay on them.
        let again = try await bench.state()
        #expect(again.entries.map(\.id) == state.entries.map(\.id))
        let snapshot = CroisquesseinSnapshot(inbox: state)
        let badge = try #require(ViewCatalog.entry(named: Navigation.inbox)?.badge)
        #expect(badge(snapshot) == 9)
        #expect(MenuBarGlance(snapshot: snapshot).inboxCount == 9)
        #expect(InboxViewModel(snapshot: snapshot).count == 9)
    }

    @Test func aRequestListedTwiceIsCountedOnceAtItsHigherRank() throws {
        let snapshot = try fixture()
        let model = InboxViewModel(snapshot: snapshot)
        #expect(model.entries.map(\.id) == [
            "decision:example/alpha:D-70", "item:alpha/S-23", "item:alpha/S-41", "canary:codex", "item:beta/S-50",
            "improvement:2026-12-17T09:00:00Z:picker", "item:beta/S-61", "digest:run-7:2", "item:alpha/S-77",
        ])
        #expect(model.entries.first?.blockedItems == 3)
        #expect(model.entries.filter(model.needsAttention).map(\.subject) == ["D-70"])
        let badge = try #require(ViewCatalog.entry(named: Navigation.inbox)?.badge)
        #expect(badge(snapshot) == 9)
        #expect(MenuBarGlance(snapshot: snapshot).inboxCount == 9)
        #expect(try CroisquesseinSnapshot.decode(from: JSONEncoder().encode(snapshot)) == snapshot)

        // Undated requests follow dated ones; equal times fall back to the id.
        let at = Date(timeIntervalSince1970: 100)
        let ranked = InboxState(entries: [
            InboxItem(id: "c", kind: .built, subject: "c", reason: "r"),
            InboxItem(id: "b", kind: .built, subject: "b", at: at, reason: "r"),
            InboxItem(id: "a", kind: .built, subject: "a", at: at, reason: "r"),
        ])
        #expect(ranked.entries.map(\.id) == ["a", "b", "c"])
    }

    // MARK: Targets

    @Test func eachTargetOpensWithProjectRequestAndAttemptIntact() throws {
        let model = InboxViewModel(snapshot: try fixture())
        var opened: [String: Opened] = [:]
        for entry in model.entries {
            let navigation = Navigation()
            navigation.open(model.target(entry))
            #expect(navigation.request == entry.id)
            opened[entry.id] = Opened(navigation.view, navigation.item, navigation.project, navigation.showsResults)

            // Back in the Inbox with nothing selected, it returns to the same request.
            navigation.show(Navigation.inbox)
            #expect(navigation.item == nil && navigation.request == entry.id)
        }
        func result(_ number: Int) -> String { Navigation.resultKey("00000000-0000-4000-8000-000000000\(number)") }
        #expect(opened["decision:example/alpha:D-70"] == Opened(Navigation.inbox, "decision:example/alpha:D-70", nil, false))
        #expect(opened["digest:run-7:2"] == Opened(Navigation.sessions, "run-7", nil, false))
        // The built result opens its own attempt in its project's Results.
        #expect(opened["item:alpha/S-41"] == Opened(Navigation.projects, result(241), alpha, true))
        // The stop's source names no execution: the stored attempt that ended before it is used.
        #expect(opened["item:alpha/S-23"] == Opened(Navigation.sessions, result(123), nil, false))
        #expect(opened["item:beta/S-50"] == Opened(Navigation.sessions, result(450), nil, false))
        #expect(opened["item:beta/S-61"] == Opened(Navigation.projects, "beta/S-61", nil, false))
        #expect(opened["canary:codex"] == Opened(Navigation.configuration, "Codex", nil, false))
        #expect(opened["improvement:2026-12-17T09:00:00Z:picker"]
            == Opened(Navigation.inbox, "improvement:2026-12-17T09:00:00Z:picker", nil, false))
        // Since S-146 a merge-bound result opens its own attempt in Results, as a built one does.
        #expect(opened["item:alpha/S-77"] == Opened(Navigation.projects, result(277), alpha, true))

        // A project already open moves to the request's own project; all projects stay all.
        let navigation = Navigation()
        navigation.open(project: "example/other")
        navigation.open(try #require(model.entries.first { $0.kind == .tierFailure }).target)
        #expect(navigation.project == "example/beta" && navigation.item == "beta/S-61")

        // Every surface outside the Inbox has a button; the Inbox's own have none.
        for surface in InboxTarget.Surface.allCases {
            #expect((surface.openLabel() == nil) == surface.isInbox)
        }
    }

    // MARK: Actions

    @Test func onlyOfferedActionsAreDrawnAndAnythingElseOrStaleIsRefused() async throws {
        let model = InboxViewModel(snapshot: try fixture())
        let actions = Dictionary(uniqueKeysWithValues: model.entries.map { ($0.kind, model.actions($0)) })
        #expect(actions[.deferredDecision] == [.answer])
        #expect(actions[.improvementCandidate] == [.accept, .dropCandidate])
        for kind in [InboxItem.Kind.runawayStop, .handoffLimit, .tierFailure] {
            #expect(actions[kind] == [.requeue, .retier, .drop])
        }
        for kind in [InboxItem.Kind.gateDigest, .built, .failedCanary, .awaitingMerge] {
            #expect(actions[kind]?.isEmpty == true)
        }

        let bench = try InboxBench()
        defer { bench.close() }
        try await bench.seedNineKinds()
        let settings = WorkSourceSettings()
        let built = "item:S-3"
        let logged = try await bench.store.decisions().count
        // A built result offers no requeue: refused, and nothing changes.
        await #expect(throws: InboxActionError.notOffered) {
            try await bench.actions.perform(.requeue, entryID: built, queue: bench.queue, settings: settings)
        }
        await #expect(throws: InboxActionError.notOffered) {
            try await bench.actions.perform(.answer("Yes"), entryID: built, queue: bench.queue, settings: settings)
        }
        // A requeue made against the runaway stop after its worker's later outcome made the same
        // request a built result is refused.
        var later = OutcomeAction(item: "S-4", outcome: .built, step: .heldForAcceptance, reason: "Finished after all",
                                  repository: alpha, at: bench.date(12))
        later.execution = "exec-later"
        try await bench.store.recordOutcomes([later])
        let changed = try #require(try await bench.state().entries.first { $0.id == "item:S-4" })
        #expect(changed.kind == .built)
        await #expect(throws: InboxActionError.notOffered) {
            try await bench.actions.perform(.requeue, entryID: "item:S-4", queue: bench.queue, settings: settings)
        }
        // A request no longer listed is stale.
        await #expect(throws: InboxActionError.staleEntry) {
            try await bench.actions.perform(.drop, entryID: "item:S-404", queue: bench.queue, settings: settings)
        }
        #expect(try await bench.store.itemOverride(item: "S-3", repository: alpha) == ItemOverride())
        #expect(try await bench.store.itemOverride(item: "S-4", repository: alpha) == ItemOverride())
        #expect(try await bench.store.decisions().count == logged)
    }

    // MARK: Evidence and resolution

    @Test func evidenceShowsWherePresentAndResolutionRemovesOnlyItsRequest() async throws {
        let bench = try InboxBench()
        defer { bench.close() }
        try await bench.seedNineKinds()
        let before = try await bench.state()
        let model = InboxViewModel(inbox: before)
        let stop = try #require(before.entries.first { $0.kind == .runawayStop })
        #expect(stop.lastOutput == "Tested S-4")
        #expect(stop.snapshotDiff?.contains("Change.swift | 2 +-") == true)
        #expect(model.showsChanges(stop))
        let canary = try #require(before.entries.first { $0.kind == .failedCanary })
        #expect(canary.lastOutput == "other" && canary.snapshotDiff == nil)
        #expect(!model.showsChanges(canary))
        #expect(!model.showsChanges(try #require(before.entries.first { $0.kind == .improvementCandidate })))

        try await bench.actions.perform(.requeue, entryID: stop.id, queue: bench.queue, settings: WorkSourceSettings())
        let after = try await bench.state()
        #expect(after.entries.map(\.id) == before.entries.map(\.id).filter { $0 != stop.id })
        let snapshot = CroisquesseinSnapshot(inbox: after)
        let badge = try #require(ViewCatalog.entry(named: Navigation.inbox)?.badge)
        #expect(badge(snapshot) == 8)
        #expect(MenuBarGlance(snapshot: snapshot).inboxCount == 8)

        let empty = InboxViewModel(inbox: InboxState())
        #expect(empty.count == 0)
        #expect(badge(.empty) == 0)
        #expect(InboxStrings.empty() != "workspace.inbox.empty")
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func countsOpenLabelsAndTheEmptyLineReadInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let locale = Locale(identifier: language)
        let counts = [0, 1, 2].map { InboxStrings.requests($0, bundle: bundle, locale: locale) }
        #expect(counts.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") })
        #expect(!counts[0].contains("0"))
        #expect(counts[1].contains("1") && counts[2].contains("2"))
        #expect(Set(counts).count == 3)
        if language != "ja" {
            #expect(counts[1].replacingOccurrences(of: "1", with: "2") != counts[2])
        }
        #expect([0, 1, 2].map { SidebarRow.spoken($0, entry: Navigation.inbox, bundle: bundle, locale: locale) } == counts)
        #expect(SidebarRow.spoken(2, entry: "accounts", bundle: bundle, locale: locale) == "2")

        let labels = InboxTarget.Surface.allCases.compactMap { $0.openLabel(bundle: bundle) }
        #expect(labels.count == 7)
        #expect(Set(labels).count == labels.count)
        #expect(labels.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") })
        let empty = InboxStrings.empty(bundle: bundle)
        #expect(!empty.isEmpty && !empty.hasPrefix("workspace."))
    }

    // MARK: Captures

    @Test func everyDesignedStateDraws() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-142-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        for view in ["workspace-142", "workspace-142-resolved", "workspace-142-refused", "workspace-142-empty"] {
            let result = Capture.run(arguments: [
                "--view", view, "--state", inboxState.path, "--appearance", "light", "--out", folder.path,
                "--size", "1100x900",
            ])
            #expect(result.status == 0, "\(view): \(result.error)")
            #expect(result.written == folder.appendingPathComponent("\(view)-light.png"))
        }
    }
}
