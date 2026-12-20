import AppKit
import CroisquesseinKit
import Observation
import SwiftUI
import SystemConfiguration

/// The app's live snapshot (S-77), shared by the window and the menu bar. The app asks for it
/// every `interval`, including when only the menu bar is visible.
@MainActor @Observable
public final class MainWindowModel {
    /// How often an open window asks the service again.
    public static let interval: Duration = .seconds(2)

    /// The service's last answer; `.empty` until it first answers.
    public private(set) var snapshot = CroisquesseinSnapshot.empty
    /// Why the last request failed, or nil once the service answers.
    public private(set) var unavailable: String?
    /// When the service last answered (S-130). A failed request keeps it, so the window can say
    /// how old what it shows is.
    public private(set) var lastRefresh: Date?
    /// The Mac whose service this window reads, which the workspace header names.
    public let host: String
    private(set) var sessionActionFailure: String?
    private(set) var checkpointActionFailure: String?
    /// The run reviews answered from this window, through the Inbox or Sessions (S-148).
    private(set) var reviewAnswers = GateReviewAnswers()

    @ObservationIgnored private let client: ServiceClient
    @ObservationIgnored private let clock: any CroisquesseinClock
    @ObservationIgnored private weak var runControl: RunControlModel?
    /// S-154: where the app last found each CLI, which Configuration shows beside the search path.
    /// The service never runs a CLI to answer a snapshot, so the app adds them to each one.
    @ObservationIgnored private var clis: [CLIEntry] = []
    /// S-154: called after Configuration stores a change to the tools or project sources, so the
    /// app reads its settings again and looks for the CLIs under the stored search path.
    @ObservationIgnored var setupChanged: (@MainActor () async -> Void)?
    /// S-155: the app's stored settings, which Configuration's Execution, Landing and Integrations
    /// edit. Nil for a window with no app behind it.
    @ObservationIgnored public weak var runSettings: (any RunSettingsEditor)?
    /// S-156: the installation's settings, which the Settings destination draws as the Settings
    /// command does. The app holds them; nil for a window with no app behind it.
    @ObservationIgnored public weak var installation: InstallationSettings?
    /// S-161: when the morning summary is due, from Settings → Notifications, so Overview's summary
    /// covers the same period as the notification. The menu model keeps it current.
    public internal(set) var morningSummaryMinute = NotificationSettings.defaultMorningSummaryMinute
    /// S-187: the isolated agent's label this window reads, which its title bar names; nil for
    /// the user's own agent.
    public internal(set) var isolatedService: String?

    public init(
        client: ServiceClient, clock: any CroisquesseinClock = SystemClock(), runControl: RunControlModel? = nil,
        host: String = MainWindowModel.localHost()
    ) {
        self.client = client
        self.clock = clock
        self.runControl = runControl
        self.host = host
    }

