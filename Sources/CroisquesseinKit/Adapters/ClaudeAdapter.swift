import Foundation

/// Claude Code, driven headless: `claude -p --output-format stream-json --verbose <prompt>` in the
/// item's worktree, its stream read by `ClaudeStreamParser` (SPEC.md, Accounts and CLI adapters).
///
/// The flags were checked against Claude Code's documentation on 2026-12-10
/// ([Run Claude Code programmatically](https://code.claude.com/docs/en/headless), "Stream
/// responses"): print mode is `-p`, and `--output-format stream-json` needs `--verbose` there.
///
/// The child gets exactly `environment` and nothing of Croisquessein's own, so no token in the
/// app's environment reaches it; the adapter never reads, copies or stores a provider token.
/// S-25 narrows `environment` to the adapter's allowlist.
public struct ClaudeAdapter: AgentAdapter {
    /// What means "out of quota" for Claude Code. Each entry is quoted from a source:
    ///
    /// - The four rolling-allowance messages, each followed by ` · resets <time>`: "You've hit
    ///   your session limit", "You've hit your weekly limit", "You've hit your Opus limit", "You've
    ///   hit your Sonnet limit" (https://code.claude.com/docs/en/errors, "Usage limits → You've hit
    ///   your session limit", read 2026-12-10).
    /// - The assistant message's `error` value `rate_limit`, "a 429 against your quota"
    ///   (https://code.claude.com/docs/en/agent-sdk/typescript, `SDKAssistantMessage`, read
    ///   2026-12-10). `overloaded` and `server_error` are the server's capacity, not the account's
    ///   quota, and are left out.
    /// - No exit status: the documentation names none for a usage limit, so none is listed.
    ///
    /// A `rate_limit_event` whose status is `rejected` is a limit too; the parser reads it
    /// directly.
    public static let limitPatterns = LimitPatterns(
        phrases: [
            "You've hit your session limit",
            "You've hit your weekly limit",
            "You've hit your Opus limit",
            "You've hit your Sonnet limit",
        ],
        errorCodes: ["rate_limit"],
        exitCodes: []
    )

    /// The `claude` executable, as `CLILocator` found it.
    public let executable: URL
    public let runner: any ProcessRunner
    public let clock: any CroisquesseinClock
    /// The child's whole environment. It needs a `PATH` (the CLI is a `#!/usr/bin/env` script) and
    /// a `HOME` (where Claude Code keeps its login).
    public let environment: [String: String]
    /// The time zone a stated reset such as `resets 3:45pm` is read in: the user's own.
    public let timeZone: TimeZone

    public init(
        executable: URL, runner: any ProcessRunner, clock: any CroisquesseinClock,
        environment: [String: String], timeZone: TimeZone = .current
    ) {
        self.executable = executable
        self.runner = runner
        self.clock = clock
        self.environment = environment
        self.timeZone = timeZone
    }

    public var provider: Provider { .claudeCode }
    public var limitPatterns: LimitPatterns { Self.limitPatterns }

    /// The command line after the executable. The prompt comes last; a hand-off bundle is named
    /// at the end of the prompt, for the session to read (S-22 writes the bundle).
    public func arguments(for request: SessionRequest) -> [String] {
        var prompt = request.prompt
        if let handoff = request.handoff {
            prompt += "\n\nResume from the hand-off bundle at \(handoff.path)."
        }
        return ["-p", "--output-format", "stream-json", "--verbose", prompt]
    }

    public func launch(_ request: SessionRequest) throws -> AgentSession {
        let process = try runner.start(ProcessRequest(
            executable: executable, arguments: arguments(for: request),
            environment: environment, workingDirectory: request.worktree))
        let clock = self.clock
        var parser = ClaudeStreamParser(patterns: limitPatterns, timeZone: timeZone, now: { clock.now })
        let (events, continuation) = AsyncStream.makeStream(of: SessionEvent.self)
        Task {
            for await line in process.lines {
                parser.parse(line).forEach { continuation.yield($0) }
            }
            parser.finish().forEach { continuation.yield($0) }
            continuation.yield(.exit(SessionExit(await process.exit())))
            continuation.finish()
        }
        return AgentSession(item: request.item, processGroup: process.processGroup, events: events)
    }

    /// In order: a stop Croisquessein asked for is `killed` unless the run had already succeeded;
    /// any limit notice, a limit phrase on
    /// standard error or a limit exit status is `limit reached`, with the last stated reset; a
    /// signal nobody asked for is `crashed`; the CLI's own error result is `failed`; a successful
    /// result with exit status 0 is `completed`. With no result at all, output cut off mid-line
    /// is `crashed` and a non-zero exit is `failed`.
    public func classifyExit(_ events: [SessionEvent], stopRequested: Bool) -> ExitClass {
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
        let clock = self.clock
        let stderrNotice = ClaudeStreamParser(patterns: limitPatterns, timeZone: timeZone, now: { clock.now })
            .notice(in: exit.stderr)
        let statusLimit = exit.status.map { limitPatterns.exitCodes.contains($0) } ?? false
        if !notices.isEmpty || stderrNotice != nil || statusLimit {
            let reset = notices.reversed().compactMap(\.resetsAt).first ?? stderrNotice?.resetsAt
            return .limitReached(resetsAt: reset)
        }
        if let signal = exit.signal {
            return .crashed(reason: "ended by signal \(signal)")
        }
        if let lastResult {
            if lastResult.isError {
                return .failed(reason: lastResult.text ?? "the CLI reported an error")
            }
            if exit.status == 0 { return .completed }
            return .failed(reason: Self.statusReason(exit))
        }
        if Self.endsMidLine(events) {
            return .crashed(reason: "output stopped mid-line")
        }
        if exit.status == 0 {
            return .crashed(reason: "exited without a result")
        }
        return .failed(reason: Self.statusReason(exit))
    }

    /// The clean stop is S-18's. Until then this throws `AgentAdapterError.stopNotBuilt`.
    public func stop(_ session: AgentSession) async throws {
        throw AgentAdapterError.stopNotBuilt
    }

    /// Claude Code's usage, from its status line's `rate_limits`, is S-26's. Until then: nil.
    public func readUsage() async -> UsageSnapshot? { nil }

    // MARK: - Reasons

    private static func statusReason(_ exit: SessionExit) -> String {
        let status = exit.status.map { "exit status \($0)" } ?? "no exit status"
        let detail = exit.stderr.split(separator: "\n").first.map { ": \($0)" } ?? ""
        return status + detail
    }

    /// Whether the last line of output before the exit was a JSON object cut short.
    private static func endsMidLine(_ events: [SessionEvent]) -> Bool {
        for event in events.reversed() {
            switch event {
            case .exit, .tokens: continue
            case .raw(let line): return line.hasPrefix("{")
            default: return false
            }
        }
        return false
    }
}
