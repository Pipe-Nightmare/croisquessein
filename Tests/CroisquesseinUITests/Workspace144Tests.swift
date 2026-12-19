import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let answerState = Repository.fixture("state/workspace-144.json")
private let alpha = "example/alpha"
private let beta = "example/beta"
private let d70 = "decision:example/alpha:D-70"
private let betaD70 = "decision:example/beta:D-70"
private let d04 = "decision:example/beta:D-04"
private let toolTemplate = "fixture-decision-resolve {repository} {decision} {ruling}"

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// The decisions command's output, read by the real adapter: alpha's D-70 with three options and
/// a recommendation, beta's own D-70 under the same id, and beta's legacy D-04.
private let owedDecisions = [
    """
    {
      "id": "D-70", "title": "Choose how long receipts are kept", "repository": "example/alpha",
      "citedBy": ["alpha/S-141", "alpha/S-143", "alpha/S-141"],
      "context": "The store grows by about 40 MB a week.",
      "options": [
        { "id": "keep-90", "title": "Keep 90 days" },
        { "id": "keep-30", "title": "Keep 30 days" },
        { "id": "keep-all", "title": "Keep everything" }
      ],
      "recommended": "keep-30", "rationale": "Reviews read receipts under three weeks old."
    }
    """,
    #"{ "id": "D-70", "title": "Beta's own retention", "repository": "example/beta", "citedBy": ["beta/B-30"] }"#,
    #"{ "id": "D-04", "title": "Which licence does beta take?", "repository": "example/beta", "citedBy": ["beta/B-26"] }"#,
]

private func decisionsOutput(_ rows: [String]) -> String {
    #"{ "format": 1, "decisions": ["# + rows.joined(separator: ",\n") + "] }"
}

/// The isolated harness of WORKSPACE.md for answers: a real store in its own folder, the Inbox
/// over it, and a fixture decision tool whose ending each submission chooses.
private final class AnswerBench: @unchecked Sendable {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-144-\(UUID())")
    let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
    let settings = WorkSourceSettings(decisionToolCommand: toolTemplate)
    private(set) var store: Store
    private let lock = NSLock()
    private var ending: FakeProcessRunner.Script.Ending = .exits(ProcessExit(.exited(0)))
    private(set) lazy var runner = FakeProcessRunner { [unowned self] _ in
        self.lock.withLock { .init(ending: self.ending) }
    }

    init() throws {
        store = try Store(folder: folder)
    }

    func close() { try? FileManager.default.removeItem(at: folder) }

    /// The actions as the service makes them, over the current store.
    var actions: InboxActions {
        InboxActions(
            inbox: Inbox(store: store, git: Git(runner: FakeProcessRunner { _ in .init() }, environment: [:])),
            tool: DecisionToolAdapter(command: WorkSourceCommand(runner: runner, clock: clock, home: folder)),
            clock: clock)
    }

    /// How the next run of the decision tool ends.
    func toolEnds(_ ending: FakeProcessRunner.Script.Ending) {
        lock.withLock { self.ending = ending }
    }

    /// The rulings the decision tool was run with, oldest first.
    var rulings: [String] { runner.requests.compactMap(\.arguments.last) }

    /// A read of `rows` through the real adapter, taken now, or `readAt`.
    func read(_ rows: [String], at readAt: Date? = nil) throws -> QueueState {
        let reading = try DecisionsAdapter.parse(decisionsOutput(rows)).get()
        return QueueState(decisions: reading.decisions, refusedDecisions: reading.refused,
                          decisionsRead: CommandRead(isSet: true, readAt: readAt ?? clock.now))
    }

    /// Closes the store and opens the same file again: what a restart of the service does.
    func restart() async throws {
        await store.close()
        store = try Store(folder: folder)
    }

    func snapshot(_ queue: QueueState) async throws -> CroisquesseinSnapshot {
        var snapshot = CroisquesseinSnapshot(inbox: try await actions.state(queue: queue))
        snapshot.queue = queue
        return snapshot
    }
}

/// A connection to the service that holds each request until it is let go, so a test can tap
/// again while a ruling is still on its way.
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
        return try ServiceWire.encode(ServiceResponse.inboxAction(InboxActionAnswer(status: .waitingForDecisionSource)))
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

/// The in-process service's connection, losing its first reply to an inbox action after the
/// service has acted on it, as a connection that drops mid-reply does.
private final class LosingFirstReply: ServiceConnector, @unchecked Sendable {
    private let inner: InProcessServiceConnector
    private let lock = NSLock()
    private var seen = 0

