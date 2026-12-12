import CroisquesseinKit
import Foundation

public struct InboxViewModel: Sendable {
    public let entries: [InboxItem]
    private let mostBlocked: Int

    public init(inbox: InboxState) {
        entries = inbox.entries
        mostBlocked = entries.map(\.blockedItems).max() ?? 0
    }

    public func needsAttention(_ entry: InboxItem) -> Bool {
        mostBlocked > 0 && entry.blockedItems == mostBlocked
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
}
