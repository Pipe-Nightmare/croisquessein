import CroisquesseinKit
import Foundation

enum MetricsPeriod: Int, CaseIterable, Identifiable, Sendable {
    case week = 7
    case month = 30

    var id: Int { rawValue }
}

struct MetricsViewModel {
    struct Account: Identifiable {
        let provider: Provider
        let periods: [PeriodMetrics]
        let selected: PeriodMetrics?

        var id: Provider { provider }
        var hue: PaletteRole { MetricsViewModel.hue(for: provider) }
    }

    let accounts: [Account]

    init(metrics: MetricsState, period: MetricsPeriod) {
        accounts = Provider.allCases.map { provider in
            let account = metrics.account(provider)
            let periods = MetricsPeriod.allCases.compactMap { account?.period(days: $0.rawValue) }
            return Account(provider: provider, periods: periods, selected: account?.period(days: period.rawValue))
        }
    }

    static func hue(for provider: Provider) -> PaletteRole {
        switch provider {
        case .claudeCode: Palette.accountClaudeCode
        case .codex: Palette.accountCodex
        }
    }
}

enum MetricsStrings {
    static func string(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: "Metrics")
    }

    static func count(_ key: String, _ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: string(key, bundle: bundle), locale: locale, count)
    }

    static func rate(_ ratio: MetricsRatio?, tooFewItems: Bool = false, locale: Locale = .current) -> String {
        if tooFewItems { return string("metrics.tooFew") }
        guard let rate = ratio?.rate else { return string("metrics.unavailable") }
        let rounded = (rate * 100).rounded() / 100
        return rounded.formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    static func commit(_ commit: String) -> String {
        commit == MetricsQuery.commitName(nil) ? string("metrics.noCommit") : commit
    }
}
