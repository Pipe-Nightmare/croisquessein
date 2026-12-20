import Foundation

/// What the board says about one item. Never colour alone: each status carries a palette role,
/// an SF Symbol and a word in the `Board` table, and a card shows all three.
public enum BoardStatus: String, CaseIterable, Sendable, Identifiable {
    /// Nothing holds it back: it can be dispatched.
    case eligible
    /// It waits on another item that is still open.
    case waitingOnItem
    /// It waits on a decision (`D-NN`) that has no ruling yet.
    case waitingOnDecision
    /// A session is working on it.
    case running
    /// Its gate passed; it has not landed yet.
    case built
    /// It was stopped and waits for a human.
    case parked
    /// A worker reported it landed, and the remote has not confirmed it: it stays where it is.
    case landingUnconfirmed
    /// Its change waits on its way to master (B-27): a pull request awaiting merge, a change held
    /// for a combined landing, or one following the queue. It is never offered a start.
    case landingPending
    /// The remote confirmed its landing (S-41): it has arrived in its landed place.
    case landed
    case queued
    case held
    case gating
    case landing
    case rejected

    public var id: String { rawValue }

    /// The colour of the status's symbol. Only S-04's named roles.
    public var role: PaletteRole {
        switch self {
        case .eligible: Palette.textPrimary
        case .waitingOnItem: StatusRole.waiting.role
        case .waitingOnDecision: StatusRole.attention.role
        case .running: StatusRole.running.role
        case .built: StatusRole.built.role
        case .parked: StatusRole.failed.role
        case .landingUnconfirmed: Palette.textSecondary
        case .landingPending: StatusRole.waiting.role
        case .landed: StatusRole.landed.role
        case .queued, .held, .landing: StatusRole.waiting.role
        case .gating: StatusRole.running.role
        case .rejected: StatusRole.failed.role
        }
    }

    /// The SF Symbol drawn beside the word, in `role`.
    public var symbol: String {
        switch self {
        case .eligible: "arrow.right.circle.fill"
        case .waitingOnItem: "link.circle.fill"
        case .waitingOnDecision: "questionmark.circle.fill"
        case .running: StatusRole.running.symbol
        case .built: StatusRole.built.symbol
        case .parked: "parkingsign.circle.fill"
        case .landingUnconfirmed: "hourglass.circle.fill"
        case .landingPending: "arrow.triangle.merge"
        case .landed: StatusRole.landed.symbol
        case .queued: "clock.fill"
        case .held: "pause.circle.fill"
        case .gating: "checklist"
        case .landing: "arrow.down.circle.fill"
        case .rejected: StatusRole.failed.symbol
        }
    }

    /// The word's key in the `Board` table.
    public var wordKey: String { "board.status.\(rawValue)" }

    public var word: String { word(bundle: .module) }

    public func word(bundle: Bundle) -> String {
        BoardStrings.string(wordKey, bundle: bundle)
    }
}

/// How a card stands while an item is focused.
public enum CardEmphasis: Sendable {
    case none
    case focused
    /// A dependency or dependent of the focused item: at the other end of one of its lines.
    case related
}

/// Strings in the `Board` table, `Resources/Board.xcstrings`.
public enum BoardStrings {
    package static let resources = Bundle.module
    public static let table = "Board"

    public static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// "12 items", with each locale's plural forms.
    public static func itemCount(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("board.count.items", bundle: bundle), locale: locale, count)
    }

    /// The landed place's column name: "Landed".
    public static func landedColumn(bundle: Bundle? = nil) -> String {
        string("board.column.landed", bundle: bundle)
    }

    /// "Waits on S-16, D-17".
    public static func waitsOn(_ ids: [String], bundle: Bundle? = nil, locale: Locale = .current) -> String {
        let list = ids.formatted(.list(type: .and, width: .narrow).locale(locale))
        return String(format: string("board.waitsOn", bundle: bundle), locale: locale, list)
    }

    /// "Stale: read 2 hours, 48 minutes ago", the age in each locale's own words and plurals.
    public static func stale(age: TimeInterval, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string("board.stale", bundle: bundle), locale: locale, duration(age, locale: locale))
    }

    /// An age in whole minutes, at most two units: "2 hours, 48 minutes", "3 days, 1 hour".
    public static func duration(_ age: TimeInterval, locale: Locale = .current) -> String {
        let minutes = Int64(max(0, age) / 60)
        return Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 2).locale(locale))
    }
}
