import CroisquesseinKit
import SwiftUI

/// Activity (S-150; S-36's decision log, renamed): what happened and why, grouped by project and
/// item, each item's events oldest first and split by attempt. Routing decisions, each stored
/// attempt's end, the outcome steps taken on it and the confirmed answers that resumed it, each
/// with its reason or ruling as recorded and its technical evidence a click away. An item with two
/// attempts or more compares them side by side.
///
/// Filtered by project, run, account and item, which intersect. An event opens its attempt's
/// durable result, its live session or its recorded answer through the window's `Navigation`, or
/// says why its evidence cannot be opened; outside a window it opens nothing.
///
/// A capture has no pointer and no menus, so `capture --filter` (or `\.decisionLogFilter`) stands in
/// for the filters chosen and `\.activitySelection` for the attempt selected, its evidence open.
public struct DecisionLogView: View {
    public let snapshot: CroisquesseinSnapshot
    @Environment(\.navigation) private var navigation
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.decisionLogFilter) private var captureFilter
    @Environment(\.activitySelection) private var captureSelection
    /// The place chosen in the window; nil until anything is, when the link or capture applies.
    @State private var chosen: ActivityPlace?

    public init(snapshot: CroisquesseinSnapshot) {
        self.snapshot = snapshot
    }

    /// The place before anything is chosen: a run's link filters by run, an item's history link
    /// (S-137) by item; otherwise the capture's filters and selection.
    private var initial: ActivityPlace {
        let linked = navigation?.item.map { key in
            Navigation.historyItem(in: key).map { DecisionLogFilter(item: $0) } ?? DecisionLogFilter(run: key)
        }
        let filter = linked ?? captureFilter
        guard let captureSelection else { return ActivityPlace(filter: filter) }
        var place = ActivityPlace(filter: filter)
        place.select(captureSelection, in: ActivityModel(snapshot: snapshot, filter: filter))
        return place
    }

    public var body: some View {
        let place = chosen ?? initial
        let model = ActivityModel(snapshot: snapshot, filter: place.filter)
        let content = VStack(alignment: .leading, spacing: DecisionLogLayout.sectionGap) {
            ActivityHeader(model: model, hasResults: snapshot.results != nil) {
                navigation?.show(Navigation.projects)
                navigation?.showsResults = true
            }
            if model.total > 0 {
                ActivityFilterBar(model: model, interactive: !drawsForCapture) { filter in
                    update(place) { $0.filter = filter }
                } reset: {
                    update(place) { $0.reset() }
                }
            }
            if let empty = model.emptyState {
                ActivityEmpty(state: empty) { update(place) { $0.reset() } }
            } else {
                ForEach(model.projects) { project in
                    VStack(alignment: .leading, spacing: DecisionLogLayout.rowGap) {
                        Text(verbatim: ActivityStrings.project(project.project))
                            .typeStyle(.detail)
                            .fontWeight(.semibold)
                            .foregroundStyle(Palette.textSecondary)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(project.items) { group in
                            ActivityItemCard(
                                group: group, place: place, canOpen: navigation != nil,
                                select: { execution in update(place) { $0.select(execution, in: model) } },
                                toggle: { event in update(place) { $0.toggle(event) } },
                                open: { link in if let navigation { ActivityModel.open(link, in: navigation) } },
                                show: { if let navigation { ActivityModel.show(item: group.item, in: navigation) } })
                        }
                    }
                }
            }
        }
        .padding(DecisionLogLayout.margin)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        Group {
            if drawsForCapture {
                // Taller than the window: keep the top in view and cut the rest, as a scroll would.
                content.frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
            } else {
                ScrollView(.vertical) { content }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
        .onChange(of: navigation?.item) { _, _ in chosen = nil }
    }

    private func update(_ place: ActivityPlace, _ change: (inout ActivityPlace) -> Void) {
        var next = place
        change(&next)
        chosen = next
    }
}

/// Activity's spacing, in points.
enum DecisionLogLayout {
    static let margin: CGFloat = 28
    static let sectionGap: CGFloat = 18
    static let rowGap: CGFloat = 10
    /// The width of the time column, wide enough for `2026-12-11 09:14:05Z` in the detail style.
    static let timeWidth: CGFloat = 150
    /// The width of the kind and account column.
    static let kindWidth: CGFloat = 150
    /// How far an attempt's events sit inside its header.
    static let attemptIndent: CGFloat = 14
    /// The width of a technical field's label.
    static let detailLabelWidth: CGFloat = 110
    /// The widest an attempt's card in the comparison grows.
    static let compareWidth: CGFloat = 300
}

/// "Activity", the count shown, and View results.
private struct ActivityHeader: View {
    let model: ActivityModel
    /// Whether the store's results can be opened from here (S-137).
    var hasResults = false
    var openResults: () -> Void = {}

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(ActivityStrings.text("workspace.activity.title"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if model.total > 0 {
                Text(model.filter.isEmpty
                     ? ActivityStrings.count(model.total)
                     : ActivityStrings.filteredCount(model.shown, of: model.total))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            Spacer(minLength: 0)
            if hasResults {
                Button(action: openResults) {
                    Label(WorkspaceStrings.text("workspace.results.show"), systemImage: "clock.arrow.circlepath")
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            }
        }
    }
}

/// The project, run, account and item filters, each "All" until set, and Reset filters once any is.
private struct ActivityFilterBar: View {
    let model: ActivityModel
    /// False in a capture, which draws each filter as it stands without its menu.
    let interactive: Bool
    let change: (DecisionLogFilter) -> Void
    let reset: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            FilterControl(
                label: ActivityStrings.text("workspace.activity.filter.project"), value: model.filter.project,
                choices: model.projectChoices.map { ($0, $0) }, interactive: interactive) { project in
                var filter = model.filter
                filter.project = project
                change(filter)
            }
            FilterControl(
                label: DecisionLogStrings.string("decisions.filter.run"), value: model.filter.run,
                choices: model.runs.map { ($0, $0) }, interactive: interactive) { run in
                var filter = model.filter
                filter.run = run
                change(filter)
            }
            FilterControl(
                label: DecisionLogStrings.string("decisions.filter.account"), value: model.filter.account?.displayName,
                choices: model.accounts.map { ($0.rawValue, $0.displayName) }, interactive: interactive) { name in
                var filter = model.filter
                filter.account = name.flatMap(Provider.init(rawValue:))
                change(filter)
            }
            FilterControl(
                label: DecisionLogStrings.string("decisions.filter.item"), value: model.filter.item,
                choices: model.items.map { ($0, $0) }, interactive: interactive) { item in
                var filter = model.filter
                filter.item = item
                change(filter)
            }
            if interactive, !model.filter.isEmpty {
                Button(ActivityStrings.text("workspace.activity.reset"), action: reset)
                    .buttonStyle(.link)
                    .typeStyle(.body)
            }
            Spacer(minLength: 0)
        }
    }
}

/// One filter: its label and value on a raised chip, the value "All" while it is off. In the
/// window the chip opens a menu of "All" and every choice Activity names.
private struct FilterControl: View {
    let label: String
    /// The chosen value as shown, or nil for "All".
    let value: String?
    /// Each choice's value and how it is shown.
    let choices: [(value: String, title: String)]
    let interactive: Bool
    let choose: (String?) -> Void

    var body: some View {
        if interactive {
            Menu {
                Button(DecisionLogStrings.string("decisions.filter.all")) { choose(nil) }
                Divider()
                ForEach(choices, id: \.value) { choice in
                    Button(choice.title) { choose(choice.value) }
                }
            } label: {
                chip
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        } else {
            chip
        }
    }

    private var chip: some View {
        HStack(spacing: 6) {
            Text(verbatim: label)
                .foregroundStyle(Palette.textSecondary)
            Text(verbatim: value ?? DecisionLogStrings.string("decisions.filter.all"))
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Palette.textSecondary)
        }
        .typeStyle(.body)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(value == nil ? Palette.surface : Palette.raised, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// One item: its key and title, opening it in Projects; its attempts compared; then its events,
/// oldest first, under the attempt each belongs to.
private struct ActivityItemCard: View {
    let group: ActivityModel.ItemGroup
    let place: ActivityPlace
    let canOpen: Bool
    let select: (String) -> Void
    let toggle: (String) -> Void
    let open: (ActivityModel.Link) -> Void
    let show: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button(action: show) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: group.item)
                            .typeStyle(.detail)
                            .fontWeight(.semibold)
                            .foregroundStyle(Palette.textPrimary)
                        if let title = group.title {
                            Text(verbatim: title)
                                .typeStyle(.body)
                                .fontWeight(.semibold)
                                .foregroundStyle(Palette.textPrimary)
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help(canOpen ? DecisionLogStrings.string("decisions.action.show") : "")
                .accessibilityHint(canOpen ? DecisionLogStrings.string("decisions.action.show") : "")
                Spacer(minLength: 0)
                Text(WorkspaceStrings.attempts(group.attempts.count))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            if group.attempts.count > 1 {
                AttemptComparison(attempts: group.attempts, selection: place.selection, select: select)
            }
            ForEach(group.sections) { section in
                VStack(alignment: .leading, spacing: 6) {
                    if let attempt = section.attempt {
                        AttemptHeader(attempt: attempt, selected: place.selection == attempt.execution,
                                      select: { select(attempt.execution) }) {
                            open(.result(execution: attempt.execution, project: group.project.isEmpty ? nil : group.project))
                        }
                    }
                    ForEach(section.events) { event in
                        EventRow(event: event, expanded: place.expanded.contains(event.id),
                                 toggle: { toggle(event.id) }, open: open)
                            .padding(.leading, section.attempt == nil ? 0 : DecisionLogLayout.attemptIndent)
                    }
                }
            }
        }
        .padding(Surfaces.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
    }
}

/// Every attempt at an item side by side: its number, what it came to, its account and the reason
/// for its latest step. Choosing one selects it.
private struct AttemptComparison: View {
    let attempts: [ActivityModel.Attempt]
    let selection: String?
    let select: (String) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(attempts) { attempt in
                let selected = selection == attempt.execution
                Button { select(attempt.execution) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(WorkspaceStrings.attempt(attempt.number))
                                .fontWeight(.semibold)
                                .foregroundStyle(Palette.textPrimary)
                            ResultStateLabel(state: attempt.state)
                                .foregroundStyle(Palette.textPrimary)
                        }
                        AccountLabel(account: attempt.account)
                        if let reason = attempt.reason {
                            Text(verbatim: reason)
                                .foregroundStyle(Palette.textSecondary)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .typeStyle(.body)
                    .padding(10)
                    .frame(maxWidth: DecisionLogLayout.compareWidth, alignment: .leading)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
                    .overlay {
                        RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius)
                            .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityHint(ActivityStrings.text("workspace.activity.attempt.select"))
            }
            Spacer(minLength: 0)
        }
    }
}

/// An attempt's header above its events: number, state, account and run, selecting it, and View
/// result beside it.
private struct AttemptHeader: View {
    let attempt: ActivityModel.Attempt
    let selected: Bool
    let select: () -> Void
    let open: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button(action: select) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Palette.textSecondary))
                    Text(WorkspaceStrings.attempt(attempt.number))
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                    ResultStateLabel(state: attempt.state)
                        .foregroundStyle(Palette.textPrimary)
                    AccountLabel(account: attempt.account)
                    Text(verbatim: attempt.run)
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                }
                .typeStyle(.body)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint(ActivityStrings.text("workspace.activity.attempt.select"))
            Spacer(minLength: 0)
            LinkButton(title: WorkspaceStrings.text("workspace.result.view"), symbol: "doc.text.magnifyingglass",
                       action: open)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(selected ? Palette.raised : Palette.surface,
                    in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
    }
}

