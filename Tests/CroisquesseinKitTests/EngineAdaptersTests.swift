import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct EngineAdaptersTests {
    @Test func storedSettingsReachBothAdapters() async throws {
        let folder = try TemporaryFolder()
        let home = try TemporaryFolder()
        let binaries = Repository.fixture("bin").standardizedFileURL
        let store = try Store(folder: folder.url)
        try await store.setCLISearchPath(CLISearchPath(folders: ["~/node/bin", binaries.path]))
        try await store.setEnvironmentSettings(EnvironmentSettings(
            claudeCodeVariables: "CLAUDE_EXTRA, ANTHROPIC_API_KEY", claudeCodePaths: "~/claude-files",
            codexVariables: "CODEX_EXTRA OPENAI_API_KEY", codexPaths: "~/codex-files"))
        try await store.setStopSettings(StopSettings(gracePeriod: 2.5, verificationStopCommand: "stop-test {worktree}"))
        let settings = try await EngineAdapters.Settings(store: store)
        let runner = FakeProcessRunner { _ in .exits(0, lines: ["1.0-fixture"]) }
        let values = ["CLAUDE_EXTRA": "claude-setting", "CODEX_EXTRA": "codex-setting", "UNLISTED": "private"]
        let found = await EngineAdapters.load(settings, home: home.url, runner: runner, clock: ManualClock()) {
            values[$0]
        }

        let claude = try #require(found.adapters[.claudeCode] as? ClaudeAdapter)
        let codex = try #require(found.adapters[.codex] as? CodexAdapter)
        let path = "\(home.url.path)/node/bin:\(binaries.path):/usr/bin:/bin:/usr/sbin:/sbin"
        #expect(claude.executable == binaries.appendingPathComponent("claude"))
        #expect(codex.executable == binaries.appendingPathComponent("codex"))
        #expect(claude.environment == ["HOME": home.url.path, "PATH": path, "CLAUDE_EXTRA": "claude-setting"])
        #expect(codex.environment == ["HOME": home.url.path, "PATH": path, "CODEX_EXTRA": "codex-setting"])
        #expect(!claude.policy.variables.contains("ANTHROPIC_API_KEY"))
        #expect(!codex.policy.variables.contains("OPENAI_API_KEY"))
        #expect(claude.policy.directoryArguments() == ["--add-dir", "\(home.url.path)/claude-files"])
        #expect(codex.policy.directoryArguments() == ["--add-dir", "\(home.url.path)/codex-files"])
        #expect(claude.grace == .milliseconds(2500))
        #expect(codex.grace == .milliseconds(2500))
        for adapter in [claude.verification, codex.verification] {
            let command = try #require(adapter as? CommandVerificationAdapter)
            #expect(command.command(for: folder.url) == "stop-test '\(folder.url.path)'")
            #expect(command.environment == ["HOME": home.url.path, "PATH": path])
        }
        #expect(found.unavailable.isEmpty)
        await store.close()
    }

    @Test func aMissingCLIAndAMissingInterpreterAreBothNamed() async throws {
        let folder = try TemporaryFolder()
        let store = try Store(folder: folder.url)
        let codex = folder.url.appendingPathComponent("codex")
        try FileManager.default.createSymbolicLink(at: codex, withDestinationURL: Repository.fixture("bin/codex"))
        try await store.setCLISearchPath(CLISearchPath(folders: [folder.url.path]))
        let runner = FakeProcessRunner { _ in .exits(127, stderr: "env: node: No such file or directory") }
        let settings = try await EngineAdapters.Settings(store: store)
        let found = await EngineAdapters.load(settings, home: folder.url, runner: runner, clock: ManualClock()) { _ in nil }

        #expect(found.adapters.isEmpty)
        #expect(found.unavailable[.claudeCode] == "claude was not found on the CLI search path")
        #expect(found.unavailable[.codex] == "\(codex.path) could not report its version: env: node: No such file or directory")
        #expect(runner.requests.map(\.executable) == [codex])
        await store.close()
    }
}