    /// This Mac's name as Sharing settings give it, read without a network lookup.
    public nonisolated static func localHost() -> String {
        (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? ProcessInfo.processInfo.hostName
    }

    /// Asks the service for the snapshot once. A failure keeps the last snapshot and the time it
    /// arrived, says why, and turns every write off until the service answers again.
    public func reload() async {
        do {
            // The run's pending review is listed in the Inbox as well as drawn in Sessions (S-148).
            snapshot = try await client.snapshot().listingPendingReview()
            snapshot.config.setup?.clis = clis
            runControl?.observe(snapshot.hostedRun, ledger: snapshot.ledger)
            lastRefresh = clock.now
            unavailable = nil
        } catch {
            unavailable = String(describing: error)
        }
    }

    /// Whether a Retry is in flight (S-174).
    public private(set) var retrying = false

    /// Retry (S-174): asks the service for the snapshot once more, now. It sends nothing else, so
    /// configuration stays as it was, and the window's destination and selection are left alone,
    /// so a good answer redraws the place the person meant to be. A second press while one is in
    /// flight does nothing.
    public func retry() async {
        guard !retrying else { return }
        retrying = true
        defer { retrying = false }
        await reload()
    }

    /// S-154: takes where the app found each CLI, now and on every later refresh.
    func discovered(_ clis: [CLIEntry]) {
        self.clis = clis
        snapshot.config.setup?.clis = clis
    }

    /// The host, the last good refresh and whether the window may change anything.
    public var status: WorkspaceStatus {
        WorkspaceStatus(host: host, lastRefresh: lastRefresh, failure: unavailable)
    }

    var accountActions: ServiceAccountActions? {
        guard status.writesEnabled, snapshot.accounts.store == .open else { return nil }
        return ServiceAccountActions(client: client) { [weak self] in await self?.reload() }
    }

    var configActions: ServiceConfigActions? {
        guard status.writesEnabled else { return nil }
        return ServiceConfigActions(client: client, refresh: { [weak self] in await self?.reload() },
                                    setupChanged: { [weak self] in await self?.setupChanged?() })
    }

    var workActions: ServiceWorkActions? {
        guard status.writesEnabled else { return nil }
        return ServiceWorkActions(client: client) { [weak self] in await self?.reload() }
    }

    var sessionActions: ServiceSessionActions? {
        guard status.writesEnabled else { return nil }
        return ServiceSessionActions(client: client) { [weak self] failure in
            await self?.completedSessionAction(failure: failure)
        }
    }

    var inboxActions: ServiceInboxActions? {
        guard status.writesEnabled, snapshot.accounts.store == .open else { return nil }
        return ServiceInboxActions(client: client) { [weak self] in await self?.reload() }
    }

    var metricsActions: ServiceMetricsActions? {
        guard status.writesEnabled, snapshot.accounts.store == .open else { return nil }
        return ServiceMetricsActions(client: client) { [weak self] in await self?.reload() }
    }

    /// Activity's replay (S-151): it only reads, but needs the service answering and its store open.
    var replayActions: (any ReplayActions)? {
        guard status.writesEnabled, snapshot.accounts.store == .open else { return nil }
        return client
    }

    /// Answers `review`, named by the run and number it was read from, once: whichever of the
    /// Inbox and Sessions answers first claims it (S-148). The service refuses an answer whose
    /// review is already settled, so one read from an earlier review never releases a later gate.
    func answerCheckpoint(_ answer: RunCheckpoint.Answer, for review: GateReview) async {
        guard let actions = inboxActions, reviewAnswers.claim(review) else { return }
        checkpointActionFailure = await actions.answerCheckpoint(
            run: review.run, number: review.number, answer: answer)
        if checkpointActionFailure != nil { reviewAnswers.release(review) }
        await reload()
    }

    /// How the window's views answer a run review, or nil while writes are off.
    var reviewAnswering: GateReviewAnswering? {
        guard inboxActions != nil else { return nil }
        return GateReviewAnswering(
            answered: { [weak self] review in self?.reviewAnswers.answered(review) ?? false },
            answer: { [weak self] review, answer in
                Task { await self?.answerCheckpoint(answer, for: review) }
            })
    }

    private func completedSessionAction(failure: String?) async {
        sessionActionFailure = failure
        await reload()
    }

    /// Asks now and every `interval` after, until the app stops watching.
    public func watch() async {
        while !Task.isCancelled {
            await reload()
            do { try await clock.sleep(for: Self.interval) } catch { return }
        }
    }
}

/// What follows the user between destinations (S-130): the host the window reads and its last
/// good refresh. Writes are off until the first answer and after any failed one.
public struct WorkspaceStatus: Equatable, Sendable {
    public var host: String
    public var lastRefresh: Date?
    /// Why the last refresh failed, or nil when it succeeded.
    public var failure: String?

    public init(host: String, lastRefresh: Date?, failure: String? = nil) {
        self.host = host
        self.lastRefresh = lastRefresh
        self.failure = failure
    }

    public var writesEnabled: Bool { lastRefresh != nil && failure == nil }
}

private struct WorkspaceStatusKey: EnvironmentKey {
    static let defaultValue: WorkspaceStatus? = nil
}

extension EnvironmentValues {
    /// The window's workspace status. Nil outside a window or a workspace capture.
    public var workspaceStatus: WorkspaceStatus? {
        get { self[WorkspaceStatusKey.self] }
        set { self[WorkspaceStatusKey.self] = newValue }
    }
}

/// The main window: a split view whose sidebar lists the catalog's main views in their workspace
/// groups and whose detail shows the chosen one, or the empty window's line while there is none.
/// The selection is the window's `Navigation` (S-36), which its views read to jump from one to
/// another. Given a model, it draws the service's live snapshot (S-77) under a header naming the
/// host and the last good refresh (S-130), with a line above the detail while the service cannot
/// be reached. The toolbar shows a run only while one is active or scheduled.
public struct MainWindow: View {
    private let fixed: CroisquesseinSnapshot
    private let model: MainWindowModel?
    private let runControl: RunControlModel?
    @State private var navigation: Navigation

    /// The sidebar column's width, shared with the capture body so both draw the same window.
    static let sidebarWidth: CGFloat = 173

    /// A window that draws `snapshot` and never changes.
    public init(snapshot: CroisquesseinSnapshot = .empty, navigation: Navigation = Navigation()) {
        _navigation = State(initialValue: navigation)
        fixed = snapshot
        model = nil
        runControl = nil
    }

    /// The app's window: it draws what `model` reads from the service.
    public init(
        model: MainWindowModel, runControl: RunControlModel? = nil, navigation: Navigation = Navigation()
    ) {
        _navigation = State(initialValue: navigation)
        fixed = .empty
        self.model = model
        self.runControl = runControl
    }

    public var snapshot: CroisquesseinSnapshot { model?.snapshot ?? fixed }

    /// The header's status: the model's, or for a fixed snapshot this Mac at the snapshot's moment.
    public var status: WorkspaceStatus {
        model?.status ?? WorkspaceStatus(host: MainWindowModel.localHost(), lastRefresh: fixed.now)
    }

