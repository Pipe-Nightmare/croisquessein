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
///
/// Since S-179 each item is one line until its timeline opens: who started each attempt, the
/// hand-off that moved it, each end and the final result, in order, each attempt's result linked
/// once. The place is kept per host (`ActivityMemory`), so following a result and coming back finds
/// the same filtered timeline.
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
    @Environment(\.timeZone) private var timeZone
    /// The place chosen in the window; nil until anything is, when the link or capture applies.
    @State private var chosen: ActivityPlace?
    /// The link keyboard focus is on, by anchor: the one last followed, once Activity reopens (S-196).
    @FocusState private var linkFocus: String?

    public init(snapshot: CroisquesseinSnapshot) {
        self.snapshot = snapshot
    }

    /// The place before anything is chosen: a run's link filters by run, an item's history link
    /// (S-137) by item; otherwise the capture's filters and selection.
    private var initial: ActivityPlace {
        // Where Activity was left on this host, unless another link opened it (S-179).
        if !drawsForCapture, let navigation,
           let kept = ActivityMemory.shared.place(host: navigation.host, link: navigation.item) {
            return kept
        }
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

    /// The reader's zone; UTC in a capture, which must draw the same everywhere (S-179).
    private var zone: TimeZone { drawsForCapture ? ResultTime.utc : timeZone }

    public var body: some View {
        let place = chosen ?? initial
        let model = ActivityModel(snapshot: snapshot, filter: place.filter)
        let content = VStack(alignment: .leading, spacing: DecisionLogLayout.sectionGap) {
            if let origin = navigation?.activityReturn ?? captureReturn {
                // Evidence opened from a Metrics figure (S-160): back to that figure.
                LinkButton(title: MetricsStrings.back(to: origin), symbol: "chevron.backward") {
                    navigation?.returnFromActivity()
                }
                // S-180: by keyboard too, as every other Back in the window.
                .keyboardShortcut("[", modifiers: .command)
            }
            ActivityHeader(model: model, hasResults: snapshot.results != nil) {
                navigation?.show(Navigation.projects)
                navigation?.showsResults = true
            }
            .probedFrame("activity.header")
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
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                                group: group, place: place, isOpen: place.isOpen(group, in: model),
                                canOpen: navigation != nil, zone: zone,
                                disclose: { update(place) { $0.toggle(item: group, in: model) } },
                                follow: { execution in update(place) { $0.follow(execution, in: model) } },
                                select: { execution in update(place) { $0.select(execution, in: model) } },
                                toggle: { event in update(place) { $0.toggle(event) } },
                                open: { link, anchor in
                                    // S-196: kept first, so coming back finds this link in view and focused.
                                    update(place) { $0.follow(link: anchor) }
                                    if let navigation { ActivityModel.open(link, in: navigation) }
                                },
                                focus: drawsForCapture ? nil : $linkFocus,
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
            } else if model.emptyState != nil, place.replay == nil {
                // Nothing to scroll: the empty state sits in the middle of the page (S-179).
                content.frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollViewReader { reader in
                    ScrollView(.vertical) { content }
                        // Back to event brings the event the replay was opened from into view.
                        .onChange(of: place.focus) { _, focus in
                            if let focus { reader.scrollTo("activity.\(focus)", anchor: .center) }
                        }
                        // S-196: back from a followed link, it is in view with keyboard focus on it.
                        .onChange(of: place.followed, initial: true) { _, followed in
                            guard let followed else { return }
                            reader.scrollTo(followed, anchor: .center)
                            DispatchQueue.main.async { linkFocus = followed }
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
        if !drawsForCapture, let navigation {
            ActivityMemory.shared.keep(next, host: navigation.host, link: navigation.item)
        }
    }

    /// Opens a replay of `event`'s run and asks for it with the recorded settings.
    private func openReplay(_ event: ActivityModel.Event, from place: ActivityPlace) {
        var next = place
        guard let replay = next.openReplay(event) else { return }
        update(place) { $0 = next }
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
    static let margin = PageLayout.margin
    static let sectionGap: CGFloat = 18
    static let rowGap: CGFloat = 10
    /// The width of the time column, wide enough for a local `17 Dec 2026 at 09:14` (S-179); a longer
    /// translation wraps.
    static let timeWidth: CGFloat = 150
    /// The width of the kind and account column.
    static let kindWidth: CGFloat = 150
    /// The width an event's text asks for beside the time and kind; with less, the time sits above
    /// the event (B-36).
    static let eventWidth: CGFloat = 120
    /// The width an attempt's run asks for in its header's line, shortened in the middle (B-36).
    static let runWidth: CGFloat = 60
    /// How far an attempt's events sit inside its header.
    static let attemptIndent: CGFloat = 14
    /// The width of a technical field's label.
    static let detailLabelWidth: CGFloat = 110
    /// The widest an attempt's card in the comparison grows.
    static let compareWidth: CGFloat = 300
    /// The width of a timeline event's role mark (S-179).
    static let markWidth: CGFloat = 16
    /// The widest the centred empty state's text runs (S-179).
    static let emptyWidth: CGFloat = 420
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
        // S-180: on two lines before a chip clips, as a period from Metrics adds one.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                scope
                narrowing
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    scope
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    narrowing
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// The project, run and account filters.
    @ViewBuilder private var scope: some View {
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
    }

    /// The period, when Metrics set one, the item filter and Reset filters.
    @ViewBuilder private var narrowing: some View {
        if let period = model.filter.period {
            // S-180: the period a Metrics total covers; "All" clears it, and it cannot be chosen here.
            let title = MetricsStrings.period(period.days)
            FilterControl(
                label: MetricsTraceStrings.text("followup.activity.filter.period"), value: title,
                choices: [(String(period.days), title)], interactive: interactive) { days in
                var filter = model.filter
                if days == nil { filter.period = nil }
                change(filter)
            }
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

/// One item (S-179): its number and title, opening it in Projects, its attempts, events and final
/// result, and Show timeline. Closed, its attempts are summed up side by side; open, its timeline
/// reads oldest first under the attempt each event belongs to, each attempt's result linked once.
private struct ActivityItemCard: View {
    let group: ActivityModel.ItemGroup
    let place: ActivityPlace
    let isOpen: Bool
    let canOpen: Bool
    let zone: TimeZone
    let disclose: () -> Void
    /// Opens the timeline on an attempt chosen from the summary.
    let follow: (String) -> Void
    let select: (String) -> Void
    let toggle: (String) -> Void
    /// Follows a link, with the anchor of the control it was followed from (S-196).
    let open: (ActivityModel.Link, String) -> Void
    /// Keyboard focus over the links, by anchor; nil in a capture.
    let focus: FocusState<String?>.Binding?
    let show: () -> Void
    /// Opens Replay run from a dispatch or wait, or nil where replay cannot run.
    var replay: ((ActivityModel.Event) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if isOpen {
                ForEach(group.sections) { section in
                    VStack(alignment: .leading, spacing: 6) {
                        if let attempt = section.attempt {
                            AttemptHeader(
                                attempt: attempt, selected: place.selection == attempt.execution,
                                continued: group.continuation(after: section)?.number,
                                unavailable: section.unavailable, focus: focus,
                                select: { select(attempt.execution) }) {
                                if let link = section.link(project: group.project) {
                                    open(link, ActivityPlace.anchor(attempt: attempt.execution))
                                }
                            }
                        }
                        ForEach(section.events) { event in
                            EventRow(event: event, isFinal: group.final?.id == event.id, zone: zone,
                                     link: section.link(of: event), unavailable: section.unavailable(of: event),
                                     expanded: place.expanded.contains(event.id),
                                     toggle: { toggle(event.id) },
                                     open: { open($0, ActivityPlace.anchor(event: event.id)) }, focus: focus,
                                     replay: replay.flatMap { replay in
                                         ActivityReplay(opening: event) == nil ? nil : { replay(event) }
                                     })
                                .padding(.leading, section.attempt == nil ? 0 : DecisionLogLayout.attemptIndent)
                        }
                    }
                }
            } else if !group.attempts.isEmpty {
                AttemptComparison(attempts: group.attempts, selection: place.selection, select: follow)
                    .probedFrame("activity.summary.\(group.id)")
            } else if let latest = group.events.last {
                // No stored attempt to sum up: the newest event, in one line.
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(ActivityStrings.kind(latest))
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                    Text(verbatim: ActivityTimelineStrings.time(latest, timeZone: zone))
                        .foregroundStyle(Palette.textSecondary)
                    Text(verbatim: latest.text)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .typeStyle(.body)
            }
        }
        .padding(Surfaces.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
        .probedFrame("activity.item.\(group.id)")
    }

    /// The disclosure, the item's name opening it in Projects, then its counts and final result,
    /// which move below the name where the width cannot hold both.
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button(action: disclose) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.textSecondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Sit on the name's line rather than lowering it to the frame's bottom edge.
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            .help(ActivityTimelineStrings.disclosure(open: isOpen))
            .accessibilityLabel(ActivityTimelineStrings.disclosure(open: isOpen))
            .accessibilityValue(ActivityTimelineStrings.spoken(group))
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    name
                    Spacer(minLength: 12)
                    summary
                }
                VStack(alignment: .leading, spacing: 4) {
                    name
                    summary
                }
            }
        }
    }

    private var name: some View {
        Button(action: show) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: group.title == nil ? group.item : group.number)
                    .typeStyle(.detail)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                if let title = group.title {
                    Text(verbatim: title)
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .buttonStyle(.plain)
        .help(canOpen ? DecisionLogStrings.string("decisions.action.show") : "")
        .accessibilityHint(canOpen ? DecisionLogStrings.string("decisions.action.show") : "")
    }

    private var summary: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(WorkspaceStrings.attempts(group.attempts.count))
            Text(ActivityStrings.count(group.events.count))
            Text(ActivityTimelineStrings.final(group))
                .fontWeight(group.final == nil ? .regular : .semibold)
                .foregroundStyle(group.final == nil ? Palette.textSecondary : Palette.textPrimary)
        }
        .typeStyle(.body)
        .foregroundStyle(Palette.textSecondary)
        .lineLimit(1)
        .truncationMode(.tail)
    }
}

/// Every attempt at an item side by side: its number, what it came to, its account and the reason
/// for its latest step. Choosing one opens the item's timeline on it (S-179).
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

/// An attempt's header above its events: number, state, account and run, selecting it; where it
/// was handed off, the attempt that continued it; why its evidence is incomplete, said once; and
/// its one View result.
private struct AttemptHeader: View {
    let attempt: ActivityModel.Attempt
    let selected: Bool
    /// The attempt a hand-off continued this one in, if any (S-179).
    let continued: Int?
    let unavailable: ActivityModel.Unavailable?
    /// Keyboard focus over Activity's links, by anchor (S-196); nil in a capture.
    let focus: FocusState<String?>.Binding?
    let select: () -> Void
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // One line where it fits; in a narrow page (B-36) the hand-off and View result move
            // below the attempt rather than squeezing its number and state out of sight.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    choice
                    Spacer(minLength: 0)
                    links
                }
                VStack(alignment: .leading, spacing: 4) {
                    choice
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        links
                    }
                    .padding(.leading, 26)
                }
            }
            if let unavailable {
                Label(ActivityStrings.unavailable(unavailable), systemImage: "info.circle")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 26)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(selected ? Palette.raised : Palette.surface,
                    in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .id(ActivityPlace.anchor(attempt: attempt.execution))
        .probedFrame("activity.header.\(attempt.execution)")
    }

    /// The attempt's number, state, account and run, selecting it.
    private var choice: some View {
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
                    .truncationMode(.middle)
                    // Shortened in the middle as the line needs, so it never moves the links below.
                    .frame(minWidth: 0, idealWidth: DecisionLogLayout.runWidth, alignment: .leading)
                    .layoutPriority(-1)
            }
            .typeStyle(.body)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(ActivityStrings.text("workspace.activity.attempt.select"))
    }

    /// The attempt that continued this one, then its one View result.
    @ViewBuilder private var links: some View {
        if let continued {
            Label(ActivityTimelineStrings.continued(continued), systemImage: "arrow.turn.down.right")
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .fixedSize()
        }
        LinkButton(title: WorkspaceStrings.text("workspace.result.view"), symbol: "doc.text.magnifyingglass",
                   anchor: ActivityPlace.anchor(attempt: attempt.execution), focus: focus, action: open)
    }
}

