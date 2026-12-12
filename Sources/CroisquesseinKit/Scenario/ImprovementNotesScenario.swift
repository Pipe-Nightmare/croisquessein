import Foundation

public enum ImprovementNotesScenario {
    public struct Receipt: Codable, Equatable, Sendable {
        public var fixture: String
        public var result: ImprovementNotes
    }

    /// Read each Markdown file as a session receipt and export what the store recorded for it.
    static func run(_ fixtures: [String], folder: URL, scratch: URL, now: Date) async throws -> [Receipt] {
        let store = try Store(folder: scratch.appendingPathComponent("improvement-notes"))
        var export: [Receipt] = []
        for path in fixtures {
            let fixture = folder.appendingPathComponent(path)
            let receipt = try String(contentsOf: fixture, encoding: .utf8)
            let session = try await store.recordSession(SessionRecord(
                item: fixture.deletingPathExtension().lastPathComponent, account: .codex, startedAt: now, endedAt: now,
                exit: .completed, receipt: receipt, worktree: scratch.path))
            guard let result = try await store.improvementNotes(sessionID: session) else {
                throw StoreError.sqlite(code: 0, message: "no improvement notes record for session \(session)")
            }
            export.append(Receipt(fixture: fixture.lastPathComponent, result: result))
        }
        return export
    }
}
