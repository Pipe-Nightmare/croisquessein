import Foundation

/// Per-account settings. Only the two configured names are approved. A capability
/// snapshot describes the CLI, it never adds a name to that list.
public struct WorkerPolicy: Codable, Equatable, Sendable {
    public struct Allowance: Codable, Equatable, Sendable {
        public var model: String
        public var start: Date
        public var end: Date
        public var factor: Double

        public init(model: String, start: Date, end: Date, factor: Double) {
            self.model = model
            self.start = start
            self.end = end
            self.factor = factor
        }
    }

    public struct Capability: Codable, Equatable, Sendable {
        public var efforts: [String]
        public var units: Double
        public init(efforts: [String], units: Double) {
            self.efforts = efforts
            self.units = units
        }
    }

    public struct Request: Codable, Equatable, Sendable {
        public var tier: QueueItem.WorkerTier
        /// Positive scope evidence, independent of the producer's hint. Risk,
        /// disagreements, repairs and unknown scope must leave this false.
        public var boundedMechanical: Bool
        public var pin: String?
        public var capabilities: [String: Capability]

        public init(tier: QueueItem.WorkerTier, boundedMechanical: Bool = false, pin: String? = nil,
                    capabilities: [String: Capability]) {
            self.tier = tier
            self.boundedMechanical = boundedMechanical
            self.pin = pin
            self.capabilities = capabilities
        }
    }

    public enum Reason: String, Codable, Sendable, CaseIterable {
        case capable, lowerCost, pinned, incompatiblePin, noSavings, unavailable, excluded, unsafe
    }

    public struct Choice: Codable, Equatable, Sendable {
        public let model: String?
        public let effort: String?
        public let units: Double?
        public let factor: Double
        public let reason: Reason
        public let effortFallback: Bool
        public let canSplit: Bool

        var summary: String {
            guard let model, let units else { return "refused (\(reason.rawValue))" }
            let allowance = factor > 1 ? "allowance ×\(factor)" : "ordinary units"
            let fallback = effortFallback ? ", unsupported effort, CLI default" : ""
            return "\(model), \(effort ?? "CLI default"), \(units) units (\(reason.rawValue), \(allowance)\(fallback))"
        }
    }

    public var revision = 1
    public var capable = ""
    public var fast = ""
    public var effort = ""
    public var fastEffort = ""
    public var excluded: [String] = []
    public var allowance: Allowance?

    /// Optional user assumption captured at dispatch. It never changes routing.
    public struct Price: Codable, Equatable, Sendable {
        public var currency: String
        public var perToken: Double
    }
    public var prices: [String: Price]?

    public init() {}

    public func resolve(_ request: Request, at date: Date) -> Choice {
        func refusal(_ reason: Reason) -> Choice {
            Choice(model: nil, effort: nil, units: nil, factor: 1, reason: reason, effortFallback: false, canSplit: false)
        }

        func candidate(_ name: String) -> (units: Double, factor: Double)? {
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !excluded.contains(name), let snapshot = request.capabilities[name],
                  snapshot.units.isFinite, snapshot.units > 0 else { return nil }
            if let allowance, allowance.model == name, allowance.factor.isFinite, allowance.factor > 1,
               allowance.start <= date, date < allowance.end {
                return (snapshot.units / allowance.factor, allowance.factor)
            }
            return (snapshot.units, 1)
        }

        let normal = candidate(capable)
        let cheap = candidate(fast)
        let safe = request.boundedMechanical && request.tier == .fast
        let saves = if let cheap, let normal { fast != capable && cheap.units < normal.units } else { false }
        let selected: String
        let reason: Reason
        if let pin = request.pin {
            guard pin == capable || (safe && pin == fast), candidate(pin) != nil else {
                return refusal(.incompatiblePin)
            }
            selected = pin
            reason = .pinned
        } else if safe && saves {
            selected = fast
            reason = .lowerCost
        } else {
            selected = capable
            if safe { reason = .noSavings }
            else { reason = request.tier == .fast ? .unsafe : .capable }
        }
        guard let estimate = candidate(selected) else {
            return refusal(excluded.contains(selected) ? .excluded : .unavailable)
        }
        let desired = selected == capable ? effort : fastEffort
        let supported = !desired.isEmpty && request.capabilities[selected]?.efforts.contains(desired) == true
        return Choice(model: selected, effort: supported ? desired : nil, units: estimate.units,
                      factor: estimate.factor, reason: reason, effortFallback: !desired.isEmpty && !supported,
                      canSplit: safe && saves && request.pin == nil)
    }
}

/// The editable capability estimates are for preview only. A launch must supply
/// its own observed capabilities and scope evidence.
public struct WorkerSettings: Codable, Equatable, Sendable {
    public struct Account: Codable, Equatable, Sendable {
        public var policy = WorkerPolicy()
        public var preview: [String: WorkerPolicy.Capability] = [:]
        public init() {}
    }

    public var accounts: [String: Account] = [:]
    public init() {}
    public subscript(_ provider: Provider) -> Account {
        get { accounts[provider.rawValue] ?? Account() }
        set { accounts[provider.rawValue] = newValue }
    }
}

extension Store {
    public func workerSettings() throws -> WorkerSettings {
        guard let text = try setting("dispatch.workerSettings") else { return WorkerSettings() }
        return try JSONDecoder().decode(WorkerSettings.self, from: Data(text.utf8))
    }

    public func setWorkerSettings(_ settings: WorkerSettings) throws {
        let data = try JSONEncoder().encode(settings)
        try setSetting(String(decoding: data, as: UTF8.self), for: "dispatch.workerSettings")
    }
}
