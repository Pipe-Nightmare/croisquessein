// `croisquessein-dev render`: render a config source into a home folder and list what it wrote
// and what it refused; or, with `--scenario`, run a config scenario through the settle-and-render
// pipeline (S-14). See docs/ADAPTERS.md, Render targets.
import CroisquesseinKit
import Foundation

enum RenderCommand {
    static let summary = "Render a config source into a home folder's tool files"

    static let usage = """
        usage: croisquessein-dev render --source <folder> --home <folder> [--rules <file>]
                                        [--codex-override <file>] [--skills <folder>]
                                        [--claude-canary <file>] [--canary <value>]
               croisquessein-dev render --scenario <file> --export <file>

          --source          the config source folder
          --home            the home folder the tool paths resolve against (required: never assumed)
          --rules           the shared rules file in the source (default \(ConfigSettings.defaultSharedRulesFile))
          --codex-override  Codex's override file in the source (default none)
          --skills          the skills folder in the source (default \(ConfigSettings.defaultSkillsFolder))
          --claude-canary   Claude Code's generated canary file (default \(ConfigSettings.defaultClaudeCanaryFile))
          --canary          the canary value to write (default: a fresh random value)
          --scenario        a config scenario, such as Tests/Fixtures/scenarios/config-edit.json: source
                            edits on a manual clock, rendered once the source settles
          --export          where to write the scenario's export as JSON (its folder is created)

        Exits 0 when every tool is configured (a scenario: when it ran), 1 when any is not (when it
        could not), 64 on a usage error.
        """

    static func run(_ arguments: [String]) -> Int32 {
        if arguments.first == "--scenario" { return runScenario(arguments) }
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

        let reports = blocking {
            let commit = await source.commit()
            return [
                await ClaudeRenderTarget(settings: settings, home: home)
                    .render(source: source, canary: canary, commit: commit),
                CodexRenderTarget(settings: settings, home: home).render(
                    source: source, canary: canary, commit: commit
                ),
            ]
        }
        for report in reports {
            print(lines(for: report).joined(separator: "\n"))
        }
        return reports.allSatisfy(\.configured) ? 0 : 1
    }

    /// Runs a config scenario and writes its export; prints one line per render and per tool.
    static func runScenario(_ arguments: [String]) -> Int32 {
        var options: [String: String] = [:]
        var remaining = arguments[...]
        while let flag = remaining.popFirst() {
            guard ["--scenario", "--export"].contains(flag), let value = remaining.popFirst() else {
                return fail("unexpected argument '\(flag)'")
            }
            options[flag] = value
        }
        guard let scenario = options["--scenario"], let export = options["--export"] else {
            return fail("--scenario needs --export")
        }
        let exportFile = URL(fileURLWithPath: absolute(export))
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        Task {
            do {
                outcome.export = try await ConfigScenarioRunner().run(
                    scenarioAt: URL(fileURLWithPath: absolute(scenario)))
            } catch {
                outcome.error = "\(error)"
            }
            done.signal()
        }
        done.wait()
        guard let result = outcome.export else {
            FileHandle.standardError.write(Data(
                "croisquessein-dev render: \(outcome.error ?? "the scenario did not run")\n".utf8))
            return 1
        }
        do {
            try FileManager.default.createDirectory(
                at: exportFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ConfigScenarioRunner.encode(result).write(to: exportFile, options: .atomic)
        } catch {
            FileHandle.standardError.write(Data(
                "croisquessein-dev render: cannot write \(exportFile.path): \(error)\n".utf8))
            return 1
        }
        for render in result.renders {
            let commit = render.commit.map { " of \($0.sha.prefix(12))\($0.dirty ? " (dirty)" : "")" } ?? ""
            print("render at \(render.renderedAt.formatted(.iso8601))\(commit): canary \(render.canary)")
        }
        for tool in result.config.tools {
            print("\(tool.provider.displayName): \(tool.status.rawValue)\(tool.reason.map { " (\($0))" } ?? "")")
        }
        print("exported \(exportFile.path)")
        return 0
    }

    /// Runs `work` to its end and returns its result, for a command that is not itself async.
    private static func blocking<Value: Sendable>(_ work: @escaping @Sendable () async -> Value) -> Value {
        let result = Handoff<Value>()
        let done = DispatchSemaphore(value: 0)
        Task {
            result.value = await work()
            done.signal()
        }
        done.wait()
        return result.value!
    }

    /// A value handed from a task back to the waiting command.
    private final class Handoff<Value>: @unchecked Sendable {
        var value: Value?
    }

    /// The scenario's result, handed from the task back to the waiting command.
    private final class Outcome: @unchecked Sendable {
        var export: ConfigScenarioExport?
        var error: String?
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
