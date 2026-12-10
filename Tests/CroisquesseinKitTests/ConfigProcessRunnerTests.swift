import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// H-01: the config source's `git` calls go through a `ProcessRunner`, so a fake can answer them.
@Suite struct ConfigProcessRunnerTests {
    /// A copy of the importing fixture whose `CLAUDE.md` imports a canary file kept inside the source.
    private final class Source {
        let root: URL
        let source: URL
        let home: URL

        init() throws {
            let manager = FileManager.default
            root = manager.temporaryDirectory
                .appendingPathComponent("croisquessein-h01-\(UUID().uuidString)", isDirectory: true)
            source = root.appendingPathComponent("source", isDirectory: true)
            home = root.appendingPathComponent("home", isDirectory: true)
            try manager.createDirectory(at: home, withIntermediateDirectories: true)
            try manager.copyItem(at: Repository.fixture("source-claude/importing"), to: source)
            try Data("@AGENTS.md\n@croisquessein-canary.md\n".utf8).write(to: source.appendingPathComponent("CLAUDE.md"))
        }

        var canaryFile: URL { source.appendingPathComponent("croisquessein-canary.md") }
        var settings: ConfigSettings { ConfigSettings(sourceFolder: source.path, claudeCanaryFile: canaryFile.path) }

        func render(answering status: Int32?) async -> (RenderReport, [ProcessRequest]) {
            let runner = FakeProcessRunner { _ in
                status.map { FakeProcessRunner.Script.exits($0) } ?? FakeProcessRunner.Script(ending: .cannotStart)
            }
            let target = ClaudeRenderTarget(
                settings: settings, home: home, git: Git(runner: runner, environment: ["HOME": home.path]))
            let report = await target.render(source: settings.source()!, canary: CanaryValue("cq-test"), commit: nil)
            return (report, runner.requests)
        }

        deinit {
            try? FileManager.default.removeItem(at: root)
        }
    }

    @Test func checkIgnoreRunsThroughTheRunnerAndItsExitDecidesTheWarning() async throws {
        let temp = try Source()
        let (notIgnored, requests) = await temp.render(answering: 1)
        #expect(notIgnored.notes == [.canaryDue, .canaryFileNotIgnored(temp.settings.claudeTarget(home: temp.home).canaryFile)])
        let request = try #require(requests.first)
        #expect(requests.count == 1)
        #expect(request.executable == Git.standardExecutable)
        #expect(request.arguments == ["check-ignore", "--quiet", "--", temp.canaryFile.resolvingSymlinksInPath().path])
        #expect(request.workingDirectory?.path == temp.source.resolvingSymlinksInPath().path)
        #expect(request.environment == ["HOME": temp.home.path])

        for status: Int32? in [0, 128, nil] { // ignored, outside a repository, git cannot start
            let (report, _) = await temp.render(answering: status)
            #expect(report.notes == [.canaryDue], "\(String(describing: status))")
        }
    }

    @Test func theSourceCommitRunsThroughTheRunner() async throws {
        let temp = try Source()
        let found = FakeProcessRunner { _ in .exits(0, lines: ["0123abcd"]) }
        let source = try #require(ConfigSettings(sourceFolder: temp.source.path).source())
        #expect(await source.commit(git: Git(runner: found, environment: [:])) == "0123abcd")
        let request = try #require(found.requests.first)
        #expect(request.arguments == ["rev-parse", "--verify", "--quiet", "HEAD^{commit}"])
        #expect(request.workingDirectory == source.folder)

        let none = FakeProcessRunner { _ in .exits(128) }
        #expect(await source.commit(git: Git(runner: none, environment: [:])) == nil)
    }

    @Test func nothingInTheEngineCallsProcessDirectly() throws {
        // docs/ADAPTERS.md, Processes and time: every command goes through a ProcessRunner.
        let engine = Repository.url("Sources/CroisquesseinKit")
        let walker = try #require(FileManager.default.enumerator(at: engine, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let file as URL in walker where file.pathExtension == "swift" {
            let relative = String(file.path.dropFirst(engine.path.count + 1))
            guard relative != "Process/ProcessRunner.swift" else { continue }
            let text = try String(contentsOf: file, encoding: .utf8)
            if text.contains("Process()") || text.contains("Foundation.Process") { offenders.append(relative) }
        }
        #expect(offenders.isEmpty, "\(offenders)")
    }
}
