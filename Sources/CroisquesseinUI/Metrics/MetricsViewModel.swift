import CroisquesseinKit
import Foundation

/// What the Metrics view asks of the engine. The window passes this in; a capture and a
/// window with no background service pass none, and the Mark landed button is drawn in
/// captures as the window stands with an engine behind it (D-35).
public protocol MetricsActions: Sendable {
    /// Marks an accepted improvement as landed by the person at the Mac: S-65's `EffectCheck.markLanded(_:)`.
    @discardableResult
    func markLanded(_ fingerprint: String) async throws -> Bool
}

/// The Metrics action backed directly by S-65's `EffectCheck`, which persists `landedAt` and logs the decision.
public struct MetricsEffectActions: MetricsActions {
    public let check: EffectCheck

    public init(check: EffectCheck) {
        self.check = check
    }

    @discardableResult
    public func markLanded(_ fingerprint: String) async throws -> Bool {
        try await check.markLanded(fingerprint)
    }
}

enum MetricsPeriod: Int, CaseIterable, Identifiable, Sendable {
    case week = 7
    case month = 30

    var id: Int { rawValue }
}

struct ImprovementVerdictStyle: Equatable, Sendable {
    let statusRole: StatusRole
    let symbol: String
    let wordKey: String

    var role: PaletteRole { statusRole.role }

    func word(bundle: Bundle? = nil) -> String {
        MetricsStrings.string(wordKey, bundle: bundle)
    }
}

struct MetricsViewModel {
    struct Account: Identifiable {
        let provider: Provider
        let periods: [PeriodMetrics]
        let selected: PeriodMetrics?

        var id: Provider { provider }
        var hue: PaletteRole { MetricsViewModel.hue(for: provider) }
    }

    struct ImprovementRow: Identifiable, Equatable, Sendable {
        let fingerprint: String
        let rowID: String
        let repository: String?
        let category: ImprovementCategory
        let target: String
        let verdict: ImprovementEffect.Verdict
        let verdictStyle: ImprovementVerdictStyle
        let baseline: ImprovementEffect.Sample?
        let after: ImprovementEffect.Sample?
        let canMarkLanded: Bool

        var id: String { fingerprint }
        var itemsCounted: Int? { after?.items }

        init(effect: ImprovementEffect) {
            fingerprint = effect.fingerprint
            rowID = effect.rowID
            repository = effect.repository
            category = effect.category
            target = effect.target
            verdict = effect.verdict
            verdictStyle = MetricsViewModel.verdictStyle(for: effect.verdict)
            baseline = effect.baseline
            after = effect.after
            canMarkLanded = effect.verdict == .waitingForChange
                && effect.canMarkLanded
                && effect.category != .rulesAndSkills
        }

        func categoryName(bundle: Bundle? = nil) -> String {
            MetricsStrings.category(category, bundle: bundle)
        }

        func baselineText(bundle: Bundle? = nil, locale: Locale = .current) -> String {
            guard let baseline else { return MetricsStrings.string("metrics.unavailableValue", bundle: bundle) }
            if let figures = baseline.figures, !figures.isEmpty {
                return MetricsViewModel.formatFigures(figures, for: category, bundle: bundle, locale: locale)
            }
            if baseline.items < MetricsQuery.minimumCount {
                return MetricsStrings.string("metrics.tooFew", bundle: bundle)
            }
            return MetricsStrings.string("metrics.unavailableValue", bundle: bundle)
        }

        func afterText(bundle: Bundle? = nil, locale: Locale = .current) -> String {
            switch verdict {
            case .waitingForChange:
                return MetricsStrings.string("metrics.improvements.verdict.waitingForChange", bundle: bundle)
            case .tooFewItems:
                return MetricsStrings.string("metrics.tooFew", bundle: bundle)
            case .moved, .notMoved, .wrongWay:
                guard let figures = after?.figures, !figures.isEmpty else {
                    return MetricsStrings.string("metrics.unavailableValue", bundle: bundle)
                }
                return MetricsViewModel.formatFigures(figures, for: category, bundle: bundle, locale: locale)
            }
        }

