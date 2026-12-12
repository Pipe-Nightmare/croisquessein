import Foundation

public enum NotificationKind: String, CaseIterable, Codable, Sendable {
    case inbox, allAccountsCooling, runFinished, morningSummary
}

/// The stable event identity and the existing window navigation destination.
public struct NotificationMessage: Equatable, Sendable {
    public let id: String
    public let kind: NotificationKind
    public let destination: Destination
    public let subject: String?
    public let summary: MorningSummary?

    public struct Destination: Equatable, Sendable {
        public let view: String
        public let item: String?

        public init(view: String, item: String? = nil) {
            self.view = view
            self.item = item
        }
    }

    public static func inbox(_ entry: InboxItem) -> Self {
        .init(id: "inbox:\(entry.id)", kind: .inbox,
              destination: .init(view: "inbox", item: entry.id), subject: entry.subject, summary: nil)
    }

    public static func allAccountsCooling(since start: Date) -> Self {
        .init(id: "all-accounts-cooling:\(start.timeIntervalSinceReferenceDate)", kind: .allAccountsCooling,
              destination: .init(view: "accounts"), subject: nil, summary: nil)
    }

    public static func runFinished(id: String) -> Self {
        .init(id: "run-finished:\(id)", kind: .runFinished,
              destination: .init(view: "decisions", item: id), subject: id, summary: nil)
    }
    public static func morningSummary(_ summary: MorningSummary) -> Self {
        .init(id: "morning-summary:\(summary.cutoff.timeIntervalSinceReferenceDate)", kind: .morningSummary,
              destination: .init(view: "decisions"), subject: nil, summary: summary)
    }
}

public protocol Notifier: Sendable {
    /// Only the explicit Settings action calls this method.
    func requestPermission() async throws -> Bool

    /// Returns after the notification has been accepted for delivery.
    func post(_ message: NotificationMessage) async throws
}
