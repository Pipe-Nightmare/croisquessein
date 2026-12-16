import CroisquesseinRemote
import SwiftUI

/// The tablet owns a client identity. Backgrounding cancels the read loop,
/// while the last authenticated snapshot remains in this scene's memory.
public struct StudioBoard: View {
    @Environment(\.scenePhase) private var phase
    @State private var model = RemoteMode(storage: KeychainStorage(account: "ipad"))
    @State private var code = ""
    @State private var selected: String?
    @State private var restore = true
    @State private var pane = StudioPane.board

    public init() {}

    public var body: some View {
        Group {
            if let board = model.board, let updated = model.updated {
                TabView(selection: $pane) {
                    PadQueue(board: board, updated: updated, stale: model.status == .stale, selected: $selected,
                             dispatch: model.dispatchControl(for:), notices: model.dispatchNotices,
                             followed: model.followNotices, showSession: { pane = .sessions }) {
                        selected = nil
                        model.disconnect()
                    } refresh: {
                        await model.refresh()
                    }
                    .tabItem { Label(StudioPane.board.title, systemImage: StudioPane.board.symbol) }
                    .tag(StudioPane.board)
                    PadSessions(sessions: model.sessions, updated: updated, stale: model.status == .stale,
                                stop: model.stopControl(for:), notices: model.stopNotices) {
                        await model.refresh()
                    }
                    .tabItem { Label(StudioPane.sessions.title, systemImage: StudioPane.sessions.symbol) }
                    .tag(StudioPane.sessions)
                    PadAccounts(accounts: model.accounts, updated: updated, stale: model.status == .stale,
                                control: model.control(for:)) {
                        await model.refresh()
                    }
                    .tabItem { Label(StudioPane.accounts.title, systemImage: StudioPane.accounts.symbol) }
                    .tag(StudioPane.accounts)
                }
            } else {
                setup
            }
        }
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.ground)
        .onChange(of: model.pollID) { selected = nil }
        .task(id: phase == .active) {
            guard phase == .active, restore else { return }
            restore = false
            // A code copied into the app's container enrolls with nobody at the iPad (H-03).
            await model.restore(from: .client())
        }
        .task(id: phase == .active ? model.pollID : nil) {
            await model.watchScene(active: phase == .active)
        }
    }

    private var setup: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "desktopcomputer").font(.largeTitle).foregroundStyle(Palette.tier2)
                    .accessibilityHidden(true)
                Text(RemoteText.title.text()).font(.title.bold())
                Text(model.status.text()).multilineTextAlignment(.center)
                    .accessibilityLabel(RemoteText.status.text() + " · " + model.status.text())
                if let name = model.host { Text(verbatim: name).font(.headline) }
                SecureField(RemoteText.code.text(), text: $code)
                    .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                Button(RemoteText.connect.text()) {
                    let input = code
                    code = ""
                    Task { await model.connect(code: input) }
                }
                .disabled(model.status == .connecting)
                .buttonStyle(.borderedProminent).controlSize(.large)
                .tint(Palette.textPrimary).foregroundStyle(Palette.surface)
            }
            .padding(26).frame(maxWidth: 460)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 22))
            .padding()
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The Studio's sessions on the tablet: the same rows and Stop cleanly as the Mac's remote mode,
/// stacked below 600 points. Pull to refresh.
struct PadSessions: View {
    let sessions: RemoteSessionsState?
    let updated: Date
    let stale: Bool
    /// Each row's Stop cleanly, and stops whose rows have gone (S-105).
    var stop: (@MainActor (SessionRowModel) -> SessionStopControl)?
    var notices: [SessionStop] = []
    let refresh: () async -> Void

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 600
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let sessions {
                        Label(sessions.host.name, systemImage: "desktopcomputer").font(.headline)
                        RemoteSessionsPane(sessions: sessions, updated: updated, stale: stale, compact: compact,
                                           stop: stop, notices: notices)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(compact ? 14 : 24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .refreshable { await refresh() }
        }
    }
}

/// The Studio's accounts on the tablet: the same cards and pause controls as the Mac's remote
/// mode, stacked below 600 points. Pull to refresh.
struct PadAccounts: View {
    let accounts: RemoteAccountsState?
    let updated: Date
    let stale: Bool
    /// Each card's pause control (S-104).
    var control: (@MainActor (AccountCapacity) -> AccountControl)?
    let refresh: () async -> Void

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 600
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let accounts {
                        Label(accounts.host.name, systemImage: "desktopcomputer").font(.headline)
                        RemoteAccountsPane(accounts: accounts, updated: updated, stale: stale, compact: compact,
                                           control: control)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(compact ? 14 : 24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .refreshable { await refresh() }
        }
    }
}

extension RemoteMode {
    func watchScene(active: Bool) async {
        guard active else { return }
        await watch()
    }
}

struct PadQueue: View {
    let board: RemoteBoardState
    let updated: Date
    let stale: Bool
    @Binding var selected: String?
    /// The selected card's Dispatch (S-126); nil draws none, as for a reader that cannot act.
    var dispatch: (@MainActor (RemoteBoardState.Row) -> DispatchControl)?
    /// This client's Dispatches that carry an outcome, so one whose card is not selected or has
    /// left the Board still says what happened.
    var notices: [DispatchEntry] = []
    /// The executions the Studio follows for other Dispatches, from any client (S-127).
    var followed: [RemoteBoardState.Execution] = []
    var showSession: () -> Void = {}
    let changeHost: () -> Void
    let refresh: () async -> Void

