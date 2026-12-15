import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

/// Finds this test bundle, whose folder also holds the built `croisquessein-dev`.
private final class BundleMarker {}

@Suite struct ClaudeAdapterTests {
    @Test func modelAndEffortAreDistinctArgumentsAndUnsupportedEffortFallsBack() throws {
        let adapter = ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: FakeProcessRunner { _ in .exits(0) },
            clock: ManualClock(), environment: [:], cliVersion: "2.1.334")
        var request = SessionRequest(item: "S-111", prompt: "Work", worktree: worktree)
        var policy = WorkerPolicy()
        policy.capable = "Atlas"
        func selection(_ effort: String) -> WorkerLaunch {
            policy.effort = effort
            return WorkerLaunch(provider: adapter.provider, version: adapter.cliVersion, policy: policy,
                                item: nil, locked: false, fresh: true, at: adapter.clock.now)
        }
        request.worker = selection("high")
        #expect(adapter.arguments(for: request) ==
            ["--model", "Atlas", "--effort", "high", "--permission-mode", "bypassPermissions",
             "-p", "--output-format", "stream-json", "--verbose", "Work"])
        let fallback = selection("bad")
        #expect(fallback.inputs.choice.effortFallback)
        #expect(fallback.arguments == ["--model", "Atlas"])
    }

    let worktree = URL(fileURLWithPath: "/tmp/croisquessein-worktree-S-16", isDirectory: true)

    @Test func theLaunchUsesPrintModeAndStreamJSONInTheWorktree() async throws {
        let fake = FakeProcessRunner { _ in .exits(0) }
        let adapter = ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: fake, clock: ManualClock(),
            environment: ["PATH": "/usr/bin:/bin", "HOME": "/tmp/home"])
        let session = try adapter.launch(SessionRequest(item: "S-16", prompt: "Do the slice.", worktree: worktree))
        _ = await session.allEvents()
        let request = try #require(fake.requests.first)
        #expect(request.executable == fixtureBin.appendingPathComponent("claude"))
        #expect(request.arguments == [
            "--permission-mode", "bypassPermissions", "-p", "--output-format", "stream-json", "--verbose",
            "Do the slice.",
        ])
        #expect(request.workingDirectory == worktree)
        // Exactly the environment it was given: nothing of the test process's own.
        #expect(request.environment == ["PATH": "/usr/bin:/bin", "HOME": "/tmp/home"])
    }

    @Test func aHandOffBundleIsNamedInThePrompt() {
        let adapter = ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: FakeProcessRunner { _ in .exits(0) },
            clock: ManualClock(), environment: [:])
        let request = SessionRequest(
            item: "S-16", prompt: "Carry on.", worktree: worktree, handoff: URL(fileURLWithPath: "/tmp/handoff.md"))
        #expect(adapter.arguments(for: request).last == "Carry on.\n\nResume from the hand-off bundle at /tmp/handoff.md.")
        // The bundle's folder is opened before print mode, as every `--add-dir` path is (S-22).
        #expect(Array(adapter.arguments(for: request).prefix(3)) == ["--add-dir", "/tmp", "--permission-mode"])
    }

    /// B-13: in print mode nobody can approve a tool call, so a session left in the user's
    /// `default` mode had every edit and its receipt write refused. D-63: dispatched sessions run in
    /// `bypassPermissions`, and the evidence folder, outside the worktree, is opened for the receipt.
    @Test func aDispatchedSessionBypassesPermissionsAndOpensItsEvidenceFolder() throws {
        let fake = FakeProcessRunner { _ in .exits(0) }
        let adapter = ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: fake, clock: ManualClock(),
            environment: [:])
        let evidence = URL(fileURLWithPath: "/tmp/croisquessein-run/evidence/S-16-1", isDirectory: true)
        let request = SessionRequest(item: "S-16", prompt: "Do the slice.", worktree: worktree, evidence: evidence)
        #expect(adapter.arguments(for: request) == [
            "--add-dir", evidence.path, "--permission-mode", "bypassPermissions",
            "-p", "--output-format", "stream-json", "--verbose", "Do the slice.",
        ])
        _ = try adapter.launch(request)
        let launched = try #require(fake.requests.first)
        #expect(launched.arguments == adapter.arguments(for: request))
        // The canary only answers a question in an empty folder: it keeps the user's own mode.
        #expect(!adapter.canaryArguments().contains("--permission-mode"))
        // Codex keeps its user's sandbox and approval settings; it is given the folder too.
        let codex = CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: fake, clock: ManualClock(),
            environment: [:])
        #expect(codex.arguments(for: request) == ["exec", "--json", "--add-dir", evidence.path, "Do the slice."])
    }

    @Test func eventsEndWithTheExitAndTheSessionCarriesTheChildsGroup() async throws {
        let fake = FakeProcessRunner { _ in
            .exits(1, lines: [#"{"type":"system","subtype":"init","session_id":"s","model":"m"}"#], stderr: "boom")
        }
        let adapter = ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: fake, clock: ManualClock(), environment: [:])
        let session = try adapter.launch(SessionRequest(item: "S-16", prompt: "p", worktree: worktree))
        #expect(session.processGroup > 0)
        let events = await session.allEvents()
        #expect(events == [.started(session: "s", model: "m"), .exit(SessionExit(status: 1, stderr: "boom"))])
    }

    @Test func stoppingAFinishedSessionKillsNothingAndUsageWithoutASourceIsNil() async throws {
        let adapter = ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: FakeProcessRunner { _ in .exits(0) },
            clock: ManualClock(), environment: [:])
        let session = try adapter.launch(SessionRequest(item: "S-16", prompt: "p", worktree: worktree))
        let report = await adapter.stop(session)
        #expect(!report.killed)
        #expect(report.steps.map(\.step) == ["interrupt", "exited", "verification stop"])
        #expect(await adapter.readUsage() == nil)
    }

    @Test func theCompleteScenarioRunsTheFakeClaudeAndExportsCompleted() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/claude-complete.json"))
        #expect(export.account == .claudeCode)
        #expect(export.steps.map(\.step) == ["advance 30s", "run", "advance 60s"])
        let session = try #require(export.sessions.first)
        #expect(session.executable == fixtureBin.appendingPathComponent("claude").path)
        #expect(session.workingDirectory == export.worktree)
        #expect(session.arguments.prefix(6)
            == ["--permission-mode", "bypassPermissions", "-p", "--output-format", "stream-json", "--verbose"])
        #expect(session.messages.count == 3)
        #expect(session.toolCalls == ["Read", "Edit"])
        #expect(session.tokens == TokenCounts(input: 190, output: 113, cacheWrite: 400, cacheRead: 820))
        #expect(session.exit == .completed)
        #expect(session.events.last == .exit(SessionExit(status: 0)))
        #expect(session.startedAt == Date(timeIntervalSince1970: 1_796_904_030))
        #expect(!FileManager.default.fileExists(atPath: export.worktree))
    }

    @Test func theLimitScenarioExportsLimitReachedWithItsReset() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/claude-limit.json"))
        let session = try #require(export.sessions.first)
        #expect(session.exit == .limitReached(resetsAt: Date(timeIntervalSince1970: 1_796_917_500)))
        #expect(session.events.last == .exit(SessionExit(status: 1)))
        let json = String(decoding: try ScenarioRunner.encode(export), as: UTF8.self)
        #expect(json.contains(#""class" : "limit reached""#))
        #expect(json.contains(#""resetsAt" : "2026-12-10T15:45:00Z""#))
    }

    @Test func theDevToolWritesTheScenarioExport() throws {
        let tool = Bundle(for: BundleMarker.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("croisquessein-dev")
        try #require(FileManager.default.isExecutableFile(atPath: tool.path), "no executable at \(tool.path)")
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-run-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let out = folder.appendingPathComponent("out.json")
        let process = Process()
        process.executableURL = tool
        process.arguments = ["run", "--scenario", Repository.fixture("scenarios/claude-complete.json").path, "--export", out.path]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let printed = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        #expect(printed.hasPrefix("Claude Code S-900: completed\n"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let export = try decoder.decode(ScenarioExport.self, from: Data(contentsOf: out))
        #expect(export.sessions.first?.exit == .completed)
    }
}
