import CroisquesseinKit
import Foundation

/// The same notification copy is used by native delivery and the headless export.
public enum MorningSummaryText {
    public static func body(_ summary: MorningSummary, timeZone: TimeZone = .current) -> String {
        body(summary, bundle: .module, timeZone: timeZone)
    }

    static func body(
        _ summary: MorningSummary, bundle: Bundle,
        locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        func copy(_ key: String, _ arguments: CVarArg...) -> String {
            String(format: NotifyStrings.string(key, bundle: bundle), locale: locale, arguments: arguments)
        }
        func name(_ item: MorningSummary.Item) -> String {
            item.repository.map { "\($0)/\(item.id)" } ?? item.id
        }
        var lines: [String] = []
        if !summary.hadActivity {
            lines.append(copy("notify.body.morningSummary"))
        }
        lines.append(copy("notify.summary.landed", summary.landed.count))
        lines.append(contentsOf: summary.landed.map(name))
        lines.append(copy("notify.summary.parked", summary.parked.count))
        lines.append(contentsOf: summary.parked.map { copy("notify.summary.parkReason", name($0.item), $0.reason) })
        lines.append(copy("notify.summary.inbox", summary.inboxCount))
        let resetFormat = DateFormatter()
        resetFormat.locale = locale
        resetFormat.timeZone = timeZone
        resetFormat.dateStyle = .medium
        resetFormat.timeStyle = .short
        for account in Provider.allCases {
            if let reset = summary.coolingUntil[account] {
                lines.append(copy("notify.summary.reset", account.displayName, resetFormat.string(from: reset)))
            }
            lines.append(copy("notify.summary.tokens", summary.tokens[account, default: 0], account.displayName))
        }
        return lines.joined(separator: "\n")
    }
}
