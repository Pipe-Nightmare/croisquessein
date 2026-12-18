import CroisquesseinTestSupport
import Darwin
import Foundation
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let discussionState = Repository.fixture("state/workspace-145.json")
private let alpha = "example/alpha"
private let beta = "example/beta"
private let alphaD04 = "decision:example/alpha:D-04"
private let betaD04 = "decision:example/beta:D-04"
private let d70 = "decision:example/alpha:D-70"
private let toolTemplate = "fixture-decision-resolve {repository} {decision} {ruling}"

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// The decisions command's output: alpha's D-04, with no options, and alpha's D-70, which offers
/// options and so is answered by choosing one.
private let owedDecisions = """
    { "format": 1, "decisions": [
      { "id": "D-04", "title": "Which licence do the example plugins take?", "repository": "example/alpha",
        "citedBy": ["alpha/S-151"], "context": "The core is MIT." },
      { "id": "D-70", "title": "Choose how long receipts are kept", "repository": "example/alpha", "citedBy": ["alpha/S-141"],
        "options": [ { "id": "keep-30", "title": "Keep 30 days" }, { "id": "keep-90", "title": "Keep 90 days" } ] }
    ] }
    """.replacingOccurrences(of: "\n", with: " ")

/// The isolated harness of WORKSPACE.md for discussions: the in-process service over its own store,
/// fake `claude` and `codex` executables found on the CLI search path, and a process runner that
/// plays each CLI's stream. The conversation id a first turn reports is named for the folder it ran
/// in, so two questions' conversations can be told apart; a follow-up says which id it reopened.
@MainActor private final class DiscussionBench {
    let folder: URL
    let bin: URL
    let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
    let runner: FakeProcessRunner
    let service: RunService
    let client: ServiceClient
    let window: MainWindowModel
    private let hold: Hold

    final class Hold: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var hangs: Bool {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    private init(folder: URL, bin: URL, runner: FakeProcessRunner, service: RunService, hold: Hold) {
        self.folder = folder
        self.bin = bin
        self.runner = runner
        self.service = service
        self.hold = hold
        client = ServiceClient(connector: InProcessServiceConnector(service: service))
        window = MainWindowModel(client: client, clock: clock)
    }

