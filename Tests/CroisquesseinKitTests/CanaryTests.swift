import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

private let current = CanaryValue("cq-0123456789abcdef01234567")
private let old = CanaryValue("cq-89abcdef0123456789abcdef")

/// Runs the fake CLIs for real, counting every start, so a test can see that nothing launched.
private final class CountingRunner: ProcessRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var started: [ProcessRequest] = []
    private let system = SystemProcessRunner()

    var requests: [ProcessRequest] { lock.withLock { started } }

    func start(_ request: ProcessRequest) throws -> RunningProcess {
        lock.withLock { started.append(request) }
        return try system.start(request)
    }
}

/// A temporary folder holding a store, a scratch folder for canaries and the streams a test
/// writes, removed by `cleanUp()`.
private struct Bench {
    let folder: URL
    let clock = ManualClock(now: Date(timeIntervalSince1970: 1_796_904_000)) // 2026-12-10T12:00:00Z
    let runner = CountingRunner()
    let store: Store

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-canary-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("scratch", isDirectory: true), withIntermediateDirectories: true)
        store = try Store(folder: folder.appendingPathComponent("store", isDirectory: true))
    }

    var scratch: URL { folder.appendingPathComponent("scratch", isDirectory: true) }

    func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A stream file holding `lines`.
    func stream(_ name: String, _ lines: [String]) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    /// A Claude Code stream whose final result is `answer`.
    func claudeAnswering(_ answer: String) throws -> URL {
        let text = try String(decoding: JSONEncoder().encode(answer), as: UTF8.self)
        return try stream("claude-\(UUID().uuidString).jsonl", [
            #"{"type":"system","subtype":"init","session_id":"t-1","model":"claude-fixture-1"}"#,
            #"{"type":"result","subtype":"success","is_error":false,"result":\#(text),"session_id":"t-1"}"#,
        ])
    }

    /// A Codex stream whose last message is `answer`.
    func codexAnswering(_ answer: String) throws -> URL {
        let text = try String(decoding: JSONEncoder().encode(answer), as: UTF8.self)
        return try stream("codex-\(UUID().uuidString).jsonl", [
            #"{"type":"thread.started","thread_id":"t-2"}"#,
            #"{"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":\#(text)}}"#,
            #"{"type":"turn.completed","usage":{"input_tokens":10,"cached_input_tokens":0,"output_tokens":5}}"#,
        ])
    }

    func environment(_ stream: URL) -> [String: String] {
        ["PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": folder.path, "CROISQUESSEIN_FIXTURE": stream.path]
    }

    func claude(_ stream: URL) -> ClaudeAdapter {
        ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: runner, clock: clock,
            environment: environment(stream), policy: .fixture(.claudeCode))
    }

    func codex(_ stream: URL) -> CodexAdapter {
        CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: runner, clock: clock,
            environment: environment(stream), policy: .fixture(.codex))
    }

    func checker(_ adapters: [any AgentAdapter]) -> CanaryChecker {
        CanaryChecker(store: store, clock: clock, adapters: adapters, scratch: scratch)
    }
}

@Suite struct CanaryTests {
    @Test func theCurrentValuePassesAndTheToolReadsConfigured() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let checker = bench.checker([bench.claude(Repository.fixture("streams/claude-canary-current.jsonl"))])
        try await checker.rendered(current, for: [.claudeCode])
        #expect(try await checker.eligibility(for: .claudeCode) == .due)

