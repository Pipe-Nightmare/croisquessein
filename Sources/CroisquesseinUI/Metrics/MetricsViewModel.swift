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
        /// The filed item's events in Activity (S-160); nil until a snapshot's log is read.
        var evidence: MetricsEvidence?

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

    /// One account's figures under one configuration commit beside the commit used before it in the
    /// same period (S-160), with the account's events in Activity.
    struct Comparison: Equatable, Sendable {
        let account: Provider
        let days: Int
        let current: CommitMetrics
        /// Nil when no earlier configuration ran in the period: nothing to compare with.
        let previous: CommitMetrics?
        let evidence: MetricsEvidence
    }

    /// The period's worker-stage accounting (S-160), counted per attempt from worker records and
    /// kept apart from the account totals, which count sessions.
    struct WorkerStages: Equatable, Sendable {
        let days: Int
        /// By final status and starting tier: landed, unresolved, failed and parked work alike.
        let cohorts: [WorkerCosts.Cohort]
        /// The models attempts actually ran on, as their usage recorded them.
        let models: [WorkerCosts.ModelShare]
        /// Delivered, unresolved, failed and unknown items; nil when not worked out.
        let outcomes: ItemPeriod?

        var isEmpty: Bool { cohorts.isEmpty && outcomes == nil }
    }

    /// One account's total in the chosen period traced to what contributed to it (S-180): how many of
    /// its sessions ended in the period, and its events in Activity in that same period.
    struct Trace: Equatable, Sendable {
        /// What the link beside a total offers.
        enum State: Equatable, Sendable {
            /// The total's contributing sessions, in Activity.
            case sessions
            /// No session ended, but Activity holds the account's events in the period.
            case activity
            /// Zero observations: no session ended in the period, and nothing happened in it.
            case none
            /// Sessions ended in the period, yet Activity holds no event of them: unavailable evidence.
            case unrecorded
        }

        let account: Provider
        let days: Int
        /// The account's sessions that ended in the period, as the figures count them.
        let sessions: Int
        let evidence: MetricsEvidence

        var state: State {
            switch (sessions > 0, evidence.isAvailable) {
            case (true, true): .sessions
            case (false, true): .activity
            case (false, false): .none
            case (true, false): .unrecorded
            }
        }

        /// The place Metrics returns to from this trace: its account's total selected in its period.
        var place: MetricsPlace { MetricsPlace(days: days, focus: .account(account)) }
    }

    let accounts: [Account]
    let improvements: [ImprovementRow]
    /// The period and figure selected (S-160).
    let place: MetricsPlace
    /// Each account's events in Activity in the chosen period, in `Provider.allCases` order (S-160;
    /// S-180 scoped them to the period).
    let evidence: [Provider: MetricsEvidence]
    /// Each account's total in the chosen period traced to its sessions (S-180); none for an account
    /// without figures for the period.
    let traces: [Provider: Trace]
    /// The open configuration comparison, if a commit is selected (S-160).
    let comparison: Comparison?
    let stages: WorkerStages

    init(metrics: MetricsState, period: MetricsPeriod, improvements: ImprovementState? = nil) {
        self.init(metrics: metrics, place: MetricsPlace(days: period.rawValue), improvements: improvements, events: [],
                  now: Date())
    }

    /// Metrics at `place`, each figure linked to the snapshot's Activity (S-160) in the period ending at
    /// the moment the snapshot describes (S-180).
    init(snapshot: CroisquesseinSnapshot, place: MetricsPlace) {
        self.init(metrics: snapshot.metrics, place: place, improvements: snapshot.improvements,
                  events: ActivityModel(snapshot: snapshot).events, now: snapshot.now ?? Date())
    }

    /// `now` is the moment the figures were worked out, where each period ends.
    init(metrics: MetricsState, place: MetricsPlace, improvements: ImprovementState?, events: [ActivityModel.Event],
         now: Date) {
        let period = MetricsPeriod(rawValue: place.days) ?? .month
        let window = ActivityPeriod(days: period.rawValue, end: now)
        let accounts = Provider.allCases.map { provider in
            let account = metrics.account(provider)
            let periods = MetricsPeriod.allCases.compactMap { account?.period(days: $0.rawValue) }
            return Account(provider: provider, periods: periods, selected: account?.period(days: period.rawValue))
        }
        self.accounts = accounts
        var evidence: [Provider: MetricsEvidence] = [:]
        var traces: [Provider: Trace] = [:]
        for provider in Provider.allCases {
            let scoped = MetricsEvidence(filter: DecisionLogFilter(account: provider, period: window), in: events)
            evidence[provider] = scoped
            if let selected = accounts.first(where: { $0.provider == provider })?.selected {
                traces[provider] = Trace(account: provider, days: period.rawValue, sessions: selected.figures.sessions,
                                         evidence: scoped)
            }
        }
        self.evidence = evidence
        self.traces = traces
        self.improvements = (improvements?.checks ?? []).map { effect in
            var row = ImprovementRow(effect: effect)
            row.evidence = MetricsEvidence.improvement(row, in: events)
            return row
        }
        var comparison: Comparison?
        if case .commit(let provider, let commit) = place.focus,
           let selected = accounts.first(where: { $0.provider == provider })?.selected,
           let current = selected.commits.first(where: { $0.commit == commit }) {
            comparison = Comparison(
                account: provider, days: selected.days, current: current, previous: selected.commit(before: commit),
                evidence: evidence[provider]
                    ?? MetricsEvidence(filter: DecisionLogFilter(account: provider, period: window), in: []))
        }
        self.comparison = comparison
        // A selected commit no longer shown in the period reads as nothing selected.
        if case .commit = place.focus, comparison == nil {
            self.place = MetricsPlace(days: period.rawValue)
        } else {
            self.place = MetricsPlace(days: period.rawValue, focus: place.focus)
        }
        let costs = metrics.workerCosts(days: period.rawValue)
        stages = WorkerStages(days: period.rawValue, cohorts: costs?.cohorts ?? [], models: costs?.models ?? [],
                              outcomes: metrics.itemPeriod(days: period.rawValue))
    }

    /// The account whose bar is selected, if one is.
    var focusedAccount: Provider? {
        if case .account(let provider) = place.focus { provider } else { nil }
    }

    /// Selects `provider`'s bar for `days` days, switching to that period: the selection opens the
    /// figure's evidence. Selecting it again clears it.
    static func select(_ provider: Provider, days: Int, in place: MetricsPlace) -> MetricsPlace {
        if place.days == days, place.focus == .account(provider) { return MetricsPlace(days: days) }
        return MetricsPlace(days: days, focus: .account(provider))
    }

    /// Opens the comparison for `commit`, or closes it when it is already open.
    static func compare(_ provider: Provider, _ commit: String, in place: MetricsPlace) -> MetricsPlace {
        let focus = MetricsFocus.commit(provider, commit)
        return MetricsPlace(days: place.days, focus: place.focus == focus ? nil : focus)
    }

    /// Switches period. A selected figure belongs to its period, so it is cleared.
    static func choose(_ period: MetricsPeriod, in place: MetricsPlace) -> MetricsPlace {
        place.days == period.rawValue ? place : MetricsPlace(days: period.rawValue)
    }

    /// Opens `evidence` in Activity, with Back to Metrics at `place`. Nothing when it holds no
    /// events or outside a window.
    @MainActor
    static func open(_ evidence: MetricsEvidence, at place: MetricsPlace, in navigation: Navigation?) {
        guard let navigation, evidence.isAvailable else { return }
        navigation.metricsPlace = place
        navigation.openActivity(evidence.filter, from: Navigation.metrics)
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

/// What one figure links to in Activity (S-160): the filters behind it, and how many of the
/// log's events they keep. With none, there is nothing to open, and the figure says so.
struct MetricsEvidence: Equatable, Sendable {
    let filter: DecisionLogFilter
    let events: Int

    var isAvailable: Bool { events > 0 }

    init(filter: DecisionLogFilter, events: Int) {
        self.filter = filter
        self.events = events
    }

    /// The events among `events`, an unfiltered Activity's, that `filter` keeps.
    init(filter: DecisionLogFilter, in events: [ActivityModel.Event]) {
        self.init(filter: filter, events: events.filter {
            filter.keeps(project: $0.project, run: $0.run, item: $0.item, account: $0.account, at: $0.at)
        }.count)
    }

    /// The item an improvement was filed as: its row ID as an Activity item, in its repository. Two
    /// projects' items both matching, with no repository to tell them apart, is no evidence.
    static func improvement(_ row: MetricsViewModel.ImprovementRow, in events: [ActivityModel.Event]) -> MetricsEvidence {
        var matches: [(project: String, item: String)] = []
        for event in events where row.repository.map({ $0 == event.project }) ?? true {
            guard event.item == row.rowID || event.item.hasSuffix("/" + row.rowID) else { continue }
            if !matches.contains(where: { $0 == (event.project, event.item) }) { matches.append((event.project, event.item)) }
        }
        guard matches.count == 1, let match = matches.first else {
            return MetricsEvidence(filter: DecisionLogFilter(project: row.repository, item: row.rowID), events: 0)
        }
        return MetricsEvidence(
            filter: DecisionLogFilter(project: match.project.isEmpty ? nil : match.project, item: match.item), in: events)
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

    // MARK: S-160, in the Workspace table

    /// Every key S-160 adds to the Workspace table, counted ones included.
    static let keys = [
        "workspace.metrics.period.days", "workspace.metrics.completed", "workspace.metrics.axis.completed",
        "workspace.metrics.axis.period", "workspace.metrics.inspect", "workspace.metrics.evidence.title",
        "workspace.metrics.evidence.open", "workspace.metrics.evidence.none", "workspace.metrics.evidence.scope",
        "workspace.metrics.back", "workspace.metrics.compare", "workspace.metrics.comparison.title",
        "workspace.metrics.comparison.before", "workspace.metrics.comparison.first", "workspace.metrics.comparison.close",
        "workspace.metrics.totals", "workspace.metrics.stages.title", "workspace.metrics.stages.detail",
        "workspace.metrics.stages.empty", "workspace.metrics.stages.status.landed",
        "workspace.metrics.stages.status.pending", "workspace.metrics.stages.status.failed",
        "workspace.metrics.stages.status.abandoned", "workspace.metrics.stages.tier.fast",
        "workspace.metrics.stages.tier.default", "workspace.metrics.stages.tier.none", "workspace.metrics.stages.items",
        "workspace.metrics.stages.attempts", "workspace.metrics.stages.tokens", "workspace.metrics.stages.tokens.partial",
        "workspace.metrics.stages.unknown", "workspace.metrics.stages.perLanding", "workspace.metrics.stages.models",
        "workspace.metrics.stages.model.none", "workspace.metrics.stages.delivered", "workspace.metrics.stages.pending",
        "workspace.metrics.stages.failed", "workspace.metrics.stages.unknownOutcome",
        "workspace.metrics.improvements.evidence", "workspace.metrics.improvements.noEvidence",
    ]

    /// The keys whose text is a plural selector, the same in every table.
    static let counted = [
        "workspace.metrics.period.days", "workspace.metrics.completed", "workspace.metrics.evidence.open",
        "workspace.metrics.stages.items", "workspace.metrics.stages.attempts",
    ]

    static func text(_ key: String, bundle: Bundle? = nil) -> String {
        WorkspaceStrings.text(key, bundle: bundle)
    }

    private static func counted(_ key: String, _ count: Int, bundle: Bundle?, locale: Locale) -> String {
        String(format: text(key, bundle: bundle), locale: locale, count)
    }

    private static func formatted(_ key: String, _ arguments: [CVarArg], bundle: Bundle?, locale: Locale) -> String {
        String(format: text(key, bundle: bundle), locale: locale, arguments: arguments)
    }

    /// "Last 7 days", "Last day": the period a figure covers.
    static func period(_ days: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        counted("workspace.metrics.period.days", days, bundle: bundle, locale: locale)
    }

    /// "No items completed", "1 item completed", "4 items completed".
    static func completed(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        counted("workspace.metrics.completed", count, bundle: bundle, locale: locale)
    }

    /// "Open 5 events in Activity"; "No events in Activity" when there are none.
    static func openEvidence(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        counted("workspace.metrics.evidence.open", count, bundle: bundle, locale: locale)
    }

    /// "Inspect Last 7 days": the spoken action that selects a bar.
    static func inspect(_ period: String, bundle: Bundle? = nil) -> String {
        formatted("workspace.metrics.inspect", [period], bundle: bundle, locale: .current)
    }

    /// Why Activity shows more than the period: it has no date filter, so the account's whole history.
    static func evidenceScope(_ account: Provider, bundle: Bundle? = nil) -> String {
        formatted("workspace.metrics.evidence.scope", [account.displayName], bundle: bundle, locale: .current)
    }

    /// "Back to Metrics": Activity's way back to the figure that opened it.
    static func back(to origin: String, bundle: Bundle? = nil) -> String {
        let title = origin == Navigation.metrics ? string("metrics.title", bundle: bundle) : origin
        return formatted("workspace.metrics.back", [title], bundle: bundle, locale: .current)
    }

    /// "abc1234 against 9f8e7d6".
    static func comparisonTitle(_ current: String, _ previous: String, bundle: Bundle? = nil) -> String {
        formatted("workspace.metrics.comparison.title", [commit(current), commit(previous)], bundle: bundle,
                  locale: .current)
    }

    static func status(_ status: WorkerCosts.Status, bundle: Bundle? = nil) -> String {
        text("workspace.metrics.stages.status.\(status.rawValue)", bundle: bundle)
    }

    static func statusRole(_ status: WorkerCosts.Status) -> StatusRole {
        switch status {
        case .landed: .landed
        case .pending: .waiting
        case .failed: .failed
        case .abandoned: .attention
        }
    }

    /// The tier the cohort's items started at, or that none was recorded.
    static func tier(_ tier: QueueItem.WorkerTier?, bundle: Bundle? = nil) -> String {
        text("workspace.metrics.stages.tier.\(tier?.rawValue ?? "none")", bundle: bundle)
    }

    /// "No items", "1 item", "3 items".
    static func items(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        counted("workspace.metrics.stages.items", count, bundle: bundle, locale: locale)
    }

    /// "No attempts", "1 attempt", "4 attempts".
    static func attempts(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        counted("workspace.metrics.stages.attempts", count, bundle: bundle, locale: locale)
    }

    /// "12,400 tokens" when every attempt reported its usage, "At least 12,400 tokens" when some did
    /// not, and "Cost unknown" when none did: a missing cost never reads as zero.
    static func cost(_ tokens: Int?, complete: Bool, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard let tokens else { return text("workspace.metrics.stages.unknown", bundle: bundle) }
        let number = tokens.formatted(.number.locale(locale))
        return formatted(complete ? "workspace.metrics.stages.tokens" : "workspace.metrics.stages.tokens.partial",
                         [number], bundle: bundle, locale: locale)
    }

    /// "8,200 tokens per landing", or nil when it could not be worked out.
    static func perLanding(_ tokens: Double?, bundle: Bundle? = nil, locale: Locale = .current) -> String? {
        tokens.map {
            formatted("workspace.metrics.stages.perLanding", [Int($0.rounded()).formatted(.number.locale(locale))],
                      bundle: bundle, locale: locale)
        }
    }

    /// The model as its usage recorded it, or that none was recorded.
    static func model(_ model: String?, bundle: Bundle? = nil) -> String {
        model ?? text("workspace.metrics.stages.model.none", bundle: bundle)
    }

    /// Why an improvement's evidence cannot open: nothing in Activity names its filed row.
    static func noEvidence(_ rowID: String, bundle: Bundle? = nil) -> String {
        formatted("workspace.metrics.improvements.noEvidence", [rowID], bundle: bundle, locale: .current)
    }
}

/// S-180's strings, in the FOLLOWUP lane's `PolishFollowup` table: each Metrics total traced to its
/// sessions in Activity in the chosen period, and each rate beside the observations it counts.
enum MetricsTraceStrings {
    static let keys = [
        "followup.metrics.sessions", "followup.metrics.none", "followup.metrics.unrecorded", "followup.metrics.within",
        "followup.metrics.scope", "followup.metrics.hint", "followup.metrics.observed", "followup.metrics.observed.none",
        "followup.activity.filter.period",
    ]

    /// The keys whose text is a plural selector.
    static let counted = ["followup.metrics.sessions", "followup.metrics.unrecorded", "followup.metrics.within"]

    static func text(_ key: String, bundle: Bundle? = nil) -> String {
        PolishFollowupStrings.text(key, bundle: bundle)
    }

    private static func counted(_ key: String, _ count: Int, bundle: Bundle?, locale: Locale) -> String {
        String(format: text(key, bundle: bundle), locale: locale, count)
    }

    /// "View 4 contributing sessions", "View 1 contributing session".
    static func sessions(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        counted("followup.metrics.sessions", count, bundle: bundle, locale: locale)
    }

    /// "Activity holds no record of these 4 sessions."
    static func unrecorded(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        counted("followup.metrics.unrecorded", count, bundle: bundle, locale: locale)
    }

    /// "in the last 7 days": the period inside a sentence.
    static func within(_ days: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        counted("followup.metrics.within", days, bundle: bundle, locale: locale)
    }

    /// "Activity shows only Claude Code events in the last 7 days."
    static func scope(_ account: Provider, days: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("followup.metrics.scope", bundle: bundle), locale: locale, account.displayName,
               within(days, bundle: bundle, locale: locale))
    }

    /// "Opens Activity with only Claude Code events in the last 7 days.": the link's spoken hint.
    static func hint(_ account: Provider, days: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("followup.metrics.hint", bundle: bundle), locale: locale, account.displayName,
               within(days, bundle: bundle, locale: locale))
    }

    /// What the link beside a total says, or why there is none: its sessions, its events, zero
    /// observations, or evidence Activity does not hold.
    static func trace(_ trace: MetricsViewModel.Trace, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        switch trace.state {
        case .sessions: sessions(trace.sessions, bundle: bundle, locale: locale)
        case .activity: MetricsStrings.openEvidence(trace.evidence.events, bundle: bundle, locale: locale)
        case .none: text("followup.metrics.none", bundle: bundle)
        case .unrecorded: unrecorded(trace.sessions, bundle: bundle, locale: locale)
        }
    }

    /// "1 of 3" beside a rate; "No observations" when there was nothing to count.
    static func observed(_ ratio: MetricsRatio, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard ratio.of > 0 else { return text("followup.metrics.observed.none", bundle: bundle) }
        return String(format: text("followup.metrics.observed", bundle: bundle), locale: locale,
                      ratio.count.formatted(.number.locale(locale)), ratio.of.formatted(.number.locale(locale)))
    }
}
