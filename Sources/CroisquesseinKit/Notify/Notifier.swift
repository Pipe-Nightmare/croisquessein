import Foundation

public enum NotificationKind: String, CaseIterable, Codable, Sendable {
    case inbox, allAccountsCooling, runFinished, morningSummary
}

/// The stable event identity and the existing window navigation destination.
public struct NotificationMessage: Codable, Equatable, Sendable {
    public let id: String
    public let kind: NotificationKind
    public let destination: Destination
    public let subject: String?
    public let summary: MorningSummary?
    /// When the event happened; preserved when a notification is held or posted after relaunch (S-90).
    public let occurredAt: Date?

    public struct Destination: Codable, Equatable, Sendable {
        public let view: String
        public let item: String?
        /// S-162: where an Inbox request is handled, kept from when it was posted, so the
        /// notification still finds its work by key after the request has left the Inbox. Nil for
        /// other kinds and for notifications posted before S-162.
        public let target: Target?

        public init(view: String, item: String? = nil, target: Target? = nil) {
            self.view = view
            self.item = item
            self.target = target
        }

        /// An Inbox request's durable target (S-162): its surface, project, subject and attempt by
        /// key, never by title.
        public struct Target: Codable, Equatable, Sendable {
            /// `InboxTarget.Surface`'s raw value.
            public let surface: String
            public let project: String?
            /// The queue key, run, decision or provider the request names.
            public let subject: String
            /// The execution, when the request's source named one.
            public let attempt: String?

            public init(surface: String, project: String?, subject: String, attempt: String?) {
                self.surface = surface
                self.project = project
                self.subject = subject
                self.attempt = attempt
            }

            public init(_ target: InboxTarget) {
                self.init(surface: target.surface.rawValue, project: target.project, subject: target.subject,
                          attempt: target.attempt)
            }
        }
    }

    public init(
        id: String, kind: NotificationKind, destination: Destination,
        subject: String? = nil, summary: MorningSummary? = nil, occurredAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.destination = destination
        self.subject = subject
        self.summary = summary
        self.occurredAt = occurredAt
    }

    public static func inbox(_ entry: InboxItem, occurredAt: Date? = nil) -> Self {
        .init(id: "inbox:\(entry.id)", kind: .inbox,
              destination: .init(view: "inbox", item: entry.id, target: .init(entry.target)), subject: entry.subject, summary: nil,
              occurredAt: occurredAt)
    }

    public static func allAccountsCooling(since start: Date, occurredAt: Date? = nil) -> Self {
        .init(id: "all-accounts-cooling:\(start.timeIntervalSinceReferenceDate)", kind: .allAccountsCooling,
              destination: .init(view: "accounts"), subject: nil, summary: nil, occurredAt: occurredAt)
    }

    public static func runFinished(id: String, occurredAt: Date? = nil) -> Self {
        .init(id: "run-finished:\(id)", kind: .runFinished,
              destination: .init(view: "decisions", item: id), subject: id, summary: nil, occurredAt: occurredAt)
    }
    public static func morningSummary(_ summary: MorningSummary, occurredAt: Date? = nil) -> Self {
        .init(id: "morning-summary:\(summary.cutoff.timeIntervalSinceReferenceDate)", kind: .morningSummary,
              destination: .init(view: "overview"), subject: nil, summary: summary, occurredAt: occurredAt)
    }
}

public protocol Notifier: Sendable {
    /// Only the explicit Settings action calls this method.
    func requestPermission() async throws -> Bool

    /// Returns after the notification has been accepted for delivery.
    func post(_ message: NotificationMessage) async throws
}
