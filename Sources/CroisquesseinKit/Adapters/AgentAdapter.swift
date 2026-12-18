import Foundation
import os

/// What a headless session is started with: the item it works, the worker brief it is given, the
/// worktree it runs in, the folder its receipt is written to and, when it resumes another
/// session's work, that session's hand-off bundle.
public struct SessionRequest: Equatable, Sendable {
    /// The item's id, for example `S-16`.
    public var item: String
    /// The worker brief, passed to the CLI as its prompt.
    public var prompt: String
    /// The item's worktree: the CLI's working directory.
    public var worktree: URL
    /// A hand-off bundle to resume from (S-22 writes them). Nil for a fresh start.
    public var handoff: URL?
    /// The run's evidence folder, where the brief tells the session to write its receipt. It sits
    /// outside the worktree, so the CLI is given it with `--add-dir` (B-13). Nil when the brief
    /// asks for no receipt.
    public var evidence: URL?
    var worker: WorkerLaunch?

    public init(item: String, prompt: String, worktree: URL, handoff: URL? = nil, evidence: URL? = nil) {
        self.item = item
        self.prompt = prompt
        self.worktree = worktree
        self.handoff = handoff
        self.evidence = evidence
    }

    /// The prompt as a CLI is given it: the brief, then, when the session resumes another's work,
    /// a line naming the hand-off bundle for it to read (S-22 writes the bundle).
    public var fullPrompt: String {
        guard let handoff else { return prompt }
        return prompt + "\n\nResume from the hand-off bundle at \(handoff.path)."
    }

    /// `--add-dir <folder>` for the hand-off bundle's own folder, so the CLI may read it from
    /// outside the worktree (S-22); empty for a fresh start. Both CLIs take the option.
    public var handoffDirectoryArguments: [String] {
        guard let handoff else { return [] }
        return ["--add-dir", handoff.deletingLastPathComponent().path]
    }

    /// `--add-dir <folder>` for the evidence folder, so the session may write its receipt there
    /// (B-13); empty when there is none. Both CLIs take the option.
    public var evidenceDirectoryArguments: [String] {
        guard let evidence else { return [] }
        return ["--add-dir", evidence.path]
    }
}

/// A started session. `events` streams what it does, ending with `.exit` once its process has
/// ended. The stream has one reader.
public struct AgentSession: Sendable {
    public let item: String
    /// The CLI's process group, never Croisquessein's own.
    public let processGroup: Int32
    public let events: AsyncStream<SessionEvent>
    private(set) var processIdentity: SessionProcessIdentity?
    /// The folder the CLI runs in, whose verification a clean stop stops (S-18). Nil when unknown.
    public let worktree: URL?
    /// The last lines the CLI printed, exactly as printed: the stream tail S-21 captures on exit.
    /// Nil for a session built from events alone.
    public let transcript: SessionTranscript?
    /// The tokens the session has reported so far, as its CLI streams them: what runaway
    /// detection reads while it runs (S-23). Nil for a session built from events alone.
    public let usage: TokenMeter?
    private let sendSignal: @Sendable (Int32) -> Void
    private let waitForExit: @Sendable () async -> SessionExit

    /// A session from its parts. `signal` reaches the session's process group; `exit` waits for
    /// its process to end, and may be awaited any number of times.
    public init(
        item: String, processGroup: Int32, events: AsyncStream<SessionEvent>, worktree: URL? = nil,
        transcript: SessionTranscript? = nil, usage: TokenMeter? = nil,
        signal: @escaping @Sendable (Int32) -> Void = { _ in },
        exit: @escaping @Sendable () async -> SessionExit = { SessionExit() }
    ) {
        self.item = item
        self.processGroup = processGroup
        self.events = events
        self.worktree = worktree
        self.transcript = transcript
        self.usage = usage
        self.sendSignal = signal
        self.waitForExit = exit
    }

