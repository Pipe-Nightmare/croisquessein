import Foundation

/// Settings → Runs, the stop part (S-43, SPEC.md → Stop conditions): how often a run with nothing
/// eligible rechecks the queue while rows wait on a ruling, and the receipt text that marks a hard
/// ask. The interval is kept within SPEC's 30 to 60 minutes; the wait ends after 12 hours.
public struct RunStopSettings: Codable, Equatable, Sendable {
    /// The `settings` key the value is stored under, as JSON.
    public static let settingKey = "runs.stops"
    /// SPEC.md: rechecked every 30 to 60 minutes.
    public static let recheckRange: ClosedRange<Double> = 30...60
    public static let defaultRecheckMinutes: Double = 30
    /// SPEC.md: for up to 12 hours.
    public static let waitLimit: TimeInterval = 12 * 3600
    /// `Hard ask:`, the line a worker's receipt carries when the next step needs the maintainer:
    /// money, permanent deletion, publishing, or a product ruling with no precedent ([D-59](DECISIONS.md)).
    public static let defaultHardAsk = "Hard ask:"

    /// Minutes between rechecks; a value outside SPEC's range reads as its nearer end.
    public var recheckMinutes: Double
    /// The receipt patterns that mark a hard ask, one per line, matched in any case.
    public var hardAsk: String

    public init(recheckMinutes: Double = RunStopSettings.defaultRecheckMinutes, hardAsk: String = RunStopSettings.defaultHardAsk) {
        self.recheckMinutes = recheckMinutes
        self.hardAsk = hardAsk
    }

    private enum CodingKeys: String, CodingKey {
        case recheckMinutes, hardAsk
    }

    /// Each field is optional, so a stored value missing one keeps its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        recheckMinutes = try container.decodeIfPresent(Double.self, forKey: .recheckMinutes) ?? Self.defaultRecheckMinutes
        hardAsk = try container.decodeIfPresent(String.self, forKey: .hardAsk) ?? Self.defaultHardAsk
    }

    /// The recheck interval in seconds, within SPEC's range.
    public var recheck: TimeInterval {
        min(max(recheckMinutes, Self.recheckRange.lowerBound), Self.recheckRange.upperBound) * 60
    }

    /// The hard-ask patterns: each line, trimmed, blank lines dropped.
    public var hardAskPatterns: [String] {
        hardAsk.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The first line of `receipt` holding a hard-ask pattern, trimmed, or nil when none does. Only
    /// the receipt's own words count; nothing is inferred from them.
    public func hardAsk(in receipt: String?) -> String? {
        guard let receipt else { return nil }
        let patterns = hardAskPatterns
        return receipt.components(separatedBy: .newlines).first { line in
            patterns.contains { line.range(of: $0, options: .caseInsensitive) != nil }
        }?.trimmingCharacters(in: .whitespaces)
    }
}

/// The stop conditions an unattended run checks after each item (SPEC.md → Stop conditions), beside
/// its bound (`RunBound`) and nothing eligible (`NothingEligible`): a hard ask stops it at once,
/// naming the item; so do two escalations in a row, and the same item's landing failing twice.
struct StopConditions {
    private var escalations: [String] = []
    private var failedLandings: [String: Int] = [:]

    /// Takes the item's own outcome action, if it had one (a runaway park has none), and the hard
    /// ask its last receipt holds, and returns the stop they call for, if any.
    mutating func after(item: String, action: OutcomeAction?, hardAsk: String?) -> (RunStop.Kind, String)? {
        if let hardAsk {
            return (.hardAsk, "\(item) needs a hard ask, as its receipt says: \(hardAsk)")
        }
        if action?.outcome == .escalated {
            escalations.append(item)
            if escalations.count >= 2 {
                return (.escalations, "two consecutive escalations: \(escalations.suffix(2).joined(separator: ", "))")
            }
        } else {
            escalations = []
        }
        return action.flatMap { afterLanding($0) }
    }

    /// A delayed landing observation contributes only to the landing stop condition.
    mutating func afterLanding(_ action: OutcomeAction) -> (RunStop.Kind, String)? {
        guard action.step == .failedLanding else { return nil }
        failedLandings[action.item, default: 0] += 1
        guard failedLandings[action.item] == 2 else { return nil }
        return (.failedLanding, "\(action.item)'s landing failed twice: \(action.reason)")
    }
}

/// How long a run with nothing eligible has waited while rows wait on a ruling, and when it next
/// rechecks (SPEC.md → Stop conditions).
struct NothingEligible {
    /// When the current wait began; nil while something is eligible.
    private(set) var since: Date?

    /// Something was eligible: any wait is over.
    mutating func reset() { since = nil }

    /// Nothing is eligible at `now` and `waiting` names the rows waiting on a ruling. Returns when
    /// to recheck, or nil when the run stops: no row waits on a ruling, or the wait has lasted
    /// `waitLimit`.
    mutating func recheck(at now: Date, waiting: [OrderSkip], settings: RunStopSettings) -> Date? {
        guard !waiting.isEmpty else { return nil }
        let start = since ?? now
        since = start
        let end = start.addingTimeInterval(RunStopSettings.waitLimit)
        guard now < end else { return nil }
        return min(now.addingTimeInterval(settings.recheck), end)
    }

    /// The rows of `order` waiting on a ruling.
    static func waiting(in order: OrderDecision) -> [OrderSkip] {
        order.skipped.filter { $0.reasons.contains { $0.kind == .waitsOnDecisions } }
    }
}

// MARK: - Store

extension Store {
    /// Settings → Runs' stop settings, or SPEC.md's defaults until the user sets them.
    public func runStopSettings() throws -> RunStopSettings {
        guard let text = try setting(RunStopSettings.settingKey) else { return RunStopSettings() }
        return try JSONDecoder().decode(RunStopSettings.self, from: Data(text.utf8))
    }

    public func setRunStopSettings(_ settings: RunStopSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: RunStopSettings.settingKey)
    }
}
