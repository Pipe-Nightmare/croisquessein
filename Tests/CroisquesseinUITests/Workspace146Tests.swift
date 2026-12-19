import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let reviewState = Repository.fixture("state/workspace-146.json")
private let alpha = "example/alpha"
private let beta = "example/beta"
private let preview = "item:alpha/S-41"
private let stacked = "item:alpha/S-42"
private let ownerKept = "item:beta/S-50"
private let returnOnly = "item:alpha/S-60"
private let merge = "item:alpha/S-77"
private let tierFailure = "item:beta/S-61"

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func fixture() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: reviewState))
}

/// One format-1 queue row keyed `id`, with `extra` fields, as a work-source command sends it.
private func sourceRow(_ id: String, _ extra: String = "") -> String {
    #"{"id":"\#(id)","title":"\#(id)","repository":"example/alpha","class":2,"version":"v1.4.0","lane":"L","# +
        #""landing":"origin/master","skill":"do-slice"\#(extra)}"#
}

/// The rows a work source sends, read by the real adapter: each project's policy is the row's own
/// optional `acceptance` field.
private func sourceQueue() throws -> [QueueItem] {
    let rows = [
        #"{"id":"alpha/S-41","title":"Results preview","repository":"example/alpha","class":2,"version":"v1.4.0","lane":"WORKSPACE","landing":"origin/master","skill":"do-slice","acceptance":["accept","return"]}"#,
        #"{"id":"alpha/S-42","title":"Results filter","repository":"example/alpha","class":2,"version":"v1.4.0","lane":"WORKSPACE","landing":"origin/master","skill":"do-slice","waitsOnItems":["alpha/S-41"],"acceptance":["accept","return"]}"#,
        #"{"id":"beta/S-50","title":"Ledger export","repository":"example/beta","class":2,"version":"v1.4.0","lane":"LEDGER","landing":"merge-queue","skill":"do-slice"}"#,
        #"{"id":"alpha/S-60","title":"Results sort","repository":"example/alpha","class":2,"version":"v1.4.0","lane":"WORKSPACE","landing":"origin/master","skill":"do-slice","acceptance":["return"]}"#,
        #"{"id":"alpha/S-77","title":"Badge counts","repository":"example/alpha","class":2,"version":"v1.4.0","lane":"WORKSPACE","landing":"origin/master","skill":"do-slice"}"#,
        #"{"id":"beta/S-61","title":"Ledger import","repository":"example/beta","class":2,"version":"v1.4.0","lane":"LEDGER","tier":3,"landing":"merge-queue","skill":"do-slice"}"#,
    ]
    let output = #"{"format":1,"currentVersion":"v1.4.0","items":["# + rows.joined(separator: ",") + "]}"
    return try WorkSourceAdapter.parse(output).get().items
}

/// A filing command that names the row it filed, counting how often it ran.
private final class CountingFiling: FilingAdapter, @unchecked Sendable {
    private let lock = NSLock()
    private var runs = 0
    var count: Int { lock.withLock { runs } }

    func file(_ request: FilingRequest, command: String) async -> Result<String, CommandFailure.Problem> {
        lock.withLock { runs += 1 }
        return .success("S-200")
    }
}

/// The isolated harness of WORKSPACE.md for result review: a real store, a fake git that answers
/// every snapshot ref with one commit and its diff, and the Inbox and its actions over them, with
/// the queue read through the real work-source adapter.
private struct ReviewBench {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-146-\(UUID())")
    let store: Store
    let clock = ScenarioClock(now: Date(timeIntervalSince1970: 1_800_000_000))
    let actions: InboxActions
    let filing = CountingFiling()
    let queue: QueueState

    init() throws {
        store = try Store(folder: folder)
        let git = FakeProcessRunner { request in
            if request.arguments.first == "rev-parse" { return .init(lines: [String(repeating: "c", count: 40)]) }
            return .init(lines: [" ResultsPreview.swift | 42 +++++", " 1 file changed, 42 insertions(+)"])
        }
        let shell = WorkSourceCommand(runner: FakeProcessRunner { _ in .init() }, clock: clock, home: folder)
        actions = InboxActions(
            inbox: Inbox(store: store, git: Git(runner: git, environment: [:])),
            tool: DecisionToolAdapter(command: shell), clock: clock, filing: filing)
        queue = QueueState(items: try sourceQueue())
    }

