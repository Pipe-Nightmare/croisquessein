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

    func review(_ id: String, repository: String, account: Provider?) async -> ReviewOutcome {
        // A review starts nothing, so the window has nothing to refresh after it.
        switch await perform(.review(item: id, repository: repository, account: account), refreshing: false) {
        case .reviewed(let preview): .reviewed(preview)
        case .refused(let reasons): .refused(reasons)
        case let other: .failed(outcome(other).lines.joined(separator: "\n"))
        }
    }

    func confirm(_ review: DispatchPreview, overridingRemoteCI: Bool) async -> DropOutcome {
        let target = review.target
        return outcome(await perform(.confirm(
            item: target.item, repository: target.repository, account: review.choice.account, review: review.review,
            overridingRemoteCI: overridingRemoteCI)))
    }

    private func perform(_ action: WorkAction, refreshing: Bool = true) async -> WorkAnswer {
        let answer: WorkAnswer
        do {
            answer = try await client.work(action)
        } catch {
            answer = .failed(String(describing: error))
        }
        if refreshing { await refresh() }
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
        case .reviewed: .failed("a review started nothing")
        }
    }

    private func line(_ answer: WorkAnswer) -> String {
        if case .changed(let decision) = answer { return decision.line }
        return outcome(answer).lines.joined(separator: "\n")
    }
}
