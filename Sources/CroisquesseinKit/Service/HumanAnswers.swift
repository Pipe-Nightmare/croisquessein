import Foundation

/// The service's answer to one inbox action request (S-88).
public struct InboxActionAnswer: Codable, Equatable, Sendable {
    public var status: InboxActionStatus?

    public init(status: InboxActionStatus? = nil) {
        self.status = status
    }
}

/// Owns the live inbox projection and applies inbox actions in the background agent (S-88).
/// Each request carries its own ID so a reconnect reuses its first answer instead of running a
/// decision tool twice; a second request with a new ID is still guarded by the store.
actor HumanAnswers {
    enum Outcome: Sendable {
        case ok(InboxActionAnswer)
        case refused(String)
    }

    private let store: Store
    private let git: Git
    private let runner: any ProcessRunner
    private let clock: any CroisquesseinClock
    private let home: URL
    private var answers: [UUID: Task<Outcome, Never>] = [:]
    private var refusals: [String: String] = [:]
    /// Each open question's local discussion (S-145), or nil where none can be held.
    private let discussions: QuestionDiscussions?

    init(
        store: Store, git: Git, runner: any ProcessRunner, clock: any CroisquesseinClock, home: URL,
        discussions: QuestionDiscussions? = nil
    ) {
        self.store = store
        self.git = git
        self.runner = runner
        self.clock = clock
        self.home = home
        self.discussions = discussions
    }

    func perform(
        _ action: InboxAction, entryID: String, queue: QueueState, requestID: UUID
    ) async -> Outcome {
        if let previous = answers[requestID] { return await previous.value }
        let task = Task { await apply(action, entryID: entryID, queue: queue) }
        answers[requestID] = task
        return await task.value
    }

    /// The live inbox state, with any in-memory tool refusal attached while its entry remains open,
    /// the answers their sources have confirmed (S-144) and the open questions' discussions (S-145).
    func inboxState(queue: QueueState, digests: [Inbox.Digest]) async -> InboxState {
        let actions = makeActions()
        guard let state = try? await actions.state(queue: queue, digests: digests) else {
            return InboxState()
        }
        let present = Set(state.entries.map(\.id))
        refusals = refusals.filter { present.contains($0.key) }
        var actionStatus = state.actionStatus
        for (entryID, reason) in refusals where actionStatus[entryID] == nil {
            actionStatus[entryID] = .refused(reason)
        }
        return InboxState(
            entries: state.entries, actionStatus: actionStatus, answered: state.answered,
            discussions: await discussions?.discussions(for: present) ?? [])
    }

    /// Waits until no discussion reply is on its way (S-145).
    func discussionsSettled() async {
        await discussions?.settled()
    }

    /// Stops every discussion reply on its way, cleanly (S-145): the service is stopping.
    func stopDiscussions() async {
        await discussions?.stopAll()
    }

    /// Recomputes `queue.order` with the store's currently parked items and overrides so a client
    /// reading the snapshot sees parked items excluded and requeued items eligible again.
    func applyingParks(to queue: QueueState) async -> QueueState {
        guard queue.queueRead.readAt != nil else { return queue }
        var updated = queue
        let rowsByID = Dictionary(queue.items.map { ($0.id, $0.repository) }, uniquingKeysWith: { first, _ in first })
        var parked: [String: String] = Dictionary(
            queue.maintainerRows.compactMap { row -> (String, String)? in
                guard rowsByID[row.id] == row.repository else { return nil }
                return (row.id, row.nextAction ?? "the maintainer owns the next action")
            }, uniquingKeysWith: { first, _ in first })
        if let outcomes = try? await store.latestOutcomes() {
            let outcomeByItem = Dictionary(outcomes.map { ($0.item, $0) }, uniquingKeysWith: { _, latest in latest })
            for outcome in outcomes where outcome.step == .parked {
                if parked[outcome.item] == nil { parked[outcome.item] = outcome.reason }
            }
            if let storeParks = try? await store.parkedItems() {
                var latestParks: [String: ParkedItem] = [:]
                for park in storeParks { latestParks[park.item] = park }
                for (item, park) in latestParks {
                    if let outcome = outcomeByItem[item], outcome.at > park.parkedAt { continue }
                    parked[item] = park.reason
                }
            }
        }
        for row in queue.items where parked[row.id] == nil {
            if (try? await store.itemOverride(item: row.id, repository: row.repository).parked) == true {
                parked[row.id] = "parked"
            }
        }
        updated.order = Order.decide(queue.items, currentVersion: queue.currentVersion, parked: parked)
        return updated
    }

    private func apply(_ action: InboxAction, entryID: String, queue: QueueState) async -> Outcome {
        switch action {
        case .discuss(let prompt): return await discuss(prompt, entryID: entryID, queue: queue)
        case .stopDiscussion:
            await discussions?.stop(entryID)
            return .ok(InboxActionAnswer())
        default: break
        }
        let settings: WorkSourceSettings
        do {
            settings = try await store.workSourceSettings()
        } catch {
            return .refused(String(describing: error))
        }
        refusals[entryID] = nil
        do {
            let status = try await makeActions().perform(action, entryID: entryID, queue: queue, settings: settings)
            return .ok(InboxActionAnswer(status: status))
        } catch let error as InboxActionError {
            let reason = error.description
            if case .command(let failure) = error {
                switch failure.problem {
                case .couldNotStart, .exited:
                    refusals[entryID] = reason
                case .signalled, .timedOut, .unreadable:
                    break
                }
            }
            return .refused(reason)
        } catch {
            return .refused(String(describing: error))
        }
    }

    /// Starts or continues `entryID`'s discussion (S-145): only for a human decision the Inbox lists
    /// now whose source offers no options. It never runs the decision tool or claims an answer.
    private func discuss(_ prompt: String, entryID: String, queue: QueueState) async -> Outcome {
        guard let discussions else { return .refused("Discussions are unavailable on this service.") }
        do {
            let entries = try await makeActions().inbox.state(queue: queue).entries
            guard let entry = entries.first(where: { $0.id == entryID }) else { throw InboxActionError.staleEntry }
            let decision = queue.owedDecision(for: entryID)
            guard entry.offers(.discuss(prompt)), decision?.options.isEmpty ?? true else {
                throw InboxActionError.notOffered
            }
            try await discussions.discuss(prompt, entry: entry, decision: decision)
            return .ok(InboxActionAnswer())
        } catch let error as InboxActionError {
            return .refused(error.description)
        } catch {
            return .refused(String(describing: error))
        }
    }

    private func makeActions() -> InboxActions {
        let command = WorkSourceCommand(runner: runner, clock: clock, home: home)
        return InboxActions(
            inbox: Inbox(store: store, git: git),
            tool: DecisionToolAdapter(command: command),
            clock: clock)
    }
}
