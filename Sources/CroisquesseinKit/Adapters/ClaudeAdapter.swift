import Foundation

/// Claude Code, driven headless: `claude -p --output-format stream-json --verbose <prompt>` in the
/// item's worktree, its stream read by `ClaudeStreamParser` (SPEC.md, Accounts and CLI adapters).
///
/// The flags were checked against Claude Code's documentation on 2026-12-10
/// ([Run Claude Code programmatically](https://code.claude.com/docs/en/headless), "Stream
/// responses"): print mode is `-p`, and `--output-format stream-json` needs `--verbose` there.
///
/// The child gets only the names `policy` allows from `environment`, and nothing else of
/// Croisquessein's own, so no token in the app's environment reaches it; the adapter never reads,
/// copies or stores a provider token. Each path `policy` lists is opened with `--add-dir` (S-25).
/// A dispatched session runs with `--permission-mode bypassPermissions` (D-63, B-13).
public struct ClaudeAdapter: AgentAdapter, DiscussionAdapter {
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
    public let cliVersion: String?
    public let runner: any ProcessRunner
    public let clock: any CroisquesseinClock
    /// The child's whole environment. It needs a `PATH` (the CLI is a `#!/usr/bin/env` script) and
    /// a `HOME` (where Claude Code keeps its login).
    public let environment: [String: String]
    /// What the child may see: the variable names passed from `environment`, and the paths
    /// opened besides the worktree (Settings → Environment, S-25).
    public let policy: EnvironmentPolicy
    /// The time zone a stated reset such as `resets 3:45pm` is read in: the user's own.
    public let timeZone: TimeZone
    /// Where `readUsage()` reads the account's usage (S-26). Nil: it reports none.
    public let usage: ClaudeUsageSource?

    /// How `stop()` ends a session: the grace period after the interrupt (Settings → Runs).
    public let grace: Duration
    /// The session's verification stop, or nil when none is set.
    public let verification: (any VerificationAdapter)?

    public init(
        executable: URL, runner: any ProcessRunner, clock: any CroisquesseinClock,
        environment: [String: String], timeZone: TimeZone = .current, usage: ClaudeUsageSource? = nil,
        grace: Duration = StopSettings().grace, verification: (any VerificationAdapter)? = nil,
        cliVersion: String? = nil, policy: EnvironmentPolicy = EnvironmentPolicy(provider: .claudeCode)
    ) {
        self.executable = executable
        self.cliVersion = cliVersion
        self.runner = runner
        self.clock = clock
        self.environment = environment
        self.timeZone = timeZone
        self.usage = usage
        self.grace = grace
        self.verification = verification
        self.policy = policy
    }

    public var provider: Provider { .claudeCode }
    public var limitPatterns: LimitPatterns { Self.limitPatterns }

    /// The permission mode every dispatched session runs in. Print mode has nobody to approve a
    /// tool call, so in Claude Code's `default` mode every edit and shell command the user's own
    /// settings do not allow is refused, and no item can land (B-13). Greg ruled on 2026-12-15 that
    /// dispatched sessions run in `bypassPermissions`, the mode he runs his own sessions in
    /// ([D-63](../../../docs/decisions/D-63.md)).
    public static let permissionMode = "bypassPermissions"

    /// The command line after the executable: each path `policy` opens as `--add-dir <path>`, and
    /// a hand-off bundle's folder and the evidence folder the same way, the permission mode, print
    /// mode, the stream format, then the prompt with the bundle named at its end (S-22, B-13).
    /// The paths come first because `--add-dir` takes every value up to the next option, so a
    /// prompt straight after one would be read as a directory.
    public func arguments(for request: SessionRequest) -> [String] {
        policy.directoryArguments() + request.handoffDirectoryArguments + request.evidenceDirectoryArguments
            + (request.worker?.arguments ?? [])
            + ["--permission-mode", Self.permissionMode]
            + ["-p", "--output-format", "stream-json", "--verbose", request.fullPrompt]
    }

