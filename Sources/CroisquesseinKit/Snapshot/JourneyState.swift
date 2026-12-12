import Foundation

/// The latest queue observation for one Board item. A reader failure replaces any previous
/// observation so the Board cannot treat stale queue data as a new landing or rejection.
public enum JourneyState: Codable, Equatable, Sendable {
    /// A current S-94 observation. Supply `gateStartedAt` in Unix seconds when the start is
    /// available, and supply `failingTests` only from the rejection for this branch.
    /// A landed journey is supplied only after the reader confirms the landing.
    case followed(journey: QueueJourney, gateStartedAt: TimeInterval? = nil, failingTests: [String] = [])
    case notFollowed
    case unavailable(reason: String)
}
