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
struct MetricsView: View {
    let snapshot: CroisquesseinSnapshot
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.metricsActions) private var actions
    @State private var period = MetricsPeriod.month

    var body: some View {
        let model = MetricsViewModel(metrics: snapshot.metrics, period: period, improvements: snapshot.improvements)
        let content = VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(MetricsStrings.string("metrics.title"))
                    .typeStyle(.title)
                    .foregroundStyle(Palette.textPrimary)
                Spacer()
                periodPicker
            }
            HStack(alignment: .top, spacing: Surfaces.gap) {
                ForEach(model.accounts) { account in
                    VStack(alignment: .leading, spacing: 18) {
                        MetricsAccountCard(account: account, maximum: maximum(model))
                        if let selected = account.selected, !selected.commits.isEmpty {
                            commitSplit(selected.commits)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            if !model.improvements.isEmpty {
                MetricsImprovementsSection(rows: model.improvements, actions: actions)
            }
        }
        .padding(28)
        Group {
            if drawsForCapture {
                content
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

    private var periodPicker: some View {
        HStack(spacing: 4) {
            ForEach(MetricsPeriod.allCases) { option in
                Button {
                    period = option
                } label: {
                    Text(MetricsStrings.count("metrics.days", option.rawValue))
                        .typeStyle(.body)
                        .fontWeight(period == option ? .semibold : .regular)
                        .foregroundStyle(Palette.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background {
                            if period == option { Capsule().fill(Palette.raised) }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(period == option ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Palette.surface, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(MetricsStrings.string("metrics.period"))
    }

    private func commitSplit(_ commits: [CommitMetrics]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(MetricsStrings.string("metrics.byCommit"))
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
            ForEach(commits, id: \.commit) { commit in
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: MetricsStrings.commit(commit.commit))
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(MetricsStrings.commit(commit.commit))
                    MetricsDetails(figures: commit.figures)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .surface(.surface, padding: 12)
            }
        }
        .typeStyle(.body)
    }
}

private struct MetricsImprovementsSection: View {
    let rows: [MetricsViewModel.ImprovementRow]
    let actions: (any MetricsActions)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(MetricsStrings.string("metrics.improvements.title"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(rows) { row in
                    MetricsImprovementRowView(row: row, actions: actions)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MetricsImprovementRowView: View {
    let row: MetricsViewModel.ImprovementRow
    let actions: (any MetricsActions)?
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

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Circle().fill(account.hue).frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                Text(verbatim: account.provider.displayName)
                    .typeStyle(.title)
            }
            if let selected = account.selected {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(selected.figures.completedItems, format: .number)
                        .typeStyle(.numeral)
                        .accessibilityHidden(true)
                    Text(MetricsStrings.string("metrics.completed"))
                        .accessibilityLabel(Text(
                            MetricsStrings.count("metrics.itemsCompleted", selected.figures.completedItems)))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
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

    private var chart: some View {
        Chart(account.periods, id: \.days) { period in
            let label = MetricsStrings.count("metrics.days", period.days)
            BarMark(
                x: .value(MetricsStrings.string("metrics.completed"), Double(period.figures.completedItems)),
                y: .value(MetricsStrings.string("metrics.period"), label),
                height: .fixed(10))
            .foregroundStyle(account.hue)
            .cornerRadius(3)
            .annotation(position: .trailing, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                Text(period.figures.completedItems, format: .number)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.leading, 5)
            }
            .accessibilityLabel(Text(label))
            .accessibilityValue(Text(MetricsStrings.count("metrics.itemsCompleted", period.figures.completedItems)))
        }
        .chartXScale(domain: 0...Double(maximum) * 1.15 + 1)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisValueLabel().foregroundStyle(Palette.textSecondary)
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

    private func rate(_ key: String, _ ratio: MetricsRatio) -> some View {
        figure(key, MetricsStrings.rate(ratio, locale: locale))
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
