import CroisquesseinTestSupport
import Darwin
import Foundation
import Testing
@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

/// Runs children for real and records every signal sent through them, with the group it went to.
private final class RecordingRunner: ProcessRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var sent: [(group: Int32, signal: Int32)] = []

    var signals: [(group: Int32, signal: Int32)] { lock.withLock { sent } }

    func start(_ request: ProcessRequest) throws -> RunningProcess {
        let process = try SystemProcessRunner().start(request)
        return RunningProcess(
            processID: process.processID, processGroup: process.processGroup, lines: process.lines,
            exit: { await process.exit() },
            signal: { signal in
                self.lock.withLock { self.sent.append((process.processGroup, signal)) }
                process.signal(signal)
            })
    }
}

/// Collects a failed verification stop's log lines.
private final class LogLines: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var lines: [String] { lock.withLock { stored } }
    func append(_ line: String) { lock.withLock { stored.append(line) } }
}

/// A temporary home and worktree (its name holds a space and a quote, so the verification
/// command's quoting is exercised), removed by `cleanUp()`.
private struct Bench {
    let folder: URL
    let clock = ManualClock(now: Date(timeIntervalSince1970: 1_796_904_000))
    let runner = RecordingRunner()

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-stop-\(UUID().uuidString)", isDirectory: true)
        for path in ["home", "work tree's"] {
            try FileManager.default.createDirectory(
                at: folder.appendingPathComponent(path, isDirectory: true), withIntermediateDirectories: true)
        }
    }

    var home: URL { folder.appendingPathComponent("home", isDirectory: true) }
    var worktree: URL { folder.appendingPathComponent("work tree's", isDirectory: true) }

    func cleanUp() {
        try? FileManager.default.removeItem(at: folder)
    }

    func stream(_ lines: [String]) throws -> URL {
        let url = folder.appendingPathComponent("stream-\(UUID().uuidString).jsonl")
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    /// The fixture `verify-stop` behind `template`, on the test's clock.
    func verification(_ template: String) -> CommandVerificationAdapter {
        CommandVerificationAdapter(
            template: template, runner: SystemProcessRunner(), clock: clock, home: home,
            environment: ["PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path])
    }

    func claude(_ stream: URL, verification: (any VerificationAdapter)? = nil) -> ClaudeAdapter {
        ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: runner, clock: clock,
            environment: ["PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path, "CROISQUESSEIN_FIXTURE": stream.path],
            grace: .seconds(10), verification: verification, policy: .fixture(.claudeCode))
    }

    /// Every line `verify-stop` recorded.
    var verificationRuns: [String] {
        ((try? String(contentsOf: home.appendingPathComponent("verify-stop.log"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }
}

/// A started session, read up to its first message so the fake has passed its directives.
private struct Running {
    let session: AgentSession
    var iterator: AsyncStream<SessionEvent>.Iterator
    var events: [SessionEvent] = []

    init(_ adapter: some AgentAdapter, in worktree: URL) async throws {
        session = try adapter.launch(SessionRequest(item: "S-18", prompt: "Keep going.", worktree: worktree))
        iterator = session.events.makeAsyncIterator()
        while let event = await iterator.next() {
            events.append(event)
            if case .message = event { break }
        }
    }

    /// Every event, once the session's stream has ended.
    mutating func rest() async -> [SessionEvent] {
        while let event = await iterator.next() { events.append(event) }
        return events
    }
}

private let cooperative = [
    #"{"type":"system","subtype":"init","session_id":"t-1","model":"claude-fixture-1"}"#,
    #"{"type":"assistant","message":{"content":[{"type":"text","text":"Working."}]}}"#,
    "#hang",
]

@Suite struct CleanStopTests {
    @Test func aCLIThatExitsOnTheInterruptStopsWithinTheGracePeriodAndIsNeverKilled() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let adapter = bench.claude(try bench.stream(cooperative))
        var running = try await Running(adapter, in: bench.worktree)

        let report = await adapter.stop(running.session)
        #expect(!report.killed)
        #expect(report.steps.map(\.step) == ["interrupt", "exited", "verification stop"])
        #expect(report.steps.allSatisfy { $0.at == bench.clock.now }, "no time passed")
        #expect(report.exit?.signal == SIGINT)
        #expect(bench.runner.signals.map(\.signal) == [SIGINT])
        #expect(adapter.classifyExit(await running.rest(), stopRequested: true) == .killed)
    }

    @Test func aCLIIgnoringTheInterruptIsKilledWhenTheGracePeriodPasses() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let adapter = bench.claude(Repository.fixture("streams/stubborn.jsonl"))
        var running = try await Running(adapter, in: bench.worktree)
        let session = running.session
        let stopping = Task { await adapter.stop(session) }

        await bench.clock.waitForSleepers(1)
        #expect(bench.runner.signals.map(\.signal) == [SIGINT])
        let start = bench.clock.now
        bench.clock.advance(by: .seconds(10))
        let report = await stopping.value
        #expect(report.killed)
        #expect(report.gracePeriod == 10)
        #expect(report.steps.map(\.step) == ["interrupt", "grace period passed", "verification stop", "kill"])
        #expect(report.steps.map(\.at) == [start, start + 10, start + 10, start + 10])
        #expect(report.exit?.signal == SIGKILL)
        #expect(bench.runner.signals.map(\.signal) == [SIGINT, SIGKILL])
        #expect(adapter.classifyExit(await running.rest(), stopRequested: true) == .killed)
    }

    @Test func aSiblingOutsideTheSessionsGroupIsStillRunningAfterwards() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let sibling = try SystemProcessRunner().start(ProcessRequest(
            executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["600"], environment: [:]))
        defer { sibling.signal(SIGKILL) }
        let adapter = bench.claude(Repository.fixture("streams/stubborn.jsonl"))
        let running = try await Running(adapter, in: bench.worktree)
        let session = running.session
        let stopping = Task { await adapter.stop(session) }
        await bench.clock.waitForSleepers(1)
        bench.clock.advance(by: .seconds(10))
        #expect(await stopping.value.killed)

        #expect(kill(sibling.processID, 0) == 0, "the sibling is still running")
        #expect(sibling.processGroup != session.processGroup)
        sibling.signal(SIGKILL)
        #expect(await sibling.exit().reason == .signalled(SIGKILL))
    }

    @Test func theVerificationStopRunsExactlyOnceWithTheSessionsWorktree() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let verification = bench.verification("verify-stop --stop --repo {worktree}")
        let adapter = bench.claude(Repository.fixture("streams/stubborn.jsonl"), verification: verification)
        let running = try await Running(adapter, in: bench.worktree)
        let session = running.session
        let stopping = Task { await adapter.stop(session) }
        await bench.clock.waitForSleepers(1)
        bench.clock.advance(by: .seconds(10))
        let report = await stopping.value

        #expect(report.verification == .stopped)
        #expect(bench.verificationRuns == ["--stop --repo \(bench.worktree.path)"])
        #expect(verification.command(for: bench.worktree)
            == "verify-stop --stop --repo '\(bench.worktree.path.replacingOccurrences(of: "'", with: "'\\''"))'")
    }

    @Test func aFailingVerificationStopIsLoggedAndTheSessionStillEnds() async throws {
        let bench = try Bench()
        defer { bench.cleanUp() }
        let log = LogLines()
        let verification = bench.verification("verify-stop --fail --repo {worktree}")
        let running = try await Running(bench.claude(Repository.fixture("streams/stubborn.jsonl")), in: bench.worktree)
        let session = running.session
        let stop = CleanStop(clock: bench.clock, grace: .seconds(10), verification: verification, log: { log.append($0) })
        let stopping = Task { await stop.stop(session) }
        await bench.clock.waitForSleepers(1)
        bench.clock.advance(by: .seconds(10))
        let report = await stopping.value

        let reason = "exit status 1: verify-stop: could not release the build lease"
        #expect(report.verification == .failed(reason))
        #expect(log.lines == ["the verification stop for S-18 failed, and the stop carries on: \(reason)"])
        #expect(report.steps.last?.step == "kill")
        #expect(report.exit?.signal == SIGKILL)
        #expect(bench.verificationRuns.count == 1)
    }

    @Test func everySignalGoesToTheSessionsOwnGroupAndNeverByName() async throws {
        let fake = FakeProcessRunner { _ in FakeProcessRunner.Script(lines: [], ending: .hangs) }
        let clock = ManualClock()
        let adapter = CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: fake, clock: clock, environment: [:],
            grace: .seconds(10))
        let session = try adapter.launch(SessionRequest(item: "S-18", prompt: "p", worktree: URL(fileURLWithPath: "/tmp")))
        let report = await adapter.stop(session)
        #expect(!report.killed)
        #expect(fake.signals.map(\.group) == [session.processGroup])
        #expect(fake.signals.map(\.signal) == [SIGINT])
        #expect(session.processGroup != getpgrp())

        // The real runner signals the group as `kill(-group, …)`, and the stop has no other way to kill.
        let runner = try String(contentsOf: Repository.url("Sources/CroisquesseinKit/Process/ProcessRunner.swift"), encoding: .utf8)
        #expect(runner.contains("kill(-pid, signal)"))
        for file in ["Adapters/CleanStop.swift", "Adapters/VerificationAdapter.swift"] {
            let source = try String(contentsOf: Repository.url("Sources/CroisquesseinKit/\(file)"), encoding: .utf8)
            for pattern in ["kill(", "pkill", "killall"] {
                #expect(!source.contains(pattern), "\(file) contains \(pattern)")
            }
        }
    }

    @Test func aSessionWhoseOutputOutlivesTheKillStillEndsTheStopAndSaysSo() async {
        let clock = ManualClock()
        let never = ManualClock()
        let signals = LogLines()
        let (events, _) = AsyncStream.makeStream(of: SessionEvent.self)
        let session = AgentSession(
            item: "S-18", processGroup: 4242, events: events, signal: { signals.append("\($0)") },
            exit: {
                try? await never.sleep(until: .distantFuture)
                return SessionExit()
            })
        let stop = CleanStop(clock: clock, grace: .seconds(5))
        let stopping = Task { await stop.stop(session) }
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(5))
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(5))
        let report = await stopping.value

        #expect(report.steps.map(\.step)
            == ["interrupt", "grace period passed", "verification stop", "kill", "output still open"])
        #expect(report.exit == nil)
        #expect(report.killed)
        #expect(signals.lines == ["\(SIGINT)", "\(SIGKILL)"])
    }

    @Test func noVerificationCommandSkipsTheStepAndSettingsKeepTheirDefaults() async throws {
        let clock = ManualClock()
        #expect(await CommandVerificationAdapter(template: "  ", runner: FakeProcessRunner { _ in .exits(0) }, clock: clock)
            .stopVerification(worktree: URL(fileURLWithPath: "/tmp")) == .notSet)
        #expect(StopSettings().gracePeriod == 10)
        #expect(StopSettings(gracePeriod: -3).grace == .zero)
        #expect(try JSONDecoder().decode(StopSettings.self, from: Data("{}".utf8)) == StopSettings())

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-stop-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder)
        #expect(try await store.stopSettings() == StopSettings())
        let set = StopSettings(gracePeriod: 3, verificationStopCommand: "verify-app.sh --stop --repo {worktree}")
        try await store.setStopSettings(set)
        #expect(try await store.stopSettings() == set)
        await store.close()
    }

    @Test func aHungVerificationStopIsKilledAtItsTimeLimit() async throws {
        let fake = FakeProcessRunner { _ in FakeProcessRunner.Script(lines: [], ending: .hangs) }
        let clock = ManualClock()
        let adapter = CommandVerificationAdapter(template: "verify-app.sh --stop", runner: fake, clock: clock)
        let stopping = Task { await adapter.stopVerification(worktree: URL(fileURLWithPath: "/tmp")) }
        await clock.waitForSleepers(1)
        clock.advance(by: .seconds(60))
        #expect(await stopping.value == .failed("still running after 60 seconds; killed"))
        #expect(fake.signals.map(\.signal) == [SIGKILL])
        #expect(fake.requests.first?.arguments == ["-c", "verify-app.sh --stop"])
    }

    @Test func theStubbornScenarioExportsTheInterruptGraceVerificationAndKill() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/stop-stubborn.json"))
        let stop = try #require(export.stops?.first)
        #expect(stop.report.steps.map(\.step) == ["interrupt", "grace period passed", "verification stop", "kill"])
        #expect(stop.report.gracePeriod == 10)
        #expect(stop.report.verification == .stopped)
        #expect(stop.verificationRuns == ["--stop --repo \(export.worktree)"])
        #expect(stop.siblingAlive == true)
        #expect(stop.exit == .killed)
        #expect(export.sessions.first?.exit == .killed)
        #expect(export.steps.map(\.step) == ["start", "advance 30s", "stop"])
        #expect(stop.report.steps[1].detail == "10 seconds")
        let data = try ScenarioRunner.encode(export)
        #expect(String(decoding: data, as: UTF8.self).contains(#""result" : "stopped""#))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(ScenarioExport.self, from: data) == export)
    }
}
