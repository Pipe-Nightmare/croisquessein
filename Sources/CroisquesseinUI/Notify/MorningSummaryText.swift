import CroisquesseinKit
import Foundation

/// The same notification copy is used by native delivery and the headless export, and since S-161
/// by Overview, which draws the same lines with each one's list.
public enum MorningSummaryText {
    /// One line of the summary, in the notification's order (S-161).
    public enum Line: Equatable, Sendable {
        /// Nothing was recorded in the period.
        case quiet
        /// How many items landed, then each of them.
        case landed(Int)
        case landedItem(MorningSummary.Item)
        /// How many items were parked, then each with its reason.
        case parked(Int)
        case parkedItem(MorningSummary.ParkedItem)
        /// How many requests the Inbox holds.
        case inbox(Int)
        /// An account cooling at the cutoff, and when it can resume.
        case reset(Provider, Date)
        /// An account's tokens over the period.
        case tokens(Provider, Int)
    }

    public static func body(_ summary: MorningSummary, timeZone: TimeZone = .current) -> String {
        body(summary, bundle: .module, timeZone: timeZone)
    }

    static func body(
        _ summary: MorningSummary, bundle: Bundle,
        locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        lines(summary).map { text($0, bundle: bundle, locale: locale, timeZone: timeZone) }.joined(separator: "\n")
    }

    /// The summary's lines, in the order the notification gives them.
    public static func lines(_ summary: MorningSummary) -> [Line] {
        var lines: [Line] = []
        if !summary.hadActivity { lines.append(.quiet) }
        lines.append(.landed(summary.landed.count))
        lines.append(contentsOf: summary.landed.map(Line.landedItem))
        lines.append(.parked(summary.parked.count))
        lines.append(contentsOf: summary.parked.map(Line.parkedItem))
        lines.append(.inbox(summary.inboxCount))
        for account in Provider.allCases {
            if let reset = summary.coolingUntil[account] { lines.append(.reset(account, reset)) }
            lines.append(.tokens(account, summary.tokens[account, default: 0]))
        }
        return lines
    }

    /// One line's words, as the notification shows them.
    public static func text(
        _ line: Line, bundle: Bundle? = nil, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        let bundle = bundle ?? .module
        func copy(_ key: String, _ arguments: CVarArg...) -> String {
            String(format: NotifyStrings.string(key, bundle: bundle), locale: locale, arguments: arguments)
        }
        switch line {
        case .quiet: return copy("notify.body.morningSummary")
        case .landed(let count): return copy("notify.summary.landed", count)
        case .landedItem(let item): return name(item)
        case .parked(let count): return copy("notify.summary.parked", count)
        case .parkedItem(let parked): return copy("notify.summary.parkReason", name(parked.item), parked.reason)
        case .inbox(let count): return copy("notify.summary.inbox", count)
        case let .reset(account, at):
            let format = DateFormatter()
            format.locale = locale
            format.timeZone = timeZone
            format.dateStyle = .medium
            format.timeStyle = .short
            return copy("notify.summary.reset", account.displayName, format.string(from: at))
        case let .tokens(account, count): return copy("notify.summary.tokens", count, account.displayName)
        }
    }

    static func name(_ item: MorningSummary.Item) -> String {
        item.repository.map { "\($0)/\(item.id)" } ?? item.id
    }
}