    static func make() async throws -> DiscussionBench {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-145-\(UUID())")
        let bin = folder.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for provider in Provider.allCases {
            let file = bin.appendingPathComponent(provider.executableName)
            try Data("#!/bin/sh\nexit 99\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        let queueJSON = try String(contentsOf: Repository.fixture("queues/empty.json"), encoding: .utf8)
        let hold = Hold()
        let runner = FakeProcessRunner { request in
            let name = request.executable.lastPathComponent
            let arguments = request.arguments
            switch (name, arguments) {
            case ("sh", ["-c", "fixture-queue"]): return .exits(0, lines: [queueJSON])
            case ("sh", ["-c", "fixture-decisions"]): return .exits(0, lines: [owedDecisions])
            case ("sh", let arguments) where arguments.count > 2 && arguments[1].hasPrefix("fixture-decision-resolve"):
                return .exits(0)
            case ("claude", ["--version"]): return .exits(0, lines: ["2.1.334 (Claude Code)"])
            case ("codex", ["--version"]): return .exits(0, lines: ["codex-cli 0.173.0"])
            case ("claude", _), ("codex", _):
                if hold.hangs { return FakeProcessRunner.Script(lines: [], ending: .hangs) }
                return .exits(0, lines: Self.stream(name, arguments: arguments, folder: request.workingDirectory))
            default: return .exits(127)
            }
        }
        let store = try Store(folder: folder.appendingPathComponent("store"))
        for provider in Provider.allCases {
            let value = CanaryValue("cq-fixture")
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            try await store.recordCanaryRender(value, for: provider, at: now - 600)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: now - 300, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
        await store.close()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let service = RunService(
            folder: folder.appendingPathComponent("store"), clock: clock, home: folder, processRunner: runner,
            keepAwake: { {} })
        let bench = DiscussionBench(folder: folder, bin: bin, runner: runner, service: service, hold: hold)
        try await bench.set(.setCLISearchPath(CLISearchPath(folders: [bin.path])))
        try await bench.set(.setWorkSourceSettings(WorkSourceSettings(
            queueCommand: "fixture-queue", decisionsCommand: "fixture-decisions", decisionToolCommand: toolTemplate)))
        await service.start()
        await service.liveState().settled()
        await bench.window.reload()
        return bench
    }

    /// What a fake CLI streams for one turn: a first turn reports a conversation named for its
    /// folder; a follow-up replies naming the conversation it reopened.
    nonisolated static func stream(_ name: String, arguments: [String], folder: URL?) -> [String] {
        let fresh = "talk-" + (folder?.lastPathComponent ?? "none").filter { $0.isLetter || $0.isNumber }.suffix(12)
        let reopened: String? = if name == "claude" {
            arguments.firstIndex(of: "--resume").map { arguments[$0 + 1] }
        } else if arguments.count > 6, arguments[1] == "resume" {
            arguments[6]
        } else {
            nil
        }
        let session = reopened ?? fresh
        let reply = reopened.map { "Follow-up in \($0): the core's licence still applies." }
            ?? "Context: MIT and Apache 2.0 both allow closed plugins."
        if name == "claude" {
            return [
                #"{"type":"system","subtype":"init","session_id":"\#(session)","model":"claude-fixture"}"#,
                #"{"type":"result","subtype":"success","is_error":false,"result":"\#(reply)","session_id":"\#(session)"}"#,
            ]
        }
        return [
            #"{"type":"thread.started","thread_id":"\#(session)"}"#,
            #"{"type":"item.completed","item":{"id":"item_1","type":"agent_message","text":"\#(reply)"}}"#,
            #"{"type":"turn.completed","usage":{"input_tokens":10,"cached_input_tokens":0,"output_tokens":5}}"#,
        ]
    }

    func close() async {
        await service.stop()
        try? FileManager.default.removeItem(at: folder)
    }

    var actions: ServiceInboxActions {
        get throws { try #require(window.inboxActions) }
    }

    /// Says `prompt` in `entry`'s discussion from the window, waits for the reply and reads again.
    func discuss(_ prompt: String, _ entry: String) async throws {
        _ = try await actions.handler(.discuss(prompt), entry)
        await service.discussionsSettled()
        await window.reload()
    }

    func discussion(_ entry: String) -> QuestionDiscussion? { window.snapshot.inbox.discussion(entry) }

    /// Changes a setting, then waits for the work source to be read again, as a change restarts it.
    func set(_ request: ServiceRequest) async throws {
        _ = try await client.send(request)
        await service.liveState().settled()
        await window.reload()
    }

    /// Every discussion turn a CLI was started for, oldest first.
    var launches: [ProcessRequest] {
        runner.requests.filter {
            ["claude", "codex"].contains($0.executable.lastPathComponent) && $0.arguments != ["--version"]
        }
    }

    /// Every run of the decision tool, oldest first.
    var rulings: [String] {
        runner.requests.filter { $0.arguments.count > 2 && $0.arguments[1].hasPrefix("fixture-decision-resolve") }
            .compactMap(\.arguments.last)
    }

    func holdReplies(_ hangs: Bool) { hold.hangs = hangs }
}

/// An account whose CLI holds no discussions: it never conforms to `DiscussionAdapter`.
private struct SilentAdapter: AgentAdapter {
    let provider: Provider
    var limitPatterns: LimitPatterns { LimitPatterns() }
    func arguments(for request: SessionRequest) -> [String] { [] }
    func launch(_ request: SessionRequest) throws -> AgentSession { throw CancellationError() }
    func canaryArguments() -> [String] { [] }
    func canary(in folder: URL) throws -> AgentSession { throw CancellationError() }
    func classifyExit(_ events: [SessionEvent], stopRequested: Bool) -> ExitClass { .completed }
    func stop(_ session: AgentSession) async -> StopReport {
        await CleanStop(clock: ManualClock(now: Date())).stop(session)
    }
    func readUsage() async -> UsageSnapshot? { nil }
}

@MainActor @Suite(.serialized) struct Workspace145Tests {
    // MARK: Done when

    @Test func aFakeCLIAcceptsAFollowUpAndReturnsContextAfterNavigatingAwayAndBack() async throws {
        let bench = try await DiscussionBench.make()
        defer { Task { await bench.close() } }
        #expect(bench.window.snapshot.inbox.entries.contains { $0.id == alphaD04 })
        #expect(bench.discussion(alphaD04) == nil)

        try await bench.discuss("What would MIT change for plugin authors?", alphaD04)
        let first = try #require(bench.discussion(alphaD04))
        let opened = try #require(first.conversation)
        #expect(first.turns.map(\.state) == [.replied] && opened.provider == .codex)
        #expect(first.turns[0].reply == "Context: MIT and Apache 2.0 both allow closed plugins.")

        // Away to the Inbox and back: the question opens with its discussion as it was.
        let navigation = Navigation()
        navigation.open(question: alphaD04)
        navigation.show(Navigation.inbox)
        #expect(navigation.item != alphaD04)
        navigation.open(question: alphaD04)
        await bench.window.reload()
        let back = DecisionsViewModel(snapshot: bench.window.snapshot)
        #expect(back.selected(item: navigation.item, request: navigation.request)?.id == alphaD04)
        #expect(bench.discussion(alphaD04) == first)

        // The follow-up reopens that conversation, and its reply comes back attached to the question.
        try await bench.discuss("And for the core?", alphaD04)
        let second = try #require(bench.discussion(alphaD04))
        #expect(second.turns.map(\.state) == [.replied, .replied] && second.replies == 2)
        #expect(second.turns[1].reply == "Follow-up in \(opened.id): the core's licence still applies.")
        #expect(second.conversation == opened)

        let launches = bench.launches
        try #require(launches.count == 2)
        #expect(Array(launches[0].arguments.dropLast())
                == ["exec", "--json", "--skip-git-repo-check", "--sandbox", "read-only"])
        let prompt = try #require(launches[0].arguments.last)
        #expect(prompt.hasPrefix("A person is deciding D-04 for example/alpha"))
        #expect(prompt.contains("Question: Which licence do the example plugins take?"))
        #expect(prompt.contains("Context: The core is MIT.") && prompt.contains("Work waiting on it: alpha/S-151"))
        #expect(prompt.hasSuffix("The person says: What would MIT change for plugin authors?"))
        #expect(launches[1].arguments == [
            "exec", "resume", "--json", "--skip-git-repo-check", "-c", #"sandbox_mode="read-only""#, opened.id,
            "The person says: And for the core?",
        ])
        // Both turns ran in the question's own folder, beside the store and outside every repository.
        let home = try #require(launches[0].workingDirectory)
        #expect(launches[1].workingDirectory == home)
        #expect(home.path.hasPrefix(bench.folder.appendingPathComponent("store/Discussions").path))

        // A restarted service still holds it.
        await bench.service.stop()
        let restarted = RunService(
            folder: bench.folder.appendingPathComponent("store"), clock: bench.clock, home: bench.folder,
            processRunner: bench.runner, keepAwake: { {} })
        await restarted.start()
        await restarted.liveState().settled()
        #expect(await restarted.snapshot().inbox.discussion(alphaD04) == second)
        await restarted.stop()
    }

    @Test func twoProjectsWithTheSameQuestionIDKeepTheirOwnConversations() async throws {
        // The live decisions source refuses a second row with an id it has seen, so the two requests
        // are given to the discussions directly, as the Inbox would list them (S-142).
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-145-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder)
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let runner = FakeProcessRunner { request in
            .exits(0, lines: DiscussionBench.stream("claude", arguments: request.arguments, folder: request.workingDirectory))
        }
        let claude = ClaudeAdapter(
            executable: URL(fileURLWithPath: "/fixture/bin/claude"), runner: runner, clock: clock, environment: [:])
        let discussions = QuestionDiscussions(
            store: store, clock: clock, folder: folder.appendingPathComponent("Discussions"),
            accounts: { .init(adapters: [.claudeCode: claude], unavailable: [:], order: [.claudeCode], grace: .seconds(1)) },
            eligibility: { _ in .eligible })
        let question = OwedDecision(id: "D-04", title: "Which licence?", repository: alpha)
        let alphaEntry = InboxItem(id: alphaD04, kind: .deferredDecision, subject: "D-04", repository: alpha, reason: "")
        let betaEntry = InboxItem(id: betaD04, kind: .deferredDecision, subject: "D-04", repository: beta, reason: "")
        for (prompt, entry) in [("Alpha first.", alphaEntry), ("Beta now.", betaEntry), ("Alpha again.", alphaEntry)] {
            try await discussions.discuss(prompt, entry: entry, decision: entry.repository == alpha ? question : nil)
            await discussions.settled()
        }
        let talks = await discussions.discussions(for: [alphaD04, betaD04])
        let alphaTalk = try #require(talks.first { $0.entry == alphaD04 })
        let betaTalk = try #require(talks.first { $0.entry == betaD04 })
        #expect(alphaTalk.turns.map(\.prompt) == ["Alpha first.", "Alpha again."])
        #expect(betaTalk.turns.map(\.prompt) == ["Beta now."])
        #expect(alphaTalk.turns.allSatisfy { $0.state == .replied } && betaTalk.turns.allSatisfy { $0.state == .replied })
        #expect(alphaTalk.conversation?.provider == .claudeCode && alphaTalk.conversation != betaTalk.conversation)

        let launches = runner.requests
        try #require(launches.count == 3)
        // Beta's first turn starts its own conversation in its own folder; alpha's follow-up reopens alpha's.
        #expect(!launches[1].arguments.contains("--resume"))
        #expect(launches[1].workingDirectory != launches[0].workingDirectory)
        #expect(launches[2].arguments.prefix(2) == ["--resume", try #require(alphaTalk.conversation?.id)])
        #expect(launches[2].workingDirectory == launches[0].workingDirectory)
        for launch in launches {
            #expect(Array(launch.arguments.suffix(7).dropLast())
                    == ["--permission-mode", "plan", "-p", "--output-format", "stream-json", "--verbose"])
            #expect(!launch.arguments.contains("bypassPermissions"))
        }
        #expect(launches[0].arguments.last?.hasPrefix("A person is deciding D-04 for example/alpha") == true)
        #expect(launches[1].arguments.last?.hasPrefix("A person is deciding D-04 for example/beta") == true)
        #expect(launches[2].arguments.last == "The person says: Alpha again.")
    }

