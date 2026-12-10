import Foundation

/// Where every timer and timestamp in Croisquessein reads time from. Code that waits or stamps
/// takes a clock rather than calling `Date()` or `Task.sleep`, so tests drive it with a
/// `ManualClock` and a "15 minute" rule runs at once, with no test ever sleeping.
public protocol CroisquesseinClock: Sendable {
    /// The wall-clock time now.
    var now: Date { get }
    /// Suspends until `now` reaches `deadline`. Throws `CancellationError` if the task is
    /// cancelled first.
    func sleep(until deadline: Date) async throws
}

extension CroisquesseinClock {
    /// Suspends for `duration` from `now`.
    public func sleep(for duration: Duration) async throws {
        try await sleep(until: now.addingTimeInterval(duration.timeInterval))
    }
}

extension Duration {
    /// The duration in seconds, as `Date` arithmetic takes it.
    public var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }
}

/// The real clock: `Date()` and `Task.sleep`.
public struct SystemClock: CroisquesseinClock {
    public init() {}

    public var now: Date { Date() }

    public func sleep(until deadline: Date) async throws {
        let interval = deadline.timeIntervalSinceNow
        guard interval > 0 else {
            try Task.checkCancellation()
            return
        }
        try await Task.sleep(for: .seconds(interval))
    }
}
