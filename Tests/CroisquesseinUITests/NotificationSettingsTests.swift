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
            "title", "allow", "quietHours", "start", "end", "exceptions", "postFixture",
            "permission.requested", "permission.allowed", "permission.denied", "permission.failed",
        ].map { "notify.settings.\($0)" } + NotificationKind.allCases.flatMap {
            ["notify.title.\($0.rawValue)", "notify.body.\($0.rawValue)"]
        }
        for key in keys {
            let value = NotifyStrings.string(key, bundle: bundle)
            #expect(!value.isEmpty && value != key)
        }
        let run = NotificationMessage.runFinished(id: "run-53")
        #expect(NotifyStrings.body(run, bundle: bundle).contains("run-53"))
        let entry = InboxItem(id: "D-53", kind: .deferredDecision, subject: "D-53", reason: "Fixture")
        #expect(NotifyStrings.body(.inbox(entry), bundle: bundle).contains("D-53"))
    }
}