    // MARK: When nothing is said

    @Test func cancellationRefusalOrUnsupportedLeaveTheQuestionOpenForAWrittenAnswer() async throws {
        let bench = try await DiscussionBench.make()
        defer { Task { await bench.close() } }
        func stillOpen(sourceLocation: SourceLocation = #_sourceLocation) {
            let snapshot = bench.window.snapshot
            let entry = snapshot.inbox.entries.first { $0.id == alphaD04 }
            #expect(entry?.offers(.answer("")) == true, sourceLocation: sourceLocation)
            #expect(snapshot.inbox.actionStatus[alphaD04] == nil && snapshot.inbox.answered.isEmpty,
                    sourceLocation: sourceLocation)
            #expect(InboxViewModel(snapshot: snapshot).question(try! #require(entry))?.isFreeText == true,
                    sourceLocation: sourceLocation)
        }

        // Cancelled: the reply is on its way, a second turn waits for it, then Stop ends it cleanly.
        bench.holdReplies(true)
        _ = try await bench.actions.handler(.discuss("Hold on."), alphaD04)
        await bench.window.reload()
        #expect(bench.discussion(alphaD04)?.replying == true)
        await #expect(throws: ServiceInboxActions.Refusal.self) {
            try await bench.actions.handler(.discuss("Another."), alphaD04)
        }
        _ = try await bench.actions.handler(.stopDiscussion, alphaD04)
        await bench.window.reload()
        #expect(bench.discussion(alphaD04)?.turns.map(\.state) == [.cancelled])
        #expect(bench.runner.signals.contains { $0.signal == SIGINT })
        stillOpen()
        bench.holdReplies(false)

        // Refused: no account passes the checks, so nothing starts and the reason is kept.
        try await bench.set(.setPaused(.codex, paused: true))
        try await bench.set(.setPaused(.claudeCode, paused: true))
        try await bench.discuss("Is MIT enough?", alphaD04)
        let refused = try #require(bench.discussion(alphaD04)?.turns.last)
        guard case .refused(let why) = refused.state else { Issue.record("not refused: \(refused.state)"); return }
        #expect(why.hasPrefix("No account can discuss this now.") && why.contains("Codex") && why.contains("Claude Code"))
        #expect(bench.launches.count == 1)
        stillOpen()

        // Unsupported: the conversation's CLI has gone, so a follow-up cannot reopen it.
        try await bench.set(.setPaused(.codex, paused: false))
        try await bench.set(.setPaused(.claudeCode, paused: false))
        try await bench.discuss("Now?", alphaD04)
        #expect(bench.discussion(alphaD04)?.turns.last?.state == .replied)
        try FileManager.default.removeItem(at: bench.bin.appendingPathComponent("codex"))
        try await bench.discuss("And then?", alphaD04)
        let unsupported = try #require(bench.discussion(alphaD04)?.turns.last)
        #expect(unsupported.state == .refused(
            "Codex cannot reopen this conversation: codex was not found on the CLI search path."))
        #expect(bench.launches.count == 2)

        // A question with options, a request no longer listed and nothing said are refused outright.
        for (prompt, entry, reason) in [
            ("Which?", d70, InboxActionError.notOffered), ("Hello?", "decision:example/gamma:D-01", .staleEntry),
            ("   ", alphaD04, .missingPrompt),
        ] {
            do {
                _ = try await bench.actions.handler(.discuss(prompt), entry)
                Issue.record("\(entry) was discussed")
            } catch let refusal as ServiceInboxActions.Refusal {
                #expect(refusal.reason == reason.description)
            }
        }

        // The written answer is still there for every one of them.
        #expect(try await bench.actions.handler(.answer("MIT, the same as the core."), alphaD04) == .waitingForDecisionSource)
        #expect(bench.rulings == ["MIT, the same as the core."])
    }

    @Test func anAccountWhoseCLICannotDiscussIsPassedOverAndNamed() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-145-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder)
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let entry = InboxItem(id: alphaD04, kind: .deferredDecision, subject: "D-04", repository: alpha, reason: "")
        let silent = QuestionDiscussions(
            store: store, clock: clock, folder: folder.appendingPathComponent("Discussions"),
            accounts: {
                .init(adapters: [.codex: SilentAdapter(provider: .codex)], unavailable: [.claudeCode: "claude was not found"],
                      order: [.codex, .claudeCode], grace: .seconds(1))
            },
            eligibility: { _ in .eligible })
        try await silent.discuss("Anyone?", entry: entry, decision: nil)
        let turn = try #require(await silent.discussions(for: [alphaD04]).first?.turns.first)
        #expect(turn.state == .refused(
            "No account can discuss this now. Codex: its CLI cannot hold a discussion; Claude Code: claude was not found."))
        #expect(turn.provider == nil && turn.prompt == "Anyone?")

        // A reply lost with the service that started it is not left waiting.
        let lost = DiscussionTurn(number: 2, prompt: "Still there?", provider: .codex, conversation: "c-1",
                                  state: .replying, askedAt: clock.now)
        try await store.saveDiscussionTurn(lost, entry: alphaD04)
        let read = try #require(await silent.discussions(for: [alphaD04]).first)
        #expect(read.turns.last?.state == .failed("The reply was lost when the background service stopped."))
        #expect(read.conversation == .init(provider: .codex, id: "c-1") && !read.replying)
        #expect(try await store.discussionTurns()[alphaD04]?.last?.state == read.turns.last?.state)
        #expect(await silent.discussions(for: [betaD04]).isEmpty)
    }

    // MARK: Never an answer

    @Test func discussionAloneNeverSendsAnAnswerOrGrantsWorkPermissions() async throws {
        let bench = try await DiscussionBench.make()
        defer { Task { await bench.close() } }
        try await bench.discuss("Pick for me.", alphaD04)
        try await bench.discuss("Then record it.", alphaD04)
        #expect(bench.discussion(alphaD04)?.turns.map(\.state) == [.replied, .replied])

        // No ruling sent, claimed or confirmed; both questions still open and offering their answer.
        #expect(bench.rulings.isEmpty)
        let inbox = bench.window.snapshot.inbox
        #expect(inbox.actionStatus.isEmpty && inbox.answered.isEmpty)
        #expect(inbox.entries.contains { $0.id == alphaD04 })
        let store = try Store(folder: bench.folder.appendingPathComponent("store"))
        #expect(try await store.setting("inbox.answer:" + alphaD04) == nil)
        #expect(try await store.decisions().isEmpty)
        await store.close()

        // Each CLI ran read-only, with no extra folder opened and nothing from a dispatched session's mode.
        for launch in bench.launches {
            #expect(!launch.arguments.contains("bypassPermissions") && !launch.arguments.contains("--add-dir"))
            #expect(!launch.arguments.contains("--dangerously-bypass-approvals-and-sandbox"))
            #expect(launch.arguments.contains("plan") || launch.arguments.contains { $0.contains("read-only") })
        }

        // Only Record answer reaches the writer, with the person's words rather than the reply.
        #expect(try await bench.actions.handler(.answer("Apache 2.0."), alphaD04) == .waitingForDecisionSource)
        #expect(bench.rulings == ["Apache 2.0."])
    }

    @Test func turnsKeepTheirStateAcrossTheWireAndRepliesFallBackToTheLastMessage() throws {
        let snapshot = try CroisquesseinSnapshot.decode(from: Data(contentsOf: discussionState))
        let talk = try #require(snapshot.inbox.discussion(alphaD04))
        #expect(talk.turns.count == 2 && talk.replies == 2 && talk.conversation?.provider == .codex)
        #expect(snapshot.inbox.discussion(betaD04) == nil)

        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let states: [DiscussionTurn.State] = [.replying, .replied, .cancelled, .refused("paused"), .failed("exit 3")]
        let turns = states.enumerated().map { index, state in
            DiscussionTurn(number: index + 1, prompt: "p\(index)", provider: .claudeCode, state: state, askedAt: at,
                           endedAt: state == .replying ? nil : at)
        }
        let state = InboxState(discussions: [QuestionDiscussion(entry: betaD04, turns: turns.reversed())])
        let reread = try ServiceWire.decode(InboxState.self, from: try ServiceWire.encode(state))
        #expect(reread == state && reread.discussion(betaD04)?.turns.map(\.number) == [1, 2, 3, 4, 5])
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(DiscussionTurn.self, from: Data(
                #"{"number":1,"prompt":"p","state":"pondering","askedAt":"2026-12-17T10:00:00Z"}"#.utf8))
        }

        #expect(QuestionDiscussions.reply(in: [.message("First."), .message("Last."), .result(isError: false, text: nil)])
                == "Last.")
        #expect(QuestionDiscussions.reply(in: [.message("  "), .result(isError: true, text: "boom")]) == nil)
        let entry = InboxItem(id: betaD04, kind: .deferredDecision, subject: "D-04", repository: beta, reason: "")
        let follow = QuestionDiscussions.prompt("-h", entry: entry, decision: nil, first: false)
        #expect(follow == "The person says: -h")
        let opening = QuestionDiscussions.prompt("-h", entry: entry, decision: nil, first: true)
        #expect(opening.contains("Question: D-04") && !opening.contains("Why it is asked") && !opening.hasPrefix("-"))
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func visibleAndSpokenLabelsReadInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let locale = Locale(identifier: language)
        let counts = [0, 1, 2].map { DiscussionStrings.turns($0, bundle: bundle, locale: locale) }
        #expect(counts.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") })
        #expect(!counts[0].contains("0") && counts[1].contains("1") && counts[2].contains("2"))
        #expect(Set(counts).count == 3)
        if language != "ja" { #expect(counts[1].replacingOccurrences(of: "1", with: "2") != counts[2]) }

        let keys = [
            "workspace.discussion.title", "workspace.discussion.note", "workspace.discussion.field",
            "workspace.discussion.start", "workspace.discussion.followUp", "workspace.discussion.stop",
            "workspace.discussion.you", "workspace.discussion.cancelled", "workspace.discussion.record",
            "workspace.discussion.account",
        ]
        let words = keys.map { DiscussionStrings.text($0, bundle: bundle) }
        #expect(words.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") && !$0.contains("%") })
        #expect(Set(words).count == words.count)

        let filled = [
            DiscussionStrings.replying(.codex, bundle: bundle), DiscussionStrings.replied(.codex, bundle: bundle),
            DiscussionStrings.repliedSpoken(.codex, reply: "Keep MIT.", bundle: bundle),
        ]
        #expect(filled.allSatisfy { $0.contains("Codex") && !$0.contains("%") })
        #expect(filled[2].contains("Keep MIT.") && Set(filled).count == 3)
        #expect(DiscussionStrings.replied(nil, bundle: bundle).contains(DiscussionStrings.text("workspace.discussion.account", bundle: bundle)))
        for line in [
            DiscussionStrings.asked("Is MIT enough?", bundle: bundle),
            DiscussionStrings.refused("paused", bundle: bundle), DiscussionStrings.failed("exit 3", bundle: bundle),
        ] {
            #expect(!line.contains("%") && (line.contains("Is MIT enough?") || line.contains("paused") || line.contains("exit 3")))
        }
    }

    // MARK: Captures

    @Test func everyDesignedStateDraws() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-145-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        for view in [
            "workspace-145", "workspace-145-inbox", "workspace-145-start", "workspace-145-replying",
            "workspace-145-stopped", "workspace-145-refused", "workspace-145-record",
        ] {
            let result = Capture.run(arguments: [
                "--view", view, "--state", discussionState.path, "--appearance", "dark", "--out", folder.path,
                "--size", "1180x1000",
            ])
            #expect(result.status == 0, "\(view): \(result.error)")
            #expect(result.written == folder.appendingPathComponent("\(view)-dark.png"))
        }
    }
}

