import AppKit
import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

/// S-194: every question says how it is resolved. recovery-194.json is workspace-145.json, with both
/// projects' D-04 and alpha's D-70, plus beta's D-08, whose options could not be read, and beta's D-09,
/// which the decisions source no longer lists, asked by B-26's stored attempt.
private let alphaD04 = "decision:example/alpha:D-04"
private let betaD04 = "decision:example/beta:D-04"
private let d70 = "decision:example/alpha:D-70"
private let d08 = "decision:example/beta:D-08"
private let d09 = "decision:example/beta:D-09"
private let b26Attempt = "00000000-0000-4000-8000-000000000194"

private func snapshot() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/recovery-194.json")))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private struct Missing: Error { let id: String }

/// The Inbox entry `id`, or a thrown failure naming it.
private func entry(_ id: String, in inbox: InboxViewModel) throws -> InboxItem {
    guard let entry = inbox.entries.first(where: { $0.id == id }) else { throw Missing(id: id) }
    return entry
}

/// `state` with `status` as the answer to `question`.
private func answering(_ question: String, _ status: InboxActionStatus, in state: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
    var shown = state
    let inbox = state.inbox
    shown.inbox = InboxState(entries: inbox.entries, actionStatus: [question: status], answered: inbox.answered,
                             discussions: inbox.discussions)
    return shown
}

