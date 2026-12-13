@testable import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

/// S-91: metrics figures, friction flags, receipt notes, milestone candidates, effect checks,
/// candidate Accept/Drop, and Mark landed are live in the background agent.
@Suite struct ImprovementHostTests {
    /// 1. The snapshot's figures equal S-55's, and its verdicts S-65's, for the same records.
    @Test func snapshotFiguresEqualS55AndVerdictsEqualS65ForTheFixtureMonth() async throws {
        let folder = try TemporaryFolder()
        let home = try TemporaryFolder()
        let month = try MetricsMonth.read(Repository.fixture("metrics/month.json"))

        // Seed the fixture month plus an accepted improvement with baseline and after items.
        let store = try Store(folder: folder.url)
        try await month.seed(into: store)
        let acceptedAt = month.now - 3_600
        let landedAt = acceptedAt + 60
        let fingerprint = try #require(
            ImprovementFingerprint(category: .tokens, target: "slice", worktree: ""))
        let candidate = ImprovementCandidate(fingerprint: fingerprint, raisedAt: acceptedAt, sightings: [])
        try await store.insertEffectFixture(candidate, filedAs: "H-901", at: acceptedAt)
        _ = try await EffectCheck(store: store, clock: ManualClock(now: landedAt)).markLanded(fingerprint.key)
        for index in 0..<3 {
            let at = landedAt + Double((index + 1) * 300)
            try await store.recordSession(SessionRecord(
                item: "after-\(index)", account: .codex, startedAt: at - 60, endedAt: at,
                exit: .completed, worktree: "", tokens: TokenCounts(input: 1_000)))
            try await store.recordOutcomes([OutcomeAction(
                item: "after-\(index)", outcome: .landed, step: .closed, reason: "confirmed on remote", at: at)])
        }
        try await store.setImprovementSettings(ImprovementSettings(effectItems: 3, effectMarginPercent: 10))
        let clock = ManualClock(now: month.now)
        let expectedMetrics = try await MetricsQuery(store: store, clock: clock).state()
        let expectedImprovements = try await EffectCheck(store: store, clock: clock).state()
        await store.close()

        let service = RunService(folder: folder.url, clock: clock, home: home.url)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()
        let snapshot = try await client.snapshot()