    /// A session reading `process`'s output line by line through `parser`, then the parser's
    /// closing events once the output has ended, then `.exit`. Each line reaches the transcript,
    /// and its tokens the meter, before its events are passed on, so a reader that sees `.exit`
    /// has every line.
    public init(item: String, process: RunningProcess, parser: some StreamParser, worktree: URL? = nil) {
        let (events, continuation) = AsyncStream.makeStream(of: SessionEvent.self)
        let transcript = SessionTranscript()
        let usage = TokenMeter()
        Task {
            var parser = parser
            for await line in process.lines {
                transcript.append(line)
                let events = parser.parse(line)
                usage.set(parser.tokensSoFar)
                events.forEach { continuation.yield($0) }
            }
            parser.finish().forEach { continuation.yield($0) }
            continuation.yield(.exit(SessionExit(await process.exit())))
            continuation.finish()
        }
        self.init(
            item: item, processGroup: process.processGroup, events: events, worktree: worktree, transcript: transcript,
            usage: usage, signal: { process.signal($0) }, exit: { SessionExit(await process.exit()) })
        processIdentity = process.sessionIdentity
    }

    /// Sends `signal` to the session's own process group, never to a process found by name, and
    /// never after its process has been reaped.
    public func signal(_ signal: Int32) { sendSignal(signal) }

    /// Waits until the session's process has ended, and says how.
    public func exited() async -> SessionExit { await waitForExit() }

    /// Reads every event until the session has ended.
    public func allEvents() async -> [SessionEvent] {
        var events: [SessionEvent] = []
        for await event in self.events { events.append(event) }
        return events
    }
}

/// Reads one CLI's output into `SessionEvent`s, a line at a time.
public protocol StreamParser: Sendable {
    /// The events one line of output holds. A line it does not understand comes back as `.raw`.
    mutating func parse(_ line: String) -> [SessionEvent]
    /// The events due once the output has ended, such as the session's token totals.
    mutating func finish() -> [SessionEvent]
    /// The tokens the lines so far report, summed as `finish()` will sum them (S-23).
    var tokensSoFar: TokenCounts { get }
}

extension StreamParser {
    /// A parser that reads no tokens until its output ends reports none so far.
    public var tokensSoFar: TokenCounts { .zero }
}

/// A running session's token total so far, written by the reader of its output and read by
/// runaway detection (S-23).
public final class TokenMeter: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: TokenCounts.zero)
    public init() {}
    public func set(_ counts: TokenCounts) { state.withLock { $0 = counts } }
    public var counts: TokenCounts { state.withLock { $0 } }
}

/// The strings, structured error values and exit statuses by which a CLI says the account is out
/// of quota. Each adapter lists only what its CLI's documentation or issue tracker shows, with the
/// source cited beside it; nothing here is guessed.
public struct LimitPatterns: Equatable, Sendable {
    /// Text that starts an out-of-quota message, compared after curly apostrophes are made
    /// straight.
    public var phrases: [String]
    /// Values of the CLI's structured error field that mean out of quota.
    public var errorCodes: [String]
    /// Exit statuses that mean out of quota on their own.
    public var exitCodes: [Int32]

    public init(phrases: [String] = [], errorCodes: [String] = [], exitCodes: [Int32] = []) {
        self.phrases = phrases
        self.errorCodes = errorCodes
        self.exitCodes = exitCodes
    }

