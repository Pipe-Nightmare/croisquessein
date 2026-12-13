import Foundation

/// A notification that was handed to the native notifier and accepted for delivery (S-90).
public struct PostedNotification: Codable, Equatable, Sendable {
    public let message: NotificationMessage
    public let postedAt: Date

    public init(message: NotificationMessage, postedAt: Date) {
        self.message = message
        self.postedAt = postedAt
    }
}

/// The agent's durable notification queue and posted history (S-90, D-60).
public struct NotificationsState: Codable, Equatable, Sendable {
    public var settings: NotificationSettings
    /// All notifications not yet confirmed posted (including those held by quiet hours).
    public var pending: [NotificationMessage]
    /// Pending notifications that are eligible to post now under the current quiet-hours settings.
    public var due: [NotificationMessage]
    /// Notifications confirmed posted, oldest first.
    public var posted: [PostedNotification]

    public init(
        settings: NotificationSettings = .init(),
        pending: [NotificationMessage] = [],
        due: [NotificationMessage] = [],
        posted: [PostedNotification] = []
    ) {
        self.settings = settings
        self.pending = pending
        self.due = due
        self.posted = posted
    }
}

/// Persisted snapshot of `NotificationHost`'s durable state in SQLite `settings`.
struct NotificationHostRecord: Codable, Equatable, Sendable {
    var pending: [NotificationMessage] = []
    var posted: [PostedNotification] = []
    var lastMorningSummaryCutoff: Date?
    var allAccountsCoolingSince: Date?
}

extension Store {
    public static let notificationSettingsKey = "notifications.settings"
    static let notificationHostStateKey = "notifications.state"

    public func notificationSettings() throws -> NotificationSettings {
        guard let text = try setting(Self.notificationSettingsKey) else { return NotificationSettings() }
        return try JSONDecoder().decode(NotificationSettings.self, from: Data(text.utf8))
    }

    public func setNotificationSettings(_ settings: NotificationSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: Self.notificationSettingsKey)
    }

    func notificationHostRecord() throws -> NotificationHostRecord {
        guard let text = try setting(Self.notificationHostStateKey) else { return NotificationHostRecord() }
        return try JSONDecoder().decode(NotificationHostRecord.self, from: Data(text.utf8))
    }

    func setNotificationHostRecord(_ record: NotificationHostRecord) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(record), as: UTF8.self), for: Self.notificationHostStateKey)
    }

    /// Every recorded outcome action across all items, oldest first (for morning summary assembly).
    func allOutcomes() throws -> [OutcomeAction] {
        try open().query("SELECT record FROM outcomes ORDER BY id").compactMap { row in
            guard case .text(let text) = row.first else { return nil }
            return try OutcomeAction.decoded(text)
        }
    }
}