    /// Whether the toolbar shows anything: only a run that is active or scheduled.
    static func showsRun(_ runControl: RunControlModel?) -> Bool {
        runControl.flatMap(RunIndicator.Kind.init) != nil
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: sidebarSelection) {
                ForEach(ViewCatalog.sidebarSections) { section in
                    Section(section.group.title()) {
                        ForEach(SidebarItem.items(for: section, memory: navigation.memory)) { item in
                            switch item {
                            case .destination(let entry):
                                SidebarRow(entry: entry, badge: entry.badge?(snapshot) ?? 0).tag(entry.name)
                            case .pins(let count):
                                PinsHeader(count: count, collapsed: navigation.pinsCollapsed) {
                                    navigation.pinsCollapsed.toggle()
                                }
                                .selectionDisabled()
                            case .pin(let project):
                                PinRow(project: project, among: navigation.memory.pinned)
                                    .tag(Navigation.pinTag(project))
                            }
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(Self.sidebarWidth)
        } detail: {
            let recovery = Self.recovery(for: navigation.view, status: status, live: model != nil, snapshot: snapshot)
            VStack(spacing: 0) {
                WorkspaceHeader(status: status)
                // S-174: a service that never answered says why in the detail, beside Retry.
                if let reason = model?.unavailable, !Self.explains(recovery) {
                    ServiceUnavailableLine(reason: reason, retrying: model?.retrying ?? false, retry: retry)
                }
                if navigation.view == Navigation.sessions,
                   let reason = model?.sessionActionFailure ?? model?.checkpointActionFailure {
                    Text(reason)
                        .typeStyle(.body)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // S-185: what an Overview count opened leads back to Overview.
                if navigation.returnsToOverview {
                    OverviewReturnBar(takesShortcut: navigation.overviewBackTakesShortcut) {
                        navigation.returnToOverview()
                    }
                }
                if let recovery {
                    EmptyWindow(state: recovery, retrying: model?.retrying ?? false, retry: retry) {
                        navigation.follow(.queueCommand)
                    }
                } else {
                    Detail(snapshot: snapshot, selection: navigation.view)
                }
            }
            // S-173: no destination sets the window's height; each scrolls what does not fit.
            // Without this, Decisions' wrapped lines measured at no width asked for over 1,300
            // points and the window grew to match. Its width stays each destination's own, so
            // nothing is cut off.
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            // B-44: the title bar above the detail wears the page's ground, not the system grey.
            .toolbarBackground(Palette.ground, for: .windowToolbar)
            .toolbarBackground(.visible, for: .windowToolbar)
        }
        .frame(minWidth: WindowFrame.minimum.width, minHeight: WindowFrame.minimum.height)
        // S-187: a window on an isolated agent names it under the title, so a disposable launch
        // is never mistaken for the user's own window.
        .navigationSubtitle(RecoveryStrings.subtitle(isolatedService: model?.isolatedService))
        .toolbar {
            if let runControl, Self.showsRun(runControl) {
                ToolbarItem {
                    RunIndicator(model: runControl) { RunIndicator.open(in: navigation) }
                }
            }
        }
        .environment(\.navigation, navigation)
        .environment(\.workspaceStatus, status)
        .task {
            // The live window keeps its place per host between launches (S-131); a fixed
            // snapshot remembers nothing. Either lands on a destination the sidebar lists (S-174).
            navigation.launch(host: model?.host, store: model.map { _ in FileWorkspaceMemoryStore.forApp() })
        }
        .environment(\.runControlModel, runControl)
        .environment(\.accountActions, model?.accountActions)
        .environment(\.configActions, model?.configActions)
        .environment(\.runSettingsEditor, model?.runSettings)
        .environment(\.installationSettings, model?.installation)
        .environment(\.dispatchActions, model?.workActions)
        .environment(\.boardActions, model?.workActions)
        .environment(\.sessionActions, model?.sessionActions)
        .environment(\.inboxActionHandler, model?.inboxActions?.handler)
        .environment(\.metricsActions, model?.metricsActions)
        .environment(\.replayActions, model?.replayActions)
        .environment(\.gateReviewAnswering, model?.reviewAnswering)
        .environment(\.morningSummaryMinute, model?.morningSummaryMinute ?? NotificationSettings.defaultMorningSummaryMinute)
        // A run review opens in Sessions, where the Inbox opens it too (S-148): no sheet holds
        // the window while a run waits.
        .onChange(of: model?.snapshot.pendingReview?.id) { _, opened in
            if opened != nil, let run = model?.snapshot.pendingReview?.run {
                navigation.show(Navigation.sessions, item: run)
            }
        }
    }

    private var sidebarSelection: Binding<String?> {
        Binding(get: { navigation.sidebarTag }, set: { navigation.sidebarTag = $0 })
    }

    /// Retry for the live window; nothing for a fixed snapshot.
    private func retry() {
        guard let model else { return }
        Task { await model.retry() }
    }

    /// What the detail shows in place of `view`'s destination (S-174), or nil to draw it.
    ///
    /// - A live window whose service has never answered shows progress while it waits and Retry
    ///   once a request fails, everywhere but Settings, which needs no service. An empty snapshot
    ///   never stands in for an answer, so nothing claims the work source is missing.
    /// - Once the service has answered, Overview and Projects with no rows show Connect a project
    ///   while no queue command is set, and progress while the first read of one runs.
    /// - Anything else, a refresh that failed after a good one included, draws the destination.
    static func recovery(
        for view: String?, status: WorkspaceStatus, live: Bool, snapshot: CroisquesseinSnapshot
    ) -> EmptyWindow.State? {
        if live, status.lastRefresh == nil {
            guard view != Navigation.settings else { return nil }
            return status.failure.map(EmptyWindow.State.serviceFailed) ?? .connecting
        }
        let shown = view.flatMap { ViewCatalog.entry(named: $0) == nil ? nil : $0 } ?? Navigation.overview
        guard status.writesEnabled, shown == Navigation.overview || shown == Navigation.projects,
              snapshot.queue.items.isEmpty else { return nil }
        switch snapshot.queue.queueRead.status {
        case .notSet: return .noSource
        case .notRead: return .readingSource
        case .fresh, .stale, .failed: return nil
        }
    }

    /// Whether the detail's state already names the service's failure, so no line repeats it.
    static func explains(_ recovery: EmptyWindow.State?) -> Bool {
        if case .serviceFailed = recovery { return true }
        return false
    }

    /// The same window in plain stacks, for captures: `ImageRenderer` draws a split view and its
    /// list blank, since both are backed by AppKit. With a status it draws the workspace header,
    /// and with a run control the toolbar's run indicator, as the window does.
    public struct CaptureBody: View {
        public let snapshot: CroisquesseinSnapshot
        public let selection: String?
        let status: WorkspaceStatus?
        let runControl: RunControlModel?
        let memory: WorkspaceMemory
        /// S-185: whether the capture draws Back to Overview, as a destination an Overview count opened.
        let returnsToOverview: Bool

        public init(snapshot: CroisquesseinSnapshot, selection: String? = nil) {
            self.init(snapshot: snapshot, selection: selection, status: nil, runControl: nil)
        }

        init(
            snapshot: CroisquesseinSnapshot, selection: String?, status: WorkspaceStatus?, runControl: RunControlModel?,
            memory: WorkspaceMemory = WorkspaceMemory(), returnsToOverview: Bool = false
        ) {
            self.snapshot = snapshot
            self.selection = selection
            self.status = status
            self.runControl = runControl
            self.memory = memory
            self.returnsToOverview = returnsToOverview
        }

        /// The sidebar tag the capture highlights: an open pinned project's shortcut, as the window
        /// does, and Overview where nothing is chosen (S-174).
        private var highlighted: String? {
            Navigation(view: selection ?? Navigation.overview, memory: memory).sidebarTag
        }

        /// The state a capture with a status draws in place of its destination, as the window does.
        private var recovery: EmptyWindow.State? {
            status.flatMap { MainWindow.recovery(for: selection, status: $0, live: true, snapshot: snapshot) }
        }

        public var body: some View {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(ViewCatalog.sidebarSections) { section in
                        Text(section.group.title())
                            .typeStyle(.detail)
                            .fontWeight(.semibold)
                            .foregroundStyle(Palette.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.top, 10)
                        ForEach(SidebarItem.items(for: section, memory: memory)) { item in
                            Group {
                                switch item {
                                case .destination(let entry):
                                    SidebarRow(entry: entry, badge: entry.badge?(snapshot) ?? 0, drawsBadge: true)
                                case .pins(let count): PinsHeader(count: count, collapsed: memory.pinsCollapsed) {}
                                case .pin(let project): PinRow(project: project, among: memory.pinned)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background {
                                if item.tag != nil, item.tag == highlighted {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color.accentColor.opacity(0.18))
                                        .padding(.horizontal, 4)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 12)
                .frame(width: MainWindow.sidebarWidth, alignment: .leading)
                .frame(maxHeight: .infinity, alignment: .top)
                // A capture has no vibrancy; this stands in for the sidebar's material until
                // S-04 names the surfaces.
                .background(Color.primary.opacity(0.05))
                .background(Color(nsColor: .windowBackgroundColor))

                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(width: 1)

                VStack(spacing: 0) {
                    if let status {
                        HStack {
                            Spacer(minLength: 0)
                            if let runControl, MainWindow.showsRun(runControl) {
                                RunIndicator(model: runControl) {}
                            }
                        }
                        .frame(height: 28)
                        .padding(.horizontal, 21)
                        .padding(.vertical, 6)
                        .background(Palette.ground)
                        WorkspaceHeader(status: status)
                        if let reason = status.failure, !MainWindow.explains(recovery) {
                            ServiceUnavailableLine(reason: reason, retrying: false) {}
                        }
                    }
                    if returnsToOverview {
                        OverviewReturnBar(takesShortcut: false) {}
                    }
                    if let recovery {
                        EmptyWindow(state: recovery)
                    } else {
                        Detail(snapshot: snapshot, selection: selection)
                    }
                }
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.workspaceStatus, status)
                .environment(\.captureMemory, memory)
            }
        }
    }

    /// The reason a launch capture gives for a service that never answered (S-174).
    static let launchFailure = "the background service could not be started: the agent did not answer"

    /// A launch capture (S-174): a window opened with nothing chosen, drawing `snapshot` as the
    /// service's first answer at its `now`. A state with no `now` stands for a service that never
    /// answered and whose last request failed. The host is fixed, as in a workspace capture.
    static func launchCapture(_ snapshot: CroisquesseinSnapshot) -> some View {
        let status = snapshot.now.map { WorkspaceStatus(host: "Studio", lastRefresh: $0) }
            ?? WorkspaceStatus(host: "Studio", lastRefresh: nil, failure: launchFailure)
        return CaptureBody(snapshot: snapshot, selection: nil, status: status, runControl: nil)
    }

    /// The fixture states a workspace capture draws (S-130).
    enum CaptureRun { case idle, scheduled, running }

    /// A workspace capture: `selection` open, with only the run `run` names left in the state, and
    /// a failed refresh three minutes after the last good one when `failed`. The host is fixed, so
    /// a capture never names the machine that drew it.
    static func workspaceCapture(
        _ snapshot: CroisquesseinSnapshot, selection: String, run: CaptureRun, failed: Bool = false,
        memory: WorkspaceMemory = WorkspaceMemory(), returnsToOverview: Bool = false
    ) -> some View {
        var state = snapshot
        switch run {
        case .idle:
            state.runControl?.pending = nil
            state.hostedRun = nil
        case .scheduled:
            state.hostedRun = nil
        case .running:
            state.runControl?.pending = nil
        }
        let now = state.now ?? Date(timeIntervalSince1970: 0)
        let status = failed
            ? WorkspaceStatus(host: "Studio", lastRefresh: now.addingTimeInterval(-180),
                              failure: "the connection to the background service was interrupted")
            : WorkspaceStatus(host: "Studio", lastRefresh: now)
        let runControl = RunControlModel(capture: state.runControl ?? .init(), now: state.now, run: state.hostedRun)
        return CaptureBody(snapshot: state, selection: selection, status: status, runControl: runControl, memory: memory,
                           returnsToOverview: returnsToOverview)
    }
}

/// The main window's frame (S-173): a new window aims for `preferred`, a saved frame is kept
/// while its title bar can be reached and it fits its display, and anything else moves and
/// shrinks onto a display so every control can be reached again. Frames are in AppKit's screen
/// coordinates, whose y grows upwards.
public enum WindowFrame {
    /// A new window's size, before it is fitted to the display.
    public static let preferred = CGSize(width: 1280, height: 800)
    /// The local window's smallest content. Every destination lays out at this height, so moving
    /// between them never makes the window taller; one whose columns need more width than this
    /// asks for it.
    public static let minimum = CGSize(width: 700, height: 450)
    /// How much of the title bar must stay on a display for the window to be dragged back.
    static let reachableTitle = CGSize(width: 80, height: 20)
    static let titleHeight: CGFloat = 28

    /// `frame` as it should open on displays whose visible areas are `screens`, the main one
    /// first; `minimum` is the smallest frame the window takes.
    public static func recovered(_ frame: CGRect, screens: [CGRect], minimum: CGSize) -> CGRect {
        guard let main = screens.first else { return frame }
        func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }
        // The display showing most of the window; the main one when it is on none (S-173: a
        // display that was removed).
        let showing = screens.max { area($0.intersection(frame)) < area($1.intersection(frame)) }
        let target = showing.flatMap { area($0.intersection(frame)) > 0 ? $0 : nil } ?? main
        let size = CGSize(width: max(min(frame.width, target.width), minimum.width),
                          height: max(min(frame.height, target.height), minimum.height))
        if size == frame.size, titleReachable(frame, on: screens) { return frame }
        guard area(target.intersection(frame)) > 0 else {
            return CGRect(x: (target.midX - size.width / 2).rounded(), y: (target.midY - size.height / 2).rounded(),
                          width: size.width, height: size.height)
        }
        // Keep the window where it was, pulled inside the display, its title bar on screen.
        let x = max(target.minX, min(frame.minX, target.maxX - size.width))
        let top = size.height > target.height
            ? target.maxY : min(max(frame.maxY, target.minY + size.height), target.maxY)
        return CGRect(x: x.rounded(), y: (top - size.height).rounded(), width: size.width, height: size.height)
    }

    /// Whether enough of `frame`'s title bar lies on one display to drag the window by it.
    static func titleReachable(_ frame: CGRect, on screens: [CGRect]) -> Bool {
        let title = CGRect(x: frame.minX, y: frame.maxY - titleHeight, width: frame.width, height: titleHeight)
        return screens.contains { screen in
            let shown = screen.intersection(title)
            return !shown.isNull && shown.width >= min(reachableTitle.width, frame.width)
                && shown.height >= reachableTitle.height
        }
    }
}

extension View {
    /// S-173: keeps the window this view is in on a display. When it opens, and whenever a display
    /// is added, removed or rearranged, a frame that is off every display or larger than its own
    /// moves and shrinks to fit; a frame that fits is left as the person chose it.
    public func recoverableWindowFrame() -> some View {
        background(WindowFrameKeeper().frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

/// The AppKit side of `recoverableWindowFrame()`: it finds its window and checks the frame.
private struct WindowFrameKeeper: NSViewRepresentable {
    func makeNSView(context: Context) -> KeeperView { KeeperView() }
    func updateNSView(_ nsView: KeeperView, context: Context) {}

    final class KeeperView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard window != nil else { return }
            NotificationCenter.default.addObserver(
                self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification,
                object: nil)
            // After the window has taken its restored or default frame.
            DispatchQueue.main.async { [weak self] in self?.recover() }
        }

        @objc private func screensChanged(_ notification: Notification) { recover() }

        private func recover() {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            let content = window.frameRect(forContentRect: CGRect(origin: .zero, size: window.contentMinSize)).size
            let minimum = CGSize(width: max(window.minSize.width, content.width),
                                 height: max(window.minSize.height, content.height))
            let frame = WindowFrame.recovered(window.frame, screens: NSScreen.screens.map(\.visibleFrame),
                                              minimum: minimum)
            if frame != window.frame { window.setFrame(frame, display: true) }
        }
    }
}

/// The host and the last good refresh above every destination (S-130), and, after a failed
/// refresh, that changes are off. Symbol and words for each, never colour alone.
struct WorkspaceHeader: View {
    let status: WorkspaceStatus

    var body: some View {
        VStack(spacing: 0) {
            // S-173: one line while it fits; in a narrow window or a longer language the failure
            // moves to its own line and wraps rather than being cut off.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    host
                    refresh
                    failure.lineLimit(1)
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 16) {
                        host
                        refresh
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1)
                    failure.fixedSize(horizontal: false, vertical: true)
                }
            }
            .typeStyle(.detail)
            .foregroundStyle(Palette.textSecondary)
            .padding(.horizontal, 21)
            .padding(.vertical, 8)
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
        }
        .background(Palette.ground)
        .accessibilityElement(children: .contain)
    }

    private var host: some View {
        Label {
            Text(verbatim: status.host)
        } icon: {
            Image(systemName: "desktopcomputer")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WorkspaceStrings.host(status.host))
    }

    private var refresh: some View {
        Label {
            Text(WorkspaceStrings.lastRefresh(status.lastRefresh))
        } icon: {
            Image(systemName: "arrow.clockwise")
        }
    }

    @ViewBuilder private var failure: some View {
        if status.failure != nil {
            Label {
                Text(WorkspaceStrings.text("workspace.refresh.failed"))
                    .foregroundStyle(Palette.textPrimary)
            } icon: {
                Image(systemName: StatusRole.attention.symbol)
                    .foregroundStyle(StatusRole.attention.role)
            }
        }
    }
}

/// Strings in the `Workspace` table, `Resources/Workspace.xcstrings` (S-130).
public enum WorkspaceStrings {
    public static let table = "Workspace"
    public static let keys = [
        "workspace.group.workspace", "workspace.group.attention", "workspace.group.management",
        "workspace.projects", "workspace.count.items", "workspace.count.ready", "workspace.count.waiting",
        "workspace.workProject", "workspace.host", "workspace.refresh.last", "workspace.refresh.never",
        "workspace.refresh.failed", "workspace.run.running", "workspace.run.stopping", "workspace.run.scheduled",
        "workspace.run.open", "workspace.row", "workspace.list",
        "workspace.allProjects", "workspace.project.choose", "workspace.pin", "workspace.unpin", "workspace.pinned",
        "workspace.count.pinned", "workspace.pin.open", "workspace.row.project",
    ]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// S-157: Connected devices, the host's controls apart from the client's.
    public static let devicesKeys = [
        "workspace.devices.host", "workspace.devices.host.detail", "workspace.devices.client",
        "workspace.devices.client.detail", "workspace.devices.clients",
    ]

    /// "No enrolled devices", "1 enrolled device", "3 enrolled devices" (S-157).
    public static func devices(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.devices.clients", bundle: bundle), locale: locale, count)
    }

    /// "No items", "1 item", "5 items", with each locale's zero and plural forms.
    public static func items(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.count.items", bundle: bundle), locale: locale, count)
    }

    /// "None ready", "2 ready".
    public static func ready(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.count.ready", bundle: bundle), locale: locale, count)
    }

    /// "None waiting", "2 waiting".
    public static func waiting(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.count.waiting", bundle: bundle), locale: locale, count)
    }

    /// The host's spoken name: "Host: Studio".
    public static func host(_ name: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.host", bundle: bundle), name)
    }

    /// "Last good refresh 09:30", or "Not refreshed yet".
    public static func lastRefresh(
        _ date: Date?, bundle: Bundle? = nil, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        guard let date else { return text("workspace.refresh.never", bundle: bundle) }
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone))
        return String(format: text("workspace.refresh.last", bundle: bundle), locale: locale, time)
    }

