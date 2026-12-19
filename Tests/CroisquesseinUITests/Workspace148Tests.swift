import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let reviewState = Repository.fixture("state/workspace-148.json")
private let run = "run-20261218T110000Z"
private let unattendedRun = "run-20261217T200000Z"

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func fixture() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: reviewState))
}

private func gate(_ plan: [String], bound: Int = 3) -> RunGate {
    RunGate(
        decisions: [OwedDecision(id: "D-90", title: "Which watcher interval is the default?",
                                 repository: "example/alpha", citedBy: ["S-901"])],
        maintainerRows: [GateRow(id: "B-91", title: "Confirm the hardware target", repository: "example/alpha")],
        plan: plan.map { GateRow(id: $0, title: "Item \($0)", repository: "example/alpha") },
        bound: .items(bound))
}

private func milestone(taken: Int) -> MilestoneDigest {
    MilestoneDigest(
        taken: taken, sinceGate: taken, intervalReached: true, decisions: [],
        awaitingAcceptance: [GateRow(id: "S-901", title: "Item S-901", repository: "example/alpha")])
}

/// A run that walks a fixed script, the way the engine's execution does: it stops at each
/// checkpoint and goes on only with the answer for that checkpoint's number. An unattended script
/// logs its milestones as digests and never stops at one.
private actor ScriptedExecution: HostedRunExecution {
    private var steps: [RunStep]
    private(set) var answered: [(RunCheckpoint.Answer, Int)] = []
    private(set) var stepsTaken = 0
    private let logged: [Inbox.Digest]
    private var stopped = false

    init(steps: [RunStep], logged: [Inbox.Digest] = []) {
        self.steps = steps
        self.logged = logged
    }

    func next() async throws -> RunStep {
        stepsTaken += 1
        if stopped || steps.isEmpty { return .stopped(RunStop(kind: .maintainer, reason: "fixture stop", at: Date(timeIntervalSince1970: 1_800_000_000), taken: 0)) }
        return steps.removeFirst()
    }

    @discardableResult func answer(_ answer: RunCheckpoint.Answer, at number: Int) async -> Bool {
        answered.append((answer, number))
        if answer == .stop { stopped = true }
        return true
    }

    func requestStop(now: Bool) async { stopped = true }

    var digests: [Inbox.Digest] { logged }
}

/// The isolated harness of WORKSPACE.md for run reviews: the service's own `RunHost` on a fresh
/// store and a manual clock, driving a scripted execution in place of the engine.
private struct ReviewBench {
    let folder: URL
    let host: RunHost
    let execution: ScriptedExecution

