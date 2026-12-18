import CroisquesseinRemote
import SwiftUI

/// The tablet owns a client identity. Backgrounding cancels the read loop,
/// while the last authenticated snapshot remains in this scene's memory.
/// S-157: a collapsible sidebar of labelled rows lists only the destinations the selected host
/// permits; Settings holds pairing, reconnecting and changing hosts.
public struct StudioBoard: View {
    @Environment(\.scenePhase) private var phase
    @State private var model = RemoteMode(storage: KeychainStorage(account: "ipad"))
    @State private var code = ""
    @State private var restore = true
    @State private var columns = NavigationSplitViewVisibility.automatic
    /// This scene opened the host chooser (S-164); the code typed into it stays here, never in the model.
    @State private var choosing = false
    @State private var replacement = ""

    public init() {}

    public var body: some View {
        GeometryReader { proxy in
            NavigationSplitView(columnVisibility: $columns) {
                List(selection: destination) {
                    Section(ClientText.text("client.sidebar")) {
                        ForEach(model.destinations) { choice in
                            Label(choice.title(), systemImage: choice.symbol)
                                .frame(minHeight: 44)
                                .tag(choice)
                                .accessibilityIdentifier("client." + choice.rawValue)
                        }
                    }
                }
                .navigationTitle(model.host ?? RemoteText.title.text())
            } detail: {
                detail
                    .foregroundStyle(Palette.textPrimary)
                    .background(Palette.ground)
            }
            .onChange(of: model.shown) {
                columns = PadSidebar.visibility(width: proxy.size.width, chosen: true)
            }
            .onAppear { columns = PadSidebar.visibility(width: proxy.size.width, chosen: false) }
        }
        .task(id: phase == .active) {
            guard phase == .active, restore else { return }
            restore = false
            // A code copied into the app's container enrolls with nobody at the iPad (H-03).
            await model.restore(from: .client())
        }
        .task(id: phase == .active ? model.pollID : nil) {
            await model.scene(active: phase == .active)
        }
        // S-164: the chooser opens over the queue, review and search, which stay as they were behind it.
        .onChange(of: model.hostChange == nil) { _, closed in
            if closed { choosing = false; replacement = "" }
        }
        .sheet(isPresented: chooserShown) {
            ScrollView {
                HostChooser(host: model.host, change: model.hostChange ?? .choosing, open: model.openRequests,
                            code: $replacement) { input in
                    Task { await model.changeHost(code: input) }
                } retry: {
                    Task { await model.retryHostChange() }
                } cancel: {
                    closeChooser()
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .foregroundStyle(Palette.textPrimary)
            .background(Palette.ground)
        }
    }

    /// Shown while this scene's chooser is open; a swipe down closes it as Cancel does.
    private var chooserShown: Binding<Bool> {
        Binding(get: { choosing && model.hostChange != nil }, set: { if !$0 { closeChooser() } })
    }

    private func openChooser() {
        choosing = true
        model.beginHostChange()
    }

    private func closeChooser() {
        guard choosing else { return }
        choosing = false
        replacement = ""
        if model.hostChange != nil { model.cancelHostChange() }
    }

    /// Pairing from Settings: with a host connected, a new code is checked in the chooser first, so a
    /// failure keeps the host (S-164); without one, or with no code, it connects as before.
    private func pair(_ input: String) {
        if model.paired, !input.isEmpty {
            openChooser()
            Task { await model.changeHost(code: input) }
        } else {
            Task { await model.connect(code: input) }
        }
    }

    private var destination: Binding<RemoteDestination?> {
        Binding(get: { model.shown }, set: { if let choice = $0 { model.destination = choice } })
    }

    private var selected: Binding<String?> {
        Binding(get: { model.selectedItem }, set: { model.selectedItem = $0 })
    }

    @ViewBuilder private var detail: some View {
        let stale = model.status == .stale
        switch (model.shown, model.board, model.updated) {
        case (.projects, let board?, let updated?):
            PadQueue(board: board, updated: updated, stale: stale, selected: selected,
                     dispatch: model.dispatchControl(for:), notices: model.dispatchNotices,
                     followed: model.followNotices, scope: model.destinations,
                     showSession: { model.destination = .sessions }) {
                openChooser()
            } refresh: {
                await model.refresh()
            }
        case (.sessions, _, let updated?):
            PadSessions(sessions: model.sessions, updated: updated, stale: stale,
                        stop: model.stopControl(for:), notices: model.stopNotices) {
                await model.refresh()
            }
        case (.accounts, _, let updated?):
            PadAccounts(accounts: model.accounts, updated: updated, stale: stale, control: model.control(for:)) {
                await model.refresh()
            }
        default:
            ScrollView {
                ClientSettings(state: model.state, host: model.host, updated: model.updated,
                               permitted: model.destinations, code: $code) { input in
                    pair(input)
                } changeHost: {
                    openChooser()
                }
                .padding(24).frame(maxWidth: 620)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// When the iPad's sidebar shows (S-157). Landscape at full width keeps it beside the detail;
/// narrower, as in portrait, Split View or Slide Over, it collapses to the detail alone, and
/// choosing a destination collapses it there too. The sidebar's own control brings it back.
package enum PadSidebar {
    /// The narrowest detail-and-sidebar width: a 320-point sidebar beside a 700-point detail.
    package static let sideBySide: CGFloat = 1020

    package static func visibility(width: CGFloat, chosen: Bool) -> NavigationSplitViewVisibility {
        width >= sideBySide ? .all : chosen ? .detailOnly : .automatic
    }
}

/// The destinations a client offers, drawn in plain stacks (S-157): the Mac's remote window and
/// both shells' captures. Each row has its symbol and its words, a tinted selection and a leading
/// accent; the iPad's live sidebar is a native list of the same rows.
package struct ClientSidebar: View {
    let permitted: [RemoteDestination]
    let shown: RemoteDestination
    let choose: (RemoteDestination) -> Void
    /// The Mac's 173 points; the iPad's sidebar column is wider.
    let width: CGFloat

    package static let width: CGFloat = 173

    package init(permitted: [RemoteDestination], shown: RemoteDestination, width: CGFloat = Self.width,
                 choose: @escaping (RemoteDestination) -> Void) {
        self.permitted = permitted
        self.shown = shown
        self.width = width
        self.choose = choose
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(ClientText.text("client.sidebar"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.textSecondary)
                .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 2)
            ForEach(permitted) { choice in
                Button { choose(choice) } label: {
                    Label(choice.title(), systemImage: choice.symbol)
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .padding(.horizontal, 10)
                        .contentShape(Rectangle())
                        .background {
                            if choice == shown {
                                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.raised)
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(Palette.tier2).frame(width: 3).padding(.vertical, 5)
                                    }
                            }
                        }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 4)
                .accessibilityIdentifier("client." + choice.rawValue)
                .accessibilityAddTraits(choice == shown ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .frame(width: width, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.surface)
    }
}

/// The scope beside the host (S-157): what this client may do, and how many views stay on the
/// Studio, which keeps them out of the sidebar.
package struct ScopeNote: View {
    let permitted: [RemoteDestination]

    package init(permitted: [RemoteDestination]) { self.permitted = permitted }

    package var body: some View {
        let lines = ClientText.scope(permitted)
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(lines[0]).fixedSize(horizontal: false, vertical: true)
                Text(lines[1]).foregroundStyle(Palette.textSecondary)
            }
        } icon: {
            Image(systemName: "info.circle")
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}

/// A client's own Settings (S-157): its host and connection, the scope it is held to, then
/// reconnecting, changing host and pairing with a code. Host administration (enabling access,
/// enrolling and revoking) stays in the Studio's local Settings.
package struct ClientSettings: View {
    let state: ClientState
    let host: String?
    let updated: Date?
    let permitted: [RemoteDestination]
    @Binding var code: String
    /// Draws the code field as a caption, as a capture must: ImageRenderer draws no text field.
    let capture: Bool
    let connect: (String) -> Void
    let changeHost: () -> Void

    package init(state: ClientState, host: String?, updated: Date?, permitted: [RemoteDestination],
                 code: Binding<String>, capture: Bool = false, connect: @escaping (String) -> Void,
                 changeHost: @escaping () -> Void) {
        self.state = state
        self.host = host
        self.updated = updated
        self.permitted = permitted
        _code = code
        self.capture = capture
        self.connect = connect
        self.changeHost = changeHost
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(ClientText.text("client.connection")).font(.title.bold())
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(verbatim: host ?? RemoteText.title.text()).font(.title2.bold())
                } icon: {
                    Image(systemName: "desktopcomputer")
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(host.map { ClientText.host($0) } ?? RemoteText.title.text())
                Label(state.text(), systemImage: state.symbol)
                    .font(.headline)
                    .foregroundStyle(state.showsData && state != .stale ? Palette.tier1 : StatusRole.attention.role)
                    .accessibilityLabel(RemoteText.status.text() + " · " + state.text())
                Text(updated.map { RemoteText.update.text() + " · " + $0.formatted(date: .abbreviated, time: .standard) }
                     ?? ClientText.text("client.update.never"))
                    .monospacedDigit().foregroundStyle(Palette.textSecondary)
                ScopeNote(permitted: permitted)
                // S-164: the saved pairing and a new code are two labelled ways in, and the buttons
                // stack rather than clip in a narrow column or a long translation.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { connectionButtons }
                    VStack(alignment: .leading, spacing: 10) { connectionButtons }
                }
                .buttonStyle(ClientButton())
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18))
            VStack(alignment: .leading, spacing: 10) {
                Text(ClientText.text("client.pair")).font(.title3.bold())
                Text(ClientText.text("client.pair.detail")).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if capture {
                    Text(PolishClientsText.text("polish.clients.pairCode")).foregroundStyle(Palette.textSecondary)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
                } else {
                    SecureField(PolishClientsText.text("polish.clients.pairCode"), text: $code)
                        .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                }
                Button(PolishClientsText.text("polish.clients.connectCode")) {
                    let input = code
                    code = ""
                    connect(input)
                }
                .accessibilityIdentifier("client.connectCode")
                .buttonStyle(ClientButton())
                .disabled(state == .connecting || (!capture && code.isEmpty))
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18))
        }
        .foregroundStyle(Palette.textPrimary)
    }

    @ViewBuilder private var connectionButtons: some View {
        if state.offersReconnect {
            Button(PolishClientsText.text("polish.clients.reconnectSaved")) { connect("") }
                .accessibilityIdentifier("client.reconnect")
        }
        if host != nil {
            Button(RemoteText.changeHost.text(), action: changeHost)
                .accessibilityIdentifier("client.changeHost")
        }
    }
}

/// The host chooser both clients open over the active connection (S-164). It names the host still
/// connected and the requests that stay with it, takes a new code, and checks it with its host
/// before anything is replaced. A failed check stays here with Retry and Return; Cancel, Escape and
/// Return close it with the active host, its review and its place unchanged.
package struct HostChooser: View {
    let host: String?
    let change: HostChange
    let open: Int
    @Binding var code: String
    /// Draws the code field as a caption, as a capture must: ImageRenderer draws no text field.
    let capture: Bool
    let submit: (String) -> Void
    let retry: () -> Void
    let cancel: () -> Void
    @FocusState private var focused: Bool

    /// The chooser's width on the Mac; on the iPad it fills its sheet.
    package static let width: CGFloat = 480

    package init(host: String?, change: HostChange, open: Int, code: Binding<String>, capture: Bool = false,
                 submit: @escaping (String) -> Void, retry: @escaping () -> Void, cancel: @escaping () -> Void) {
        self.host = host
        self.change = change
        self.open = open
        _code = code
        self.capture = capture
        self.submit = submit
        self.retry = retry
        self.cancel = cancel
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(PolishClientsText.text("polish.clients.title"), systemImage: "arrow.left.arrow.right")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            Text(PolishClientsText.current(host))
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if host != nil {
                Label(PolishClientsText.open(open), systemImage: open == 0 ? "checkmark.circle" : "clock")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("hostChange.open")
            }
            if capture {
                Text(code.isEmpty ? PolishClientsText.text("polish.clients.code") : String(repeating: "•", count: 24))
                    .foregroundStyle(Palette.textSecondary)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
            } else {
                SecureField(PolishClientsText.text("polish.clients.code"), text: $code)
                    .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    .focused($focused)
                    .disabled(change == .checking)
                    .onSubmit(primary)
                    .accessibilityIdentifier("hostChange.code")
            }
            outcome
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Spacer(minLength: 0)
                    buttons
                }
                VStack(alignment: .trailing, spacing: 10) { buttons }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .buttonStyle(ClientButton())
        }
        .padding(24)
        .foregroundStyle(Palette.textPrimary)
        .onAppear { focused = true }
    }

    /// Checking, or why the last check failed and that nothing changed.
    @ViewBuilder private var outcome: some View {
        switch change {
        case .choosing:
            EmptyView()
        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(PolishClientsText.text("polish.clients.checking"))
            }
            .font(.headline)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("hostChange.checking")
        case .failed(let failure):
            VStack(alignment: .leading, spacing: 6) {
                Label(failure.text(), systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(StatusRole.attention.role)
                    .fixedSize(horizontal: false, vertical: true)
                if let host {
                    Text(PolishClientsText.kept(host)).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("hostChange.failed")
        }
    }

    /// Cancel, or Return to the host after a failure, on Escape; then Retry or Check and switch on Return.
    @ViewBuilder private var buttons: some View {
        Button(change.failure == nil ? PolishClientsText.text("polish.clients.cancel") : PolishClientsText.back(host),
               action: cancel)
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("hostChange.cancel")
        if change.failure != nil, code.isEmpty {
            Button(PolishClientsText.text("polish.clients.retry"), action: retry)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(ClientButton(prominent: true))
                .accessibilityLabel(PolishClientsText.text("polish.clients.retry.label"))
                .accessibilityIdentifier("hostChange.retry")
        } else {
            Button(PolishClientsText.text("polish.clients.check"), action: primary)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(ClientButton(prominent: true))
                .disabled(change == .checking || (!capture && code.isEmpty))
                .accessibilityIdentifier("hostChange.check")
        }
    }

    private func primary() {
        guard change != .checking else { return }
        guard !code.isEmpty else {
            if change.failure != nil { retry() }
            return
        }
        let input = code
        code = ""
        submit(input)
    }
}

/// A capsule button both clients' connection settings use, at least 44 points tall for touch.
private struct ClientButton: ButtonStyle {
    /// The default action's heavier outline (S-164), so Return's button reads as the primary one.
    var prominent = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).padding(.horizontal, 16).frame(minHeight: 44)
            .foregroundStyle(Palette.textPrimary)
            .background(Palette.raised, in: Capsule())
            .overlay(Capsule().stroke(Palette.tier2, lineWidth: prominent ? 2.5 : 1))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
            .contentShape(Capsule())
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

package struct PadQueue: View {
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
    /// The destinations the host permits, for the scope beside it (S-157).
    var scope: [RemoteDestination] = RemoteDestination.allCases
    var showSession: () -> Void = {}
    let changeHost: () -> Void
    let refresh: () async -> Void
    /// The search over the Board's items, titles and lanes (S-158).
    @State private var query = ""
    /// S-163: the card a compact review was opened from, which the queue scrolls back to on Back.
    @State private var returnTo: String?

    /// The least height of a card's touch target, in points.
    package static let minimumTarget: CGFloat = 44

    package init(
        board: RemoteBoardState, updated: Date, stale: Bool, selected: Binding<String?>,
        dispatch: (@MainActor (RemoteBoardState.Row) -> DispatchControl)? = nil, notices: [DispatchEntry] = [],
        followed: [RemoteBoardState.Execution] = [], scope: [RemoteDestination] = RemoteDestination.allCases,
        showSession: @escaping () -> Void = {}, changeHost: @escaping () -> Void, refresh: @escaping () async -> Void
    ) {
        self.board = board
        self.updated = updated
        self.stale = stale
        _selected = selected
        self.dispatch = dispatch
        self.notices = notices
        self.followed = followed
        self.scope = scope
        self.showSession = showSession
        self.changeHost = changeHost
        self.refresh = refresh
    }

    package var body: some View {
        let model = RemoteBoardPresentation(board, selected: selected, query: query)
        let notices = notices.filter { $0.id != model.selection?.id }
        GeometryReader { proxy in
            let compact = proxy.size.width < 600
            if compact, let row = model.selection {
                // S-158: at compact widths the review replaces the queue, with Back to it.
                ScrollView {
                    RemoteReviewView(review: RemoteReview(row: row, host: board.host.name, dependents: model.dependents,
                                                          control: dispatch?(row)),
                                     back: { selected = nil }, showSession: showSession)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                }
                .refreshable { await refresh() }
            } else {
                queue(model, notices: notices, proxy: proxy, compact: compact)
            }
        }
        .searchable(text: $query, prompt: Text(ReviewText.text("review.search")))
        // S-163: whichever way the review closes, the queue comes back at the card it came from.
        .onChange(of: selected) { _, opened in if let opened { returnTo = opened } }
        .onChange(of: model.selection?.id) { if model.selection == nil { selected = nil } }
    }

    private func queue(_ model: RemoteBoardPresentation, notices: [DispatchEntry], proxy: GeometryProxy,
                       compact: Bool) -> some View {
        ScrollViewReader { reader in
            queueScroll(model, notices: notices, proxy: proxy, compact: compact)
                .onAppear {
                    // S-163: no animation, so the place is kept the same with Reduce Motion on.
                    guard let target = returnTo else { return }
                    returnTo = nil
                    reader.scrollTo(target, anchor: .center)
                }
        }
    }

    private func queueScroll(_ model: RemoteBoardPresentation, notices: [DispatchEntry], proxy: GeometryProxy,
                             compact: Bool) -> some View {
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
                    ScopeNote(permitted: scope)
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
                if model.searching {
                    Text(ReviewText.matches(model.matches.count))
                        .font(.headline).foregroundStyle(Palette.textSecondary)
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
                PadSelection(row: row, dependents: model.dependents, dispatch: dispatch?(row), host: board.host.name,
                             showSession: showSession) { selected = nil }
            }
        }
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
                // S-163: a long queue draws only the cards in view and a few beyond, not thousands.
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(model.groups[column] ?? [], id: \.id) { row in
                        Button { selected = row.id } label: {
                            ItemCard(card: row, emphasis: model.emphasis(row.id))
                        }
                        .buttonStyle(.plain)
                        .frame(minHeight: Self.minimumTarget)
                        .accessibilityIdentifier(row.id)
                        .accessibilityHint(RemoteText.details.text())
                        .accessibilityAddTraits(selected == row.id ? .isSelected : [])
                        .probedRow(row.id)
                        .id(row.id)
                    }
                }
            }
            .frame(width: width, alignment: .leading)
        }
    }
}

/// The selected card's review under the wide iPad queue (S-158): Back, the item and what a
/// confirmation would do, then its one Dispatch (S-126).
package struct PadSelection: View {
    let row: RemoteBoardState.Row
    let dependents: [String]
    let dispatch: DispatchControl?
    let host: String
    var showSession: () -> Void = {}
    /// Back to the queue; nil draws none.
    let close: (() -> Void)?

    package init(row: RemoteBoardState.Row, dependents: [String], dispatch: DispatchControl?, host: String = "Studio",
                 showSession: @escaping () -> Void = {}, close: (() -> Void)?) {
        self.row = row
        self.dependents = dependents
        self.dispatch = dispatch
        self.host = host
        self.showSession = showSession
        self.close = close
    }

    package var body: some View {
        RemoteReviewView(review: RemoteReview(row: row, host: host, dependents: dependents, control: dispatch),
                         back: close, showSession: showSession)
            .padding(20).frame(maxWidth: .infinity, alignment: .leading).background(Palette.raised)
    }
}

extension RemoteMode {
    /// The tablet's scene policy, as `scene(active:)` states it for both clients (S-157).
    func watchScene(active: Bool) async {
        await scene(active: active)
    }
}
