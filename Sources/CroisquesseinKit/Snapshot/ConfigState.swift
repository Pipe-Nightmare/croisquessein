import Foundation

/// The config part of what the views read: each tool's canary (S-13). S-14 adds the source and
/// each target's render state.
public struct ConfigState: Codable, Equatable, Sendable {
    /// One entry per tool whose canary has been rendered or run, in `Provider.allCases` order.
    public var tools: [ToolConfig]

    public init(tools: [ToolConfig] = []) {
        self.tools = tools
    }

    /// The tools whose last canary failed, in order: the ones the menu warns about. Empty when
    /// every tool's canary passed or has not run.
    public var unconfigured: [ToolConfig] {
        tools.filter { $0.status == .unconfigured }
    }

    /// The entry for `provider`, or nil when its canary has never been rendered or run.
    public func tool(_ provider: Provider) -> ToolConfig? {
        tools.first { $0.provider == provider }
    }
}

/// One tool's canary as the views show it.
public struct ToolConfig: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        /// The last canary passed and nothing has been rendered since.
        case configured
        /// The last canary failed (`reason` says why). The tool gets no work, and the menu warns,
        /// until a canary passes.
        case unconfigured
        /// No canary has passed since the last render, or none has run yet. The tool gets no work
        /// until one passes.
        case due
    }

    public var provider: Provider
    public var status: Status
    /// Why the last canary failed, for an unconfigured tool. Nil otherwise.
    public var reason: String?
    /// When the last canary was started, or nil when none has run.
    public var lastRun: Date?
    /// The earliest the next canary may start: 30 minutes after `lastRun`. Nil when none has run.
    public var nextAllowed: Date?

    public init(
        provider: Provider, status: Status, reason: String? = nil, lastRun: Date? = nil, nextAllowed: Date? = nil
    ) {
        self.provider = provider
        self.status = status
        self.reason = reason
        self.lastRun = lastRun
        self.nextAllowed = nextAllowed
    }

    private enum CodingKeys: String, CodingKey {
        case provider, status, reason, lastRun, nextAllowed
    }

    /// Dates are ISO 8601 text, so a hand-written state file can set them.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        provider = try container.decode(Provider.self, forKey: .provider)
        status = try container.decode(Status.self, forKey: .status)
        reason = try container.decodeIfPresent(String.self, forKey: .reason)
        lastRun = try container.decodeIfPresent(String.self, forKey: .lastRun).map {
            try ISO8601Text.date($0, key: CodingKeys.lastRun, in: container)
        }
        nextAllowed = try container.decodeIfPresent(String.self, forKey: .nextAllowed).map {
            try ISO8601Text.date($0, key: CodingKeys.nextAllowed, in: container)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(provider, forKey: .provider)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(reason, forKey: .reason)
        try container.encodeIfPresent(lastRun.map(ISO8601Text.text), forKey: .lastRun)
        try container.encodeIfPresent(nextAllowed.map(ISO8601Text.text), forKey: .nextAllowed)
    }
}