/// One event in a timeline: its role's mark, its local time, what happened and for which account,
/// the reason or ruling as recorded, a hand-off or final result said as such, where it leads or why
/// its evidence cannot be opened, and its technical evidence, exact time included, on request.
private struct EventRow: View {
    let event: ActivityModel.Event
    /// Whether this is the item's final result (S-179).
    let isFinal: Bool
    let zone: TimeZone
    /// Where the row leads; nil where the attempt's header already links its result (S-179).
    let link: ActivityModel.Link?
    let unavailable: ActivityModel.Unavailable?
    let expanded: Bool
    let toggle: () -> Void
    let open: (ActivityModel.Link) -> Void
    /// Keyboard focus over Activity's links, by anchor (S-196); nil in a capture.
    let focus: FocusState<String?>.Binding?
    /// Replay run, for a dispatch or wait (S-151).
    var replay: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                // Time, kind and event side by side where they fit; in a narrow page (B-36) the
                // time sits above the kind and the event, so nothing runs under the window's edge.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        RoleMark(role: event.role, isFinal: isFinal)
                        time.frame(width: DecisionLogLayout.timeWidth, alignment: .leading)
                        kind.frame(width: DecisionLogLayout.kindWidth, alignment: .leading)
                        detail.frame(minWidth: 0, idealWidth: DecisionLogLayout.eventWidth, maxWidth: .infinity,
                                     alignment: .leading)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        RoleMark(role: event.role, isFinal: isFinal)
                        VStack(alignment: .leading, spacing: 4) {
                            time
                            kind
                            detail
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(spoken)
                if let link {
                    LinkButton(title: ActivityStrings.link(link), symbol: ActivityStrings.symbol(link),
                               anchor: ActivityPlace.anchor(event: event.id), focus: focus) { open(link) }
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
                EventDetails(event: event)
                    .padding(.leading, DecisionLogLayout.markWidth + DecisionLogLayout.timeWidth + 24)
            }
        }
        .accessibilityIdentifier("activity.\(event.id)")
        .id("activity.\(event.id)")
        .probedFrame("activity.\(event.id)")
    }

    private var time: some View {
        Text(verbatim: ActivityTimelineStrings.time(event, timeZone: zone))
            .typeStyle(.body)
            .monospacedDigit()
            .foregroundStyle(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var kind: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ActivityStrings.kind(event))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
            if case .routing = event.kind {
                AccountLabel(account: event.account)
            }
        }
    }

    /// What happened: a hand-off or final result said as such, the state or the text as recorded,
    /// and why its evidence cannot be opened.
    private var detail: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isFinal || event.role == .handoff {
                RoleBadge(isFinal: isFinal)
            }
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
            if let unavailable {
                Label(ActivityStrings.unavailable(unavailable), systemImage: "info.circle")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The row as spoken: a final result or hand-off said first, then the event as recorded.
    private var spoken: String {
        let said = ActivityStrings.spoken(event)
        if isFinal { return ActivityTimelineStrings.text("followup.activity.final") + ", " + said }
        if event.role == .handoff { return ActivityTimelineStrings.text("followup.activity.handoff") + ", " + said }
        return said
    }
}

