import CroisquesseinKit

/// Sends the board's and account cards' actions to the background agent.
struct ServiceWorkActions: DispatchActions, BoardActions {
    let client: ServiceClient
    let refresh: @Sendable () async -> Void

    func dispatch(_ id: String) async -> DropOutcome {
        outcome(await perform(.dispatch(item: id)))
    }

    func drop(_ item: QueueItem, on account: Provider) async -> DropOutcome {
        outcome(await perform(.drop(item: item.id, repository: item.repository, account: account)))
    }

    func overrideRemoteCI(for item: QueueItem, on account: Provider) async -> DropOutcome {
        outcome(await perform(.drop(
            item: item.id, repository: item.repository, account: account, overridingRemoteCI: true)))
    }

    func setTier(_ id: String, to tier: Int) async -> String {
        line(await perform(.setTier(item: id, tier: tier)))
    }

    func setParked(_ id: String, _ parked: Bool) async -> String {
        line(await perform(.setParked(item: id, parked: parked)))
    }

    private func perform(_ action: WorkAction) async -> WorkAnswer {
        let answer: WorkAnswer
        do {
            answer = try await client.work(action)
        } catch {
            answer = .failed(String(describing: error))
        }
        await refresh()
        return answer
    }

    private func outcome(_ answer: WorkAnswer) -> DropOutcome {
        switch answer {
        case .started(let decision): .started(decision: decision.line)
        case .waiting(let decision, _): .waiting(decision: decision.line)
        case .refused(let reasons): .refused(reasons: reasons)
        case .remoteCIOverrideRequired(let reason): .remoteCIOverrideRequired(reason)
        case .failed(let reason): .failed(reason)
        case .changed(let decision): .failed(decision.line)
        }
    }

    private func line(_ answer: WorkAnswer) -> String {
        if case .changed(let decision) = answer { return decision.line }
        return outcome(answer).lines.joined(separator: "\n")
    }
}