    func close() { try? FileManager.default.removeItem(at: folder) }

    func date(_ minutes: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(minutes * 60)) }

    func built(_ item: String, repository: String, minute: Int) -> OutcomeAction {
        var action = OutcomeAction(
            item: item, outcome: .built, step: .heldForAcceptance,
            reason: "dependents may build on slice/\(item), never land first", branch: "slice/\(item)",
            repository: repository, at: date(minute))
        action.execution = "exec-\(item)"
        return action
    }

    /// Four built results, a merge awaiting the forge, a tier failure and an improvement candidate.
    func seed() async throws {
        try await store.recordSession(SessionRecord(
            item: "alpha/S-41", account: .claudeCode, startedAt: date(0), endedAt: date(1), exit: .completed,
            worktree: "/fixtures/alpha-S-41",
            lastOutput: CapturedOutput(command: "swift test", output: "18 tests passed", isError: false)))
        var follow = PullRequestFollow(number: 212, worktree: "/fixtures/alpha-S-77", nextPollAt: date(9))
        follow.needsAutoMerge = true
        var awaiting = OutcomeAction(
            item: "alpha/S-77", outcome: .pullRequest, step: .awaitingMerge, reason: "pull request #212 needs auto-merge",
            branch: "slice/alpha/S-77", repository: alpha, pullRequest: follow, at: date(9))
        awaiting.execution = "exec-alpha/S-77"
        try await store.recordOutcomes([
            built("alpha/S-41", repository: alpha, minute: 2), built("alpha/S-42", repository: alpha, minute: 3),
            built("beta/S-50", repository: beta, minute: 4), built("alpha/S-60", repository: alpha, minute: 5),
            awaiting,
        ])
        try await store.park(ParkedItem(item: "beta/S-61", reason: Tiers.parkReason, detail: "No higher tier",
                                        parkedAt: date(7)))
        try await store.setImprovementSettings(ImprovementSettings(noteSightings: 1, filingCommand: "file-it"))
        clock.advance(by: 600)
        let scenario = FilingScenario(repository: alpha, acceptTarget: "Sources/Picker.swift", dropTarget: "",
                                      proposal: "Name the account", evidence: ["Picked silently"], dropReason: "")
        try await scenario.recordSightings(scenario.evidence, prefix: "S-80", target: scenario.acceptTarget,
                                           store: store, clock: clock)
    }

    func state() async throws -> InboxState { try await actions.state(queue: queue) }

    func entry(_ id: String) async throws -> InboxItem {
        try #require(try await state().entries.first { $0.id == id })
    }

    func perform(_ action: InboxAction, _ id: String) async throws {
        try await actions.perform(action, entryID: id, queue: queue, settings: WorkSourceSettings())
    }
}

@MainActor @Suite struct Workspace146Tests {
    // MARK: Policy from the source