    /// The run indicator's words: "Running", "Stopping" or "Scheduled 17 Dec, 14:00".
    public static func run(
        _ kind: RunIndicator.Kind, bundle: Bundle? = nil, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        switch kind {
        case .running(let stopping):
            return text(stopping ? "workspace.run.stopping" : "workspace.run.running", bundle: bundle)
        case .scheduled(let reset):
            let style = Date.FormatStyle(locale: locale, timeZone: timeZone).day().month(.abbreviated).hour().minute()
            return String(format: text("workspace.run.scheduled", bundle: bundle), locale: locale, reset.at.formatted(style))
        }
    }

    /// The indicator's spoken name: "Running. Open Sessions".
    public static func openSessions(_ status: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.run.open", bundle: bundle), status)
    }

    /// A ranked row's spoken name: "Rank 2: Open a project from the sidebar. S-130, WORKSPACE, Ready",
    /// with the number the row shows. In all projects `project` names its project too: "B-26 in
    /// alpha". `boardBundle` holds the status words, in the shared `Board` table.
    public static func row(
        _ row: ProjectsListModel.Row, project: String? = nil, bundle: Bundle? = nil, boardBundle: Bundle? = nil,
        locale: Locale = .current
    ) -> String {
        let state = boardBundle.map { row.status.word(bundle: $0) } ?? row.status.word
        let number = project.map { String(format: text("workspace.row.project", bundle: bundle), row.number, $0) } ?? row.number
        return String(format: text("workspace.row", bundle: bundle), locale: locale, row.rank, row.title, number, row.lane, state)
    }

