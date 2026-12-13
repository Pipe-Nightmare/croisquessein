import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

@Suite struct CodexAdapterTests {
    @Test func modelAndEffortAreDistinctArgumentsAndUnsupportedEffortFallsBack() throws {
        let adapter = CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: FakeProcessRunner { _ in .exits(0) },
            clock: ManualClock(), environment: [:], cliVersion: "0.173.0")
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
            ["exec", "--json", "--model", "Atlas", "-c", "model_reasoning_effort=\"high\"", "Work"])
        let fallback = selection("bad")
        #expect(fallback.inputs.choice.effortFallback)
        #expect(fallback.arguments == ["--model", "Atlas"])
    }

    let worktree = URL(fileURLWithPath: "/tmp/croisquessein-worktree-S-17", isDirectory: true)

    @Test func theLaunchUsesExecAndJSONInTheWorktree() async throws {
        let fake = FakeProcessRunner { _ in .exits(0) }
        let adapter = CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: fake, clock: ManualClock(),
            environment: ["PATH": "/usr/bin:/bin", "HOME": "/tmp/home"])
        let session = try adapter.launch(SessionRequest(item: "S-17", prompt: "Do the slice.", worktree: worktree))
        _ = await session.allEvents()
        let request = try #require(fake.requests.first)
        #expect(request.executable == fixtureBin.appendingPathComponent("codex"))
        #expect(request.arguments == ["exec", "--json", "Do the slice."])
        #expect(request.workingDirectory == worktree)
        #expect(request.environment == ["PATH": "/usr/bin:/bin", "HOME": "/tmp/home"])
        #expect(adapter.provider == .codex)
    }

    @Test func aHandOffBundleIsNamedInThePrompt() {
        let adapter = CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: FakeProcessRunner { _ in .exits(0) },
            clock: ManualClock(), environment: [:])
        let request = SessionRequest(
            item: "S-17", prompt: "Carry on.", worktree: worktree, handoff: URL(fileURLWithPath: "/tmp/handoff.md"))
        #expect(adapter.arguments(for: request) == [
            "exec", "--json", "--add-dir", "/tmp", "Carry on.\n\nResume from the hand-off bundle at /tmp/handoff.md.",
        ])
    }

    @Test func stoppingAFinishedSessionKillsNothingAndUsageWithoutASourceIsNil() async throws {
        let adapter = CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: FakeProcessRunner { _ in .exits(0) },
            clock: ManualClock(), environment: [:])
        let session = try adapter.launch(SessionRequest(item: "S-17", prompt: "p", worktree: worktree))
        let report = await adapter.stop(session)
        #expect(!report.killed)
        #expect(report.steps.map(\.step) == ["interrupt", "exited", "verification stop"])
        #expect(await adapter.readUsage() == nil)
    }

    @Test func theCompleteScenarioRunsTheFakeCodexAndExportsCompleted() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/codex-complete.json"))
        #expect(export.account == .codex)
        let session = try #require(export.sessions.first)
        #expect(session.executable == fixtureBin.appendingPathComponent("codex").path)
        #expect(session.workingDirectory == export.worktree)
        #expect(session.arguments == ["exec", "--json", "Add a greeting to README.md."])
        #expect(session.messages.count == 3)
        #expect(session.toolCalls == ["command", "file_change"])
        #expect(session.tokens == TokenCounts(input: 190, output: 113, cacheWrite: 400, cacheRead: 820))
        #expect(session.exit == .completed)
    }

    @Test func theLimitScenarioExportsLimitReached() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/codex-limit.json"))
        let session = try #require(export.sessions.first)
        #expect(session.exit == .limitReached(resetsAt: Date(timeIntervalSince1970: 1_796_917_500)))
        #expect(session.events.last == .exit(SessionExit(status: 1)))
    }
}