    init(_ execution: ScriptedExecution) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-148-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = try Store(folder: folder.appendingPathComponent("store", isDirectory: true))
        self.execution = execution
        host = RunHost(store: store, clock: ManualClock(), acquireAssertion: { { } }) { _, _ in execution }
    }

    /// The snapshot the window reads: the hosted run and its open checkpoint, the review listed.
    func snapshot() async -> CroisquesseinSnapshot {
        var snapshot = CroisquesseinSnapshot.empty
        snapshot.hostedRun = await host.read()
        snapshot.runCheckpoint = await host.openCheckpoint()
        return snapshot.listingPendingReview()
    }

    /// These poll until the run gets there. Only the suite's time limit bounds them, which cancels
    /// the sleep, never a count of polls that a loaded machine spends first (B-34).
    func waitForReview(_ number: Int) async throws -> GateReview {
        while true {
            if let review = await host.openReview(), review.number == number { return review }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func waitForEnd() async throws {
        while await host.read().running { try await Task.sleep(for: .milliseconds(10)) }
    }

    func close() async {
        await host.finish()
        try? FileManager.default.removeItem(at: folder)
    }
}

@MainActor @Suite(.serialized, .timeLimit(.minutes(1)))
struct Workspace148Tests {
    // MARK: The same review through either route

    @Test func theInboxAndSessionsOpenTheSameReview() throws {
        let snapshot = try fixture().listingPendingReview()
        let review = try #require(snapshot.pendingReview)
        #expect(review.run == run && review.number == 1)
        let entry = try #require(snapshot.inbox.entries.first { $0.id == review.id })
        #expect(entry.kind == .gateDigest && entry.subject == run && entry.target.surface == .runReview)
        #expect(entry.reason.contains("3 items") && entry.reason.contains("before item one"))
        // Listing again adds nothing.
        #expect(snapshot.listingPendingReview().inbox.entries.count == snapshot.inbox.entries.count)
        #expect(InboxViewModel(snapshot: snapshot).count == InboxViewModel(snapshot: try fixture()).count + 1)

        let navigation = Navigation()
        navigation.open(entry.target)
        #expect(navigation.view == Navigation.sessions && navigation.item == run)
        let focus = GateReviewFocus(snapshot: snapshot, focus: navigation.item)
        #expect(focus.pending == review)
        #expect(focus.focusedRun == run)
        #expect(focus.scrollTarget == review.id)
        #expect(focus.logged.isEmpty)
        // The run name is the review's focus, not a missing attempt.
        #expect(SessionRunsModel(snapshot: snapshot, focus: nil).focus == nil)

        // With no review open the Inbox lists none.
        var closed = try fixture()
        closed.runCheckpoint = nil
        #expect(closed.listingPendingReview().inbox.entries.map(\.id) == closed.inbox.entries.map(\.id))
        #expect(GateReviewFocus(snapshot: closed, focus: run).pending == nil)
    }

    // MARK: Milestones

    @Test func aMilestoneShowsItsSummaryAcceptanceLinksAndAnswers() throws {
        let snapshot = ViewCatalog.milestone148(try fixture()).listingPendingReview()
        let review = try #require(snapshot.pendingReview)
        #expect(review.number == 2 && !review.beforeFirstItem)
        #expect(review.answers == [.proceed, .replan, .stop])
        guard case .digest(let digest) = review.content else { throw RunHostError("expected the milestone") }
        #expect(digest.taken == 3 && digest.sinceGate == 3 && digest.intervalReached)
        #expect(digest.awaitingAcceptance.map(\.id) == ["S-901", "S-903"])
        #expect(snapshot.inbox.entries.first { $0.id == review.id }?.reason.contains("after 3 items") == true)

        // An acceptance link opens its result in Projects, as the Inbox's built results do.
        let navigation = Navigation()
        let row = digest.awaitingAcceptance[1]
        navigation.reveal(row.id, in: row.repository)
        #expect(navigation.view == Navigation.projects && navigation.item == "S-903")

        // After Replan, the next review's plan is the changed one.
        let replanned = try #require(ViewCatalog.replanned148(try fixture()).pendingReview)
        guard case .gate(let plan) = replanned.content else { throw RunHostError("expected the replanned gate") }
        #expect(replanned.number == 3 && plan.plan.map(\.id) == ["S-904", "S-902"] && plan.bound == .items(2))
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func reviewWordsAndCountsReadInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let locale = Locale(identifier: language)
        for counted in [
            [0, 1, 2].map { GateReviewStrings.plan($0, bundle: bundle, locale: locale) },
            [0, 1, 2].map { GateReviewStrings.since($0, bundle: bundle, locale: locale) },
            [0, 1, 2].map { GateReviewStrings.awaiting($0, bundle: bundle, locale: locale) },
        ] {
            #expect(counted.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") })
            #expect(!counted[0].contains("0"))
            #expect(counted[1].contains("1") && counted[2].contains("2"))
            #expect(Set(counted).count == 3)
            if language != "ja" {
                #expect(counted[1].replacingOccurrences(of: "1", with: "2") != counted[2])
            }
        }
        let counts = ["workspace.runGate.plan", "workspace.runGate.since", "workspace.runGate.awaiting"]
        let words = GateReviewStrings.keys.filter { !counts.contains($0) }.map { GateReviewStrings.text($0, bundle: bundle) }
        #expect(words.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") })
        #expect(Set(words).count == words.count)
        #expect(GateReviewStrings.number(4, bundle: bundle, locale: locale).contains("4"))
        let spoken = [RunCheckpoint.Answer.proceed, .replan, .stop].map {
            GateReviewStrings.spoken($0, number: 2, bundle: bundle, locale: locale)
        }
        #expect(spoken.allSatisfy { $0.contains("2") && !$0.hasPrefix("workspace.") })
        #expect(Set(spoken).count == 3)
        let gateReview = GateReview(run: run, number: 1, content: .gate(gate(["S-901"])))
        let milestoneReview = GateReview(run: run, number: 2, content: .digest(milestone(taken: 1)))
        #expect(GateReviewStrings.waiting(gateReview, bundle: bundle) != GateReviewStrings.waiting(milestoneReview, bundle: bundle))
    }

    // MARK: Captures

    @Test func everyDesignedStateDraws() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-148-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let views = ViewCatalog.names.filter { $0 == "workspace-148" || $0.hasPrefix("workspace-148-") }
        #expect(views.count == 5)
        for view in views {
            let result = Capture.run(arguments: [
                "--view", view, "--state", reviewState.path, "--appearance", "light", "--out", folder.path,
                "--size", "1100x900",
            ])
            #expect(result.status == 0, "\(view): \(result.error)")
            #expect(result.written == folder.appendingPathComponent("\(view)-light.png"))
        }
    }
}

