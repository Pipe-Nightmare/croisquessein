import Charts
import CroisquesseinKit
import SwiftUI

private struct MetricsActionsKey: EnvironmentKey {
    static let defaultValue: (any MetricsActions)? = nil
}

public extension EnvironmentValues {
    /// What the Metrics view's Mark landed button calls. Nil until the window passes the
    /// engine's actions; in captures the button is drawn as the window stands with an engine behind it.
    var metricsActions: (any MetricsActions)? {
        get { self[MetricsActionsKey.self] }
        set { self[MetricsActionsKey.self] = newValue }
    }
}

/// Account totals over both windows, with the selected window's details, commit split, and
/// accepted improvements checked against their baselines.
///
/// Since S-160 every figure leads to its evidence: selecting an account's bar shows what is behind
/// it and opens that account's events in Activity, a commit opens its comparison with the
/// configuration before it, and an improvement opens its filed item's events. Activity's Back
/// returns to the same period and selection, which the window's `Navigation` keeps. Worker-stage
/// accounting sits apart from the account totals. A capture draws `\.captureMetrics` instead.
struct MetricsView: View {
    let snapshot: CroisquesseinSnapshot
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.metricsActions) private var actions
    @Environment(\.navigation) private var navigation
    @Environment(\.captureMetrics) private var captureMetrics
    /// The place chosen outside a window; nil until anything is.
    @State private var local: MetricsPlace?

    private var place: MetricsPlace { navigation?.metricsPlace ?? local ?? captureMetrics ?? MetricsPlace() }

    private func move(to next: MetricsPlace) {
        if let navigation { navigation.metricsPlace = next } else { local = next }
    }

    private func open(_ evidence: MetricsEvidence, at place: MetricsPlace) {
        MetricsViewModel.open(evidence, at: place, in: navigation)
    }

    var body: some View {
        let model = MetricsViewModel(snapshot: snapshot, place: place)
        let content = VStack(alignment: .leading, spacing: 18) {
            // S-186: the title at the top of the row, so the taller period picker does not push it
            // below where every other destination puts it.
            HStack(alignment: .top) {
                Text(MetricsStrings.string("metrics.title"))
                    .typeStyle(.title)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                periodPicker(model.place)
            }
            Text(MetricsStrings.text("workspace.metrics.totals"))
                .typeStyle(.detail)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: Surfaces.gap) {
                ForEach(model.accounts) { account in
                    VStack(alignment: .leading, spacing: 18) {
                        MetricsAccountCard(
                            account: account, maximum: maximum(model),
                            focusedDays: model.focusedAccount == account.provider ? model.place.days : nil,
                            trace: model.traces[account.provider], interactive: navigation != nil,
                            select: { days in
                                move(to: MetricsViewModel.select(account.provider, days: days, in: model.place))
                            },
                            follow: { trace in open(trace.evidence, at: trace.place) })
                        if model.focusedAccount == account.provider, let selected = account.selected,
                           let evidence = model.evidence[account.provider] {
                            MetricsEvidencePanel(account: account.provider, period: selected, evidence: evidence,
                                                 trace: model.traces[account.provider],
                                                 interactive: navigation != nil) {
                                open(evidence, at: model.place)
                            }
                        }
                        if let selected = account.selected, !selected.commits.isEmpty {
                            commitSplit(account.provider, selected.commits, model: model)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            if let comparison = model.comparison {
                MetricsComparisonPanel(comparison: comparison, interactive: navigation != nil) {
                    move(to: MetricsPlace(days: model.place.days))
                } open: {
                    open(comparison.evidence, at: model.place)
                }
            }
            MetricsStagesSection(stages: model.stages)
            if !model.improvements.isEmpty {
                MetricsImprovementsSection(rows: model.improvements, actions: actions, canOpen: navigation != nil) {
                    open($0, at: model.place)
                }
            }
        }
        .padding(PageLayout.margin)
        Group {
            if drawsForCapture {
                // Taller than the window: keep the top in view and cut the rest, as a scroll would.
                content.frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
            } else {
                ScrollView { content }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
    }

    private func maximum(_ model: MetricsViewModel) -> Int {
        max(1, model.accounts.flatMap(\.periods).map(\.figures.completedItems).max() ?? 0)
    }

    private func periodPicker(_ place: MetricsPlace) -> some View {
        HStack(spacing: 4) {
            ForEach(MetricsPeriod.allCases) { option in
                let chosen = place.days == option.rawValue
                Button {
                    move(to: MetricsViewModel.choose(option, in: place))
                } label: {
                    Text(MetricsStrings.count("metrics.days", option.rawValue))
                        .typeStyle(.body)
                        .fontWeight(chosen ? .semibold : .regular)
                        .foregroundStyle(Palette.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background {
                            if chosen { Capsule().fill(Palette.raised) }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(MetricsStrings.period(option.rawValue))
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Palette.surface, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(MetricsStrings.string("metrics.period"))
    }

    private func commitSplit(_ provider: Provider, _ commits: [CommitMetrics], model: MetricsViewModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(MetricsStrings.string("metrics.byCommit"))
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
            ForEach(commits, id: \.commit) { commit in
                let comparing = model.place.focus == .commit(provider, commit.commit)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: MetricsStrings.commit(commit.commit))
                            .typeStyle(.detail)
                            .foregroundStyle(Palette.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(MetricsStrings.commit(commit.commit))
                        Spacer(minLength: 8)
                        Button {
                            move(to: MetricsViewModel.compare(provider, commit.commit, in: model.place))
                        } label: {
                            Label(MetricsStrings.text("workspace.metrics.compare"),
                                  systemImage: "arrow.left.arrow.right")
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .fixedSize()
                        .accessibilityAddTraits(comparing ? .isSelected : [])
                    }
                    MetricsDetails(figures: commit.figures)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .surface(comparing ? .raised : .surface, padding: 12)
            }
        }
        .typeStyle(.body)
    }
}

/// What is behind a selected bar (S-160): the account, its period and figure, and its events in
/// Activity in that period (S-180), or why there are none: no session ended, or Activity holds none.
private struct MetricsEvidencePanel: View {
    let account: Provider
    let period: PeriodMetrics
    let evidence: MetricsEvidence
    let trace: MetricsViewModel.Trace?
    let interactive: Bool
    let open: () -> Void
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(MetricsStrings.text("workspace.metrics.evidence.title"))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: MetricsStrings.period(period.days, locale: locale) + " · "
                 + MetricsStrings.completed(period.figures.completedItems, locale: locale))
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
            if evidence.isAvailable {
                Text(MetricsTraceStrings.scope(account, days: period.days, locale: locale))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: open) {
                    Label(MetricsStrings.openEvidence(evidence.events, locale: locale), systemImage: "list.bullet.rectangle")
                }
                .buttonStyle(MetricsActionButtonStyle())
                .disabled(!interactive && !drawsForCapture)
                .accessibilityHint(MetricsTraceStrings.hint(account, days: period.days, locale: locale))
            } else {
                // S-180: zero observations and evidence Activity does not hold read differently.
                Label(trace.map { MetricsTraceStrings.trace($0, locale: locale) }
                      ?? MetricsStrings.text("workspace.metrics.evidence.none"), systemImage: "info.circle")
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.raised, padding: 12)
        .accessibilityElement(children: .contain)
    }
}

/// One commit's figures beside the configuration used before it in the same account and period
/// (S-160), or that there was none, with Close and the account's events in Activity.
private struct MetricsComparisonPanel: View {
    let comparison: MetricsViewModel.Comparison
    let interactive: Bool
    let close: () -> Void
    let open: () -> Void
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle().fill(MetricsViewModel.hue(for: comparison.account)).frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                Text(verbatim: comparison.account.displayName + " · " + MetricsStrings.period(comparison.days, locale: locale))
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                Spacer(minLength: 12)
                Button(action: close) {
                    Label(MetricsStrings.text("workspace.metrics.comparison.close"), systemImage: "xmark.circle")
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            }
            if let previous = comparison.previous {
                Text(verbatim: MetricsStrings.comparisonTitle(comparison.current.commit, previous.commit))
                    .typeStyle(.title)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .top, spacing: Surfaces.gap) {
                    column(comparison.current, heading: MetricsStrings.commit(comparison.current.commit))
                    column(previous, heading: MetricsStrings.text("workspace.metrics.comparison.before"))
                }
            } else {
                Text(verbatim: MetricsStrings.commit(comparison.current.commit))
                    .typeStyle(.title)
                    .accessibilityAddTraits(.isHeader)
                Label(MetricsStrings.text("workspace.metrics.comparison.first"), systemImage: "info.circle")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                column(comparison.current, heading: MetricsStrings.commit(comparison.current.commit))
            }
            if comparison.evidence.isAvailable {
                Button(action: open) {
                    Label(MetricsStrings.openEvidence(comparison.evidence.events, locale: locale),
                          systemImage: "list.bullet.rectangle")
                }
                .buttonStyle(MetricsActionButtonStyle())
                .disabled(!interactive && !drawsForCapture)
            }
        }
        .foregroundStyle(Palette.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
        .accessibilityElement(children: .contain)
    }

    private func column(_ commit: CommitMetrics, heading: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: heading)
                .typeStyle(.detail)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            MetricsDetails(figures: commit.figures)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.raised, padding: 12)
    }
}

/// The period's worker-stage accounting (S-160), apart from the account totals: delivered,
/// unresolved, failed and unknown items, each cohort's attempts and cost, and the models attempts
/// ran on. A cost no attempt reported reads as unknown, never zero.
private struct MetricsStagesSection: View {
    let stages: MetricsViewModel.WorkerStages
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(MetricsStrings.text("workspace.metrics.stages.title"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(MetricsStrings.text("workspace.metrics.stages.detail"))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
            if stages.isEmpty {
                Label(MetricsStrings.text("workspace.metrics.stages.empty"), systemImage: "info.circle")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            } else {
                if let outcomes = stages.outcomes {
                    HStack(alignment: .firstTextBaseline, spacing: 24) {
                        cell("workspace.metrics.stages.delivered", outcomes.delivered)
                        cell("workspace.metrics.stages.pending", outcomes.pending)
                        cell("workspace.metrics.stages.failed", outcomes.failed)
                        cell("workspace.metrics.stages.unknownOutcome", outcomes.unknown)
                    }
                }
                ForEach(Array(stages.cohorts.enumerated()), id: \.offset) { _, cohort in
                    cohortRow(cohort)
                }
                if !stages.models.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(MetricsStrings.text("workspace.metrics.stages.models"))
                            .typeStyle(.detail)
                            .fontWeight(.semibold)
                            .foregroundStyle(Palette.textSecondary)
                        ForEach(Array(stages.models.enumerated()), id: \.offset) { _, share in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(verbatim: MetricsStrings.model(share.model))
                                    .typeStyle(.detail)
                                    .foregroundStyle(Palette.textPrimary)
                                Spacer(minLength: 12)
                                Text(verbatim: MetricsStrings.attempts(share.executions, locale: locale))
                                Text(verbatim: MetricsStrings.cost(share.observedTokens, complete: share.complete,
                                                                   locale: locale))
                                    .monospacedDigit()
                            }
                            .typeStyle(.body)
                            .foregroundStyle(Palette.textPrimary)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .surface(.surface, padding: 12)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cell(_ key: String, _ count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(MetricsStrings.text(key))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
            Text(count, format: .number.locale(locale))
                .typeStyle(.body)
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(Palette.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }

    private func cohortRow(_ cohort: WorkerCosts.Cohort) -> some View {
        let role = MetricsStrings.statusRole(cohort.status)
        return HStack(spacing: 0) {
            Rectangle().fill(role.role).frame(width: 5).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Label(MetricsStrings.status(cohort.status), systemImage: role.symbol)
                    .fontWeight(.semibold)
                    .foregroundStyle(role.role)
                Text(verbatim: MetricsStrings.tier(cohort.startingTier))
                    .foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 12)
                Text(verbatim: MetricsStrings.items(cohort.total.items, locale: locale))
                Text(verbatim: MetricsStrings.attempts(cohort.total.executions, locale: locale))
                Text(verbatim: MetricsStrings.cost(
                    cohort.total.observedTokens, complete: cohort.total.completeExecutions == cohort.total.executions,
                    locale: locale))
                    .monospacedDigit()
                if let landing = MetricsStrings.perLanding(cohort.tokensPerLanding, locale: locale) {
                    Text(verbatim: landing)
                        .monospacedDigit()
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .typeStyle(.body)
            .foregroundStyle(Palette.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .accessibilityElement(children: .combine)
    }
}

private struct MetricsImprovementsSection: View {
    let rows: [MetricsViewModel.ImprovementRow]
    let actions: (any MetricsActions)?
    let canOpen: Bool
    let open: (MetricsEvidence) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(MetricsStrings.string("metrics.improvements.title"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(rows) { row in
                    MetricsImprovementRowView(row: row, actions: actions, canOpen: canOpen, open: open)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MetricsImprovementRowView: View {
    let row: MetricsViewModel.ImprovementRow
    let actions: (any MetricsActions)?
    let canOpen: Bool
    let open: (MetricsEvidence) -> Void
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.locale) private var locale
    @State private var running = false
    @State private var marked = false
    @State private var error: String?

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(row.verdictStyle.role)
                .frame(width: 5)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(row.categoryName())
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                    Text(verbatim: row.target)
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(verbatim: row.rowID)
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                    Spacer(minLength: 12)
                    Label(row.verdictStyle.word(), systemImage: row.verdictStyle.symbol)
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(row.verdictStyle.role)
                }
                HStack(alignment: .firstTextBaseline, spacing: 24) {
                    metricCell("metrics.improvements.baseline", value: row.baselineText(locale: locale))
                    metricCell("metrics.improvements.after", value: row.afterText(locale: locale))
                    metricCell(
                        "metrics.improvements.itemsCounted",
                        value: row.itemsCountedText(locale: locale) ?? "—")
                    Spacer(minLength: 12)
                    if let evidence = row.evidence {
                        // S-160: the filed item's events in Activity, or why there are none.
                        Button {
                            open(evidence)
                        } label: {
                            Label(MetricsStrings.text("workspace.metrics.improvements.evidence"),
                                  systemImage: "list.bullet.rectangle")
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .fixedSize()
                        .disabled(!evidence.isAvailable || (!canOpen && !drawsForCapture))
                        .opacity(evidence.isAvailable ? 1 : 0.45)
                        .help(evidence.isAvailable ? "" : MetricsStrings.noEvidence(row.rowID))
                        .accessibilityHint(evidence.isAvailable ? "" : MetricsStrings.noEvidence(row.rowID))
                    }
                    if row.canMarkLanded {
                        if marked {
                            Label(
                                MetricsStrings.string("metrics.improvements.markedLanded"),
                                systemImage: StatusRole.landed.symbol)
                                .typeStyle(.detail)
                                .fontWeight(.semibold)
                                .foregroundStyle(StatusRole.landed.role)
                        } else {
                            Button(MetricsStrings.string("metrics.improvements.markLanded")) {
                                markLanded()
                            }
                            .buttonStyle(MetricsActionButtonStyle())
                            .disabled((actions == nil && !drawsForCapture) || running)
                        }
                    }
                }
                if let error {
                    Label(error, systemImage: StatusRole.failed.symbol)
                        .typeStyle(.detail)
                        .foregroundStyle(StatusRole.failed.role)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .accessibilityElement(children: .contain)
    }

    private func metricCell(_ key: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(MetricsStrings.string(key))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
            Text(value)
                .typeStyle(.body)
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(Palette.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }

    private func markLanded() {
        guard let actions, !running else { return }
        running = true
        error = nil
        Task {
            defer { running = false }
            do {
                if try await row.markLanded(using: actions) {
                    marked = true
                }
            } catch {
                self.error = String(describing: error)
            }
        }
    }
}

/// SwiftUI draws the same capsule button in the live window and headless captures.
private struct MetricsActionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .typeStyle(.body)
            .fontWeight(.semibold)
            .foregroundStyle(Palette.ground)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Palette.account5, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
    }
}

private struct MetricsAccountCard: View {
    let account: MetricsViewModel.Account
    let maximum: Int
    /// The period whose bar is selected, or nil (S-160).
    var focusedDays: Int?
    /// The total traced to its sessions in the chosen period (S-180), or nil without figures.
    var trace: MetricsViewModel.Trace?
    /// Whether the trace's link can open Activity: only in a window.
    var interactive = false
    /// Selects the bar of the period of so many days (S-160).
    var select: (Int) -> Void = { _ in }
    /// Opens the trace's evidence in Activity (S-180).
    var follow: (MetricsViewModel.Trace) -> Void = { _ in }
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Circle().fill(account.hue).frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                Text(verbatim: account.provider.displayName)
                    .typeStyle(.title)
            }
            if let selected = account.selected {
                // S-180: the total, and beside it its contributing sessions or why there are none;
                // under it where the card is too narrow for both on one line.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        total(selected)
                        Spacer(minLength: 12)
                        traceLink
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        total(selected)
                        traceLink
                    }
                }
            } else {
                Text(MetricsStrings.string("metrics.noData"))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            if !account.periods.isEmpty { chart }
            if let selected = account.selected { MetricsDetails(figures: selected.figures) }
        }
        .foregroundStyle(Palette.textPrimary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
    }

    private func total(_ selected: PeriodMetrics) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(selected.figures.completedItems, format: .number.locale(locale))
                .typeStyle(.numeral)
                .accessibilityHidden(true)
            Text(MetricsStrings.string("metrics.completed"))
                .accessibilityLabel(Text(
                    MetricsStrings.count("metrics.itemsCompleted", selected.figures.completedItems)))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
        }
        .fixedSize()
        .probedFrame("metrics.total.\(account.provider.rawValue)")
    }

    /// The link to the total's contributing sessions or its events in Activity, or, where there is
    /// nothing to open, why: zero observations or evidence Activity does not hold (S-180).
    @ViewBuilder private var traceLink: some View {
        if let trace {
            traceContent(trace).probedFrame("metrics.trace.\(trace.account.rawValue)")
        }
    }

    @ViewBuilder private func traceContent(_ trace: MetricsViewModel.Trace) -> some View {
        switch trace.state {
        case .sessions, .activity:
            Button { follow(trace) } label: {
                Label(MetricsTraceStrings.trace(trace, locale: locale), systemImage: "list.bullet.rectangle")
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .fixedSize()
            .disabled(!interactive && !drawsForCapture)
            .help(MetricsTraceStrings.hint(trace.account, days: trace.days, locale: locale))
            .accessibilityHint(MetricsTraceStrings.hint(trace.account, days: trace.days, locale: locale))
        case .none, .unrecorded:
            Label(MetricsTraceStrings.trace(trace, locale: locale), systemImage: "info.circle")
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var chart: some View {
        Chart(account.periods, id: \.days) { period in
            let label = MetricsStrings.count("metrics.days", period.days)
            let dimmed = focusedDays.map { $0 != period.days } ?? false
            BarMark(
                x: .value(MetricsStrings.text("workspace.metrics.axis.completed"), Double(period.figures.completedItems)),
                y: .value(MetricsStrings.text("workspace.metrics.axis.period"), label),
                height: .fixed(10))
            .foregroundStyle(account.hue)
            .opacity(dimmed ? 0.35 : 1)
            .cornerRadius(3)
            .annotation(position: .trailing, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                Text(period.figures.completedItems, format: .number.locale(locale))
                    .typeStyle(.body)
                    .fontWeight(focusedDays == period.days ? .semibold : .regular)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.leading, 5)
            }
            .accessibilityLabel(Text(MetricsStrings.period(period.days, locale: locale)))
            .accessibilityValue(Text(MetricsStrings.completed(period.figures.completedItems, locale: locale)))
        }
        .chartXScale(domain: 0...Double(maximum) * 1.15 + 1)
        .chartXAxis(.hidden)
        .chartYAxis {
            // S-180: labels in their own column beside the plot, so a zero bar's count never sits on one.
            AxisMarks(preset: .extended, position: .leading) { _ in
                AxisValueLabel(horizontalSpacing: 8).foregroundStyle(Palette.textSecondary)
            }
        }
        .chartOverlay { proxy in
            // S-160: a click or tap on a bar's row selects it, and so the figure's evidence.
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { location in
                        guard let frame = proxy.plotFrame else { return }
                        let y = location.y - geometry[frame].origin.y
                        guard let label: String = proxy.value(atY: y),
                              let period = account.periods.first(where: {
                                  MetricsStrings.count("metrics.days", $0.days) == label
                              }) else { return }
                        select(period.days)
                    }
            }
        }
        .accessibilityActions {
            ForEach(account.periods, id: \.days) { period in
                Button(MetricsStrings.inspect(MetricsStrings.period(period.days, locale: locale))) {
                    select(period.days)
                }
            }
        }
        .frame(height: 50)
    }
}

private struct MetricsDetails: View {
    let figures: MetricsFigures
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            figure("metrics.completedByTier", (1...3).map { figures.completed(tier: $0).formatted(.number.locale(locale)) }
                .joined(separator: " / "))
            if figures.tooFewItems {
                Label(MetricsStrings.string("metrics.tooFew"), systemImage: "info.circle")
                    .foregroundStyle(Palette.textSecondary)
            } else {
                rate("metrics.firstAttempt", figures.firstAttempt)
                rate("metrics.escalation", figures.escalation)
                rate("metrics.handoff", figures.handoff)
                figure("metrics.tokensPerItem", figures.tokensPerCompletedItem?.formatted(.number.locale(locale))
                    ?? MetricsStrings.string("metrics.unavailableValue"))
            }
            figure("metrics.cooldown", BoardStrings.duration(TimeInterval(figures.cooldownSeconds), locale: locale))
            figure("metrics.runawayStops", figures.runawayStops.formatted(.number.locale(locale)))
        }
        .typeStyle(.body)
        .foregroundStyle(Palette.textPrimary)
    }

    /// The rate beside the observations it counts (S-180), or that there were none to count.
    private func rate(_ key: String, _ ratio: MetricsRatio) -> some View {
        let observed = MetricsTraceStrings.observed(ratio, locale: locale)
        return figure(key, ratio.of > 0 ? MetricsStrings.rate(ratio, locale: locale) + " · " + observed : observed)
    }

    private func figure(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(MetricsStrings.string(key))
                .foregroundStyle(Palette.textSecondary)
            Spacer(minLength: 12)
            Text(value)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}
