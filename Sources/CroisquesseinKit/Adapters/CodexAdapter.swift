import Foundation

/// Codex, driven headless: `codex exec --json <prompt>` in the item's worktree, its JSON Lines
/// read by `CodexEventParser` (SPEC.md, Accounts and CLI adapters).
///
/// The command was checked against Codex's documentation on 2026-12-10
/// ([Non-interactive mode](https://learn.chatgpt.com/docs/non-interactive-mode)): `codex exec`
/// takes the prompt as its argument, and `--json` turns standard output into one JSON event per
/// line. The sandbox and approval settings are the user's, from the config Croisquessein
/// renders; the adapter adds none.
///
/// The child gets only the names `policy` allows from `environment`, and nothing else of
/// Croisquessein's own, so no token in the app's environment reaches it; the adapter never reads,
/// copies or stores a provider token. Each path `policy` lists is opened with `--add-dir` (S-25).
public struct CodexAdapter: AgentAdapter, DiscussionAdapter {
    /// What means "out of quota" for Codex. Each entry is quoted from Codex's own source,
    /// `codex-rs/protocol/src/error.rs` at
    /// https://github.com/openai/codex/blob/d87c8990222a2310c8bd40ab4b0af1976b561331/codex-rs/protocol/src/error.rs
    /// (read 2026-12-10):
    ///
    /// - "You've hit your usage limit": every `UsageLimitReachedError` message starts so (written
    ///   with a curly apostrophe, which matching straightens), followed by `Try again at <time>.`,
    ///   `or try again at <time>.` or `Try again later.`
    /// - "Quota exceeded. Check your plan and billing details.": `CodexErr::QuotaExceeded`.
    /// - No error code or exit status: `codex exec --json` reports these as text in `error` and
    ///   `turn.failed` events, and no exit status is documented for them.
    public static let limitPatterns = LimitPatterns(
        phrases: [
            "You've hit your usage limit",
            "Quota exceeded. Check your plan and billing details.",
        ],
        errorCodes: [],
        exitCodes: []
    )

    /// The `codex` executable, as `CLILocator` found it.
    public let executable: URL
    public let cliVersion: String?
    public let runner: any ProcessRunner
    public let clock: any CroisquesseinClock
    /// The child's whole environment. It needs a `PATH` and a `HOME` (where Codex keeps its login
    /// and session logs).
    public let environment: [String: String]
    /// What the child may see: the variable names passed from `environment`, and the paths
    /// opened besides the worktree (Settings → Environment, S-25).
    public let policy: EnvironmentPolicy
    /// The time zone a stated reset such as `try again at 3:45 PM` is read in: the user's own,
    /// as Codex writes it in local time.
    public let timeZone: TimeZone
    /// Where `readUsage()` reads the account's usage (S-26). Nil: it reports none.
    public let usage: CodexUsageSource?

    /// How `stop()` ends a session: the grace period after the interrupt (Settings → Runs).
    public let grace: Duration
    /// The session's verification stop, or nil when none is set.
    public let verification: (any VerificationAdapter)?

