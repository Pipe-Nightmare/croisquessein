import CroisquesseinKit

/// Sends the Config view's actions to the agent, where the render and canary tools run.
public struct ServiceConfigActions: ConfigActions {
    private let client: ServiceClient
    private let refresh: @Sendable () async -> Void
    private let setupChanged: @Sendable () async -> Void

    /// - Parameter setupChanged: S-154: called after a stored change to the tools or project
    ///   sources, before `refresh`, so the app can look for the CLIs again under a new search path.
    public init(
        client: ServiceClient, refresh: @escaping @Sendable () async -> Void,
        setupChanged: @escaping @Sendable () async -> Void = {}
    ) {
        self.client = client
        self.refresh = refresh
        self.setupChanged = setupChanged
    }

    public func rerender() async {
        _ = try? await client.send(.renderConfig)
        await refresh()
    }

    public func rerunCanaries() async {
        _ = try? await client.send(.runCanaries)
        await refresh()
    }

    /// S-154: the same request an account card's Run canary sends (`ServiceAccountActions`).
    public func runCanary(_ provider: Provider) async -> String? {
        let refusal = await send(.runCanary(provider))
        await refresh()
        return refusal
    }

    public func apply(_ change: ConfigSetupChange) async -> String? {
        let refusal = await send(change.request)
        if refusal == nil { await setupChanged() }
        await refresh()
        return refusal
    }

    /// Nil once the service took `request`, else its reason for refusing, or why it could not be asked.
    private func send(_ request: ServiceRequest) async -> String? {
        do {
            _ = try await client.send(request)
            return nil
        } catch ServiceConnectionError.refused(let reason) {
            return reason
        } catch {
            return String(describing: error)
        }
    }
}
