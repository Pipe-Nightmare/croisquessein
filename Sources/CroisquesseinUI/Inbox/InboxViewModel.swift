import CroisquesseinKit
import Foundation

/// The Inbox (S-142): every request once, ranked by the work it blocks and then by age, each with
/// its reason, its evidence where the host has it, the actions it offers and the surface it opens.
public struct InboxViewModel: Sendable {
    public let entries: [InboxItem]
    private let mostBlocked: Int
    private let results: ResultHistory?

    public init(inbox: InboxState, results: ResultHistory? = nil) {
        entries = inbox.entries
        mostBlocked = entries.map(\.blockedItems).max() ?? 0
        self.results = results
    }

    public init(snapshot: CroisquesseinSnapshot) {
        self.init(inbox: snapshot.inbox, results: snapshot.results)
    }

    /// The distinct requests owed: the header, the sidebar badge and the menu agree on it.
    public var count: Int { entries.count }

    public func needsAttention(_ entry: InboxItem) -> Bool {
        mostBlocked > 0 && entry.blockedItems == mostBlocked
    }

    /// Where `entry` is handled, with its attempt. A source that names no execution leaves it to
    /// the stored history: the newest attempt at the item that ended by the time of the request.
    public func target(_ entry: InboxItem) -> InboxTarget {
        let target = entry.target
        guard target.attempt == nil, entry.id == "item:\(entry.subject)", let results else { return target }
        let attempts = results.results(item: entry.subject, repository: entry.repository)
        let attempt = attempts.first { result in entry.at.map { result.endedAt <= $0 } ?? true }
        return InboxTarget(surface: target.surface, request: target.request, project: target.project,
                           subject: target.subject, attempt: attempt?.execution)
    }

    /// The inline actions `entry` offers, in the order drawn. Anything else is absent.
    public func actions(_ entry: InboxItem) -> [InboxActionChoice] {
        InboxActionChoice.allCases.filter { entry.offers($0.probe) }
    }

    /// Whether `entry` can carry a change summary. A failed check and an improvement candidate
    /// have no worktree, so they show their output alone.
    public func showsChanges(_ entry: InboxItem) -> Bool {
        entry.kind != .failedCanary && entry.kind != .improvementCandidate
    }
}

/// An action a row can draw (S-142), without the text a person types into it.
public enum InboxActionChoice: String, CaseIterable, Sendable {
    case answer, accept, dropCandidate, requeue, retier, drop

    /// A sample of the action, to ask a request whether it offers it.
    var probe: InboxAction {
        switch self {
        case .answer: .answer("")
        case .accept: .acceptCandidate
        case .dropCandidate: .dropCandidate("")
        case .requeue: .requeue
        case .retier: .retier(1)
        case .drop: .drop
        }
    }
}

extension InboxTarget.Surface {
    /// The words on a row's button that opens the surface; nil for a request handled in the Inbox.
    func openLabel(bundle: Bundle? = nil) -> String? {
        isInbox ? nil : WorkspaceStrings.text("workspace.inbox.open.\(rawValue)", bundle: bundle)
    }

    var symbol: String {
        switch self {
        case .question: "questionmark.bubble"
        case .runReview: "list.clipboard"
        case .result: "checkmark.seal"
        case .stoppedAttempt: "stop.circle"
        case .handoffHistory: "clock.arrow.circlepath"
        case .item: "arrow.right.circle"
        case .toolHealth: "wrench.and.screwdriver"
        case .improvements: "lightbulb"
        case .landing: "arrow.triangle.merge"
        }
    }
}

extension InboxItem.Kind {
    var symbol: String {
        switch self {
        case .deferredDecision: "questionmark.bubble"
        case .gateDigest: "list.clipboard"
        case .built: StatusRole.built.symbol
        case .runawayStop: "stop.circle.fill"
        case .handoffLimit: "arrow.left.arrow.right"
        case .tierFailure: "exclamationmark.octagon"
        case .failedCanary: "exclamationmark.shield"
        case .improvementCandidate: "lightbulb"
        case .awaitingMerge: "arrow.triangle.branch"
        }
    }

    var role: PaletteRole {
        switch self {
        case .deferredDecision, .handoffLimit, .awaitingMerge: StatusRole.waiting.role
        case .gateDigest, .improvementCandidate: StatusRole.running.role
        case .built: StatusRole.built.role
        case .runawayStop, .tierFailure, .failedCanary: StatusRole.failed.role
        }
    }

    func word(bundle: Bundle? = nil) -> String {
        InboxStrings.string("inbox.kind.\(rawValue)", bundle: bundle)
    }
}

public enum InboxStrings {
    public static let table = "Inbox"

    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    public static func count(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("inbox.count", bundle: bundle), locale: locale, count)
    }

    static func sightings(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("inbox.candidate.sightings", bundle: bundle), locale: locale, count)
    }

    static func blocked(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("inbox.blocked", bundle: bundle), locale: locale, count)
    }

    /// "Nothing owed", "1 request", "5 requests" (S-142): the header and the badge's spoken value.
    public static func requests(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: WorkspaceStrings.text("workspace.inbox.requests", bundle: bundle), locale: locale, count)
    }

    /// The empty Inbox's explanation that nothing is owed (S-142).
    public static func empty(bundle: Bundle? = nil) -> String {
        WorkspaceStrings.text("workspace.inbox.empty", bundle: bundle)
    }
}
