import CroisquesseinKit
import SwiftUI

/// The decision log (S-36; SPEC.md, Main window): every decision with its reason, newest first,
/// filtered by run, item and account. Built from the snapshot's `DecisionsState` alone; a reason is
/// shown as logged, never rewritten. Choosing an entry shows its item on the board through the
/// window's `Navigation`; outside a window it jumps nowhere.
///
/// A capture has no pointer and no menus, so `capture --filter` stands in for the filters chosen.
public struct DecisionLogView: View {
    public let snapshot: CroisquesseinSnapshot
    @Environment(\.navigation) private var navigation
    @Environment(\.drawsForCapture) private var drawsForCapture
    @Environment(\.decisionLogFilter) private var captureFilter
    /// The filters chosen in the window; nil until one is, when the capture's (none) applies.
    @State private var chosen: DecisionLogFilter?

    public init(snapshot: CroisquesseinSnapshot) {
        self.snapshot = snapshot
    }

    public var body: some View {
        // A run's link filters by run; an item's history link (S-137) filters by item.
        let linked = navigation?.item.map { key in
            Navigation.historyItem(in: key).map { DecisionLogFilter(item: $0) } ?? DecisionLogFilter(run: key)
        }
        let model = DecisionLogViewModel(decisions: snapshot.decisions, filter: chosen ?? linked ?? captureFilter)
        let content = VStack(alignment: .leading, spacing: DecisionLogLayout.sectionGap) {
            DecisionLogHeader(model: model, hasResults: snapshot.results != nil) {
                navigation?.show(Navigation.projects)
                navigation?.showsResults = true
            }
            if model.total > 0 {
                FilterBar(model: model, interactive: !drawsForCapture) { chosen = $0 }
            }
            if let empty = model.emptyState {
                DecisionLogEmpty(state: empty)
            } else {
                VStack(alignment: .leading, spacing: DecisionLogLayout.rowGap) {
                    ForEach(model.entries) { entry in
                        let result = snapshot.decisions.decisions.indices.contains(entry.id)
                            ? ActivityResultLink.result(for: snapshot.decisions.decisions[entry.id], in: snapshot.results)
                            : nil
                        DecisionRow(entry: entry, canJump: navigation != nil, result: result.map { result in
                            { navigation?.open(result: result.execution, project: result.repository) }
                        }) {
                            if let navigation { DecisionLogViewModel.choose(entry, in: navigation) }
                        }
                    }
                }
            }
        }
        .padding(DecisionLogLayout.margin)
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
        .onChange(of: navigation?.item) { _, _ in chosen = nil }
    }
}

/// The decision log's spacing, in points.
enum DecisionLogLayout {
    static let margin: CGFloat = 28
    static let sectionGap: CGFloat = 18
    static let rowGap: CGFloat = 10
    static let stripeWidth: CGFloat = 6
    /// The width of the time column, wide enough for `2026-12-11 09:14:05Z` in the detail style.
    static let timeWidth: CGFloat = 150
    /// The width of the item column.
    static let itemWidth: CGFloat = 64
    /// The width of the kind and account column.
    static let kindWidth: CGFloat = 120
    /// The room kept beside a reason for an entry's View result link (S-137).
    static let resultLinkWidth: CGFloat = 130
}

