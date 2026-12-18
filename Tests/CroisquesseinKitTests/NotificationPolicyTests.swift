import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct NotificationPolicyTests {
    private let utc = Calendar(identifier: .gregorian, timeZone: TimeZone(secondsFromGMT: 0)!)
    private let entry = InboxItem(
        id: "decision:D-1", kind: .deferredDecision, subject: "D-1", reason: "Choose a default", blockedItems: 1)

    @Test func eventsPostOnceWithMatchingDestinationsWithoutRequestingPermission() async {
        let notifier = FakeNotifier()
        let clock = ManualClock()
        let policy = NotificationPolicy(notifier: notifier, clock: clock)
        let inbox = NotificationMessage.inbox(entry)
        let cooling = NotificationMessage.allAccountsCooling(since: clock.now)
        let run = NotificationMessage.runFinished(id: "run-1")
        #expect(await notifier.permissionRequests == 0)

        await policy.submit(inbox)
        await policy.submit(cooling)
        await policy.submit(run)
        await policy.submit(inbox)
        await policy.submit(cooling)
        await policy.submit(run)

        #expect(await notifier.posted == [inbox, cooling, run])
        #expect(await notifier.permissionRequests == 0)
        #expect(inbox.destination == .init(view: "inbox", item: entry.id, target: .init(entry.target)))
        #expect(cooling.destination == .init(view: "accounts"))
        #expect(run.destination == .init(view: "decisions", item: "run-1"))

        clock.advance(by: .seconds(1))
        let laterEpisode = NotificationMessage.allAccountsCooling(since: clock.now)
        await policy.submit(laterEpisode)
        #expect(await notifier.posted == [inbox, cooling, run, laterEpisode])
    }

    @Test(.timeLimit(.minutes(1))) func overnightQuietHoursReleaseDeferredMessagesAtTheEnd() async {
        let notifier = FakeNotifier()
        let clock = ManualClock(now: date(day: 1, hour: 22))
        let settings = NotificationSettings(quietHoursEnabled: true, allowedDuringQuietHours: [.allAccountsCooling])
        let policy = NotificationPolicy(notifier: notifier, settings: settings, clock: clock, calendar: utc)
        let inbox = NotificationMessage.inbox(entry)
        let cooling = NotificationMessage.allAccountsCooling(since: clock.now)
        let run = NotificationMessage.runFinished(id: "run-2")

        await policy.submit(inbox)
        await policy.submit(inbox)
        await policy.submit(cooling)
        await policy.submit(run)

        clock.advance(to: date(day: 2, hour: 6, minute: 59))
        #expect(await notifier.posted == [cooling])
        await clock.waitForSleepers()
        clock.advance(to: date(day: 2, hour: 7))
        await notifier.waitForPosts(3)
        #expect(await notifier.posted == [cooling, inbox, run])
        await policy.deliverReady()
        #expect(await notifier.posted.count == 3)
    }

    @Test func sameDayHoursAndSettingsChangesReleaseOnlyTheRightMessages() async {
        let notifier = FakeNotifier()
        let clock = ManualClock(now: date(day: 1, hour: 12))
        var settings = NotificationSettings(quietHoursEnabled: true, startMinute: 12 * 60, endMinute: 14 * 60)
        let policy = NotificationPolicy(notifier: notifier, settings: settings, clock: clock, calendar: utc)
        let inbox = NotificationMessage.inbox(entry)
        let run = NotificationMessage.runFinished(id: "run-3")
        #expect(settings.quietUntil(clock.now, in: utc) == date(day: 1, hour: 14))
        #expect(settings.quietUntil(date(day: 1, hour: 14), in: utc) == nil)

        await policy.submit(inbox)
        await policy.submit(run)
        #expect(await notifier.posted.isEmpty)

        settings.allowedDuringQuietHours.insert(.inbox)
        await policy.updateSettings(settings)
        #expect(await notifier.posted == [inbox])
        settings.quietHoursEnabled = false
        await policy.updateSettings(settings)
        #expect(await notifier.posted == [inbox, run])

        settings.quietHoursEnabled = true
        settings.endMinute = settings.startMinute
        #expect(settings.quietUntil(clock.now, in: utc) == nil)
        settings.endMinute = -1
        #expect(settings.quietUntil(clock.now, in: utc) == nil)
    }

    @Test func failedPostStaysAvailableForOneRetry() async {
        let notifier = FakeNotifier(postFailures: 1)
        let policy = NotificationPolicy(notifier: notifier, clock: ManualClock())
        let message = NotificationMessage.inbox(entry)
        await policy.submit(message)
        #expect(await notifier.posted.isEmpty)

        await policy.deliverReady()
        await policy.submit(message)
        #expect(await notifier.posted == [message])
        #expect(await notifier.permissionRequests == 0)
    }

    private func date(day: Int, hour: Int, minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
}

private extension Calendar {
    init(identifier: Identifier, timeZone: TimeZone) {
        self.init(identifier: identifier)
        self.timeZone = timeZone
    }
}
