import Charts
import CroisquesseinKit
import SwiftUI

/// Account totals over both windows, with the selected window's details and commit split.
struct MetricsView: View {
    let snapshot: CroisquesseinSnapshot
    @Environment(\.drawsForCapture) private var drawsForCapture
    @State private var period = MetricsPeriod.month

    var body: some View {
        let model = MetricsViewModel(metrics: snapshot.metrics, period: period)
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
