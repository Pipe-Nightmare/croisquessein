import CroisquesseinKit

/// Sends the Config view's actions to the agent, where the render and canary tools run.
public struct ServiceConfigActions: ConfigActions {
    private let client: ServiceClient
    private let refresh: @Sendable () async -> Void

    public init(client: ServiceClient, refresh: @escaping @Sendable () async -> Void) {
        self.client = client
        self.refresh = refresh
    }

    public func rerender() async {
        _ = try? await client.send(.renderConfig)
        await refresh()
    }

    public func rerunCanaries() async {
        _ = try? await client.send(.runCanaries)
        await refresh()
    }
}