        #expect(snapshot.metrics == expectedMetrics)
        #expect(snapshot.metrics.accounts.count == 2)
        #expect(snapshot.improvements == expectedImprovements)
        #expect(snapshot.improvements?.checks.count == 1)
        #expect(snapshot.improvements?.checks.first?.verdict == .moved)
        await service.stop()
    }

    /// 2. Closing an item changes the figures; reading the snapshot twice computes them once.
    @Test func closingAnItemChangesFiguresWhileRepeatedSnapshotsComputeOnce() async throws {
        let folder = try TemporaryFolder()
        let home = try TemporaryFolder()
        let month = try MetricsMonth.read(Repository.fixture("metrics/month.json"))

        let seedStore = try Store(folder: folder.url)
        try await month.seed(into: seedStore)
        await seedStore.close()

        let clock = ManualClock(now: month.now)
        let service = RunService(folder: folder.url, clock: clock, home: home.url)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()

        let host = try #require(await service.improvementHost())
        let first = try await client.snapshot()
        let second = try await client.snapshot()
        #expect(first.metrics == second.metrics)
        #expect(await host.computationCount == 1)

        let beforeCompleted = try #require(first.metrics.account(.codex)?.period(days: 7)?.figures.completedItems)

        // Record a newly closed item in the store and notify the host of the item close.
        let writer = try Store(folder: folder.url)
        let closedAt = month.now
        try await writer.recordDecision(Decision(
            at: closedAt - 120, run: "run-live", item: "S-999", repository: MetricsMonth.repository,
            account: .codex, reason: "tier 2",
            inputs: DecisionInputs(mode: .automatic, item: ItemInputs(id: "S-999", tier: 2, itemClass: .slice))))
        try await writer.recordSession(SessionRecord(
            item: "S-999", account: .codex, startedAt: closedAt - 120, endedAt: closedAt,
            exit: .completed, worktree: "", tokens: TokenCounts(input: 4_000, output: 1_000)))
        try await writer.recordOutcomes([OutcomeAction(
            item: "S-999", outcome: .landed, step: .closed, reason: "confirmed on remote", at: closedAt)])
        await writer.close()

        // Snapshot before itemClosed still serves the cached answer without recomputing.
        let cached = try await client.snapshot()
        #expect(cached.metrics.account(.codex)?.period(days: 7)?.figures.completedItems == beforeCompleted)
        #expect(await host.computationCount == 1)

        await host.itemClosed()
        let after = try await client.snapshot()
        let afterAgain = try await client.snapshot()
        #expect(after.metrics.account(.codex)?.period(days: 7)?.figures.completedItems == beforeCompleted + 1)
        #expect(after.metrics == afterAgain.metrics)
        #expect(await host.computationCount == 2)
        await service.stop()
    }

    /// 3. A captured session with a notes section has its notes stored; an unreadable one is
    /// recorded and the item closes. Also covers friction evaluation on session capture and
    /// milestone candidate refresh.
    @Test func capturedSessionNotesAndUnreadableNotesAreRecordedWithoutHoldingUpItemClose() async throws {
        let folder = try TemporaryFolder()
        let home = try TemporaryFolder()
        let repo = try await TempRepo.make()
        let baseCommit = try await repo.git.commit("HEAD", in: repo.clone)
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        let service = RunService(folder: folder.url, clock: clock, home: home.url)
        await service.start()
        let host = try #require(await service.improvementHost())

        let store = try Store(folder: folder.url)
        try await store.setImprovementSettings(ImprovementSettings(noteSightings: 1))
        let runFolder = RunFolder(url: folder.url.appendingPathComponent("run-notes", isDirectory: true))
        let capture = ExitCapture(
            git: repo.git, store: store, clock: clock, settings: CaptureSettings(), runFolder: runFolder)

        // Valid notes section.
        let validReceipt = """
            ## Summary
            Finished S-101.

            ## Improvements
            - Category: tooling
            Observation: build script re-resolves packages on every run
            Evidence: swift test took 45s with 18s in resolution
            Proposal: cache package resolution in build/dd
            Target: test/run.sh
            """
        let validEvents: [SessionEvent] = [
            .started(session: "sess-1", model: nil),
            .message(validReceipt),
            .tokens(TokenCounts(input: 2_000, output: 500)),
            .exit(SessionExit(status: 0, stderr: "")),
        ]
        let validRecord = try await capture.capture(
            item: "S-101", account: .codex, worktree: repo.clone, baseCommit: baseCommit,
            events: validEvents, lines: [], exit: .completed, startedAt: clock.now - 60)
        await host.sessionCaptured()

        let storedSessions = try await store.sessionsWithIDs()
        let validID = try #require(storedSessions.first(where: { $0.record.item == "S-101" })?.id)
        let storedValid = try #require(try await store.improvementNotes(sessionID: validID))
        #expect(storedValid.state == .notes)
        #expect(storedValid.notes.count == 1)
        #expect(storedValid.notes.first?.target == "test/run.sh")
        #expect(storedValid.rejections.isEmpty)
        #expect(validRecord.item == "S-101")

        // Unreadable / malformed notes section: missing evidence and target.
        clock.advance(by: .seconds(120))
        let unreadableReceipt = """
            ## Summary
            Finished S-102.

            ## Improvements
            - Category: mystery-kind
            Observation: something felt slow
            """
        let unreadableEvents: [SessionEvent] = [
            .started(session: "sess-2", model: nil),
            .message(unreadableReceipt),
            .tokens(TokenCounts(input: 1_500, output: 400)),
            .exit(SessionExit(status: 0, stderr: "")),
        ]
        _ = try await capture.capture(
            item: "S-102", account: .claudeCode, worktree: repo.clone, baseCommit: baseCommit,
            events: unreadableEvents, lines: [], exit: .completed, startedAt: clock.now - 60)
        await host.sessionCaptured()
        // The item still closes cleanly despite the unreadable note and unclassed friction skips.
        try await store.recordOutcomes([OutcomeAction(
            item: "S-102", outcome: .landed, step: .closed, reason: "confirmed on remote", at: clock.now)])
        await host.itemClosed()

        let unreadableID = try #require(try await store.sessionsWithIDs().first(where: { $0.record.item == "S-102" })?.id)
        let storedUnreadable = try #require(try await store.improvementNotes(sessionID: unreadableID))
        #expect(storedUnreadable.state == .notes)
        #expect(storedUnreadable.notes.isEmpty)
        #expect(storedUnreadable.rejections.count == 1)
        #expect(storedUnreadable.rejections.first?.reason == .noEvidence)

        // Friction evaluations were recorded for both sessions, with skips recorded rather than throwing.
        let friction = try await store.friction()
        #expect(friction.count == 2)
        #expect(friction.allSatisfy { !$0.skipped.isEmpty })
        #expect(await host.lastFrictionError == nil)

        // Milestone refresh surfaces the valid note's candidate in the live inbox snapshot.
        try await store.refreshImprovementCandidates(at: clock.now)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        let snapshot = try await client.snapshot()
        #expect(snapshot.inbox.entries.contains { $0.kind == .improvementCandidate && $0.subject == "test/run.sh" })
        #expect(snapshot.metrics.account(.claudeCode)?.period(days: 7)?.figures.completedItems == 1)
        await store.close()
        await service.stop()
    }

    @Test func unreadableHistoricalEvidenceCannotRollBackANewCapture() async throws {
        let folder = try TemporaryFolder()
        let store = try Store(folder: folder.url)
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        try await store.setImprovementSettings(ImprovementSettings(noteSightings: 1))
        try await store.recordSession(SessionRecord(
            item: "older", account: .codex, startedAt: clock.now - 120, endedAt: clock.now - 60,
            exit: .completed, worktree: "", tokens: TokenCounts(input: 500)))
        try await FrictionCheck(store: store, clock: clock).run()
        try await store.execute("UPDATE improvement_notes SET record = 'unreadable'")
        try await store.execute("UPDATE friction SET record = 'unreadable'")
        let receipt = """
            ## Improvements
            - Category: tooling
            Observation: build repeats work
            Evidence: took 45s
            Proposal: cache build artifacts
            Target: test/run.sh
            """
        try await store.recordSession(SessionRecord(
            item: "newer", account: .codex, startedAt: clock.now - 60, endedAt: clock.now,
            exit: .completed, receipt: receipt, worktree: "", tokens: TokenCounts(input: 500)))
        #expect(try await store.sessions().count == 2)
        #expect(try await store.improvementCandidates().first?.fingerprint.key == "tooling|test/run.sh")
        await store.close()
    }

    @Test func closedStorePreservesCachedFiguresAndRefusesMarks() async throws {
        let folder = try TemporaryFolder()
        let store = try Store(folder: folder.url)
        let host = ImprovementHost(store: store, clock: ManualClock())
        await host.refresh()
        let before = await host.cachedState()
        await store.close()
        await host.sessionCaptured()
        await host.refresh()
        #expect(await host.lastRefreshError != nil)
        #expect(await host.lastFrictionError != nil)
        #expect(await host.cachedState().metrics == before.metrics)
        guard case .refused = await host.markLanded(fingerprint: "tooling|test", requestID: UUID()) else {
            Issue.record("a closed store cannot record a landing")
            return
        }
    }

    /// 4. Accept files once when the request is repeated, and a failing command keeps the entry
    /// with its error.
    @Test func acceptFilesOnceWhenRepeatedAndFailingCommandKeepsEntryWithError() async throws {
        let folder = try TemporaryFolder()
        let home = try TemporaryFolder()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))

        // Seed two candidates by recording notes with noteSightings = 1.
        let seedStore = try Store(folder: folder.url)
        try await seedStore.setImprovementSettings(ImprovementSettings(noteSightings: 1))
        let receipt = """
            ## Improvements
            - Category: tooling
            Observation: build script repeats work
            Evidence: took 45s
            Proposal: cache build artifacts
            Target: test/run.sh
            """
        try await seedStore.recordSession(SessionRecord(
            item: "S-201", account: .codex, startedAt: clock.now - 120, endedAt: clock.now - 60,
            exit: .completed, receipt: receipt, worktree: "", tokens: TokenCounts(input: 1_000)))
        try await seedStore.refreshImprovementCandidates(at: clock.now)
        await seedStore.close()

        let captureFile = folder.url.appendingPathComponent("filed-request.json")
        let callLog = folder.url.appendingPathComponent("calls.log")
        let fixtureBin = Repository.fixture("bin/file-improvement").path
        let failingCmd = "\(quoted(fixtureBin)) \(quoted(captureFile.path)) '#fail'"
        let succeedingCmd = "printf 'call\\n' >> \(quoted(callLog.path)); \(quoted(fixtureBin)) \(quoted(captureFile.path))"

        let service = RunService(folder: folder.url, clock: clock, home: home.url)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()

        // First: failing command keeps the entry in the inbox with its error.
        try await client.send(.setImprovementSettings(ImprovementSettings(
            noteSightings: 1, filingCommand: failingCmd)))
        let initialSnapshot = try await client.snapshot()
        let candidateEntry = try #require(initialSnapshot.inbox.entries.first { $0.kind == .improvementCandidate })

        await #expect(throws: ServiceConnectionError.self) {
            try await client.inboxAction(.acceptCandidate, entryID: candidateEntry.id, requestID: UUID())
        }
        let afterFailure = try await client.snapshot()
        #expect(afterFailure.inbox.entries.contains { $0.id == candidateEntry.id })
        if case .refused(let reason) = afterFailure.inbox.actionStatus[candidateEntry.id] {
            #expect(reason.contains("fixture filing refused"))
        } else {
            Issue.record("expected .refused actionStatus after failing filing command, got \(String(describing: afterFailure.inbox.actionStatus[candidateEntry.id]))")
        }
        #expect(afterFailure.improvements?.checks.isEmpty == true)

        // Second: succeeding command files once even when the same requestID is repeated,
        // and a second request with a new requestID is refused without filing again.
        try await client.send(.setImprovementSettings(ImprovementSettings(
            noteSightings: 1, filingCommand: succeedingCmd)))
        let acceptID = UUID()
        let firstStatus = try await client.inboxAction(.acceptCandidate, entryID: candidateEntry.id, requestID: acceptID)
        let repeatedStatus = try await client.inboxAction(.acceptCandidate, entryID: candidateEntry.id, requestID: acceptID)
        #expect(firstStatus == nil)
        #expect(repeatedStatus == nil)

        await #expect(throws: ServiceConnectionError.refused(InboxActionError.staleEntry.description)) {
            try await client.inboxAction(.acceptCandidate, entryID: candidateEntry.id, requestID: UUID())
        }

        let calls = try String(contentsOf: callLog, encoding: .utf8).split(whereSeparator: \.isNewline)
        #expect(calls.count == 1)

        let afterAccept = try await client.snapshot()
        #expect(!afterAccept.inbox.entries.contains { $0.id == candidateEntry.id })
        let filed = try #require(afterAccept.improvements?.checks.first)
        #expect(filed.rowID == "B-901")
        #expect(filed.verdict == .waitingForChange)
        #expect(filed.canMarkLanded == true)
        await service.stop()
    }

    /// 5. Mark landed moves an improvement to waiting for its items.
    @Test func markLandedMovesImprovementToWaitingForItsItems() async throws {
        let folder = try TemporaryFolder()
        let home = try TemporaryFolder()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))

        let seedStore = try Store(folder: folder.url)
        let acceptedAt = clock.now - 3_600
        let fingerprint = try #require(
            ImprovementFingerprint(category: .tooling, target: "test/run.sh", worktree: ""))
        let candidate = ImprovementCandidate(fingerprint: fingerprint, raisedAt: acceptedAt, sightings: [])
        try await seedStore.insertEffectFixture(candidate, filedAs: "H-45", at: acceptedAt)
        await seedStore.close()

        let service = RunService(folder: folder.url, clock: clock, home: home.url)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        await service.start()

        let before = try await client.snapshot()
        let beforeCheck = try #require(before.improvements?.checks.first)
        #expect(beforeCheck.verdict == .waitingForChange)
        #expect(beforeCheck.landedAt == nil)
        #expect(beforeCheck.canMarkLanded == true)

        let markID = UUID()
        let marked = try await client.markImprovementLanded(fingerprint: fingerprint.key, requestID: markID)
        #expect(marked == true)
        // Repeating the same requestID returns the cached first answer.
        let replayed = try await client.markImprovementLanded(fingerprint: fingerprint.key, requestID: markID)
        #expect(replayed == true)
        // A new requestID sees it is already landed and returns false.
        let second = try await client.markImprovementLanded(fingerprint: fingerprint.key, requestID: UUID())
        #expect(second == false)

        let after = try await client.snapshot()
        let afterCheck = try #require(after.improvements?.checks.first)
        #expect(afterCheck.landedAt != nil)
        #expect(afterCheck.verdict == .tooFewItems)
        #expect(afterCheck.canMarkLanded == false)
        await service.stop()
    }
}

private func quoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}
