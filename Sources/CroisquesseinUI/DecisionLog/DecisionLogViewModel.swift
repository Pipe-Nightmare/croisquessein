import CroisquesseinKit
import Foundation

/// The decision log's filters (S-36): by run, by item and by account, each off when nil. Set
/// filters combine: an entry is kept only when it matches every one.
public struct DecisionLogFilter: Equatable, Sendable {
    public var run: String?
    public var item: String?
    public var account: Provider?

    public init(run: String? = nil, item: String? = nil, account: Provider? = nil) {
        self.run = run
        self.item = item
        self.account = account
    }

    /// No filter set: every entry is kept.
    public static let none = DecisionLogFilter()

    public var isEmpty: Bool { self == .none }

    /// Whether `entry` matches every filter that is set.
    public func keeps(_ entry: DecisionEntryModel) -> Bool {
        (run.map { $0 == entry.run } ?? true)
            && (item.map { $0 == entry.item } ?? true)
            && (account.map { $0 == entry.account } ?? true)
    }
}

/// One logged decision as the view draws it: its time and item in the monospaced detail style, its
/// account, and its reason exactly as logged.
public struct DecisionEntryModel: Identifiable, Equatable, Sendable {
    /// The entry's place in the log as written, so two decisions alike in every field stay apart.
    public let id: Int
    public let at: Date
    public let run: String
    public let item: String
    public let kind: Decision.Kind
    public let account: Provider?
    /// The reason verbatim: the log is the record, and the view never rewrites it.
    public let reason: String

    /// The account's hue, or nil for a decision that sent the item nowhere.
    public var hue: PaletteRole? {
        switch account {
        case .claudeCode: Palette.accountClaudeCode
        case .codex: Palette.accountCodex
        case nil: nil
        }
    }

    /// The account's name, or "No account" for a decision that sent the item nowhere.
    public func accountText(bundle: Bundle? = nil) -> String {
        account?.displayName ?? DecisionLogStrings.string("decisions.account.none", bundle: bundle)
    }

    /// The kind as a word: "Dispatched", "Waiting", "Tier changed", "Parked", "Unparked", and an
    /// unattended run's "Outcome", "Handed off" and "Stopped".
    public func kindText(bundle: Bundle? = nil) -> String {
        DecisionLogStrings.string(Self.kindKey(kind), bundle: bundle)
    }

    /// `2026-12-11 09:14:05Z`: the time to the second, in UTC, the same in every locale, so a time
    /// reads as the log's own record of it.
    public var timeText: String {
        at.formatted(.iso8601).replacingOccurrences(of: "T", with: " ")
    }

    static func kindKey(_ kind: Decision.Kind) -> String {
        switch kind {
        case .dispatch: "decisions.kind.dispatch"
        case .wait: "decisions.kind.wait"
        case .tierChange: "decisions.kind.tierChange"
        case .park: "decisions.kind.park"
        case .unpark: "decisions.kind.unpark"
        case .outcome: "decisions.kind.outcome"
        case .resume: "decisions.kind.resume"
        case .stop: "decisions.kind.stop"
        }
    }
}

/// What the view shows instead of entries: an empty log, or a filter that keeps none.
public enum DecisionLogEmptyState: Equatable, Sendable {
    case noDecisions
    case noMatch

    public var titleKey: String {
        switch self {
        case .noDecisions: "decisions.empty"
        case .noMatch: "decisions.noMatch"
        }
    }

    public var detailKey: String { titleKey + ".detail" }
}

/// The decision log, composed from `DecisionsState` alone: every entry newest first, each reason
/// verbatim, kept by the filter.
public struct DecisionLogViewModel: Equatable, Sendable {
    /// The entries the filter keeps, newest first; of two logged at the same second, the later
    /// written comes first.
    public let entries: [DecisionEntryModel]
    /// How many decisions the log holds, before filtering.
    public let total: Int
    public let filter: DecisionLogFilter
    /// Every run the log names, newest first: the run filter's choices.
    public let runs: [String]
    /// Every item the log names, in the order of its newest decision: the item filter's choices.
    public let items: [String]
    /// Every account the log names, in `Provider.allCases` order: the account filter's choices.
    public let accounts: [Provider]

    public init(decisions: DecisionsState, filter: DecisionLogFilter = .none) {
        let newestFirst = decisions.decisions.enumerated().sorted { lhs, rhs in
            lhs.element.at != rhs.element.at ? lhs.element.at > rhs.element.at : lhs.offset > rhs.offset
        }
        let all = newestFirst.map { offset, decision in
            DecisionEntryModel(
                id: offset, at: decision.at, run: decision.run, item: decision.item, kind: decision.kind,
                account: decision.account, reason: decision.reason)
        }
        total = all.count
        self.filter = filter
        entries = all.filter(filter.keeps)
        runs = Self.unique(all.map(\.run))
        items = Self.unique(all.map(\.item))
        let named = Set(all.compactMap(\.account))
        accounts = Provider.allCases.filter(named.contains)
    }

    /// Nil while there are entries to show; otherwise why there are none.
    public var emptyState: DecisionLogEmptyState? {
        if total == 0 { return .noDecisions }
        return entries.isEmpty ? .noMatch : nil
    }

    /// Jumps to `entry`'s item: the board, with that item selected.
    @MainActor
    public static func choose(_ entry: DecisionEntryModel, in navigation: Navigation) {
        navigation.show(Navigation.board, item: entry.item)
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }
    }
}

/// Strings in the `DecisionLog` table, `Resources/DecisionLog.xcstrings`.
public enum DecisionLogStrings {
    public static let table = "DecisionLog"

    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// "12 decisions", with each locale's plurals.
    public static func count(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("decisions.count", bundle: bundle), locale: locale, count)
    }

    /// "3 of 12 shown", when a filter is set.
    public static func filteredCount(
        _ shown: Int, of total: Int, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        String(format: string("decisions.count.filtered", bundle: bundle), locale: locale, shown, total)
    }
}
