import CroisquesseinRemote
import Foundation

extension RemoteBoardState.Row: CardContent {
    package var status: BoardStatus {
        if confirmed == true { return .landed }
        switch journey {
        case "submitted", "queued", "batched", "unknown": return .queued
        case "gating": return .gating
        case "held": return .held
        case "landing": return .landing
        case "landed": return .landed
        case "conflict", "rejected": return .rejected
        case "needs-intervention", "withdrawn": return .parked
        default:
            if confirmed == false { return .landingUnconfirmed }
            if !decisions.isEmpty { return .waitingOnDecision }
            return dependencies.isEmpty ? .eligible : .waitingOnItem
        }
    }

    package var waitsOn: [String] { status == .landed ? [] : dependencies + decisions }
    package var failures: [String] { [] }
    package var journeyLine: String? {
        guard confirmed != true, let journey else { return nil }
        switch journey {
        case "submitted", "unknown", "withdrawn", "conflict": return BoardStrings.string("board.journey." + journey)
        case "needs-intervention": return BoardStrings.string("board.journey.needsIntervention")
        default: return nil
        }
    }

    package var tierRole: PaletteRole { tier.flatMap(Palette.tier) ?? Palette.textSecondary }
    package var isUntiered: Bool { tier == nil }
    package var tierLabel: String {
        guard let tier else { return BoardStrings.string("board.untiered") }
        return String(format: BoardStrings.string("board.tier"), locale: .current, tier)
    }
    package var goesFirst: Bool { placement == "first" }
    package var placementLabel: String? {
        guard let placement, goesFirst || placement == "lastAlone" else { return nil }
        return BoardStrings.string("board.placement." + placement)
    }
}

extension RemoteBoardState.Outcome {
    /// The card's own status for this stage of the landing: a report stays unconfirmed, and only
    /// the Studio's confirmation reads as landed.
    package var boardStatus: BoardStatus {
        switch status {
        case .reported: .landingUnconfirmed
        case .queued: .queued
        case .held: .held
        case .gating: .gating
        case .landing: .landing
        case .rejected: .rejected
        case .confirmed: .landed
        }
    }

    /// "S-14, Landed, 15 Dec 2026 at 12:01" in the reader's language.
    package func accessibilityText(bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: BoardStrings.string("board.recent.entry", bundle: bundle), locale: locale,
               id, boardStatus.word(bundle: bundle ?? BoardStrings.resources), dateText(locale: locale))
    }

    package func dateText(locale: Locale = .current) -> String {
        at.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(locale))
    }
}

extension [RemoteBoardState.Outcome] {
    /// Newest first; at one time, by item id. At most the reply's own limit.
    package var newestFirst: [RemoteBoardState.Outcome] {
        Array(sorted { ($0.at, $1.id) > ($1.at, $0.id) }.prefix(RemoteBoardState.recentLimit))
    }
}

/// Group in the same order as the Mac, preserving the host's rank inside each lane.
struct RemoteBoardPresentation {
    struct Column: Hashable {
        let rank: Int
        let lane: String
        var title: String { rank == 8 ? BoardStrings.landedColumn() : BoardStrings.string("board.class.\(rank)") }
    }

    let board: RemoteBoardState
    let groups: [Column: [RemoteBoardState.Row]]
    let counts: [BoardStatus: Int]
    var statuses: [BoardStatus] { BoardStatus.allCases.filter { counts[$0] != nil } }
    let selection: RemoteBoardState.Row?
    let dependents: [String]
    /// Newest first by the Studio's time, however the reply arrived.
    var recent: [RemoteBoardState.Outcome] { board.outcomes.newestFirst }

    init(_ board: RemoteBoardState, selected: String?) {
        self.board = board
        groups = Dictionary(grouping: board.rows) { row in
            if row.status == .landed { return Column(rank: 8, lane: "") }
            return Column(rank: (0...7).contains(row.rank) ? row.rank : 5, lane: row.lane)
        }
        counts = board.rows.reduce(into: [:]) { $0[$1.status, default: 0] += 1 }
        selection = board.rows.first { $0.id == selected }
        dependents = selected.map { id in
            board.rows.filter { $0.id != id && $0.waitsOn.contains(id) }.map(\.id)
        } ?? []
    }

    var columns: [Column] {
        groups.keys.sorted { ($0.rank, $0.lane) < ($1.rank, $1.lane) }
    }

    var emptyMessage: String? {
        guard board.rows.isEmpty else { return nil }
        if board.readAt != nil { return RemoteText.empty.text() }
        if board.failedAt != nil { return RemoteText.sourceFailed.text() }
        return BoardStrings.string(board.configured ? "board.empty.notRead" : "board.empty.noWorkSource")
    }

    func emphasis(_ id: String) -> CardEmphasis {
        guard let selection else { return .none }
        if selection.id == id { return .focused }
        return selection.waitsOn.contains(id) || dependents.contains(id) ? .related : .none
    }
}
