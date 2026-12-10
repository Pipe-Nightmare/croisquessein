import Foundation

/// What a headless session is started with: the item it works, the worker brief it is given, the
/// worktree it runs in and, when it resumes another session's work, that session's hand-off
/// bundle.
public struct SessionRequest: Equatable, Sendable {
    /// The item's id, for example `S-16`.
    public var item: String
    /// The worker brief, passed to the CLI as its prompt.
    public var prompt: String
    /// The item's worktree: the CLI's working directory.
    public var worktree: URL
    /// A hand-off bundle to resume from (S-22 writes them). Nil for a fresh start.
    public var handoff: URL?

    public init(item: String, prompt: String, worktree: URL, handoff: URL? = nil) {
        self.item = item
        self.prompt = prompt
        self.worktree = worktree
        self.handoff = handoff
    }
}

/// A started session. `events` streams what it does, ending with `.exit` once its process has
/// ended. The stream has one reader.
public struct AgentSession: Sendable {
    public let item: String
    /// The CLI's process group, never Croisquessein's own.
    public let processGroup: Int32
    public let events: AsyncStream<SessionEvent>

    public init(item: String, processGroup: Int32, events: AsyncStream<SessionEvent>) {
        self.item = item
        self.processGroup = processGroup
        self.events = events
    }

    /// Reads every event until the session has ended.
    public func allEvents() async -> [SessionEvent] {
        var events: [SessionEvent] = []
        for await event in self.events { events.append(event) }
        return events
    }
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

/// An account's usage as an adapter reads it. S-26 fills it in; until then no adapter reports one.
public struct UsageSnapshot: Equatable, Sendable {
    /// Where the figure came from (SPEC.md, Usage ledger and session rules).
    public enum Source: String, Equatable, Sendable {
        case reported, estimated, inferred
    }

    public var source: Source

    public init(source: Source) {
        self.source = source
    }
}

/// One provider's CLI, driven headless (SPEC.md, Adapter interface). Every external command runs
/// through a `ProcessRunner` and every timestamp reads a `CroisquesseinClock`, so tests point an
/// adapter at the fake CLIs in `Tests/Fixtures/bin` on a `ManualClock`.
///
/// The interface's `renderConfig(source)` is the render target in `Config/` (S-11, S-12), and
/// `canary()` arrives with S-13.
public protocol AgentAdapter: Sendable {
    var provider: Provider { get }
    /// What means "out of quota" for this CLI.
    var limitPatterns: LimitPatterns { get }
    /// The command line `launch` passes after the executable, so an export can show it.
    func arguments(for request: SessionRequest) -> [String]
    /// Starts a headless session in `request.worktree`.
    func launch(_ request: SessionRequest) throws -> AgentSession
    /// How a session ended, from all of its events (the last is `.exit`). `stopRequested` is true
    /// when Croisquessein asked the session to stop.
    func classifyExit(_ events: [SessionEvent], stopRequested: Bool) -> ExitClass
    /// Ends `session` at a clean point, never with a bare kill (SPEC.md, Safety). S-18 builds it;
    /// until then every adapter throws `AgentAdapterError.stopNotBuilt`.
    func stop(_ session: AgentSession) async throws
    /// The account's best usage snapshot. Empty (nil) until S-26.
    func readUsage() async -> UsageSnapshot?
}

public enum AgentAdapterError: Error, Equatable, CustomStringConvertible {
    /// The clean stop is S-18's and has not been built.
    case stopNotBuilt

    public var description: String {
        switch self {
        case .stopNotBuilt: "the clean stop is not built yet (S-18)"
        }
    }
}
