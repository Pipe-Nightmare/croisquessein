import Foundation

public enum RefusedPushScenario {
    public struct Session: Codable, Equatable, Sendable {
        var item: String
        var stream: String
        var agentsOnly: Bool? = nil
    }

    public struct Result: Codable, Equatable, Sendable {
        public var friction: [SessionFriction]
        public var candidates: [ImprovementCandidate]
    }

    /// Replays fixture tool results through the same exit capture used by the app. No command
    /// reported by the stream is run.
    static func run(_ sessions: [Session], folder: URL, scratch: URL, clock: ScenarioClock) async throws -> Result {
        let store = try Store(folder: scratch.appendingPathComponent("store"))
        let capture = ExitCapture(
            git: Git(environment: ["HOME": scratch.path, "GIT_CONFIG_NOSYSTEM": "1"]),
            store: store, clock: clock, settings: CaptureSettings(tailLines: 1),
            runFolder: RunFolder(root: scratch.appendingPathComponent("runs"), startedAt: clock.now))
        for (index, session) in sessions.enumerated() {
            let worktree = scratch.appendingPathComponent("worktree-\(index)", isDirectory: true)
            try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
            try Data().write(to: worktree.appendingPathComponent("AGENTS.md"))
            if session.agentsOnly != true {
                try Data().write(to: worktree.appendingPathComponent("CLAUDE.md"))
            }
            let lines = try String(contentsOf: folder.appendingPathComponent(session.stream), encoding: .utf8)
                .split(whereSeparator: \.isNewline).map(String.init)
            var parser = ClaudeStreamParser(now: { clock.now })
            let events = lines.flatMap { parser.parse($0) } + parser.finish()
            _ = try await capture.capture(
                item: session.item, account: .claudeCode, worktree: worktree, baseCommit: nil,
                events: events, lines: lines, exit: .completed, startedAt: clock.now)
        }
        let friction = try await FrictionCheck(store: store, clock: clock).run()
        return Result(friction: friction, candidates: try await store.improvementCandidates())
    }
}