        func itemsCountedText(bundle: Bundle? = nil, locale: Locale = .current) -> String? {
            guard let items = itemsCounted else { return nil }
            return MetricsStrings.count("metrics.improvements.items", items, bundle: bundle, locale: locale)
        }

        @discardableResult
        func markLanded(using actions: any MetricsActions) async throws -> Bool {
            guard canMarkLanded else { return false }
            return try await actions.markLanded(fingerprint)
        }
    }

    let accounts: [Account]
    let improvements: [ImprovementRow]

    init(metrics: MetricsState, period: MetricsPeriod, improvements: ImprovementState? = nil) {
        accounts = Provider.allCases.map { provider in
            let account = metrics.account(provider)
            let periods = MetricsPeriod.allCases.compactMap { account?.period(days: $0.rawValue) }
            return Account(provider: provider, periods: periods, selected: account?.period(days: period.rawValue))
        }
        self.improvements = (improvements?.checks ?? []).map(ImprovementRow.init(effect:))
    }

    static func hue(for provider: Provider) -> PaletteRole {
        switch provider {
        case .claudeCode: Palette.accountClaudeCode
        case .codex: Palette.accountCodex
        }
    }

    static func verdictStyle(for verdict: ImprovementEffect.Verdict) -> ImprovementVerdictStyle {
        switch verdict {
        case .moved:
            ImprovementVerdictStyle(
                statusRole: .landed, symbol: StatusRole.landed.symbol,
                wordKey: "metrics.improvements.verdict.moved")
        case .notMoved:
            ImprovementVerdictStyle(
                statusRole: .attention, symbol: "equal.circle.fill",
                wordKey: "metrics.improvements.verdict.notMoved")
        case .wrongWay:
            ImprovementVerdictStyle(
                statusRole: .failed, symbol: StatusRole.failed.symbol,
                wordKey: "metrics.improvements.verdict.wrongWay")
        case .tooFewItems:
            ImprovementVerdictStyle(
                statusRole: .running, symbol: "info.circle.fill",
                wordKey: "metrics.improvements.verdict.tooFewItems")
        case .waitingForChange:
            ImprovementVerdictStyle(
                statusRole: .waiting, symbol: StatusRole.waiting.symbol,
                wordKey: "metrics.improvements.verdict.waitingForChange")
        }
    }

    static func formatFigures(
        _ figures: [Double], for category: ImprovementCategory, bundle: Bundle? = nil, locale: Locale = .current
    ) -> String {
        guard !figures.isEmpty else { return MetricsStrings.string("metrics.unavailableValue", bundle: bundle) }
        switch category {
        case .tokens, .codeHealth:
            return figures
                .map { Int($0.rounded()).formatted(.number.locale(locale)) }
                .joined(separator: " / ")
        case .brief, .rulesAndSkills, .tooling, .dispatch:
            return figures
                .map {
                    let rounded = ($0 * 100).rounded() / 100
                    return rounded.formatted(.percent.precision(.fractionLength(0)).locale(locale))
                }
                .joined(separator: " / ")
        case .testsAndBuilds:
            return figures
                .map { MetricsStrings.duration($0, locale: locale) }
                .joined(separator: " / ")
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

    static func category(_ category: ImprovementCategory, bundle: Bundle? = nil) -> String {
        string("metrics.improvements.category.\(category.rawValue)", bundle: bundle)
    }

    static func rate(_ ratio: MetricsRatio?, tooFewItems: Bool = false, locale: Locale = .current) -> String {
        if tooFewItems { return string("metrics.tooFew") }
        guard let rate = ratio?.rate else { return string("metrics.unavailable") }
        let rounded = (rate * 100).rounded() / 100
        return rounded.formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    static func duration(_ seconds: TimeInterval, locale: Locale = .current) -> String {
        let whole = Int64(max(0, seconds).rounded())
        return Duration.seconds(whole).formatted(
            .units(allowed: [.days, .hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2)
                .locale(locale))
    }

    static func commit(_ commit: String) -> String {
        commit == MetricsQuery.commitName(nil) ? string("metrics.noCommit") : commit
    }
}
