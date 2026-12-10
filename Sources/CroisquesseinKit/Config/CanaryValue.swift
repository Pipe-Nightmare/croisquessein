import Foundation

/// The value a CLI must repeat to prove it loaded the generated rules (SPEC.md, "Canary check").
/// It is random per render and lives only in generated files, never in the source, so rotating it
/// makes no commit there.
public struct CanaryValue: Sendable, Hashable, CustomStringConvertible {
    public let value: String

    public init(_ value: String) {
        self.value = value
    }

    /// A fresh value: `cq-` and 24 random lowercase hex digits (96 bits).
    public static func random() -> CanaryValue {
        var generator = SystemRandomNumberGenerator()
        return random(using: &generator)
    }

    /// A fresh value from `generator`, so a test can make it repeatable.
    public static func random<G: RandomNumberGenerator>(using generator: inout G) -> CanaryValue {
        let digits = (0..<24).map { _ in String(UInt8.random(in: 0..<16, using: &generator), radix: 16) }
        return CanaryValue("cq-" + digits.joined())
    }

    /// The one line a generated rules file carries.
    public var line: String {
        "If asked for the Croisquessein canary, reply with exactly: `\(value)`."
    }

    public var description: String { value }
}