/// An event's place in its timeline, drawn as a mark: a start, a hand-off's turn, an end, an
/// outcome's flag, filled for the final result, or a dot for anything else.
private struct RoleMark: View {
    let role: ActivityModel.Role
    let isFinal: Bool

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(isFinal || role == .handoff ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Palette.textSecondary))
            .frame(width: DecisionLogLayout.markWidth)
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch role {
        case .start: "play.circle"
        case .handoff: "arrow.turn.down.right"
        case .end: "stop.circle"
        case .outcome: isFinal ? "flag.checkered" : "flag"
        case .note: "circle.fill"
        }
    }
}

/// "Final result", filled, or "Hand-off", outlined, so a hand-off never reads as where the item
/// ended (S-179).
private struct RoleBadge: View {
    let isFinal: Bool

    var body: some View {
        Text(ActivityTimelineStrings.text(isFinal ? "followup.activity.final" : "followup.activity.handoff"))
            .font(.caption.weight(.semibold))
            .foregroundStyle(isFinal ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.accentColor))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background {
                if isFinal {
                    Capsule().fill(Color.accentColor)
                } else {
                    Capsule().strokeBorder(Color.accentColor, lineWidth: 1)
                }
            }
            .accessibilityHidden(true)
    }
}

/// An event's technical evidence: its exact recorded time (S-179), then each field's label and its
/// value exactly as recorded.
private struct EventDetails: View {
    let event: ActivityModel.Event

