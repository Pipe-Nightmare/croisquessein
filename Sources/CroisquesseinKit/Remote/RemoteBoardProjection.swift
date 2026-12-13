import CroisquesseinRemote
import Foundation

extension RemoteBoardState {
    /// Only the card labels and status inputs are public. In particular, a failed
    /// command contributes its time, never its stderr or invocation.
    package init(snapshot: CroisquesseinSnapshot, host: StudioIdentity) {
        let queue = snapshot.queue
        func label(_ text: String) -> String {
            text.contains("/") || text.contains("\\") || text.contains(where: \.isNewline) ? "…" : text
        }
        var identifiers: [String: String] = [:]
        var used = Set(queue.items.map(\.id))
        for (index, item) in queue.items.enumerated() where label(item.id) != item.id {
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
                       confirmed: queue.landing(item.id)?.isConfirmed, journey: journey)
        }
        let read = queue.queueRead
        self.init(host: host, rows: rows, now: snapshot.now, configured: read.isSet,
                  readAt: read.readAt, failedAt: read.failure?.at)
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
