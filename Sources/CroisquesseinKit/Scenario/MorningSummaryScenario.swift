import Foundation

extension ScenarioExport {
    public struct MorningSummaryRecord: Codable, Equatable, Sendable {
        public let id: String
        public let postedAt: Date
        public let contents: MorningSummary
        public var text: String?
    }
}

/// A scenario uses the same cutoff and notifier boundary as native delivery.
struct MorningSummaryScenario {
    let schedule: MorningSummarySchedule
    let recorder: Recorder

    init(clock: ScenarioClock, timeZone: TimeZone, forwardingTo notifier: (any Notifier)?) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        recorder = Recorder(clock: clock, notifier: notifier)
        let policy = NotificationPolicy(notifier: recorder, clock: clock, calendar: calendar)
        schedule = MorningSummarySchedule(policy: policy, clock: clock, calendar: calendar)
    }

    actor Recorder: Notifier {
        let clock: ScenarioClock
        let notifier: (any Notifier)?
        private(set) var posts: [ScenarioExport.MorningSummaryRecord] = []

        init(clock: ScenarioClock, notifier: (any Notifier)?) {
            self.clock = clock
            self.notifier = notifier
        }

        func requestPermission() async throws -> Bool { false }

        func post(_ message: NotificationMessage) async throws {
            try await notifier?.post(message)
            if let summary = message.summary {
                posts.append(.init(id: message.id, postedAt: clock.now, contents: summary))
            }
        }
    }
}