private struct DecisionLogHeader: View {
    let model: DecisionLogViewModel
    /// Whether the store's results can be opened from here (S-137).
    var hasResults = false
    var openResults: () -> Void = {}

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(DecisionLogStrings.string("decisions.title"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
            if model.total > 0 {
                Text(model.filter.isEmpty
                     ? DecisionLogStrings.count(model.total)
                     : DecisionLogStrings.filteredCount(model.entries.count, of: model.total))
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

/// The run, item and account filters, each "All" until set, and Clear filters once any is.
private struct FilterBar: View {
    let model: DecisionLogViewModel
    /// False in a capture, which draws each filter as it stands without its menu.
    let interactive: Bool
    let change: (DecisionLogFilter) -> Void

    var body: some View {
        HStack(spacing: 10) {
            FilterControl(
                labelKey: "decisions.filter.run", value: model.filter.run, choices: model.runs.map { ($0, $0) },
                interactive: interactive) { run in
                var filter = model.filter
                filter.run = run
                change(filter)
            }
            FilterControl(
                labelKey: "decisions.filter.item", value: model.filter.item, choices: model.items.map { ($0, $0) },
                interactive: interactive) { item in
                var filter = model.filter
                filter.item = item
                change(filter)
            }
            FilterControl(
                labelKey: "decisions.filter.account", value: model.filter.account?.displayName,
                choices: model.accounts.map { ($0.rawValue, $0.displayName) }, interactive: interactive) { name in
                var filter = model.filter
                filter.account = name.flatMap(Provider.init(rawValue:))
                change(filter)
            }
            if interactive, !model.filter.isEmpty {
                Button(DecisionLogStrings.string("decisions.filter.clear")) { change(.none) }
                    .buttonStyle(.link)
                    .typeStyle(.body)
            }
            Spacer(minLength: 0)
        }
    }
}

/// One filter: its label and value on a raised chip, the value "All" while it is off. In the
/// window the chip opens a menu of "All" and every choice the log names.
private struct FilterControl: View {
    let labelKey: String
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
            Text(DecisionLogStrings.string(labelKey))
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

/// One decision: its account's hue down the edge and on its dot (`textSecondary` for a decision
/// that sent the item nowhere), the time and item in the monospaced detail style, what was decided and for which
/// account, then the reason as logged.
private struct DecisionRow: View {
    let entry: DecisionEntryModel
    let canJump: Bool
    /// Opens the stored attempt the entry speaks of (S-137); nil when the store holds none.
    var result: (() -> Void)?
    let jump: () -> Void

    var body: some View {
        Button(action: jump) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(verbatim: entry.timeText)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: DecisionLogLayout.timeWidth, alignment: .leading)
                Text(verbatim: entry.item)
                    .typeStyle(.detail)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .frame(width: DecisionLogLayout.itemWidth, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.kindText())
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(entry.hue ?? Palette.textSecondary)
                            .frame(width: 8, height: 8)
                        Text(entry.accountText())
                            .typeStyle(.body)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
                .frame(width: DecisionLogLayout.kindWidth, alignment: .leading)
                Text(verbatim: entry.reason)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, result == nil ? 0 : DecisionLogLayout.resultLinkWidth)
            }
            .padding(Surfaces.padding)
            .padding(.leading, DecisionLogLayout.stripeWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) {
                Rectangle()
                    .fill(entry.hue ?? Palette.textSecondary)
                    .frame(width: DecisionLogLayout.stripeWidth)
            }
            .background(Palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        // Never disabled: a disabled button draws dimmed, and the log must read at full strength
        // even where there is nowhere to jump to; the jump itself does nothing then.
        .buttonStyle(.plain)
        .help(canJump ? DecisionLogStrings.string("decisions.action.show") : "")
        .accessibilityHint(canJump ? DecisionLogStrings.string("decisions.action.show") : "")
        .accessibilityIdentifier("decision.\(entry.id)")
        // Its own target beside the row, never a button inside the row's button.
        .overlay(alignment: .topTrailing) {
            if let result {
                Button(action: result) {
                    Label(WorkspaceStrings.text("workspace.result.view"), systemImage: "doc.text.magnifyingglass")
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(Surfaces.padding)
            }
        }
    }
}

private struct DecisionLogEmpty: View {
    let state: DecisionLogEmptyState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(DecisionLogStrings.string(state.titleKey))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
            Text(DecisionLogStrings.string(state.detailKey))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
    }
}

private struct DecisionLogFilterKey: EnvironmentKey {
    static let defaultValue = DecisionLogFilter.none
}

extension EnvironmentValues {
    /// The filters a capture draws the decision log with (`capture --filter`), since a capture has
    /// no menus. None in the window, where the menus decide.
    public var decisionLogFilter: DecisionLogFilter {
        get { self[DecisionLogFilterKey.self] }
        set { self[DecisionLogFilterKey.self] = newValue }
    }
}
