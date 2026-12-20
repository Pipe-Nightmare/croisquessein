import CroisquesseinKit
import SwiftUI

extension BoardCard: CardContent {
    package var tierLabel: String { BoardStrings.tier(tier) }
    package var placementLabel: String? { placement.map { BoardStrings.placement($0) } }
    package var goesFirst: Bool { placement == .first }
    package var journeyLine: String? { journey?.line() }
    package var failures: [String] { journey?.failingTests ?? [] }
}

// MARK: The full work item (S-133)

/// One selected row as the source supplied it (S-133): the uncut title, its status and routing
/// metadata, then the brief's prose, the completion criteria, the files it may change and where its
/// record lives. Everything comes from the work-source command; a brief locator alone is never read
/// as prose, and a detail the reader dropped shows why instead of any text.
public struct ItemInspectorModel: Equatable, Sendable {
    /// What the inspector can say about the brief's prose.
    public enum Brief: Equatable, Sendable {
        /// The source's prose, as written.
        case prose(String)
        /// The source answered at the row's revision with no prose for it.
        case emptyAtSource
        /// The source gave only where the brief is: that locator, never read as prose.
        case locatorOnly(String)
        /// The source's detail was dropped, with why; nothing stands in for it.
        case rejected(QueueItem.DetailWarning)
        /// No detail and no locator: the row names only a skill.
        case none
    }

    /// How current the row is: the queue read's age, and after a failed read, why.
    public enum Read: Equatable, Sendable {
        /// The last read succeeded; its age, when the snapshot says when it was taken.
        case fresh(age: TimeInterval?)
        /// The latest read failed; the row is the last good read's, `age` old.
        case stale(age: TimeInterval, failure: String)
    }

    public let id: String
    /// The project's own number, or the queue key when it gives none.
    public let number: String
    public let title: String
    public let repository: String
    public let status: BoardStatus
    public let lane: String
    public let version: String
    public let kind: QueueItem.ItemClass
    public let tier: QueueItem.Tier
    public let size: QueueItem.Size?
    public let placement: QueueItem.Placement?
    /// The worker the advice suggests: `default` once any routing warning stands.
    public let suggestedWorker: QueueItem.WorkerTier?
    public let tierSource: QueueItem.TierSource?
    public let complexityHint: QueueItem.ComplexityHint?
    public let routingWarnings: [QueueItem.RoutingWarning]
    public let revision: String?
    public let skill: String?
    public let landing: String
    public let brief: Brief
    /// The completion criteria, in the source's order; empty when none were supplied.
    public let criteria: [String]
    /// The paths the item may change.
    public let files: [String]
    /// Where the record lives: the detail's source, else the row's brief locator.
    public let source: String?
    /// The open items and decisions the row waits on.
    public let waits: [String]
    public let read: Read

    /// The inspector for `id` in `snapshot`'s queue, or nil when nothing is selected or the queue
    /// does not hold it.
    public init?(snapshot: CroisquesseinSnapshot, item id: String?) {
        guard let id, let item = snapshot.queue.items.first(where: { $0.id == id }) else { return nil }
        let board = BoardViewModel(queue: snapshot.queue, now: snapshot.now, journeys: snapshot.journeys, landing: snapshot.landing)
        self.id = item.id
        number = item.shownID
        title = item.title
        repository = item.repository
        status = board.card(item.id)?.status ?? .eligible
        lane = item.lane
        version = item.version
        kind = item.itemClass
        tier = item.tier
        size = item.size
        placement = item.placement
        suggestedWorker = item.suggestedWorkerTier
        tierSource = item.tierSource
        complexityHint = item.complexityHint
        routingWarnings = item.routingWarnings
        revision = item.sourceRevision
        skill = item.skill
        landing = item.landing
        if let detail = item.detail {
            brief = detail.brief.map(Brief.prose) ?? .emptyAtSource
        } else if let warning = item.detailWarning {
            brief = .rejected(warning)
        } else if let locator = item.brief {
            brief = .locatorOnly(locator)
        } else {
            brief = .none
        }
        criteria = item.detail?.doneWhen ?? []
        files = item.ownedPaths
        source = item.detail?.source ?? item.brief
        waits = item.waitsOnItems + item.waitsOnDecisions
        let queueRead = snapshot.queue.queueRead
        if let stale = board.staleMark {
            read = .stale(age: stale.age, failure: stale.failure)
        } else {
            read = .fresh(age: snapshot.now.flatMap { now in queueRead.readAt.map { max(0, now.timeIntervalSince($0)) } })
        }
    }

