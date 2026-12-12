import Foundation

/// One account's estimate for a queue row and its tightest measurable budget (D-07).
public struct SizeAssessment: Codable, Equatable, Sendable {
    public enum Basis: String, Codable, Sendable {
        case tierAndSize = "tier and size history"
        case tier = "tier history"
        case startingGuess = "configured starting guess"
    }

    public let tokens: Double
    public let basis: Basis
    public let remainingTokens: Double?
    /// When every window that currently refuses the size next allows it, if known.
    public let resetsAt: Date?

    public var fits: Bool {
        remainingTokens.map { tokens <= $0 } ?? true
    }

    /// A ratio is defined only when the known budget is positive.
    public var percentOfRemaining: Double? {
        guard let remainingTokens, remainingTokens > 0 else { return nil }
        return tokens * 100 / remainingTokens
    }

    public var reason: String {
        let estimate = "estimate \(Self.number(tokens)) tokens (\(basis.rawValue))"
        guard let remainingTokens else { return "\(estimate), remaining token budget unknown" }
        guard let share = percentOfRemaining else { return "\(estimate), no tokens remaining" }
        return "\(estimate), \(Self.number(share))% of remaining budget (\(Self.number(remainingTokens)) tokens)"
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...2)))
    }
}

enum Sizing {
    static let startingGuessKey = "dispatch.startingSizeTokens"
    static let defaultStartingGuess = 10_000
    static let recentCount = 20

    static func assess(
        tokens: Double, basis: SizeAssessment.Basis, usage: AccountUsage, at now: Date
    ) -> SizeAssessment {
        var remaining: Double?
        var resetsAt: Date? = now
        for profile in usage.capacity {
            guard let capacity = profile.capacity?.tokens, capacity > 0 else { continue }
            let reading = usage.window(profile.window)
            let windowRemaining: Double
            if reading.source != .estimated, let used = reading.usedPercent,
               reading.resetsAt.map({ $0 > now }) ?? true {
                windowRemaining = Double(capacity) * max(0, 100 - used) / 100
            } else {
                windowRemaining = Double(max(0, capacity - profile.tokens))
            }
            remaining = min(remaining ?? windowRemaining, windowRemaining)
            if tokens > windowRemaining {
                if let previous = resetsAt, let reset = reading.resetsAt, reset > now, tokens <= Double(capacity) {
                    resetsAt = max(previous, reset)
                } else {
                    resetsAt = nil
                }
            }
        }
        return SizeAssessment(
            tokens: tokens, basis: basis, remainingTokens: remaining,
            resetsAt: remaining.map { tokens > $0 } == true ? resetsAt : nil)
    }
}

extension Store {
    func assessSize(of item: QueueItem, usage: AccountUsage, at now: Date) throws -> SizeAssessment {
        let tier = AccountChooser.tier(item.tier)
        if let size = item.size,
           let tokens = try medianSize(provider: usage.provider, tier: tier, size: size, at: now) {
            return Sizing.assess(tokens: tokens, basis: .tierAndSize, usage: usage, at: now)
        }
        if let tokens = try medianSize(provider: usage.provider, tier: tier, size: nil, at: now) {
            return Sizing.assess(tokens: tokens, basis: .tier, usage: usage, at: now)
        }
        let configured = try setting(Sizing.startingGuessKey).flatMap(Int.init)
        let tokens = configured.flatMap { $0 > 0 ? $0 : nil } ?? Sizing.defaultStartingGuess
        return Sizing.assess(tokens: Double(tokens), basis: .startingGuess, usage: usage, at: now)
    }

    /// The newest token-bearing completion of each item, in the requested tier on this account.
    private func medianSize(provider: Provider, tier: Int, size: QueueItem.Size?, at now: Date) throws -> Double? {
        var values: [SQLValue] = [
            .text(provider.rawValue), .integer(Int64(tier)), .text(ExitClass.completed.name),
            .integer(Int64(now.timeIntervalSince1970.rounded(.down))),
        ]
        if let size { values.append(.text(size.rawValue)) }
        values.append(.integer(Int64(Sizing.recentCount)))
        let rows = try open().query(
            """
            SELECT tokens FROM (
                SELECT input_tokens + output_tokens + cache_write_tokens + cache_read_tokens AS tokens,
                    sizing_class, ended_at, id,
                    ROW_NUMBER() OVER (PARTITION BY sizing_repository, item ORDER BY ended_at DESC, id DESC) AS latest
                FROM sessions
                WHERE provider = ? AND sizing_tier = ? AND exit_class = ? AND ended_at <= ?
                    AND input_tokens + output_tokens + cache_write_tokens + cache_read_tokens > 0
            ) WHERE latest = 1 \(size == nil ? "" : "AND sizing_class = ?")
            ORDER BY ended_at DESC, id DESC LIMIT ?
            """,
            values)
        let samples = rows.compactMap { row -> Double? in
            switch row.first {
            case .integer(let tokens): Double(tokens)
            default: nil
            }
        }.sorted()
        guard !samples.isEmpty else { return nil }
        return (samples[(samples.count - 1) / 2] + samples[samples.count / 2]) / 2
    }
}
