import CroisquesseinKit
import SwiftUI

/// The Config view: the source the latest render read (path, commit, clean or dirty), then one
/// card per tool with its render state and canary, an unconfigured tool first and marked by the
/// attention role, its symbol and its word. Below them, monthly first-attempt results by commit.
///
/// Re-render and Re-run canaries call the `configActions` the window passes in. Without them the
/// buttons cannot be pressed, except in a capture, which draws the window as it stands with an
/// engine behind it ([D-35](DECISIONS.md)).
///
/// S-154: Configuration is the one home of the tools and project sources Settings held. Tool
/// health comes first: a failed check names its tool, the editor that repairs it and a Rerun check
/// that sends the same request as the account card's Run canary, held while the 30-minute floor
/// lasts. The Inbox opens a failed canary here with its tool selected. Tools and rules (CLI
/// discovery, the source and its generated files, automatic refresh and commit history) and
/// Project sources (queue and decisions commands, decision writer, checkouts, worktrees and
/// prompts) edit the stored values from the same snapshot; a refused value stays typed with why.
///
/// S-155: below them, Execution, Landing and Integrations hold the Settings sections WORKSPACE.md
/// registers to each, bound to the app's stored settings (`runSettingsEditor`) with the validations
/// they had in Settings. Without the app's settings (a capture, or a window with no service) each
/// group draws the snapshot's stored values instead and cannot be changed.
public struct ConfigView: View {
    public let snapshot: CroisquesseinSnapshot
    let part: ConfigPart
    let capture: ConfigCaptureState?
    @Environment(\.configActions) private var actions
    @Environment(\.runSettingsEditor) private var runSettings
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.navigation) private var navigation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var running: ConfigAction?
    @State private var checking: Provider?
    @State private var checkRefusals: [Provider: String] = [:]
    @State private var fieldRefusals: [String: String] = [:]
    @State private var repairing: ConfigRepair?
    /// The missing target whose notice was dismissed, by its id (S-175).
    @State private var dismissed: String?

    public init(snapshot: CroisquesseinSnapshot, part: ConfigPart = .all, capture: ConfigCaptureState? = nil) {
        self.snapshot = snapshot
        self.part = part
        self.capture = capture
    }

    public var body: some View {
        let model = ConfigViewModel(config: snapshot.config, now: snapshot.now, metrics: snapshot.metrics)
        let setup = ConfigSetupModel(config: snapshot.config)
        let enabled = actions != nil || drawsForCapture
        // S-175: the search reaches the whole page only; a part drawn alone shows all of itself.
        let search = part == .all ? setup.search(navigation?.configSearch ?? "") : .none
        let target = routeTarget(setup)
        let gap = ConfigLayout.sectionGap
        let content = VStack(alignment: .leading, spacing: 0) {
            if part == .all {
                if SettingsReturnLink.shows(in: navigation) {
                    SettingsReturnLink()
                        .padding(.bottom, gap)
                }
                ConfigHeader(model: model, enabled: enabled, running: running) { action in
                    guard let actions, running == nil else { return }
                    running = action
                    Task { @MainActor in
                        await action.perform(with: actions)
                        running = nil
                    }
                }
                ConfigSearchBar(search: search, text: searchText, interactive: navigation != nil && !drawsForCapture)
                    .padding(.top, gap)
                if case .vanished = target, dismissed != navigation?.item {
                    ConfigVanishedNotice(label: navigation?.routeReturn?.route.label) { dismissed = navigation?.item }
                        .padding(.top, gap)
                }
                if search.foundNothing {
                    ConfigNoMatch(text: search.text) { navigation?.configSearch = "" }
                        .padding(.top, gap)
                }
            }
            if part == .all || part == .health {
                ToolHealthSection(
                    model: model, focus: focus, enabled: enabled, checking: checking,
                    refusals: capture?.checkRefusals ?? checkRefusals,
                    onRerun: rerun, onRepair: repair)
                    .collapsed(search.isActive, gap: part == .all ? gap : 0)
            }
            if part == .all || part == .tools {
                VStack(alignment: .leading, spacing: 0) {
                    ConfigSectionTitle(titleKey: "workspace.config.tools", detailKey: "workspace.config.tools.detail")
                        .id(ConfigSetupModel.toolsAnchor)
                    SourcePanel(source: model.source)
                        .collapsed(search.isActive, gap: gap)
                    SetupPanel(
                        setup: setup, groups: setup.toolGroups(), clis: setup.clis(), footer: setup.refresh(),
                        enabled: enabled && setup.known, highlighted: capture?.repairing ?? repairing,
                        refusals: capture?.fieldRefusals ?? fieldRefusals, search: search,
                        target: target?.fieldTarget) { commit($0, $1, setup) }
                        .padding(.top, gap)
                    ConfigHistoryPanel(rows: model.history)
                        .collapsed(search.isActive, gap: gap)
                }
                .collapsed(search.hides(area: .tools), gap: part == .all || part == .health ? gap : 0)
            }
            if part == .all || part == .projects {
                VStack(alignment: .leading, spacing: gap) {
                    ConfigSectionTitle(titleKey: "workspace.config.projects", detailKey: "workspace.config.projects.detail")
                        .id(ConfigSetupModel.projectsAnchor)
                    SetupPanel(
                        setup: setup, groups: setup.projectGroups(), clis: [],
                        footer: WorkspaceStrings.checkouts(setup.checkoutCount) + " · " + WorkspaceStrings.prompts(setup.promptCount),
                        enabled: enabled && setup.known, highlighted: nil,
                        refusals: capture?.fieldRefusals ?? fieldRefusals, search: search,
                        target: target?.fieldTarget) { commit($0, $1, setup) }
                }
                .collapsed(search.hides(area: .sources) && search.hides(area: .prompts), gap: part == .all ? gap : 0)
            }
            ForEach(ConfigGroup.allCases) { group in
                if part == .all || part == group.part {
                    VStack(alignment: .leading, spacing: gap) {
                        ConfigSectionTitle(titleKey: group.titleKey, detailKey: group.detailKey)
                        if let runSettings, !drawsForCapture {
                            RunGroupForm(
                                group: group, editor: runSettings,
                                hidden: Set(group.sections.filter { search.hides(block: $0.anchor) }),
                                target: target?.runSection)
                        } else {
                            SetupPanel(
                                setup: setup, groups: setup.runGroups(group), clis: [], footer: setup.runFooter(group),
                                enabled: false, highlighted: nil, refusals: capture?.fieldRefusals ?? [:], search: search,
                                target: target?.fieldTarget) { _, _ in }
                        }
                    }
                    .collapsed(search.hides(area: group.area), gap: part == .all ? gap : 0)
                    .id(group.anchor)
                }
            }
        }
        .padding(ConfigLayout.margin)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        Group {
            if drawsForCapture {
                // Taller than the capture: keep the top and let the foot go. An overlay takes no
                // size of its own, so the capture's frame stays the frame.
                Color.clear.overlay(alignment: .topLeading) {
                    content.fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ScrollViewReader { reader in
                    ScrollView(.vertical) { content.id(Self.topAnchor) }
                        .onAppear { reveal(in: reader, setup: setup) }
                        .onChange(of: navigation?.item) { _, _ in reveal(in: reader, setup: setup) }
                        .onChange(of: repairing) { _, _ in reveal(in: reader, setup: setup) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
    }

    /// The scroll anchor of the page's top, where a missing target's notice shows.
    static let topAnchor = "config.top"

    /// The tool the window opened Configuration on: a failed canary from the Inbox names it.
    private var focus: Provider? {
        if let capture { return capture.focus }
        guard navigation?.view == Navigation.configuration else { return nil }
        return ConfigViewModel.focus(navigation?.item)
    }

    /// What the window opened Configuration on (S-155 groups, S-175 sections and fields).
    private func routeTarget(_ setup: ConfigSetupModel) -> ConfigTarget? {
        guard capture?.focus == nil, navigation?.view == Navigation.configuration else { return nil }
        return setup.target(navigation?.item)
    }

    /// The search field's text, kept by the window's navigation.
    private var searchText: Binding<String> {
        Binding(get: { navigation?.configSearch ?? "" }, set: { navigation?.configSearch = $0 })
    }

    /// Scrolls to the editor a Repair action opened, else to the tool, group, section or field the
    /// window was opened on; a target that has gone scrolls to the top, where its notice is.
    private func reveal(in reader: ScrollViewProxy, setup: ConfigSetupModel) {
        let opened = setup.target(navigation?.view == Navigation.configuration ? navigation?.item : nil)
        var missing = false
        if case .vanished = opened { missing = true }
        let target = repairing?.anchor ?? focus.map(ToolHealthSection.anchor) ?? opened?.anchor(live: runSettings != nil)
            ?? (missing ? Self.topAnchor : nil)
        guard let target else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            reader.scrollTo(target, anchor: .top)
        }
    }

    /// Runs `provider`'s check once, as the account card's Run canary does. A refusal is kept under
    /// the card beside the result that stays.
    private func rerun(_ provider: Provider) {
        guard let actions, checking == nil else { return }
        checking = provider
        Task { @MainActor in
            checkRefusals[provider] = await actions.runCanary(provider).map { WorkspaceStrings.rerunRefused($0) }
            checking = nil
        }
    }

    private func repair(_ repair: ConfigRepair) {
        repairing = repair
    }

    /// Stores typed `text` for field `id`, or keeps why it cannot be stored under the field.
    private func commit(_ id: String, _ text: String, _ setup: ConfigSetupModel) {
        switch setup.change(id, to: text) {
        case nil: fieldRefusals[id] = nil
        case .failure(let refusal): fieldRefusals[id] = refusal.text()
        case .success(let change):
            guard let actions else { return }
            Task { @MainActor in
                fieldRefusals[id] = await actions.apply(change).map { CheckoutSettingsSection.Strings.refused($0) }
            }
        }
    }
}

/// S-154: which part of Configuration a view draws. The window draws all of it; a capture may
/// draw one part at the size of its frame.
public enum ConfigPart: Sendable {
    case all
    case health
    case tools
    case projects
    /// S-155: one of the groups for how work runs and lands.
    case execution
    case landing
    case integrations
}

/// S-154: what a capture draws as if pressed or typed, since a capture has no pointer
/// ([D-52](DECISIONS.md)): the tool the Inbox opened, the editor Repair opened, and refusals.
public struct ConfigCaptureState: Sendable {
    public var focus: Provider?
    public var repairing: ConfigRepair?
    public var fieldRefusals: [String: String]
    public var checkRefusals: [Provider: String]

    public init(
        focus: Provider? = nil, repairing: ConfigRepair? = nil, fieldRefusals: [String: String] = [:],
        checkRefusals: [Provider: String] = [:]
    ) {
        self.focus = focus
        self.repairing = repairing
        self.fieldRefusals = fieldRefusals
        self.checkRefusals = checkRefusals
    }
}

/// The Config view's spacing, in points.
enum ConfigLayout {
    static let margin = PageLayout.margin
    static let sectionGap: CGFloat = 18
    static let stripeWidth: CGFloat = 6
    static let ringWidth: CGFloat = 2
    /// The width of "Render" and "Canary" beside their lines.
    static let labelWidth: CGFloat = 96
    /// S-154: the width of a setup field's label beside its value.
    static let fieldLabelWidth: CGFloat = 230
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
struct ConfigButtonStyle: ButtonStyle {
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
///
/// S-154: beneath them, the repair route for a failed check and Rerun check, held while the
/// 30-minute floor lasts; a refused rerun says why with the last result still shown. The tool the
/// window was opened on wears the accent ring.
struct ToolCard: View {
    let row: ConfigToolRow
    var focused = false
    var enabled = false
    var checking = false
    var refusal: String?
    var onRerun: () -> Void = {}
    var onRepair: (ConfigRepair) -> Void = { _ in }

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
            ToolCheckActions(
                row: row, enabled: enabled, checking: checking, refusal: refusal, onRerun: onRerun, onRepair: onRepair)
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
            if focused {
                shape.strokeBorder(Color.accentColor, lineWidth: ConfigLayout.ringWidth * 2)
            } else if row.needsAttention {
                shape.strokeBorder(StatusRole.attention.role, lineWidth: ConfigLayout.ringWidth)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(focused ? .isSelected : [])
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
    }
}

/// "Render" or "Canary" beside its lines.
struct ConfigSection<Content: View>: View {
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
struct MarkLine: View {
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

/// S-175's capture: the window on Configuration after Settings' link to one project's checkout,
/// with the search typed, as the `polish-175` entry draws it.
@MainActor enum Polish175 {
    /// The project whose checkout the link names, and the search typed.
    static let repository = "example/gamma"
    static let search = "gamma"

    static func configuration(_ snapshot: CroisquesseinSnapshot) -> some View {
        let navigation = Navigation(view: Navigation.settings)
        navigation.follow(.checkout(repository), link: RelatedSetting.workSource.rawValue)
        navigation.configSearch = search
        return MainWindow.workspaceCapture(snapshot, selection: Navigation.configuration, run: .idle)
            .environment(\.navigation, navigation)
    }
}