    /// True when the latest read answered for the row at its revision with neither prose nor
    /// criteria: an empty source. A stale read never counts, since the source may have changed.
    public var sourceIsEmpty: Bool { !isStale && brief == .emptyAtSource && criteria.isEmpty }

    public var isStale: Bool {
        if case .stale = read { true } else { false }
    }

    /// Whether Work this item may lead to review: a ready row from a read that did not fail.
    public var canWork: Bool { status == .eligible && !isStale }

    /// S-170: the source supplied the title and nothing to read under it: no brief prose, no
    /// completion criteria and no files. The inspector then shows one notice with the reason and
    /// any source, in place of four empty sections. Nothing is written in for what is missing.
    /// `source` as a web address the inspector opens as a link, or nil for a path or anything else.
    public static func webAddress(_ source: String) -> URL? {
        guard let url = URL(string: source), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.isEmpty == false else { return nil }
        return url
    }

    public var isTitleOnly: Bool {
        if case .prose = brief { return false }
        return criteria.isEmpty && files.isEmpty
    }
}

/// The inspector beside Projects' list (S-133). Its header holds the row's one primary action,
/// Work this item, which leads to run review like Work project and is off for a row that is not
/// ready or whose read failed. Plain stacks, so captures draw it; the window scrolls it.
struct ItemInspector: View {
    let model: ItemInspectorModel
    /// Shown in the narrow layout, where the inspector replaces the list.
    var back: (() -> Void)?
    /// Back's words where they name the project the list keeps (S-163), else "Back to list".
    var backTitle: String?
    /// Whether the window can act at all: off after a failed refresh.
    var writesEnabled = true
    var work: (() -> Void)?
    /// S-134: what the item waits on and unblocks, its next step, account readiness and actions.
    var trace: ItemTraceModel?
    /// S-134: Back to the row a trace left, and its words, while the inspector shows a followed item.
    var traceBack: (title: String, action: () -> Void)?
    /// S-169: the followed item's project, the row the trace started from and how far back it is.
    var trail: TraceTrail?
    /// S-169: Return to queue beside the list; nil where the narrow layout's Back already does it.
    var returnToQueue: (() -> Void)?
    var traceHandlers = ItemTraceHandlers()
    /// Every repository in the queue, to name a linked row's project where numbers clash.
    var projects: [String] = []
    @Environment(\.drawsForCapture) private var drawsForCapture