    /// The narrow detail's Back where a project is open (S-163): "Back to alpha".
    public static func backTo(_ project: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.inspector.backProject", bundle: bundle), project)
    }

    /// A result's Back to the destination that opened it (B-37): "Back to Activity" or, for a
    /// request's result, "Back to Inbox" (B-40), in Settings' words for every Back to a destination.
    public static func backFromResult(to view: String, bundle: Bundle? = nil) -> String {
        let title = switch view {
        case Navigation.activity: ActivityStrings.text("workspace.activity.title", bundle: bundle)
        case Navigation.inbox: InboxStrings.string("inbox.title", bundle: bundle)
        // S-195: the sidebar's own name, from the same locale's table in its own module.
        case Navigation.sessions:
            SessionsStrings.string("sessions.title", bundle: bundle.flatMap { shown in
                SessionsStrings.resources.path(forResource: shown.bundleURL.deletingPathExtension().lastPathComponent,
                                               ofType: "lproj").flatMap(Bundle.init(path:))
            })
        // S-194: a question's attempt reviewed from Decisions.
        case Navigation.questions: QuestionStrings.text("workspace.decisions.title", bundle: bundle)
        default: view
        }
        return PolishSetupStrings.back(to: title, bundle: bundle)
    }
    /// "No pinned projects", "1 pinned project", "3 pinned projects" (S-131).
    public static func pinned(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("workspace.count.pinned", bundle: bundle), locale: locale, count)
    }