/// A borderless window, so the page's frames are the window's, that still takes clicks.
private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// `DecisionsView` live in a real AppKit window, with an action handler that records what is sent.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let navigation: Navigation
    var sent: [(InboxAction, String)] = []
    let shell: NSWindow
    let host: NSHostingView<AnyView>

    init(_ state: CroisquesseinSnapshot, question: String, size: CGSize = CGSize(width: 1280, height: 1400)) {
        navigation = Navigation(view: Navigation.questions)
        navigation.open(question: question)
        host = NSHostingView(rootView: AnyView(EmptyView()))
        shell = KeyWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                          backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        show(state)
        shell.makeKeyAndOrderFront(nil)
        settle()
    }

    deinit { MainActor.assumeIsolated { shell.close() } }

    /// Draws `state` in the same view, as a refresh does.
    func show(_ state: CroisquesseinSnapshot) {
        let handler: InboxActionHandler = { [weak self] action, id in
            self?.sent.append((action, id))
            return nil
        }
        host.rootView = AnyView(
            DecisionsView(snapshot: state)
                .environment(\.navigation, navigation)
                .environment(\.layoutProbe, probe)
                .environment(\.inboxActionHandler, handler))
        settle()
    }

    func settle() {
        for _ in 0..<8 {
            shell.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            shell.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    func drawn(_ name: String) -> Bool { probe.shown.contains(name) && probe.frames[name] != nil }

    /// Clicks the middle of the part probed as `name`; false when it is not drawn.
    func click(_ name: String) -> Bool {
        guard drawn(name), let frame = probe.frames[name] else { return false }
        let point = NSPoint(x: frame.midX, y: host.bounds.height - frame.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: shell.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { return false }
            shell.sendEvent(event)
        }
        settle()
        return true
    }
}

/// An InboxActions over a fresh store whose decision tool never replies, as a lost reply leaves it.
private struct LostReply {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("recovery-194-\(UUID())")
    let clock = ManualClock()
    let runner = FakeProcessRunner { _ in .init(ending: .hangs) }
    let actions: InboxActions
    let settings = WorkSourceSettings(decisionToolCommand: "decision-resolve {repository} {decision} {ruling}")

    init() throws {
        actions = InboxActions(
            inbox: Inbox(store: try Store(folder: folder)),
            tool: DecisionToolAdapter(command: WorkSourceCommand(runner: runner, clock: clock, home: folder)),
            clock: clock)
    }

    func close() { try? FileManager.default.removeItem(at: folder) }

    /// A decisions read now listing D-04 for each of `repositories`, through the decisions adapter.
    func read(_ repositories: [String]) throws -> QueueState {
        let rows = repositories.map { #"{"id": "D-04", "title": "Which licence?", "repository": "\#($0)"}"# }
        let reading = try DecisionsAdapter.parse(#"{"format": 1, "decisions": ["# + rows.joined(separator: ", ") + "]}").get()
        return QueueState(decisions: reading.decisions, refusedDecisions: reading.refused,
                          decisionsRead: CommandRead(isSet: true, readAt: clock.now))
    }
}

@MainActor @Suite struct Recovery194Tests {
    // MARK: The second project's D-04

    @Test func bothProjectsD04AreListedAndTheSecondOpensOnItsOwnProjectPromptAndRequest() throws {
        let state = try snapshot()
        let decisions = DecisionsViewModel(snapshot: state)
        #expect(decisions.listed.filter { $0.hasSuffix(":D-04") } == [alphaD04, betaD04])
        // Opened from Decisions, the request kept is beta's, so the Inbox returns to the same one.
        let navigation = Navigation(view: Navigation.questions)
        navigation.open(question: betaD04)
        #expect(navigation.item == betaD04 && navigation.request == betaD04)
        let shown = try #require(decisions.selected(item: navigation.item, request: navigation.request))
        #expect(shown.id == betaD04 && shown.project == "example/beta")
        #expect(shown.entry.title == "Which licence does beta take?")
        #expect(shown.entry.reason == "Beta's release notes need a licence.")
        // The Inbox draws the same request, project and prompt, and never alpha's record for it.
        let inbox = InboxViewModel(snapshot: state)
        let request = try #require(navigation.request)
        let question = try #require(inbox.question(try entry(request, in: inbox)))
        #expect(question.project == "example/beta" && question.decision?.repository == "example/beta")
        #expect(question.context == nil && question.blockedItems == ["beta/B-26"])
        #expect(inbox.question(try entry(alphaD04, in: inbox))?.blockedItems == ["alpha/S-151", "alpha/S-152"])
        #expect(ViewCatalog.entry(named: "recovery-194") != nil)
    }

    // MARK: A next step, or what is missing

    @Test func eachQuestionSaysWhetherItIsChosenWrittenOrWhatIsMissing() throws {
        let state = try snapshot()
        let inbox = InboxViewModel(snapshot: state)
        func step(_ id: String, _ status: InboxActionStatus? = nil) throws -> QuestionStep {
            try #require(inbox.question(try entry(id, in: inbox))).step(status: status)
        }
        #expect(try step(d70) == .choose)
        #expect(try step(alphaD04) == .write && step(betaD04) == .write)
        // No options in each, but only the two D-04s were sent without any.
        #expect(try step(d08) == .blocked(.unreadableOptions))
        #expect(try step(d09) == .blocked(.noRecord))
        // A request that names no project has nowhere to send a ruling, options or not.
        let base = try entry(d70, in: inbox)
        let orphan = InboxItem(id: "decision::D-70", kind: .deferredDecision, subject: "D-70", reason: base.reason)
        #expect(QuestionModel(entry: orphan, decision: nil).step(status: nil) == .blocked(.noProject))
        // A refused or pending answer keeps the step; only a lost reply changes it.
        #expect(try step(betaD04, .refused("exited 7")) == .write)
        #expect(try step(betaD04, .waitingForDecisionSource) == .write)
        #expect(try step(betaD04, .uncertain("timed out")) == .unconfirmed)
        #expect(try step(d70, .uncertain("timed out")) == .unconfirmed)
        // Only a question nothing can answer offers its attempt to review, and only a stored one.
        #expect(inbox.questionAttempt(try entry(d09, in: inbox))?.execution == b26Attempt)
        #expect(inbox.questionAttempt(try entry(d08, in: inbox)) == nil)
    }

    @Test func aWrittenRulingIsOfferedOnlyWhereTheSourceTakesOne() throws {
        let state = try snapshot()
        let written = Shown(state, question: betaD04)
        #expect(written.drawn("question.freeText.\(betaD04)") && written.drawn("inbox.record.\(betaD04)"))
        #expect(!written.drawn("question.gap.\(betaD04)") && !written.drawn("question.review.\(betaD04)"))
        #expect(written.drawn("decisions.jump.answer") && written.drawn("decisions.jump.discussion"))
        // The permitted step works: Record a ruling opens the editor and nothing is sent yet.
        #expect(written.click("inbox.record.\(betaD04)"))
        #expect(written.drawn("inbox.editor.\(betaD04)") && written.sent.isEmpty)

        let unreadable = Shown(state, question: d08)
        #expect(unreadable.drawn("question.gap.\(d08)"))
        #expect(!unreadable.drawn("question.freeText.\(d08)") && !unreadable.drawn("inbox.record.\(d08)"))
        #expect(!unreadable.drawn("inbox.editor.\(d08)") && !unreadable.drawn("question.review.\(d08)"))
        // Go to answer would lead nowhere; the discussion the service still allows stays.
        #expect(!unreadable.drawn("decisions.jump.answer") && unreadable.drawn("decisions.jump.discussion"))

        let missing = Shown(state, question: d09)
        #expect(missing.drawn("question.gap.\(d09)") && missing.drawn("question.review.\(d09)"))
        #expect(!missing.drawn("inbox.record.\(d09)") && !missing.drawn("decisions.discussion.\(d09)"))
        #expect(!missing.drawn("decisions.jump.answer") && !missing.drawn("decisions.jump.discussion"))
        #expect(missing.sent.isEmpty)
    }

    @Test func reviewingTheAttemptOpensItsResultAndBackReturnsToTheQuestion() throws {
        let missing = Shown(try snapshot(), question: d09)
        #expect(missing.click("question.review.\(d09)"))
        let navigation = missing.navigation
        #expect(navigation.view == Navigation.projects && navigation.item == Navigation.resultKey(b26Attempt))
        #expect(navigation.memory.project == "example/beta")
        let back = try #require(navigation.returnsFromResult)
        #expect(back.view == Navigation.questions && back.item == d09)
        #expect(WorkspaceStrings.backFromResult(to: back.view, bundle: try localisation("en")) == "Back to Decisions")
        navigation.returnFromResult()
        #expect(navigation.view == Navigation.questions && navigation.item == d09)
        #expect(missing.sent.isEmpty)
    }

    @Test func aLostReplySaysNothingIsSentAgainAndARefreshClearsIt() throws {
        let state = try snapshot()
        let lost = Shown(answering(betaD04, .uncertain("timed out"), in: state), question: betaD04)
        #expect(lost.drawn("question.unconfirmed.\(betaD04)"))
        #expect(!lost.drawn("inbox.record.\(betaD04)") && !lost.drawn("inbox.editor.\(betaD04)"))
        // A refresh that no longer carries the status offers the written ruling again.
        lost.show(state)
        #expect(!lost.drawn("question.unconfirmed.\(betaD04)") && lost.drawn("inbox.record.\(betaD04)"))
    }

    // MARK: A lost reply, re-read before any retry

    @Test func aLostReplyIsReadAgainNotResentAndConfirmsOnlyTheSecondProject() async throws {
        let bench = try LostReply()
        defer { bench.close() }
        let alpha = "decision:example/alpha:D-04", beta = "decision:example/beta:D-04"
        let both = try bench.read(["example/alpha", "example/beta"])
        let answer = Task {
            try await bench.actions.perform(.answer("Apache-2.0"), entryID: beta, queue: both, settings: bench.settings)
        }
        await bench.clock.waitForSleepers()
        bench.clock.advance(by: WorkSourceCommand.timeLimit)
        await #expect(throws: InboxActionError.command(CommandFailure(at: bench.clock.now, problem: .timedOut))) {
            try await answer.value
        }
        #expect(bench.runner.requests.last?.arguments.suffix(3) == ["example/beta", "D-04", "Apache-2.0"])
        let lost = try await bench.actions.state(queue: both)
        #expect(lost.actionStatus == [beta: .uncertain("timed out")])
        let question = QuestionModel(entry: try #require(lost.entries.first { $0.id == beta }),
                                     decision: both.owedDecision(for: beta))
        #expect(question.step(status: lost.actionStatus[beta]) == .unconfirmed)
        // A retry is refused rather than sent twice.
        await #expect(throws: InboxActionError.alreadySubmitted) {
            try await bench.actions.perform(.answer("Apache-2.0"), entryID: beta, queue: both, settings: bench.settings)
        }
        #expect(bench.runner.requests.count == 1)
        // A read that still lists both settles nothing; one that drops beta's confirms beta alone.
        bench.clock.advance(by: .seconds(60))
        let still = try await bench.actions.state(queue: try bench.read(["example/alpha", "example/beta"]))
        #expect(still.entries.map(\.id) == [alpha, beta] && still.actionStatus == [beta: .uncertain("timed out")])
        let reread = try await bench.actions.state(queue: try bench.read(["example/alpha"]))
        #expect(reread.entries.map(\.id) == [alpha])
        #expect(reread.actionStatus[alpha] == nil)
        #expect(reread.answered.map(\.entry.id) == [beta] && reread.answered.first?.ruling == "Apache-2.0")
        #expect(bench.runner.requests.count == 1)
    }

    // MARK: Words

    @Test func anItemWaitingOnAQuestionWithNoRequestStillFollowsB42() throws {
        let english = try localisation("en")
        #expect(WorkspaceStrings.nextStep(.answer(decision: "D-09", request: nil), bundle: english)
                == "D-09 has no question to answer yet")
    }

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyNewLineReadsInEveryLanguage(locale: String) throws {
        let bundle = try localisation(locale)
        for key in RecoveryStrings.questionKeys {
            let text = RecoveryStrings.text(key, bundle: bundle)
            #expect(!text.isEmpty && text != key, "\(locale) \(key)")
        }
        var seen: Set<String> = []
        for gap in QuestionGap.allCases {
            let text = RecoveryStrings.gap(gap, question: "D-09", bundle: bundle)
            #expect(text.contains("D-09") && !text.contains("%"), "\(locale) \(gap): \(text)")
            #expect(seen.insert(text).inserted, "\(locale) \(gap) repeats another gap")
        }
        let unconfirmed = RecoveryStrings.unconfirmed("D-04", bundle: bundle)
        #expect(unconfirmed.contains("D-04") && !unconfirmed.contains("%"), "\(locale): \(unconfirmed)")
        let history = try snapshot().results
        let attempt = try #require(history?.result(execution: b26Attempt))
        let spoken = RecoveryStrings.reviewSpoken(attempt, question: "D-09", bundle: bundle)
        #expect(spoken.contains("beta/B-26") && spoken.contains("D-09") && !spoken.contains("%"), "\(locale): \(spoken)")
        #expect(!WorkspaceStrings.backFromResult(to: Navigation.questions, bundle: bundle).contains(Navigation.questions),
                "\(locale)")
        if locale == "en" {
            #expect(RecoveryStrings.text("recovery.question.review", bundle: bundle) == "Review the attempt")
            #expect(spoken == "Review the attempt at beta/B-26 that asked D-09")
        }
    }
}
