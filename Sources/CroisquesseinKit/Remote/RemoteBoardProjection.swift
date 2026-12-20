import CroisquesseinRemote
import CryptoKit
import Foundation

extension RemoteBoardState {
    /// Only the card labels and status inputs are public. In particular, a failed
    /// command contributes its time, never its stderr or invocation.
    /// `followed` is the Studio's evidence for each remote dispatch it follows (S-127).
    package init(snapshot: CroisquesseinSnapshot, host: StudioIdentity, followed: [FollowedExecution] = []) {
        let queue = snapshot.queue
        func label(_ text: String) -> String {
            text.contains("/") || text.contains("\\") || text.contains(where: \.isNewline) ? "…" : text
        }
        // B-33: a key that holds a path character (a merged queue's `alpha/B-26`) reaches clients as
        // its project number when that is safe, a repeat counted ("B-26 (2)") rather than named by
        // its repository, so search finds it; with no safe number it keeps its position.
        var identifiers: [String: String] = [:]
        var used = Set(queue.items.map(\.id))
        for (index, item) in queue.items.enumerated() where label(item.id) != item.id {
            if let number = item.displayID, label(number) == number {
                var id = number
                var count = 1
                while !used.insert(id).inserted {
                    count += 1
                    id = "\(number) (\(count))"
                }
                identifiers[item.id] = id
                continue
            }
            var id = "#\(index + 1)"
            while !used.insert(id).inserted { id += "·" }
            identifiers[item.id] = id
        }
        let rows = queue.items.map { item -> Row in
            let tier: Int? = if case .tier(let value) = item.tier { value } else { nil }
            let journey: String?
            switch snapshot.journeys?[item.id] {
            case .followed(let observation, _, _): journey = observation.state.rawValue
            case .notFollowed, .unavailable: journey = QueueJourney.State.unknown.rawValue
            case nil: journey = nil
            }
            return Row(id: identifiers[item.id] ?? item.id, title: label(item.title), lane: label(item.lane),
                       rank: item.itemClass.rawValue, tier: tier, placement: item.placement?.rawValue,
                       dependencies: item.waitsOnItems.map { identifiers[$0] ?? label($0) },
                       decisions: item.waitsOnDecisions.map(label),
                       confirmed: queue.landing(item.id)?.isConfirmed, journey: journey,
                       target: Self.offersDispatch(item, setup: snapshot.config.setup) ? item.remoteTarget : nil)
        }
        // Recent outcomes come from the agent's own landing state (S-47, S-92, S-96), ordered by
        // when the Studio recorded them. Only the Studio's check makes one confirmed.
        let journeys = snapshot.journeys ?? [:]
        let times = snapshot.outcomeTimes ?? [:]
        let recent = Set(queue.landings.map(\.item)).union(journeys.keys).compactMap { item -> Outcome? in
            guard let at = times[item],
                  let status = Outcome.Status(landing: queue.landing(item), journey: journeys[item]) else { return nil }
            return Outcome(id: identifiers[item] ?? label(item), status: status, at: at)
        }.sorted { ($0.at, $1.id) > ($1.at, $0.id) }
        // Followed executions (S-127): a session still listed under the execution's own identity,
        // else the latest outcome that execution left, else nothing to say.
        let active = snapshot.sessions.sessions.filter { $0.status != .finished }
        let live = Dictionary(zip(RemoteSessionsState.executions(active), active.map(\.status))) { first, _ in first }
        let executions = followed.map { evidence in
            Execution(execution: evidence.execution, item: identifiers[evidence.item] ?? label(evidence.item),
                      account: evidence.account, state: Execution.State(
                          session: live[evidence.execution], leaseHeld: evidence.leaseHeld, latest: evidence.latest),
                      at: evidence.latest?.at ?? evidence.dispatchedAt)
        }
        let read = queue.queueRead
        self.init(host: host, rows: rows, outcomes: recent, executions: executions, now: snapshot.now,
                  configured: read.isSet, readAt: read.readAt, failedAt: read.failure?.at)
    }

