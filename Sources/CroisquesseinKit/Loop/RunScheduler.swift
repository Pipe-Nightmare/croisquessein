import Foundation

/// A capture can configure the same run control without opening its store.
public struct RunControlState: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        case manual, attended, unattended

        public var runMode: RunMode? {
            switch self {
            case .manual: nil
            case .attended: .attended
            case .unattended: .unattended
            }
        }
    }

    public enum BoundKind: String, Codable, Sendable { case items, until }

    public var mode: Mode
    public var boundKind: BoundKind
    public var itemCount: Int
    public var deadline: Date?
    public var pending: ScheduledRun?

    public init(mode: Mode = .manual, boundKind: BoundKind = .items, itemCount: Int = 1,
                deadline: Date? = nil, pending: ScheduledRun? = nil) {
        self.mode = mode
        self.boundKind = boundKind
        self.itemCount = itemCount
        self.deadline = deadline
        self.pending = pending
    }
}

/// A start uses the mode and bound agreed when the control was pressed, and the selection its
/// review showed (S-140), which every claim of the run keeps to. A request with no selection, as
/// older clients and stored schedules send, takes the whole queue.
public struct RunRequest: Codable, Equatable, Sendable {
    public let mode: RunMode
    public let bound: RunBound
    public let scope: RunScope?

    public init(mode: RunMode, bound: RunBound, scope: RunScope? = nil) {
        self.mode = mode
        self.bound = bound
        self.scope = scope
    }
}

public struct RunReset: Codable, Equatable, Identifiable, Sendable {
    public let provider: Provider
    public let at: Date

    public var id: Provider { provider }

    public init(provider: Provider, at: Date) {
        self.provider = provider
        self.at = at
    }

    /// The ledger's next known reset for each account, oldest first.
    public static func choices(in ledger: LedgerState, at now: Date) -> [Self] {
        ledger.accounts.compactMap { account in
            guard let reset = account.nextReset, reset > now else { return nil }
            return Self(provider: account.provider, at: reset)
        }.sorted { ($0.at, $0.provider.rawValue) < ($1.at, $1.provider.rawValue) }
    }
}

public struct ScheduledRun: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let request: RunRequest
    public let reset: RunReset
}

/// These records keep a request's agreed inputs with its durable start or cancellation.
public struct RunControlEvent: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case requested, scheduled, cancelled, started, expired
        /// At its reset the schedule's selection no longer passed its checks, so nothing started
        /// (S-141).
        case refused
    }

    public let kind: Kind
    public let at: Date
    public let request: RunRequest
    public let schedule: ScheduledRun?
}

/// Stores and takes one pending schedule. Each transition is atomic with its audit record so
/// reopening or racing a cancellation cannot take the same scheduled start twice. S-87 moves
/// the consumer into the background agent.
///
/// S-141: a schedule keeps its whole request, the reviewed selection included, until it is
/// cancelled or taken. At its reset the bound and the selection are checked again before anything
/// starts; the run then re-reads the queue and takes only what the selection still holds.
public struct RunScheduler: Sendable {
    public enum Refusal: Error, Equatable, Sendable {
        case invalidBound, resetPassed, scheduleExists
        /// The request's selection cannot run, with the reason (`RunScope.problem`).
        case invalidScope(String)
    }

    private let store: Store
    private let clock: any CroisquesseinClock

    public init(store: Store, clock: any CroisquesseinClock = SystemClock()) {
        self.store = store
        self.clock = clock
    }

    public func pending() async throws -> ScheduledRun? { try await store.pendingRun() }

    public func history() async throws -> [RunControlEvent] { try await store.runControlHistory() }

    public func start(_ request: RunRequest) async throws -> RunControlEvent {
        let now = clock.now
        guard request.bound.reached(taken: 0, at: now) == nil else { throw Refusal.invalidBound }
        if let problem = request.scope?.problem { throw Refusal.invalidScope(problem) }
        let event = RunControlEvent(kind: .requested, at: now, request: request, schedule: nil)
        try await store.recordRunControlEvent(event)
        return event
    }

