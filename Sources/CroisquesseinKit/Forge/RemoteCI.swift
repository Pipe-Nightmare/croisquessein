import Foundation

/// Settings → Remote CI: the command that prints the account's remote CI queue, and how often it
/// is read. Stored as JSON under `remoteCI.settings` in the `settings` table. An empty command
/// means not set, and every runner kind reads "no data".
public struct RemoteCISettings: Codable, Equatable, Sendable {
    /// The `settings` key the value is stored under.
    public static let settingKey = "remoteCI.settings"
    /// SPEC's "every few minutes".
    public static let defaultIntervalMinutes = 3
    public static let defaultThreshold = 5
    public static let defaultRunnerKind = "macos-latest"

    /// A command line run by `/bin/sh -c`, as the work-source commands are.
    public var command: String
    /// Minutes between reads.
    public var intervalMinutes: Int

    /// New work is held while more than this many jobs are queued for its runner.
    public var threshold: Int
    /// Explicit runner kinds, keyed by the repository name in the work source.
    public var repositoryRunners: [String: String]

    public init(
        command: String = "", intervalMinutes: Int = RemoteCISettings.defaultIntervalMinutes,
        threshold: Int = RemoteCISettings.defaultThreshold, repositoryRunners: [String: String] = [:]
    ) {
        self.command = command
        self.intervalMinutes = intervalMinutes
        self.threshold = max(0, threshold)
        self.repositoryRunners = repositoryRunners
    }

    public func runnerKind(for repository: String) -> String {
        let kind = repositoryRunners[repository]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return kind.isEmpty ? Self.defaultRunnerKind : kind
    }

    /// Settings stored before a field existed read it as its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        command = try container.decodeIfPresent(String.self, forKey: .command) ?? ""
        intervalMinutes = try container.decodeIfPresent(Int.self, forKey: .intervalMinutes)
            ?? Self.defaultIntervalMinutes
        threshold = max(0, try container.decodeIfPresent(Int.self, forKey: .threshold) ?? Self.defaultThreshold)
        repositoryRunners = try container.decodeIfPresent([String: String].self, forKey: .repositoryRunners) ?? [:]
    }

    private enum CodingKeys: String, CodingKey {
        case command, intervalMinutes, threshold, repositoryRunners
    }

    public var isSet: Bool { !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The time between reads, at least a minute.
    public var interval: Duration { .seconds(max(1, intervalMinutes) * 60) }
}

/// The account's remote CI queue (SPEC.md, Remote CI): reads the remote CI command every
/// interval on the injected clock and holds the newest good reading as `state`. A read that
/// fails keeps the last good reading, marked stale with its age, and records why.
public actor RemoteCI {
    public private(set) var state: RemoteCIState
    private var settings: RemoteCISettings
    private var adapter: (any RemoteCIAdapter)?
    private let makeAdapter: @Sendable (String) -> any RemoteCIAdapter
    private let clock: any CroisquesseinClock
    /// When the command was last run, good or not. A failing command waits its interval too.
    private var lastAttempt: Date?
    private var commandGeneration = 0

    /// Reads the command in `settings` through `runner`, in `home`, on `clock`.
    public init(
        settings: RemoteCISettings, runner: any ProcessRunner = SystemProcessRunner(),
        clock: any CroisquesseinClock = SystemClock(), home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.init(settings: settings, clock: clock) { line in
            RemoteCICommandAdapter(commandLine: line, runner: runner, clock: clock, home: home)
        }
    }

    /// Reads through the adapter `makeAdapter` gives for the settings' command line.
    public init(
        settings: RemoteCISettings, clock: any CroisquesseinClock,
        makeAdapter: @escaping @Sendable (String) -> any RemoteCIAdapter
    ) {
        self.settings = settings
        self.clock = clock
        self.makeAdapter = makeAdapter
        adapter = settings.isSet ? makeAdapter(settings.command) : nil
        state = RemoteCIState(read: CommandRead(isSet: settings.isSet), threshold: settings.threshold)
    }

    /// Takes new settings. A changed command is read afresh, so its old reading is dropped and
    /// the next `readIfDue()` reads at once.
    public func update(_ settings: RemoteCISettings) {
        if settings.command != self.settings.command {
            commandGeneration += 1
            adapter = settings.isSet ? makeAdapter(settings.command) : nil
            state = RemoteCIState(read: CommandRead(isSet: settings.isSet))
            lastAttempt = nil
        }
        state.threshold = settings.threshold
        self.settings = settings
    }

    /// When the next read is due: now if the command has not run yet, else an interval after
    /// it last ran.
    public var nextReadAt: Date {
        lastAttempt.map { $0.addingTimeInterval(settings.interval.timeInterval) } ?? clock.now
    }

    /// Reads the command if an interval has passed since it last ran (or it never has).
    @discardableResult
    public func readIfDue() async -> RemoteCIState {
        guard adapter != nil, clock.now >= nextReadAt else { return state }
        return await refresh()
    }

    /// Reads the command once now, if one is set. A good read replaces the reading; a failure
    /// keeps it and records why.
    @discardableResult
    public func refresh() async -> RemoteCIState {
        guard let adapter else { return state }
        let generation = commandGeneration
        lastAttempt = clock.now
        let result = await adapter.read()
        guard generation == commandGeneration, !Task.isCancelled else { return state }
        let now = clock.now
        switch result {
        case .success(let output):
            state.reading = RemoteCIReading(observedAt: now, runnerKinds: output.runnerKinds, refused: output.refused)
            state.read = CommandRead(isSet: true, readAt: now)
        case .failure(let problem):
            state.read.failure = CommandFailure(at: now, problem: problem)
        }
        return state
    }

    /// Reads whenever a read is due, sleeping on the clock between reads, until cancelled. With
    /// no command set it looks again each interval, so a command set later is picked up.
    public func run() async {
        while !Task.isCancelled {
            await readIfDue()
            let wake = adapter == nil ? clock.now.addingTimeInterval(settings.interval.timeInterval) : nextReadAt
            do { try await clock.sleep(until: wake) } catch { return }
        }
    }
}

// MARK: - Store

extension Store {
    /// Settings → Remote CI, or no command and the default interval until the user sets them.
    public func remoteCISettings() throws -> RemoteCISettings {
        guard let text = try setting(RemoteCISettings.settingKey) else { return RemoteCISettings() }
        return try JSONDecoder().decode(RemoteCISettings.self, from: Data(text.utf8))
    }

    public func setRemoteCISettings(_ settings: RemoteCISettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: RemoteCISettings.settingKey)
    }
}
