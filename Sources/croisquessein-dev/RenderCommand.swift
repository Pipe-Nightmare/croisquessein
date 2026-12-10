// `croisquessein-dev render`: render a config source into a home folder and list what it wrote
// and what it refused. See docs/ADAPTERS.md, Render targets.
import CroisquesseinKit
import Foundation

enum RenderCommand {
    static let summary = "Render a config source into a home folder's tool files"

    static let usage = """
        usage: croisquessein-dev render --source <folder> --home <folder> [--rules <file>]
                                        [--codex-override <file>] [--skills <folder>]
                                        [--claude-canary <file>] [--canary <value>]

          --source          the config source folder
          --home            the home folder the tool paths resolve against (required: never assumed)
          --rules           the shared rules file in the source (default \(ConfigSettings.defaultSharedRulesFile))
          --codex-override  Codex's override file in the source (default none)
          --skills          the skills folder in the source (default \(ConfigSettings.defaultSkillsFolder))
          --claude-canary   Claude Code's generated canary file (default \(ConfigSettings.defaultClaudeCanaryFile))
          --canary          the canary value to write (default: a fresh random value)

        Exits 0 when every tool is configured, 1 when any is not, 64 on a usage error.
        """

    static func run(_ arguments: [String]) -> Int32 {
        var options: [String: String] = [:]
        var remaining = arguments[...]
        let known: Set = [
            "--source", "--home", "--rules", "--codex-override", "--skills", "--claude-canary", "--canary",
        ]
        while let flag = remaining.popFirst() {
            guard known.contains(flag), let value = remaining.popFirst() else {
                return fail("unexpected argument '\(flag)'")
            }
            options[flag] = value
        }
        guard let sourcePath = options["--source"] else { return fail("--source is required") }
        guard let homePath = options["--home"] else { return fail("--home is required") }

        let settings = ConfigSettings(
            sourceFolder: absolute(sourcePath),
            sharedRulesFile: options["--rules"] ?? ConfigSettings.defaultSharedRulesFile,
            codexOverrideFile: options["--codex-override"],
            skillsFolder: options["--skills"] ?? ConfigSettings.defaultSkillsFolder,
            claudeCanaryFile: options["--claude-canary"] ?? ConfigSettings.defaultClaudeCanaryFile
        )
        guard let source = settings.source() else { return fail("--source is empty") }
        let home = URL(fileURLWithPath: absolute(homePath), isDirectory: true)
        let canary = options["--canary"].map(CanaryValue.init) ?? .random()

        let commit = source.commit()
        let reports = [
            ClaudeRenderTarget(settings: settings, home: home).render(source: source, canary: canary, commit: commit),
            CodexRenderTarget(settings: settings, home: home).render(
                source: source, canary: canary, commit: commit
            ),
        ]
        for report in reports {
            print(lines(for: report).joined(separator: "\n"))
        }
        return reports.allSatisfy(\.configured) ? 0 : 1
    }

    /// The report as the command prints it: the tool and its state, one line per path, then one
    /// line per finding.
    static func lines(for report: RenderReport) -> [String] {
        let state = !report.configured
            ? "unconfigured"
            : report.notes.contains(.canaryDue) ? "written, canary due" : "configured"
        return ["\(report.tool): \(state)"] + report.entries.map { entry in
            let path = entry.path.path
            switch entry.action {
            case .written: return "  written   \(path)"
            case .linked(let destination): return "  linked    \(path) -> \(destination.path)"
            case .unlinked: return "  unlinked  \(path)"
            case .refused(let reason): return "  refused   \(path): \(reason)"
            case .failed(let message): return "  failed    \(path): \(message)"
            }
        } + report.notes.flatMap { note -> [String] in
            switch note {
            case .canaryDue:
                return []
            case .importMissing(let rulesFile, let line):
                return ["  missing   \(rulesFile.path): source does not import the canary file", "  add line  \(line)"]
            case .canaryFileNotIgnored(let file):
                return [
                    "  warning   \(file.path): inside the source's git repository and not ignored by git, "
                        + "so every canary rotation changes the source",
                ]
            }
        }
    }

    private static func absolute(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return expanded }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(expanded).standardizedFileURL.path
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data("croisquessein-dev render: \(message)\n\n\(usage)\n".utf8))
        return 64
    }
}
