@testable import CroisquesseinKit
import CroisquesseinTestSupport
@testable import CroisquesseinUI
import Foundation
import Testing

// Its waits poll until the condition holds, bounded by this limit rather than a count of polls
// that a loaded machine spends first (B-35). The limit only stops a condition that never comes.
@MainActor @Suite(.timeLimit(.minutes(5))) struct ServiceInboxActionsTests {
    @Test func inboxActionsRequeueParkedItemAndSurfaceRefusalCleanly() async throws {
        let folder = scratchFolder()
        let home = scratchFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: home)
        }
        let clock = ManualClock()
        let queueJSON = try String(contentsOf: Repository.fixture("queues/unattended.json"), encoding: .utf8)
        let runner = FakeProcessRunner { request in
            if request.executable.lastPathComponent == "sh", request.arguments == ["-c", "fixture-queue"] {
                return .exits(0, lines: [queueJSON])
            }
            return .exits(127)
        }
        let service = RunService(folder: folder, clock: clock, home: home, processRunner: runner, keepAwake: { {} })
        let store = try Store(folder: folder)
        try await store.park(ParkedItem(
            item: "S-901", reason: "repetition", detail: "Repeated tool call", parkedAt: clock.now))
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: "fixture-queue")))
        await service.start()
        await service.liveState().settled()

        let window = MainWindowModel(client: client, clock: clock)
        #expect(window.inboxActions == nil)
        await window.reload()
        let actions = try #require(window.inboxActions)
        #expect(window.snapshot.inbox.entries.contains { $0.id == "item:S-901" })

        let status = try await actions.handler(.requeue, "item:S-901")
        #expect(status == nil)
        #expect(window.snapshot.inbox.entries.contains { $0.id == "item:S-901" } == false)
        #expect(window.snapshot.queue.order?.eligible.contains("S-901") == true)

        // A stale entry surfaces the clean refusal reason without the connection wrapper.
        do {
            _ = try await actions.handler(.requeue, "item:S-901")
            Issue.record("expected refusal for stale entry")
        } catch let error as ServiceInboxActions.Refusal {
            #expect(error.description == InboxActionError.staleEntry.description)
        }
        await service.stop()
    }

    @Test func mainWindowModelAnswersOpenGateAndClearsCheckpoint() async throws {
        let folder = scratchFolder()
        let home = scratchFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: home)
        }
        let clock = ManualClock()
        let queueJSON = try String(contentsOf: Repository.fixture("queues/unattended.json"), encoding: .utf8)
        let runner = FakeProcessRunner { request in
            if request.executable.lastPathComponent == "sh", request.arguments == ["-c", "fixture-queue"] {
                return .exits(0, lines: [queueJSON])
            }
            return .exits(127)
        }
        let service = RunService(folder: folder, clock: clock, home: home, processRunner: runner, keepAwake: { {} })
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        try await client.send(.setCLISearchPath(CLISearchPath(folders: [])))
        try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: "fixture-queue")))
        await service.start()
        await service.liveState().settled()

        let runControl = RunControlModel(client: client, clock: clock)
        let window = MainWindowModel(client: client, clock: clock, runControl: runControl)
        await window.reload()
        runControl.mode = .attended
        runControl.itemCount = 1
        await runControl.startSelected()

        try await pollUntil(every: .milliseconds(10)) {
            await window.reload()
            return window.snapshot.runCheckpoint != nil
        }
        let gate = try #require(window.snapshot.runCheckpoint)
        #expect(gate.number == 1)
        // The window lists the review in the Inbox under the id Sessions opens (S-148).
        let review = try #require(window.snapshot.pendingReview)
        #expect(window.snapshot.inbox.entries.contains { $0.id == review.id })

        await window.answerCheckpoint(.stop, for: review)
        #expect(window.checkpointActionFailure == nil)
        #expect(window.snapshot.runCheckpoint == nil)
        // The other route's answer to the same review is never sent.
        #expect(window.reviewAnswers.answered(review))
        await window.answerCheckpoint(.proceed, for: review)
        #expect(window.checkpointActionFailure == nil)

        try await pollUntil(every: .milliseconds(10)) {
            await window.reload()
            return window.snapshot.hostedRun?.running == false
        }
        #expect(window.snapshot.hostedRun?.stop?.kind == .maintainer)
        await service.stop()
    }

    @Test func candidateAcceptDropAndMetricsMarkLandedFlowThroughMainWindowModel() async throws {
        let folder = scratchFolder()
        let home = scratchFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: home)
        }
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let captureFile = folder.appendingPathComponent("filed.json")
        let fixtureBin = Repository.fixture("bin/file-improvement").path
        let filingCommand = "'\(fixtureBin)' '\(captureFile.path)'"

        let seedStore = try Store(folder: folder)
        try await seedStore.setImprovementSettings(ImprovementSettings(noteSightings: 1, filingCommand: filingCommand))
        let acceptReceipt = """
            ## Improvements
            - Category: tooling
            Observation: build repeats work
            Evidence: 45s run
            Proposal: cache build outputs
            Target: test/run.sh
            """
        let dropReceipt = """
            ## Improvements
            - Category: brief
            Observation: unclear note
            Evidence: 2 retries
            Proposal: clarify prompt
            Target: docs/BRIEF.md
            """
        try await seedStore.recordSession(SessionRecord(
            item: "S-301", account: .codex, startedAt: clock.now - 240, endedAt: clock.now - 180,
            exit: .completed, receipt: acceptReceipt, worktree: "", tokens: TokenCounts(input: 1_000)))
        try await seedStore.recordSession(SessionRecord(
            item: "S-302", account: .codex, startedAt: clock.now - 120, endedAt: clock.now - 60,
            exit: .completed, receipt: dropReceipt, worktree: "", tokens: TokenCounts(input: 1_000)))
        try await seedStore.refreshImprovementCandidates(at: clock.now)
        await seedStore.close()

        let service = RunService(folder: folder, clock: clock, home: home)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()

        let window = MainWindowModel(client: client, clock: clock)
        #expect(window.metricsActions == nil)
        await window.reload()
        let inboxActions = try #require(window.inboxActions)
        let metricsActions = try #require(window.metricsActions)

        let acceptEntry = try #require(window.snapshot.inbox.entries.first { $0.subject == "test/run.sh" })
        let dropEntry = try #require(window.snapshot.inbox.entries.first { $0.subject == "docs/brief.md" })

        // Accept files through the fixture command and surfaces the new check in Metrics.
        let acceptStatus = try await inboxActions.handler(.acceptCandidate, acceptEntry.id)
        #expect(acceptStatus == nil)
        #expect(!window.snapshot.inbox.entries.contains { $0.id == acceptEntry.id })
        let filed = try #require(window.snapshot.improvements?.checks.first { $0.rowID == "B-901" })
        #expect(filed.verdict == .waitingForChange)
        #expect(filed.canMarkLanded == true)

        // Drop removes the second candidate from the inbox.
        let dropStatus = try await inboxActions.handler(.dropCandidate("already covered"), dropEntry.id)
        #expect(dropStatus == nil)
        #expect(!window.snapshot.inbox.entries.contains { $0.id == dropEntry.id })

        // Mark landed moves the accepted tooling improvement to waiting for its items (.tooFewItems).
        let marked = try await metricsActions.markLanded(filed.fingerprint)
        #expect(marked == true)
        let updated = try #require(window.snapshot.improvements?.checks.first { $0.fingerprint == filed.fingerprint })
        #expect(updated.verdict == .tooFewItems)
        #expect(updated.canMarkLanded == false)

        await service.stop()
    }

    @Test func metricsFailuresRefreshTheWindowAndExposeTheReason() async throws {
        struct FailingConnector: ServiceConnector {
            let failure: ServiceConnectionError
            func connect() async throws -> any ServiceConnection { throw failure }
        }
        let refreshes = RefreshCounter()
        for failure in [ServiceConnectionError.refused("store unavailable"), .interrupted] {
            let client = ServiceClient(connector: FailingConnector(failure: failure))
            let actions = ServiceMetricsActions(client: client) { await refreshes.record() }
            do {
                try await actions.markLanded("tooling|test")
                Issue.record("Expected a failed mark")
            } catch let refusal as ServiceMetricsActions.Refusal {
                #expect(failure == .refused(refusal.description))
            } catch {
                #expect(error as? ServiceConnectionError == .interrupted)
                #expect(failure == .interrupted)
            }
        }
        #expect(await refreshes.count == 2)
    }

    private actor RefreshCounter {
        var count = 0
        func record() { count += 1 }
    }

    private func scratchFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-actions-\(UUID())", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