/// One event: its time, what happened and for which account, the reason or ruling as recorded,
/// where it leads or why its evidence cannot be opened, and its technical evidence on request.
private struct EventRow: View {
    let event: ActivityModel.Event
    let expanded: Bool
    let toggle: () -> Void
    let open: (ActivityModel.Link) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(verbatim: ResultTime.text(event.at))
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(width: DecisionLogLayout.timeWidth, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ActivityStrings.kind(event))
                            .typeStyle(.body)
                            .fontWeight(.semibold)
                            .foregroundStyle(Palette.textPrimary)
                        if case .routing = event.kind {
                            AccountLabel(account: event.account)
                        }
                    }
                    .frame(width: DecisionLogLayout.kindWidth, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        if let state = event.state {
                            HStack(spacing: 10) {
                                ResultStateLabel(state: state)
                                Text(ActivityStrings.exit(event.text))
                                    .foregroundStyle(Palette.textSecondary)
                            }
                            .typeStyle(.body)
                            .foregroundStyle(Palette.textPrimary)
                        } else {
                            Text(verbatim: event.text)
                                .typeStyle(.body)
                                .foregroundStyle(Palette.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let unavailable = event.unavailable {
                            Label(ActivityStrings.unavailable(unavailable), systemImage: "info.circle")
                                .typeStyle(.body)
                                .foregroundStyle(Palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(ActivityStrings.spoken(event))
                if let link = event.link {
                    LinkButton(title: ActivityStrings.link(link), symbol: ActivityStrings.symbol(link)) { open(link) }
                }
                Button(action: toggle) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Palette.textSecondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(ActivityStrings.text(expanded ? "workspace.activity.details.hide" : "workspace.activity.details.show"))
                .accessibilityLabel(ActivityStrings.text(
                    expanded ? "workspace.activity.details.hide" : "workspace.activity.details.show"))
            }
            if expanded {
                EventDetails(details: event.details)
                    .padding(.leading, DecisionLogLayout.timeWidth + 14)
            }
        }
        .accessibilityIdentifier("activity.\(event.id)")
    }
}

/// An event's technical evidence: each field's label and its value exactly as recorded.
private struct EventDetails: View {
    let details: [ActivityModel.Detail]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(details.enumerated()), id: \.offset) { _, detail in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(ActivityStrings.detail(detail.key))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(width: DecisionLogLayout.detailLabelWidth, alignment: .leading)
                    Text(verbatim: detail.value)
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
    }
}