    @Test func theAdapterPassesSuppliedMissingAndMalformedAcceptance() throws {
        let rows = [
            sourceRow("both", #","acceptance":["accept","return","accept"]"#),
            sourceRow("return-only", #","acceptance":["return"]"#),
            sourceRow("missing"),
            sourceRow("null", #","acceptance":null"#),
            sourceRow("empty", #","acceptance":[]"#),
            sourceRow("text", #","acceptance":"accept""#),
            sourceRow("numbers", #","acceptance":[1,2]"#),
            sourceRow("unknown", #","acceptance":["merge","accept"]"#),
        ]
        let output = #"{"format":1,"currentVersion":"v1.4.0","items":["# + rows.joined(separator: ",") + "]}"
        let reading = try WorkSourceAdapter.parse(output).get()
        #expect(reading.refused.isEmpty, "acceptance never refuses a row: \(reading.refused)")
        let items = Dictionary(uniqueKeysWithValues: reading.items.map { ($0.id, $0) })
        #expect(items["both"]?.acceptance == [.accept, .return] && items["both"]?.acceptanceWarning == nil)
        #expect(items["return-only"]?.acceptance == [.return])
        for id in ["missing", "null", "empty"] {
            #expect(items[id]?.acceptance == [] && items[id]?.acceptanceWarning == nil, "\(id)")
        }
        for id in ["text", "numbers"] {
            #expect(items[id]?.acceptance == [] && items[id]?.acceptanceWarning == .malformedAcceptance, "\(id)")
        }
        #expect(items["unknown"]?.acceptance == [.accept] && items["unknown"]?.acceptanceWarning == .unknownDisposition)

        // A replayed snapshot keeps the policy and the reason part of it was dropped.
        let replayed = try JSONDecoder().decode(QueueItem.self, from: JSONEncoder().encode(try #require(items["unknown"])))
        #expect(replayed.acceptance == [.accept] && replayed.acceptanceWarning == .unknownDisposition)
        let plain = try JSONDecoder().decode(QueueItem.self, from: JSONEncoder().encode(try #require(items["missing"])))
        #expect(plain.acceptance.isEmpty && plain.acceptanceWarning == nil)
        #expect(QueueItem(id: "x", title: "x", repository: alpha, itemClass: .slice, version: "v1", lane: "L",
                          landing: "origin/master", skill: "s", acceptance: [.return, .return]).acceptance == [.return])
    }

    // MARK: Evidence before a disposition

    @Test func aBuiltResultShowsBranchEvidenceDependencyAndOnlyItsPolicysDispositions() async throws {
        let bench = try ReviewBench()
        defer { bench.close() }
        try await bench.seed()
        let state = try await bench.state()
        let model = InboxViewModel(inbox: state, queue: bench.queue)

        let built = try #require(state.entries.first { $0.id == preview })
        #expect(built.branch == "slice/alpha/S-41" && built.attempt == "exec-alpha/S-41")
        #expect(built.lastOutput == "18 tests passed")
        #expect(built.snapshotDiff?.contains("ResultsPreview.swift") == true)
        #expect(built.acceptance == [.accept, .return] && built.builtDependencies.isEmpty)
        #expect(model.actions(built) == [.acceptResult, .returnResult])
        let review = try #require(model.review(built))
        #expect(!review.keptWithOwner && !review.acceptanceBlocked && review.allowed == [.accept, .return])

        // Stacked on the built S-41: its landing would be refused, so only return is offered.
        let held = try #require(state.entries.first { $0.id == stacked })
        #expect(held.builtDependencies == ["alpha/S-41"])
        #expect(model.actions(held) == [.returnResult])
        #expect(model.review(held)?.acceptanceBlocked == true && model.review(held)?.dependencies == ["alpha/S-41"])

        // No policy: the repository owner reviews it and nothing is offered.
        let owner = try #require(state.entries.first { $0.id == ownerKept })
        #expect(owner.acceptance.isEmpty && model.actions(owner).isEmpty && model.review(owner)?.keptWithOwner == true)
        let onlyReturn = try #require(state.entries.first { $0.id == returnOnly })
        #expect(model.actions(onlyReturn) == [.returnResult])

        // A merge-bound result carries its pull request and branch and offers nothing here.
        let awaiting = try #require(state.entries.first { $0.id == merge })
        #expect(awaiting.pullRequest == 212 && awaiting.branch == "slice/alpha/S-77" && awaiting.acceptance.isEmpty)
        #expect(model.actions(awaiting).isEmpty)
        #expect(model.review(awaiting)?.pullRequest == 212 && model.review(awaiting)?.waitsForMerge == true)
        #expect(model.review(awaiting)?.allowed == [] && model.review(awaiting)?.keptWithOwner == false)
        #expect(model.review(try #require(state.entries.first { $0.id == tierFailure })) == nil)

        // The snapshot carries all of it to a window that reads it later.
        let decoded = try JSONDecoder().decode(InboxItem.self, from: JSONEncoder().encode(held))
        #expect(decoded == held)
    }

    @Test func refusalOrMissingAuthorityLeavesTheRequestOpen() async throws {
        let bench = try ReviewBench()
        defer { bench.close() }
        try await bench.seed()
        let logged = try await bench.store.decisions().count

        await #expect(throws: InboxActionError.notAllowedByPolicy) { try await bench.perform(.acceptResult, ownerKept) }
        await #expect(throws: InboxActionError.notAllowedByPolicy) {
            try await bench.perform(.returnResult("Wrong ledger"), ownerKept)
        }
        await #expect(throws: InboxActionError.notAllowedByPolicy) { try await bench.perform(.acceptResult, returnOnly) }
        await #expect(throws: InboxActionError.acceptanceBlocked(["alpha/S-41"])) {
            try await bench.perform(.acceptResult, stacked)
        }
        await #expect(throws: InboxActionError.missingReturnReason) { try await bench.perform(.returnResult("  "), preview) }
        // A merge-bound result and a built result offer nothing else.
        await #expect(throws: InboxActionError.notOffered) { try await bench.perform(.acceptResult, merge) }
        await #expect(throws: InboxActionError.notOffered) { try await bench.perform(.requeue, preview) }
        await #expect(throws: InboxActionError.staleEntry) { try await bench.perform(.acceptResult, "item:alpha/S-99") }

        let after = try await bench.state()
        for id in [ownerKept, returnOnly, stacked, preview, merge] {
            #expect(after.entries.contains { $0.id == id }, "\(id) stays open")
        }
        #expect(try await bench.store.latestOutcome(item: "beta/S-50")?.step == .heldForAcceptance)
        #expect(try await bench.store.decisions().count == logged)
        #expect(InboxActionError.acceptanceBlocked(["alpha/S-41"]).description.contains("alpha/S-41"))
        for error in [InboxActionError.notAllowedByPolicy, .missingReturnReason, .sameTier] {
            #expect(!error.description.isEmpty)
        }
    }

    @Test func acceptingSendsTheBuiltResultToLandOnceAndReleasesItsDependent() async throws {
        let bench = try ReviewBench()
        defer { bench.close() }
        try await bench.seed()
        bench.clock.advance(by: 60)
        try await bench.perform(.acceptResult, preview)

        let accepted = try #require(try await bench.store.latestOutcome(item: "alpha/S-41"))
        #expect(accepted.step == .requeued && accepted.outcome == .built)
        #expect(accepted.reason == "accepted by the person at the Mac; the next worker lands its branch")
        #expect(accepted.branch == "slice/alpha/S-41" && accepted.execution == "exec-alpha/S-41")
        #expect(accepted.repository == alpha)
        // The loop takes it again, on its branch.
        #expect(UnattendedRun.retries(step: accepted.step, outcome: accepted.outcome))
        let logged = try #require(try await bench.store.decisions().last)
        #expect(logged.item == "alpha/S-41" && logged.kind == .outcome && logged.reason == accepted.reason)

        // Accepted once: the request has gone, and a second tap is refused, changing nothing.
        let state = try await bench.state()
        #expect(!state.entries.contains { $0.id == preview })
        await #expect(throws: InboxActionError.staleEntry) { try await bench.perform(.acceptResult, preview) }
        #expect(try await bench.store.outcomes(item: "alpha/S-41").count == 2)

        // Its dependent no longer waits on a built result and can be accepted in turn.
        let released = try #require(state.entries.first { $0.id == stacked })
        #expect(released.builtDependencies.isEmpty)
        #expect(InboxViewModel(inbox: state).actions(released) == [.acceptResult, .returnResult])
    }

    @Test func returningNeedsAReasonAndSendsTheItemBackForAnotherAttempt() async throws {
        let bench = try ReviewBench()
        defer { bench.close() }
        try await bench.seed()
        try await bench.perform(.returnResult("  The sort ignores ties.  "), returnOnly)

        let returned = try #require(try await bench.store.latestOutcome(item: "alpha/S-60"))
        #expect(returned.step == .requeued && returned.reason == "returned by the person at the Mac: The sort ignores ties.")
        #expect(UnattendedRun.retries(step: returned.step, outcome: returned.outcome))
        #expect(!(try await bench.state()).entries.contains { $0.id == returnOnly })
        await #expect(throws: InboxActionError.staleEntry) {
            try await bench.perform(.returnResult("Again"), returnOnly)
        }
    }

    @Test func aLaterAttemptReplacesTheRequestAndOnlyItIsActedOn() async throws {
        let bench = try ReviewBench()
        defer { bench.close() }
        try await bench.seed()
        // A later attempt of the item finished while the request was open: the request now names
        // that execution, and accepting acts on it, never on the earlier attempt.
        var later = bench.built("alpha/S-41", repository: alpha, minute: 20)
        later.execution = "exec-later"
        try await bench.store.recordOutcomes([later])
        #expect(try await bench.entry(preview).attempt == "exec-later")
        try await bench.perform(.acceptResult, preview)
        let accepted = try #require(try await bench.store.latestOutcome(item: "alpha/S-41"))
        #expect(accepted.step == .requeued && accepted.execution == "exec-later")
        // A park written after a built result replaces it: nothing is left to accept.
        try await bench.store.park(ParkedItem(item: "alpha/S-60", reason: "repetition", detail: "Same call",
                                              parkedAt: bench.date(40)))
        #expect(try await bench.entry(returnOnly).kind == .runawayStop)
        await #expect(throws: InboxActionError.notOffered) { try await bench.perform(.returnResult("x"), returnOnly) }
    }

    // MARK: Merges and tiers

    @Test func aMergeLinkOpensResultsAndWaitsForTheForgesConfirmation() async throws {
        let bench = try ReviewBench()
        defer { bench.close() }
        try await bench.seed()
        let entry = try await bench.entry(merge)
        #expect(entry.target.surface == .result && entry.target.attempt == "exec-alpha/S-77")
        #expect(InboxItem.Kind.built.surface == .result && InboxItem.Kind.awaitingMerge.surface == .result)

        // Opening it shows the attempt in Projects → Results and resolves nothing.
        let navigation = Navigation()
        navigation.open(entry.target)
        #expect(navigation.view == Navigation.projects && navigation.showsResults)
        #expect(navigation.item == Navigation.resultKey("exec-alpha/S-77") && navigation.request == merge)
        #expect(try await bench.state().entries.contains { $0.id == merge })

        // Only the follower's confirmation of the merge removes it.
        let waiting = try #require(try await bench.store.latestOutcome(item: "alpha/S-77"))
        var merged = waiting
        merged.step = .closed
        merged.reason = "pull request #212 merged and its merge commit is on origin/master"
        merged.at = bench.date(30)
        try await bench.store.recordOutcomes([merged], replacing: [waiting])
        let after = try await bench.state()
        #expect(!after.entries.contains { $0.id == merge })
        #expect(after.entries.contains { $0.id == preview })
    }

    @Test func aTierFailureOffersOnlyAnotherTierRetryOrDrop() async throws {
        let bench = try ReviewBench()
        defer { bench.close() }
        try await bench.seed()
        let state = try await bench.state()
        let model = InboxViewModel(inbox: state, queue: bench.queue)
        let failure = try #require(state.entries.first { $0.id == tierFailure })
        #expect(model.actions(failure) == [.requeue, .retier, .drop])
        #expect(model.retierChoices(failure) == [1, 2])
        #expect(model.retierChoices(InboxItem(id: "item:x", kind: .tierFailure, subject: "x", reason: "r")) == [1, 2, 3])

        await #expect(throws: InboxActionError.sameTier) { try await bench.perform(.retier(3), tierFailure) }
        await #expect(throws: InboxActionError.notOffered) { try await bench.perform(.acceptResult, tierFailure) }
        try await bench.perform(.retier(2), tierFailure)
        #expect(try await bench.store.itemOverride(item: "beta/S-61", repository: beta).tier == 2)
        // Now at tier 2, that is the tier it cannot move to.
        await #expect(throws: InboxActionError.sameTier) { try await bench.perform(.retier(2), tierFailure) }
    }

    // MARK: Improvements

    @Test func aCandidateIsFiledOnceOrDroppedWithAReasonAndFiledWorkOpensInProjects() async throws {
        let bench = try ReviewBench()
        defer { bench.close() }
        try await bench.seed()
        let candidate = try #require(try await bench.state().entries.first { $0.kind == .improvementCandidate })
        #expect(candidate.lastOutput?.contains("Picked silently") == true && candidate.sightingCount == 1)
        #expect(InboxViewModel(inbox: try await bench.state()).actions(candidate) == [.accept, .dropCandidate])
        await #expect(throws: InboxActionError.missingDropReason) {
            try await bench.perform(.dropCandidate("  "), candidate.id)
        }

        try await bench.perform(.acceptCandidate, candidate.id)
        await #expect(throws: InboxActionError.staleEntry) { try await bench.perform(.acceptCandidate, candidate.id) }
        #expect(bench.filing.count == 1)
        #expect(try await bench.store.filedImprovements().map(\.rowID) == ["S-200"])

        // The filed row is followed from the Inbox into Projects.
        var queue = bench.queue
        queue.items.append(QueueItem(
            id: "alpha/S-200", title: "Name the account", repository: alpha, itemClass: .chore, version: "v1.4.0",
            lane: "LOOP", landing: "origin/master", skill: "fix-issue", displayID: "S-200"))
        let improvements = try await EffectCheck(store: bench.store, clock: bench.clock).state()
        let model = InboxViewModel(inbox: try await bench.state(), queue: queue, improvements: improvements)
        let filed = try #require(model.filed.first)
        #expect(filed.row == "S-200" && filed.item == "alpha/S-200" && filed.project == alpha)
        #expect(filed.title == "Name the account")
        let navigation = Navigation()
        navigation.reveal(filed.item, in: filed.project)
        #expect(navigation.view == Navigation.projects && navigation.item == "alpha/S-200")
        // A row the queue no longer lists still opens by its id.
        #expect(InboxViewModel(inbox: InboxState(), improvements: improvements).filed.first?.item == "S-200")
    }

    // Its answers go through the main actor, which a capture drawing in a parallel suite can hold
    // for minutes on a loaded machine. The limit only stops a request that never comes (B-34).
    @Test(.timeLimit(.minutes(5))) func aSecondTapWhileFilingOrDecidingSendsNothing() async throws {
        let connection = HeldConnection()
        let client = ServiceClient(connector: connection)
        let inbox = ServiceInboxActions(client: client) {}
        let candidate = "improvement:2026-12-18T09:00:00Z:picker"

        let filing = Task { try await inbox.handler(.acceptCandidate, candidate) }
        try await connection.waitUntilHolding(1)
        #expect(try await inbox.handler(.acceptCandidate, candidate) == .filing)
        let accepting = Task { try await inbox.handler(.acceptResult, preview) }
        try await connection.waitUntilHolding(2)
        #expect(try await inbox.handler(.returnResult("No"), preview) == .answering)
        #expect(connection.sent.count == 2)
        connection.letGo()
        _ = try await filing.value
        _ = try await accepting.value

        // Item actions are not claimed: each tap reaches the service, which decides it.
        for action in [InboxAction.requeue, .retier(1), .drop, .dropCandidate("x"), .discuss("x"), .stopDiscussion] {
            #expect(ServiceInboxActions.claim(action, entryID: preview, client: client) == nil)
        }
    }

    @Test(.timeLimit(.minutes(5))) func aWaitForARequestThatNeverComesEndsWhenItsTestIsCancelled() async {
        let connection = HeldConnection()
        let waiting = Task { try await connection.waitUntilHolding(1) }
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
    }

    // MARK: Results link back

    @Test func theFixtureRoutesBuiltAndMergeBoundRequestsToTheirAttemptsInResults() throws {
        let snapshot = try fixture()
        let model = InboxViewModel(snapshot: snapshot)
        for (id, execution) in [(preview, "241"), (merge, "277"), (ownerKept, "450")] {
            let entry = try #require(model.entries.first { $0.id == id })
            let navigation = Navigation()
            navigation.open(model.target(entry))
            #expect(navigation.view == Navigation.projects && navigation.showsResults, "\(id)")
            #expect(navigation.item == Navigation.resultKey("00000000-0000-4000-8000-000000000\(execution)"))
        }
        // The built attempt's own page leads back to its acceptance in the Inbox.
        let detail = try #require(ResultDetailModel(
            snapshot: snapshot, selection: Navigation.resultKey("00000000-0000-4000-8000-000000000241")))
        #expect(detail.destination == .inboxAcceptance && detail.primary == .inbox)
        let navigation = Navigation()
        navigation.open(request: "item:\(try #require(detail.item))")
        #expect(navigation.view == Navigation.inbox && navigation.item == preview)

        // The fixture's filed improvement names the project's number; it opens the queue row.
        #expect(model.filed.map(\.item) == ["alpha/S-200"])
        #expect(model.retierChoices(try #require(model.entries.first { $0.id == tierFailure })) == [1, 2])
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func reviewWordsAndCountsReadInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let locale = Locale(identifier: language)
        for counted in [
            [0, 1, 2].map { ReviewStrings.waits($0, bundle: bundle, locale: locale) },
            [0, 1, 2].map { ReviewStrings.filed($0, bundle: bundle, locale: locale) },
        ] {
            #expect(counted.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") })
            #expect(!counted[0].contains("0"))
            #expect(counted[1].contains("1") && counted[2].contains("2"))
            #expect(Set(counted).count == 3)
            if language != "ja" {
                #expect(counted[1].replacingOccurrences(of: "1", with: "2") != counted[2])
            }
        }
        let keys = ["branch", "noBranch", "blocked", "owner", "accept", "return", "returnReason", "returnSend",
                    "sending", "mergeWait", "disposition.accept", "disposition.return"]
        let words = keys.map { ReviewStrings.text("workspace.acceptance.\($0)", bundle: bundle) }
            + [ReviewStrings.text("workspace.filed.open", bundle: bundle)]
        #expect(words.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") && !$0.hasSuffix("…") })
        #expect(Set(words).count == words.count)
        let allowed = ReviewStrings.allowed([.accept, .return], bundle: bundle)
        #expect(allowed.contains(words[10]) && allowed.contains(words[11]))
        #expect(ReviewStrings.pullRequest(212, bundle: bundle).contains("212"))
        let work = FiledWork(row: "S-200", item: "alpha/S-200", project: alpha, title: nil,
                             filedAt: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(ReviewStrings.filedAt(work, bundle: bundle, locale: locale).contains(alpha))
        #expect(ReviewStrings.openSpoken(work, bundle: bundle).contains("S-200"))
    }

    // MARK: Captures

    @Test func everyDesignedStateDraws() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-146-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let views = ViewCatalog.names.filter { $0 == "workspace-146" || $0.hasPrefix("workspace-146-") }
        #expect(views.count == 10)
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

/// A connection to the service that holds each request until it is let go, so a test can tap
/// again while an action is still on its way.
private final class HeldConnection: ServiceConnector, ServiceConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [ServiceRequest] = []
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private struct Holder {
        let id: UUID
        let count: Int
        let continuation: CheckedContinuation<Void, any Error>
    }
    private var holders: [Holder] = []

    var sent: [ServiceRequest] { lock.withLock { requests } }
    var held: Int { lock.withLock { waiting.count } }

    func connect() async throws -> any ServiceConnection { self }

    func send(_ request: Data) async throws -> Data {
        let decoded = try ServiceWire.decode(ServiceRequest.self, from: request)
        await withCheckedContinuation { continuation in
            let reached: [Holder] = lock.withLock {
                requests.append(decoded)
                waiting.append(continuation)
                let reached = holders.filter { $0.count <= waiting.count }
                holders.removeAll { $0.count <= waiting.count }
                return reached
            }
            reached.forEach { $0.continuation.resume() }
        }
        return try ServiceWire.encode(ServiceResponse.inboxAction(InboxActionAnswer()))
    }

    func letGo() {
        let continuations = lock.withLock {
            defer { waiting = [] }
            return waiting
        }
        continuations.forEach { $0.resume() }
    }

    func invalidate() {}

    /// Returns once `count` requests are held. It waits on the requests themselves rather than
    /// a number of polls: a busy machine only delays it, and a cancelled test ends it (B-34).
    func waitUntilHolding(_ count: Int) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let now: Bool = lock.withLock {
                    if waiting.count >= count || Task.isCancelled { return true }
                    holders.append(Holder(id: id, count: count, continuation: continuation))
                    return false
                }
                guard now else { return }
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    continuation.resume()
                }
            }
        } onCancel: {
            let cancelled: Holder? = lock.withLock {
                guard let index = holders.firstIndex(where: { $0.id == id }) else { return nil }
                return holders.remove(at: index)
            }
            cancelled?.continuation.resume(throwing: CancellationError())
        }
        try #require(held == count)
    }
}