    public func launch(_ request: SessionRequest) throws -> AgentSession {
        var command = ProcessRequest(
            executable: executable, arguments: arguments(for: request),
            environment: policy.environment(from: environment), workingDirectory: request.worktree)
        command.tracksSessionIdentity = true
        let process = try runner.start(command)
        let clock = self.clock
        let parser = ClaudeStreamParser(patterns: limitPatterns, timeZone: timeZone, now: { clock.now })
        return AgentSession(item: request.item, process: process, parser: parser, worktree: request.worktree)
    }

    /// The canary's command line: the session's print-mode flags with `Canary.question` as the
    /// prompt. It only answers a question in an empty folder, so it keeps the user's own
    /// permission mode.
    public func canaryArguments() -> [String] {
        ["-p", "--output-format", "stream-json", "--verbose", Canary.question]
    }
    /// Asks for the canary headless in `folder`, an empty folder, so only the user-level rules
    /// and the canary file they import are loaded (S-13).
    public func canary(in folder: URL) throws -> AgentSession {
        let process = try runner.start(ProcessRequest(
            executable: executable, arguments: canaryArguments(), environment: policy.environment(from: environment),
            workingDirectory: folder))
        let clock = self.clock
        let parser = ClaudeStreamParser(patterns: limitPatterns, timeZone: timeZone, now: { clock.now })
        return AgentSession(item: Canary.item, process: process, parser: parser)
    }
    /// The permission mode a discussion runs in (S-145): `plan`, Claude Code's read-only mode, so the
    /// conversation can read but never edit a file or run a command. Never `bypassPermissions`.
    public static let discussionPermissionMode = "plan"

    /// A discussion turn's command line (S-145): `--resume <id>` to reopen the question's
    /// conversation, the read-only permission mode, print mode and the stream format, then the
    /// prompt. No `--add-dir`: the CLI sees the question's own folder and nothing else.
    public func discussionArguments(for request: DiscussionRequest) -> [String] {
        (request.conversation.map { ["--resume", $0] } ?? [])
            + ["--permission-mode", Self.discussionPermissionMode]
            + ["-p", "--output-format", "stream-json", "--verbose", request.prompt]
    }

    /// Starts one discussion turn in the question's folder (S-145).
    public func discuss(_ request: DiscussionRequest) throws -> AgentSession {
        let process = try runner.start(ProcessRequest(
            executable: executable, arguments: discussionArguments(for: request),
            environment: policy.environment(from: environment), workingDirectory: request.folder))
        let clock = self.clock
        let parser = ClaudeStreamParser(patterns: limitPatterns, timeZone: timeZone, now: { clock.now })
        return AgentSession(item: Self.discussionItem, process: process, parser: parser)
    }

    /// `SessionClassifier`'s rules, with a limit on standard error read as Claude Code states it.
    public func classifyExit(_ events: [SessionEvent], stopRequested: Bool) -> ExitClass {
        let clock = self.clock
        let parser = ClaudeStreamParser(patterns: limitPatterns, timeZone: timeZone, now: { clock.now })
        return SessionClassifier.classify(events, stopRequested: stopRequested, patterns: limitPatterns) {
            parser.notice(in: $0)
        }
    }

    /// The clean stop. Claude Code's headless documentation says to send `SIGINT` to end the turn
    /// in progress before stopping the process (Run Claude Code programmatically, "Stop a run with
    /// SIGTERM", read 2026-12-10), so the interrupt is the request to end the turn.
    @discardableResult
    public func stop(_ session: AgentSession) async -> StopReport {
        await CleanStop(clock: clock, grace: grace, verification: verification).stop(session)
    }

    /// The newest snapshot `usage` gives (`ClaudeUsageSource`), or nil without one.
    public func readUsage() async -> UsageSnapshot? { await usage?.read().snapshot }
}
