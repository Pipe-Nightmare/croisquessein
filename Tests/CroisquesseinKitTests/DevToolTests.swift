import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

/// Finds this test bundle, whose folder also holds the built `croisquessein-dev`.
private final class BundleMarker {}

private struct Run {
    let status: Int32
    let output: String
    let error: String
}

/// Runs the built `croisquessein-dev` with `arguments`.
private func devTool(_ arguments: [String]) throws -> Run {
    let tool = Bundle(for: BundleMarker.self).bundleURL
        .deletingLastPathComponent()
        .appendingPathComponent("croisquessein-dev")
    try #require(FileManager.default.isExecutableFile(atPath: tool.path), "no executable at \(tool.path)")
    let process = Process()
    process.executableURL = tool
    process.arguments = arguments
    let output = Pipe()
    let error = Pipe()
    process.standardOutput = output
    process.standardError = error
    try process.run()
    let out = output.fileHandleForReading.readDataToEndOfFile()
    let err = error.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return Run(status: process.terminationStatus, output: String(decoding: out, as: UTF8.self),
               error: String(decoding: err, as: UTF8.self))
}

@Suite struct DevToolTests {
    @Test func versionPrintsThePackageVersionAndExitsZero() throws {
        let run = try devTool(["version"])
        #expect(run.status == 0)
        #expect(run.output == "\(AppIdentity.version)\n")
    }

    @Test func anUnknownCommandExitsNonZeroAndNamesIt() throws {
        let run = try devTool(["no-such-command"])
        #expect(run.status == 64)
        #expect(run.error.contains("unknown command 'no-such-command'"))
    }

    @Test func noCommandPrintsUsageAndExitsNonZero() throws {
        let run = try devTool([])
        #expect(run.status == 64)
        #expect(run.error.contains("version"))
    }


    @Test func replayExportsTheComparisonAndLeavesItsInputsUntouched() throws {
        let runFile = Repository.fixture("replay/night.json")
        let settingsFile = Repository.fixture("replay/reserve-70.json")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let export = folder.appendingPathComponent("report.json")
        let original = try Data(contentsOf: runFile)
        defer { try? FileManager.default.removeItem(at: folder) }

        let arguments = ["replay", "--run", runFile.path, "--settings", settingsFile.path, "--export"]
        let run = try devTool(arguments + [export.path])
        #expect(run.status == 0)
        #expect(run.output.contains("S-901: changed from Claude Code to Codex"))
        #expect(run.output.contains("S-902: unchanged"))
        #expect(run.output.contains("S-903: not replayable (inputs not recorded)"))
        let contents = try String(contentsOf: export, encoding: .utf8)
        #expect(contents.contains("above the 70% reserve"))
        #expect(contents.contains("later in the cost order"))
        #expect(contents.contains(#""status" : "changed""#))

        let overwrite = try devTool(arguments + [runFile.path])
        #expect(overwrite.status == 64)
        #expect(overwrite.error.contains("--export must differ from the input files"))
        #expect(try Data(contentsOf: runFile) == original)
    }

    @Test func replayHelpAndInvalidInputsHaveDistinctStatuses() throws {
        let help = try devTool(["replay", "--help"])
        #expect(help.status == 0)
        #expect(help.output.contains("decisions.jsonl"))
        let missing = try devTool(["replay", "--run", "/nothing", "--settings", "/nothing"])
        #expect(missing.status == 64)
        let duplicate = try devTool(["replay", "--run", "/nothing", "--run", "/nothing"])
        #expect(duplicate.status == 64)
        let unreadable = try devTool(["replay", "--run", "/nothing", "--settings", "/nothing", "--export", "/nothing"])
        #expect(unreadable.status == 1)
    }