    public func schedule(_ request: RunRequest, at reset: RunReset) async throws -> ScheduledRun {
        let now = clock.now
        guard reset.at > now else { throw Refusal.resetPassed }
        guard request.bound.reached(taken: 0, at: reset.at) == nil else { throw Refusal.invalidBound }
        if let problem = request.scope?.problem { throw Refusal.invalidScope(problem) }
        let schedule = ScheduledRun(id: UUID(), request: request, reset: reset)
        try await store.saveSchedule(schedule, at: now)
        return schedule
    }

    public func cancel(_ schedule: ScheduledRun) async throws -> RunControlEvent? {
        try await store.takeSchedule(schedule, at: clock.now, cancel: true)
    }

    /// Waits until the clock reaches this reset. A schedule already due when opened is taken
    /// immediately. An elapsed wall-clock bound, or a selection that no longer passes its checks,
    /// is recorded without starting anything.
    public func waitForStart(_ schedule: ScheduledRun) async throws -> RunControlEvent? {
        while clock.now < schedule.reset.at {
            try await clock.sleep(until: schedule.reset.at)
        }
        try Task.checkCancellation()
        return try await store.takeSchedule(schedule, at: clock.now, cancel: false)
    }
}

extension Store {
    private static let scheduledRunKey = "runControl.pending"
    private static let runControlHistoryPrefix = "runControl.event."

    fileprivate func pendingRun() throws -> ScheduledRun? {
        try setting(Self.scheduledRunKey).map { try JSONDecoder().decode(ScheduledRun.self, from: Data($0.utf8)) }
    }

    fileprivate func runControlHistory() throws -> [RunControlEvent] {
        try open().query(
            "SELECT value FROM settings WHERE key GLOB ? ORDER BY rowid", [.text(Self.runControlHistoryPrefix + "*")]
        ).map { row in
            guard case .text(let json) = row.first else { throw CocoaError(.coderReadCorrupt) }
            return try JSONDecoder().decode(RunControlEvent.self, from: Data(json.utf8))
        }
    }

    fileprivate func recordRunControlEvent(_ event: RunControlEvent) throws {
        let key = Self.runControlHistoryPrefix + UUID().uuidString
        try setSetting(String(decoding: JSONEncoder().encode(event), as: UTF8.self), for: key)
    }

    fileprivate func saveSchedule(_ schedule: ScheduledRun, at now: Date) throws {
        try withScheduleTransaction {
            guard try pendingRun() == nil else { throw RunScheduler.Refusal.scheduleExists }
            try setSetting(String(decoding: JSONEncoder().encode(schedule), as: UTF8.self), for: Self.scheduledRunKey)
            try recordRunControlEvent(.init(kind: .scheduled, at: now, request: schedule.request, schedule: schedule))
        }
    }

    fileprivate func takeSchedule(_ schedule: ScheduledRun, at now: Date, cancel: Bool) throws -> RunControlEvent? {
        try withScheduleTransaction {
            guard try pendingRun()?.id == schedule.id else { return nil }
            let kind: RunControlEvent.Kind
            if cancel {
                kind = .cancelled
            } else if schedule.request.bound.reached(taken: 0, at: now) != nil {
                kind = .expired
            } else {
                kind = schedule.request.scope?.problem == nil ? .started : .refused
            }
            let event = RunControlEvent(kind: kind, at: now, request: schedule.request, schedule: schedule)
            try setSetting(nil, for: Self.scheduledRunKey)
            try recordRunControlEvent(event)
            return event
        }
    }

    private func withScheduleTransaction<Result>(_ update: () throws -> Result) throws -> Result {
        let connection = try open()
        try connection.execute("BEGIN IMMEDIATE")
        do {
            let result = try update()
            try connection.execute("COMMIT")
            return result
        } catch {
            try? connection.execute("ROLLBACK")
            throw error
        }
    }
}
