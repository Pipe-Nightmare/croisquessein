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
///
/// Since S-151 a dispatch or wait opens Replay run: its run's decisions judged again through the
/// window's `replayActions`, first as recorded, then with one account's reserve changed. Nothing is
/// applied, and Back to event returns to it. A capture draws `\.activityReplay` instead.
public struct DecisionLogView: View {
    public let snapshot: CroisquesseinSnapshot
    @Environment(\.navigation) private var navigation
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.decisionLogFilter) private var captureFilter
    @Environment(\.activitySelection) private var captureSelection
    @Environment(\.activityReplay) private var captureReplay
    @Environment(\.activityFocus) private var captureFocus
    @Environment(\.replayActions) private var replayActions
    @Environment(\.captureActivityReturn) private var captureReturn
    /// The place chosen in the window; nil until anything is, when the link or capture applies.
    @State private var chosen: ActivityPlace?

    public init(snapshot: CroisquesseinSnapshot) {
        self.snapshot = snapshot
    }

    /// The place before anything is chosen: a run's link filters by run, an item's history link
    /// (S-137) by item; otherwise the capture's filters and selection.
    private var initial: ActivityPlace {
        // A run, an item's history (S-137) or a figure's filters from Metrics (S-160).
        let linked = navigation?.item.map(Navigation.activityFilter(in:))
        let filter = linked ?? captureFilter
        var place = ActivityPlace(filter: filter, replay: captureReplay)
        if let captureFocus {
            place.expanded.insert(captureFocus)
            place.focus = captureFocus
        }
        if let captureSelection {
            place.select(captureSelection, in: ActivityModel(snapshot: snapshot, filter: filter))
        }
        return place
    }

    /// Whether events offer Replay run: in the window while the service answers, and in a capture.
    private var canReplay: Bool { replayActions != nil || drawsForCapture }

    public var body: some View {
        let place = chosen ?? initial
        let model = ActivityModel(snapshot: snapshot, filter: place.filter)
        let content = VStack(alignment: .leading, spacing: DecisionLogLayout.sectionGap) {
            if let origin = navigation?.activityReturn ?? captureReturn {
                // Evidence opened from a Metrics figure (S-160): back to that figure.
                LinkButton(title: MetricsStrings.back(to: origin), symbol: "chevron.backward") {
                    navigation?.returnFromActivity()
                }
            }
            ActivityHeader(model: model, hasResults: snapshot.results != nil) {
                navigation?.show(Navigation.projects)
                navigation?.showsResults = true
            }
            if let replay = place.replay {
                ReplayPanel(
                    replay: replay, interactive: !drawsForCapture,
                    back: { update(place) { $0.closeReplay() } },
                    choose: { account in update(place) { $0.replay?.choose(account) } },
                    adjust: { steps in update(place) { $0.replay?.adjust(by: steps) } },
                    compare: { change in ask(replay, change) })
            } else if model.total > 0 {
                ActivityFilterBar(model: model, interactive: !drawsForCapture) { filter in
                    update(place) { $0.filter = filter }
                } reset: {
                    update(place) { $0.reset() }
                }
            }
            if place.replay != nil {
                EmptyView()
            } else if let empty = model.emptyState {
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
                                show: { if let navigation { ActivityModel.show(item: group.item, in: navigation) } },
                                replay: canReplay ? { event in openReplay(event, from: place) } : nil)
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
                ScrollViewReader { reader in
                    ScrollView(.vertical) { content }
                        // Back to event brings the event the replay was opened from into view.
                        .onChange(of: place.focus) { _, focus in
                            if let focus { reader.scrollTo("activity.\(focus)", anchor: .center) }
                        }
                }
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

    /// Opens a replay of `event`'s run and asks for it with the recorded settings.
    private func openReplay(_ event: ActivityModel.Event, from place: ActivityPlace) {
        var next = place
        guard let replay = next.openReplay(event) else { return }
        chosen = next
        ask(replay, nil)
    }

    /// Asks the service to replay `replay`'s run with `change`, or as recorded; the answer lands
    /// only if the replay still waits for that change.
    private func ask(_ replay: ActivityReplay, _ change: ActivityReplay.Change?) {
        guard let replayActions else { return }
        mutateReplay { $0.request(change) }
        Task { @MainActor in
            do {
                let settings = try change?.settings() ?? ReplaySettings()
                let report = try await replayActions.replay(run: replay.run, settings: settings)
                mutateReplay { $0.receive(report, for: change) }
            } catch {
                mutateReplay { $0.fail(String(describing: error), for: change) }
            }
        }
    }

    private func mutateReplay(_ change: (inout ActivityReplay) -> Void) {
        guard var place = chosen, var replay = place.replay else { return }
        change(&replay)
        place.replay = replay
        chosen = place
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
    /// Opens Replay run from a dispatch or wait, or nil where replay cannot run.
    var replay: ((ActivityModel.Event) -> Void)?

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
                                 toggle: { toggle(event.id) }, open: open,
                                 replay: replay.flatMap { replay in
                                     ActivityReplay(opening: event) == nil ? nil : { replay(event) }
                                 })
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
    /// Replay run, for a dispatch or wait (S-151).
    var replay: (() -> Void)?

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
                if let replay {
                    LinkButton(title: ReplayStrings.text("workspace.replay.open"),
                               symbol: "arrow.triangle.2.circlepath", action: replay)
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

// MARK: - Replay (S-151)

/// A run replayed: Back to event, what replay judges and changes nothing, the account and reserve to
/// try with Compare, then each decision's recorded choice beside the alternative.
private struct ReplayPanel: View {
    let replay: ActivityReplay
    /// False in a capture, which draws the controls as they stand.
    let interactive: Bool
    let back: () -> Void
    let choose: (Provider) -> Void
    let adjust: (Int) -> Void
    let compare: (ActivityReplay.Change?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DecisionLogLayout.sectionGap) {
            VStack(alignment: .leading, spacing: 8) {
                LinkButton(title: ReplayStrings.text("workspace.replay.back"), symbol: "chevron.backward", action: back)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(ReplayStrings.text("workspace.replay.title"))
                        .typeStyle(.title)
                        .foregroundStyle(Palette.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: replay.run)
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                    Text(verbatim: String(format: ReplayStrings.text("workspace.replay.origin"), replay.item,
                                          ResultTime.text(replay.at)))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                }
                Label(ReplayStrings.text("workspace.replay.note"), systemImage: "lock.shield")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ReplayControls(replay: replay, interactive: interactive, choose: choose, adjust: adjust, compare: compare)
            ReplayResult(replay: replay)
        }
    }
}

/// The account whose reserve changes, the reserve with its steps, and Compare. Drawn by hand: a
/// capture renders no AppKit control.
private struct ReplayControls: View {
    let replay: ActivityReplay
    let interactive: Bool
    let choose: (Provider) -> Void
    let adjust: (Int) -> Void
    let compare: (ActivityReplay.Change?) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if interactive {
                Menu {
                    ForEach(Provider.allCases, id: \.self) { provider in
                        Button(provider.displayName) { choose(provider) }
                    }
                } label: {
                    accountChip
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            } else {
                accountChip
            }
            HStack(spacing: 6) {
                Text(ReplayStrings.text("workspace.replay.reserve"))
                    .foregroundStyle(Palette.textSecondary)
                StepButton(symbol: "minus", label: ReplayStrings.text("workspace.replay.reserve.less"),
                           enabled: (replay.reserve ?? 0) > 0) { adjust(-1) }
                Text(verbatim: replay.reserve.map { ReplayStrings.reserve($0) } ?? "–")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textPrimary)
                    .frame(minWidth: 44)
                    .accessibilityLabel(ReplayStrings.text("workspace.replay.reserve"))
                    .accessibilityValue(replay.reserve.map { ReplayStrings.reserve($0) } ?? "")
                StepButton(symbol: "plus", label: ReplayStrings.text("workspace.replay.reserve.more"),
                           enabled: (replay.reserve ?? 100) < 100) { adjust(1) }
            }
            .typeStyle(.body)
            Button { compare(replay.holdsRecorded ? nil : replay.change) } label: {
                Label(ReplayStrings.text("workspace.replay.compare"), systemImage: "arrow.left.arrow.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.accentColor.opacity(canCompare ? 1 : 0.45), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canCompare)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
    }

    private var canCompare: Bool { replay.reserve != nil && !replay.isLoading }

    private var accountChip: some View {
        HStack(spacing: 6) {
            Text(ReplayStrings.text("workspace.replay.account"))
                .foregroundStyle(Palette.textSecondary)
            AccountLabel(account: replay.account)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Palette.textSecondary)
        }
        .typeStyle(.body)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Palette.raised, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

/// One step of the reserve, at least 28 points square, named for the spoken interface.
private struct StepButton: View {
    let symbol: String
    let label: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(enabled ? Palette.textPrimary : Palette.textSecondary)
                .frame(width: 28, height: 28)
                .background(Palette.raised, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// What the comparison came to: waiting, why it could not run, or each decision.
private struct ReplayResult: View {
    let replay: ActivityReplay

    var body: some View {
        switch replay.phase {
        case .loading(let change):
            Label(String(format: ReplayStrings.text("workspace.replay.loading"), ReplayStrings.settings(change)),
                  systemImage: "hourglass")
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
        case .failed(let reason, _):
            Label(ReplayStrings.failed(reason), systemImage: "exclamationmark.triangle.fill")
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        case .shown(_, let change):
            let model = ReplayModel(replay)
            VStack(alignment: .leading, spacing: DecisionLogLayout.rowGap) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(ReplayStrings.settings(change))
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                    Text(ReplayStrings.decisions(model.rows.count))
                    Text(ReplayStrings.changed(model.changed))
                    Text(ReplayStrings.notReplayable(model.notReplayable))
                    Spacer(minLength: 0)
                }
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                if model.rows.isEmpty {
                    Text(ReplayStrings.text("workspace.replay.empty"))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                        .surface(.surface)
                }
                ForEach(model.rows) { row in
                    ReplayRow(row: row)
                }
            }
        }
    }
}

/// One decision: its time and item, what replay found, the recorded choice and reason, and the
/// alternative beside it when the change moves it, or why it cannot be judged again.
private struct ReplayRow: View {
    let row: ReplayModel.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(verbatim: ResultTime.text(row.at))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                Text(verbatim: row.item)
                    .typeStyle(.detail)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                Spacer(minLength: 0)
                Label(ReplayStrings.status(row.status), systemImage: ReplayStrings.symbol(row.status))
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(row.status == .changed ? AnyShapeStyle(Color.accentColor)
                                     : AnyShapeStyle(Palette.textSecondary))
            }
            HStack(alignment: .top, spacing: 12) {
                ChoiceColumn(title: ReplayStrings.text("workspace.replay.recorded"), choice: row.recorded,
                             highlighted: false)
                if let alternative = row.alternative {
                    Image(systemName: "arrow.right")
                        .foregroundStyle(Color.accentColor)
                        .padding(.top, 22)
                        .accessibilityHidden(true)
                    ChoiceColumn(title: ReplayStrings.text("workspace.replay.alternative"), choice: alternative,
                                 highlighted: true)
                }
            }
            if let detail = row.detail {
                Label {
                    Text(verbatim: detail)
                } icon: {
                    Image(systemName: "info.circle")
                }
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Surfaces.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
                .strokeBorder(row.isOrigin ? Color.accentColor : .clear, lineWidth: 2)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One choice: recorded or with the change, where it went, and its reason verbatim.
private struct ChoiceColumn: View {
    let title: String
    let choice: ReplayModel.Choice
    let highlighted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title)
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
            HStack(spacing: 10) {
                Text(DecisionLogStrings.string(DecisionEntryModel.kindKey(choice.kind)))
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                AccountLabel(account: choice.account)
            }
            .typeStyle(.body)
            Text(verbatim: choice.reason)
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius)
                .strokeBorder(highlighted ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 1)
        }
    }
}

private struct DecisionLogFilterKey: EnvironmentKey {
    static let defaultValue = DecisionLogFilter.none
}

private struct ActivitySelectionKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

private struct ActivityReplayKey: EnvironmentKey {
    static let defaultValue: ActivityReplay? = nil
}

private struct ActivityFocusKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

private struct ReplayActionsKey: EnvironmentKey {
    static let defaultValue: (any ReplayActions)? = nil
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

    /// The replay a capture draws open over Activity (S-151). None in the window, where Replay run
    /// opens one.
    public var activityReplay: ActivityReplay? {
        get { self[ActivityReplayKey.self] }
        set { self[ActivityReplayKey.self] = newValue }
    }

    /// The event a capture draws as Back to event leaves it, its evidence open (S-151). None in the
    /// window.
    public var activityFocus: String? {
        get { self[ActivityFocusKey.self] }
        set { self[ActivityFocusKey.self] = newValue }
    }

    /// How Activity asks for a replay (S-151); none outside a window whose service answers.
    public var replayActions: (any ReplayActions)? {
        get { self[ReplayActionsKey.self] }
        set { self[ReplayActionsKey.self] = newValue }
    }
}
