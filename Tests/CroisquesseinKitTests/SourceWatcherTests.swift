import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// 2026-12-10T12:00:00Z.
private let start = Date(timeIntervalSince1970: 1_796_904_000)

/// A commit reader that never runs git.
private struct FixedCommit: SourceCommitReader {
    func commit(of folder: URL) async -> SourceCommit? { SourceCommit(sha: "0123abcd", dirty: false) }
}

/// A copy of the fixture source shaped like `~/.claude`, a home for the targets and a store, in a
/// temporary folder removed afterwards.
private final class WatcherBench: @unchecked Sendable {
    let folder: URL
    let source: URL
    let home: URL
    let clock = ManualClock(now: start)
    let events = FakeFileEvents()
    let store: Store
    init() throws {
        let manager = FileManager.default
        folder = manager.temporaryDirectory
            .appendingPathComponent("croisquessein-watcher-\(UUID().uuidString)", isDirectory: true)
        source = folder.appendingPathComponent("source", isDirectory: true)
        home = folder.appendingPathComponent("home", isDirectory: true)
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        try manager.copyItem(at: Repository.fixture("source"), to: source)
        store = try Store(folder: folder.appendingPathComponent("store", isDirectory: true))
    }
    func write(_ text: String, to relative: String) throws {
        let url = source.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    func path(_ relative: String) -> String { source.appendingPathComponent(relative).path }
    deinit {
        try? FileManager.default.removeItem(at: folder)
    }
}

/// What Claude Code and running sessions write under `~/.claude` every few seconds. None of it is
/// read by a render.
private let sessionChurn = [
    "history.jsonl",
    "projects/-Users-greg-Projects/0b6f4c2e-5d1a-4b7e-9c3a-2f8e1d7a6b5c.jsonl",
    "projects/-Users-greg-Projects/memory/MEMORY.md",
    "sessions/0b6f4c2e.json",
    "shell-snapshots/snapshot-zsh-1796904000.sh",
    "todos/0b6f4c2e-agent.json",
    "statsig/statsig.cached.evaluations.json",
    "notes.md",
]

/// B-09: the watcher counted every file under the source, so session transcripts in `~/.claude`
/// restarted the settle time every few seconds and no render happened while any session ran.
@Suite(.timeLimit(.minutes(1))) struct SourceWatcherTests {
    @Test func aTranscriptOrSessionFileUnderTheSourceIsNotRelevant() throws {
        let bench = try WatcherBench()
        let watcher = SourceWatcher(events: bench.events, source: ConfigSource(folder: bench.source), home: bench.home)
        for relative in sessionChurn + ["CODEX.md"] {
            #expect(!watcher.isRelevant(bench.path(relative)), "\(relative)")
        }
    }

    @Test func everyFileARenderReadsIsRelevantImportsIncluded() throws {
        let bench = try WatcherBench()
        // As in `~/.claude`: the source is the home's `.claude`, imported by a home path.
        let source = bench.home.appendingPathComponent(".claude", isDirectory: true)
        try FileManager.default.moveItem(at: bench.source, to: source)
        try Data("@~/.claude/AGENTS.md\n@more/claude-only.md\n@~/.claude/croisquessein-canary.md\n".utf8)
            .write(to: source.appendingPathComponent("CLAUDE.md"))
        let more = source.appendingPathComponent("more", isDirectory: true)
        try FileManager.default.createDirectory(at: more, withIntermediateDirectories: true)
        try Data("Claude-only rule.\n@deeper.md\n@not-yet.md\n".utf8).write(to: more.appendingPathComponent("claude-only.md"))
        try Data("A deeper rule.\n".utf8).write(to: more.appendingPathComponent("deeper.md"))
        let watcher = SourceWatcher(
            events: bench.events, source: ConfigSource(folder: source, codexOverrideFile: "CODEX.md"), home: bench.home,
            ignoring: [source.appendingPathComponent("croisquessein-canary.md")])
        for relative in ["AGENTS.md", "CLAUDE.md", "CODEX.md", "more/claude-only.md", "more/deeper.md", "more/not-yet.md",
                         "skills/check-links/SKILL.md", "skills/new", ".git/HEAD", ".git/refs/heads/master",
                         ".git/packed-refs"] {
            #expect(watcher.isRelevant(source.appendingPathComponent(relative).path), "\(relative)")
        }
        for relative in sessionChurn + ["more/unimported.md", "croisquessein-canary.md", ".git/index", "skills/.DS_Store"] {
            #expect(!watcher.isRelevant(source.appendingPathComponent(relative).path), "\(relative)")
        }
    }

    @Test func aRulesEditRendersOnTimeWhileSessionsKeepWritingTranscripts() async throws {
        let bench = try WatcherBench()
        let pipeline = ConfigPipeline(
            settings: ConfigSettings(sourceFolder: bench.source.path), home: bench.home, store: bench.store,
            clock: bench.clock, events: bench.events, commits: FixedCommit())
        try await pipeline.start()
        await bench.events.emit("AGENTS.md", in: bench.source)
        await pipeline.settled()
        // A transcript line every five seconds for two minutes.
        for tick in 0..<24 {
            bench.clock.advance(by: .seconds(5))
            await pipeline.settled()
            await bench.events.emit(sessionChurn[tick % sessionChurn.count], in: bench.source)
            await pipeline.settled()
        }
        #expect(await pipeline.renders.map(\.renderedAt) == [start.addingTimeInterval(60)])
        await pipeline.stop()
    }
}