    /// A pinned shortcut's spoken name: "Open pinned project alpha".
    public static func openPin(_ name: String, bundle: Bundle? = nil) -> String {
        String(format: text("workspace.pin.open", bundle: bundle), name)
    }
}

/// Back to Overview above a destination an Overview count opened (S-185), in the place every
/// destination shares, so Projects, Decisions and the rest need no Back of their own for it. It
/// takes Command-[ only where the destination has no Back of its own.
struct OverviewReturnBar: View {
    let takesShortcut: Bool
    let action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                button
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 21)
            .padding(.vertical, 6)
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
        }
        .background(Palette.ground)
    }

    @ViewBuilder private var button: some View {
        let back = Button(action: action) {
            Label(PolishProjectsStrings.backToOverview(), systemImage: "chevron.backward")
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .font(.callout.weight(.semibold))
        .foregroundStyle(Color.accentColor)
        .fixedSize()
        .accessibilityIdentifier("overview.back")
        .probedFrame("overview.back")
        if takesShortcut {
            back.keyboardShortcut("[", modifiers: .command)
        } else {
            back
        }
    }
}

/// "Background service unavailable: <reason>", the menu's own words, above the window's detail,
/// with Retry at its end (S-174). The line wraps before it clips, and Retry moves under it when
/// the window is too narrow for both.
private struct ServiceUnavailableLine: View {
    let reason: String
    let retrying: Bool
    let retry: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                line
                Spacer(minLength: 0)
                RetryButton(retrying: retrying, action: retry).fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                line
                RetryButton(retrying: retrying, action: retry)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: StatusRole.attention.symbol)
                .foregroundStyle(StatusRole.attention.role)
            Text(MenuBarContent.Strings.serviceLine(.unavailable(reason)))
                .typeStyle(.body)
                .lineLimit(2)
        }
    }
}

