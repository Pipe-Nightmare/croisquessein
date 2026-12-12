import Foundation

/// Settings for identifying a branch-protection refusal in command output.
public struct RefusedPushSettings: Codable, Equatable, Sendable {
    /// One literal substring per line. Matching is case-insensitive.
    public var patterns: String
    /// One worktree-relative path per line, in the order to look for them.
    public var instructionFiles: String

    public init(
        patterns: String = "GH006\nprotected branch hook declined\nChanges must be made through a pull request",
        instructionFiles: String = "CLAUDE.md\nAGENTS.md"
    ) {
        self.patterns = patterns
        self.instructionFiles = instructionFiles
    }
}

/// The first protection refusal in a captured session, with only the matching output lines.
public struct RefusedPush: Codable, Equatable, Sendable {
    public let command: String
    public let message: String
    public let instructionFile: String

    static func detect(events: [SessionEvent], worktree: URL, settings: RefusedPushSettings) -> RefusedPush? {
        let patterns = entries(settings.patterns)
        guard !patterns.isEmpty else { return nil }
        var pushes: [String: String] = [:]
        for event in events {
            switch event {
            case .toolCall(let id, _, let arguments):
                if let command = ExitCapture.command(in: arguments), isPush(command) { pushes[id] = command }
            case .toolResult(let id, let isError, let output):
                guard let command = pushes.removeValue(forKey: id), isError, let output else { continue }
                let lines = output.split(whereSeparator: \.isNewline).filter { line in
                    patterns.contains { line.range(of: $0, options: .caseInsensitive) != nil }
                }
                guard !lines.isEmpty else { continue }
                guard let file = entries(settings.instructionFiles).first(where: { isFile($0, in: worktree) })
                else { return nil }
                return RefusedPush(command: command, message: lines.joined(separator: "\n"), instructionFile: file)
            default: break
            }
        }
        return nil
    }

    private static func entries(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private static func isPush(_ command: String) -> Bool {
        // Codex records a shell wrapper around the command. Anchor either form so an
        // argument to another command can't be mistaken for a push.
        let shell = #"(?:/(?:usr/)?bin/)?(?:bash|zsh|sh)\s+-[a-z]*c[a-z]*\s+['"]\s*"#
        let push = #"(?:/usr/bin/)?git\s+(?:-C\s+(?:"[^"]+"|'[^']+'|\S+)\s+)*push"#
        return command.range(of: #"^\s*(?:\#(shell))?\#(push)(?=\s|['"]|$)"#, options: .regularExpression) != nil
    }

    private static func isFile(_ path: String, in worktree: URL) -> Bool {
        guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return false }
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: worktree.appendingPathComponent(path).path, isDirectory: &directory)
            && !directory.boolValue
    }
}
