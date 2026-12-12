import Foundation

public struct NotificationSettings: Equatable, Codable, Sendable {
    public var quietHoursEnabled: Bool
    /// Local wall-clock minutes since midnight.
    public var startMinute: Int
    public var endMinute: Int
    /// Local wall-clock minutes since midnight.
    public var morningSummaryMinute: Int
    public var allowedDuringQuietHours: Set<NotificationKind>

    public static let defaultMorningSummaryMinute = 8 * 60

    public init(
        quietHoursEnabled: Bool = false, startMinute: Int = 22 * 60, endMinute: Int = 7 * 60,
        allowedDuringQuietHours: Set<NotificationKind> = [],
        morningSummaryMinute: Int = Self.defaultMorningSummaryMinute
    ) {
        self.quietHoursEnabled = quietHoursEnabled
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.allowedDuringQuietHours = allowedDuringQuietHours
        self.morningSummaryMinute = morningSummaryMinute
    }

    private enum CodingKeys: String, CodingKey {
        case quietHoursEnabled, startMinute, endMinute, allowedDuringQuietHours, morningSummaryMinute
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            quietHoursEnabled: try values.decode(Bool.self, forKey: .quietHoursEnabled),
            startMinute: try values.decode(Int.self, forKey: .startMinute),
            endMinute: try values.decode(Int.self, forKey: .endMinute),
            allowedDuringQuietHours: try values.decode(Set<NotificationKind>.self, forKey: .allowedDuringQuietHours),
            morningSummaryMinute: try values.decodeIfPresent(Int.self, forKey: .morningSummaryMinute)
                ?? Self.defaultMorningSummaryMinute)
    }

    /// The next wake time while quiet, or nil when a notification can post immediately.
    func quietUntil(_ now: Date, in calendar: Calendar) -> Date? {
        guard quietHoursEnabled, (0..<1440).contains(startMinute), (0..<1440).contains(endMinute),
              startMinute != endMinute else { return nil }
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let quiet = startMinute < endMinute
            ? (startMinute..<endMinute).contains(minute)
            : minute >= startMinute || minute < endMinute
        guard quiet else { return nil }
        return calendar.nextDate(
            after: now, matching: DateComponents(hour: endMinute / 60, minute: endMinute % 60),
            matchingPolicy: .nextTime)
    }
}

/// Applies quiet hours and deduplicates events for the lifetime of this policy.
/// S-90 owns persisting what is waiting and what posted across process restarts.
public actor NotificationPolicy {
    private let notifier: any Notifier
    private let clock: any CroisquesseinClock
    private let calendar: Calendar
    private var settings: NotificationSettings
    private var seen: Set<String> = []
    private var pending: [NotificationMessage] = []
    private var delivering = false
    private var wake: Task<Void, Never>?

    public init(
        notifier: any Notifier, settings: NotificationSettings = .init(),
        clock: any CroisquesseinClock = SystemClock(), calendar: Calendar = .autoupdatingCurrent
    ) {
        self.notifier = notifier
        self.settings = settings
        self.clock = clock
        self.calendar = calendar
    }

    deinit { wake?.cancel() }

    public func submit(_ message: NotificationMessage) async {
        if seen.insert(message.id).inserted { pending.append(message) }
        await deliverReady()
    }

    public func updateSettings(_ settings: NotificationSettings) async {
        self.settings = settings
        await deliverReady()
    }

    /// Retry retained notifications after a posting error, for example after permission changes.
    public func deliverReady() async {
        guard !delivering else { return }
        delivering = true
        defer { delivering = false }

        var failed: Set<String> = []
        while let index = pending.firstIndex(where: {
            !failed.contains($0.id) && (
                settings.allowedDuringQuietHours.contains($0.kind) || settings.quietUntil(clock.now, in: calendar) == nil
            )
        }) {
            let message = pending[index]
            do {
                try await notifier.post(message)
                pending.remove(at: index)
            } catch {
                failed.insert(message.id)
            }
        }

        wake?.cancel()
        wake = nil
        if pending.contains(where: { !settings.allowedDuringQuietHours.contains($0.kind) }),
           let deadline = settings.quietUntil(clock.now, in: calendar) {
            wake = Task { [weak self, clock] in
                do { try await clock.sleep(until: deadline) } catch { return }
                await self?.deliverReady()
            }
        }
    }
}
