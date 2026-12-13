import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite(.serialized, .timeLimit(.minutes(1))) struct HumanAnswersTests {
    @Test func attendedRunWaitsAtGateUntilContinueAndStopEndsItWithoutStartingWork() async throws {
        let wake = GateWakeCounter()
        let runner = try GateFixtureRunner()
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git, keepAwake: wake.acquire)
        defer { runner.workers.finishAll() }

        let oneItem = RunRequest(mode: .attended, bound: .items(1))
        let stopRun = try #require(
            try await bench.client.send(.runControl(.start(oneItem), requestID: UUID())).hostedRun?.run)
        let firstGate = try await waitForCheckpoint(via: bench.client)
        guard case .gate(let stopGate) = firstGate.content else {
            Issue.record("expected up-front gate")
            return
        }
        #expect(firstGate.number == 1)
        #expect(stopGate.plan.map(\.id) == ["S-901", "S-902", "S-903"])
        #expect(stopGate.bound == .items(1))
        #expect(runner.workerLaunches == 0)
        #expect(try await bench.store.liveLease(item: "S-901", repository: EngineBench.repository) == nil)

        try await bench.client.answerCheckpoint(run: stopRun, number: firstGate.number, answer: .stop)
        try #require(await wake.waitForRelease())
        let stopped = try await bench.client.snapshot()
        #expect(stopped.runCheckpoint == nil)
        #expect(stopped.hostedRun?.running == false)
        #expect(stopped.hostedRun?.stop?.kind == .maintainer)
        #expect(stopped.hostedRun?.stop?.taken == 0)
        #expect(runner.workerLaunches == 0)

        // Start a second attended run and answer Continue: the first item launches only after Continue.
        let continueRun = try #require(
            try await bench.client.send(.runControl(.start(oneItem), requestID: UUID())).hostedRun?.run)
        let secondGate = try await waitForCheckpoint(via: bench.client)
        #expect(secondGate.number == 1)
        #expect(runner.workerLaunches == 0)

        runner.workers.finishAll()
        try await bench.client.answerCheckpoint(run: continueRun, number: secondGate.number, answer: .proceed)
        // Attended runs also pause at the terminal digest before final stop.
        let endDigest = try await waitForCheckpoint(via: bench.client)
        guard case .digest(let digest) = endDigest.content else {
            Issue.record("expected terminal digest")
            return
        }
        #expect(digest.taken == 1)
        #expect(digest.imminentStop?.kind == .bound)
        try await bench.client.answerCheckpoint(run: continueRun, number: endDigest.number, answer: .proceed)
        try #require(await wake.waitForRelease())

        let finished = try await bench.client.snapshot()
        #expect(finished.runCheckpoint == nil)
        #expect(finished.hostedRun?.running == false)
        #expect(finished.hostedRun?.items.map(\.item) == ["S-901"])
        #expect(finished.hostedRun?.stop?.kind == .bound)
        await bench.service.stop()
    }

    @Test func openGateReadsBackForALaterClient() async throws {
        let wake = GateWakeCounter()
        let runner = try GateFixtureRunner()
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git, keepAwake: wake.acquire)
        defer { runner.workers.finishAll() }

        let request = RunRequest(mode: .attended, bound: .items(1))
        let run = try #require(
            try await bench.client.send(.runControl(.start(request), requestID: UUID())).hostedRun?.run)
        let gate = try await waitForCheckpoint(via: bench.client)
        guard case .gate = gate.content else {
            Issue.record("expected open gate")
            return
        }

        // Close the original client completely; a fresh client connecting later sees the same open gate.
        bench.connector.invalidateAll()
        await bench.client.disconnect()

        let laterClient = ServiceClient(connector: bench.connector)
        let snapshot = try await laterClient.snapshot()
        #expect(snapshot.hostedRun?.run == run)
        #expect(snapshot.hostedRun?.running == true)
        #expect(snapshot.runCheckpoint == gate)

        try await laterClient.answerCheckpoint(run: run, number: gate.number, answer: .stop)
        try #require(await wake.waitForRelease())
        #expect(try await laterClient.snapshot().runCheckpoint == nil)
        await bench.service.stop()
    }

    @Test func staleGateAnswerIsRefusedAndLeavesNextCheckpointOpen() async throws {
        let wake = GateWakeCounter()
        let runner = try GateFixtureRunner()
        runner.workers.finishAll()
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git, keepAwake: wake.acquire)
        try await bench.store.setMilestoneSettings(MilestoneSettings(itemInterval: 1))

        let request = RunRequest(mode: .attended, bound: .items(2))
        let run = try #require(
            try await bench.client.send(.runControl(.start(request), requestID: UUID())).hostedRun?.run)
        let gate = try await waitForCheckpoint(via: bench.client)
        #expect(gate.number == 1)

        // An answer not allowed for a gate (re-plan) is refused and leaves the gate open.
        await #expect(throws: ServiceConnectionError.refused("re-plan is not a valid answer for checkpoint #1")) {
            try await bench.client.answerCheckpoint(run: run, number: 1, answer: .replan)
        }
        #expect(try await bench.client.snapshot().runCheckpoint == gate)

        // Answer gate #1 with a tracked requestID and wait for milestone digest #2.
        let gateRequestID = UUID()
        try await bench.client.answerCheckpoint(run: run, number: 1, answer: .proceed, requestID: gateRequestID)
        let digest = try await waitForCheckpoint(via: bench.client, number: 2)
        guard case .digest(let milestone) = digest.content else {
            Issue.record("expected milestone digest #2")
            return
        }
        #expect(milestone.taken == 1)
        #expect(milestone.intervalReached)

        // A new answer targeting already-settled gate #1 is refused and leaves digest #2 open.
        await #expect(throws: ServiceConnectionError.refused("checkpoint #1 for \(run) is already settled")) {
            try await bench.client.answerCheckpoint(run: run, number: 1, answer: .stop)
        }
        #expect(try await bench.client.snapshot().runCheckpoint == digest)

        // A reconnect retry of the original gate #1 requestID returns its cached success without touching #2.
        try await bench.client.answerCheckpoint(run: run, number: 1, answer: .proceed, requestID: gateRequestID)
        #expect(try await bench.client.snapshot().runCheckpoint == digest)

        // Now answer digest #2 with Stop.
        try await bench.client.answerCheckpoint(run: run, number: 2, answer: .stop)
        try #require(await wake.waitForRelease())
        let stopped = try await bench.client.snapshot()
        #expect(stopped.runCheckpoint == nil)
        #expect(stopped.hostedRun?.stop?.kind == .maintainer)
        #expect(stopped.hostedRun?.stop?.taken == 1)
        await bench.service.stop()
    }

    @Test func unattendedRunLogsDigestIntoSnapshotWithoutWaiting() async throws {
        let wake = GateWakeCounter()
        let runner = try GateFixtureRunner()
        runner.workers.finishAll()
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git, keepAwake: wake.acquire)
        try await bench.store.setMilestoneSettings(MilestoneSettings(itemInterval: 1))

        let request = RunRequest(mode: .unattended, bound: .items(2))
        let run = try #require(
            try await bench.client.send(.runControl(.start(request), requestID: UUID())).hostedRun?.run)
        try #require(await wake.waitForRelease())

        let snapshot = try await bench.client.snapshot()
        #expect(snapshot.runCheckpoint == nil)
        #expect(snapshot.hostedRun?.running == false)
        #expect(snapshot.hostedRun?.stop?.kind == .bound)
        #expect(snapshot.hostedRun?.items.map(\.item) == ["S-901", "S-902"])
        let digests = snapshot.inbox.entries.filter { $0.kind == .gateDigest && $0.subject == run }
        #expect(!digests.isEmpty)
        #expect(digests.contains { $0.reason.contains("Milestone interval reached") })
        await bench.service.stop()
    }

    @Test func requeueMakesParkedItemEligibleInStateReadBack() async throws {
        let runner = try GateFixtureRunner()
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git)
        try await bench.store.park(ParkedItem(
            item: "S-901", reason: "repetition", detail: "Repeated the same tool call", parkedAt: bench.clock.now))

        let before = try await bench.client.snapshot()
        #expect(before.inbox.entries.contains { $0.id == "item:S-901" && $0.kind == .runawayStop })
        #expect(before.queue.order?.eligible.contains("S-901") == false)
        #expect(before.queue.order?.skipped.contains { $0.id == "S-901" && $0.reasons.contains { $0.kind == .parked } } == true)

        let status = try await bench.client.inboxAction(.requeue, entryID: "item:S-901")
        #expect(status == nil)

        let after = try await bench.client.snapshot()
        #expect(after.inbox.entries.contains { $0.id == "item:S-901" } == false)
        #expect(after.queue.order?.eligible.contains("S-901") == true)
        #expect(after.queue.order?.skipped.contains { $0.id == "S-901" } == false)
        await bench.service.stop()
    }

    @Test func answerRunsDecisionToolOnceEvenWhenRepeated() async throws {
        let runner = try GateFixtureRunner(decisionToolExit: 0)
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git)
        let settings = WorkSourceSettings(
            queueCommand: EngineBench.queueCommand,
            decisionsCommand: GateFixtureRunner.decisionsCommand,
            decisionToolCommand: GateFixtureRunner.decisionToolCommand)
        try await bench.client.send(.setWorkSourceSettings(settings))
        await bench.service.liveState().settled()

        let before = try await bench.client.snapshot()
        let entry = try #require(before.inbox.entries.first { $0.kind == .deferredDecision })
        #expect(entry.subject == "D-90")

        let requestID = UUID()
        let first = try await bench.client.inboxAction(
            .answer("Use the short retry window."), entryID: entry.id, requestID: requestID)
        #expect(first == .waitingForDecisionSource)
        #expect(runner.decisionToolCalls == 1)

        // Repeating the same requestID (reconnect retry) returns the first answer without re-running the tool.
        let retry = try await bench.client.inboxAction(
            .answer("Use the short retry window."), entryID: entry.id, requestID: requestID)
        #expect(retry == .waitingForDecisionSource)
        #expect(runner.decisionToolCalls == 1)

        // A second request with a new ID is refused by the store and never runs the tool again.
        await #expect(throws: ServiceConnectionError.refused(InboxActionError.alreadySubmitted.description)) {
            try await bench.client.inboxAction(.answer("Use the short retry window."), entryID: entry.id)
        }
        #expect(runner.decisionToolCalls == 1)

        let after = try await bench.client.snapshot()
        #expect(after.inbox.actionStatus[entry.id] == .waitingForDecisionSource)
        await bench.service.stop()
    }

    @Test func failingDecisionToolKeepsEntryWithToolError() async throws {
        let runner = try GateFixtureRunner(decisionToolExit: 7, decisionToolStderr: "Fixture tool refused this ruling.")
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git)
        let settings = WorkSourceSettings(
            queueCommand: EngineBench.queueCommand,
            decisionsCommand: GateFixtureRunner.decisionsCommand,
            decisionToolCommand: GateFixtureRunner.decisionToolCommand)
        try await bench.client.send(.setWorkSourceSettings(settings))
        await bench.service.liveState().settled()

        let before = try await bench.client.snapshot()
        let entry = try #require(before.inbox.entries.first { $0.kind == .deferredDecision })

        let expectedError = "exited 7: Fixture tool refused this ruling."
        await #expect(throws: ServiceConnectionError.refused(expectedError)) {
            try await bench.client.inboxAction(.answer("Bad ruling."), entryID: entry.id)
        }

        let after = try await bench.client.snapshot()
        #expect(after.inbox.entries.contains { $0.id == entry.id })
        #expect(after.inbox.actionStatus[entry.id] == .refused(expectedError))
        await bench.service.stop()
    }

    private func waitForCheckpoint(via client: ServiceClient, number: Int? = nil) async throws -> RunCheckpoint {
        for _ in 0..<500 {
            if let checkpoint = try await client.snapshot().runCheckpoint,
               number == nil || checkpoint.number == number {
                return checkpoint
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw RunHostError("checkpoint was not opened in time")
    }
}

private final class GateFixtureRunner: ProcessRunner, @unchecked Sendable {
    static let decisionsCommand = "fixture-decisions"
    static let decisionToolCommand = "fixture-decision-resolve {repository} {decision} {ruling}"

    let workers: CollisionProcesses
    let git = FakeProcessRunner(GateFixtureRunner.gitResponse)
    private let commands: FakeProcessRunner
    private let lock = NSLock()
    private var toolInvocations = 0
    private var launchedWorkers = 0

    var decisionToolCalls: Int { lock.withLock { toolInvocations } }
    var workerLaunches: Int { lock.withLock { launchedWorkers } }

    init(decisionToolExit: Int32 = 0, decisionToolStderr: String = "") throws {
        workers = try CollisionProcesses(items: ["S-901", "S-902"], fixtureOutcome: "built")
        let queueJSON = try String(contentsOf: Repository.fixture("queues/unattended.json"), encoding: .utf8)
        let decisionsJSON = try String(contentsOf: Repository.fixture("queues/decisions.json"), encoding: .utf8)
        let queueCommand = EngineBench.queueCommand
        let counter = LockCounter()
        self.counter = counter
        commands = FakeProcessRunner { request in
            switch (request.executable.lastPathComponent, request.arguments) {
            case ("sh", ["-c", queueCommand]):
                return .exits(0, lines: [queueJSON])
            case ("sh", ["-c", Self.decisionsCommand]):
                return .exits(0, lines: [decisionsJSON])
            case ("sh", let args) where args.count >= 3 && args[0] == "-c" && args[1].hasPrefix("fixture-decision-resolve"):
                counter.increment()
                return .exits(decisionToolExit, stderr: decisionToolStderr)
            case ("codex", ["--version"]):
                return .exits(0, lines: ["codex-cli 0.0.2-fixture"])
            case ("claude", ["--version"]):
                return .exits(0, lines: ["0.0.1-fixture (Claude Code)"])
            default:
                Issue.record("Unexpected fixture command: \(request.executable.lastPathComponent) \(request.arguments)")
                return .exits(127)
            }
        }
    }

    private let counter: LockCounter

    func start(_ request: ProcessRequest) throws -> RunningProcess {
        if request.executable.lastPathComponent == "sh",
           request.arguments.count >= 3, request.arguments[0] == "-c",
           request.arguments[1].hasPrefix("fixture-decision-resolve") {
            lock.withLock { toolInvocations += 1 }
        }
        guard Provider.allCases.contains(where: { $0.executableName == request.executable.lastPathComponent }),
              request.arguments != ["--version"] else {
            return try commands.start(request)
        }
        lock.withLock { launchedWorkers += 1 }
        return try workers.start(request)
    }

    private static func gitResponse(_ request: ProcessRequest) -> FakeProcessRunner.Script {
        guard let directory = request.workingDirectory else { return .exits(127) }
        let arguments = request.arguments
        if let prepared = DisconnectFixtureRunner.preparedCheckout(arguments, in: directory) { return prepared }
        switch arguments {
        case ["rev-parse", "--path-format=absolute", "--show-toplevel", "--git-dir", "--git-common-dir"]:
            let git = directory.appendingPathComponent(".git").path
            return .exits(0, lines: [directory.path, git, git])
        case ["rev-parse", "--abbrev-ref", "HEAD"]:
            switch directory.lastPathComponent {
            case "repository-S-901": return .exits(0, lines: ["croisquessein/S-901"])
            case "repository-S-902": return .exits(0, lines: ["croisquessein/S-902"])
            default: return .exits(127)
            }
        case ["config", "--get", "remote.origin.url"]:
            return .exits(0, lines: ["https://example.invalid/example/alpha.git"])
        case ["rev-parse", "HEAD"],
             ["rev-parse", "--verify", "--quiet", "HEAD^{commit}"],
             ["rev-parse", "--verify", "--quiet", "origin/master^{commit}"]:
            return .exits(0, lines: ["fixture-head"])
        case ["rev-parse", "--verify", "--quiet", "refs/heads/croisquessein/S-901^{commit}"],
             ["rev-parse", "--verify", "--quiet", "refs/heads/croisquessein/S-902^{commit}"],
             ["rev-parse", "--verify", "--quiet", "refs/croisquessein/snapshots/S-901^{commit}"],
             ["rev-parse", "--verify", "--quiet", "refs/croisquessein/snapshots/S-902^{commit}"]:
            return .exits(1)
        case ["rev-parse", "fixture-head^{tree}"], ["write-tree"]:
            return .exits(0, lines: ["fixture-tree"])
        case ["rev-parse", "--path-format=absolute", "--git-path", "index"],
             ["add", "README.md"], ["add", "--all"], ["read-tree", "fixture-head"],
             ["commit", "--quiet", "--no-verify", "--no-gpg-sign", "-m", "Start"],
             ["push", "--quiet", "origin", "HEAD:master"], ["fetch", "--quiet", "origin"],
             ["-c", "core.quotePath=false", "diff", "--stat=4096,4096", "--no-color", "fixture-head", "fixture-head"]:
            return .exits(0)
        default: break
        }
        if arguments.count == 5, arguments.starts(with: ["init", "--quiet", "--bare", "--initial-branch=master"]) {
            return .exits(0)
        }
        let checkoutPath: String
        if arguments.count == 4, arguments.starts(with: ["clone", "--quiet"]) {
            checkoutPath = arguments[3]
        } else if arguments.count == 7, arguments.starts(with: ["worktree", "add", "--quiet", "-b"]) {
            checkoutPath = arguments[5]
        } else {
            return .exits(127)
        }
        do {
            try FileManager.default.createDirectory(atPath: checkoutPath, withIntermediateDirectories: true)
            return .exits(0)
        } catch {
            return .exits(1, stderr: String(describing: error))
        }
    }
}

private final class LockCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func increment() { lock.withLock { count += 1 } }
}

private final class GateWakeCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var available = 0
    private var waiters: [CheckedContinuation<Bool, Never>] = []

    func acquire() -> @Sendable () -> Void {
        return {
            let waiter: CheckedContinuation<Bool, Never>? = self.lock.withLock {
                if !self.waiters.isEmpty {
                    return self.waiters.removeFirst()
                }
                self.available += 1
                return nil
            }
            waiter?.resume(returning: true)
        }
    }

    func waitForRelease() async -> Bool {
        await withCheckedContinuation { continuation in
            let ready: Bool = lock.withLock {
                if available > 0 {
                    available -= 1
                    return true
                }
                waiters.append(continuation)
                return false
            }
            if ready { continuation.resume(returning: true) }
        }
    }
}