    var body: some View {
        Group {
            if drawsForCapture {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
            } else {
                ScrollView(.vertical) {
                    content
                        .textSelection(.enabled)
                }
            }
        }
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(trail.map { PolishProjectsStrings.inspector($0) } ?? WorkspaceStrings.inspector(model.number))
        .probedFrame("inspector")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let back {
                Button(action: back) {
                    Label(backTitle ?? WorkspaceStrings.text("workspace.inspector.back"), systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .probedFrame("inspector.back")
                // Command-[ goes back along a trace first, when there is one.
                .keyboardShortcut(traceBack == nil ? KeyboardShortcut("[", modifiers: .command) : nil)
            }
            if let traceBack {
                TraceTrailBar(trail: trail, back: traceBack, returnToQueue: returnToQueue)
            }
            header
            Text(verbatim: model.title)
                .font(.system(size: TypeScale.body + 4, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .readingWidth()
                .accessibilityAddTraits(.isHeader)
                .probedFrame("inspector.title")
            readLine
                .probedFrame("inspector.read")
            if let trace {
                ItemTraceCallout(trace: trace, projects: projects, handlers: traceHandlers)
                    .probedFrame("inspector.next")
            }
            metadata(WorkspaceStrings.metadata(model).filter { !$0.isRouting })
            if model.isTitleOnly {
                titleOnlyNotice
            } else {
                section("workspace.inspector.brief") { briefBody.readingWidth() }
                section("workspace.inspector.doneWhen") { criteriaBody.readingWidth() }
                section("workspace.inspector.files") { filesBody }
                section("workspace.inspector.source") { sourceBody }
            }
            if let trace {
                // S-170: an item that waits on nothing and unblocks nothing leaves no empty gap.
                if !trace.waits.isEmpty || !trace.unblocks.isEmpty {
                    ItemTraceLists(trace: trace, projects: projects, handlers: traceHandlers)
                }
                ItemTraceActions(actions: trace.actions, handlers: traceHandlers)
            } else if !model.waits.isEmpty {
                section("workspace.inspector.waits") {
                    Text(verbatim: model.waits.joined(separator: ", "))
                        .typeStyle(.body)
                        .monospacedDigit()
                        .foregroundStyle(Palette.textPrimary)
                }
            }
            section("workspace.inspector.routing") {
                metadata(WorkspaceStrings.metadata(model).filter(\.isRouting))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// The number and status, then Work this item. S-169: a followed item leads with its project,
    /// and its review names the item and project; the action moves below where one line cannot hold it.
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                identity
                Spacer(minLength: 8)
                workButton
            }
            VStack(alignment: .leading, spacing: 10) {
                identity
                workButton
            }
        }
    }

    /// S-170: the status moves below the project and number where one line cannot hold it whole.
    private var identity: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                place
                status
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 12) { place }
                status
            }
        }
    }

    private var status: some View {
        StatusLine(status: model.status)
            .fixedSize()
            .probedFrame("inspector.status")
    }

    @ViewBuilder private var place: some View {
        if let project = trail?.target.project {
            Text(verbatim: project)
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize()
                .probedFrame("inspector.project")
        }
        Text(verbatim: model.number)
            .typeStyle(.body)
            .fontWeight(.semibold)
            .monospacedDigit()
            .foregroundStyle(Palette.textSecondary)
            .fixedSize()
            .probedFrame("inspector.number")
    }

    /// S-171: while something stops the start, the remedy leads and the review is secondary.
    var reviewIsSecondary: Bool { trace?.start?.isBlocked ?? false }

    @ViewBuilder private var workButton: some View {
        if model.status == .eligible {
            let button = Button {
                work?()
            } label: {
                Label(trail.map { PolishProjectsStrings.work($0) } ?? WorkspaceStrings.text("workspace.inspector.work"),
                      systemImage: "play.fill")
                    .lineLimit(1)
            }
            Group {
                if reviewIsSecondary {
                    button.buttonStyle(InspectorQuietStyle())
                } else {
                    button.buttonStyle(InspectorActionStyle())
                }
            }
            .fixedSize()
            .probedFrame("inspector.work")
            .disabled(!(model.canWork && !(trace?.actions.parked ?? false) && writesEnabled
                        && (work != nil || drawsForCapture)))
        }
    }

    @ViewBuilder private var readLine: some View {
        switch model.read {
        case .fresh(let age?):
            Label(WorkspaceStrings.read(age: age), systemImage: "checkmark.circle")
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
        case .fresh(nil):
            EmptyView()
        case .stale(let age, let failure):
            VStack(alignment: .leading, spacing: 4) {
                Label {
                    Text(WorkspaceStrings.staleRead(age: age))
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: StatusRole.attention.symbol)
                        .foregroundStyle(StatusRole.attention.role)
                }
                .typeStyle(.body)
                Text(verbatim: failure)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }

    /// Metadata three pairs to a line, each label above its value, so the brief stays in view.
    private func metadata(_ entries: [WorkspaceStrings.MetadataEntry]) -> some View {
        let lines = stride(from: 0, to: entries.count, by: 3).map { Array(entries[$0..<min($0 + 3, entries.count)]) }
        return Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 8) {
            ForEach(lines, id: \.first?.label) { line in
                GridRow {
                    ForEach(line, id: \.label) { entry in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: entry.label)
                                .foregroundStyle(Palette.textSecondary)
                            Text(verbatim: entry.value)
                                .foregroundStyle(Palette.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .typeStyle(.detail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func section<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(WorkspaceStrings.text(key))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var briefBody: some View {
        switch model.brief {
        case .prose(let prose):
            Text(verbatim: prose)
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        case .emptyAtSource:
            absence(WorkspaceStrings.text("workspace.inspector.brief.empty"))
        case .locatorOnly:
            absence(WorkspaceStrings.text("workspace.inspector.brief.locator"))
        case .rejected(let warning):
            Label(WorkspaceStrings.text("workspace.inspector.detail.\(warning.rawValue)"),
                  systemImage: StatusRole.attention.symbol)
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        case .none:
            absence(WorkspaceStrings.text("workspace.inspector.brief.none"))
        }
    }

    @ViewBuilder private var criteriaBody: some View {
        if model.criteria.isEmpty {
            absence(WorkspaceStrings.criteria(0))
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(model.criteria.enumerated()), id: \.offset) { _, criterion in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "checkmark.square")
                            .foregroundStyle(Palette.textSecondary)
                            .accessibilityHidden(true)
                        Text(verbatim: criterion)
                            .foregroundStyle(Palette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .typeStyle(.body)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(WorkspaceStrings.criteria(model.criteria.count))
            .accessibilityValue(model.criteria.joined(separator: "; "))
        }
    }

    @ViewBuilder private var filesBody: some View {
        if model.files.isEmpty {
            absence(WorkspaceStrings.files(0))
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text(WorkspaceStrings.files(model.files.count))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                ForEach(model.files, id: \.self) { path in
                    Text(verbatim: path)
                        .font(.system(size: TypeScale.detail, design: .monospaced))
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var sourceBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let source = model.source {
                sourceLine(source)
            } else {
                absence(WorkspaceStrings.text("workspace.inspector.source.none"))
            }
            if let revision = model.revision {
                Text(WorkspaceStrings.revision(revision))
                    .typeStyle(.detail)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Where the record lives: a link where it is a web address, else its path as text.
    @ViewBuilder private func sourceLine(_ source: String) -> some View {
        if let url = ItemInspectorModel.webAddress(source) {
            // A capture draws the link's face: `ImageRenderer` cannot draw a `Link`.
            let face = Label { Text(verbatim: source).fixedSize(horizontal: false, vertical: true) } icon: {
                Image(systemName: "link")
            }
                .typeStyle(.body)
                .foregroundStyle(Color.accentColor)
            if drawsForCapture {
                face
            } else {
                Link(destination: url) { face }
            }
        } else {
            Label { Text(verbatim: source).fixedSize(horizontal: false, vertical: true) } icon: {
                Image(systemName: "doc.text")
            }
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
        }
    }

    /// S-170: one compact notice for an item with only its title: what the source said, then where
    /// the record lives when it named one, as a link where it is a web address.
    private var titleOnlyNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(verbatim: PolishProjectsStrings.text("projects.titleOnly"))
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: model.brief.isRejected ? StatusRole.attention.symbol : "text.alignleft")
                    .foregroundStyle(model.brief.isRejected ? StatusRole.attention.role : Palette.textSecondary)
            }
            .typeStyle(.body)
            .accessibilityAddTraits(.isHeader)
            Text(verbatim: PolishProjectsStrings.titleOnlyReason(model.brief))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .probedFrame("inspector.titleOnly.reason")
            if let source = model.source {
                sourceLine(source)
                    .probedFrame("inspector.titleOnly.source")
            }
            if let revision = model.revision {
                Text(WorkspaceStrings.revision(revision))
                    .typeStyle(.detail)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .readingWidth()
        .accessibilityElement(children: .combine)
        .probedFrame("inspector.titleOnly")
    }

    private func absence(_ words: String) -> some View {
        Text(verbatim: words)
            .typeStyle(.body)
            .italic()
            .foregroundStyle(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension ItemInspectorModel.Brief {
    /// The source's detail was dropped.
    var isRejected: Bool {
        if case .rejected = self { true } else { false }
    }
}

extension View {
    /// S-170: prose keeps a comfortable line length in a wide inspector, leading-aligned.
    func readingWidth() -> some View {
        frame(maxWidth: ItemInspector.readingWidth, alignment: .leading)
    }
}

extension ItemInspector {
    /// The widest a line of the inspector's prose runs, in points: about 85 characters of body text.
    static let readingWidth: CGFloat = 680
}

/// Nothing selected: one line saying how to open a row's brief.
struct ItemInspectorPlaceholder: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "sidebar.right")
                .font(.system(size: TypeScale.numeral, weight: .regular))
                .foregroundStyle(Palette.textSecondary)
            Text(WorkspaceStrings.text("workspace.inspector.empty"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
    }
}

/// The inspector's primary action, drawn without an AppKit backing view so captures show it.
private struct InspectorActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

extension WorkspaceStrings {
    /// S-133's keys in the `Workspace` table: the inspector.
    public static let inspectorKeys = [
        "workspace.inspector", "workspace.inspector.empty", "workspace.inspector.back", "workspace.inspector.work",
        "workspace.inspector.project", "workspace.inspector.lane", "workspace.inspector.release",
        "workspace.inspector.kind", "workspace.inspector.tier", "workspace.inspector.size",
        "workspace.inspector.placement", "workspace.inspector.worker", "workspace.inspector.tierSource",
        "workspace.inspector.complexity", "workspace.inspector.skill", "workspace.inspector.landing",
        "workspace.inspector.brief", "workspace.inspector.doneWhen", "workspace.inspector.files",
        "workspace.inspector.source", "workspace.inspector.waits", "workspace.inspector.brief.empty",
        "workspace.inspector.brief.locator", "workspace.inspector.brief.none", "workspace.inspector.source.none",
        "workspace.inspector.detail.malformedDetail", "workspace.inspector.detail.mismatchedDetail",
        "workspace.inspector.count.criteria", "workspace.inspector.count.files", "workspace.inspector.revision",
        "workspace.inspector.read", "workspace.inspector.read.now", "workspace.inspector.stale",
        "workspace.inspector.worker.fast", "workspace.inspector.worker.default", "workspace.inspector.worker.warned",
        "workspace.inspector.tierSource.explicit", "workspace.inspector.tierSource.classDefault",
        "workspace.inspector.tierSource.unknown", "workspace.inspector.complexity.low",
        "workspace.inspector.complexity.standard", "workspace.inspector.size.small",
        "workspace.inspector.size.medium", "workspace.inspector.size.large", "workspace.inspector.routing",
    ]

    /// The inspector's spoken name: "Details for B-41".
    public static func inspector(_ number: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.inspector", bundle: bundle), number)
    }

    /// "No completion criteria supplied", "1 criterion", "3 criteria".
    public static func criteria(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.inspector.count.criteria", bundle: bundle), locale: locale, count)
    }

    /// "No files listed", "1 file", "3 files".
    public static func files(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.inspector.count.files", bundle: bundle), locale: locale, count)
    }

    /// "Revision 0123456789ab", the first twelve digits.
    public static func revision(_ revision: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.inspector.revision", bundle: bundle), String(revision.prefix(12)))
    }

    /// "Source read 2 minutes ago", or "Source read just now" under a minute.
    public static func read(age: TimeInterval, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        guard age >= 60 else { return text("workspace.inspector.read.now", bundle: bundle) }
        return String(format: text("workspace.inspector.read", bundle: bundle), locale: locale,
                      BoardStrings.duration(age, locale: locale))
    }

    /// "Stale: source read 5 minutes ago. Work is off until it answers again."
    public static func staleRead(age: TimeInterval, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.inspector.stale", bundle: bundle), locale: locale,
               BoardStrings.duration(age, locale: locale))
    }

    /// One metadata line: its label and value, both already in words.
    public struct MetadataEntry: Equatable, Sendable {
        public let label: String
        public let value: String
        /// How the item is routed and lands, shown after the brief; the rest says where it sits.
        public let isRouting: Bool

        public init(label: String, value: String, isRouting: Bool = false) {
            self.label = label
            self.value = value
            self.isRouting = isRouting
        }
    }

    /// The inspector's metadata, in order: where the item is, how it is sized and routed, and how it
    /// lands. A field the source left out is not listed. `boardBundle` holds the kind, tier and
    /// placement words, in the `Board` tables.
    public static func metadata(
        _ model: ItemInspectorModel, bundle: Bundle? = nil, boardBundle: Bundle? = nil, locale: Locale = .current
    ) -> [MetadataEntry] {
        let routing: Set = ["worker", "tierSource", "complexity", "skill", "landing"]
        func entry(_ key: String, _ value: String) -> MetadataEntry {
            MetadataEntry(label: text("workspace.inspector.\(key)", bundle: bundle), value: value,
                          isRouting: routing.contains(key))
        }
        var entries = [
            entry("project", model.repository),
            entry("lane", model.lane),
            entry("release", model.version),
            entry("kind", BoardStrings.className(model.kind, bundle: boardBundle)),
            entry("tier", BoardStrings.tier(model.tier, bundle: boardBundle, locale: locale)),
        ]
        if let size = model.size {
            entries.append(entry("size", text("workspace.inspector.size.\(size.rawValue)", bundle: bundle)))
        }
        if let placement = model.placement {
            entries.append(entry("placement", BoardStrings.placement(placement, bundle: boardBundle)))
        }
        if let worker = model.suggestedWorker {
            let words = text("workspace.inspector.worker.\(worker.rawValue)", bundle: bundle)
            entries.append(entry("worker", model.routingWarnings.isEmpty
                ? words : String(format: text("workspace.inspector.worker.warned", bundle: bundle), words)))
        }
        if let source = model.tierSource {
            entries.append(entry("tierSource", text("workspace.inspector.tierSource.\(source.rawValue)", bundle: bundle)))
        }
        if let hint = model.complexityHint {
            entries.append(entry("complexity", text("workspace.inspector.complexity.\(hint.rawValue)", bundle: bundle)))
        }
        if let skill = model.skill {
            entries.append(entry("skill", skill))
        }
        entries.append(entry("landing", model.landing))
        return entries
    }
}

// MARK: Target and trail (S-169)

/// Above a followed item (S-169): Back one step, naming the row and project it returns to, and
/// Return to queue, which unwinds the whole trail to the row the list was left at; below them,
/// where the trail started and, past one step, how many Backs lead there.
struct TraceTrailBar: View {
    let trail: TraceTrail?
    let back: (title: String, action: () -> Void)
    /// Nil where the narrow layout's own Back returns to the list.
    var returnToQueue: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 18) { buttons }
                VStack(alignment: .leading, spacing: 6) { buttons }
            }
            if let trail {
                Text(verbatim: Self.line(trail))
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .probedFrame("trail.from")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .probedFrame("trail")
    }

    /// "Followed from S-139 in alpha", and past one step "· 2 steps back to the queue".
    static func line(_ trail: TraceTrail, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        let from = PolishProjectsStrings.from(trail, bundle: bundle)
        guard trail.steps > 1 else { return from }
        return from + " · " + PolishProjectsStrings.steps(trail.steps, bundle: bundle, locale: locale)
    }

    @ViewBuilder private var buttons: some View {
        Button(action: back.action) {
            Label(back.title, systemImage: "arrow.uturn.backward")
        }
        .buttonStyle(.plain)
        .font(.callout.weight(.semibold))
        .foregroundStyle(Color.accentColor)
        .fixedSize()
        .probedFrame("inspector.traceBack")
        .keyboardShortcut("[", modifiers: .command)
        if let returnToQueue {
            Button(action: returnToQueue) {
                Label(PolishProjectsStrings.text("projects.trail.return"), systemImage: "list.bullet")
            }
            .buttonStyle(.plain)
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .fixedSize()
            .accessibilityLabel(trail.map { PolishProjectsStrings.returnLabel($0) }
                                ?? PolishProjectsStrings.text("projects.trail.return"))
            .probedFrame("trail.return")
        }
    }
}

/// In place of a followed item the last refresh no longer lists (S-169): its number and project,
/// why nothing is reviewed in its place, and both ways back. No other row stands in for it.
struct TraceMissingNote: View {
    let trail: TraceTrail
    /// Nil in a capture.
    var back: (() -> Void)?
    var returnToQueue: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TraceTrailBar(trail: trail, back: (PolishProjectsStrings.back(trail), back ?? {}), returnToQueue: returnToQueue)
            Label {
                Text(verbatim: PolishProjectsStrings.missing(trail))
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: StatusRole.attention.symbol)
                    .foregroundStyle(StatusRole.attention.role)
            }
            .typeStyle(.body)
            .accessibilityAddTraits(.isHeader)
            .probedFrame("trail.missing")
            Text(verbatim: PolishProjectsStrings.text("projects.trail.missing.detail"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PolishProjectsStrings.missing(trail))
    }
}

// MARK: Start blockers (S-171)

/// S-171: what stands before a start of one ready row, read from the snapshot alone before any
/// review: a missing prompt or checkout from the setup, and, when every account refuses new work,
/// each account's leading reason with its remedy (S-177). Nothing here claims the row can start;
/// only a current review does that, and its confirmation checks again. What the snapshot does not
/// say stays unknown rather than counting as either.
public struct StartCheck: Equatable, Sendable {
    /// One thing that stops a start, with the remedy beside it.
    public enum Blocker: Equatable, Sendable, Identifiable {
        /// A setting the start needs is missing.
        case setup(StartBlocker)
        /// Every account refuses new work: this one's leading reason and remedy.
        case account(Provider, AccountAvailability)

        public var id: String {
            switch self {
            case .setup(.noCheckout(let repository)): "checkout.\(repository)"
            case .setup(.noPrompt(let itemClass)): "prompt.\(itemClass.settingName)"
            case .account(let provider, _): "account.\(provider.rawValue)"
            }
        }

        /// The exact setting the remedy opens: the prompt's or checkout's own field, the account's
        /// card, or its setup check for an account whose check has not passed (S-175's routes).
        public var route: SettingRoute {
            switch self {
            case .setup(.noPrompt(let itemClass)):
                ConfigSetupModel.promptClasses.contains(itemClass)
                    ? .prompt(itemClass) : .configuration(ConfigSetupModel.promptsAnchor)
            case .setup(.noCheckout(let repository)): .checkout(repository)
            case .account(let provider, let availability):
                switch AccountLink(ItemTraceModel.AccountBlock(provider: provider, reason: availability.lead ?? .unreadable)) {
                case .setup(let provider): .configuration(provider.rawValue)
                case .account(let provider): SettingRoute(view: OverviewModel.accountsView, item: AccountAnchor(provider: provider).name)
                }
            }
        }
    }

    /// Something the snapshot does not say, so no start is claimed or refused for it.
    public enum Unknown: Equatable, Sendable {
        /// No setup was read: prompts and checkouts are not known.
        case setup
        /// No account is known to have room: none refuses, but no usage was read or the ledger is closed.
        case capacity
    }

    public let blockers: [Blocker]
    public let unknowns: [Unknown]
    /// The snapshot's moment, which a timed remedy counts down from.
    public let now: Date?

    public var isBlocked: Bool { !blockers.isEmpty }

    /// The check of `item` in `snapshot`. `cards` are the Accounts cards when the caller has them
    /// already, so one snapshot builds them once however many rows it checks.
    public init(snapshot: CroisquesseinSnapshot, item: QueueItem, cards: [AccountCardModel]? = nil) {
        let setup = StartBlocker.setup(for: item, in: snapshot.config.setup)
        let cards = cards ?? AccountsViewModel(snapshot: snapshot).cards
        var blockers = (setup ?? []).map(Blocker.setup)
        var unknowns: [Unknown] = setup == nil ? [.setup] : []
        if !cards.isEmpty, cards.allSatisfy({ $0.availability.verdict == .blocked }) {
            blockers += cards.map { .account($0.provider, $0.availability) }
        } else if !cards.contains(where: { $0.availability.verdict == .available }) {
            unknowns.append(.capacity)
        }
        self.blockers = blockers
        self.unknowns = unknowns
        now = snapshot.now
    }
}

/// S-171: above the item's details, what stops a start, each reason with its remedy beside it as
/// one action that opens that exact setting with Back to this item. While anything stops it the
/// review stays a secondary action. What the snapshot does not know follows, plainly as unknown.
struct StartBlockersCallout: View {
    let check: StartCheck
    /// Opens a remedy's setting; nil in a capture, which draws the actions and does nothing.
    var follow: ((SettingRoute) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if check.isBlocked {
                Label {
                    Text(verbatim: PolishProjectsStrings.text("projects.start.blocked"))
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: StatusRole.attention.symbol)
                        .foregroundStyle(StatusRole.attention.role)
                }
                .typeStyle(.body)
                .accessibilityAddTraits(.isHeader)
                ForEach(check.blockers) { blocker in
                    StartBlockerRow(blocker: blocker, now: check.now) { follow?(blocker.route) }
                }
            }
            ForEach(check.unknowns, id: \.self) { unknown in
                Label {
                    Text(verbatim: PolishProjectsStrings.unknown(unknown))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "questionmark.circle")
                }
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
            }
        }
        .padding(check.isBlocked ? 10 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if check.isBlocked { RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.raised) }
        }
        .accessibilityElement(children: .contain)
        .probedFrame("inspector.start")
    }
}

/// One blocker: the reason, its remedy's words below it, and the action that opens the setting.
/// The action moves under the words where one line cannot hold both.
struct StartBlockerRow: View {
    let blocker: StartCheck.Blocker
    var now: Date?
    let action: () -> Void

    var body: some View {
        let words = PolishProjectsStrings.blocker(blocker, now: now)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                text(words)
                Spacer(minLength: 8)
                button(words)
            }
            VStack(alignment: .leading, spacing: 6) {
                text(words)
                button(words)
            }
        }
        .probedFrame("inspector.start.\(blocker.id)")
    }

    private func text(_ words: PolishProjectsStrings.BlockerWords) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: words.reason)
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let remedy = words.remedy {
                Text(verbatim: remedy)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .typeStyle(.body)
        .accessibilityElement(children: .combine)
    }

    private func button(_ words: PolishProjectsStrings.BlockerWords) -> some View {
        TraceActionButton(words.action, symbol: blocker.symbol, action: action)
            .accessibilityLabel(words.spokenAction)
            .accessibilityIdentifier("start.remedy.\(blocker.id)")
            .probedFrame("inspector.start.\(blocker.id).remedy")
    }
}

extension StartCheck.Blocker {
    var symbol: String {
        switch self {
        case .setup(.noPrompt): "text.bubble"
        case .setup(.noCheckout): "folder.badge.gearshape"
        case .account(_, let availability): availability.lead == .unconfigured ? "wrench.and.screwdriver"
            : "gauge.with.dots.needle.67percent"
        }
    }
}

/// The inspector's secondary action: Work this item while something stops the start, so the
/// remedy reads first and the review stays one click away.
struct InspectorQuietStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(Palette.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.textSecondary.opacity(0.35)))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}
