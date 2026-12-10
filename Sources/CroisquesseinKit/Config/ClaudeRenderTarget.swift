import Foundation

/// Where Claude Code's canary file goes, the home folder `~` means in an import, and the line the
/// source's `CLAUDE.md` needs to import it.
public struct ClaudeTargetPaths: Sendable, Equatable {
    public let canaryFile: URL
    public let home: URL
    public let importLine: String

    public init(canaryFile: URL, home: URL, importLine: String) {
        self.canaryFile = canaryFile.standardizedFileURL
        self.home = home.standardizedFileURL
        self.importLine = importLine
    }
}

/// Renders the source for Claude Code (SPEC.md, "Render targets"). Claude Code reads
/// `~/.claude/CLAUDE.md` in place, so Croisquessein never writes a rules file for it: it writes
/// only the canary file, and checks that the source's `CLAUDE.md` imports it.
///
/// The canary file follows S-11's refusal rule: a file or link there without Croisquessein's header
/// is left untouched, reported "not written by Croisquessein", and the tool is unconfigured. A
/// source whose `CLAUDE.md` does not import the canary file is reported with the exact line to add,
/// and the tool is unconfigured. A canary file inside the source's git repository that git does not
/// ignore is written but warned about, because each rotation would leave the source dirty.
///
/// Claude Code reads `AGENTS.md` only where a folder has no `CLAUDE.md`, so no `AGENTS.md` is
/// rendered for it.
public struct ClaudeRenderTarget: Sendable {
    public static let tool = "Claude Code"

    public let paths: ClaudeTargetPaths
    public let writer: AtomicWrite
    /// Runs `git check-ignore` for the canary file.
    public let git: Git

    public init(paths: ClaudeTargetPaths, writer: AtomicWrite = AtomicWrite(), git: Git = .user) {
        self.paths = paths
        self.writer = writer
        self.git = git
    }

    /// `settings`' Claude Code paths, resolved against `home`.
    public init(settings: ConfigSettings, home: URL, writer: AtomicWrite = AtomicWrite(), git: Git = .user) {
        self.init(paths: settings.claudeTarget(home: home), writer: writer, git: git)
    }

    public func render(source: ConfigSource, canary: CanaryValue, commit: String?) async -> RenderReport {
        let rules: String?
        do {
            try source.checkFolder()
            rules = try source.claudeRules()
        } catch {
            return RenderReport(
                tool: Self.tool,
                entries: [RenderEntry(path: paths.canaryFile, action: .failed(String(describing: error)))],
                configured: false
            )
        }
        let contents = RulesRenderer.renderCanaryFile(canary: canary, sourcePath: source.folder.path, commit: commit)
        let entry = writeCanaryFile(Data(contents.utf8))

        var notes: [RenderNote] = []
        let imported = rules.map {
            ClaudeImports.imports($0, rulesFile: source.claudeRulesURL, home: paths.home, target: paths.canaryFile)
        } ?? false
        if !imported {
            notes.append(.importMissing(rulesFile: source.claudeRulesURL, line: paths.importLine))
        }
        if await GitIgnore.isInRepositoryAndNotIgnored(paths.canaryFile, repository: source.folder, git: git) {
            notes.append(.canaryFileNotIgnored(paths.canaryFile))
        }
        let configured = entry.action == .written && imported
        if configured { notes.insert(.canaryDue, at: 0) }
        return RenderReport(tool: Self.tool, entries: [entry], configured: configured, notes: notes)
    }

    private func writeCanaryFile(_ data: Data) -> RenderEntry {
        let url = paths.canaryFile
        switch Entry.at(url) {
        case .link, .folder:
            return RenderEntry(path: url, action: .refused(.notWrittenByCroisquessein))
        case .file:
            guard let existing = FileManager.default.contents(atPath: url.path), RulesRenderer.isGenerated(existing)
            else { return RenderEntry(path: url, action: .refused(.notWrittenByCroisquessein)) }
        case .missing:
            break
        }
        do {
            try writer.write(data, to: url)
            return RenderEntry(path: url, action: .written)
        } catch {
            return RenderEntry(path: url, action: .failed(String(describing: error)))
        }
    }
}

/// Claude Code's `@path` imports in a `CLAUDE.md`, as its memory documentation describes them
/// (https://code.claude.com/docs/en/memory, "Import additional files", read on 2026-12-10):
///
/// - an import is `@` followed by a path, anywhere in the file;
/// - relative paths resolve against the folder of the file holding the import, not the working
///   directory; absolute paths and home paths (`@~/...`) are allowed;
/// - a space in the path is written as a backslash and a space, and the path otherwise ends at the
///   first space; a quoted path is not imported;
/// - imports inside Markdown code spans and fenced code blocks are not parsed.
///
/// Two readings are deliberately strict, so a doubtful import is reported rather than trusted: an
/// `@` counts only at the start of a line or after whitespace, and anything inside an HTML comment
/// is ignored, because Claude Code strips block-level HTML comments before the file reaches the
/// model. Only the source's own `CLAUDE.md` is read; an import nested in an imported file is not
/// followed (D-14).
public enum ClaudeImports {
    /// The line that imports `setting`, the canary file's path as the user wrote it: `@~/...` for a
    /// home path, `@/...` for an absolute one. A bare relative setting resolves under home, so it
    /// is written as a home path.
    public static func line(for setting: String) -> String {
        let path: String
        if setting.hasPrefix("~/") || setting.hasPrefix("/") {
            path = setting
        } else {
            path = "~/" + setting
        }
        return "@" + path.replacingOccurrences(of: " ", with: "\\ ")
    }

