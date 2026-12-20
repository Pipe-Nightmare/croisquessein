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
    /// S-165: the Board's one search and its layout live with the scene, so switching between cards
    /// and list, or to Sessions and back, keeps both; another host's Board starts unsearched.
    @State private var search = BoardSearch()
    @State private var layout = RemoteBoardLayout.cards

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
            // S-198: a dropped code the saved host's replacement refused stays open here on its reason.
            if model.hostChange != nil { choosing = true }
        }
        .task(id: phase == .active ? model.pollID : nil) {
            await model.scene(active: phase == .active)
        }
        .onChange(of: model.pollID, initial: true) { _, enrollment in search.follow(enrollment) }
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
                     followed: model.followNotices, scope: model.destinations, query: $search.query,
                     layout: $layout, showSession: { model.destination = .sessions }) {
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
                .probedFrame("client." + choice.rawValue)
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
    /// S-166: above a Board the scope takes one short line, so the cards keep the height; the full
    /// scope is what VoiceOver reads. Settings shows it whole.
    let short: Bool

    package init(permitted: [RemoteDestination], short: Bool = false) {
        self.permitted = permitted
        self.short = short
    }

    /// The short scope's key in `PolishClients.xcstrings`.
    package static let shortKey = "polish.clients.scope.short"

    /// What is drawn: the full scope and how many views stay on the Studio, or the short scope first.
    package static func lines(_ permitted: [RemoteDestination], short: Bool, bundle: Bundle? = nil,
                              locale: Locale = .current) -> [String] {
        let full = ClientText.scope(permitted, bundle: bundle, locale: locale)
        return short ? [RemoteBoardText.text(shortKey, bundle: bundle), full[1]] : full
    }

    /// What is spoken, whichever is drawn: the whole scope.
    package static func spoken(_ permitted: [RemoteDestination], bundle: Bundle? = nil,
                               locale: Locale = .current) -> String {
        ClientText.scope(permitted, bundle: bundle, locale: locale).joined(separator: " ")
    }

    package var body: some View {
        let lines = Self.lines(permitted, short: short)
        Label {
            if short {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(lines[0])
                        Text(lines[1]).foregroundStyle(Palette.textSecondary)
                    }
                    .lineLimit(1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lines[0]).fixedSize(horizontal: false, vertical: true)
                        Text(lines[1]).foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(lines[0]).fixedSize(horizontal: false, vertical: true)
                    Text(lines[1]).foregroundStyle(Palette.textSecondary)
                }
            }
        } icon: {
            Image(systemName: "info.circle")
        }
        .font(.subheadline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(permitted))
        .accessibilityIdentifier("client.scope")
        .probedFrame("client.scope")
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
    /// S-166: the Mac's choice of local mode at the next launch, drawn under the connection so it
    /// stays above the fold of the narrowest window, before pairing; nil draws none, as on the iPad.
    let mode: AnyView?
    let connect: (String) -> Void
    let changeHost: () -> Void

    package init(state: ClientState, host: String?, updated: Date?, permitted: [RemoteDestination],
                 code: Binding<String>, capture: Bool = false, mode: AnyView? = nil,
                 connect: @escaping (String) -> Void, changeHost: @escaping () -> Void) {
        self.mode = mode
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
            if let mode {
                mode
                    .padding(.horizontal, 20).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18))
                    .probedFrame("client.mode")
            }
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
/// mode, stacked below 600 points or at an accessibility type size. Pull to refresh.
struct PadAccounts: View {
    let accounts: RemoteAccountsState?
    let updated: Date
    let stale: Bool
    /// Each card's pause control (S-104).
    var control: (@MainActor (AccountCapacity) -> AccountControl)?
    let refresh: () async -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    /// B-49: whether the cards, and each card's windows, stack in one column. Two cards side by
    /// side cannot hold an accessibility type size on a tablet: at 820 points the second card, its
    /// Pause button and the last update ran off the page.
    static func stacked(width: CGFloat, typeSize: DynamicTypeSize) -> Bool {
        width < 600 || typeSize.isAccessibilitySize
    }

