import CroisquesseinKit
import SwiftUI

/// The Config view: the source the latest render read (path, commit, clean or dirty), then one
/// card per tool with its render state and canary, an unconfigured tool first and marked by the
/// attention role, its symbol and its word. Below them, monthly first-attempt results by commit.
///
/// Re-render and Re-run canaries call the `configActions` the window passes in. Without them the
/// buttons cannot be pressed, except in a capture, which draws the window as it stands with an
/// engine behind it ([D-35](DECISIONS.md)).
public struct ConfigView: View {
    public let snapshot: CroisquesseinSnapshot
    @Environment(\.configActions) private var actions
    @Environment(\.drawsForCapture) private var drawsForCapture
    @State private var running: ConfigAction?

    public init(snapshot: CroisquesseinSnapshot) {
        self.snapshot = snapshot
    }

    public var body: some View {
        let model = ConfigViewModel(config: snapshot.config, now: snapshot.now, metrics: snapshot.metrics)
        let content = VStack(alignment: .leading, spacing: ConfigLayout.sectionGap) {
            ConfigHeader(model: model, enabled: actions != nil || drawsForCapture, running: running) { action in
                guard let actions, running == nil else { return }
                running = action
                Task { @MainActor in
                    await action.perform(with: actions)
                    running = nil
                }
            }
            SourcePanel(source: model.source)
            HStack(alignment: .top, spacing: Surfaces.gap) {
                ForEach(model.tools) { row in
                    ToolCard(row: row)
                }
            }
            ConfigHistoryPanel(rows: model.history)
        }
        .padding(ConfigLayout.margin)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        Group {
            if drawsForCapture {
                content.frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView(.vertical) { content }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
    }
}

/// The Config view's spacing, in points.
enum ConfigLayout {
    static let margin: CGFloat = 28
    static let sectionGap: CGFloat = 18
    static let stripeWidth: CGFloat = 6
    static let ringWidth: CGFloat = 2
    /// The width of "Render" and "Canary" beside their lines.
    static let labelWidth: CGFloat = 96
}

private struct ConfigHeader: View {
    let model: ConfigViewModel
    let enabled: Bool
    let running: ConfigAction?
    let perform: (ConfigAction) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(ConfigStrings.string("config.title"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
            if let source = model.source {
                Text(ConfigStrings.rendered(age: source.age))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 20)
            ForEach(ConfigAction.allCases) { action in
                Button {
                    perform(action)
                } label: {
                    Label {
                        Text(ConfigStrings.string(action.titleKey))
                    } icon: {
                        Image(systemName: action.symbol)
                    }
                }
                .buttonStyle(ConfigButtonStyle())
                .disabled(!enabled || running != nil)
                .help(enabled ? "" : ConfigStrings.string("config.action.unavailable"))
            }
        }
    }
}

/// A calm capsule on `raised`: a button drawn by SwiftUI, so a capture draws it too.
private struct ConfigButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.titleAndIcon)
            .typeStyle(.body)
            .fontWeight(.semibold)
            .foregroundStyle(Palette.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Palette.raised, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
    }
}

private struct ConfigHistoryPanel: View {
    let rows: [ConfigHistoryRow]
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(MetricsStrings.string("metrics.history.title"))
                .typeStyle(.body)
                .fontWeight(.bold)
                .foregroundStyle(Palette.textSecondary)
            if rows.isEmpty {
                Text(MetricsStrings.string("metrics.history.empty"))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
            } else {
                Text(MetricsStrings.string("metrics.history.description"))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 12) {
                    GridRow {
                        Text(MetricsStrings.string("metrics.history.commit"))
                        ForEach(Provider.allCases, id: \.self) { provider in
                            Label {
                                Text(verbatim: provider.displayName)
                            } icon: {
                                Circle().fill(MetricsViewModel.hue(for: provider))
                                    .frame(width: 8, height: 8)
                            }
                        }
                    }
                    .fontWeight(.semibold)
                    ForEach(rows) { row in
                        GridRow {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: MetricsStrings.commit(row.commit))
                                    .typeStyle(.detail)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help(MetricsStrings.commit(row.commit))
                                if let date = row.firstSeenAt, row.commit != MetricsQuery.commitName(nil) {
                                    Text(date, format: .dateTime.year().month(.abbreviated).day())
                                        .foregroundStyle(Palette.textSecondary)
                                }
                            }
                            ForEach(row.accounts) { account in
                                Text(MetricsStrings.rate(account.rate, tooFewItems: account.tooFewItems, locale: locale))
                                    .accessibilityLabel(Text(verbatim: account.provider.displayName))
                                    .accessibilityValue(Text(MetricsStrings.rate(
                                        account.rate, tooFewItems: account.tooFewItems, locale: locale)))
                            }
                        }
                    }
                }
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
    }
}

