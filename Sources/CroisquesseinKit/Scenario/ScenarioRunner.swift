import Foundation

/// A scenario: one account's adapter run against a fake CLI and a fixture stream, on a clock the
/// steps move by hand (SLICES.md, "A scenario run"). Paths are relative to the scenario file's
/// folder. Nothing in the format is provider-specific.
///
/// ```json
/// {
///   "account": "claude-code",
///   "item": "S-900",
///   "prompt": "Add a greeting to README.md.",
///   "stream": "../streams/claude-complete.jsonl",
///   "bin": "../bin",
///   "start": "2026-12-10T12:00:00Z",
///   "timeZone": "UTC",
///   "steps": [{ "advance": 30 }, { "run": true }]
/// }
/// ```
public struct Scenario: Codable, Equatable, Sendable {
    /// One step, in order: move the clock forward `advance` seconds, or `run` a session to its exit.
    public struct Step: Codable, Equatable, Sendable {
        public var advance: Double?
        public var run: Bool?
        public init(advance: Double? = nil, run: Bool? = nil) {
            self.advance = advance
            self.run = run
        }
    }

    public var account: Provider
    public var item: String
    public var prompt: String
    /// The fixture stream the fake CLI replays.
    public var stream: String
    /// The fake CLIs' folder. The CLI is always taken from here, never from a search path.
    public var bin: String
    /// The clock's starting time, ISO 8601.
    public var start: Date
    /// The time zone stated resets are read in. Default UTC, so exports are the same anywhere.
    public var timeZone: String?
    public var steps: [Step]
}

/// What a scenario run exports: every step with the clock's time, and each session's launch,
/// events, summary and exit class.
public struct ScenarioExport: Codable, Equatable, Sendable {
    public struct StepRecord: Codable, Equatable, Sendable {
        public var step: String
        public var clock: Date
    }

    public struct SessionRecord: Codable, Equatable, Sendable {
        public var item: String
        public var executable: String
        public var arguments: [String]
        public var workingDirectory: String
        public var startedAt: Date
        public var endedAt: Date
        public var events: [SessionEvent]
        /// Every message's text, in order.
        public var messages: [String]
        /// Every tool call's name, in order.
        public var toolCalls: [String]
        public var tokens: TokenCounts
        public var exit: ExitClass
    }

    public var scenario: String
    public var account: Provider
    /// The temporary worktree the sessions ran in. Removed after the run.
    public var worktree: String
    public var steps: [StepRecord]
    public var sessions: [SessionRecord]
}

public enum ScenarioError: Error, Equatable, CustomStringConvertible {
    case unreadable(path: String, reason: String)
    case badStep(index: Int)
    case noAdapter(Provider)
    case missingCLI(path: String)

    public var description: String {
        switch self {
        case .unreadable(let path, let reason): "cannot read scenario \(path): \(reason)"
        case .badStep(let index): "step \(index + 1) is neither an advance nor a run"
        case .noAdapter(let provider): "no adapter for \(provider.displayName) yet"
        case .missingCLI(let path): "no fake CLI at \(path)"
        }
    }
}

/// Runs a scenario with the real adapter through `runner` (by default `SystemProcessRunner`, so
/// the fake CLI really runs), in a fresh temporary worktree, on a `ScenarioClock`.
public struct ScenarioRunner: Sendable {
    public let runner: any ProcessRunner

    public init(runner: any ProcessRunner = SystemProcessRunner()) {
        self.runner = runner
    }