/// One line of the sidebar (S-131): a destination, the pinned projects' header, or a pinned
/// project's shortcut, which sits below Projects. Folding the pins hides only shortcuts.
enum SidebarItem: Identifiable {
    case destination(CatalogEntry)
    case pins(count: Int)
    case pin(String)

    var id: String {
        switch self {
        case .destination(let entry): entry.name
        case .pins: "pins"
        case .pin(let project): Navigation.pinTag(project)
        }
    }

    /// What selecting the line selects; the header selects nothing.
    var tag: String? {
        switch self {
        case .destination(let entry): entry.name
        case .pins: nil
        case .pin(let project): Navigation.pinTag(project)
        }
    }

    /// `section`'s lines: every destination, and after Projects the pins' header and, unless
    /// folded, one shortcut per pinned project in pin order.
    static func items(for section: SidebarSection, memory: WorkspaceMemory) -> [SidebarItem] {
        section.entries.flatMap { entry -> [SidebarItem] in
            guard entry.name == Navigation.projects, !memory.pinned.isEmpty else { return [.destination(entry)] }
            let pins = memory.pinsCollapsed ? [] : memory.pinned.map(SidebarItem.pin)
            return [.destination(entry), .pins(count: memory.pinned.count)] + pins
        }
    }
}

/// The pinned projects' header: a disclosure that folds the shortcuts away, never a destination.
private struct PinsHeader: View {
    let count: Int
    let collapsed: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .frame(width: 12)
                Text(WorkspaceStrings.text("workspace.pinned"))
                    .typeStyle(.detail)
                    .fontWeight(.semibold)
                Spacer(minLength: 0)
                if collapsed {
                    Text(verbatim: "\(count)")
                        .typeStyle(.detail)
                        .monospacedDigit()
                }
            }
            .foregroundStyle(Palette.textSecondary)
            .padding(.leading, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(WorkspaceStrings.text("workspace.pinned"))
        .accessibilityValue(WorkspaceStrings.pinned(count))
        .accessibilityAddTraits(.isHeader)
    }
}