    /// S-77: `service` never meets the user's own agent or store, and reads its request first.
    @Test func serviceRefusesTheAppsOwnLabelAndTheUsersOwnStore() throws {
        let own = try devTool(["service", "--label", ServiceIdentity.label, "--boot-out"])
        #expect(own.status == 64)
        #expect(own.error.contains("the app's own label"))
        let store = try devTool([
            "service", "--app", "/nonexistent/Croisquessein.app", "--label", "\(ServiceIdentity.label).check",
            "--store", Store.folder().path, "--request", "/nonexistent/request.json",
        ])
        #expect(store.status == 64)
        #expect(store.error.contains("your own store folder"))
        let unreadable = try devTool([
            "service", "--app", "/nonexistent/Croisquessein.app", "--label", "\(ServiceIdentity.label).check",
            "--store", FileManager.default.temporaryDirectory.appendingPathComponent("croisquessein-check").path,
            "--request", "/nonexistent/request.json",
        ])
        #expect(unreadable.status == 66)
    }

    /// H-02: `agent` talks only to the installed app's own agent, so it takes no flag that would load, label or
    /// move one, and it reads its request before it connects.
    @Test func agentTakesOnlyARequestAndAnOutFileAndNamesTheInstalledAgent() throws {
        let help = try devTool(["agent", "--help"])
        #expect(help.status == 0)
        #expect(help.output.contains(ServiceIdentity.label))
        let none = try devTool(["agent"])
        #expect(none.status == 64)
        #expect(none.error.contains("croisquessein-dev agent: --request is required"))
        for flag in ["--app", "--label", "--store", "--home", "--boot-out"] {
            let run = try devTool(["agent", flag, "x", "--request", "/nonexistent/request.json"])
            #expect(run.status == 64, "\(flag)")
            #expect(run.error.contains("unexpected argument '\(flag)'"), "\(flag)")
        }
        let twice = try devTool(["agent", "--request", "/a.json", "--request", "/b.json"])
        #expect(twice.status == 64)
    }

    /// H-02: a request file that cannot be read or is no request never reaches the agent.
    @Test func agentRefusesAnUnreadableOrUndecodableRequestBeforeConnecting() throws {
        let unreadable = try devTool(["agent", "--request", "/nonexistent/request.json"])
        #expect(unreadable.status == 66)
        #expect(unreadable.error.contains("cannot read /nonexistent/request.json"))
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-agent-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("request.json")
        try Data(#"{"dispatchEverything":{}}"#.utf8).write(to: file)
        let undecodable = try devTool(["agent", "--request", file.path])
        #expect(undecodable.status == 65)
        #expect(undecodable.error.contains("is not a request"))
    }

    /// H-03: `remote` names the installed agent, never takes a code on its command line or prints one, and refuses
    /// what it cannot use before it connects: an enroll with nowhere new to write the code included.
    @Test func remoteRefusesBadArgumentsAndAnUnusableCodeFileBeforeConnecting() throws {
        let help = try devTool(["remote", "--help"])
        #expect(help.status == 0)
        #expect(help.output.contains(ServiceIdentity.label) && help.output.contains("0600"))
        for arguments in [["remote"], ["remote", "pair"], ["remote", "enroll"], ["remote", "enroll", "--code", "x"],
                          ["remote", "enable", "8.8.8.8:7482", "Studio"], ["remote", "enable", "192.168.0.10", "Studio"],
                          ["remote", "revoke", "not-a-client"], ["remote", "status", "extra"]] {
            let run = try devTool(arguments)
            #expect(run.status == 64, "\(arguments)")
            #expect(run.error.hasPrefix("croisquessein-dev remote: "), "\(arguments)")
        }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-remote-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let existing = folder.appendingPathComponent("code")
        try Data("keep".utf8).write(to: existing)
        for out in [existing.path, folder.appendingPathComponent("absent/code").path] {
            let run = try devTool(["remote", "enroll", "--out", out])
            #expect(run.status == 73, "\(out)")
            #expect(run.error.contains("cannot create \(out)"), "\(out)")
        }
        #expect(try String(contentsOf: existing, encoding: .utf8) == "keep")
    }
}
