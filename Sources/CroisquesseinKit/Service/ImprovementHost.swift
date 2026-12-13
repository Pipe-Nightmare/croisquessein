import Foundation

/// Owns the live metrics figures, friction evaluation, and
/// improvement effect checks in the background agent (S-91).
///
/// Computing figures and effect checks scans weeks of stored sessions, so the host computes them
/// on startup and on lifecycle events (when a session is captured, at a milestone, when an item
/// closes, or when an improvement is accepted, marked landed, or its settings change) and keeps
/// the answer. The window's two-second snapshot read returns the cached state without hitting the
/// store.
///
/// A note or flag that cannot be read is recorded as such and never holds up the item it came from.
actor ImprovementHost {
    enum MarkLandedOutcome: Sendable {
        case ok(Bool)
        case refused(String)
    }

    private let store: Store
    private let clock: any CroisquesseinClock
    private var cachedMetrics = MetricsState()
    private var cachedImprovements = ImprovementState()
    private var markAnswers: [UUID: Task<MarkLandedOutcome, Never>] = [:]
    /// How many times figures and effect checks have been recomputed from the store.
    private(set) var computationCount = 0
    /// The last error met while evaluating friction flags, if any.
    private(set) var lastFrictionError: String?
    /// The last error met while refreshing metrics or effect checks, if any.
    private(set) var lastRefreshError: String?

    init(store: Store, clock: any CroisquesseinClock) {
        self.store = store
        self.clock = clock
    }

    /// The window only reads the last published pair. Startup primes it after recovery.
    func cachedState() -> (metrics: MetricsState, improvements: ImprovementState) {
        (cachedMetrics, cachedImprovements)
    }

    /// Recomputes metrics figures and improvement effect checks from the store and caches them.
    func refresh() async {
        computationCount += 1
        let generation = computationCount
        do {
            let metrics = try await MetricsQuery(store: store, clock: clock).state()
            let improvements = try await EffectCheck(store: store, clock: clock).state()
            // A second worker may have closed another item during either query.
            guard computationCount == generation else { return }
            cachedMetrics = metrics
            cachedImprovements = improvements
            lastRefreshError = nil
        } catch {
            guard computationCount == generation else { return }
            lastRefreshError = String(describing: error)
            NSLog("Croisquessein could not refresh metrics and improvements: %@", lastRefreshError ?? "")
        }
    }

    /// Evaluates friction flags for stored sessions when a session is captured. Never throws or
    /// holds up the item it came from; any error is recorded in `lastFrictionError`.
    func sessionCaptured() async {
        do {
            _ = try await FrictionCheck(store: store, clock: clock).run()
            lastFrictionError = nil
        } catch {
            lastFrictionError = String(describing: error)
            NSLog("Croisquessein could not evaluate session friction: %@", lastFrictionError ?? "")
        }
    }

    /// Recomputes figures and effect checks when an item closes.
    func itemClosed() async {
        await refresh()
    }

    /// Marks an accepted improvement as landed by hand, idempotently by `requestID`.
    /// When marked, refreshes the cached effect checks immediately.
    func markLanded(fingerprint: String, requestID: UUID) async -> MarkLandedOutcome {
        if let previous = markAnswers[requestID] { return await previous.value }
        let task = Task<MarkLandedOutcome, Never> {
            do {
                let marked = try await EffectCheck(store: store, clock: clock).markLanded(fingerprint)
                if marked {
                    await refresh()
                }
                return .ok(marked)
            } catch {
                return .refused(String(describing: error))
            }
        }
        markAnswers[requestID] = task
        return await task.value
    }
}
