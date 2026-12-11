import Foundation

/// How far an unattended run goes (SPEC.md, Outcomes → Stop conditions: "the agreed bound, count or
/// wall clock"). It is checked only at an item boundary, so an item that has started always runs to
/// its end; the run stops at the first boundary the bound has been reached by.
public enum RunBound: Codable, Equatable, Sendable, CustomStringConvertible {
    /// Take at most this many items. An item counts once it has started on an account.
    case items(Int)
    /// Start no item at or after this time.
    case until(Date)

    /// Why the bound stops the run at a boundary after `taken` items at `now`, or nil while it does not.
    public func reached(taken: Int, at now: Date) -> String? {
        switch self {
        case .items(let count):
            taken >= count ? "the bound is reached: \(taken) of \(count) \(count == 1 ? "item" : "items") taken" : nil
        case .until(let deadline):
            now >= deadline
                ? "the bound is reached: \(ISO8601Text.text(now)) is past \(ISO8601Text.text(deadline)) after \(taken) "
                    + (taken == 1 ? "item" : "items")
                : nil
        }
    }

    /// `2 items` or `until 2026-12-10T20:00:00Z`.
    public var description: String {
        switch self {
        case .items(let count): "\(count) \(count == 1 ? "item" : "items")"
        case .until(let deadline): "until \(ISO8601Text.text(deadline))"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case items, until
    }

    /// `{"items": 2}` or `{"until": "2026-12-10T20:00:00Z"}`: exactly one of the two.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let count = try container.decodeIfPresent(Int.self, forKey: .items)
        let deadline = try container.decodeIfPresent(Date.self, forKey: .until)
        switch (count, deadline) {
        case (let count?, nil): self = .items(count)
        case (nil, let deadline?): self = .until(deadline)
        default:
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath, debugDescription: "a run bound sets exactly one of items and until"))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .items(let count): try container.encode(count, forKey: .items)
        case .until(let deadline): try container.encode(deadline, forKey: .until)
        }
    }
}
