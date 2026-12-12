import Foundation

/// The accepted improvements and what their figures have done since their changes went in.
public struct ImprovementState: Codable, Equatable, Sendable {
    public var checks: [ImprovementEffect]

    public init(checks: [ImprovementEffect] = []) {
        self.checks = checks
    }
}

public struct ImprovementEffect: Codable, Equatable, Sendable {
    public enum Verdict: String, Codable, Sendable {
        case waitingForChange = "waiting for the change"
        case tooFewItems = "too few items"
        case moved
        case notMoved = "not moved"
        case wrongWay = "wrong way"
    }

    public struct Sample: Codable, Equatable, Sendable {
        public var items: Int
        /// Usually one value, in the category's units. Dispatch gives escalation, then hand-off.
        public var figures: [Double]?
        public var configSHA: String?
    }

    public var fingerprint: String
    public var rowID: String
    public var repository: String?
    public var category: ImprovementCategory
    public var target: String
    public var acceptedAt: Date
    public var landedAt: Date?
    /// A filing from before effect checks has no stored baseline.
    public var baseline: Sample?
    public var after: Sample?
    public var verdict: Verdict
    public var canMarkLanded: Bool
}