/// Owns live notification detection, quiet-hour gating, morning summary scheduling and durable
/// outbox persistence inside the background agent (S-90, D-60).
///
/// The app process polls `due` notifications through `ServiceProtocol`, posts each through
/// `UserNotifier`, and calls `markPosted(_:)` only after delivery succeeds. Nothing here ever
/// asks macOS for notification permission.
public actor NotificationHost {
    private let store: Store
    private let clock: any CroisquesseinClock
    private let calendar: Calendar
    private var settings: NotificationSettings
    private var record: NotificationHostRecord
    private var loaded = false

    public init(
        store: Store,
        clock: any CroisquesseinClock = SystemClock(),
        calendar: Calendar = .autoupdatingCurrent
    ) {
        self.store = store
        self.clock = clock
        self.calendar = calendar
        settings = NotificationSettings()
        record = NotificationHostRecord()
    }

    /// Loads durable settings and outbox state from the store once.
    public func load() async {
        guard !loaded else { return }
        if let storedSettings = try? await store.notificationSettings() {
            settings = storedSettings
        }
        if let storedRecord = try? await store.notificationHostRecord() {
            record = storedRecord
        }
        loaded = true
    }

    /// Updates quiet hours and morning summary time in memory and in the store.
    public func updateSettings(_ next: NotificationSettings) async throws {
        await load()
        settings = next
        try await store.setNotificationSettings(next)
    }

    /// Records a finished run. Deduplicated by run ID across restarts.
    public func recordRunFinished(id: String) async {
        await load()
        enqueue(.runFinished(id: id, occurredAt: clock.now))
        await persist()
    }

    /// Evaluates current inbox entries, account cooldowns, and the morning summary schedule against
    /// the agent's store records. Safe to call on every heartbeat, state transition, or client poll.
    public func evaluate(inbox: InboxState) async {
        await load()
        let now = clock.now
        var changed = false

        for entry in inbox.entries {
            if enqueue(.inbox(entry, occurredAt: now)) {
                changed = true
            }
        }

        let cooldowns = (try? await store.cooldowns()) ?? [:]
        let activeCooldowns = cooldowns.filter { $0.value.until > now }
        let allCooling = !Provider.allCases.isEmpty && Provider.allCases.allSatisfy { activeCooldowns[$0] != nil }
        if allCooling {
            if record.allAccountsCoolingSince == nil {
                let episodeStart = activeCooldowns.values.map(\.since).max() ?? now
                record.allAccountsCoolingSince = episodeStart
                _ = enqueue(.allAccountsCooling(since: episodeStart, occurredAt: now))
                changed = true
            }
        } else if record.allAccountsCoolingSince != nil {
            record.allAccountsCoolingSince = nil
            changed = true
        }

        if await enqueueMorningSummaryIfDue(now: now, inbox: inbox, cooldowns: cooldowns) {
            changed = true
        }

        if changed {
            await persist()
        }
    }

    /// Marks the given notification IDs as posted once the app's notifier has accepted them.
    public func markPosted(_ ids: [String]) async -> NotificationsState {
        await load()
        guard !ids.isEmpty else { return await state() }
        let idSet = Set(ids)
        let now = clock.now
        var remaining: [NotificationMessage] = []
        var changed = false
        for message in record.pending {
            if idSet.contains(message.id) {
                if !record.posted.contains(where: { $0.message.id == message.id }) {
                    record.posted.append(PostedNotification(message: message, postedAt: now))
                }
                changed = true
            } else {
                remaining.append(message)
            }
        }
        if changed {
            record.pending = remaining
            await persist()
        }
        return await state()
    }

    /// Returns the current durable notification state, including what is due right now.
    public func state() async -> NotificationsState {
        await load()
        let now = clock.now
        let quiet = settings.quietUntil(now, in: calendar) != nil
        let due = record.pending.filter { message in
            !quiet || settings.allowedDuringQuietHours.contains(message.kind)
        }
        return NotificationsState(settings: settings, pending: record.pending, due: due, posted: record.posted)
    }

    @discardableResult
    private func enqueue(_ message: NotificationMessage) -> Bool {
        if record.pending.contains(where: { $0.id == message.id })
            || record.posted.contains(where: { $0.message.id == message.id }) {
            return false
        }
        record.pending.append(message)
        return true
    }

    private func enqueueMorningSummaryIfDue(
        now: Date, inbox: InboxState, cooldowns: [Provider: Cooldown]
    ) async -> Bool {
        let today = calendar.startOfDay(for: now)
        guard let cutoff = scheduledTime(on: today, at: settings.morningSummaryMinute),
              cutoff <= now,
              record.lastMorningSummaryCutoff.map({ $0 < today }) ?? true,
              let previousDay = calendar.date(byAdding: .day, value: -1, to: today),
              let since = record.lastMorningSummaryCutoff ?? scheduledTime(on: previousDay, at: settings.morningSummaryMinute)
        else { return false }

        let outcomes = (try? await store.allOutcomes()) ?? []
        let decisions = (try? await store.decisions()) ?? []
        let sessions = (try? await store.sessions()) ?? []
        let input = MorningSummaryInput(
            outcomes: outcomes, decisions: decisions, inbox: inbox, cooldowns: cooldowns, sessions: sessions)
        let summary = MorningSummary(since: since, cutoff: cutoff, input: input)
        record.lastMorningSummaryCutoff = cutoff
        return enqueue(.morningSummary(summary, occurredAt: now))
    }

    private func scheduledTime(on day: Date, at minute: Int) -> Date? {
        guard (0..<1440).contains(minute) else { return nil }
        return calendar.nextDate(
            after: day.addingTimeInterval(-1),
            matching: DateComponents(hour: minute / 60, minute: minute % 60, second: 0),
            matchingPolicy: .nextTime, repeatedTimePolicy: .first)
    }

    private func persist() async {
        try? await store.setNotificationHostRecord(record)
    }
}

/// Runs in the app process (`Croisquessein.app`, D-60) to drain due notifications from the
/// background agent, hand each to `notifier.post(_:)`, and mark it posted only after delivery
/// succeeds. Never asks for permission.
public actor NotificationRelay {
    public static let pollInterval: Duration = .seconds(5)

    private let client: ServiceClient
    private let notifier: any Notifier
    private let clock: any CroisquesseinClock
    private let interval: Duration
    private var watching: Task<Void, Never>?

    public init(
        client: ServiceClient,
        notifier: any Notifier,
        clock: any CroisquesseinClock = SystemClock(),
        interval: Duration = NotificationRelay.pollInterval
    ) {
        self.client = client
        self.notifier = notifier
        self.clock = clock
        self.interval = interval
    }

    deinit { watching?.cancel() }

    /// Polls the agent once, posts every due notification, and marks each posted only after
    /// `notifier.post(_:)` succeeds. Returns the number of notifications posted in this pass.
    @discardableResult
    public func drainOnce() async -> Int {
        guard let state = try? await client.notifications() else { return 0 }
        var postedCount = 0
        for message in state.due {
            do {
                try await notifier.post(message)
                _ = try? await client.markNotificationsPosted([message.id])
                postedCount += 1
            } catch {
                // Leave unposted in the agent's store so a later pass (e.g. after permission is
                // granted) delivers it without losing it.
                continue
            }
        }
        return postedCount
    }

    /// Continuously drains due notifications while the menu bar app is running.
    public func watch() async {
        while !Task.isCancelled {
            await drainOnce()
            do { try await clock.sleep(for: interval) } catch { return }
        }
    }
}
