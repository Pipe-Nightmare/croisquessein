import Foundation

/// A config scenario (S-14): the real pipeline over a scratch copy of a fixture source, on a
/// clock the steps move by hand, with file events the steps emit. Paths are relative to the
/// scenario file's folder.
///
/// ```json
/// {
///   "start": "2026-12-10T12:00:00Z",
///   "source": "../source",
///   "canaryValue": "cq-0123456789abcdef01234567",
///   "settleSeconds": 60,
///   "steps": [{ "edit": "AGENTS.md" }, { "advance": 20 }, { "edit": "AGENTS.md" }, { "advance": 60 }]
/// }
/// ```
///
/// The copy is committed to a scratch git repository first, and both tools start configured
/// with `canaryValue`. An `edit` step appends a line to a file in the copy and reports it
/// changed; an `advance` step moves the clock. After each step the run waits for the pipeline
/// to settle, so a render due by then has happened.
public struct ConfigScenario: Codable, Equatable, Sendable {
    public struct Step: Codable, Equatable, Sendable {
        public var advance: Double?
        public var edit: String?

        public init(advance: Double? = nil, edit: String? = nil) {
            self.advance = advance
            self.edit = edit
        }
    }

    public var start: Date
    public var source: String
    public var canaryValue: String
    public var settleSeconds: Double?
    public var steps: [Step]
}

/// What a config scenario exports: each step with the clock's time, each render, and each tool's
/// canary after the last step. Paths inside the scratch folder are given relative to it.
public struct ConfigScenarioExport: Codable, Equatable, Sendable {
    public struct StepRecord: Codable, Equatable, Sendable {
        public var step: String
        public var clock: Date
    }

    public struct RenderExport: Codable, Equatable, Sendable {
        public struct Target: Codable, Equatable, Sendable {
            public var tool: Provider
            public var written: Bool
            public var reason: String?
            public var readsInPlace: Bool
        }

        public var renderedAt: Date
        public var commit: SourceCommit?
        public var canary: String
        public var targets: [Target]
    }

    public var scenario: String
    /// The canary both tools carried before the first step.
    public var initialCanary: String
    /// The source's commit before the first step.
    public var initialCommit: String?
    public var steps: [StepRecord]
    public var renders: [RenderExport]
    public var config: ConfigState
    public var eligibility: [String: String]
}

public enum ConfigScenarioError: Error, Equatable, CustomStringConvertible {
    case unreadable(path: String, reason: String)
    case badStep(index: Int)

    public var description: String {
        switch self {
        case .unreadable(let path, let reason): "cannot read config scenario \(path): \(reason)"
        case .badStep(let index): "step \(index + 1) sets none, or both, of advance and edit"
        }
    }
}

/// Runs a config scenario with real git and the real targets, in a scratch folder removed after.
public struct ConfigScenarioRunner: Sendable {
    public init() {}

