import AppKit
import CroisquesseinKit
import Observation
import SwiftUI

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
    private(set) var sessionActionFailure: String?
    private(set) var checkpointActionFailure: String?
    private var hasSnapshot = false

    @ObservationIgnored private let client: ServiceClient
    @ObservationIgnored private let clock: any CroisquesseinClock
    @ObservationIgnored private weak var runControl: RunControlModel?

    public init(
        client: ServiceClient, clock: any CroisquesseinClock = SystemClock(), runControl: RunControlModel? = nil
    ) {
        self.client = client
        self.clock = clock
        self.runControl = runControl
    }

    /// Asks the service for the snapshot once. A failure keeps the last snapshot and says why.
    public func reload() async {
        do {
            snapshot = try await client.snapshot()
            runControl?.observe(snapshot.hostedRun)
            hasSnapshot = true
            unavailable = nil
        } catch {
            unavailable = String(describing: error)
        }
    }

    var accountActions: ServiceAccountActions? {
        guard hasSnapshot, unavailable == nil, snapshot.accounts.store == .open else { return nil }
        return ServiceAccountActions(client: client) { [weak self] in await self?.reload() }
    }

    var configActions: ServiceConfigActions? {
        guard hasSnapshot, unavailable == nil else { return nil }
        return ServiceConfigActions(client: client) { [weak self] in await self?.reload() }
    }

    var workActions: ServiceWorkActions? {
        guard hasSnapshot, unavailable == nil else { return nil }
        return ServiceWorkActions(client: client) { [weak self] in await self?.reload() }
    }

    var sessionActions: ServiceSessionActions? {
        guard hasSnapshot, unavailable == nil else { return nil }
        return ServiceSessionActions(client: client) { [weak self] failure in
            await self?.completedSessionAction(failure: failure)
        }
    }

    var inboxActions: ServiceInboxActions? {
        guard hasSnapshot, unavailable == nil, snapshot.accounts.store == .open else { return nil }
        return ServiceInboxActions(client: client) { [weak self] in await self?.reload() }
    }

    var metricsActions: ServiceMetricsActions? {
        guard hasSnapshot, unavailable == nil, snapshot.accounts.store == .open else { return nil }
        return ServiceMetricsActions(client: client) { [weak self] in await self?.reload() }
    }

    func answerCheckpoint(_ answer: RunCheckpoint.Answer) async {
        guard let actions = inboxActions,
              let run = snapshot.hostedRun?.run,
              let checkpoint = snapshot.runCheckpoint else { return }
        checkpointActionFailure = await actions.answerCheckpoint(
            run: run, number: checkpoint.number, answer: answer)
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

/// The main window: a split view whose sidebar lists the catalog's main views and whose detail
/// shows the chosen one, or the empty window's line while there is none. The selection is the
/// window's `Navigation` (S-36), which its views read to jump from one to another. Given a model,
/// it draws the service's live snapshot (S-77), with a line above the detail while the service
/// cannot be reached.
public struct MainWindow: View {
    private let fixed: CroisquesseinSnapshot
    private let model: MainWindowModel?
    private let runControl: RunControlModel?
    @State private var navigation: Navigation

    /// The sidebar column's width, shared with the capture body so both draw the same window.
    static let sidebarWidth: CGFloat = 220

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

    public var body: some View {
        NavigationSplitView {
            List(ViewCatalog.mainViews, selection: sidebarSelection) { entry in
                SidebarRow(entry: entry)
            }
            .navigationSplitViewColumnWidth(Self.sidebarWidth)
        } detail: {
            VStack(spacing: 0) {
                if let reason = model?.unavailable { ServiceUnavailableLine(reason: reason) }
                if navigation.view == "sessions", let reason = model?.sessionActionFailure {
                    Text(reason)
                        .typeStyle(.body)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Detail(snapshot: snapshot, selection: navigation.view)
            }
        }
        .toolbar {
            if let runControl {
                ToolbarItem {
                    RunControl(model: runControl, ledger: snapshot.ledger)
                }
            }
        }
        .environment(\.navigation, navigation)
        .environment(\.accountActions, model?.accountActions)
        .environment(\.configActions, model?.configActions)
        .environment(\.dispatchActions, model?.workActions)
        .environment(\.boardActions, model?.workActions)
        .environment(\.sessionActions, model?.sessionActions)
        .environment(\.inboxActionHandler, model?.inboxActions?.handler)
        .environment(\.metricsActions, model?.metricsActions)
        .sheet(item: presentedCheckpoint) { presented in
            switch presented.checkpoint.content {
            case .gate(let gate):
                GateSheet(gate: gate) { answer in
                    Task { await model?.answerCheckpoint(answer) }
                }
                .interactiveDismissDisabled()
            case .digest(let digest):
                DigestSheet(digest: digest) { answer in
                    Task { await model?.answerCheckpoint(answer) }
                }
                .interactiveDismissDisabled()
            }
        }
    }

    private var presentedCheckpoint: Binding<PresentedCheckpoint?> {
        Binding(
            get: {
                guard model != nil,
                      let run = snapshot.hostedRun?.run,
                      let checkpoint = snapshot.runCheckpoint else { return nil }
                return PresentedCheckpoint(run: run, checkpoint: checkpoint)
            },
            set: { _ in }
        )
    }

    private var sidebarSelection: Binding<String?> {
        Binding(get: { navigation.view }, set: { selection in
            guard selection != navigation.view else { return }
            navigation.view = selection
            navigation.item = nil
        })
    }

    /// The same window in plain stacks, for captures: `ImageRenderer` draws a split view and its
    /// list blank, since both are backed by AppKit.
    public struct CaptureBody: View {
        public let snapshot: CroisquesseinSnapshot
        public let selection: String?

        public init(snapshot: CroisquesseinSnapshot, selection: String? = nil) {
            self.snapshot = snapshot
            self.selection = selection
        }

        public var body: some View {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(ViewCatalog.mainViews) { entry in
                        SidebarRow(entry: entry)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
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

                Detail(snapshot: snapshot, selection: selection)
                    .background(Color(nsColor: .windowBackgroundColor))
            }
        }
    }
}

/// "Background service unavailable: <reason>", the menu's own words, above the window's detail.
private struct ServiceUnavailableLine: View {
    let reason: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: StatusRole.attention.symbol)
                .foregroundStyle(StatusRole.attention.role)
            Text(MenuBarContent.Strings.serviceLine(.unavailable(reason)))
                .typeStyle(.body)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct SidebarRow: View {
    let entry: CatalogEntry

    var body: some View {
        if case let .sidebar(title, symbol) = entry.placement {
            Label(title(), systemImage: symbol)
        }
    }
}

private struct PresentedCheckpoint: Identifiable {
    let run: String
    let checkpoint: RunCheckpoint

    var id: String { "\(run)-\(checkpoint.number)" }
}

private struct Detail: View {
    let snapshot: CroisquesseinSnapshot
    let selection: String?

    var body: some View {
        if let selection, let entry = ViewCatalog.entry(named: selection) {
            entry.makeView(snapshot)
        } else {
            EmptyWindow()
        }
    }
}