    /// The first line of `text` that holds one of the phrases, from that phrase on, or nil.
    public func match(in text: String) -> String? {
        for line in text.components(separatedBy: .newlines) {
            let straight = line.replacingOccurrences(of: "\u{2019}", with: "'")
            for phrase in phrases {
                if let range = straight.range(of: phrase) {
                    return String(straight[range.lowerBound...]).trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return nil
    }
}

/// One provider's CLI, driven headless (SPEC.md, Adapter interface). Every external command runs
/// through a `ProcessRunner` and every timestamp reads a `CroisquesseinClock`, so tests point an
/// adapter at the fake CLIs in `Tests/Fixtures/bin` on a `ManualClock`.
///
/// The interface's `renderConfig(source)` is the render target in `Config/` (S-11, S-12);
/// `canary(in:)` starts the canary question, and `Canary` (`Config/Canary.swift`, S-13) reads and
/// judges its answer.
public protocol AgentAdapter: Sendable {
    var cliVersion: String? { get }
    var provider: Provider { get }
    /// What means "out of quota" for this CLI.
    var limitPatterns: LimitPatterns { get }
    /// The command line `launch` passes after the executable, so an export can show it.
    func arguments(for request: SessionRequest) -> [String]
    /// Starts a headless session in `request.worktree`.
    func launch(_ request: SessionRequest) throws -> AgentSession
    /// The command line `canary(in:)` passes after the executable, so an export can show it.
    func canaryArguments() -> [String]
    /// Starts a headless session in `folder` that asks for the Croisquessein canary
    /// (`Canary.question`). Its answer is the session's last result.
    func canary(in folder: URL) throws -> AgentSession
    /// How a session ended, from all of its events (the last is `.exit`). `stopRequested` is true
    /// when Croisquessein asked the session to stop.
    func classifyExit(_ events: [SessionEvent], stopRequested: Bool) -> ExitClass
    /// Ends `session` at a clean point, never with a bare kill (SPEC.md, Safety → Clean stop):
    /// `CleanStop` with the adapter's grace period and verification stop. Classify the session's
    /// events afterwards with `stopRequested: true`.
    @discardableResult
    func stop(_ session: AgentSession) async -> StopReport
    /// The account's best usage snapshot, from its usage source (S-26, `Ledger/`), or nil when the
    /// adapter was given none or it holds no figure yet.
    func readUsage() async -> UsageSnapshot?
}

extension AgentAdapter {
    public var cliVersion: String? { nil }
}

/// One turn of a local discussion about an open question (S-145): what is said, the conversation
/// it continues, and the folder the conversation lives in.
public struct DiscussionRequest: Equatable, Sendable {
    /// The words the CLI is given. Each starts with fixed words, so a person's text that begins
    /// with a dash is never read as an option.
    public var prompt: String
    /// The CLI's own id for the conversation to reopen, or nil to start one.
    public var conversation: String?
    /// The question's own folder, outside every repository: the CLI's working directory, the same
    /// for every turn so the CLI finds its conversation again.
    public var folder: URL

    public init(prompt: String, conversation: String? = nil, folder: URL) {
        self.prompt = prompt
        self.conversation = conversation
        self.folder = folder
    }
}

/// An adapter that can hold a local, read-only conversation about a question (S-145). The CLI may
/// read but never write, and nothing it says is recorded as a ruling. An adapter that does not
/// conform cannot discuss, and a question asked of it stays open.
public protocol DiscussionAdapter: AgentAdapter {
    /// The command line `discuss` passes after the executable, so a test or an export can show it.
    func discussionArguments(for request: DiscussionRequest) -> [String]
    /// Starts one turn in `request.folder`, reopening `request.conversation` when it names one.
    func discuss(_ request: DiscussionRequest) throws -> AgentSession
}

extension DiscussionAdapter {
    /// The item name a discussion's session carries: no queue item is worked.
    public static var discussionItem: String { "discussion" }
}

/// How every adapter's `classifyExit` reads a session's events, so both CLIs classify alike.
public enum SessionClassifier {
    /// In order: a stop Croisquessein asked for is `killed` unless the run had already succeeded;
    /// any limit notice, a limit phrase on standard error (read by `stderrNotice`) or a limit exit
    /// status is `limit reached`, with the last stated reset; a signal nobody asked for is
    /// `crashed`; the CLI's own error result is `failed`; a successful result with exit status 0
    /// is `completed`. With no result at all, output cut off mid-line or a clean exit is
    /// `crashed`, and a non-zero exit is `failed`.
    public static func classify(
        _ events: [SessionEvent], stopRequested: Bool, patterns: LimitPatterns,
        stderrNotice: (String) -> LimitNotice?
    ) -> ExitClass {
        let exit = events.reversed().lazy.compactMap { event -> SessionExit? in
            if case .exit(let exit) = event { return exit }
            return nil
        }.first ?? SessionExit(stderr: "")
        let lastResult = events.reversed().lazy.compactMap { event -> (isError: Bool, text: String?)? in
            if case .result(let isError, let text) = event { return (isError, text) }
            return nil
        }.first
        let succeeded = lastResult?.isError == false && exit.status == 0
        if stopRequested, !succeeded {
            return .killed
        }
        let notices = events.compactMap { event -> LimitNotice? in
            if case .limit(let notice) = event { return notice }
            return nil
        }
        let onStderr = stderrNotice(exit.stderr)
        let statusLimit = exit.status.map { patterns.exitCodes.contains($0) } ?? false
        if !notices.isEmpty || onStderr != nil || statusLimit {
            return .limitReached(resetsAt: notices.reversed().compactMap(\.resetsAt).first ?? onStderr?.resetsAt)
        }
        if let signal = exit.signal {
            return .crashed(reason: "ended by signal \(signal)")
        }
        if let lastResult {
            if lastResult.isError {
                return .failed(reason: lastResult.text ?? "the CLI reported an error")
            }
            if exit.status == 0 { return .completed }
            return .failed(reason: statusReason(exit))
        }
        if endsMidLine(events) {
            return .crashed(reason: "output stopped mid-line")
        }
        if exit.status == 0 {
            return .crashed(reason: "exited without a result")
        }
        return .failed(reason: statusReason(exit))
    }

    private static func statusReason(_ exit: SessionExit) -> String {
        let status = exit.status.map { "exit status \($0)" } ?? "no exit status"
        let detail = exit.stderr.split(separator: "\n").first.map { ": \($0)" } ?? ""
        return status + detail
    }

    /// Whether the last line of output before the exit was a JSON object cut short.
    private static func endsMidLine(_ events: [SessionEvent]) -> Bool {
        for event in events.reversed() {
            switch event {
            case .exit, .tokens, .usage: continue
            case .raw(let line): return line.hasPrefix("{")
            default: return false
            }
        }
        return false
    }
}

/// Only routing options are retained. Never save the prompt or environment in an attempt.
struct WorkerLaunch: Codable, Equatable, Sendable {
    let inputs: WorkerInputs
    let cliVersion: String?
    let lockedDefault: Bool
    let requestedModel: String?
    let requestedEffort: String?
    let arguments: [String]

    init(provider: Provider, version: String?, policy: WorkerPolicy, item: QueueItem?,
         locked: Bool, fresh: Bool, at date: Date, finishing: Bool = false) {
        cliVersion = version
        lockedDefault = locked
        let fast = finishing || item?.workerTier == .fast
        let name = fast ? policy.fast : policy.capable
        let effort = fast ? policy.fastEffort : policy.effort
        requestedModel = name.isEmpty ? nil : name
        requestedEffort = effort.isEmpty ? nil : effort

        // Option contracts checked with claude --help and codex exec --help.
        // CLI support is not model execution evidence. Without a measured price
        // advantage both names cost one ordinary unit before a dated allowance.
        let efforts: [String]
        switch (provider, version) {
        case (.claudeCode, "2.1.334"): efforts = ["low", "medium", "high", "xhigh", "max"]
        case (.codex, "0.173.0"): efforts = ["low", "medium", "high", "xhigh"]
        default: efforts = []
        }
        var capabilities: [String: WorkerPolicy.Capability] = [:]
        for model in [policy.capable, policy.fast] where !efforts.isEmpty {
            guard model.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9._:/+\-]*\z"#, options: .regularExpression) != nil else { continue }
            capabilities[model] = .init(efforts: efforts, units: 1)
        }
        let request = WorkerPolicy.Request(
            tier: fast ? .fast : .default,
            boundedMechanical: fresh && !locked && (finishing || item?.mechanicalScope == true),
            capabilities: capabilities)
        inputs = WorkerInputs(policy: policy, request: request, at: date)
        var options: [String] = []
        if let model = inputs.choice.model {
            options = ["--model", model]
            if let effort = inputs.choice.effort {
                switch provider {
                case .claudeCode: options += ["--effort", effort]
                case .codex: options += ["-c", "model_reasoning_effort=\"\(effort)\""]
                }
            }
        }
        arguments = options
    }

    var reason: String {
        "worker policy \(inputs.policy.revision), CLI \(cliVersion ?? "unknown"), "
            + (lockedDefault ? "locked_default, " : "") + inputs.choice.summary
    }
}

private extension QueueItem {
    /// A low hint alone cannot authorize a launch. Restrict the first fast
    /// route to one concrete documentation file and ordinary, small work.
    var mechanicalScope: Bool {
        guard suggestedWorkerTier == .fast, tierSource == .explicit, complexityHint == .low,
              tier == .tier(1), size == .small, placement == nil,
              itemClass == .slice || itemClass == .chore,
              waitsOnItems.isEmpty, waitsOnDecisions.isEmpty,
              ownedPaths.count == 1, let path = ownedPaths.first else { return false }
        return path == "README.md" || path.range(
            of: #"^docs/(?:[a-zA-Z0-9_-]+/)*[a-zA-Z0-9_-]+\.md\z"#, options: .regularExpression) != nil
    }
}