    init(_ inner: InProcessServiceConnector) { self.inner = inner }

    /// How many inbox actions reached the service; only the first one's reply was lost.
    var inboxActions: Int { lock.withLock { seen } }

    func connect() async throws -> any ServiceConnection {
        Connection(inner: try await inner.connect(), owner: self)
    }

    fileprivate func loseOnce() -> Bool {
        lock.withLock {
            defer { seen += 1 }
            return seen == 0
        }
    }

    private struct Connection: ServiceConnection {
        let inner: any ServiceConnection
        let owner: LosingFirstReply

        func send(_ request: Data) async throws -> Data {
            let answer = try await inner.send(request)
            guard case .inboxAction = try ServiceWire.decode(ServiceRequest.self, from: request),
                  owner.loseOnce() else { return answer }
            return Data()
        }

        func invalidate() { inner.invalidate() }
    }
}

@MainActor @Suite(.serialized) struct Workspace144Tests {
    // MARK: Submitting

    @Test func aChoiceOrAWrittenAnswerFromEitherSurfaceIsSentOnce() async throws {
        let bench = try AnswerBench()
        defer { bench.close() }
        let queue = try bench.read(owedDecisions)
        let snapshot = try await bench.snapshot(queue)

        // Inbox and Decisions offer the same choices, the recommendation first.
        let entry = try #require(snapshot.inbox.entries.first { $0.id == d70 })
        let fromInbox = try #require(InboxViewModel(snapshot: snapshot).question(entry))
        let fromDecisions = try #require(DecisionsViewModel(snapshot: snapshot).question(d70))
        #expect(fromInbox.choices.map(\.id) == ["keep-30", "keep-90", "keep-all"])
        #expect(fromDecisions.choices.map(\.id) == fromInbox.choices.map(\.id))
        let chosen = fromDecisions.choices[1]
        let ruling = QuestionModel.ruling(choosing: chosen)
        #expect(ruling == "Keep 90 days")
        #expect(try #require(DecisionsViewModel(snapshot: snapshot).question(d04)).choices.isEmpty)

        // Both surfaces send at once: one claim, one run of the decision tool.
        let surfaces = [bench.actions, bench.actions]
        let sent = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
            for actions in surfaces {
                group.addTask {
                    do {
                        try await actions.perform(.answer(ruling), entryID: d70, queue: queue, settings: bench.settings)
                        return true
                    } catch {
                        #expect(error as? InboxActionError == .alreadySubmitted)
                        return false
                    }
                }
            }
            var sent = 0
            for await result in group where result { sent += 1 }
            return sent
        }
        #expect(sent == 1)
        #expect(bench.rulings == ["Keep 90 days"])

        // A written answer to a question with no options goes to the same writer.
        let status = try await bench.actions.perform(
            .answer("MIT, as the other example projects."), entryID: d04, queue: queue, settings: bench.settings)
        #expect(status == .waitingForDecisionSource)
        #expect(bench.rulings == ["Keep 90 days", "MIT, as the other example projects."])