/// The tests that drive the run host, off the main actor: a capture drawing in a parallel suite
/// holds the main actor for seconds under load, and a test that awaits there waits for it (B-34).
@Suite(.serialized, .timeLimit(.minutes(1)))
struct Workspace148RunTests {
    // MARK: Waiting on the matching review

    @Test func anAttendedStartWaitsOnTheMatchingReview() async throws {
        let execution = ScriptedExecution(steps: [
            .checkpoint(RunCheckpoint(number: 1, content: .gate(gate(["S-901", "S-902", "S-903"])))),
            .checkpoint(RunCheckpoint(number: 2, content: .digest(milestone(taken: 1)))),
        ])
        let bench = try ReviewBench(execution)
        defer { Task { await bench.close() } }

        #expect(await bench.host.perform(.start(RunRequest(mode: .attended, bound: .items(3))), requestID: UUID()) == nil)
        let first = try await bench.waitForReview(1)
        #expect(first.beforeFirstItem)
        #expect(first.answers == [.proceed, .stop])
        // The run is held at the gate: one step read, nothing answered, nothing taken.
        #expect(await execution.stepsTaken == 1)
        #expect(await execution.answered.isEmpty)

        // Before item one the review carries the owed ruling, the human action, the plan and bound.
        guard case .gate(let shown) = first.content else { throw RunHostError("expected the gate") }
        #expect(shown.decisions.map(\.id) == ["D-90"])
        #expect(shown.maintainerRows.map(\.id) == ["B-91"])
        #expect(shown.plan.map(\.id) == ["S-901", "S-902", "S-903"])
        #expect(shown.bound == .items(3))

        // An answer for another run or number does not release it.
        let otherRun = await bench.host.answerCheckpoint(run: "run-other", number: 1, answer: .proceed, requestID: UUID())
        #expect(otherRun != nil)
        let wrongNumber = await bench.host.answerCheckpoint(run: first.run, number: 2, answer: .proceed, requestID: UUID())
        #expect(wrongNumber?.contains("already settled") == true)
        #expect(await execution.answered.isEmpty)

        // The matching answer releases it, and the run goes on to its milestone.
        #expect(await bench.host.answerCheckpoint(run: first.run, number: 1, answer: .proceed, requestID: UUID()) == nil)
        let second = try await bench.waitForReview(2)
        #expect(!second.beforeFirstItem)
        #expect(second.answers == [.proceed, .replan, .stop])
        #expect(await execution.answered.map(\.1) == [1])
        #expect(await execution.answered.map(\.0) == [.proceed])

        #expect(await bench.host.answerCheckpoint(run: second.run, number: 2, answer: .stop, requestID: UUID()) == nil)
        try await bench.waitForEnd()
        #expect(await bench.host.openReview() == nil)
    }

    @Test func anUnattendedRunFollowsNotificationPolicyAndNeverWaits() async throws {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let logged = Inbox.Digest(run: "run-logged", number: 1, at: at, digest: milestone(taken: 2))
        let execution = ScriptedExecution(steps: [], logged: [logged])
        let bench = try ReviewBench(execution)
        defer { Task { await bench.close() } }

        #expect(await bench.host.perform(.start(RunRequest(mode: .unattended, bound: .items(2))), requestID: UUID()) == nil)
        try await bench.waitForEnd()
        #expect(await bench.host.openReview() == nil)
        #expect(await execution.answered.isEmpty)
        #expect(await bench.host.unattendedDigests().map(\.number) == [1])

        // Even a checkpoint read beside an unattended run is never a review that holds it.
        var state = HostedRunState(run: run, request: RunRequest(mode: .unattended, bound: .items(2)), running: true)
        let checkpoint = RunCheckpoint(number: 1, content: .gate(gate(["S-901"])))
        #expect(GateReview.pending(in: state, checkpoint: checkpoint) == nil)
        state.request = RunRequest(mode: .attended, bound: .items(2))
        #expect(GateReview.pending(in: state, checkpoint: checkpoint)?.id == GateReview.id(run: run, number: 1))
        state.stopping = true
        #expect(GateReview.pending(in: state, checkpoint: checkpoint) == nil)

        // Its milestones open from the Inbox onto the run in Sessions, logged, with nothing to answer.
        try await MainActor.run {
            let snapshot = ViewCatalog.unattendedRun148(try fixture())
            #expect(snapshot.pendingReview == nil)
            let digest = try #require(snapshot.inbox.entries.first { $0.subject == unattendedRun })
            let navigation = Navigation()
            navigation.open(digest.target)
            #expect(navigation.view == Navigation.sessions && navigation.item == unattendedRun)
            let focus = GateReviewFocus(snapshot: snapshot, focus: navigation.item)
            #expect(focus.pending == nil)
            #expect(focus.focusedRun == unattendedRun)
            #expect(focus.logged.count == 2)
            #expect(focus.scrollTarget == GateReviewFocus.loggedID(unattendedRun))
        }
    }

