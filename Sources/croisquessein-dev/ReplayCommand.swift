import CroisquesseinKit
import Foundation

enum ReplayCommand {
    static let summary = "Compare saved dispatch decisions with changed settings without launching anything"
    private static let usage = """
        usage: croisquessein-dev replay --run <folder or JSON file> --settings <JSON file> --export <JSON file>
          --run       saved run folder with decisions.jsonl, or JSON with a decisions array
          --settings  changes to recorded settings, with omitted fields kept as recorded
          --export    where to write each comparison and its recorded inputs
        For example, {"accountRules": {"claude-code": {"reservePercent": 70}}} changes only Claude Code's reserve.
        Also accepts account rules' weeklyPacing, a replacement accountOrder (provider to cost place),
        and tierRules (entries with provider and tiers, replacing the rule for each named provider).
        {"removeAllowance":["codex"]} compares worker choices without that account’s promotion.
        """

    static func run(_ arguments: [String]) -> Int32 {
        if arguments == ["--help"] || arguments == ["-h"] {
            print(usage)
            return 0
        }

        let flags = ["--run", "--settings", "--export"]
        var options: [String: URL] = [:]
        var remaining = arguments[...]
        while let flag = remaining.popFirst() {
            guard flags.contains(flag), options[flag] == nil, let value = remaining.popFirst(),
                  !value.isEmpty, !value.hasPrefix("--") else {
                return fail("invalid or duplicate argument '\(flag)'", status: 64)
            }
            let path = (value as NSString).expandingTildeInPath
            options[flag] = URL(fileURLWithPath: path).standardizedFileURL
        }
        guard let run = options["--run"], let settings = options["--settings"], let export = options["--export"] else {
            return fail("--run, --settings and --export are required", status: 64)
        }

        do {
            let runFile = try run.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                ? run.appendingPathComponent(DecisionLog.fileName) : run
            let output = export.resolvingSymlinksInPath()
            guard output != runFile.resolvingSymlinksInPath(), output != settings.resolvingSymlinksInPath() else {
                return fail("--export must differ from the input files", status: 64)
            }

            let changes = try JSONDecoder().decode(ReplaySettings.self, from: Data(contentsOf: settings))
            let report = Replay.compare(try Replay.readRun(at: run), settings: changes)
            try FileManager.default.createDirectory(at: export.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Replay.encode(report).write(to: export, options: .atomic)
            print(report.header)
            for decision in report.decisions { print(decision.line) }
            print("exported \(export.path)")
            return 0
        } catch {
            return fail("\(error)", status: 1)
        }
    }

    private static func fail(_ message: String, status: Int32) -> Int32 {
        let tail = status == 64 ? "\n\n\(usage)" : ""
        FileHandle.standardError.write(Data("croisquessein-dev replay: \(message)\(tail)\n".utf8))
        return status
    }
}
