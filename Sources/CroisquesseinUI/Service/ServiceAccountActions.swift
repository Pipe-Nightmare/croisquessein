import CroisquesseinKit

/// Sends one account card's edits to the agent and refreshes the snapshot it displays.
struct ServiceAccountActions: AccountActions {
    let client: ServiceClient
    let refresh: @Sendable () async -> Void

    func setPaused(_ paused: Bool, for provider: Provider) async {
        await send(.setPaused(provider, paused: paused), for: provider, action: paused ? "pause" : "resume")
    }

    func setRules(_ rule: AccountRule, limits: SessionLimits, for provider: Provider) async {
        await send(.setAccountRule(provider, rule: rule, limits: limits), for: provider, action: "set the rules of")
    }

    func runCanary(_ provider: Provider) async {
        await send(.runCanary(provider), for: provider, action: "run the canary of")
    }

    /// S-153: Accounts → Rules' order and usage sources, which name no one account.
    func setAccountOrder(_ order: AccountOrder) async {
        await send(.setAccountOrder(order), action: "set the account order")
    }

    func setUsageSources(_ sources: UsageSettings) async {
        await send(.setUsageSettings(sources), action: "set the usage sources")
    }

    private func send(_ request: ServiceRequest, action: String) async {
        do {
            let state = try await client.send(request)
            guard state.accounts.store == .open else {
                throw ServiceConnectionError.refused("the account store is unavailable")
            }
        } catch {
            AccountLog.log(AccountLog.failedRules(action, error))
        }
        await refresh()
    }

    private func send(_ request: ServiceRequest, for provider: Provider, action: String) async {
        do {
            let state = try await client.send(request)
            guard state.accounts.store == .open else {
                throw ServiceConnectionError.refused("the account store is unavailable")
            }
            if case .setPaused(_, let paused) = request {
                AccountLog.log(AccountLog.paused(paused, provider))
            }
        } catch {
            AccountLog.log(AccountLog.failed(action, provider, error))
        }
        await refresh()
    }
}