/// A pinned project's shortcut, indented under Projects.
private struct PinRow: View {
    let project: String
    let among: [String]

    var body: some View {
        let name = ProjectName.short(project, among: among)
        Label(name, systemImage: "pin.fill")
            .padding(.leading, 12)
            .lineLimit(1)
            .truncationMode(.middle)
            .accessibilityLabel(WorkspaceStrings.openPin(name))
    }
}

/// A destination's line, with its badge when it counts something (S-142): the list's own badge in
/// the window, drawn by hand in a capture, which has no list.
struct SidebarRow: View {
    let entry: CatalogEntry
    var badge = 0
    var drawsBadge = false

    var body: some View {
        if case let .sidebar(title, symbol) = entry.placement {
            Group {
                if drawsBadge {
                    HStack(spacing: 6) {
                        Label(title(), systemImage: symbol)
                        Spacer(minLength: 0)
                        if badge > 0 {
                            Text(verbatim: "\(badge)")
                                .typeStyle(.detail)
                                .fontWeight(.semibold)
                                .monospacedDigit()
                                .foregroundStyle(Palette.textSecondary)
                        }
                    }
                } else {
                    Label(title(), systemImage: symbol).badge(badge)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(badge > 0 ? Self.spoken(badge, entry: entry.name) : "")
        }
    }

    /// The badge's spoken value: the Inbox's distinct requests, or the bare count.
    static func spoken(_ count: Int, entry: String, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        entry == Navigation.inbox ? InboxStrings.requests(count, bundle: bundle, locale: locale) : String(count)
    }
}

private struct Detail: View {
    let snapshot: CroisquesseinSnapshot
    let selection: String?

    /// S-174: no selection, or a name the catalog no longer has, draws Overview. A missing
    /// selection says nothing about the work source.
    var body: some View {
        if let entry = selection.flatMap(ViewCatalog.entry(named:)) ?? ViewCatalog.entry(named: Navigation.overview) {
            entry.makeView(snapshot)
        }
    }
}
/// S-186's closing pass: every local destination in the whole window, so one state file draws
/// all ten beside the sidebar at any `--size`. Over `Tests/Fixtures/state/polish-186.json` they are
/// populated; over `Tests/Fixtures/state/empty.json` they are idle.
@MainActor enum Polish186 {
    /// The ten destinations in sidebar order. Read from the group order, not the catalog, which
    /// lists these captures.
    static var destinations: [String] {
        SidebarGroup.allCases.flatMap { ViewCatalog.groupOrder[$0] ?? [] }
    }
    /// `polish-186-<destination>` for each destination: the window with it chosen, idle and refreshed.
    static var entries: [CatalogEntry] {
        destinations.map { name in
            CatalogEntry("polish-186-\(name)") { MainWindow.workspaceCapture($0, selection: name, run: .idle) }
        }
    }
}

/// S-187: the strings the RECOVERY lane adds, in `Resources/Recovery.xcstrings`.
public enum RecoveryStrings {
    public static let table = "Recovery"
    public static let keys = ["recovery.isolated"]

    public static func text(_ key: String, bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
    }

    /// The title bar's subtitle: "Isolated service com.example.label", or empty for the user's own agent.
    public static func subtitle(isolatedService label: String?, bundle: Bundle? = nil) -> String {
        guard let label, !label.isEmpty else { return "" }
        return String(format: text("recovery.isolated", bundle: bundle), label)
    }
    /// S-192: the compact page's filters menu, "Filters" or "Filters (2)" while two narrow the list.
    public static let filterKeys = ["recovery.filters", "recovery.filters.name", "recovery.filters.spoken"]
    public static func filters(_ active: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("recovery.filters", bundle: bundle), locale: locale, active)
    }
    /// What VoiceOver reads for the filters menu: "No filter narrows the list", "2 filters narrow the list".
    public static func filtersSpoken(_ active: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
        String(format: text("recovery.filters.spoken", bundle: bundle), locale: locale, active)
    }
}
