import Foundation

/// The records available when the summary is due. The service supplies these from its store.
public struct MorningSummaryInput: Codable, Equatable, Sendable {
    public var outcomes: [OutcomeAction]
    public var decisions: [Decision]
    public var inbox: InboxState
    public var cooldowns: [Provider: Cooldown]
    public var sessions: [SessionRecord]

    public init(
        outcomes: [OutcomeAction] = [], decisions: [Decision] = [], inbox: InboxState = .init(),
        cooldowns: [Provider: Cooldown] = [:], sessions: [SessionRecord] = []
    ) {
        self.outcomes = outcomes
        self.decisions = decisions
        self.inbox = inbox
        self.cooldowns = cooldowns
        self.sessions = sessions
    }

    private enum CodingKeys: String, CodingKey { case outcomes, decisions, inbox, cooldowns, sessions }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            outcomes: try values.decodeIfPresent([OutcomeAction].self, forKey: .outcomes) ?? [],
            decisions: try values.decodeIfPresent([Decision].self, forKey: .decisions) ?? [],
            inbox: try values.decodeIfPresent(InboxState.self, forKey: .inbox) ?? .init(),
            cooldowns: try values.decodeIfPresent([Provider: Cooldown].self, forKey: .cooldowns) ?? [:],
            sessions: try values.decodeIfPresent([SessionRecord].self, forKey: .sessions) ?? [])
    }
}

public struct MorningSummary: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Hashable, Sendable {
        public let id: String
        public let repository: String?
    }

    public struct ParkedItem: Codable, Equatable, Sendable {
        public let item: Item
        public let reason: String
    }

    public let since: Date
    public let cutoff: Date
    public let landed: [Item]
    public let parked: [ParkedItem]
    public let inboxCount: Int
    public let coolingUntil: [Provider: Date]
    public let tokens: [Provider: Int]

    public var hadActivity: Bool {
        !landed.isEmpty || !parked.isEmpty || tokens.values.contains { $0 > 0 }
    }

    init(since: Date, cutoff: Date, input: MorningSummaryInput) {
        self.since = since
        self.cutoff = cutoff
        let outcomes = input.outcomes.filter { $0.at > since && $0.at <= cutoff }.sorted { $0.at < $1.at }
        var landedItems: [Item] = []
        var seenLandings: Set<Item> = []
        var parks: [(Date, ParkedItem)] = []
        for outcome in outcomes {
            let item = Item(id: outcome.item, repository: outcome.repository)
            if outcome.step == .closed, seenLandings.insert(item).inserted {
                landedItems.append(item)
            } else if outcome.step == .parked {
                parks.append((outcome.at, ParkedItem(item: item, reason: outcome.reason)))
            }
        }
        for decision in input.decisions where decision.kind == .park && decision.at > since && decision.at <= cutoff {
            let item = Item(id: decision.item, repository: decision.repository)
            parks.append((decision.at, ParkedItem(item: item, reason: decision.reason)))
        }
        var seenParks: Set<Item> = []
        landed = landedItems
        parked = parks.sorted { $0.0 > $1.0 }.map(\.1).filter { seenParks.insert($0.item).inserted }.reversed()
        inboxCount = input.inbox.entries.count
        coolingUntil = input.cooldowns.filter { $0.value.since <= cutoff && $0.value.until > cutoff }.mapValues(\.until)
        var totals: [Provider: Int] = [:]
        for session in input.sessions where session.endedAt > since && session.endedAt <= cutoff {
            totals[session.account, default: 0] += session.tokens.total
        }
        tokens = totals
    }
}

/// A clock-driven cutoff shared by fixtures and the future service host. The host calls
/// `postIfDue` at a scheduled wake and owns durable checkpoints and notification delivery (S-90).
public actor MorningSummarySchedule {
    private let policy: NotificationPolicy
    private let clock: any CroisquesseinClock
    private let calendar: Calendar
    private var lastCutoff: Date?

    public init(
        policy: NotificationPolicy, clock: any CroisquesseinClock = SystemClock(),
        calendar: Calendar = .autoupdatingCurrent, lastCutoff: Date? = nil
    ) {
        self.policy = policy
        self.clock = clock
        self.calendar = calendar
        self.lastCutoff = lastCutoff
    }

    /// The first summary covers the preceding local day at the configured time. Subsequent
    /// summaries continue from their previous cutoff, even when the user changes the time.
    @discardableResult
    public func postIfDue(at minute: Int, input: MorningSummaryInput) async -> Date? {
        let now = clock.now
        let today = calendar.startOfDay(for: now)
        guard let cutoff = scheduledTime(on: today, at: minute), cutoff <= now,
              lastCutoff.map({ $0 < today }) ?? true,
              let previousDay = calendar.date(byAdding: .day, value: -1, to: today),
              let since = lastCutoff ?? scheduledTime(on: previousDay, at: minute) else { return nil }

        lastCutoff = cutoff
        let summary = MorningSummary(since: since, cutoff: cutoff, input: input)
        await policy.submit(.morningSummary(summary))
        return cutoff
    }

    private func scheduledTime(on day: Date, at minute: Int) -> Date? {
        guard (0..<1440).contains(minute) else { return nil }
        return calendar.nextDate(
            after: day.addingTimeInterval(-1),
            matching: DateComponents(hour: minute / 60, minute: minute % 60, second: 0),
            matchingPolicy: .nextTime, repeatedTimePolicy: .first)
    }
}