/// The source path, its commit and whether it was clean, or the line saying nothing has rendered.
private struct SourcePanel: View {
    let source: ConfigSourceRow?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(ConfigStrings.string("config.source.title"))
                .typeStyle(.body)
                .fontWeight(.bold)
                .foregroundStyle(Palette.textSecondary)
            if let source {
                Text(verbatim: source.path)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    MarkLine(mark: source.mark, text: source.mark.word)
                    if let commit = source.commit {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(ConfigStrings.string("config.source.commit"))
                                .typeStyle(.body)
                                .foregroundStyle(Palette.textSecondary)
                            Text(verbatim: String(commit.prefix(12)))
                                .typeStyle(.detail)
                                .foregroundStyle(Palette.textPrimary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            } else {
                Text(ConfigStrings.string("config.source.none"))
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                Text(ConfigStrings.string("config.source.noneDetail"))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
        .accessibilityElement(children: .combine)
    }
}

/// One tool: its account hue and name, its status, then its render and canary lines. An
/// unconfigured tool wears the attention role down its edge and round it.
private struct ToolCard: View {
    let row: ConfigToolRow

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Circle()
                    .fill(row.accountRole)
                    .frame(width: 12, height: 12)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                Text(verbatim: row.name)
                    .typeStyle(.title)
                    .foregroundStyle(Palette.textPrimary)
                Spacer(minLength: 10)
                MarkLine(mark: row.status.mark, text: row.status.mark.word)
            }
            if row.getsNoWork || row.reason != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if let reason = row.reason {
                        Text(verbatim: reason)
                            .typeStyle(.body)
                            .foregroundStyle(Palette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if row.getsNoWork {
                        Text(ConfigStrings.string("config.tool.noWork"))
                            .typeStyle(.body)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
            }
            ConfigSection(titleKey: "config.render.title") {
                MarkLine(mark: row.render.mark, text: row.render.text())
                if let detail = row.render.detail {
                    Text(verbatim: detail)
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if row.readsInPlace {
                    Text(ConfigStrings.string("config.render.readsInPlace"))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            ConfigSection(titleKey: "config.canary.title") {
                MarkLine(mark: row.canary.mark, text: row.canary.mark.word)
                if let last = row.canary.lastRunText() {
                    Text(last)
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                }
                if let next = row.canary.nextAllowedText() {
                    Text(next)
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
        }
        .padding(Surfaces.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, row.needsAttention ? ConfigLayout.stripeWidth : 0)
        .background(alignment: .leading) {
            if row.needsAttention {
                Rectangle()
                    .fill(StatusRole.attention.role)
                    .frame(width: ConfigLayout.stripeWidth)
            }
        }
        .background(Palette.surface)
        .clipShape(shape)
        .overlay {
            if row.needsAttention {
                shape.strokeBorder(StatusRole.attention.role, lineWidth: ConfigLayout.ringWidth)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
    }
}

/// "Render" or "Canary" beside its lines.
private struct ConfigSection<Content: View>: View {
    let titleKey: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(ConfigStrings.string(titleKey))
                .typeStyle(.body)
                .fontWeight(.bold)
                .foregroundStyle(Palette.textSecondary)
                .frame(width: ConfigLayout.labelWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A state as its symbol in its role, then its words.
private struct MarkLine: View {
    let mark: ConfigMark
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: mark.symbol)
                .font(.system(size: TypeScale.body + 2, weight: .semibold))
                .foregroundStyle(mark.role)
            Text(text)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
        }
    }
}

private struct ConfigActionsKey: EnvironmentKey {
    static let defaultValue: (any ConfigActions)? = nil
}

extension EnvironmentValues {
    /// What the Config view's buttons call. Nil (the default) until the window passes the
    /// engine's actions; the buttons cannot be pressed then.
    public var configActions: (any ConfigActions)? {
        get { self[ConfigActionsKey.self] }
        set { self[ConfigActionsKey.self] = newValue }
    }
}