    @Test func eitherRouteAnswersOnceAndAStaleReviewReleasesNothingLater() async throws {
        let first = GateReview(run: run, number: 1, content: .gate(gate(["S-901"])))
        var answers = GateReviewAnswers()
        let firstRoute = answers.claim(first)
        let secondRoute = answers.claim(first)
        #expect(firstRoute && !secondRoute)
        #expect(answers.answered(first))
        answers.release(first)
        #expect(!answers.answered(first))
        let retried = answers.claim(first)
        #expect(retried)

        let later = GateReview(run: run, number: 3, content: .gate(gate(["S-904", "S-902"], bound: 2)))
        let laterClaimed = answers.claim(later)
        #expect(laterClaimed)
        #expect(first.settles(first) && !first.settles(later) && !first.settles(nil))
        #expect(!GateReview(run: "run-other", number: 3, content: later.content).settles(later))

        // At the service: a stale answer read from review #1 cannot release review #3.
        let execution = ScriptedExecution(steps: [
            .checkpoint(RunCheckpoint(number: 1, content: first.content)),
            .checkpoint(RunCheckpoint(number: 2, content: .digest(milestone(taken: 1)))),
            .checkpoint(RunCheckpoint(number: 3, content: later.content)),
        ])
        let bench = try ReviewBench(execution)
        defer { Task { await bench.close() } }
        #expect(await bench.host.perform(.start(RunRequest(mode: .attended, bound: .items(3))), requestID: UUID()) == nil)
        let gateReview = try await bench.waitForReview(1)
        let request = UUID()
        #expect(await bench.host.answerCheckpoint(run: gateReview.run, number: 1, answer: .proceed, requestID: request) == nil)
        // The same request again, as a retried send, settles nothing twice.
        #expect(await bench.host.answerCheckpoint(run: gateReview.run, number: 1, answer: .proceed, requestID: request) == nil)
        let digest = try await bench.waitForReview(2)
        #expect(await bench.host.answerCheckpoint(run: digest.run, number: 2, answer: .replan, requestID: UUID()) == nil)
        let replanned = try await bench.waitForReview(3)
        guard case .gate(let plan) = replanned.content else { throw RunHostError("expected the replanned gate") }
        #expect(plan.plan.map(\.id) == ["S-904", "S-902"])

        let stale = await bench.host.answerCheckpoint(run: gateReview.run, number: 1, answer: .proceed, requestID: UUID())
        #expect(stale?.contains("already settled") == true)
        let staleDigest = await bench.host.answerCheckpoint(run: digest.run, number: 2, answer: .proceed, requestID: UUID())
        #expect(staleDigest?.contains("already settled") == true)
        #expect(await bench.host.openReview()?.number == 3)
        #expect(await execution.answered.map(\.1) == [1, 2])
        #expect(await execution.answered.map(\.0) == [.proceed, .replan])
        // An answer the review does not offer is refused, and the review stays open.
        let replanAtGate = await bench.host.answerCheckpoint(run: replanned.run, number: 3, answer: .replan, requestID: UUID())
        #expect(replanAtGate?.contains("not a valid answer") == true)
        #expect(await bench.host.openReview()?.number == 3)

        // The window's snapshot lists the open review once, under the same id Sessions opens.
        let shown = await bench.snapshot()
        #expect(shown.inbox.entries.map(\.id) == [replanned.id])
        #expect(GateReviewFocus(snapshot: shown, focus: replanned.run).scrollTarget == replanned.id)
    }
}