        let check = try await checker.check(.claudeCode)
        guard case .ran(let result) = check else { Issue.record("expected a run, got \(check)"); return }
        #expect(result.passed)
        #expect(result.reason == nil)
        #expect(result.answer == "`cq-0123456789abcdef01234567`")
        #expect(try await checker.eligibility(for: .claudeCode) == .eligible)
        #expect(try await checker.state() == ConfigState(tools: [ToolConfig(
            provider: .claudeCode, status: .configured, lastRun: bench.clock.now,
            nextAllowed: bench.clock.now.addingTimeInterval(30 * 60))]))

        let request = try #require(bench.runner.requests.first)
        #expect(request.arguments == ["-p", "--output-format", "stream-json", "--verbose", Canary.question])
        let folder = try #require(request.workingDirectory)
        #expect(folder.path.hasPrefix(bench.scratch.path))
        #expect(!FileManager.default.fileExists(atPath: folder.path), "the canary's empty folder is removed")
    }

    @Test func anOldValueFailsAndTheToolIsUnconfiguredForDispatch() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let checker = bench.checker([bench.codex(Repository.fixture("streams/codex-canary-old.jsonl"))])
        try await checker.rendered(current, for: [.codex])

        let check = try await checker.check(.codex)
        guard case .ran(let result) = check else { Issue.record("expected a run, got \(check)"); return }
        #expect(!result.passed)
        let reason = "answered cq-89abcdef0123456789abcdef, not the current canary cq-0123456789abcdef01234567"
        #expect(result.reason == reason)
        let eligibility = try await checker.eligibility(for: .codex)
        #expect(eligibility == .unconfigured(reason))
        #expect(eligibility.description.hasPrefix("unconfigured"))
        #expect(try await checker.state().tool(.codex)?.status == .unconfigured)
        #expect(bench.runner.requests.first?.arguments == ["exec", "--json", "--skip-git-repo-check", Canary.question])
    }

    @Test func aCLIExitingNonZeroFailsTheCanaryWithTheExitReason() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let stream = try bench.stream("not-logged-in.jsonl", ["#stderr codex: not logged in", "#exit 3"])
        let checker = bench.checker([bench.codex(stream)])
        try await checker.rendered(current, for: [.codex])

        guard case .ran(let result) = try await checker.check(.codex) else { Issue.record("expected a run"); return }
        #expect(!result.passed)
        #expect(result.reason == "the CLI failed: exit status 3: codex: not logged in")
        #expect(try await checker.eligibility(for: .codex) == .unconfigured("the CLI failed: exit status 3: codex: not logged in"))
    }

    @Test func aSecondRequestInsideThirtyMinutesLaunchesNothingAndReusesTheResult() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let checker = bench.checker([bench.codex(Repository.fixture("streams/codex-canary-old.jsonl"))])
        try await checker.rendered(current, for: [.codex])
        guard case .ran(let first) = try await checker.check(.codex) else { Issue.record("expected a run"); return }

        bench.clock.advance(by: .seconds(29 * 60 + 59))
        #expect(try await checker.check(.codex) == .reused(first))
        #expect(bench.runner.requests.count == 1)

        bench.clock.advance(by: .seconds(1))
        guard case .ran = try await checker.check(.codex) else { Issue.record("expected a run at 30 minutes"); return }
        #expect(bench.runner.requests.count == 2)
    }

    @Test func afterARenderTheToolIsDueAndRefusesDispatchUntilTheNextCanaryPasses() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let next = CanaryValue("cq-fedcba9876543210fedcba98")
        let first = bench.checker([bench.claude(Repository.fixture("streams/claude-canary-current.jsonl"))])
        try await first.rendered(current, for: [.claudeCode])
        _ = try await first.check(.claudeCode)
        #expect(try await first.eligibility(for: .claudeCode) == .eligible)

        bench.clock.advance(by: .seconds(5 * 60))
        try await first.rendered(next, for: [.claudeCode])
        #expect(try await first.eligibility(for: .claudeCode) == .due)
        #expect(try await first.state().tool(.claudeCode)?.status == .due)

        // Inside the 30 minutes nothing runs, and the tool stays due: the old pass does not count.
        let second = bench.checker([bench.claude(try bench.claudeAnswering(next.value))])
        guard case .reused = try await second.check(.claudeCode) else { Issue.record("expected a reuse"); return }
        #expect(try await second.eligibility(for: .claudeCode) == .due)
        #expect(bench.runner.requests.count == 1)

        bench.clock.advance(by: .seconds(25 * 60))
        guard case .ran(let result) = try await second.check(.claudeCode) else { Issue.record("expected a run"); return }
        #expect(result.passed)
        #expect(result.asked == next.value)
        #expect(try await second.eligibility(for: .claudeCode) == .eligible)
    }

    @Test func theMenusWarningListsEachUnconfiguredToolAndClearsWhenBothPass() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let failing = bench.checker([
            bench.claude(try bench.claudeAnswering(old.value)),
            bench.codex(Repository.fixture("streams/codex-canary-old.jsonl")),
        ])
        try await failing.rendered(current, for: Provider.allCases)
        _ = try await failing.check(.claudeCode)
        _ = try await failing.check(.codex)
        #expect(try await failing.state().unconfigured.map(\.provider) == [.claudeCode, .codex])

        bench.clock.advance(by: .seconds(30 * 60))
        let passing = bench.checker([
            bench.claude(Repository.fixture("streams/claude-canary-current.jsonl")),
            bench.codex(try bench.codexAnswering(current.value)),
        ])
        _ = try await passing.check(.claudeCode)
        #expect(try await passing.state().unconfigured.map(\.provider) == [.codex])
        _ = try await passing.check(.codex)
        #expect(try await passing.state().unconfigured.isEmpty)
        #expect(try await passing.state().tools.map(\.status) == [.configured, .configured])
    }

    @Test func resultsSurviveARelaunch() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let checker = bench.checker([bench.codex(Repository.fixture("streams/codex-canary-old.jsonl"))])
        try await checker.rendered(current, for: [.codex])
        _ = try await checker.check(.codex)
        let before = try await checker.state()
        await bench.store.close()

        let reopened = try Store(folder: bench.folder.appendingPathComponent("store", isDirectory: true))
        #expect(try await reopened.configState() == before)
        #expect(try await reopened.canaryRecord(.codex).expected == current)
        await reopened.close()
    }

    @Test func nothingRenderedLaunchesNothingAndAMissingCLIFailsVisibly() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let checker = bench.checker([])
        #expect(try await checker.check(.codex) == .notRendered)
        #expect(try await checker.eligibility(for: .codex) == .due)
        #expect(try await checker.state() == ConfigState())

        try await checker.rendered(current, for: [.codex])
        guard case .ran(let result) = try await checker.check(.codex) else { Issue.record("expected a run"); return }
        #expect(result.reason == "Codex's CLI was not found")
        #expect(bench.runner.requests.isEmpty)
    }

    @Test func rotatingDrawsANewValueAndMakesBothToolsDue() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let checker = bench.checker([])
        let first = try await checker.rotate()
        let second = try await checker.rotate()
        #expect(first != second)
        #expect(try await bench.store.canaryRecord(.claudeCode).expected == second)
        #expect(try await bench.store.canaryRecord(.codex).due)
    }

    @Test func theAnswerIsComparedTrimmedOfWhitespaceAndOnePairOfBackticks() {
        #expect(Canary.normalised("  `cq-abc`\n") == "cq-abc")
        #expect(Canary.normalised("cq-abc") == "cq-abc")
        #expect(Canary.normalised("``cq-abc``") == "`cq-abc`")
        #expect(Canary.normalised("The canary is cq-abc") == "The canary is cq-abc")
        let events: [SessionEvent] = [.message("thinking"), .result(isError: false, text: nil), .exit(SessionExit(status: 0))]
        #expect(Canary.finalReply(events) == "thinking")
        let empty = Canary.judge(
            [.result(isError: false, text: "  "), .exit(SessionExit(status: 0))], exit: .completed, expected: current,
            ranAt: Date(timeIntervalSince1970: 0))
        #expect(empty.reason == "gave no answer")
        let limited = Canary.judge([], exit: .limitReached(resetsAt: nil), expected: current, ranAt: Date(timeIntervalSince1970: 0))
        #expect(limited.reason == "the account reached its limit before answering")
    }

    @Test func theOldCodexScenarioExportsClaudeConfiguredAndCodexUnconfigured() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/canary-old-codex.json"))
        let reason = "answered cq-89abcdef0123456789abcdef, not the current canary cq-0123456789abcdef01234567"
        let config = try #require(export.config)
        #expect(config.tool(.claudeCode)?.status == .configured)
        #expect(config.tool(.codex)?.status == .unconfigured)
        #expect(config.tool(.codex)?.reason == reason)
        #expect(export.eligibility == ["claude-code": "eligible", "codex": "unconfigured: \(reason)"])
        let canaries = try #require(export.canaries)
        #expect(canaries.map(\.launched) == [true, true, false], "the third ask is inside 30 minutes")
        #expect(canaries.map(\.passed) == [true, false, false])
        #expect(canaries[1].arguments == ["exec", "--json", "--skip-git-repo-check", Canary.question])
        let data = try ScenarioRunner.encode(export)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""status" : "unconfigured""#))
    }
}
