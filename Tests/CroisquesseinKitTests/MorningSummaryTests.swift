import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct MorningSummaryTests {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    @Test func reportsOnceAtTheSelectedTimeAndUsesConsecutiveCutoffs() async throws {
        let clock = ManualClock(now: date(12, 8, 14, second: 59))
        let notifier = FakeNotifier()
        let policy = NotificationPolicy(notifier: notifier, clock: clock)
        let schedule = MorningSummarySchedule(policy: policy, clock: clock, calendar: utc)
        let minute = 8 * 60 + 15
        let input = MorningSummaryInput(
            outcomes: [
                outcome("Too early", .closed, at: date(11, 8, 15)),
                outcome("Landed", .closed, at: date(11, 9)),
                outcome("Landed", .closed, at: date(11, 10)),
                outcome("Unverified", .landingUnconfirmed, at: date(11, 11)),
                outcome("Parked", .parked, at: date(12, 8, 15), reason: "Needs a ruling"),
                outcome("Tomorrow", .closed, at: date(12, 8, 16)),
            ],
            decisions: [Decision(
                at: date(12, 7), run: "manual", item: "Manual", repository: "demo", kind: .park,
                account: nil, reason: "Waiting for input")],
            inbox: .init(entries: [
                InboxItem(id: "D-1", kind: .deferredDecision, subject: "D-1", reason: "Needs a ruling"),
            ]),
            cooldowns: [
                .claudeCode: Cooldown(window: .fiveHour, since: date(12, 5), until: date(12, 10), basis: .stated),
                .codex: Cooldown(window: .fiveHour, since: date(12, 4), until: date(12, 8, 15), basis: .stated),
            ],
            sessions: [
                session(.codex, endedAt: date(11, 8, 15), tokens: 999),
                session(.codex, endedAt: date(11, 18), tokens: 3),
                session(.codex, endedAt: date(12, 8, 15), tokens: 4),
                session(.claudeCode, endedAt: date(12, 8), tokens: 2),
                session(.claudeCode, endedAt: date(12, 8, 16), tokens: 5),
            ])
        #expect(await schedule.postIfDue(at: -1, input: input) == nil)
        #expect(await schedule.postIfDue(at: minute, input: input) == nil)
        #expect(await notifier.posted.isEmpty)

        clock.advance(to: date(12, 8, 15))
        async let first = schedule.postIfDue(at: minute, input: input)
        async let second = schedule.postIfDue(at: minute, input: input)
        let cutoffs = await [first, second].compactMap { $0 }
        #expect(cutoffs == [date(12, 8, 15)])
        let firstPosts = await notifier.posted
        #expect(firstPosts.count == 1)
        let summary = try #require(firstPosts.first?.summary)
        #expect(summary.since == date(11, 8, 15))
        #expect(summary.cutoff == date(12, 8, 15))
        #expect(summary.landed.map(\.id) == ["Landed"])
        #expect(summary.parked.map(\.item.id) == ["Manual", "Parked"])
        #expect(summary.parked.map(\.reason) == ["Waiting for input", "Needs a ruling"])
        #expect(summary.inboxCount == 1)
        #expect(summary.coolingUntil == [.claudeCode: date(12, 10)])
        #expect(summary.tokens == [.codex: 7, .claudeCode: 2])

        clock.advance(to: date(12, 9))
        #expect(await schedule.postIfDue(at: 9 * 60, input: input) == nil)
        clock.advance(to: date(13, 9))
        await schedule.postIfDue(at: 9 * 60, input: input)
        let laterPosts = await notifier.posted
        #expect(laterPosts.count == 2)
        let next = try #require(laterPosts.last?.summary)
        #expect(next.since == summary.cutoff)
        #expect(next.cutoff == date(13, 9))
        #expect(next.landed.map(\.id) == ["Tomorrow"])
        #expect(next.parked.isEmpty)
        #expect(next.tokens == [.claudeCode: 5])
        #expect(await notifier.permissionRequests == 0)
    }

    @Test(arguments: [true, false]) func emptySummaryRespectsQuietHoursUnlessAllowed(allowed: Bool) async throws {
        let clock = ManualClock(now: date(12, 6))
        let notifier = FakeNotifier()
        let settings = NotificationSettings(
            quietHoursEnabled: true, allowedDuringQuietHours: allowed ? [.morningSummary] : [])
        let policy = NotificationPolicy(notifier: notifier, settings: settings, clock: clock, calendar: utc)
        let schedule = MorningSummarySchedule(policy: policy, clock: clock, calendar: utc)

        await schedule.postIfDue(at: 6 * 60, input: .init())
        #expect(await notifier.posted.count == (allowed ? 1 : 0))

        clock.advance(to: date(12, 7))
        await notifier.waitForPosts(1)
        await schedule.postIfDue(at: 6 * 60, input: .init())
        let posted = await notifier.posted
        #expect(posted.count == 1)
        #expect(posted.first?.kind == .morningSummary)
        let summary = try #require(posted.first?.summary)
        #expect(!summary.hadActivity)
        #expect(summary.cutoff == date(12, 6))
        #expect(await notifier.permissionRequests == 0)
    }

    @Test func scenarioExportsWhatTheFakeNotifierPosted() async throws {
        let notifier = FakeNotifier()
        let result = try await ScenarioRunner().run(
            scenarioAt: Repository.fixture("scenarios/morning-summary.json"), morningSummaryNotifier: notifier)
        let records = try #require(result.morningSummaries)
        let posted = await notifier.posted
        #expect(records.map(\.id) == posted.map(\.id))
        #expect(records.map(\.contents) == posted.compactMap(\.summary))
        #expect(records.map(\.postedAt) == [date(12, 8), date(13, 8)])
        let workingDay = try #require(records.first?.contents)
        #expect(workingDay.landed.map(\.id) == ["S-01"])
        #expect(workingDay.parked.map(\.reason) == ["Waiting for D-01"])
        #expect(workingDay.inboxCount == 1)
        #expect(workingDay.coolingUntil == [.codex: date(12, 11)])
        #expect(workingDay.tokens == [.claudeCode: 21, .codex: 7])
        #expect(records.last?.contents.hadActivity == false)
        #expect(await notifier.permissionRequests == 0)
    }

    @Test func legacySettingsKeepQuietHoursAndAdoptTheDefaultSummaryTime() throws {
        let legacy = Data("""
            {"quietHoursEnabled":true,"startMinute":1200,"endMinute":480,"allowedDuringQuietHours":["inbox"]}
            """.utf8)
        var settings = try JSONDecoder().decode(NotificationSettings.self, from: legacy)
        #expect(settings == .init(
            quietHoursEnabled: true, startMinute: 1200, endMinute: 480, allowedDuringQuietHours: [.inbox]))
        #expect(settings.morningSummaryMinute == 480)

        settings.morningSummaryMinute = 516
        settings.allowedDuringQuietHours.insert(.morningSummary)
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(NotificationSettings.self, from: data) == settings)
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, second: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    private func outcome(_ item: String, _ step: OutcomeAction.Step, at: Date, reason: String = "") -> OutcomeAction {
        OutcomeAction(item: item, outcome: .landed, step: step, reason: reason, repository: "demo", at: at)
    }

    private func session(_ account: Provider, endedAt: Date, tokens: Int) -> SessionRecord {
        SessionRecord(
            item: "S-01", account: account, startedAt: endedAt.addingTimeInterval(-60), endedAt: endedAt,
            exit: .completed, worktree: "fixture", tokens: .init(input: tokens))
    }
}