    public func run(scenarioAt file: URL) async throws -> ConfigScenarioExport {
        let scenario: ConfigScenario
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            scenario = try decoder.decode(ConfigScenario.self, from: Data(contentsOf: file))
        } catch {
            throw ConfigScenarioError.unreadable(path: file.path, reason: "\(error)")
        }
        for (index, step) in scenario.steps.enumerated() where (step.advance == nil) == (step.edit == nil) {
            throw ConfigScenarioError.badStep(index: index)
        }
        let manager = FileManager.default
        let scratch = manager.temporaryDirectory
            .appendingPathComponent("croisquessein-config-scenario-\(UUID().uuidString)", isDirectory: true)
        let source = scratch.appendingPathComponent("source", isDirectory: true)
        let home = scratch.appendingPathComponent("home", isDirectory: true)
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: scratch) }
        try manager.copyItem(
            at: file.deletingLastPathComponent().appendingPathComponent(scenario.source, isDirectory: true)
                .standardizedFileURL,
            to: source)

        let git = Git(environment: [
            "PATH": "/usr/bin:/bin", "HOME": home.path, "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Croisquessein Scenario", "GIT_AUTHOR_EMAIL": "scenario@croisquessein.invalid",
            "GIT_COMMITTER_NAME": "Croisquessein Scenario", "GIT_COMMITTER_EMAIL": "scenario@croisquessein.invalid",
            "GIT_AUTHOR_DATE": "2026-12-10T12:00:00Z", "GIT_COMMITTER_DATE": "2026-12-10T12:00:00Z",
        ])
        try await git.run(["init", "--quiet", "--initial-branch=master"], in: source)
        try await git.run(["add", "--all"], in: source)
        try await git.run(["commit", "--quiet", "--no-verify", "--no-gpg-sign", "-m", "Config source"], in: source)
        let initialCommit = try await git.commit("HEAD", in: source)

        let clock = ScenarioClock(now: scenario.start)
        let store = try Store(folder: scratch.appendingPathComponent("store", isDirectory: true))
        let initial = CanaryValue(scenario.canaryValue)
        for provider in Provider.allCases {
            try await store.recordCanaryRender(initial, for: provider, at: clock.now)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: clock.now, asked: initial.value, answer: initial.value, passed: true, reason: nil),
                for: provider)
        }
        let events = ScenarioFileEvents()
        let draws = CanaryDraws()
        let settings = ConfigSettings(
            sourceFolder: source.path, settleSeconds: scenario.settleSeconds ?? ConfigSettings.defaultSettleSeconds)
        let pipeline = ConfigPipeline(
            settings: settings, home: home, store: store, clock: clock, events: events,
            commits: GitSourceCommitReader(git: git), newCanary: { draws.next() })
        try await pipeline.start()

        var steps: [ConfigScenarioExport.StepRecord] = []
        for step in scenario.steps {
            if let seconds = step.advance {
                clock.advance(by: seconds)
                steps.append(.init(step: "advance \(Self.format(seconds))s", clock: clock.now))
            } else if let edit = step.edit {
                let url = source.appendingPathComponent(edit)
                let handle = try FileHandle(forWritingTo: url)
                try handle.seekToEnd()
                try handle.write(contentsOf: Data("\nEdited at \(ISO8601Text.text(clock.now)).\n".utf8))
                try handle.close()
                steps.append(.init(step: "edit \(edit)", clock: clock.now))
                await events.emit([url.path])
            }
            await pipeline.settled()
        }
        await pipeline.stop()

        let renders = await pipeline.renders.map { render in
            ConfigScenarioExport.RenderExport(
                renderedAt: render.renderedAt, commit: render.commit, canary: render.canary.value,
                targets: Provider.allCases.compactMap { provider in
                    render.targets[provider].map {
                        .init(
                            tool: provider, written: $0.written,
                            reason: $0.reason.map { Self.relative($0, to: scratch) }, readsInPlace: $0.readsInPlace)
                    }
                })
        }
        var config = try await store.configState()
        if let source = config.render?.source { config.render?.source = Self.relative(source, to: scratch) }
        var eligibility: [String: String] = [:]
        for provider in Provider.allCases {
            eligibility[provider.rawValue] = try await store.canaryRecord(provider).eligibility.description
        }
        await store.close()
        return ConfigScenarioExport(
            scenario: file.deletingPathExtension().lastPathComponent, initialCanary: initial.value,
            initialCommit: initialCommit, steps: steps, renders: renders, config: config, eligibility: eligibility)
    }

    /// The export as written to disk: pretty, sorted keys, ISO 8601 times.
    public static func encode(_ export: ConfigScenarioExport) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(export)
    }

    private static func relative(_ text: String, to scratch: URL) -> String {
        [FilePaths.real(scratch.path), scratch.path].reduce(text) { $0.replacingOccurrences(of: $1 + "/", with: "") }
    }

    private static func format(_ seconds: Double) -> String {
        seconds.rounded() == seconds ? String(Int(seconds)) : String(seconds)
    }
}

/// A scenario's canary values: random-looking but the same on every run, so exports repeat.
private final class CanaryDraws: @unchecked Sendable {
    private let lock = NSLock()
    private var generator = SplitMix64(seed: 0x5EED_C0DE)

    func next() -> CanaryValue {
        lock.withLock { CanaryValue.random(using: &generator) }
    }
}

private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// The file events a scenario's `edit` steps emit; the dev tool does not link the test
/// support target's `FakeFileEvents`.
private final class ScenarioFileEvents: FileEvents, @unchecked Sendable {
    private let lock = NSLock()
    private var handlers: [UUID: @Sendable ([String]) async -> Void] = [:]

    func watch(_ folder: URL, onChange: @escaping @Sendable ([String]) async -> Void) throws -> any FileWatch {
        let id = UUID()
        lock.withLock { handlers[id] = onChange }
        return Watch { [weak self] in
            guard let self else { return }
            _ = lock.withLock { handlers.removeValue(forKey: id) }
        }
    }

    func emit(_ paths: [String]) async {
        let current = lock.withLock { Array(handlers.values) }
        for handler in current { await handler(paths) }
    }

    private struct Watch: FileWatch {
        let onStop: @Sendable () -> Void
        func stop() { onStop() }
    }
}