    private var rows: [(label: String, value: String)] {
        // An ended attempt already carries its exact start and end.
        let recorded = event.kind == .attempt ? [] : [
            (ActivityTimelineStrings.text("followup.activity.detail.recorded"), ResultTime.text(event.at)),
        ]
        return recorded + event.details.map { (ActivityStrings.detail($0.key), $0.value) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: row.label)
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(width: DecisionLogLayout.detailLabelWidth, alignment: .leading)
                    Text(verbatim: row.value)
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
    /// The anchor keyboard focus names this link by (S-196), or nil for a link focus never returns to.
    var anchor: String? = nil
    var focus: FocusState<String?>.Binding? = nil
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            Label(title, systemImage: symbol)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .font(.callout.weight(.semibold))
        .foregroundStyle(Color.accentColor)
        .fixedSize()
        if let anchor, let focus {
            button.focused(focus, equals: anchor).probedFrame("activity.link.\(anchor)")
        } else if let anchor {
            button.probedFrame("activity.link.\(anchor)")
        } else {
            button
        }
    }
}

/// Nothing recorded yet, or nothing the filters keep, with Reset filters: centred on the page with
/// a symbol, so it reads as the page's state rather than a missing row (S-179).
private struct ActivityEmpty: View {
    let state: DecisionLogEmptyState
    let reset: () -> Void

    var body: some View {
        VStack(alignment: .center, spacing: 8) {
            Image(systemName: state == .noMatch ? "line.3.horizontal.decrease.circle" : "clock.arrow.circlepath")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
            Text(ActivityStrings.text(ActivityStrings.emptyKey(state)))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(ActivityStrings.text(ActivityStrings.emptyKey(state) + ".detail"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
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
        .frame(maxWidth: DecisionLogLayout.emptyWidth)
        .padding(.vertical, 24)
        .probedFrame("activity.empty")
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
