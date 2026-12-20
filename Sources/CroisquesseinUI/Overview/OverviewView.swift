import CroisquesseinKit
import SwiftUI

/// Overview (S-161): the first local destination. Exceptions come first: the service's state when
/// it is not current, what needs a person, and the projects that hold work back, heaviest first.
/// Then running and scheduled work, accounts, the other projects and the morning summary. Every
/// count is a button that opens the list holding exactly what it counted; the project last open
/// stays marked, with a way back into it. A capture draws `\.captureMemory`'s project as the last.
struct OverviewView: View {
    let snapshot: CroisquesseinSnapshot
    @Environment(\.navigation) private var navigation
    @Environment(\.workspaceStatus) private var status
    @Environment(\.captureMemory) private var captureMemory
    @Environment(\.morningSummaryMinute) private var morningMinute
    @Environment(\.drawsForCapture) private var drawsForCapture

    private var model: OverviewModel {
        OverviewModel(snapshot: snapshot, status: status,
                      lastProject: navigation?.lastProject ?? captureMemory?.project, morningMinute: morningMinute)
    }

    private func open(_ link: OverviewModel.Link) {
        OverviewModel.open(link, in: navigation)
    }

    var body: some View {
        let model = model
        let content = VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text(OverviewStrings.text("workspace.overview.title"))
                    .typeStyle(.title)
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                if let last = model.lastProject {
                    OverviewLinkButton(title: OverviewStrings.continueIn(name(last, model)), symbol: "arrow.uturn.forward") {
                        open(.project(last))
                    }
                }
            }
            HealthLine(model: model)
            // Before the service first answers there is nothing to count: zeros would read as
            // clean idle, so only the missing service shows.
            if model.health != .missing { figures(model) }
        }
        .padding(PageLayout.margin)
        Group {
            if drawsForCapture {
                content.frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
            } else {
                ScrollView { content }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
    }

    @ViewBuilder private func figures(_ model: OverviewModel) -> some View {
        HStack(alignment: .top, spacing: Surfaces.gap) {
            OverviewPanel(title: InboxStrings.string("inbox.title"), role: model.requests > 0 ? .attention : nil) {
                OverviewLinkButton(title: OverviewStrings.requests(model.requests), symbol: "tray", action: { open(.inbox) })
                // S-185: the questions the user can answer, apart from the work waiting on decisions,
                // which need not have one. Each opens exactly what it counts.
                OverviewLinkButton(title: PolishProjectsStrings.questions(model.questions), symbol: "questionmark.bubble") {
                    open(.decisions)
                }
                .probedFrame("overview.questions")
                VStack(alignment: .leading, spacing: 3) {
                    OverviewLinkButton(title: PolishProjectsStrings.blocked(model.blocked.count),
                                       symbol: BoardStatus.waitingOnDecision.symbol) { open(OverviewModel.blockedLink) }
                    if model.unanswerable > 0 {
                        Text(PolishProjectsStrings.unanswerable(model.unanswerable))
                            .typeStyle(.detail)
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 10)
                    }
                }
                .accessibilityElement(children: .combine)
                .probedFrame("overview.blocked")
            }
            OverviewPanel(title: OverviewStrings.text("workspace.overview.work"),
                          role: model.running > 0 ? .running : model.capacity.isBlocked ? .attention : nil) {
                OverviewLinkButton(title: OverviewStrings.running(model.running), symbol: StatusRole.running.symbol) {
                    open(.sessions)
                }
                OverviewLinkButton(title: OverviewStrings.scheduled(model.scheduled), symbol: "calendar.badge.clock") {
                    open(.sessions)
                }
                // S-171: eligibility, then whether anything can start, then the next row, apart.
                OverviewLinkButton(title: PolishProjectsStrings.eligible(model.ready), symbol: BoardStatus.eligible.symbol) {
                    open(.list(project: nil, state: .eligible))
                }
                .probedFrame("overview.eligible")
                capacity(model)
                if let next = model.next {
                    OverviewLinkButton(title: PolishProjectsStrings.next(nextTarget(next, model)),
                                       symbol: "arrow.right.circle") { open(.item(next.id)) }
                        .probedFrame("overview.next")
                }
            }
            OverviewPanel(title: AccountsStrings.string("accounts.title"),
                          role: model.accounts > 0 && model.available == 0 ? .cooling : nil) {
                OverviewLinkButton(title: OverviewStrings.accounts(model.available, of: model.accounts),
                                   symbol: "gauge.with.dots.needle.67percent") { open(model.accountsLink) }
                if model.unread > 0 {
                    Text(OverviewStrings.unread(model.unread))
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
        }
        // S-171: the panels keep their whole height; what follows them scrolls, or a capture clips it.
        .fixedSize(horizontal: false, vertical: true)
        projects(model)
        summary(model)
    }

    /// "B-26 in alpha": the next row's number and its project.
    private func nextTarget(_ row: ProjectsListModel.Row, _ model: OverviewModel) -> String {
        String(format: WorkspaceStrings.text("workspace.row.project"), row.number, name(row.repository, model))
    }

    /// S-171: what the eligible rows can do now. A verified count is a fact, not a link, since no
    /// list holds exactly those rows; every account refusing names each reason with its remedy,
    /// linked to that account; an unknown capacity adds nothing to eligible and Next in queue.
    @ViewBuilder private func capacity(_ model: OverviewModel) -> some View {
        switch model.capacity {
        case let .verified(startable, account):
            Label(PolishProjectsStrings.startable(startable, on: account), systemImage: StatusRole.landed.symbol)
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .probedFrame("overview.startable")
        case .blocked(let blockers):
            ForEach(blockers) { blocker in
                let words = PolishProjectsStrings.blocker(blocker, now: snapshot.now)
                VStack(alignment: .leading, spacing: 3) {
                    OverviewLinkButton(title: words.reason, symbol: blocker.symbol) { open(.follow(blocker.route)) }
                    if let remedy = words.remedy {
                        Text(verbatim: remedy)
                            .typeStyle(.detail)
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 10)
                    }
                }
                .accessibilityElement(children: .combine)
                .probedFrame("overview.\(blocker.id)")
            }
        case .unknown:
            EmptyView()
        }
    }

    private func name(_ repository: String, _ model: OverviewModel) -> String {
        ProjectName.short(repository, among: model.projects.map(\.repository))
    }

    @ViewBuilder private func projects(_ model: OverviewModel) -> some View {
        SectionTitle(text: OverviewStrings.text("workspace.overview.projects"))
        if model.exceptions.isEmpty {
            OverviewEmpty(text: OverviewStrings.text("workspace.overview.projects.none"), role: .landed)
                .probedFrame("overview.projects.none")
        } else {
            VStack(spacing: 8) {
                ForEach(model.exceptions) { project in
                    ProjectLine(project: project, name: name(project.repository, model), open: open)
                }
            }
        }
        if !model.quiet.isEmpty {
            SectionTitle(text: OverviewStrings.text("workspace.overview.projects.quiet"))
            VStack(spacing: 8) {
                ForEach(model.quiet) { project in
                    ProjectLine(project: project, name: name(project.repository, model), open: open)
                }
            }
        }
    }

    @ViewBuilder private func summary(_ model: OverviewModel) -> some View {
        SectionTitle(text: OverviewStrings.text("workspace.overview.summary"))
        if let summary = model.summary {
            VStack(alignment: .leading, spacing: 10) {
                Text(OverviewStrings.period(summary))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                ForEach(Array(model.summaryLines.enumerated()), id: \.offset) { _, entry in
                    SummaryLineView(entry: entry, open: open)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
        } else {
            OverviewEmpty(text: OverviewStrings.text("workspace.overview.summary.unavailable"), role: .waiting)
                .probedFrame("overview.summary.none")
        }
    }
}

/// The service's state: never reached, stale or current, and clean idle when nothing waits.
private struct HealthLine: View {
    let model: OverviewModel

    var body: some View {
        let role: StatusRole = switch model.health {
        case .missing: .failed
        case .stale: .attention
        case .current: model.isCleanIdle ? .landed : .running
        }
        VStack(alignment: .leading, spacing: 4) {
            Label {
                // S-185: the window's header names the refresh time, so this line does not repeat it.
                Text(PolishProjectsStrings.health(model.health, timed: model.namesRefreshTime))
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: role.symbol).foregroundStyle(role.role)
            }
            .typeStyle(.body)
            .fontWeight(.semibold)
            if model.isCleanIdle {
                Text(OverviewStrings.text("workspace.overview.health.idle"))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// S-185: a section with nothing in it, centred in its own surface so it reads as a state, not a
/// stray line: its symbol and words, never colour alone.
private struct OverviewEmpty: View {
    let text: String
    let role: StatusRole

    var body: some View {
        Label {
            Text(text)
                .foregroundStyle(Palette.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: role.symbol).foregroundStyle(role.role)
        }
        .typeStyle(.body)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 18)
        .padding(.horizontal, 16)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .typeStyle(.detail)
            .fontWeight(.semibold)
            .foregroundStyle(Palette.textSecondary)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A summary panel: its heading, then its counts, each a link.
private struct OverviewPanel<Content: View>: View {
    let title: String
    let role: StatusRole?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if let role {
                    Image(systemName: role.symbol).foregroundStyle(role.role)
                }
                Text(title)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(2)
            }
            .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .padding(16)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
    }
}

/// A count that opens its list: its symbol and words, never colour alone, at least 28 points high.
struct OverviewLinkButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    init(title: String, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .foregroundStyle(Color.accentColor)
                // S-185: a long reason in a narrow panel wraps in full rather than being cut off.
                Text(title)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.textSecondary)
            }
            .typeStyle(.body)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .frame(minHeight: 28)
            .background(Palette.raised, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isLink)
    }
}

/// One project: its name and the last-opened mark, then each held state and its requests as links.
/// S-185: and its ready rows and every other state they are in, so the counts add up to its total.
/// The counts stay on the name's line while they fit, and wrap under it before anything clips.
private struct ProjectLine: View {
    let project: OverviewModel.Project
    let name: String
    let open: (OverviewModel.Link) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 10) {
                heading
                Spacer(minLength: 8)
                HStack(spacing: 8) { counts }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    heading
                    Spacer(minLength: 0)
                }
                WrappingRow(spacing: 8, lineSpacing: 6) { counts }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .overlay(alignment: .leading) {
            if project.isLast {
                Rectangle().fill(Color.accentColor).frame(width: 3).padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder private var heading: some View {
        Button {
            open(.list(project: project.repository, state: nil))
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .foregroundStyle(Color.accentColor)
                Text(verbatim: name)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(WorkspaceStrings.items(project.total))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(OverviewStrings.openProject(name))
        if project.isLast {
            Text(OverviewStrings.text("workspace.overview.project.last"))
                .typeStyle(.detail)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.18), in: Capsule())
                .fixedSize()
        }
    }

    @ViewBuilder private var counts: some View {
        ForEach(project.held) { held in
            OverviewLinkButton(title: OverviewStrings.held(held), symbol: held.state.symbol) {
                open(.list(project: project.repository, state: held.state))
            }
            .fixedSize()
        }
        if project.requests > 0 {
            // The Inbox has no project filter, so this count is a fact, not a link: the
            // requests total above opens them, each once.
            Label(OverviewStrings.projectRequests(project.requests), systemImage: "tray")
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .overlay(Capsule().strokeBorder(Palette.raised))
                .fixedSize()
        }
        if !project.needsAttention || project.ready > 0 {
            OverviewLinkButton(title: WorkspaceStrings.ready(project.ready), symbol: BoardStatus.eligible.symbol) {
                open(.list(project: project.repository, state: .eligible))
            }
            .fixedSize()
        }
        ForEach(project.residual) { other in
            OverviewLinkButton(title: OverviewStrings.held(other), symbol: other.state.symbol) {
                open(.list(project: project.repository, state: other.state))
            }
            .fixedSize()
        }
    }
}

/// One morning summary line: a count heading the items it counted, an item opening its record,
/// or a figure. Items sit indented under their count.
private struct SummaryLineView: View {
    let entry: OverviewModel.SummaryLine
    let open: (OverviewModel.Link) -> Void

    var body: some View {
        let text = MorningSummaryText.text(entry.line)
        switch entry.line {
        case .landedItem, .parkedItem:
            if let link = entry.link {
                OverviewLinkButton(title: text, symbol: symbol) { open(link) }
                    .padding(.leading, 18)
            }
        default:
            if let link = entry.link {
                OverviewLinkButton(title: text, symbol: symbol) { open(link) }
            } else {
                Label {
                    Text(text).foregroundStyle(Palette.textPrimary)
                } icon: {
                    Image(systemName: symbol).foregroundStyle(Palette.textSecondary)
                }
                .typeStyle(.body)
                .fontWeight(isCount ? .semibold : .regular)
            }
        }
    }

    private var isCount: Bool {
        switch entry.line {
        case .landed, .parked: true
        default: false
        }
    }

    private var symbol: String {
        switch entry.line {
        case .quiet: "moon.zzz"
        case .landed, .landedItem: StatusRole.landed.symbol
        case .parked, .parkedItem: BoardStatus.parked.symbol
        case .inbox: "tray"
        case .reset: StatusRole.cooling.symbol
        case .tokens: "number"
        }
    }
}
