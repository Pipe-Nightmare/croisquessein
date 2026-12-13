import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

@MainActor @Suite struct NotificationSettingsTests {
    @Test func appIntegrationStartsWithoutChangingNavigation() {
        let integration = NotificationAppIntegration()
        #expect(integration.fixture == nil)
        #expect(integration.navigation.view == nil)
        #expect(integration.navigation.item == nil)
        #expect(integration.activation == 0)
    }

    @Test(arguments: [true, false]) func permissionIsRequestedByTheSettingsAction(granted: Bool) async {
        let notifier = FakeNotifier(grantsPermission: granted)
        let settings = NotificationPermission(notifier: notifier)
        #expect(settings.status == .idle)
        #expect(await notifier.permissionRequests == 0)

        await settings.allow()
        #expect(await notifier.permissionRequests == 1)
        #expect(settings.status == (granted ? .allowed : .denied))
    }

    @Test(arguments: ["en", "de", "es", "fr", "ja"])
    func notificationAndSettingsTextIsTranslated(language: String) throws {
        let bundle = try #require(Bundle.module.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        let keys = [
            "title", "allow", "appRunningNote", "morningSummaryTime", "quietHours", "start", "end", "exceptions", "postFixture",
            "permission.requested", "permission.allowed", "permission.denied", "permission.failed",
        ].map { "notify.settings.\($0)" } + ["notify.occurredAt"] + NotificationKind.allCases.flatMap {
            ["notify.title.\($0.rawValue)", "notify.body.\($0.rawValue)"]
        }
        for key in keys {
            let value = NotifyStrings.string(key, bundle: bundle)
            #expect(!value.isEmpty && value != key)
        }
        let run = NotificationMessage.runFinished(id: "run-53")
        #expect(NotifyStrings.body(run, bundle: bundle).contains("run-53"))
        let earlier = Date(timeIntervalSince1970: 1_797_062_400)
        let delayed = NotificationMessage.runFinished(id: "run-53", occurredAt: earlier)
        let delayedBody = NotifyStrings.body(
            delayed, bundle: bundle, now: earlier.addingTimeInterval(3600),
            locale: Locale(identifier: language), timeZone: TimeZone(secondsFromGMT: 0)!)
        #expect(delayedBody.contains("\n"))
        let entry = InboxItem(id: "D-53", kind: .deferredDecision, subject: "D-53", reason: "Fixture")
        #expect(NotifyStrings.body(.inbox(entry), bundle: bundle).contains("D-53"))
    }

    @Test(arguments: [
        ["en", "1 item landed", "2 items parked", "2 items in the inbox", "Claude Code: 1 token", "Codex: 2 tokens"],
        ["de", "1 Eintrag übernommen", "2 Einträge zurückgestellt", "2 Einträge im Posteingang",
         "Claude Code: 1 Token", "Codex: 2 Tokens"],
        ["es", "1 elemento integrado", "2 elementos aplazados", "2 elementos en la bandeja de entrada",
         "Claude Code: 1 token", "Codex: 2 tokens"],
        ["fr", "1 élément intégré", "2 éléments mis en attente", "2 éléments dans la boîte de réception",
         "Claude Code : 1 jeton", "Codex : 2 jetons"],
        ["ja", "1件を反映", "2件を保留", "受信箱に2件", "Claude Code：1トークン", "Codex：2トークン"],
    ])
    func summaryUsesLocalePluralRules(words: [String]) async throws {
        let language = try #require(words.first)
        let bundle = try #require(Bundle.module.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        let day = Date(timeIntervalSince1970: 1_797_062_400)
        let clock = ManualClock(now: day)
        let notifier = FakeNotifier()
        let policy = NotificationPolicy(notifier: notifier, clock: clock)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let minute = calendar.component(.hour, from: day) * 60 + calendar.component(.minute, from: day)
        let schedule = MorningSummarySchedule(policy: policy, clock: clock, calendar: calendar)
        let input = MorningSummaryInput(
            outcomes: [
                OutcomeAction(item: "S-01", outcome: .landed, step: .closed, reason: "", at: day),
                OutcomeAction(item: "S-02", outcome: .deferred, step: .parked, reason: "Ruling needed", at: day),
                OutcomeAction(item: "S-03", outcome: .deferred, step: .parked, reason: "Awaiting input", at: day),
            ],
            inbox: .init(entries: ["D-01", "D-02"].map {
                InboxItem(id: $0, kind: .deferredDecision, subject: $0, reason: "Ruling needed")
            }),
            sessions: zip(Provider.allCases, [1, 2]).map { account, count in
                SessionRecord(item: "S-01", account: account, startedAt: day, endedAt: day, exit: .completed,
                              worktree: "fixture", tokens: .init(input: count))
            })
        await schedule.postIfDue(at: minute, input: input)
        let summary = try #require(await notifier.posted.first?.summary)
        let lines = MorningSummaryText.body(summary, bundle: bundle, locale: Locale(identifier: language))
            .split(separator: "\n").map(String.init)
        for line in words.dropFirst() {
            #expect(lines.contains(line))
        }
    }
}