    var body: some View {
        GeometryReader { proxy in
            let stacked = Self.stacked(width: proxy.size.width, typeSize: typeSize)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let accounts {
                        Label(accounts.host.name, systemImage: "desktopcomputer").font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        RemoteAccountsPane(accounts: accounts, updated: updated, stale: stale, compact: stacked,
                                           control: control)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(proxy.size.width < 600 ? 14 : 24).frame(maxWidth: .infinity, alignment: .leading)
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
    /// The scene's search and Board layout (S-165), so either survives a view switch; nil keeps the queue's own.
    private let search: Binding<String>?
    private let layoutChoice: Binding<RemoteBoardLayout>?
    /// Draws plain stacks and the search as a caption, as a capture must: ImageRenderer draws no
    /// scroll view or search field.
    private let capture: Bool
    /// The search over the Board's items, titles and lanes (S-158), when the scene holds none.
    @State private var query = ""
    @State private var layout = RemoteBoardLayout.cards
    /// S-163: the card a compact review was opened from, which VoiceOver returns to on Back (S-166).
    @State private var returnTo: String?
    @AccessibilityFocusState private var focus: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutProbe) private var probe

    /// The least height of a card's touch target, in points.
    package static let minimumTarget: CGFloat = 44

    package init(
        board: RemoteBoardState, updated: Date, stale: Bool, selected: Binding<String?>,
        dispatch: (@MainActor (RemoteBoardState.Row) -> DispatchControl)? = nil, notices: [DispatchEntry] = [],
        followed: [RemoteBoardState.Execution] = [], scope: [RemoteDestination] = RemoteDestination.allCases,
        query: Binding<String>? = nil, layout: Binding<RemoteBoardLayout>? = nil, capture: Bool = false,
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
        search = query
        layoutChoice = layout
        self.capture = capture
        self.showSession = showSession
        self.changeHost = changeHost
        self.refresh = refresh
    }

    private var text: Binding<String> { search ?? $query }
    private var shown: Binding<RemoteBoardLayout> { layoutChoice ?? $layout }

    /// S-166: at an accessibility type size the queue is drawn as at a compact width (its columns
    /// stacked whole and its review in place of the queue, with Back), and its search sits under
    /// the Board's heading rather than in the navigation bar, where it would cover the title.
    private var large: Bool { typeSize.isAccessibilitySize }

    /// Whether the queue stacks its columns and opens a review in place of itself.
    package static func compact(width: CGFloat, typeSize: DynamicTypeSize) -> Bool {
        width < 600 || typeSize.isAccessibilitySize
    }

    package var body: some View {
        let model = RemoteBoardPresentation(board, selected: selected, query: text.wrappedValue)
        let notices = notices.filter { $0.id != model.selection?.id }
        GeometryReader { proxy in
            let compact = Self.compact(width: proxy.size.width, typeSize: typeSize)
            let row = compact ? model.selection : nil
            if capture {
                if let row {
                    review(row, model).frame(maxHeight: .infinity, alignment: .top)
                } else {
                    VStack(spacing: 0) {
                        content(model, notices: notices, width: proxy.size.width, compact: compact)
                            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
                        selection(model).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                // S-158: at compact widths the review replaces the queue, with Back to it.
                // S-166: the queue stays laid out, hidden, under its review, so Back finds it scrolled
                // exactly where it was. Scrolling a new queue back to the card instead left the card's
                // end out of reach with a mouse's scroll bars on macOS 26.
                ZStack {
                    queue(model, notices: notices, proxy: proxy, compact: compact)
                        .opacity(row == nil ? 1 : 0)
                        .allowsHitTesting(row == nil)
                        .accessibilityHidden(row != nil)
                        // A hidden queue draws nothing for a test's probe either.
                        .environment(\.layoutProbe, row == nil ? probe : nil)
                    if let row {
                        ScrollView { review(row, model) }.refreshable { await refresh() }
                    }
                }
            }
        }
        .modifier(QueueSearch(text: text, inBar: !large))
        // S-163: whichever way the review closes, the queue comes back at the card it came from,
        // and VoiceOver to that card (S-166).
        .onChange(of: selected) { _, opened in
            if let opened {
                returnTo = opened
            } else if let target = returnTo {
                returnTo = nil
                focus = target
            }
        }
        .onChange(of: model.selection?.id) { if model.selection == nil { selected = nil } }
    }

    /// The selected item's review in place of a compact queue, with Back to it (S-158).
    private func review(_ row: RemoteBoardState.Row, _ model: RemoteBoardPresentation) -> some View {
        RemoteReviewView(review: RemoteReview(row: row, host: board.host.name, dependents: model.dependents,
                                              control: dispatch?(row)),
                         back: { selected = nil }, showSession: showSession)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func queue(_ model: RemoteBoardPresentation, notices: [DispatchEntry], proxy: GeometryProxy,
                       compact: Bool) -> some View {
        ScrollView {
            content(model, notices: notices, width: proxy.size.width, compact: compact)
        }
        .refreshable { await refresh() }
        // A compact queue's selection is the review in its place, not one under it.
        .safeAreaInset(edge: .bottom) { if !compact { selection(model) } }
    }

    /// The selected item's one review under the queue (S-158), whichever layout chose it.
    @ViewBuilder private func selection(_ model: RemoteBoardPresentation) -> some View {
        if let row = model.selection {
            PadSelection(row: row, dependents: model.dependents, dispatch: dispatch?(row), host: board.host.name,
                         showSession: showSession) { selected = nil }
        }
    }

    private func content(_ model: RemoteBoardPresentation, notices: [DispatchEntry], width: CGFloat,
                         compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                // S-166: at large type Change host goes under the host rather than squeezing its name.
                ViewThatFits(in: .horizontal) {
                    HStack {
                        hostLabel
                        Spacer()
                        changeHostButton
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        hostLabel
                        changeHostButton
                    }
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
                ScopeNote(permitted: scope, short: true)
            }.surface(.surface)
            if capture, !large {
                // The search field, as the window draws it above the queue.
                Label(text.wrappedValue.isEmpty ? ReviewText.text("review.search") : text.wrappedValue,
                      systemImage: "magnifyingglass")
                    .foregroundStyle(text.wrappedValue.isEmpty ? Palette.textSecondary : Palette.textPrimary)
                    .padding(10).frame(maxWidth: 420, alignment: .leading)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
            }
            // S-165: the Board's title and count, then the one switch between its cards and its list.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    title
                    Spacer(minLength: 12)
                    if !board.rows.isEmpty { BoardLayoutSwitch(layout: shown) }
                }
                VStack(alignment: .leading, spacing: 10) {
                    title
                    if !board.rows.isEmpty { BoardLayoutSwitch(layout: shown) }
                }
            }
            if large { searchField }
            if !board.rows.isEmpty {
                let counts = ForEach(model.statuses, id: \.self) { status in
                    HStack(spacing: 6) {
                        StatusLine(status: status)
                        Text(verbatim: String(model.counts[status, default: 0])).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                    .probedFrame("board.count.\(status.rawValue)")
                }
                if large {
                    // S-186: at large type each count takes its own line rather than running off the
                    // edge of a row that only scrolls sideways.
                    VStack(alignment: .leading, spacing: 6) { counts }
                } else if capture {
                    HStack(spacing: 18) { counts }
                } else {
                    ScrollView(.horizontal) { HStack(spacing: 18) { counts } }
                }
            }
            if model.searching, !model.searchMissed {
                Text(ReviewText.matches(model.matches.count))
                    .font(.headline).foregroundStyle(Palette.textSecondary)
                    .accessibilityIdentifier("review.matches")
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
            if model.searchMissed {
                SearchMiss(query: text.wrappedValue, total: board.rows.count) { text.wrappedValue = "" }
            } else if let message = model.emptyMessage {
                Label(message, systemImage: "rectangle.split.3x1").font(.headline)
            } else if shown.wrappedValue == .list {
                RemoteItemList(model: model, selected: $selected, focus: $focus)
                    .frame(maxWidth: 820, alignment: .leading)
            } else if compact {
                RemoteCardColumns(model: model, selected: $selected, width: nil, focus: $focus)
            } else if capture {
                HStack(alignment: .top, spacing: 16) {
                    RemoteCardColumns(model: model, selected: $selected, width: Self.columnWidth(width))
                }
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        RemoteCardColumns(model: model, selected: $selected, width: Self.columnWidth(width))
                    }
                }
            }
        }
        .padding(compact ? 14 : 24).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Three columns across the queue's width, none narrower than a card's title needs.
    static func columnWidth(_ width: CGFloat) -> CGFloat { max(246, (width - 80) / 3) }

    private var title: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(BoardStrings.string("board.title")).font(.largeTitle.bold())
            Text(BoardStrings.itemCount(board.rows.count)).foregroundStyle(Palette.textSecondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .probedFrame("pad.title")
    }

    private var hostLabel: some View {
        Label(board.host.name, systemImage: "desktopcomputer").font(.headline)
            .fixedSize(horizontal: false, vertical: true)
            .probedFrame("pad.host")
    }

    @ViewBuilder private var changeHostButton: some View {
        if capture {
            // ImageRenderer draws no system button: the same words in the same capsule.
            Text(RemoteText.changeHost.text()).font(.headline).foregroundStyle(Palette.tier2)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(Palette.raised, in: Capsule())
                .probedFrame("pad.changeHost")
        } else {
            Button(RemoteText.changeHost.text(), action: changeHost).buttonStyle(.bordered).controlSize(.large)
                .frame(minHeight: Self.minimumTarget)
                .probedFrame("pad.changeHost")
        }
    }

    /// S-166: the search under the Board's heading at large type, as tall as a touch target, with
    /// its clear button beside the words. A capture draws it as a caption.
    private var searchField: some View {
        let query = text.wrappedValue
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.textSecondary).accessibilityHidden(true)
            if capture {
                Text(query.isEmpty ? ReviewText.text("review.search") : query)
                    .foregroundStyle(query.isEmpty ? Palette.textSecondary : Palette.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(ReviewText.text("review.search"), text: text)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("review.search")
            }
            if !query.isEmpty {
                Button { text.wrappedValue = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.textSecondary)
                        .frame(minWidth: Self.minimumTarget, minHeight: Self.minimumTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(RemoteBoardText.text("polish.clients.search.clear"))
                .accessibilityIdentifier("review.search.clear")
                .probedFrame("review.search.clear")
            }
        }
        .padding(.leading, 12)
        .frame(maxWidth: .infinity, minHeight: Self.minimumTarget, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
        .probedFrame("pad.search")
    }
}

/// The queue's search (S-165) in the navigation bar, or, at large type, nowhere there: the queue
/// draws its own under the Board's heading (S-166).
private struct QueueSearch: ViewModifier {
    let text: Binding<String>
    let inBar: Bool

    func body(content: Content) -> some View {
        if inBar {
            content.searchable(text: text, prompt: Text(ReviewText.text("review.search")))
        } else {
            content
        }
    }
}

// MARK: One search and review (S-165)

/// The switch between a remote Board's cards and its list (S-165), drawn by SwiftUI so a capture
/// draws it too. Switching keeps the search, the open review, the host and its freshness.
package struct BoardLayoutSwitch: View {
    @Binding var layout: RemoteBoardLayout

    package init(layout: Binding<RemoteBoardLayout>) { _layout = layout }

    /// Touch keeps 44 points; the Mac's pointer is content with a toolbar's height.
    #if os(iOS)
    static let height: CGFloat = 44
    #else
    static let height: CGFloat = 30
    #endif

    package var body: some View {
        HStack(spacing: 2) {
            ForEach(RemoteBoardLayout.allCases, id: \.self) { choice in
                Button { layout = choice } label: {
                    Label(choice.title(), systemImage: choice.symbol)
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(minHeight: Self.height)
                        .foregroundStyle(Palette.textPrimary)
                        .background { if choice == layout { Capsule().fill(Palette.raised) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(choice == layout ? .isSelected : [])
                .accessibilityIdentifier("board.layout." + choice.rawValue)
                .probedFrame("board.layout." + choice.rawValue)
            }
        }
        .padding(3)
        .overlay(Capsule().stroke(Palette.tier2))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(RemoteBoardText.text("polish.clients.layout"))
    }
}

/// A remote Board's matching cards in their columns (S-158, S-165): each card opens its own review.
/// With a width the columns sit side by side; without one they stack at the width offered.
package struct RemoteCardColumns: View {
    let model: RemoteBoardPresentation
    @Binding var selected: String?
    let width: CGFloat?
    /// The columns drawn, in the Board's order (S-166): one row of a reflowed Board; nil draws all.
    let only: [RemoteBoardPresentation.Column]?
    /// The card VoiceOver returns to after a review closes (S-166); nil moves no focus.
    let focus: AccessibilityFocusState<String?>.Binding?

    package init(model: RemoteBoardPresentation, selected: Binding<String?>, width: CGFloat?,
                 only: [RemoteBoardPresentation.Column]? = nil, focus: AccessibilityFocusState<String?>.Binding? = nil) {
        self.model = model
        _selected = selected
        self.width = width
        self.only = only
        self.focus = focus
    }

    package var body: some View {
        ForEach(only ?? model.columns, id: \.self) { column in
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
                            // S-166: a remote card shows its whole title and what it waits on.
                            ItemCard(card: row, emphasis: model.emphasis(row.id), complete: true)
                        }
                        .probedFrame("card." + row.id)
                        .focusedCard(focus, row.id)
                        .buttonStyle(.plain)
                        .frame(minHeight: PadQueue.minimumTarget)
                        .accessibilityIdentifier(row.id)
                        .accessibilityHint(RemoteBoardText.text("polish.clients.row.hint"))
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

extension View {
    /// Lets VoiceOver's focus return to the card `id` (S-166), where a scene holds one.
    @ViewBuilder func focusedCard(_ focus: AccessibilityFocusState<String?>.Binding?, _ id: String) -> some View {
        if let focus { accessibilityFocused(focus, equals: id) } else { self }
    }
}

/// A remote Board's matching items as one list in the Board's order (S-165), the same rows the
/// cards show: each row opens its own review.
package struct RemoteItemList: View {
    let model: RemoteBoardPresentation
    @Binding var selected: String?
    /// The row VoiceOver returns to after a review closes (S-166); nil moves no focus.
    let focus: AccessibilityFocusState<String?>.Binding?

    package init(model: RemoteBoardPresentation, selected: Binding<String?>,
                 focus: AccessibilityFocusState<String?>.Binding? = nil) {
        self.model = model
        _selected = selected
        self.focus = focus
    }

    package var body: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(model.matches, id: \.id) { row in
                Button { selected = row.id } label: {
                    RemoteItemRow(row: row, emphasis: model.emphasis(row.id))
                }
                .probedFrame("row." + row.id)
                .focusedCard(focus, row.id)
                .buttonStyle(.plain)
                .frame(minHeight: PadQueue.minimumTarget)
                .accessibilityIdentifier(row.id)
                .accessibilityHint(RemoteBoardText.text("polish.clients.row.hint"))
                .accessibilityAddTraits(selected == row.id ? .isSelected : [])
                .probedRow(row.id)
                .id(row.id)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("board.list")
        .probedFrame("board.list")
    }
}

/// One list row: its tier down the leading edge, the item and its complete title, then its
/// status, tier and lane, and what it waits on. The open review's row rises with a ring, as its card does.
struct RemoteItemRow: View {
    let row: RemoteBoardState.Row
    let emphasis: CardEmphasis

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: row.id)
                        .typeStyle(.detail)
                        .monospacedDigit()
                        .foregroundStyle(Palette.textSecondary)
                    Text(verbatim: row.title)
                        .typeStyle(.body)
                        .fontWeight(.medium)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { details }
                    VStack(alignment: .leading, spacing: 6) { details }
                }
                if let line = row.journeyLine {
                    Text(verbatim: line)
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !row.waitsOn.isEmpty {
                    Text(BoardStrings.waitsOn(row.waitsOn))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward")
                .font(.system(size: TypeScale.body, weight: .semibold))
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 10).padding(.horizontal, ItemCard.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, ItemCard.stripeWidth)
        .background(alignment: .leading) { TierStripe(card: row) }
        .background(emphasis == .focused ? Palette.raised : Palette.surface)
        .clipShape(shape)
        .overlay {
            if emphasis != .none {
                shape.strokeBorder(row.tierRole, lineWidth: emphasis == .focused ? 2.5 : 1.5)
            }
        }
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var details: some View {
        StatusLine(status: row.status)
        TierTag(card: row)
        if !row.lane.isEmpty {
            Text(verbatim: row.lane)
                .font(.caption.monospaced().bold())
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
        }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous)
    }
}

/// A search that keeps nothing (S-165): what was asked, how many items clearing it brings back,
/// and the one way back.
package struct SearchMiss: View {
    let query: String
    let total: Int
    let clear: () -> Void

    package init(query: String, total: Int, clear: @escaping () -> Void) {
        self.query = query
        self.total = total
        self.clear = clear
    }

    package var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Palette.textSecondary)
                .accessibilityHidden(true)
            Text(RemoteBoardText.none(query))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(RemoteBoardText.all(total))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: clear) {
                Label(RemoteBoardText.text("polish.clients.search.clear"), systemImage: "xmark.circle")
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Palette.raised, in: Capsule())
                    .overlay { Capsule().strokeBorder(Palette.tier2, lineWidth: 2) }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("search.clear")
            .probedFrame("search.clear")
        }
        .padding(32)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search.none")
        .probedFrame("search.none")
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