    public init(
        executable: URL, runner: any ProcessRunner, clock: any CroisquesseinClock,
        environment: [String: String], timeZone: TimeZone = .current, usage: CodexUsageSource? = nil,
        grace: Duration = StopSettings().grace, verification: (any VerificationAdapter)? = nil,
        cliVersion: String? = nil, policy: EnvironmentPolicy = EnvironmentPolicy(provider: .codex)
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

    public var provider: Provider { .codex }
    public var limitPatterns: LimitPatterns { Self.limitPatterns }

    /// The command line after the executable: `exec --json`, each path `policy` opens as
    /// `--add-dir <path>`, and a hand-off bundle's folder and the evidence folder the same way, then
    /// the prompt with the bundle named at its end (S-22, B-13). Sandbox and approval settings stay
    /// the user's Codex config: D-63 ruled only on Claude Code's mode.
    public func arguments(for request: SessionRequest) -> [String] {
        ["exec", "--json"] + policy.directoryArguments() + request.handoffDirectoryArguments
            + request.evidenceDirectoryArguments + (request.worker?.arguments ?? []) + [request.fullPrompt]
    }

    public func launch(_ request: SessionRequest) throws -> AgentSession {
        var command = ProcessRequest(
            executable: executable, arguments: arguments(for: request),
            environment: policy.environment(from: environment), workingDirectory: request.worktree)
        command.tracksSessionIdentity = true
        let process = try runner.start(command)
        let clock = self.clock
        let parser = CodexEventParser(patterns: limitPatterns, timeZone: timeZone, now: { clock.now })
        return AgentSession(item: request.item, process: process, parser: parser, worktree: request.worktree)
    }

    /// The canary's command line: `exec --json --skip-git-repo-check` and `Canary.question`. The
    /// canary runs in an empty folder that is not a git repository, which `codex exec` refuses
    /// without `--skip-git-repo-check` (Non-interactive mode, "Codex requires commands to run inside
    /// a Git repository", read 2026-12-10).
    public func canaryArguments() -> [String] {
        ["exec", "--json", "--skip-git-repo-check", Canary.question]
    }
    /// Asks for the canary headless in `folder`, an empty folder, so only the global rules in
    /// `~/.codex/AGENTS.md` are loaded (S-13).
    public func canary(in folder: URL) throws -> AgentSession {
        let process = try runner.start(ProcessRequest(
            executable: executable, arguments: canaryArguments(), environment: policy.environment(from: environment),
            workingDirectory: folder))
        let clock = self.clock
        let parser = CodexEventParser(patterns: limitPatterns, timeZone: timeZone, now: { clock.now })
        return AgentSession(item: Canary.item, process: process, parser: parser)
    }
    /// A discussion turn's command line (S-145). A first turn is `exec --json` in the read-only
    /// sandbox; a follow-up is `exec resume --json <id>`, which takes no `--sandbox`, so the same
    /// policy is set with `-c sandbox_mode="read-only"` (`codex exec --help` and `codex exec resume
    /// --help`, 0.173.0, read 2026-12-17). The question's folder is no git repository, hence
    /// `--skip-git-repo-check`. The user's own sandbox setting is overridden only for this turn.
    public func discussionArguments(for request: DiscussionRequest) -> [String] {
        if let conversation = request.conversation {
            return ["exec", "resume", "--json", "--skip-git-repo-check", "-c", #"sandbox_mode="read-only""#,
                    conversation, request.prompt]
        }
        return ["exec", "--json", "--skip-git-repo-check", "--sandbox", "read-only", request.prompt]
    }

    /// Starts one discussion turn in the question's folder (S-145).
    public func discuss(_ request: DiscussionRequest) throws -> AgentSession {
        let process = try runner.start(ProcessRequest(
            executable: executable, arguments: discussionArguments(for: request),
            environment: policy.environment(from: environment), workingDirectory: request.folder))
        let clock = self.clock
        let parser = CodexEventParser(patterns: limitPatterns, timeZone: timeZone, now: { clock.now })
        return AgentSession(item: Self.discussionItem, process: process, parser: parser)
    }

    /// `SessionClassifier`'s rules, with a limit on standard error read as Codex states it.
    public func classifyExit(_ events: [SessionEvent], stopRequested: Bool) -> ExitClass {
        let clock = self.clock
        let parser = CodexEventParser(patterns: limitPatterns, timeZone: timeZone, now: { clock.now })
        return SessionClassifier.classify(events, stopRequested: stopRequested, patterns: limitPatterns) {
            parser.notice(in: $0)
        }
    }

    /// The clean stop. Codex's non-interactive documentation names no other way to end a
    /// `codex exec` turn (read 2026-12-10), and its standard input is `/dev/null`, so the interrupt
    /// (Ctrl-C's `SIGINT`) is the request to end the turn.
    @discardableResult
    public func stop(_ session: AgentSession) async -> StopReport {
        await CleanStop(clock: clock, grace: grace, verification: verification).stop(session)
    }

    /// The newest snapshot `usage` gives (`CodexUsageSource`), or nil without one.
    public func readUsage() async -> UsageSnapshot? { await usage?.read().snapshot }
}