        // Success at the writer is not an answer: both stay open, awaiting their source.
        let after = try await bench.actions.state(queue: queue)
        #expect(after.entries.map(\.id).contains(d70) && after.entries.map(\.id).contains(d04))
        #expect(after.actionStatus[d70] == .waitingForDecisionSource)
        #expect(after.answered.isEmpty)
    }

    // Its answers go through the main actor, which a capture drawing in a parallel suite can hold
    // for minutes on a loaded machine. The limit only stops a request that never comes (B-34).
    @Test(.timeLimit(.minutes(5))) func duplicateTapsWhileARulingIsSendingMakeOneRequest() async throws {
        let connection = HeldConnection()
        let client = ServiceClient(connector: connection)
        // The window makes a new value for each read; the Inbox and Decisions each hold one.
        let inbox = ServiceInboxActions(client: client) {}
        let decisions = ServiceInboxActions(client: client) {}

        let first = Task { try await inbox.handler(.answer("Keep 30 days"), d70) }
        try await connection.waitUntilHolding(1)
        #expect(try await inbox.handler(.answer("Keep 30 days"), d70) == .answering)
        #expect(try await decisions.handler(.answer("Keep 90 days"), d70) == .answering)
        #expect(connection.sent.count == 1)

        // Another request is not held back by it.
        let other = Task { try await decisions.handler(.answer("MIT"), d04) }
        try await connection.waitUntilHolding(2)
        connection.letGo()
        #expect(try await first.value == .waitingForDecisionSource)
        #expect(try await other.value == .waitingForDecisionSource)

        // Once the first has its answer, a tap reaches the service again, which decides it.
        let later = Task { try await decisions.handler(.answer("Keep 30 days"), d70) }
        try await connection.waitUntilHolding(1)
        connection.letGo()
        #expect(try await later.value == .waitingForDecisionSource)
        #expect(connection.sent.count == 3)
    }

    // MARK: Waiting for the source

    @Test func noAnswerWithoutAFreshConfirmingReadThroughRefusalLostReplyAndStaleReads() async throws {
        let bench = try AnswerBench()
        defer { bench.close() }
        let queue = try bench.read(owedDecisions)
        let withoutAlpha = Array(owedDecisions.dropFirst())

        // The writer refuses: the question stays open and nothing is answered, even once the
        // source stops listing it for another reason.
        bench.toolEnds(.exits(ProcessExit(.exited(7))))
        await #expect(throws: InboxActionError.self) {
            try await bench.actions.perform(.answer("Keep 30 days"), entryID: d70, queue: queue, settings: bench.settings)
        }
        let refused = try await bench.actions.state(queue: queue)
        #expect(refused.entries.map(\.id).contains(d70) && refused.actionStatus[d70] == nil)
        bench.clock.advance(by: .seconds(60))
        #expect(try await bench.actions.state(queue: try bench.read(withoutAlpha)).answered.isEmpty)

        // The writer's reply is lost: unconfirmed, still open, and not sent twice.
        bench.toolEnds(.hangs)
        let actions = bench.actions
        let sending = Task {
            try await actions.perform(.answer("Keep 30 days"), entryID: d70, queue: queue, settings: bench.settings)
        }
        await bench.clock.waitForSleepers()
        #expect(try await bench.actions.state(queue: queue).actionStatus[d70] == .answering)
        bench.clock.advance(by: WorkSourceCommand.timeLimit)
        await #expect(throws: InboxActionError.self) { try await sending.value }
        let lost = try await bench.actions.state(queue: queue)
        #expect(lost.actionStatus[d70] == .uncertain("timed out") && lost.answered.isEmpty)
        await #expect(throws: InboxActionError.alreadySubmitted) {
            try await bench.actions.perform(.answer("Keep 30 days"), entryID: d70, queue: queue, settings: bench.settings)
        }
        #expect(bench.rulings == ["Keep 30 days", "Keep 30 days"])

        // Reads that cannot confirm it: one older than the ruling, a failed one and one with a
        // row it could not read. Each keeps the request and records no answer.
        var stale = try bench.read(withoutAlpha, at: bench.clock.now.addingTimeInterval(-1))
        #expect(try await bench.actions.state(queue: stale).entries.map(\.id).contains(d70))
        stale = try bench.read(withoutAlpha)
        stale.decisionsRead.failure = CommandFailure(at: bench.clock.now, problem: .timedOut)
        #expect(try await bench.actions.state(queue: stale).entries.map(\.id).contains(d70))
        stale = try bench.read(withoutAlpha)
        stale.refusedDecisions = [Refusal(index: 0, id: nil, reason: "unreadable row")]
        let unread = try await bench.actions.state(queue: stale)
        #expect(unread.entries.map(\.id).contains(d70) && unread.answered.isEmpty)

        // A fresh read that omits it confirms it.
        let confirmed = try await bench.actions.state(queue: try bench.read(withoutAlpha))
        #expect(!confirmed.entries.map(\.id).contains(d70))
        #expect(confirmed.answered.map(\.entry.id) == [d70])
    }

    @Test func aLostServiceReplyIsRetriedOnceAndLeavesTheQuestionOpen() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-144-\(UUID())")
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-144-home-\(UUID())")
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: home)
        }
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let queueJSON = try String(contentsOf: Repository.fixture("queues/empty.json"), encoding: .utf8)
        let decisionsJSON = decisionsOutput(owedDecisions).replacingOccurrences(of: "\n", with: " ")
        let runner = FakeProcessRunner { request in
            switch (request.executable.lastPathComponent, request.arguments) {
            case ("sh", ["-c", "fixture-queue"]): .exits(0, lines: [queueJSON])
            case ("sh", ["-c", "fixture-decisions"]): .exits(0, lines: [decisionsJSON])
            case ("sh", let arguments) where arguments.count > 2 && arguments[1].hasPrefix("fixture-decision-resolve"):
                .exits(0)
            default: .exits(127)
            }
        }
        let service = RunService(folder: folder, clock: clock, home: home, processRunner: runner, keepAwake: { {} })
        let connector = LosingFirstReply(InProcessServiceConnector(service: service))
        let client = ServiceClient(connector: connector)
        try await client.send(.setWorkSourceSettings(WorkSourceSettings(
            queueCommand: "fixture-queue", decisionsCommand: "fixture-decisions", decisionToolCommand: toolTemplate)))
        await service.start()
        await service.liveState().settled()

        let window = MainWindowModel(client: client, clock: clock)
        await window.reload()
        #expect(window.snapshot.inbox.entries.contains { $0.id == d70 })
        let actions = try #require(window.inboxActions)

        // The reply is lost after the service sent the ruling; the client asks again under the
        // same request, and the service answers from the first run.
        #expect(try await actions.handler(.answer("Keep 30 days"), d70) == .waitingForDecisionSource)
        #expect(connector.inboxActions == 2)
        let tool = runner.requests.filter { $0.arguments.count > 2 && $0.arguments[1].hasPrefix("fixture-decision-resolve") }
        #expect(tool.map { $0.arguments.last } == ["Keep 30 days"])
        #expect(window.snapshot.inbox.entries.contains { $0.id == d70 })
        #expect(window.snapshot.inbox.actionStatus[d70] == .waitingForDecisionSource)
        #expect(window.snapshot.inbox.answered.isEmpty)
        await service.stop()
    }

    // MARK: Answered

    @Test func aFreshConfirmingSourceAnswersJustThatProjectsRequestAndItSurvivesARestart() async throws {
        let bench = try AnswerBench()
        defer { bench.close() }
        let queue = try bench.read(owedDecisions)
        try await bench.actions.perform(.answer("Keep 90 days"), entryID: d70, queue: queue, settings: bench.settings)
        let answeredAt = bench.clock.now

        // Beta's D-70 shares the id and is still listed; only alpha's leaves.
        bench.clock.advance(by: .seconds(90))
        let confirming = try bench.read(Array(owedDecisions.dropFirst()))
        let state = try await bench.actions.state(queue: confirming)
        #expect(!state.entries.map(\.id).contains(d70))
        #expect(state.entries.map(\.id).contains(betaD70) && state.actionStatus[betaD70] == nil)
        let answer = try #require(state.answered.first)
        #expect(state.answered.count == 1)
        #expect(answer.entry.id == d70 && answer.decision == "D-70" && answer.project == alpha)
        #expect(answer.ruling == "Keep 90 days" && answer.choice == "keep-90" && !answer.choseRecommendation)
        #expect(answer.chosen?.title == "Keep 90 days")
        #expect(answer.resumes == ["alpha/S-141", "alpha/S-143"])
        #expect(answer.question?.context == "The store grows by about 40 MB a week.")
        #expect(answer.answeredAt == answeredAt && answer.confirmedAt == bench.clock.now)

        // After a restart, and once the request is long gone from every read, it is still there.
        try await bench.restart()
        bench.clock.advance(by: .seconds(3_600))
        let later = try bench.read([owedDecisions[2]])
        let snapshot = try await bench.snapshot(later)
        #expect(snapshot.inbox.answered == [answer])
        let reread = try CroisquesseinSnapshot.decode(from: try ServiceWire.encode(snapshot))
        #expect(reread.inbox.answered == [answer])

        // Decisions opens it on its Answered list, and each resumed item links to its row.
        let decisions = DecisionsViewModel(snapshot: snapshot)
        #expect(decisions.question(d70) == nil && decisions.count == 1)
        #expect(decisions.answer(answer.id) == answer && decisions.showsAnswered(item: answer.id))
        #expect(!decisions.showsAnswered(item: d04) && !decisions.showsAnswered(item: nil))
        #expect(decisions.answeredProjects.map(\.project) == [alpha])
        let navigation = Navigation()
        navigation.reveal(answer.resumes[1], in: answer.project)
        #expect(navigation.view == Navigation.projects && navigation.item == "alpha/S-143")
    }

    @Test func aWrittenOrRecommendedRulingReadsBackFromTheFixture() throws {
        let snapshot = try CroisquesseinSnapshot.decode(from: Data(contentsOf: answerState))
        let decisions = DecisionsViewModel(snapshot: snapshot)
        #expect(decisions.answered.map(\.decision) == ["D-69", "D-03"])
        #expect(decisions.answeredProjects.map(\.project) == [alpha, beta])
        let chosen = try #require(decisions.answered.first)
        #expect(chosen.choseRecommendation && chosen.chosen?.id == "after-backup")
        #expect(chosen.resumes == ["alpha/S-138", "alpha/S-139"])
        let written = try #require(decisions.answered.last)
        #expect(written.chosen == nil && !written.choseRecommendation && written.resumes == ["beta/B-24"])

        // A choice is matched on the option's title, and a ruling that names none is written.
        let question = try #require(chosen.question)
        let matched = AnsweredQuestion(entry: chosen.entry, question: question, ruling: "  Start at any time ",
                                       answeredAt: chosen.answeredAt, confirmedAt: chosen.confirmedAt)
        #expect(matched.choice == "any-time" && !matched.choseRecommendation)
        let free = AnsweredQuestion(entry: chosen.entry, question: nil, ruling: "Start at any time",
                                    answeredAt: chosen.answeredAt, confirmedAt: chosen.confirmedAt)
        #expect(free.choice == nil && free.resumes.isEmpty && free.project == alpha)
        #expect(free.id != AnsweredQuestion(entry: chosen.entry, question: nil, ruling: "x",
                                            answeredAt: chosen.answeredAt.addingTimeInterval(60),
                                            confirmedAt: chosen.confirmedAt).id)
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func visibleAndSpokenLabelsReadInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let locale = Locale(identifier: language)
        func checkCounts(_ words: (Int) -> String) {
            let counts = [0, 1, 2].map(words)
            #expect(counts.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") })
            #expect(!counts[0].contains("0"))
            #expect(counts[1].contains("1") && counts[2].contains("2"))
            #expect(Set(counts).count == 3)
            if language != "ja" {
                #expect(counts[1].replacingOccurrences(of: "1", with: "2") != counts[2])
            }
        }
        checkCounts { QuestionStrings.answeredCount($0, bundle: bundle, locale: locale) }
        checkCounts { QuestionStrings.resumes($0, bundle: bundle, locale: locale) }

        let keys = [
            "workspace.decisions.tab.open", "workspace.decisions.tab.answered", "workspace.decisions.answered.empty",
            "workspace.decisions.answered.choose", "workspace.answer.write", "workspace.answered.ruling",
            "workspace.answered.written",
        ]
        let words = keys.map { QuestionStrings.text($0, bundle: bundle) }
        #expect(words.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") })
        #expect(Set(words).count == words.count)

        // The labels that carry a value name it and nothing is left unfilled.
        let snapshot = try CroisquesseinSnapshot.decode(from: Data(contentsOf: answerState))
        let answer = try #require(snapshot.inbox.answered.first)
        let option = try #require(answer.chosen)
        let filled = [
            QuestionStrings.choose(option, bundle: bundle),
            QuestionStrings.chose(option, recommended: false, bundle: bundle),
            QuestionStrings.chose(option, recommended: true, bundle: bundle),
        ]
        #expect(filled.allSatisfy { $0.contains(option.title) && $0 != option.title && !$0.contains("%") })
        #expect(Set(filled).count == 3)
        let confirmed = QuestionStrings.confirmed(answer, bundle: bundle, locale: locale)
        #expect(confirmed.contains(alpha) && !confirmed.contains("%") && !confirmed.hasPrefix("workspace."))
        let spoken = QuestionStrings.answeredSpoken(answer, bundle: bundle)
        #expect(spoken.contains("D-69") && spoken.contains(answer.ruling) && !spoken.contains("%"))
    }

    // MARK: Captures

    @Test func everyDesignedStateDraws() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-144-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        for view in [
            "workspace-144", "workspace-144-inbox", "workspace-144-chosen", "workspace-144-sending",
            "workspace-144-waiting", "workspace-144-unconfirmed", "workspace-144-refused", "workspace-144-answered",
            "workspace-144-answered-written", "workspace-144-answered-empty",
        ] {
            let result = Capture.run(arguments: [
                "--view", view, "--state", answerState.path, "--appearance", "dark", "--out", folder.path,
                "--size", "1180x1000",
            ])
            #expect(result.status == 0, "\(view): \(result.error)")
            #expect(result.written == folder.appendingPathComponent("\(view)-dark.png"))
        }
    }
}