    /// Every import path in `text`, unescaped, in order.
    public static func paths(in text: String) -> [String] {
        var found: [String] = []
        var fence: String?
        for line in withoutComments(text).components(separatedBy: "\n") {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if let marker = fence {
                if trimmed.hasPrefix(marker) { fence = nil }
                continue
            }
            if let marker = ["```", "~~~"].first(where: { trimmed.hasPrefix($0) }) {
                fence = marker
                continue
            }
            found += imports(inLine: withoutCodeSpans(line))
        }
        return found
    }

    /// True when `text`, the contents of `rulesFile`, imports `target`. `~` means `home`.
    public static func imports(_ text: String, rulesFile: URL, home: URL, target: URL) -> Bool {
        let folder = rulesFile.deletingLastPathComponent()
        return paths(in: text).contains { same(resolve($0, folder: folder, home: home), target) }
    }

    /// Where an import path points: `~/x` under `home`, `/x` as it is, anything else under `folder`.
    public static func resolve(_ path: String, folder: URL, home: URL) -> URL {
        if path.hasPrefix("~/") { return home.appendingPathComponent(String(path.dropFirst(2))).standardizedFileURL }
        if path.hasPrefix("/") { return URL(fileURLWithPath: path).standardizedFileURL }
        return folder.appendingPathComponent(path).standardizedFileURL
    }

    private static func same(_ first: URL, _ second: URL) -> Bool {
        first.standardizedFileURL.path == second.standardizedFileURL.path
            || first.resolvingSymlinksInPath().path == second.resolvingSymlinksInPath().path
    }

    /// `text` with every `<!-- ... -->` replaced by its line breaks, so line positions survive.
    private static func withoutComments(_ text: String) -> String {
        var result = ""
        var rest = Substring(text)
        while let open = rest.range(of: "<!--") {
            result += rest[..<open.lowerBound]
            let afterOpen = rest[open.upperBound...]
            guard let close = afterOpen.range(of: "-->") else {
                result += String(repeating: "\n", count: afterOpen.filter { $0 == "\n" }.count)
                return result
            }
            result += String(repeating: "\n", count: afterOpen[..<close.lowerBound].filter { $0 == "\n" }.count)
            rest = afterOpen[close.upperBound...]
        }
        return result + rest
    }

    /// `line` with each code span (a run of backticks up to the next run of the same length)
    /// replaced by a space. An unmatched run stays as text.
    private static func withoutCodeSpans(_ line: String) -> String {
        let characters = Array(line)
        var result = ""
        var index = 0
        while index < characters.count {
            guard characters[index] == "`" else {
                result.append(characters[index])
                index += 1
                continue
            }
            var runEnd = index
            while runEnd < characters.count, characters[runEnd] == "`" { runEnd += 1 }
            let length = runEnd - index
            var search = runEnd
            var closeAt: Int?
            while search < characters.count {
                if characters[search] == "`" {
                    var end = search
                    while end < characters.count, characters[end] == "`" { end += 1 }
                    if end - search == length {
                        closeAt = end
                        break
                    }
                    search = end
                } else {
                    search += 1
                }
            }
            if let closeAt {
                result.append(" ")
                index = closeAt
            } else {
                result += String(characters[index..<runEnd])
                index = runEnd
            }
        }
        return result
    }

    /// Each `@path` in one line: an `@` at the start or after whitespace, then characters up to the
    /// first space that is not escaped with a backslash.
    private static func imports(inLine line: String) -> [String] {
        let characters = Array(line)
        var found: [String] = []
        var index = 0
        while index < characters.count {
            let atBoundary = index == 0 || characters[index - 1].isWhitespace
            guard characters[index] == "@", atBoundary else {
                index += 1
                continue
            }
            var path = ""
            var cursor = index + 1
            while cursor < characters.count {
                let character = characters[cursor]
                if character == "\\", cursor + 1 < characters.count, characters[cursor + 1] == " " {
                    path.append(" ")
                    cursor += 2
                } else if character.isWhitespace {
                    break
                } else {
                    path.append(character)
                    cursor += 1
                }
            }
            if !path.isEmpty, !path.hasPrefix("\""), !path.hasPrefix("'") { found.append(path) }
            index = cursor
        }
        return found
    }
}

/// Whether git would see a file as a change in a repository.
enum GitIgnore {
    /// True when `file` lies inside the git repository holding `repository` and git does not ignore
    /// it (a tracked file counts as not ignored). False when it is ignored, outside the repository,
    /// or `repository` is not in one, and when git cannot be run. Runs `git check-ignore` through
    /// `git`'s `ProcessRunner`; it exits 0 for ignored, 1 for not ignored and 128 for a path outside
    /// the repository or no repository.
    static func isInRepositoryAndNotIgnored(_ file: URL, repository: URL, git: Git) async -> Bool {
        // git compares real paths, so resolve links such as macOS's /var -> /private/var first.
        let folder = repository.resolvingSymlinksInPath()
        let target = realPath(file)
        let request = ProcessRequest(
            executable: git.executable, arguments: ["check-ignore", "--quiet", "--", target.path],
            environment: git.environment, workingDirectory: folder)
        guard let result = try? await git.runner.run(request) else { return false }
        return result.exit.reason == .exited(1)
    }

    /// `file` with links resolved in its nearest existing folder, so a file that does not exist yet
    /// still gets its real location.
    private static func realPath(_ file: URL) -> URL {
        var missing: [String] = []
        var folder = file.standardizedFileURL
        while !FileManager.default.fileExists(atPath: folder.path), folder.path != "/" {
            missing.insert(folder.lastPathComponent, at: 0)
            folder = folder.deletingLastPathComponent()
        }
        return missing.reduce(folder.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }
    }
}
