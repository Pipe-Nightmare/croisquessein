import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

/// A temporary home folder, and a copy of the fixture source beside it, removed afterwards.
/// `target(_:)` is the guard: it refuses to hand out a target whose paths resolve outside the
/// temporary home, so no test can touch a real `~/.codex` or `~/.agents`.
private final class TempHome {
    let root: URL
    let home: URL
    let source: URL

    init() throws {
        let manager = FileManager.default
        root = manager.temporaryDirectory
            .appendingPathComponent("croisquessein-render-\(UUID().uuidString)", isDirectory: true)
            .standardizedFileURL
        home = root.appendingPathComponent("home", isDirectory: true)
        source = root.appendingPathComponent("source", isDirectory: true)
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        try manager.copyItem(at: Repository.fixture("source"), to: source)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    var settings: ConfigSettings {
        ConfigSettings(sourceFolder: source.path, codexOverrideFile: "CODEX.md")
    }

    var configSource: ConfigSource { settings.source()! }

    var rulesFile: URL { home.appendingPathComponent(".codex/AGENTS.md") }

    var skillsFolder: URL { home.appendingPathComponent(".agents/skills", isDirectory: true) }

    func target(writer: AtomicWrite = AtomicWrite()) throws -> CodexRenderTarget {
        let target = CodexRenderTarget(settings: settings, home: home, writer: writer)
        try requireInside(target.paths.rulesFile)
        try requireInside(target.paths.skillsFolder)
        return target
    }

    func render(_ canary: CanaryValue = CanaryValue("cq-test"), writer: AtomicWrite = AtomicWrite()) throws
        -> RenderReport
    {
        let report = try target(writer: writer).render(source: configSource, canary: canary, commit: "abc123")
        for entry in report.entries { try requireInside(entry.path) }
        return report
    }

    func requireInside(_ url: URL) throws {
        let resolved = url.standardizedFileURL.path
        try #require(resolved.hasPrefix(home.path + "/"), "\(resolved) lies outside the temporary home \(home.path)")
    }

    func contents(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }
}

private func action(_ report: RenderReport, _ url: URL) -> RenderAction? {
    report.entries.first { $0.path.standardizedFileURL.path == url.standardizedFileURL.path }?.action
}

private func linkDestination(_ url: URL) -> String? {
    try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
}

@Suite struct RulesRendererTests {
    @Test func theRenderedFileHoldsHeaderSharedRulesOverrideAndCanaryInOrder() throws {
        let temp = try TempHome()
        let report = try temp.render(CanaryValue("cq-0123456789abcdef01234567"))
        #expect(report.configured)
        #expect(action(report, temp.rulesFile) == .written)

        let text = try temp.contents(temp.rulesFile)
        #expect(text.hasPrefix(RulesRenderer.headerMarker))
        #expect(text.contains("<!-- Source: \(temp.source.path) -->"))
        #expect(text.contains("<!-- Commit: abc123 -->"))
        let markers = [
            "Do not edit",
            "Shared rule one",
            "Shared rule two",
            "Codex override: prefer",
            "If asked for the Croisquessein canary, reply with exactly: `cq-0123456789abcdef01234567`.",
        ]
        let positions = try markers.map { marker in
            try #require(text.range(of: marker), "missing \(marker)").lowerBound
        }
        #expect(positions == positions.sorted())
        #expect(text.hasSuffix("`cq-0123456789abcdef01234567`.\n"))
    }

    @Test func withNoOverrideTheCanaryFollowsTheSharedRules() {
        let text = RulesRenderer.render(
            sharedRules: "Shared.\n", override: nil, canary: CanaryValue("cq-x"), sourcePath: "/s", commit: nil
        )
        #expect(text.hasSuffix("Shared.\n\n" + CanaryValue("cq-x").line + "\n"))
        #expect(text.contains("<!-- Commit: none (not a git repository) -->"))
    }

    @Test func renderingTwiceWithTheSameSourceAndCanaryGivesIdenticalBytes() throws {
        let temp = try TempHome()
        _ = try temp.render(CanaryValue("cq-same"))
        let first = try Data(contentsOf: temp.rulesFile)
        let second = try temp.render(CanaryValue("cq-same"))
        #expect(second.configured)
        #expect(try Data(contentsOf: temp.rulesFile) == first)
    }

