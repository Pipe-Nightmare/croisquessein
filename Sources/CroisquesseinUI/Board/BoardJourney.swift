import CroisquesseinKit
import Foundation

/// The item's queue status and detail, using the same snapshot time for every card.
struct BoardJourney: Equatable, Sendable {
    let state: JourneyState
    let gateMinutes: Int?

    init(_ state: JourneyState, now: Date?) {
        self.state = state
        if case let .followed(journey, startedAt, _) = state, journey.state == .gating {
            let elapsed: TimeInterval?
            if let startedAt, let now {
                elapsed = now.timeIntervalSince1970 - startedAt
            } else {
                elapsed = journey.elapsedSeconds
            }
            gateMinutes = elapsed.flatMap { Int(exactly: (max(0, $0) / 60).rounded(.down)) }
        } else {
            gateMinutes = nil
        }
    }

    var status: BoardStatus {
        guard case let .followed(journey, _, _) = state else { return .queued }
        switch journey.state {
        case .submitted, .queued, .batched, .unknown: return .queued
        case .held: return .held
        case .gating: return .gating
        case .landing: return .landing
        case .landed: return .landed
        case .rejected, .conflict: return .rejected
        case .withdrawn, .needsIntervention: return .parked
        }
    }

    var failingTests: [String] {
        guard case let .followed(_, _, tests) = state, status == .rejected else { return [] }
        return tests
    }

    func line(bundle: Bundle? = nil, locale: Locale = .current) -> String? {
        func text(_ key: String, _ arguments: CVarArg...) -> String {
            String(format: BoardStrings.string("board.journey.\(key)", bundle: bundle), locale: locale, arguments: arguments)
        }

        switch state {
        case .notFollowed:
            return text("notFollowed")
        case .unavailable(let reason):
            return reason
        case let .followed(journey, _, _):
            switch journey.state {
            case .submitted:
                return text("submitted")
            case .queued:
                return journey.position.map { text("queued.position", $0) }
            case .held:
                return journey.behind.map { text("held.behind", $0) }
            case .batched:
                return journey.batch.map { text("batch", $0) }
            case .gating:
                let details = [
                    journey.batch.map { text("batch", $0) },
                    journey.stage.map { text("gating.stage", $0) },
                    gateMinutes.map { text("gating.minutes", $0) },
                ].compactMap { $0 }
                return details.isEmpty ? nil : details.joined(separator: " · ")
            case .landing, .landed:
                return nil
            case .rejected:
                return failingTests.isEmpty ? nil : text("rejected.tests", failingTests.count)
            case .conflict:
                return failingTests.isEmpty ? text("conflict") : text("rejected.tests", failingTests.count)
            case .needsIntervention:
                return text("needsIntervention")
            case .withdrawn:
                return text("withdrawn")
            case .unknown:
                return text("unknown")
            }
        }
    }
}
