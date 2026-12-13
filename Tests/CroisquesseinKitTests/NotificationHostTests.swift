import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite(.serialized, .timeLimit(.minutes(1))) struct NotificationHostTests {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    /// S-90 test 1: a run finishing with no window open posts one notification, and a relaunch posts no second.
    @Test func runFinishedWithNoWindowOpenPostsOnceAndRelaunchPostsNoSecond() async throws {
        let wake = WakeAssertions()
        let runner = try DisconnectFixtureRunner()
        let bench = try await EngineBench.make(runner: runner, gitRunner: runner.git, keepAwake: wake.acquire)
        defer { runner.workers.finishAll() }
        var launches = runner.workers.launches.stream.makeAsyncIterator()

        let oneItem = RunRequest(mode: .unattended, bound: .items(1))
        let started = try await bench.client.send(.runControl(.start(oneItem), requestID: UUID()))
        let run = try #require(started.hostedRun?.run)

        // Hold the worker until the window disconnects. The run releases its wake assertion
        // only after the agent has recorded the notification.
        try #require(await launches.next() == "S-901")
        bench.connector.invalidateAll()
        await bench.client.disconnect()
        try #require(runner.workers.children["S-901"]).finish()
        try #require(await wake.waitForRelease())
        let finished = try #require(await bench.service.state().hostedRun)
        #expect(!finished.running)
        #expect(finished.stop?.kind == .bound)
        #expect(finished.stop?.taken == 1)

        let notifier = FakeNotifier()
        let relay = NotificationRelay(client: bench.client, notifier: notifier, clock: bench.clock)
        let firstCount = await relay.drainOnce()
        #expect(firstCount >= 1)
        let posted = await notifier.posted
        let runFinished = posted.filter { $0.kind == .runFinished }
        #expect(runFinished.count == 1)
        #expect(runFinished.first?.id == "run-finished:\(run)")
        #expect(runFinished.first?.subject == run)
        #expect(await notifier.permissionRequests == 0)

        let stateAfterPost = try await bench.client.notifications()
        #expect(stateAfterPost.due.isEmpty)
        #expect(stateAfterPost.posted.contains { $0.message.id == "run-finished:\(run)" })

        // Relaunch the agent on the same store folder and drain again: no second run-finished notification.
        await bench.service.stop()
        let storeFolder = bench.repo.folder.appendingPathComponent("store")
        let relaunched = RunService(
            folder: storeFolder, clock: bench.clock, home: bench.repo.folder.appendingPathComponent("home"),
            processRunner: runner, checkoutGit: bench.repo.git, keepAwake: { {} }, calendar: utc)
        await relaunched.start()
        let relaunchedClient = ServiceClient(connector: InProcessServiceConnector(service: relaunched))
        let relaunchedRelay = NotificationRelay(client: relaunchedClient, notifier: notifier, clock: bench.clock)
        _ = await relaunchedRelay.drainOnce()
        let postedAfterRelaunch = await notifier.posted.filter { $0.kind == .runFinished }
        #expect(postedAfterRelaunch.count == 1)
        #expect(await notifier.permissionRequests == 0)
        await relaunched.stop()
    }

    /// S-90 test 2: a new inbox entry and all accounts cooling each post one.
    @Test func newInboxEntryAndAllAccountsCoolingEachPostOnce() async throws {
        let folder = try TemporaryFolder()
        let start = date(day: 12, hour: 6)
        let clock = ManualClock(now: start)
        let service = RunService(folder: folder.url, clock: clock, calendar: utc)
        await service.start()

        // Seed a parked item (produces an inbox entry) and active cooldowns on every account.
        let store = try Store(folder: folder.url)
        try await store.park(ParkedItem(item: "S-42", reason: "Waiting on ruling", detail: "D-42", parkedAt: start))
        let claudeCooldown = Cooldown(window: .fiveHour, since: start, until: start.addingTimeInterval(3600), basis: .stated)
        let codexCooldown = Cooldown(window: .fiveHour, since: start.addingTimeInterval(10), until: start.addingTimeInterval(3600), basis: .stated)
        try await store.setCooldowns([.claudeCode: claudeCooldown, .codex: codexCooldown])

        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        let notifier = FakeNotifier()
        let relay = NotificationRelay(client: client, notifier: notifier, clock: clock)
        #expect(await relay.drainOnce() == 2)
        let firstBatch = await notifier.posted
        #expect(firstBatch.filter { $0.kind == .inbox }.count == 1)
        #expect(firstBatch.filter { $0.kind == .allAccountsCooling }.count == 1)
        #expect(await notifier.permissionRequests == 0)

        // A second poll does not duplicate either notification.
        #expect(await relay.drainOnce() == 0)
        #expect(await notifier.posted.count == 2)

        // When cooldowns expire and a later episode begins, allAccountsCooling posts once more.
        clock.advance(to: start.addingTimeInterval(4000))
        #expect(await relay.drainOnce() == 0)
        let laterStart = start.addingTimeInterval(5000)
        clock.advance(to: laterStart)
        let laterCooldown = Cooldown(window: .fiveHour, since: laterStart, until: laterStart.addingTimeInterval(3600), basis: .stated)
        try await store.setCooldowns([.claudeCode: laterCooldown, .codex: laterCooldown])
        #expect(await relay.drainOnce() == 1)
        #expect(await notifier.posted.filter { $0.kind == .allAccountsCooling }.count == 2)

        await store.close()
        await service.stop()
    }

    /// S-90 test 3: one raised while no process could post is posted when one can, with the time it happened.
    @Test func notificationRaisedWhileNoProcessCouldPostPostsLaterWithOccurredAt() async throws {
        let folder = try TemporaryFolder()
        let raisedAt = date(day: 12, hour: 5, minute: 30)
        let clock = ManualClock(now: raisedAt)
        let store = try Store(folder: folder.url)
        let host = NotificationHost(store: store, clock: clock, calendar: utc)
        await host.recordRunFinished(id: "run-offline")
        await store.close()

        // App was quit; 2 hours later (still before 08:00 summary) a fresh agent and app relay come online.
        let later = date(day: 12, hour: 7, minute: 30)
        clock.advance(to: later)
        let service = RunService(folder: folder.url, clock: clock, calendar: utc)
        await service.start()
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))

        // First attempt fails to post: notification must stay pending, not marked posted.
        let failingNotifier = FakeNotifier(postFailures: 1)
        let failingRelay = NotificationRelay(client: client, notifier: failingNotifier, clock: clock)
        #expect(await failingRelay.drainOnce() == 0)
        #expect(try await client.notifications().pending.count == 1)
        #expect(try await client.notifications().posted.isEmpty)

        // Second attempt succeeds and carries the original occurredAt timestamp.
        #expect(await failingRelay.drainOnce() == 1)
        let delivered = try #require(await failingNotifier.posted.first)
        #expect(delivered.id == "run-finished:run-offline")
        #expect(delivered.occurredAt == raisedAt)
        #expect(try await client.notifications().pending.isEmpty)
        #expect(try await client.notifications().posted.first?.postedAt == later)
        #expect(await failingNotifier.permissionRequests == 0)
        await service.stop()
    }

    /// S-90 test 4: quiet hours hold across a relaunch.
    @Test func quietHoursHoldAcrossARelaunch() async throws {
        let folder = try TemporaryFolder()
        let night = date(day: 12, hour: 23, minute: 15)
        let clock = ManualClock(now: night)

        let firstService = RunService(folder: folder.url, clock: clock, calendar: utc)
        let firstClient = ServiceClient(connector: InProcessServiceConnector(service: firstService))
        let quiet = NotificationSettings(
            quietHoursEnabled: true, startMinute: 22 * 60, endMinute: 7 * 60,
            allowedDuringQuietHours: [], morningSummaryMinute: 23 * 60 + 59)
        let saved = try await firstClient.send(.setNotificationSettings(quiet))
        #expect(saved.notificationSettings == quiet)
        await firstService.start()

        let store = try Store(folder: folder.url)
        try await store.park(ParkedItem(item: "S-99", reason: "Quiet-hours park", detail: "", parkedAt: night))
        await store.close()

        let notifier = FakeNotifier()
        let firstRelay = NotificationRelay(client: firstClient, notifier: notifier, clock: clock)
        #expect(await firstRelay.drainOnce() == 0)
        #expect(await notifier.posted.isEmpty)
        let duringQuiet = try await firstClient.notifications()
        #expect(duringQuiet.pending.count == 1)
        #expect(duringQuiet.due.isEmpty)
        await firstService.stop()

        // Relaunch at 01:00 (still quiet): must remain held.
        clock.advance(to: date(day: 13, hour: 1, minute: 0))
        let secondService = RunService(folder: folder.url, clock: clock, calendar: utc)
        await secondService.start()
        let secondClient = ServiceClient(connector: InProcessServiceConnector(service: secondService))
        let secondRelay = NotificationRelay(client: secondClient, notifier: notifier, clock: clock)
        #expect(await secondRelay.drainOnce() == 0)
        #expect(await notifier.posted.isEmpty)

        // Advance to 07:00 (quiet hours over): releases once with original occurredAt.
        clock.advance(to: date(day: 13, hour: 7, minute: 0))
        #expect(await secondRelay.drainOnce() == 1)
        let posted = try #require(await notifier.posted.first)
        #expect(posted.kind == .inbox)
        #expect(posted.occurredAt == night)
        #expect(await notifier.permissionRequests == 0)
        await secondService.stop()
    }

    /// S-90 test 5: the summary posts once at its time from the agent's records, and once late if
    /// the Mac was asleep at that time.
    @Test func morningSummaryPostsOnceAtItsTimeAndOnceLateAfterSleep() async throws {
        let folder = try TemporaryFolder()
        let beforeSummary = date(day: 12, hour: 7, minute: 59)
        let clock = ManualClock(now: beforeSummary)

        // Seed real store records from an overnight run.
        let store = try Store(folder: folder.url)
        _ = try await store.recordOutcomes([
            OutcomeAction(
                item: "S-10", outcome: .landed, step: .closed, reason: "merged", repository: "demo",
                at: date(day: 12, hour: 2, minute: 0)),
            OutcomeAction(
                item: "S-11", outcome: .deferred, step: .parked, reason: "Needs ruling", repository: "demo",
                at: date(day: 12, hour: 3, minute: 0)),
        ])
        _ = try await store.recordSession(SessionRecord(
            item: "S-10", account: .claudeCode,
            startedAt: date(day: 12, hour: 1, minute: 30), endedAt: date(day: 12, hour: 1, minute: 55),
            exit: .completed, worktree: "fixture", tokens: .init(input: 120, output: 30)))
        try await store.setCooldowns([
            .codex: Cooldown(window: .fiveHour, since: date(day: 12, hour: 6), until: date(day: 12, hour: 11), basis: .stated),
        ])

        let service = RunService(folder: folder.url, clock: clock, calendar: utc)
        await service.start()
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        let notifier = FakeNotifier()
        let relay = NotificationRelay(client: client, notifier: notifier, clock: clock)

        // Before 08:00: no morning summary yet.
        _ = await relay.drainOnce()
        #expect(await notifier.posted.filter { $0.kind == .morningSummary }.isEmpty)

        // At 08:00: posts once from the agent's store records.
        clock.advance(to: date(day: 12, hour: 8, minute: 0))
        _ = await relay.drainOnce()
        let day1Summaries = await notifier.posted.filter { $0.kind == .morningSummary }
        #expect(day1Summaries.count == 1)
        let summary = try #require(day1Summaries.first?.summary)
        #expect(summary.cutoff == date(day: 12, hour: 8, minute: 0))
        #expect(summary.landed.map(\.id) == ["S-10"])
        #expect(summary.parked.map(\.item.id) == ["S-11"])
        #expect(summary.tokens == [.claudeCode: 150])
        #expect(summary.coolingUntil == [.codex: date(day: 12, hour: 11)])

        // Relaunch at 08:30: no second summary for day 12.
        await service.stop()
        clock.advance(to: date(day: 12, hour: 8, minute: 30))
        let relaunched = RunService(folder: folder.url, clock: clock, calendar: utc)
        await relaunched.start()
        let relaunchedClient = ServiceClient(connector: InProcessServiceConnector(service: relaunched))
        let relaunchedRelay = NotificationRelay(client: relaunchedClient, notifier: notifier, clock: clock)
        _ = await relaunchedRelay.drainOnce()
        #expect(await notifier.posted.filter { $0.kind == .morningSummary }.count == 1)

        // Simulate Mac asleep across 08:00 on day 13, waking at 11:15: posts once late.
        _ = try await store.recordOutcomes([OutcomeAction(
            item: "S-12", outcome: .landed, step: .closed, reason: "merged", repository: "demo",
            at: date(day: 13, hour: 4, minute: 0))])
        clock.advance(to: date(day: 13, hour: 11, minute: 15))
        _ = await relaunchedRelay.drainOnce()
        let day2Summaries = await notifier.posted.filter { $0.kind == .morningSummary }
        #expect(day2Summaries.count == 2)
        let lateSummary = try #require(day2Summaries.last?.summary)
        #expect(lateSummary.since == date(day: 12, hour: 8, minute: 0))
        #expect(lateSummary.cutoff == date(day: 13, hour: 8, minute: 0))
        #expect(lateSummary.landed.map(\.id) == ["S-12"])

        // Second check at 11:30 posts no duplicate.
        clock.advance(to: date(day: 13, hour: 11, minute: 30))
        _ = await relaunchedRelay.drainOnce()
        #expect(await notifier.posted.filter { $0.kind == .morningSummary }.count == 2)
        #expect(await notifier.permissionRequests == 0)

        await store.close()
        await relaunched.stop()
    }

    /// Edge case: NotificationRelay.watch() drains and stops cleanly on cancellation.
    @Test func relayWatchDrainsAndStopsOnCancellation() async throws {
        let folder = try TemporaryFolder()
        let now = date(day: 12, hour: 6)
        let clock = ManualClock(now: now)
        let store = try Store(folder: folder.url)
        let host = NotificationHost(store: store, clock: clock, calendar: utc)
        await host.recordRunFinished(id: "run-watch")
        await store.close()

        let service = RunService(folder: folder.url, clock: clock, calendar: utc)
        await service.start()
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        let notifier = FakeNotifier()
        let relay = NotificationRelay(client: client, notifier: notifier, clock: clock, interval: .seconds(5))
        let watchTask = Task { await relay.watch() }
        await notifier.waitForPosts(1)
        watchTask.cancel()
        await watchTask.value
        #expect(await notifier.posted.map(\.id) == ["run-finished:run-watch"])
        #expect(await notifier.permissionRequests == 0)
        await service.stop()
    }

    private func date(day: Int, hour: Int, minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
}