/// An account's dot in its hue and its name, or "No account".
private struct AccountLabel: View {
    let account: Provider?

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(hue)
                .frame(width: 8, height: 8)
            Text(account?.displayName ?? DecisionLogStrings.string("decisions.account.none"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
        }
    }

    private var hue: PaletteRole {
        switch account {
        case .claudeCode: Palette.accountClaudeCode
        case .codex: Palette.accountCodex
        case nil: Palette.textSecondary
        }
    }
}

/// A link to another destination: its own target, text with a symbol, never hover-only.
private struct LinkButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .font(.callout.weight(.semibold))
        .foregroundStyle(Color.accentColor)
        .fixedSize()
    }
}

/// Nothing recorded yet, or nothing the filters keep, with Reset filters.
private struct ActivityEmpty: View {
    let state: DecisionLogEmptyState
    let reset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(ActivityStrings.text(ActivityStrings.emptyKey(state)))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
            Text(ActivityStrings.text(ActivityStrings.emptyKey(state) + ".detail"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
            if state == .noMatch {
                // Drawn by hand: a capture renders no AppKit control, and Reset must show there too.
                Button(action: reset) {
                    Label(ActivityStrings.text("workspace.activity.reset"), systemImage: "line.3.horizontal.decrease.circle")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
    }
}

private struct DecisionLogFilterKey: EnvironmentKey {
    static let defaultValue = DecisionLogFilter.none
}

private struct ActivitySelectionKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// The filters a capture draws Activity with (`capture --filter`), since a capture has no
    /// menus. None in the window, where the menus decide.
    public var decisionLogFilter: DecisionLogFilter {
        get { self[DecisionLogFilterKey.self] }
        set { self[DecisionLogFilterKey.self] = newValue }
    }

    /// The attempt a capture draws selected in Activity, by execution, its evidence open (S-150).
    /// None in the window, where a click selects.
    public var activitySelection: String? {
        get { self[ActivitySelectionKey.self] }
        set { self[ActivitySelectionKey.self] = newValue }
    }
}