    /// B-24: a client is offered Dispatch only for an item whose class has a prompt template, since
    /// local Dispatch refuses any other as not configured. With no setup read the prompts are not
    /// known, so the row keeps its target and the Studio's own refusal still applies.
    static func offersDispatch(_ item: QueueItem, setup: ConfigSetup?) -> Bool {
        !(StartBlocker.setup(for: item, in: setup)?.contains(.noPrompt(item.itemClass)) ?? false)
    }
    /// The Mac reuses BoardViewModel's precedence and dependency rules. A
    /// reconstructed row is display-only and has no checkout or worker skill.
    package var displayQueue: QueueState {
        var queue = QueueState(queueRead: CommandRead(isSet: configured, readAt: readAt))
        for row in rows {
            queue.items.append(QueueItem(
                id: row.id, title: row.title, repository: "", itemClass: .init(rawValue: row.rank) ?? .chore,
                version: "", lane: row.lane, tier: row.tier.map(QueueItem.Tier.tier) ?? .untiered,
                waitsOnItems: row.dependencies, waitsOnDecisions: row.decisions, landing: "",
                placement: row.placement.flatMap(QueueItem.Placement.init(rawValue:))))
            if let confirmed = row.confirmed {
                queue.landings.append(ItemLanding(item: row.id, state: confirmed ? .confirmed : .reported))
            }
        }
        return queue
    }

    package var displayJourneys: [String: JourneyState] {
        var result: [String: JourneyState] = [:]
        for row in rows {
            if let state = row.journey.flatMap(QueueJourney.State.init(rawValue:)) {
                result[row.id] = .followed(journey: QueueJourney(state: state))
            }
        }
        return result
    }
}

extension QueueItem {
    /// The opaque target a Board row carries for a remote dispatch (S-125): a digest of the
    /// repository, item, work revision and landing route, so a row read before any of them changed
    /// no longer names the item. Nil without a revision: such an item is not dispatched remotely.
    var remoteTarget: String? {
        guard let sourceRevision else { return nil }
        let fields = ["croisquessein.dispatch", repository, id, sourceRevision,
                      landing.trimmingCharacters(in: .whitespacesAndNewlines)]
        let digest = SHA256.hash(data: Data(fields.joined(separator: "\u{0}").utf8))
        return digest.prefix(RemoteDispatchTarget.length / 2).map { String(format: "%02x", $0) }.joined()
    }
}

extension RemoteBoardState.Outcome.Status {
    /// A confirmed landing first, then the item's journey to master, then a worker's report.
    /// A journey that says landed is still only landing until the Studio confirms it.
    init?(landing: ItemLanding?, journey: JourneyState?) {
        if landing?.isConfirmed == true {
            self = .confirmed
            return
        }
        switch journey {
        case .followed(let observation, _, _):
            switch observation.state {
            case .submitted, .queued, .batched, .unknown: self = .queued
            case .held: self = .held
            case .gating: self = .gating
            case .landing, .landed: self = .landing
            case .rejected, .conflict: self = .rejected
            case .needsIntervention, .withdrawn:
                guard landing != nil else { return nil }
                self = .reported
            }
        case .notFollowed, .unavailable:
            // Queued where no Lockkeeper journey is read: the agent's own landing check follows it.
            self = landing == nil ? .queued : .reported
        case nil:
            guard landing != nil else { return nil }
            self = .reported
        }
    }
}

extension RemoteBoardState.Execution.State {
    /// The execution's own latest outcome first: only the Studio's check is `confirmed`, and a
    /// merge pending that check, a rejection, a stop or an unreadable queue never reads as it.
    /// Before any outcome, its listed session, or else its own lease still held, says it runs;
    /// with none of them, it is unknown.
    init(session: LiveSession.Status?, leaseHeld: Bool = false, latest: OutcomeAction?) {
        guard let latest else {
            switch session {
            case .running?: self = .running
            case .stopped?, .parked?: self = .stopped
            case .finished?, nil: self = leaseHeld ? .running : .unknown
            }
            return
        }
        switch latest.step {
        case .closed: self = .confirmed
        case .landingUnconfirmed: self = .reported
        case .awaitingMerge: self = latest.pullRequest?.status?.state == .merged ? .landing : .queued
        case .followingQueue:
            if latest.reason == LandingWatch.notFollowedReason {
                self = .queued
            } else if LandingWatch.sourceUnavailable(latest) {
                self = .unavailable
            } else {
                switch latest.journey?.state {
                case .submitted?, .queued?, .batched?: self = .queued
                case .held?: self = .held
                case .gating?: self = .gating
                case .landing?, .landed?: self = .landing
                case .rejected?, .conflict?: self = .rejected
                case .needsIntervention?, .withdrawn?: self = .parked
                case .unknown?, nil: self = .unavailable
                }
            }
        case .repair: self = .rejected
        case .held, .heldForAcceptance, .waitingOnBlocker: self = .held
        case .failedLanding, .landingRefused, .marked, .requeued: self = .parked
        case .parked: self = latest.outcome == nil && latest.exit != nil ? .stopped : .parked
        }
    }
}