    var body: some View {
        let model = RemoteBoardPresentation(board, selected: selected)
        let notices = notices.filter { $0.id != model.selection?.id }
        GeometryReader { proxy in
            let compact = proxy.size.width < 600
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label(board.host.name, systemImage: "desktopcomputer").font(.headline)
                            Spacer()
                            Button(RemoteText.changeHost.text(), action: changeHost).buttonStyle(.bordered).controlSize(.large)
                        }
                        Label((stale ? RemoteText.stale : .fresh).text(),
                              systemImage: stale ? "wifi.slash" : "checkmark.shield.fill")
                            .font(.headline).foregroundStyle(stale ? StatusRole.attention.role : Palette.tier1)
                        Text(RemoteText.update.text() + " · " + updated.formatted(date: .abbreviated, time: .standard))
                            .font(.subheadline).monospacedDigit().foregroundStyle(Palette.textSecondary)
                        if board.failedAt != nil, let read = board.readAt {
                            Label(RemoteText.sourceStale.text() + " · " + read.formatted(),
                                  systemImage: "exclamationmark.triangle.fill")
                        }
                    }.surface(.surface)
                    HStack(alignment: .firstTextBaseline) {
                        Text(BoardStrings.string("board.title")).font(.largeTitle.bold())
                        Text(BoardStrings.itemCount(board.rows.count)).foregroundStyle(Palette.textSecondary)
                    }
                    if !board.rows.isEmpty {
                        ScrollView(.horizontal) {
                            HStack(spacing: 18) {
                                ForEach(model.statuses, id: \.self) { status in
                                    HStack(spacing: 6) {
                                        StatusLine(status: status)
                                        Text(verbatim: String(model.counts[status, default: 0])).monospacedDigit()
                                    }.accessibilityElement(children: .combine)
                                }
                            }
                        }
                    }
                    RecentOutcomes(model.recent)
                    if !notices.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(RemoteText.dispatchTitle.text()).font(.title3.bold())
                            ForEach(notices) { DispatchItem(entry: $0, showSession: showSession) }
                        }.surface(.surface)
                    }
                    if !followed.isEmpty {
                        FollowedList(executions: followed).surface(.surface)
                    }
                    if let message = model.emptyMessage {
                        Label(message, systemImage: "rectangle.split.3x1").font(.headline)
                    } else if compact {
                        columns(model, width: nil)
                    } else {
                        ScrollView(.horizontal) {
                            HStack(alignment: .top, spacing: 16) {
                                columns(model, width: max(246, (proxy.size.width - 80) / 3))
                            }
                        }
                    }
                }.padding(compact ? 14 : 24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .refreshable { await refresh() }
            .safeAreaInset(edge: .bottom) {
                if let row = model.selection {
                    PadSelection(row: row, dependents: model.dependents, dispatch: dispatch?(row),
                                 showSession: showSession) { selected = nil }
                }
            }
        }
        .onChange(of: model.selection?.id) { if model.selection == nil { selected = nil } }
    }

    private func columns(_ model: RemoteBoardPresentation, width: CGFloat?) -> some View {
        ForEach(model.columns, id: \.self) { column in
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(column.title).font(.title3.bold())
                    Spacer()
                    Text(verbatim: String(model.groups[column]?.count ?? 0))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(Palette.textSecondary)
                }
                if !column.lane.isEmpty {
                    Text(verbatim: column.lane).font(.caption.monospaced().bold())
                        .foregroundStyle(Palette.textSecondary)
                }
                ForEach(model.groups[column] ?? [], id: \.id) { row in
                    Button { selected = row.id } label: {
                        ItemCard(card: row, emphasis: model.emphasis(row.id))
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier(row.id)
                    .accessibilityHint(RemoteText.details.text())
                    .accessibilityAddTraits(selected == row.id ? .isSelected : [])
                }
            }
            .frame(width: width, alignment: .leading)
        }
    }
}

/// The selected card under the iPad queue: its status and lines, then its Dispatch (S-126).
package struct PadSelection: View {
    let row: RemoteBoardState.Row
    let dependents: [String]
    let dispatch: DispatchControl?
    var showSession: () -> Void = {}
    /// Nil draws no Close, as in a capture, which cannot draw a bordered system button.
    let close: (() -> Void)?

    package init(row: RemoteBoardState.Row, dependents: [String], dispatch: DispatchControl?,
                 showSession: @escaping () -> Void = {}, close: (() -> Void)?) {
        self.row = row
        self.dependents = dependents
        self.dispatch = dispatch
        self.showSession = showSession
        self.close = close
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: row.id + " · " + row.title).font(.headline)
                Spacer()
                if let close {
                    Button(RemoteText.close.text(), action: close).buttonStyle(.bordered).controlSize(.large)
                }
            }
            StatusLine(status: row.status)
            if !row.waitsOn.isEmpty {
                Label(BoardStrings.waitsOn(row.waitsOn), systemImage: "arrow.turn.up.left")
            }
            if !dependents.isEmpty {
                Label(RemoteText.dependents.text() + " · " + dependents.formatted(),
                      systemImage: "arrow.turn.down.right")
            }
            if let dispatch, dispatch.dispatchable || dispatch.outcome != nil {
                DispatchItem(entry: DispatchEntry(id: row.id, title: row.title, control: dispatch),
                             showsSubject: false, showSession: showSession)
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading).background(Palette.raised)
    }
}