    @Test func aHandWrittenTargetIsLeftUntouchedAndReportedAndTheToolUnconfigured() throws {
        let temp = try TempHome()
        try FileManager.default.createDirectory(
            at: temp.rulesFile.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let handWritten = Data("# My own Codex rules\n".utf8)
        try handWritten.write(to: temp.rulesFile)

        let report = try temp.render()
        #expect(!report.configured)
        #expect(action(report, temp.rulesFile) == .refused(.notWrittenByCroisquessein))
        #expect(try Data(contentsOf: temp.rulesFile) == handWritten)
        #expect(RenderRefusal.notWrittenByCroisquessein.description == "not written by Croisquessein")
    }

    @Test func aLinkedTargetIsLeftUntouchedAndReportedAndTheToolUnconfigured() throws {
        let temp = try TempHome()
        // What a link script makes: ~/.codex/AGENTS.md pointing at a file elsewhere, even one with the header.
        let elsewhere = temp.home.appendingPathComponent("elsewhere.md")
        try Data((RulesRenderer.headerMarker + " linked -->\n").utf8).write(to: elsewhere)
        let before = try Data(contentsOf: elsewhere)
        try FileManager.default.createDirectory(
            at: temp.rulesFile.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(at: temp.rulesFile, withDestinationURL: elsewhere)

        let report = try temp.render()
        #expect(!report.configured)
        #expect(action(report, temp.rulesFile) == .refused(.notWrittenByCroisquessein))
        #expect(linkDestination(temp.rulesFile) == elsewhere.path)
        #expect(try Data(contentsOf: elsewhere) == before)
    }

    @Test func eachSkillIsLinkedToItsSourceFolder() throws {
        let temp = try TempHome()
        let report = try temp.render()
        for name in ["check-links", "write-release-notes"] {
            let link = temp.skillsFolder.appendingPathComponent(name)
            let expected = temp.source.appendingPathComponent("skills/\(name)").path
            #expect(linkDestination(link) == expected)
            #expect(action(report, link) == .linked(to: URL(fileURLWithPath: expected)))
            #expect(FileManager.default.fileExists(atPath: link.appendingPathComponent("SKILL.md").path))
        }
    }

    @Test func aSkillRemovedFromTheSourceLosesItsLinkAndOtherLinksStay() throws {
        let temp = try TempHome()
        _ = try temp.render()
        let foreign = temp.skillsFolder.appendingPathComponent("someone-elses")
        try FileManager.default.createSymbolicLink(at: foreign, withDestinationURL: temp.home)
        try FileManager.default.removeItem(at: temp.source.appendingPathComponent("skills/write-release-notes"))

        let report = try temp.render()
        let removed = temp.skillsFolder.appendingPathComponent("write-release-notes")
        #expect(action(report, removed) == .unlinked)
        #expect(linkDestination(removed) == nil)
        #expect(linkDestination(temp.skillsFolder.appendingPathComponent("check-links")) != nil)
        #expect(linkDestination(foreign) == temp.home.path)
        #expect(action(report, foreign) == nil)
    }

    @Test func aRealFileInASkillsPlaceIsLeftAndReported() throws {
        let temp = try TempHome()
        try FileManager.default.createDirectory(at: temp.skillsFolder, withIntermediateDirectories: true)
        let real = temp.skillsFolder.appendingPathComponent("check-links")
        try Data("mine\n".utf8).write(to: real)

        let report = try temp.render()
        #expect(action(report, real) == .refused(.notALink))
        #expect(try temp.contents(real) == "mine\n")
        #expect(linkDestination(temp.skillsFolder.appendingPathComponent("write-release-notes")) != nil)
        #expect(report.configured)
    }

    @Test func aFailedRenameLeavesThePreviousFileIntact() throws {
        let temp = try TempHome()
        _ = try temp.render(CanaryValue("cq-previous"))
        let previous = try Data(contentsOf: temp.rulesFile)

        let failing = AtomicWrite { _, to in throw AtomicWriteError(path: to.path, step: "rename", code: EIO) }
        let report = try temp.render(CanaryValue("cq-next"), writer: failing)
        #expect(!report.configured)
        guard case .failed(let message) = action(report, temp.rulesFile) else {
            Issue.record("expected a failure, got \(String(describing: action(report, temp.rulesFile)))")
            return
        }
        #expect(message.contains("rename failed"))
        #expect(try Data(contentsOf: temp.rulesFile) == previous)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: temp.rulesFile.deletingLastPathComponent().path)
        #expect(leftovers == ["AGENTS.md"], "temporary files left behind: \(leftovers)")
    }

    @Test func theCanaryValueNeverAppearsInAnySourceFile() throws {
        let temp = try TempHome()
        let canary = CanaryValue.random()
        let report = try temp.render(canary)
        #expect(report.configured)
        #expect(try temp.contents(temp.rulesFile).contains(canary.value))

        let files = FileManager.default.enumerator(at: temp.source, includingPropertiesForKeys: nil)!
            .compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        #expect(files.count == 5)
        for file in files {
            #expect(!(try temp.contents(file)).contains(canary.value), "\(file.path) holds the canary")
        }
    }

    @Test func randomCanaryValuesDifferAndHaveTheirFormat() {
        let first = CanaryValue.random()
        let second = CanaryValue.random()
        #expect(first != second)
        #expect(first.value.count == 27)
        #expect(first.value.hasPrefix("cq-"))
        #expect(first.value.dropFirst(3).allSatisfy { "0123456789abcdef".contains($0) })
    }

    @Test func aMissingSourceTouchesNothingAndLeavesTheToolUnconfigured() throws {
        let temp = try TempHome()
        try FileManager.default.removeItem(at: temp.source.appendingPathComponent("AGENTS.md"))
        let report = try temp.render()
        #expect(!report.configured)
        guard case .failed(let message) = action(report, temp.rulesFile) else {
            Issue.record("expected a failure")
            return
        }
        #expect(message.contains("shared rules file not found"))
        #expect(!FileManager.default.fileExists(atPath: temp.rulesFile.path))
    }

    @Test func settingsDefaultToCodexsDocumentedPathsUnderTheGivenHome() {
        let settings = ConfigSettings(sourceFolder: "/src")
        #expect(settings.sharedRulesFile == "AGENTS.md")
        #expect(settings.codexOverrideFile == nil)
        #expect(settings.skillsFolder == "skills")
        let paths = settings.codexTarget(home: URL(fileURLWithPath: "/h", isDirectory: true))
        #expect(paths.rulesFile.path == "/h/.codex/AGENTS.md")
        #expect(paths.skillsFolder.path == "/h/.agents/skills")
        #expect(ConfigSettings().source() == nil)
        #expect(ConfigSettings(sourceFolder: "/src", codexOverrideFile: "").source()?.codexOverrideFile == nil)
    }
}

// MARK: - The dev tool

private final class BundleMarker {}

private func renderTool(_ arguments: [String]) throws -> (status: Int32, output: String, error: String) {
    let tool = Bundle(for: BundleMarker.self).bundleURL.deletingLastPathComponent()
        .appendingPathComponent("croisquessein-dev")
    try #require(FileManager.default.isExecutableFile(atPath: tool.path), "no executable at \(tool.path)")
    let process = Process()
    process.executableURL = tool
    process.arguments = ["render"] + arguments
    let output = Pipe()
    let error = Pipe()
    process.standardOutput = output
    process.standardError = error
    try process.run()
    let out = output.fileHandleForReading.readDataToEndOfFile()
    let err = error.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
}

@Suite struct RenderCommandTests {
    @Test func renderListsWhatItWroteAndExitsZero() throws {
        let temp = try TempHome()
        let run = try renderTool([
            "--source", temp.source.path, "--home", temp.home.path, "--codex-override", "CODEX.md",
            "--canary", "cq-cli",
        ])
        #expect(run.status == 0, "\(run.error)")
        #expect(run.output.hasPrefix("Claude Code: written, canary due\n"))
        #expect(run.output.contains("Codex: configured\n"))
        #expect(run.output.contains("  written   \(temp.rulesFile.path)\n"))
        #expect(run.output.contains("  linked    \(temp.skillsFolder.path)/check-links -> "))
        #expect(try temp.contents(temp.rulesFile).contains("`cq-cli`"))
    }

    @Test func renderListsWhatItRefusedAndExitsOne() throws {
        let temp = try TempHome()
        try FileManager.default.createDirectory(
            at: temp.rulesFile.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data("# mine\n".utf8).write(to: temp.rulesFile)
        let run = try renderTool(["--source", temp.source.path, "--home", temp.home.path])
        #expect(run.status == 1)
        #expect(run.output.contains("Codex: unconfigured\n"))
        #expect(run.output.contains("  refused   \(temp.rulesFile.path): not written by Croisquessein\n"))
        #expect(try temp.contents(temp.rulesFile) == "# mine\n")
    }

    @Test func renderWithoutAHomeIsAUsageError() throws {
        let run = try renderTool(["--source", Repository.fixture("source").path])
        #expect(run.status == 64)
        #expect(run.error.contains("--home is required"))
    }
}
