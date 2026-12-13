import Foundation

/// A repository's admission decision from the last reading of the runner it needs.
enum RemoteCIHold: Equatable {
    case available
    case unknown(runner: String)
    case saturated(runner: String, queued: Int, threshold: Int, recheckAt: Date)

    init(repository: String, state: RemoteCIState, settings: RemoteCISettings, at now: Date) {
        let runner = settings.runnerKind(for: repository)
        let reading = state.runnerKind(runner, at: now)
        let interval = settings.interval.timeInterval
        let maxAge = 3 * interval
        guard !reading.stale, let queued = reading.queued, let age = reading.age, age < maxAge else {
            self = .unknown(runner: runner)
            return
        }
        if queued > settings.threshold {
            self = .saturated(
                runner: runner, queued: queued, threshold: settings.threshold,
                recheckAt: now.addingTimeInterval(min(interval, maxAge - age)))
        } else {
            self = .available
        }
    }

    var reason: String? {
        switch self {
        case .available: nil
        case .unknown(let runner): "remote CI unknown (\(runner))"
        case .saturated(let runner, let queued, let threshold, _):
            "remote CI saturated (\(runner): \(queued) queued, threshold \(threshold))"
        }
    }

    var refusal: StartRefusal? {
        guard case .saturated(_, _, _, let recheckAt) = self, let reason else { return nil }
        return .remoteCISaturated(reason: reason, recheckAt: recheckAt)
    }

    func dispatchReason(overriding: Bool) -> String? {
        switch self {
        case .available: "remote CI available"
        case .unknown: reason
        case .saturated where overriding: reason.map { "overriding \($0)" }
        case .saturated: nil
        }
    }
}
