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
/// The child gets exactly `environment` and nothing of Croisquessein's own, so no token in the
/// app's environment reaches it; the adapter never reads, copies or stores a provider token.
/// S-25 narrows `environment` to the adapter's allowlist.
public struct CodexAdapter: AgentAdapter {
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
    public let runner: any ProcessRunner
    public let clock: any CroisquesseinClock
    /// The child's whole environment. It needs a `PATH` and a `HOME` (where Codex keeps its login
    /// and session logs).
    public let environment: [String: String]
    /// The time zone a stated reset such as `try again at 3:45 PM` is read in: the user's own,
    /// as Codex writes it in local time.
    public let timeZone: TimeZone
    /// Where `readUsage()` reads the account's usage (S-26). Nil: it reports none.
    public let usage: CodexUsageSource?

    public init(
        executable: URL, runner: any ProcessRunner, clock: any CroisquesseinClock,
        environment: [String: String], timeZone: TimeZone = .current, usage: CodexUsageSource? = nil
    ) {
        self.executable = executable
        self.runner = runner
        self.clock = clock
        self.environment = environment
        self.timeZone = timeZone
        self.usage = usage
    }

    public var provider: Provider { .codex }
    public var limitPatterns: LimitPatterns { Self.limitPatterns }

    /// The command line after the executable: `exec --json`, then the prompt with any hand-off
    /// bundle named at its end.
    public func arguments(for request: SessionRequest) -> [String] {
        ["exec", "--json", request.fullPrompt]
    }

    public func launch(_ request: SessionRequest) throws -> AgentSession {
        let process = try runner.start(ProcessRequest(
            executable: executable, arguments: arguments(for: request),
            environment: environment, workingDirectory: request.worktree))
        let clock = self.clock
        let parser = CodexEventParser(patterns: limitPatterns, timeZone: timeZone, now: { clock.now })
        return AgentSession(item: request.item, process: process, parser: parser)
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
            executable: executable, arguments: canaryArguments(), environment: environment, workingDirectory: folder))
        let clock = self.clock
        let parser = CodexEventParser(patterns: limitPatterns, timeZone: timeZone, now: { clock.now })
        return AgentSession(item: Canary.item, process: process, parser: parser)
    }
    /// `SessionClassifier`'s rules, with a limit on standard error read as Codex states it.
    public func classifyExit(_ events: [SessionEvent], stopRequested: Bool) -> ExitClass {
        let clock = self.clock
        let parser = CodexEventParser(patterns: limitPatterns, timeZone: timeZone, now: { clock.now })
        return SessionClassifier.classify(events, stopRequested: stopRequested, patterns: limitPatterns) {
            parser.notice(in: $0)
        }
    }

    /// The clean stop is S-18's. Until then this throws `AgentAdapterError.stopNotBuilt`.
    public func stop(_ session: AgentSession) async throws {
        throw AgentAdapterError.stopNotBuilt
    }

    /// The newest snapshot `usage` gives (`CodexUsageSource`), or nil without one.
    public func readUsage() async -> UsageSnapshot? { await usage?.read().snapshot }
}
