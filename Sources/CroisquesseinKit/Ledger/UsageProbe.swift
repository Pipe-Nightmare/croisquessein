import Foundation

/// The cheap usage check a cooling account gets once its reset has passed, before it takes work
/// again (SPEC.md, Usage ledger and session rules: Cooldown).
///
/// It is the adapter's `readUsage()`: its usage source reads a file the CLI wrote, so it costs no
/// tokens and runs no CLI. A headless call would be the only other check, and every one costs
/// tokens and may be refused at the limit it is checking (`docs/ADAPTERS.md`, Usage sources).
public struct UsageProbe: Sendable {
    public let provider: Provider
    private let check: @Sendable () async -> UsageRead

    public init(provider: Provider, check: @escaping @Sendable () async -> UsageRead) {
        self.provider = provider
        self.check = check
    }

    /// A probe reading `source` once, as the adapter's `readUsage()` does.
    public init(source: any UsageSource) {
        self.init(provider: source.provider) { await source.read() }
    }

    /// A probe asking `adapter.readUsage()`.
    public init(adapter: any AgentAdapter) {
        self.init(provider: adapter.provider) {
            guard let snapshot = await adapter.readUsage() else {
                return .nothing("\(adapter.provider.displayName)'s usage source gave no figure")
            }
            return .snapshot(snapshot)
        }
    }

    public func run() async -> UsageRead {
        await check()
    }
}
