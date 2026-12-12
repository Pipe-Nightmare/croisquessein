import CroisquesseinKit
import UserNotifications

/// The application's native delivery boundary. Construction does not ask for permission.
public final class UserNotifier: NSObject, Notifier, UNUserNotificationCenterDelegate {
    private let open: @MainActor @Sendable (NotificationMessage.Destination) -> Void

    public init(
        open: @escaping @MainActor @Sendable (NotificationMessage.Destination) -> Void
    ) {
        self.open = open
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    public func requestPermission() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    public func post(_ message: NotificationMessage) async throws {
        let content = UNMutableNotificationContent()
        content.title = NotifyStrings.string("notify.title.\(message.kind.rawValue)")
        content.body = NotifyStrings.body(message)
        content.sound = .default
        content.userInfo = ["view": message.destination.view]
        if let item = message.destination.item { content.userInfo["item"] = item }
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: message.id, content: content, trigger: nil))
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let userInfo = response.notification.request.content.userInfo
        guard let view = userInfo["view"] as? String else { return }
        await open(.init(view: view, item: userInfo["item"] as? String))
    }
}

enum NotifyStrings {
    static func string(_ key: String, bundle: Bundle = .module) -> String {
        bundle.localizedString(forKey: key, value: nil, table: "Notify")
    }

    static func body(_ message: NotificationMessage, bundle: Bundle = .module) -> String {
        if let summary = message.summary { return MorningSummaryText.body(summary, bundle: bundle) }
        let template = string("notify.body.\(message.kind.rawValue)", bundle: bundle)
        if let subject = message.subject { return String(format: template, subject) }
        return template
    }
}