    public func run(scenarioAt file: URL) async throws -> ScenarioExport {
        let scenario: Scenario
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            scenario = try decoder.decode(Scenario.self, from: Data(contentsOf: file))
        } catch {
            throw ScenarioError.unreadable(path: file.path, reason: "\(error)")
        }
        let folder = file.deletingLastPathComponent()
        let bin = folder.appendingPathComponent(scenario.bin, isDirectory: true).standardizedFileURL
        let stream = folder.appendingPathComponent(scenario.stream).standardizedFileURL
        let executable = bin.appendingPathComponent(scenario.account.executableName)
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw ScenarioError.missingCLI(path: executable.path)
        }

        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-scenario-\(UUID().uuidString)", isDirectory: true)
        let worktree = scratch.appendingPathComponent("worktree", isDirectory: true)
        let home = scratch.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let clock = ScenarioClock(now: scenario.start)
        let environment = [
            "PATH": "\(bin.path):/usr/bin:/bin",
            "HOME": home.path,
            "CROISQUESSEIN_FIXTURE": stream.path,
        ]
        let timeZone = TimeZone(identifier: scenario.timeZone ?? "UTC") ?? TimeZone(identifier: "UTC")!
        let adapter: any AgentAdapter
        switch scenario.account {
        case .claudeCode:
            adapter = ClaudeAdapter(
                executable: executable, runner: runner, clock: clock, environment: environment, timeZone: timeZone)
        case .codex:
            throw ScenarioError.noAdapter(.codex)
        }

        var steps: [ScenarioExport.StepRecord] = []
        var sessions: [ScenarioExport.SessionRecord] = []
        for (index, step) in scenario.steps.enumerated() {
            if let seconds = step.advance, step.run == nil {
                clock.advance(by: seconds)
                steps.append(.init(step: "advance \(Self.format(seconds))s", clock: clock.now))
            } else if step.run == true, step.advance == nil {
                steps.append(.init(step: "run", clock: clock.now))
                let request = SessionRequest(item: scenario.item, prompt: scenario.prompt, worktree: worktree)
                let startedAt = clock.now
                let events = await (try adapter.launch(request)).allEvents()
                sessions.append(Self.record(
                    request: request, executable: executable, adapter: adapter, events: events,
                    startedAt: startedAt, endedAt: clock.now))
            } else {
                throw ScenarioError.badStep(index: index)
            }
        }
        return ScenarioExport(
            scenario: file.deletingPathExtension().lastPathComponent, account: scenario.account,
            worktree: worktree.path, steps: steps, sessions: sessions)
    }

    /// The export as written to disk: pretty, sorted keys, ISO 8601 times.
    public static func encode(_ export: ScenarioExport) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(export)
    }

    private static func record(
        request: SessionRequest, executable: URL, adapter: any AgentAdapter, events: [SessionEvent],
        startedAt: Date, endedAt: Date
    ) -> ScenarioExport.SessionRecord {
        var messages: [String] = []
        var toolCalls: [String] = []
        var tokens = TokenCounts.zero
        for event in events {
            switch event {
            case .message(let text): messages.append(text)
            case .toolCall(_, let name, _): toolCalls.append(name)
            case .tokens(let counts): tokens = tokens + counts
            default: break
            }
        }
        return ScenarioExport.SessionRecord(
            item: request.item, executable: executable.path, arguments: adapter.arguments(for: request),
            workingDirectory: request.worktree.path, startedAt: startedAt, endedAt: endedAt, events: events,
            messages: messages, toolCalls: toolCalls, tokens: tokens,
            exit: adapter.classifyExit(events, stopRequested: false))
    }

    private static func format(_ seconds: Double) -> String {
        seconds.rounded() == seconds ? String(Int(seconds)) : String(seconds)
    }
}

/// The clock a scenario runs on: it moves only when a step advances it, like the test suite's
/// `ManualClock`, which lives in the test-support target the dev tool does not link.
public final class ScenarioClock: CroisquesseinClock, @unchecked Sendable {
    private struct Sleeper {
        let deadline: Date
        let continuation: CheckedContinuation<Void, Never>
    }

    private let lock = NSLock()
    private var current: Date
    private var sleepers: [Sleeper] = []

    public init(now: Date) {
        current = now
    }

    public var now: Date { lock.withLock { current } }

    /// Suspends until a step advances the clock to `deadline`. Cancellation is checked when it
    /// resumes.
    public func sleep(until deadline: Date) async throws {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let due: Bool = lock.withLock {
                if deadline <= current { return true }
                sleepers.append(Sleeper(deadline: deadline, continuation: continuation))
                return false
            }
            if due { continuation.resume() }
        }
        try Task.checkCancellation()
    }

    /// Moves the clock forward by `seconds` and wakes every sleeper now due.
    public func advance(by seconds: TimeInterval) {
        let due: [Sleeper] = lock.withLock {
            current = current.addingTimeInterval(max(0, seconds))
            let due = sleepers.filter { $0.deadline <= current }
            sleepers.removeAll { $0.deadline <= current }
            return due
        }
        due.forEach { $0.continuation.resume() }
    }
}
