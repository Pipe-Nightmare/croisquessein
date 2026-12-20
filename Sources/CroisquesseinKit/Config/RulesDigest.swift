import CryptoKit
import Foundation

/// One digest of the rules a tool loads from the source (B-21). The watcher re-renders on a change
/// to any file a render reads, skills and git refs included (B-09); a render whose digest matches the one
/// the tool's canary value was drawn for keeps that value, so a canary that passed still proves the
/// tool loads exactly these rules and nothing is due. Anything the tool may load as rules counts,
/// read the way the tool reads it; the canary line itself and the commit in the header do not.
public enum RulesDigest {
    /// How deep Claude Code follows imports inside imported files.
    public static let importDepth = 5

    /// Claude Code's rules: the source's `CLAUDE.md` and every file it imports, following imports
    /// inside imported files up to `importDepth`, except the canary file. A missing or unreadable
    /// file counts by its path, so creating it changes the digest. Nil when the source has no
    /// `CLAUDE.md` or it cannot be read, which never keeps a value.
    public static func claude(source: ConfigSource, target: ClaudeTargetPaths) -> String? {
        guard let rules = try? source.claudeRules() else { return nil }
        var fields = Fields(tool: "claude-code")
        fields.add("canary-file", target.canaryFile.path)
        fields.add(source.claudeRulesURL.path, rules)
        var seen: Set<String> = [source.claudeRulesURL.resolvingSymlinksInPath().path]
        var level: [(text: String, file: URL)] = [(rules, source.claudeRulesURL)]
        for _ in 0..<importDepth where !level.isEmpty {
            var next: [(text: String, file: URL)] = []
            for (text, file) in level {
                for path in ClaudeImports.paths(in: text) {
                    let url = ClaudeImports.resolve(path, folder: file.deletingLastPathComponent(), home: target.home)
                    let real = url.resolvingSymlinksInPath().path
                    if real == target.canaryFile.resolvingSymlinksInPath().path || !seen.insert(real).inserted { continue }
                    guard let data = FileManager.default.contents(atPath: url.path) else {
                        fields.add("missing", url.path)
                        continue
                    }
                    let imported = String(decoding: data, as: UTF8.self)
                    fields.add(url.path, imported)
                    next.append((imported, url))
                }
            }
            level = next
        }
        return fields.finish()
    }

    /// Codex's rules: the shared rules and the override, which the generated file carries between
    /// its header and its canary line, and the file they are written to. Nil when either cannot be
    /// read.
    public static func codex(source: ConfigSource, target: CodexTargetPaths) -> String? {
        let shared: String
        let override: String?
        do {
            shared = try source.sharedRules()
            override = try source.codexOverride()
        } catch {
            return nil
        }
        var fields = Fields(tool: "codex")
        fields.add("rules-file", target.rulesFile.path)
        fields.add("shared", shared)
        fields.add("override", override ?? "")
        return fields.finish()
    }

    /// Each field length-prefixed, so no two different inputs run together into the same bytes.
    private struct Fields {
        private var hash = SHA256()

        init(tool: String) {
            add("tool", tool)
        }

        mutating func add(_ name: String, _ value: String) {
            for part in [name, value] {
                let bytes = Data(part.utf8)
                hash.update(data: Data("\(bytes.count):".utf8))
                hash.update(data: bytes)
            }
        }

        func finish() -> String {
            hash.finalize().map { String(format: "%02x", $0) }.joined()
        }
    }
}
