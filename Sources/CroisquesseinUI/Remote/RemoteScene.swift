import AppKit
import CroisquesseinKit
import CroisquesseinRemote
import SwiftUI

private struct ModeChoice: View {
    @AppStorage(MacMode.key) var remote = false
    var preview: Bool? = nil
    var body: some View {
        if let preview {
            Label(RemoteText.remoteNext.text(), systemImage: preview ? "checkmark.square.fill" : "square")
        } else {
            Toggle(RemoteText.remoteNext.text(), isOn: $remote)
                .accessibilityHint(RemoteText.localNext.text())
        }
    }
}

/// The Mac's remote client (S-157): one connection the window and the Settings command share, so
/// pairing, reconnecting or changing host from either is what both show. Made only in remote mode,
/// where no local agent is started.
@MainActor public final class RemoteSession {
    let model: RemoteMode
    /// Restoring the saved enrollment happens once, whichever scene appears first.
    var restored = false

    public init() { model = RemoteMode() }

    init(model: RemoteMode) {
        self.model = model
        restored = true
    }
}

/// The Mac in remote mode (S-157): a sidebar of only the destinations the selected host permits,
/// beside the Studio's Board, Sessions or Accounts, or this client's own connection Settings.
/// Before a host answers, and after its data is cleared, Settings is the only destination.
public struct RemoteScene: View {
    @State private var model: RemoteMode
    @State private var code = ""
    /// This window opened the host chooser (S-164): the main window and the Settings window share one
    /// connection, and only the window asked shows the sheet. Its code stays here, never in the model.
    @State private var choosing = false
    @State private var replacement = ""
    /// S-165: the Board's one search and its layout live with the window, so switching between cards
    /// and list, or to Sessions or Settings and back, keeps both; another host's Board starts unsearched.
    @State private var search = BoardSearch()
    @State private var layout = RemoteBoardLayout.cards
    @Environment(\.scenePhase) private var phase
    private let session: RemoteSession?
    private let preview: Bool
    /// The Settings command's window: this client's connection settings alone.
    private let settingsOnly: Bool

    public init(session: RemoteSession, settingsOnly: Bool = false) {
        self.session = session
        preview = false
        self.settingsOnly = settingsOnly
        _model = State(initialValue: session.model)
    }

    init(model: RemoteMode, settingsOnly: Bool = false, query: String = "") {
        session = nil
        preview = true
        self.settingsOnly = settingsOnly
        _model = State(initialValue: model)
        _search = State(initialValue: BoardSearch(query: query))
    }

    public var body: some View {
        Group {
            if settingsOnly {
                settings.frame(minWidth: 520, minHeight: 560)
            } else {
                HStack(spacing: 0) {
                    ClientSidebar(permitted: model.destinations, shown: model.shown) { model.destination = $0 }
                    Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(minWidth: 860 + ClientSidebar.width, minHeight: 530)
            }
        }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
        .task {
            guard !preview, !settingsOnly else { return }
            #if DEBUG
            // An isolated walkthrough supplies a single enrollment through a pipe.
            if ServiceIdentity.label() != ServiceIdentity.label,
               UserDefaults.standard.bool(forKey: "CroisquesseinRemoteFixture") {
                model = RemoteMode(storage: MemoryStorage())
                let input = await Task.detached { readLine() }.value
                await model.connect(code: input ?? "")
                let summary = "Fixture connection " + model.status.rawValue + " " + (model.host ?? "—") + "\n"
                FileHandle.standardOutput.write(Data(summary.utf8))
                // S-164: later lines drive a host change as the chooser's controls do, so a walkthrough
                // with no pointer can watch real reads across each transition. A code line is never echoed.
                let commands = Task { @MainActor in
                    while let line = await Task.detached(operation: { readLine() }).value {
                        var outcome = ""
                        switch line {
                        case "open": openChooser()
                        // B-22: the open review's Dispatch, sent as its button sends it.
                        case "dispatch":
                            let control = await model.fixtureDispatch()
                            outcome = " outcome " + (control?.outcome.map { String(describing: $0) } ?? "none")
                                + " declined " + (control?.declined?.rawValue ?? "none")
                        // S-197: the open review's Dispatch goes down, keeping the row shown; `dispatch` releases it.
                        case "press": model.fixturePress()
                        case "cancel": closeChooser()
                        case "retry": await model.retryHostChange()
                        case let line where line.hasPrefix("select "): model.selectedItem = String(line.dropFirst(7))
                        case let line where line.hasPrefix("destination "):
                            model.destination = RemoteDestination(rawValue: String(line.dropFirst(12))) ?? model.destination
                        case let line where line.hasPrefix("code "): await model.changeHost(code: String(line.dropFirst(5)))
                        default: continue
                        }
                        let command = line.hasPrefix("code ") ? "code" : line
                        FileHandle.standardOutput.write(Data(("Fixture command \(command): change "
                            + "\(model.hostChange.map { String(describing: $0) } ?? "closed") host \(model.host ?? "-")"
                            + " status \(model.status.rawValue)\(outcome)\n").utf8))
                    }
                }
                defer { commands.cancel() }
                // S-164: a host change ends one host's watch; the next host's starts here, one at a time.
                while model.pollID != nil, !Task.isCancelled {
                    await model.watch {
                        var receipt = "Fixture Board \(model.status.rawValue) \(model.host ?? "-")"
                            + " rows \(model.board?.rows.count ?? 0)"
                            + " review \(model.selectedItem ?? "-") at \(model.destination.rawValue)"
                            + " open \(model.openRequests) chooser \(model.hostChange.map { String(describing: $0) } ?? "closed")"
                            + " destinations \(model.destinations.map(\.rawValue).joined(separator: ","))\n"
                        if let sessions = model.sessions {
                            receipt += "Fixture Sessions rows \(sessions.rows.count)" + sessions.rows.map {
                                " \($0.item) \($0.provider.rawValue) \($0.status.rawValue) lease \($0.lease.state.rawValue)"
                                    + " \($0.lease.kind ?? "-") tokens \($0.tokens.map(String.init) ?? "-")"
                                    + " files \($0.diffstat.map { String($0.files) } ?? "-")"
                            }.joined(separator: ";") + "\n"
                        }
                        if let accounts = model.accounts {
                            receipt += "Fixture Accounts" + accounts.accounts.map { account in
                                " \(account.provider.rawValue)" + account.windows.map {
                                    " \($0.window.rawValue) \($0.usedPercent.map { String(format: "%.0f", $0) } ?? "-")"
                                        + " \($0.source?.rawValue ?? "none")"
                                }.joined() + " paused \(account.paused) cooling \(account.cooling != nil)"
                                    + " workers \(account.workers)"
                            }.joined(separator: ";") + "\n"
                        }
                        FileHandle.standardOutput.write(Data(receipt.utf8))
                    }
                }
                return
            }
            #endif
            guard let session, !session.restored else { return }
            session.restored = true
            // A code dropped in Application Support enrolls with nobody at this Mac (H-03).
            await model.restore(from: .client())
            // S-198: a dropped code the saved host's replacement refused stays open here on its reason.
            if model.hostChange != nil { choosing = true }
        }
        .task(id: phase == .active ? model.pollID : nil) {
            guard !preview, !settingsOnly, model.pollID != nil else { return }
            #if DEBUG
            if ServiceIdentity.label() != ServiceIdentity.label,
               UserDefaults.standard.bool(forKey: "CroisquesseinRemoteFixture") { return }
            #endif
            // S-157: nothing is read while the app is in the background; its return reads at once.
            await model.scene(active: phase == .active)
        }
        .onChange(of: model.hostChange == nil) { _, closed in
            if closed { choosing = false; replacement = "" }
        }
        .onChange(of: model.pollID, initial: true) { _, enrollment in search.follow(enrollment) }
        // S-164: the chooser opens over the review, search and scroll, which stay as they were behind it.
        .sheet(isPresented: chooserShown) {
            HostChooser(host: model.host, change: model.hostChange ?? .choosing, open: model.openRequests,
                        code: $replacement) { input in
                Task { await model.changeHost(code: input) }
            } retry: {
                Task { await model.retryHostChange() }
            } cancel: {
                closeChooser()
            }
            .frame(width: HostChooser.width)
            .background(Palette.ground)
        }
    }

    /// Shown while this window's chooser is open; closing it any other way is Cancel.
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

    @ViewBuilder private var detail: some View {
        let shown = model.shown
        if let pane = shown.pane, let board = model.board, let updated = model.updated {
            RemoteBoardPanel(board: board, sessions: model.sessions, accounts: model.accounts, updated: updated,
                             stale: model.status == .stale, chosen: pane, permitted: model.destinations,
                             accountControl: model.control(for:), sessionStop: model.stopControl(for:),
                             stopNotices: model.stopNotices, dispatches: model.dispatchEntries,
                             followed: model.followNotices,
                             selected: Binding(get: { model.selectedItem }, set: { model.selectedItem = $0 }),
                             review: model.dispatchControl(for:), search: $search.query, layoutChoice: $layout,
                             showSessions: { model.destination = .sessions }) {
                openChooser()
            }
        } else if preview {
            // ImageRenderer draws a scroll view blank: a capture draws its top, as the window first shows it.
            settings.padding(30).frame(maxWidth: 640).frame(maxHeight: .infinity, alignment: .top)
        } else {
            ScrollView { settings.padding(30).frame(maxWidth: 640) }
                .frame(maxWidth: .infinity)
        }
    }

    /// This client's connection, then the choice of mode at the next launch (above the fold of the
    /// narrowest window, S-166), then pairing with a code.
    private var settings: some View {
        ClientSettings(state: model.state, host: model.host, updated: model.updated,
                       permitted: model.destinations, code: $code, capture: preview,
                       mode: AnyView(ModeChoice(preview: preview ? true : nil))) { input in
            pair(input)
        } changeHost: {
            openChooser()
        }
    }
}

/// Local settings only. An enrollment is handed out once, not read back from the host.
public struct RemoteSettings: View {
    @State private var showing = false
    public init() {}
    public var body: some View {
        Button(RemoteText.title.text()) { showing = true }
            .padding(8)
            .sheet(isPresented: $showing) { HostPanel() }
    }
}

/// Connected devices on the Mac (S-157): this Mac as a host, where access is enabled, each device
/// is enrolled, its status read and its credential revoked, apart from this Mac as a client, which
/// only chooses remote mode for the next launch. Pairing, reconnecting and changing host belong to
/// the client's own Settings.
struct HostPanel: View {
    var preview = false
    @Environment(\.dismiss) private var dismiss
    @State private var ip = ""
    @State private var port = "7482"
    @State private var name = ""
    @State private var state: StudioStatus?
    @State private var error = false
    @State private var busy = false
    @State private var copied = false

    init(preview: Bool = false, state: StudioStatus? = nil) {
        self.preview = preview
        _state = State(initialValue: state)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(RemoteText.title.text(), systemImage: "network").font(.title.bold())
            VStack(alignment: .leading, spacing: 12) {
                Text(WorkspaceStrings.text("workspace.devices.host")).font(.title3.bold())
                Text(WorkspaceStrings.text("workspace.devices.host.detail")).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                hostControls
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16))
            VStack(alignment: .leading, spacing: 12) {
                Text(WorkspaceStrings.text("workspace.devices.client")).font(.title3.bold())
                Text(WorkspaceStrings.text("workspace.devices.client.detail")).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ModeChoice(preview: preview ? false : nil)
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16))
            if !preview {
                Button(RemoteText.close.text()) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .buttonStyle(ConnectionButton())
        .disabled(busy)
        .padding(28).frame(width: 560)
        .frame(maxWidth: preview ? .infinity : nil, maxHeight: preview ? .infinity : nil, alignment: .top)
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
        .onAppear { if !preview { perform(.status) } }
    }

    /// Enable, enroll, status and revoke: what only the host does.
    @ViewBuilder private var hostControls: some View {
        HStack {
            Text(RemoteText.host.text()).font(.headline)
            Spacer()
            Text(status.text())
            Button(RemoteText.reload.text()) { perform(.status) }
        }
        if let address = state?.address {
            HStack {
                Text(verbatim: "\(state?.name ?? "") · \(address.ip):\(address.port)")
                Spacer()
                Button(RemoteText.disable.text()) { perform(.disable) }
            }
            HStack {
                Button(RemoteText.enroll.text()) { perform(.enroll) }
                    .disabled(state?.ready != true)
                if let invitation = state?.invitation {
                    Button((copied ? RemoteText.copied : .copy).text()) {
                        guard let code = try? invitation.code() else { return }
                        let board = NSPasteboard.general
                        board.clearContents()
                        board.setString(code, forType: .string)
                        board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
                        copied = true
                    }
                    Text(verbatim: String(invitation.client.uuidString.prefix(8))).monospaced()
                }
            }
            let clients = state?.clients ?? []
            Text(WorkspaceStrings.devices(clients.count)).font(.headline)
            let list = VStack(alignment: .leading, spacing: 8) {
                ForEach(clients, id: \.self) { client in
                    HStack {
                        Text(verbatim: client.uuidString).monospaced()
                        Spacer()
                        Button(RemoteText.revoke.text(), role: .destructive) { perform(.revoke(client)) }
                            .accessibilityLabel(RemoteText.revoke.text() + " " + client.uuidString.prefix(8))
                    }
                }
            }
            if preview {
                list
            } else {
                ScrollView { list }.frame(height: 105)
            }
        } else {
            if preview {
                FieldCaption(text: RemoteText.name.text())
                FieldCaption(text: RemoteText.address.text())
                FieldCaption(text: port)
            } else {
                TextField(RemoteText.name.text(), text: $name)
                TextField(RemoteText.address.text(), text: $ip)
                TextField(RemoteText.port.text(), text: $port)
            }
            Button(RemoteText.enable.text()) { perform(.enable(.init(ip: ip, port: UInt16(port) ?? 0), name)) }
                .disabled(name.isEmpty || ip.isEmpty)
        }
    }

    private var status: RemoteText {
        if error { return .unavailable }
        if state?.ready == true { return .enabled }
        return state?.address == nil ? .disabled : .pending
    }

    private func perform(_ action: StudioAdmin) {
        busy = true
        copied = false
        Task {
            defer { busy = false }
            do {
                state = try await action.submit()
                if case .enable = action {
                    try await Task.sleep(for: .milliseconds(250))
                    state = try await StudioAdmin.status.submit()
                }
                error = false
            } catch { self.error = true }
        }
    }
}

/// ImageRenderer cannot draw AppKit-backed input controls.
private struct FieldCaption: View {
    let text: String
    var body: some View {
        Text(text).foregroundStyle(Palette.textSecondary)
            .padding(6).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct ConnectionButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).padding(.horizontal, 15).padding(.vertical, 8)
            .foregroundStyle(Palette.textPrimary)
            .background(Palette.raised, in: Capsule())
            .overlay(Capsule().stroke(Palette.tier2))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
    }
}

struct RemoteBoardPanel: View {
    let board: RemoteBoardState
    /// Nil until the Studio has answered a Sessions read.
    let sessions: RemoteSessionsState?
    /// Nil until the Studio has answered an Accounts read.
    let accounts: RemoteAccountsState?
    let updated: Date
    let stale: Bool
    @State var pane = StudioPane.board
    @Environment(\.drawsForCapture) private var drawsForCapture
    /// The header's strings in another locale, for a test that draws every one (B-10); nil uses the app's.
    @Environment(\.remoteHeaderLocalisation) private var localisation
    /// The width a scroll view's bar takes from what it shows: none for overlay scroll bars, a
    /// track's width when the Mac always shows them, as with a mouse and no trackpad (S-165).
    @State private var scrollerInset = Self.scrollerInset()
    /// Each account card's pause control (S-104); nil draws the cards without one.
    let accountControl: (@MainActor (AccountCapacity) -> AccountControl)?
    /// Each session row's Stop cleanly, and stops whose rows have gone (S-105); nil draws none.
    let sessionStop: (@MainActor (SessionRowModel) -> SessionStopControl)?
    let stopNotices: [SessionStop]
    /// The Board's Dispatch column (S-126): eligible cards and this client's Dispatches. Nil draws
    /// none, as for a capture of a reader that cannot act. Local Board actions never appear here.
    let dispatches: [DispatchEntry]?
    /// The executions the Studio follows for other Dispatches, from any client (S-127).
    let followed: [RemoteBoardState.Execution]
    /// The pane the client's sidebar chose (S-157); nil keeps the panel's own switch.
    let chosen: StudioPane?
    /// What the host permits, for the scope beside it (S-157); nil says nothing.
    let permitted: [RemoteDestination]?
    /// Opens Sessions from a started Dispatch when the sidebar owns the choice (S-157).
    let showSessions: (() -> Void)?
    /// The item whose review is open (S-158); nil browses.
    let selected: Binding<String?>?
    /// Each row's Dispatch, for browsing and reviewing one item (S-158). With it the column searches
    /// every item and a Dispatch is sent only from that item's review; nil keeps the plain column.
    let review: (@MainActor (RemoteBoardState.Row) -> DispatchControl)?
    /// The search over the Board's items, titles and lanes (S-158), when the scene holds none.
    @State var query: String
    /// The scene's one search (S-165), so switching layout or destination keeps it; nil keeps the panel's own.
    private let search: Binding<String>?
    /// Cards or list (S-165), when the scene holds none.
    @State private var layout: RemoteBoardLayout
    private let layoutChoice: Binding<RemoteBoardLayout>?
    let changeHost: () -> Void

    init(board: RemoteBoardState, sessions: RemoteSessionsState?, accounts: RemoteAccountsState? = nil, updated: Date,
         stale: Bool, pane: StudioPane = .board, chosen: StudioPane? = nil, permitted: [RemoteDestination]? = nil,
         accountControl: (@MainActor (AccountCapacity) -> AccountControl)? = nil,
         sessionStop: (@MainActor (SessionRowModel) -> SessionStopControl)? = nil, stopNotices: [SessionStop] = [],
         dispatches: [DispatchEntry]? = nil, followed: [RemoteBoardState.Execution] = [],
         selected: Binding<String?>? = nil, review: (@MainActor (RemoteBoardState.Row) -> DispatchControl)? = nil,
         query: String = "", search: Binding<String>? = nil, layout: RemoteBoardLayout = .cards,
         layoutChoice: Binding<RemoteBoardLayout>? = nil, showSessions: (() -> Void)? = nil,
         changeHost: @escaping () -> Void) {
        self.board = board
        self.sessions = sessions
        self.accounts = accounts
        self.updated = updated
        self.stale = stale
        _pane = State(initialValue: pane)
        self.accountControl = accountControl
        self.sessionStop = sessionStop
        self.stopNotices = stopNotices
        self.dispatches = dispatches
        self.followed = followed
        self.chosen = chosen
        self.permitted = permitted
        self.showSessions = showSessions
        self.selected = selected
        self.review = review
        _query = State(initialValue: query)
        self.search = search
        _layout = State(initialValue: layout)
        self.layoutChoice = layoutChoice
        self.changeHost = changeHost
    }

    private var text: Binding<String> { search ?? $query }
    private var shown: Binding<RemoteBoardLayout> { layoutChoice ?? $layout }

    /// The pane drawn: the sidebar's choice, or the panel's own.
    private var current: StudioPane { chosen ?? pane }

    private var hostLabel: some View {
        Label(board.host.name, systemImage: "desktopcomputer").font(.title2.bold()).lineLimit(1)
            .probedFrame("remote.host")
    }

    /// Fresh, or the pane's own words for its last read, as a symbol, a role and words.
    private var freshness: some View {
        Label(stale ? staleText : RemoteText.fresh.text(localisation), systemImage: stale ? "wifi.slash" : "checkmark.shield.fill")
            .font(.headline)
            .foregroundStyle(stale ? StatusRole.attention.role : Palette.tier1)
            .accessibilityIdentifier("remote.freshness")
            .probedFrame("remote.freshness")
    }

    private var updateLabel: some View {
        Text(RemoteText.update.text(localisation) + " · " + updated.formatted(date: .abbreviated, time: .standard))
            .monospacedDigit().foregroundStyle(Palette.textSecondary)
    }

    private var changeHostButton: some View {
        Button(RemoteText.changeHost.text(localisation), action: changeHost).buttonStyle(ConnectionButton())
            .probedFrame("remote.changeHost")
    }

    /// Every view through the same projections the Studio sends, from one snapshot.
    static func capture(_ snapshot: CroisquesseinSnapshot, stale: Bool, pane: StudioPane = .board) -> Self {
        let host = StudioIdentity(version: StudioClient.version, name: "Studio")
        return Self(board: RemoteBoardState(snapshot: snapshot, host: host),
                    sessions: RemoteSessionsState(snapshot: snapshot, host: host),
                    accounts: RemoteAccountsState(snapshot: snapshot, host: host),
                    updated: snapshot.now ?? Date(timeIntervalSince1970: 0), stale: stale, pane: pane, changeHost: {})
    }

    var body: some View {
        VStack(spacing: 0) {
            // S-159: in a narrow window, or with a long translation, the header takes two lines
            // rather than cutting the stale status or the last update.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    hostLabel
                    freshness
                    Spacer()
                    if chosen == nil { PaneSwitch(pane: $pane) }
                    updateLabel
                    changeHostButton
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 16) {
                        hostLabel
                        Spacer(minLength: 0)
                        if chosen == nil { PaneSwitch(pane: $pane) }
                        changeHostButton
                    }
                    freshness.fixedSize(horizontal: false, vertical: true)
                    updateLabel
                }
            }
            .padding(20).background(Palette.surface)
            if let permitted {
                // S-166: one short line, so the narrowest window keeps its height for the cards.
                ScopeNote(permitted: permitted, short: true)
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.horizontal, 20).padding(.bottom, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.surface)
            }
            if current == .sessions {
                sessionsPane
            } else if current == .accounts {
                accountsPane
            } else if let review {
                browsePane(review)
            } else {
                if board.failedAt != nil, let readAt = board.readAt {
                    Label(RemoteText.sourceStale.text() + " · " + readAt.formatted(),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.headline).padding(.top, 16)
                }
                HStack(alignment: .top, spacing: 0) {
                    if board.rows.isEmpty, board.failedAt != nil || board.readAt != nil {
                        Label((board.readAt == nil ? RemoteText.sourceFailed : .empty).text(),
                              systemImage: "rectangle.split.3x1")
                            .font(.title.bold()).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        BoardView(remote: board)
                    }
                    if dispatches != nil || !followed.isEmpty || !board.outcomes.isEmpty {
                        dispatchColumn
                    }
                }
                // The Board pane keeps to the window's height, so the header above it stays in view (B-18).
                .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
                .clipped()
            }
        }
        .frame(minWidth: 860, minHeight: 520)
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
    }

    /// The Board with its Dispatch column in one state (S-126): S-201 carries `outcome`, S-203 is
    /// eligible and untouched, and S-202 waits on S-201. Fixture rows, so every pair matches.
    static func dispatchCapture(_ outcome: BoardDispatch.Outcome?, stale: Bool = false) -> Self {
        let fixture = DispatchFixture(outcome: outcome)
        return Self(board: fixture.board, sessions: fixture.sessions, updated: fixture.now, stale: stale,
                    dispatches: fixture.entries(enabled: !stale), changeHost: {})
    }

    /// The Mac that dispatched S-201, once its session has gone (S-127): its own entry says where
    /// that execution stands, and S-203, which another client dispatched, is followed beside it.
    static func followCapture(_ state: RemoteBoardState.Execution.State) -> Self {
        let fixture = DispatchFixture(outcome: DispatchFixture.started, follow: state)
        return Self(board: fixture.board, sessions: fixture.sessions, updated: fixture.now, stale: false,
                    dispatches: fixture.entries(enabled: true), followed: fixture.others, changeHost: {})
    }

    /// The Dispatch column: its entries, the followed executions and recent outcomes. A long Board
    /// offers a hundred Dispatches, so in the window the column scrolls on its own, beside the Board
    /// (B-18); a capture draws its top, as the window first shows it.
    @ViewBuilder private var dispatchColumn: some View {
        let column = VStack(alignment: .leading, spacing: 24) {
            if let dispatches {
                DispatchList(entries: dispatches, followed: followed) { openSessions() }
            } else {
                FollowedList(executions: followed)
            }
            if !board.outcomes.isEmpty { RecentOutcomes(board.outcomes) }
        }
        .frame(width: 250, alignment: .leading)
        .padding(20)
        Group {
            if drawsForCapture {
                column.frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
            } else {
                ScrollView(.vertical) { column }
                    .accessibilityIdentifier("dispatch.column")
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.surface)
    }

    private func openSessions() {
        if let showSessions { showSessions() } else { pane = .sessions }
    }

    /// One search and one review (S-165): the search, the Board's count and the switch between its
    /// cards and its list, above whichever is shown; beside it the chosen item's review with Back,
    /// or what to do before one is chosen, then this client's Dispatches whose items have left the
    /// Board and what the Studio follows. Every card or row opens the same single review.
    private func browsePane(_ control: @escaping @MainActor (RemoteBoardState.Row) -> DispatchControl) -> some View {
        let model = RemoteBoardPresentation(board, selected: selected?.wrappedValue, query: text.wrappedValue)
        let choice = selected ?? .constant(nil)
        return VStack(alignment: .leading, spacing: 0) {
            if board.failedAt != nil, let readAt = board.readAt {
                Label(RemoteText.sourceStale.text() + " · " + readAt.formatted(),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.headline).padding(.horizontal, 20).padding(.top, 14)
            }
            browseBar(model).padding(.horizontal, 20).padding(.vertical, 14).probedFrame("board.bar")
            Rectangle().fill(Palette.tier2.opacity(0.35)).frame(height: 1)
            HStack(alignment: .top, spacing: 0) {
                browseContent(model, selected: choice)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .probedFrame("board.content")
                Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
                reviewColumn(model, control: control, selected: choice)
                    .probedFrame("board.review")
            }
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .clipped()
        }
    }

    /// The search, its count, and Cards or List. A narrow window or a long translation takes two lines.
    private func browseBar(_ model: RemoteBoardPresentation) -> some View {
        let count = Text(model.searching ? ReviewText.matches(model.matches.count) : BoardStrings.itemCount(board.rows.count))
            .typeStyle(.body)
            .monospacedDigit()
            .foregroundStyle(Palette.textSecondary)
            .lineLimit(1)
            .accessibilityIdentifier("review.matches")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                searchField.frame(width: 320).probedFrame("board.search")
                count.probedFrame("board.count")
                Spacer(minLength: 12)
                BoardLayoutSwitch(layout: shown).probedFrame("board.layout")
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    searchField.frame(maxWidth: .infinity).probedFrame("board.search")
                    BoardLayoutSwitch(layout: shown).probedFrame("board.layout")
                }
                count.probedFrame("board.count")
            }
        }
    }

    /// The one search field; Escape or its clear button empties it. A capture draws it as a caption.
    @ViewBuilder private var searchField: some View {
        let query = text.wrappedValue
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.textSecondary).accessibilityHidden(true)
            if drawsForCapture {
                Text(query.isEmpty ? ReviewText.text("review.search") : query)
                    .foregroundStyle(query.isEmpty ? Palette.textSecondary : Palette.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(ReviewText.text("review.search"), text: text)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .onExitCommand { text.wrappedValue = "" }
                    .accessibilityIdentifier("review.search")
            }
            if !query.isEmpty {
                Button { text.wrappedValue = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.textSecondary)
                }
                .buttonStyle(.plain)
                .help(RemoteBoardText.text("polish.clients.search.clear"))
                .accessibilityLabel(RemoteBoardText.text("polish.clients.search.clear"))
                .accessibilityIdentifier("review.search.clear")
                .probedFrame("review.search.clear")
            }
        }
        .typeStyle(.body)
        .padding(.horizontal, 10).frame(minHeight: 30)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.tier2.opacity(0.5)))
    }

    /// The matching cards in their columns or the matching rows, or the way back from a search
    /// that keeps nothing. In the window both scroll; a capture draws their top.
    @ViewBuilder private func browseContent(_ model: RemoteBoardPresentation, selected: Binding<String?>) -> some View {
        if model.searchMissed {
            SearchMiss(query: text.wrappedValue, total: board.rows.count) { text.wrappedValue = "" }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if board.rows.isEmpty, let message = model.emptyMessage {
            Label(message, systemImage: "rectangle.split.3x1")
                .font(.title.bold()).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if shown.wrappedValue == .list {
            let list = RemoteItemList(model: model, selected: selected)
                .frame(maxWidth: 820, alignment: .leading)
                .padding(20)
            if drawsForCapture {
                list
            } else {
                ScrollView(.vertical) { list.frame(maxWidth: .infinity, alignment: .leading) }
                    .accessibilityIdentifier("board.scroll")
            }
        } else {
            // The columns narrow to keep two beside the review in the narrowest window, whatever
            // width the scroll bars take. S-166: columns that do not fit beside them wrap whole to the
            // next row, so no column is cut at the edge and the Board scrolls one way only.
            GeometryReader { proxy in
                let visible = proxy.size.width - (drawsForCapture ? 0 : scrollerInset)
                let rows = Self.columnRows(model.columns, fitting: visible)
                let cards = VStack(alignment: .leading, spacing: 24) {
                    ForEach(rows, id: \.self) { row in
                        HStack(alignment: .top, spacing: 16) {
                            RemoteCardColumns(model: model, selected: selected, width: Self.cardWidth(fitting: visible),
                                              only: row)
                        }
                    }
                }
                .padding(20)
                if drawsForCapture {
                    cards
                } else {
                    ScrollView(.vertical) { cards.frame(maxWidth: .infinity, alignment: .leading) }
                        .accessibilityIdentifier("board.scroll")
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
                scrollerInset = Self.scrollerInset()
            }
        }
    }

    /// A card column's widest: two columns sit beside the review in the narrowest window.
    static let cardWidth: CGFloat = 228
    /// A card column's narrowest, before the columns scroll sideways instead.
    static let narrowestCard: CGFloat = 200
    /// The width of each card column when the Board shows `visible` points: two columns fit, less
    /// the Board's 20-point margins and the 16 between them, up to the widest.
    static func cardWidth(fitting visible: CGFloat) -> CGFloat {
        min(cardWidth, max(narrowestCard, ((visible - 40 - 16) / 2).rounded(.down)))
    }
    /// How many whole columns sit side by side in `visible` points (S-166): at least one, and as
    /// many as fit at their width with 16 points between them inside the Board's margins.
    static func columnsPerRow(fitting visible: CGFloat) -> Int {
        max(1, Int(((visible - 40 + 16) / (cardWidth(fitting: visible) + 16)).rounded(.down)))
    }
    /// The Board's columns in rows of whole columns, in their order (S-166).
    static func columnRows(_ columns: [RemoteBoardPresentation.Column], fitting visible: CGFloat)
        -> [[RemoteBoardPresentation.Column]] {
        let count = columnsPerRow(fitting: visible)
        return stride(from: 0, to: columns.count, by: count).map { Array(columns[$0..<min($0 + count, columns.count)]) }
    }
    /// What a vertical scroll bar takes from the width beside it in the Mac's current style.
    static func scrollerInset() -> CGFloat {
        NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }
    /// The review column's content width.
    static let reviewWidth: CGFloat = 300

    /// The chosen item's review, or what choosing one does; then Dispatches whose items have left the
    /// Board, the executions the Studio follows and recent outcomes. It scrolls on its own (B-18).
    @ViewBuilder private func reviewColumn(_ model: RemoteBoardPresentation,
                                           control: @escaping @MainActor (RemoteBoardState.Row) -> DispatchControl,
                                           selected: Binding<String?>) -> some View {
        let onBoard = Set(board.rows.map(\.id))
        let gone = (dispatches ?? []).filter { !onBoard.contains($0.id) }
        let column = VStack(alignment: .leading, spacing: 24) {
            if let row = model.selection {
                RemoteReviewView(review: RemoteReview(row: row, host: board.host.name, dependents: model.dependents,
                                                      control: control(row)),
                                 back: { selected.wrappedValue = nil }, showSession: openSessions)
            } else {
                Label(RemoteBoardText.text("polish.clients.choose"), systemImage: "hand.point.up.left")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("review.choose")
                    .probedFrame("review.choose")
            }
            if !gone.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text(RemoteText.dispatchTitle.text())
                        .typeStyle(.body).fontWeight(.bold).foregroundStyle(Palette.textPrimary)
                    ForEach(gone) { DispatchItem(entry: $0, showSession: openSessions) }
                }
            }
            FollowedList(executions: followed)
            if !board.outcomes.isEmpty { RecentOutcomes(board.outcomes) }
        }
        .frame(width: Self.reviewWidth, alignment: .leading)
        .padding(20)
        .probedFrame("review.column")
        Group {
            if drawsForCapture {
                column.frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
            } else {
                ScrollView(.vertical) { column }
                    .accessibilityIdentifier("dispatch.column")
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.surface)
    }

    /// The Board with a Dispatch column longer than the window (B-18): `count` eligible cards.
    static func longDispatchCapture(count: Int = 100) -> Self {
        let fixture = DispatchFixture.long(count: count)
        return Self(board: fixture.board, sessions: fixture.sessions, updated: fixture.now, stale: false,
                    dispatches: fixture.entries(enabled: true), changeHost: {})
    }

    private var staleText: String {
        switch current {
        case .board: RemoteText.stale.text(localisation)
        case .sessions: SessionsStrings.string("sessions.remote.stale", bundle: localisation)
        case .accounts: AccountCapacityStrings.string("accounts.remote.stale", bundle: localisation)
        }
    }

    /// The Studio's accounts, with pause and resume (S-104): no rules, canaries or drops cross over.
    @ViewBuilder private var accountsPane: some View {
        if let accounts {
            let list = RemoteAccountsList(model: RemoteAccountsViewModel(remote: accounts), control: accountControl)
                .padding(SessionsLayout.margin)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            if drawsForCapture {
                list.frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView(.vertical) { list }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The Studio's sessions, display fields and Stop cleanly (S-105): no output or worktree crosses over.
    @ViewBuilder private var sessionsPane: some View {
        if let sessions {
            let list = SessionsList(model: SessionsViewModel(remote: sessions), stop: sessionStop, notices: stopNotices)
                .padding(SessionsLayout.margin)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            if drawsForCapture {
                list.frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView(.vertical) { list }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Board or Sessions, drawn by SwiftUI so a capture draws it too.
private struct PaneSwitch: View {
    @Binding var pane: StudioPane
    @Environment(\.remoteHeaderLocalisation) private var localisation

    var body: some View {
        HStack(spacing: 4) {
            ForEach(StudioPane.allCases, id: \.self) { choice in
                Button { pane = choice } label: {
                    Label(choice.title(localisation), systemImage: choice.symbol)
                        .font(.headline)
                        .probedFrame("remote.pane." + choice.rawValue)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .foregroundStyle(Palette.textPrimary)
                        .background { if choice == pane { Capsule().fill(Palette.raised) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(choice == pane ? .isSelected : [])
            }
        }
        .padding(3)
        .overlay(Capsule().stroke(Palette.tier2))
        // B-10: the switch keeps its labels whole on one line; the header's other parts give way.
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(RemoteText.view.text(localisation))
        .probedFrame("remote.paneSwitch")
    }
}

private struct RemoteHeaderLocalisationKey: EnvironmentKey {
    static let defaultValue: Bundle? = nil
}

extension EnvironmentValues {
    /// One locale's strings for the remote header (B-10), so a test draws each locale in one process.
    var remoteHeaderLocalisation: Bundle? {
        get { self[RemoteHeaderLocalisationKey.self] }
        set { self[RemoteHeaderLocalisationKey.self] = newValue }
    }
}

/// The fixture both shells' Dispatch captures draw (S-126). With `follow`, S-201's session has
/// gone and the Studio follows its execution in that state, beside S-203's from another client (S-127).
struct DispatchFixture {
    let outcome: BoardDispatch.Outcome?
    var follow: RemoteBoardState.Execution.State? = nil
    /// Extra eligible cards after S-203, for a Board longer than the window (B-18).
    var extra = 0
    let now = Date(timeIntervalSince1970: 1_797_177_600)
    let host = StudioIdentity(version: StudioClient.version, name: "Studio")

    var rows: [RemoteBoardState.Row] {
        let landed = follow == .confirmed
        return [.init(id: "S-201", title: "Dispatch from either native Board", lane: "REMOTE-BOARD", rank: 2, tier: 1,
               placement: nil, dependencies: [], decisions: [], confirmed: landed ? true : nil,
               journey: follow == .landing ? "landing" : nil,
               target: follow == nil ? String(repeating: "a", count: RemoteDispatchTarget.length) : nil),
         .init(id: "S-202", title: "Follow a finished execution", lane: "REMOTE-BOARD", rank: 2, tier: 2,
               placement: nil, dependencies: ["S-201"], decisions: [], confirmed: nil, journey: nil),
         .init(id: "S-203", title: "Prove dispatch on a device", lane: "REMOTE-BOARD", rank: 2, tier: 2,
               placement: nil, dependencies: [], decisions: [], confirmed: nil, journey: nil,
               target: String(repeating: "b", count: RemoteDispatchTarget.length))]
            + (0..<extra).map { index in
                .init(id: "S-\(301 + index)", title: "Eligible card \(index + 1)", lane: "REMOTE-MAC", rank: 3,
                      tier: 3, placement: nil, dependencies: [], decisions: [], confirmed: nil, journey: nil,
                      target: String(repeating: "c", count: RemoteDispatchTarget.length))
            }
    }

    /// The fixture with `count` eligible cards in all, so its Dispatch column outgrows the window (B-18).
    static func long(count: Int) -> Self {
        Self(outcome: nil, extra: max(0, count - 2))
    }

    /// The executions the Studio follows: S-201's from this client, then S-203's from another.
    var executions: [RemoteBoardState.Execution] {
        guard let follow, case .started(let account?, let execution?) = outcome else { return [] }
        return [.init(execution: execution, item: "S-201", account: account, state: follow, at: now),
                .init(execution: "9c0e7d215a4b3f68", item: "S-203", account: .claudeCode,
                      state: follow == .confirmed ? .queued : .running, at: now - 60)]
    }

    /// What the client that dispatched S-201 follows beside its own entry: every other execution.
    var others: [RemoteBoardState.Execution] { Array(executions.dropFirst()) }

    var board: RemoteBoardState {
        RemoteBoardState(host: host, rows: rows, executions: executions, now: now, configured: true, readAt: now,
                         failedAt: nil)
    }

    var sessions: RemoteSessionsState {
        guard follow == nil, case .started(let account?, let execution?) = outcome else {
            return .init(host: host, rows: [], now: now)
        }
        return .init(host: host, rows: [.init(execution: execution, item: "S-201", provider: account, status: .running,
                                              elapsed: 42, tokens: 1_200, diffstat: nil, lease: .none)], now: now)
    }

    func control(_ row: RemoteBoardState.Row, enabled: Bool) -> DispatchControl {
        let mine = row.id == "S-201" ? outcome : nil
        let started = if case .started(_, _?) = mine { true } else { false }
        return DispatchControl(enabled: enabled, dispatchable: row.target != nil, outcome: mine,
                               sessionListed: started && follow == nil, follow: started ? follow : nil) {}
    }

    func entries(enabled: Bool) -> [DispatchEntry] {
        rows.filter { $0.target != nil || ($0.id == "S-201" && outcome != nil) }
            .map { DispatchEntry(id: $0.id, title: $0.title, control: control($0, enabled: enabled)) }
    }
}

extension DispatchFixture {
    /// A start on Codex whose session the fixture's Sessions read lists.
    static let started = BoardDispatch.Outcome.started(account: .codex, execution: "3f9a01c2b7d4e816")
    /// Every account waits for its canary, which the Studio runs 25 minutes after the fixture's now (B-22).
    static let canaryWait = BoardDispatch.Outcome.waiting(.canaryDue, at: Date(timeIntervalSince1970: 1_797_179_100))
}

/// The iPad as the client that did not dispatch S-201 (S-127): its queue's cards and the executions
/// the Studio follows for every client, S-201's first, in the state given.
struct PadFollowCapture: View {
    let state: RemoteBoardState.Execution.State

    var body: some View {
        let fixture = DispatchFixture(outcome: DispatchFixture.started, follow: state)
        VStack(alignment: .leading, spacing: 18) {
            Label(fixture.host.name, systemImage: "desktopcomputer").font(.headline)
            Text(BoardStrings.string("board.title")).font(.largeTitle.bold())
            HStack(alignment: .top, spacing: 16) {
                ForEach(fixture.rows, id: \.id) { card in
                    ItemCard(card: card, emphasis: .none).frame(width: 246)
                }
            }
            FollowedList(executions: fixture.executions).surface(.surface)
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(width: 834).frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
    }
}

/// The iPad shell's Dispatch in one state (S-126): the queue's cards with S-201 selected, and
/// its selection sheet with Dispatch and what became of it, at the tablet's width.
struct PadDispatchCapture: View {
    let outcome: BoardDispatch.Outcome?

    var body: some View {
        let fixture = DispatchFixture(outcome: outcome)
        let row = fixture.rows[0]
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                Label(fixture.host.name, systemImage: "desktopcomputer").font(.headline)
                Text(BoardStrings.string("board.title")).font(.largeTitle.bold())
                HStack(alignment: .top, spacing: 16) {
                    ForEach(fixture.rows, id: \.id) { card in
                        ItemCard(card: card, emphasis: card.id == row.id ? .focused : .none).frame(width: 246)
                    }
                }
            }
            .padding(24)
            Spacer(minLength: 0)
            PadSelection(row: row, dependents: ["S-202"], dispatch: fixture.control(row, enabled: true), close: nil)
        }
        .frame(width: 834).frame(maxHeight: .infinity)
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
    }
}

/// S-157's capture states over `Tests/Fixtures/state/workspace-157.json`: both clients' sidebars
/// with only what the host permits, each connection state, and the host's Connected devices.
@MainActor
enum Workspace157 {
    enum Variant: String, CaseIterable {
        /// Projects, fresh, every permitted destination.
        case fresh
        /// Accounts after the link dropped: the last success shown, pause controls off.
        case stale
        /// This client's connection Settings while connected.
        case settings
        /// Nothing read yet: Settings is the only destination.
        case never
        /// Connected, and the Studio's queue is empty.
        case empty
        /// The host speaks another protocol version.
        case incompatible
        /// The host refused this client's credential: its data cleared.
        case refused
    }

    nonisolated static let host = StudioIdentity(version: StudioClient.version, name: "Studio")

    /// The three reads the Studio would send from `snapshot`, through its own projections.
    static func reads(_ snapshot: CroisquesseinSnapshot, empty: Bool = false)
        -> (board: RemoteBoardState, sessions: RemoteSessionsState, accounts: RemoteAccountsState) {
        var state = snapshot
        if empty { state.queue.items = [] }
        return (RemoteBoardState(snapshot: state, host: host), RemoteSessionsState(snapshot: state, host: host),
                RemoteAccountsState(snapshot: state, host: host))
    }

    /// What the client holds in `variant`: its status and, unless cleared, the host's reads.
    static func client(_ snapshot: CroisquesseinSnapshot, _ variant: Variant)
        -> (status: RemoteText, board: RemoteBoardState?, sessions: RemoteSessionsState?, accounts: RemoteAccountsState?) {
        let read = reads(snapshot, empty: variant == .empty)
        switch variant {
        case .fresh, .settings, .empty: return (.connected, read.board, read.sessions, read.accounts)
        case .stale: return (.stale, read.board, read.sessions, read.accounts)
        case .never: return (.idle, nil, nil, nil)
        case .incompatible: return (.incompatible, nil, nil, nil)
        case .refused: return (.refused, nil, nil, nil)
        }
    }

    /// The destination the capture asks for: Accounts when stale, Settings for its own variant.
    static func asked(_ variant: Variant) -> RemoteDestination {
        switch variant {
        case .stale: .accounts
        case .settings: .settings
        default: .projects
        }
    }

    static func mac(_ snapshot: CroisquesseinSnapshot, _ variant: Variant) -> some View {
        let held = client(snapshot, variant)
        let permitted = RemoteDestination.permitted(board: held.board, sessions: held.sessions, accounts: held.accounts)
        let shown = asked(variant).shown(in: permitted)
        let updated = held.board == nil ? nil : snapshot.now
        let state = ClientState(status: held.status, board: held.board)
        return HStack(spacing: 0) {
            ClientSidebar(permitted: permitted, shown: shown) { _ in }
            Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
            Group {
                if let pane = shown.pane, let board = held.board, let updated {
                    RemoteBoardPanel(board: board, sessions: held.sessions, accounts: held.accounts, updated: updated,
                                     stale: held.status == .stale, chosen: pane, permitted: permitted,
                                     accountControl: { _ in AccountControl(enabled: state != .stale, outcome: nil) { _ in } },
                                     changeHost: {})
                } else {
                    VStack(alignment: .leading, spacing: 18) {
                        ClientSettings(state: state, host: held.board?.host.name, updated: updated, permitted: permitted,
                                       code: .constant(""), capture: true, connect: { _ in }, changeHost: {})
                        ModeChoice(preview: true)
                            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18))
                    }
                    .padding(30).frame(maxWidth: 640)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
        .environment(\.drawsForCapture, true)
    }

    /// The iPad in landscape: its labelled sidebar beside Projects, the detail alone once the
    /// sidebar collapses, or its connection Settings after the link dropped. Capture at 1194x834.
    enum Pad { case sidebar, collapsed, settings }

    static func pad(_ snapshot: CroisquesseinSnapshot, _ layout: Pad) -> some View {
        let held = client(snapshot, layout == .settings ? .stale : .fresh)
        let permitted = RemoteDestination.permitted(board: held.board, sessions: held.sessions, accounts: held.accounts)
        let shown: RemoteDestination = layout == .settings ? .settings : .projects
        let state = ClientState(status: held.status, board: held.board)
        return HStack(spacing: 0) {
            if layout != .collapsed {
                ClientSidebar(permitted: permitted, shown: shown, width: 320) { _ in }
                Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
            }
            VStack(alignment: .leading, spacing: 18) {
                if layout == .collapsed {
                    Label(ClientText.text("client.sidebar.show"), systemImage: "sidebar.leading")
                        .labelStyle(.iconOnly).font(.title2).frame(width: 44, height: 44)
                        .accessibilityLabel(ClientText.text("client.sidebar.show"))
                }
                if shown == .settings {
                    ClientSettings(state: state, host: held.board?.host.name, updated: snapshot.now,
                                   permitted: permitted, code: .constant(""), capture: true,
                                   connect: { _ in }, changeHost: {})
                        .frame(maxWidth: 620)
                } else if let board = held.board {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(board.host.name, systemImage: "desktopcomputer").font(.headline)
                        Label(RemoteText.fresh.text(), systemImage: "checkmark.shield.fill")
                            .font(.headline).foregroundStyle(Palette.tier1)
                        ScopeNote(permitted: permitted)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16))
                    HStack(alignment: .firstTextBaseline) {
                        Text(BoardStrings.string("board.title")).font(.largeTitle.bold())
                        Text(BoardStrings.itemCount(board.rows.count)).foregroundStyle(Palette.textSecondary)
                    }
                    // The queue's cards in the Board's order, three columns across the tablet.
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(0..<3, id: \.self) { column in
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(Array(board.rows.enumerated()).filter { $0.offset % 3 == column }, id: \.element.id) {
                                    ItemCard(card: $0.element, emphasis: .none)
                                }
                            }
                            .frame(width: 246, alignment: .leading)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
    }

    /// The host's Connected devices: enabled at a private address with two enrolled devices, apart
    /// from this Mac's own choice to be a client.
    static func hostPanel() -> some View {
        let status = try? JSONDecoder().decode(StudioStatus.self, from: Data("""
            {"address":{"ip":"192.168.0.10","port":7482},"name":"Studio","ready":true,
             "clients":["1B2C3D4E-0000-4000-8000-000000000157","9F8E7D6C-0000-4000-8000-000000000157"]}
            """.utf8))
        return HostPanel(preview: true, state: status)
    }
}

/// S-158's capture states over `Tests/Fixtures/state/workspace-158.json`: the Mac's remote client
/// browsing and searching the Studio's queue, then one item's review in each state its Dispatch can
/// reach; the iPad's review beside its queue, alone with Back at a compact width, and its search.
@MainActor
enum Workspace158 {
    enum Variant: String, CaseIterable {
        /// Every item with Review, nothing selected.
        case browse
        /// A search that keeps one item.
        case search
        /// A search that keeps none.
        case none
        /// S-82's review, fresh and ready.
        case review
        /// S-82 sent, no answer yet.
        case pending
        /// S-82's reply was lost: unknown until the Studio's record arrives.
        case unknown
        /// S-82 started on the account the Studio chose, its session listed.
        case started
        /// The Studio turned S-82 down: nothing started.
        case refused
        /// S-83's review: it waits on S-81, so no Dispatch.
        case waiting
        /// S-84's review: its source gives no revision, so the Studio offers no target.
        case notarget
        /// S-82's review after the link dropped: shown, Dispatch off.
        case stale
    }

    nonisolated static let host = StudioIdentity(version: StudioClient.version, name: "Studio")
    nonisolated static let execution = "5e158a0c2b7d4e81"

    /// The three reads the Studio would send from `snapshot`, through its own projections.
    nonisolated static func reads(_ snapshot: CroisquesseinSnapshot)
        -> (board: RemoteBoardState, sessions: RemoteSessionsState, accounts: RemoteAccountsState) {
        (RemoteBoardState(snapshot: snapshot, host: host), RemoteSessionsState(snapshot: snapshot, host: host),
         RemoteAccountsState(snapshot: snapshot, host: host))
    }

    static func selected(_ variant: Variant) -> String? {
        switch variant {
        case .browse, .search, .none: nil
        case .waiting: "S-83"
        case .notarget: "S-84"
        default: "S-82"
        }
    }

    static func query(_ variant: Variant) -> String {
        switch variant {
        case .search: "b-26"
        case .none: "Z-99"
        default: ""
        }
    }

    static func outcome(_ variant: Variant) -> BoardDispatch.Outcome? {
        switch variant {
        case .pending: .pending
        case .unknown: .unknown
        case .started: .started(account: .codex, execution: execution)
        case .refused: .refused(.alreadyStarted)
        default: nil
        }
    }

    /// The Dispatch a client's model would give `row` in `variant`.
    static func control(_ row: RemoteBoardState.Row, _ variant: Variant) -> DispatchControl {
        let mine = row.id == "S-82" ? outcome(variant) : nil
        return DispatchControl(enabled: variant != .stale, dispatchable: row.status == .eligible && row.target != nil,
                               outcome: mine, sessionListed: variant == .started && row.id == "S-82") {}
    }

    static func mac(_ snapshot: CroisquesseinSnapshot, _ variant: Variant) -> some View {
        let read = reads(snapshot)
        let permitted = RemoteDestination.permitted(board: read.board, sessions: read.sessions, accounts: read.accounts)
        return HStack(spacing: 0) {
            ClientSidebar(permitted: permitted, shown: .projects) { _ in }
            Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
            RemoteBoardPanel(board: read.board, sessions: read.sessions, accounts: read.accounts,
                             updated: snapshot.now ?? Date(timeIntervalSince1970: 0), stale: variant == .stale,
                             chosen: .board, permitted: permitted, selected: .constant(selected(variant)),
                             review: { control($0, variant) }, query: query(variant), changeHost: {})
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
        .environment(\.drawsForCapture, true)
    }

    /// The iPad: S-82's review under its queue in landscape (capture at 1194x834), the review alone
    /// with Back at a compact width (capture at 390x844), or a search over the queue.
    enum Pad { case wide, compact, search }

    static func pad(_ snapshot: CroisquesseinSnapshot, _ layout: Pad) -> some View {
        let read = reads(snapshot)
        let permitted = RemoteDestination.permitted(board: read.board, sessions: read.sessions, accounts: read.accounts)
        let query = layout == .search ? "client" : ""
        let model = RemoteBoardPresentation(read.board, selected: layout == .search ? nil : "S-82", query: query)
        return Group {
            if layout == .compact, let row = model.selection {
                VStack(alignment: .leading, spacing: 0) {
                    RemoteReviewView(review: RemoteReview(row: row, host: host.name, dependents: model.dependents,
                                                          control: control(row, .review)), back: {})
                        .padding(14)
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: 0) {
                    ClientSidebar(permitted: permitted, shown: .projects, width: 320) { _ in }
                    Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 16) {
                            Label(host.name, systemImage: "desktopcomputer").font(.headline)
                            if layout == .search {
                                Label(query, systemImage: "magnifyingglass")
                                    .padding(8).frame(maxWidth: 420, alignment: .leading)
                                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 8))
                                Text(ReviewText.matches(model.matches.count))
                                    .font(.headline).foregroundStyle(Palette.textSecondary)
                            }
                            HStack(alignment: .firstTextBaseline) {
                                Text(BoardStrings.string("board.title")).font(.largeTitle.bold())
                                Text(BoardStrings.itemCount(read.board.rows.count)).foregroundStyle(Palette.textSecondary)
                            }
                            HStack(alignment: .top, spacing: 16) {
                                ForEach(0..<3, id: \.self) { column in
                                    VStack(alignment: .leading, spacing: 12) {
                                        ForEach(Array(model.matches.enumerated()).filter { $0.offset % 3 == column },
                                                id: \.element.id) {
                                            ItemCard(card: $0.element, emphasis: $0.element.id == model.selection?.id
                                                     ? .focused : .none)
                                        }
                                    }
                                    .frame(width: 246, alignment: .leading)
                                }
                            }
                        }
                        .padding(24)
                        Spacer(minLength: 0)
                        if let row = model.selection {
                            PadSelection(row: row, dependents: model.dependents, dispatch: control(row, .review),
                                         host: host.name, close: {})
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
    }
}

/// S-159's capture states over `Tests/Fixtures/state/workspace-159.json`: the Mac's remote client,
/// at its narrowest window, operating the Studio's two sessions and two accounts. One session's stop
/// is sent, settled, lost or offline while its peer keeps its own Stop; one account's pause is shown,
/// its running worker kept, or lost or offline while the other account is untouched. The iPad in
/// landscape stops one of two sessions and pauses one account.
@MainActor
enum Workspace159 {
    enum Variant: String, CaseIterable {
        /// Both sessions running, each with its own Stop cleanly.
        case sessions
        /// S-91's stop sent, no answer yet; S-92's Stop still offered.
        case stopping
        /// S-91 stopped cleanly on the Studio; S-92 runs on with its Stop.
        case stopped
        /// S-91's reply was lost: unknown until the Studio's record arrives; nothing resent.
        case unknown
        /// The link dropped: both rows kept, both Stops off.
        case offline
        /// Both accounts, Claude Code's weekly window at zero, Codex with no reading at all.
        case accounts
        /// Codex paused for new work, its running worker kept; Claude Code untouched.
        case paused
        /// Codex's pause reply was lost: unknown until a read shows it.
        case pauseUnknown = "pause-unknown"
        /// The link dropped: both cards kept, both pause controls off.
        case accountsOffline = "accounts-offline"

        var pane: StudioPane {
            switch self {
            case .sessions, .stopping, .stopped, .unknown, .offline: .sessions
            default: .accounts
            }
        }

        var stale: Bool { self == .offline || self == .accountsOffline }
    }

    nonisolated static let host = StudioIdentity(version: StudioClient.version, name: "Studio")

    /// The Studio's state with S-91 stopped cleanly, or Codex paused for new work, or both.
    nonisolated static func state(_ snapshot: CroisquesseinSnapshot, stopped: Bool = false,
                                  paused: Bool = false) -> CroisquesseinSnapshot {
        var state = snapshot
        if stopped, let index = state.sessions.sessions.firstIndex(where: { $0.item == "S-91" }) {
            state.sessions.sessions[index].status = .stopped
            state.sessions.sessions[index].endedAt = state.now
            // A clean stop releases the session's lease.
            state.sessions.sessions[index].lease = SessionLease(state: .none)
        }
        if paused, let index = state.accounts.accounts.firstIndex(where: { $0.provider == .codex }) {
            state.accounts.accounts[index].paused = true
        }
        return state
    }

    /// The three reads the Studio would send from `snapshot`, through its own projections.
    nonisolated static func reads(_ snapshot: CroisquesseinSnapshot)
        -> (board: RemoteBoardState, sessions: RemoteSessionsState, accounts: RemoteAccountsState) {
        (RemoteBoardState(snapshot: snapshot, host: host), RemoteSessionsState(snapshot: snapshot, host: host),
         RemoteAccountsState(snapshot: snapshot, host: host))
    }

    /// The Stop cleanly a client's model would give `row` in `variant`: only S-91's carries an outcome.
    static func stop(_ row: SessionRowModel, _ variant: Variant) -> SessionStopControl {
        let outcome: SessionStop.Outcome? = switch variant {
        case _ where row.item != "S-91": nil
        case .stopping: .pending
        case .stopped: .stopped
        case .unknown: .unknown
        default: nil
        }
        return SessionStopControl(enabled: !variant.stale, stoppable: row.canStop, outcome: outcome) {}
    }

    /// The pause control a client's model would give `card` in `variant`: only Codex's carries one.
    static func pause(_ card: AccountCapacity, _ variant: Variant) -> AccountControl {
        AccountControl(enabled: !variant.stale,
                       outcome: card.provider == .codex && variant == .pauseUnknown ? .unknown : nil) { _ in }
    }

    static func mac(_ snapshot: CroisquesseinSnapshot, _ variant: Variant) -> some View {
        let read = reads(state(snapshot, stopped: variant == .stopped, paused: variant == .paused))
        let permitted = RemoteDestination.permitted(board: read.board, sessions: read.sessions, accounts: read.accounts)
        let shown: RemoteDestination = variant.pane == .sessions ? .sessions : .accounts
        return HStack(spacing: 0) {
            ClientSidebar(permitted: permitted, shown: shown) { _ in }
            Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
            RemoteBoardPanel(board: read.board, sessions: read.sessions, accounts: read.accounts,
                             updated: snapshot.now ?? Date(timeIntervalSince1970: 0), stale: variant.stale,
                             chosen: variant.pane, permitted: permitted,
                             accountControl: { pause($0, variant) }, sessionStop: { stop($0, variant) },
                             changeHost: {})
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
        .environment(\.drawsForCapture, true)
    }

    /// The iPad in landscape beside its sidebar: S-91 stopped while S-92 keeps its Stop, or Codex
    /// paused while Claude Code is untouched. Capture at 1194x834.
    enum Pad { case sessions, accounts }

    static func pad(_ snapshot: CroisquesseinSnapshot, _ layout: Pad) -> some View {
        let variant: Variant = layout == .sessions ? .stopped : .paused
        let read = reads(state(snapshot, stopped: layout == .sessions, paused: layout == .accounts))
        let permitted = RemoteDestination.permitted(board: read.board, sessions: read.sessions, accounts: read.accounts)
        let updated = snapshot.now ?? Date(timeIntervalSince1970: 0)
        return HStack(spacing: 0) {
            ClientSidebar(permitted: permitted, shown: layout == .sessions ? .sessions : .accounts, width: 320) { _ in }
            Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
            VStack(alignment: .leading, spacing: 20) {
                Label(host.name, systemImage: "desktopcomputer").font(.headline)
                if layout == .sessions {
                    RemoteSessionsPane(sessions: read.sessions, updated: updated, stale: false,
                                       stop: { stop($0, variant) })
                } else {
                    RemoteAccountsPane(accounts: read.accounts, updated: updated, stale: false,
                                       control: { pause($0, variant) })
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
    }
}

/// S-164's capture states over `Tests/Fixtures/state/polish-164.json`: the host chooser open over
/// the Mac's review of B-64, whose Dispatch still waits for the Studio, before a check, while one
/// runs and after the new host did not answer; then the same over the iPad's queue and review.
@MainActor
enum Polish164 {
    enum Variant: String, CaseIterable { case choosing, checking, failed }

    nonisolated static let host = StudioIdentity(version: StudioClient.version, name: "Studio")
    /// The item whose review stays open behind the chooser.
    nonisolated static let review = "B-64"
    nonisolated static let pad = CGSize(width: 1194, height: 834)
    /// Each registered state and its capture size.
    nonisolated static let captures: [(String, CGSize)] = [
        ("polish-164", Renderer.defaultSize), ("polish-164-checking", Renderer.defaultSize),
        ("polish-164-failed", Renderer.defaultSize), ("polish-164-pad", pad), ("polish-164-pad-failed", pad),
    ]

    static func change(_ variant: Variant) -> HostChange {
        switch variant {
        case .choosing: .choosing
        case .checking: .checking
        case .failed: .failed(.offline)
        }
    }

    /// The requests the chooser counts: B-64's Dispatch, still pending on the Studio.
    static func open(_ variant: Variant) -> Int { 1 }

    private static func control(_ row: RemoteBoardState.Row) -> DispatchControl {
        DispatchControl(enabled: true, dispatchable: row.status == .eligible && row.target != nil,
                        outcome: row.id == review ? .pending : nil) {}
    }

    /// The chooser as its sheet draws it, over the dimmed window it leaves untouched.
    private static func sheet(_ variant: Variant, width: CGFloat) -> some View {
        HostChooser(host: host.name, change: change(variant), open: open(variant),
                    code: .constant(variant == .checking ? "code" : ""), capture: true,
                    submit: { _ in }, retry: {}, cancel: {})
            .frame(width: width)
            .background(Palette.ground, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.tier2.opacity(0.4)))
            .shadow(color: .black.opacity(0.3), radius: 24, y: 8)
    }

    static func mac(_ snapshot: CroisquesseinSnapshot, _ variant: Variant) -> some View {
        let read = Workspace158.reads(snapshot)
        let board = RemoteBoardState(snapshot: snapshot, host: host)
        let permitted = RemoteDestination.permitted(board: board, sessions: read.sessions, accounts: read.accounts)
        return HStack(spacing: 0) {
            ClientSidebar(permitted: permitted, shown: .projects) { _ in }
            Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
            RemoteBoardPanel(board: board, sessions: read.sessions, accounts: read.accounts,
                             updated: snapshot.now ?? Date(timeIntervalSince1970: 0), stale: false,
                             chosen: .board, permitted: permitted, selected: .constant(review),
                             review: control, changeHost: {})
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(Color.black.opacity(0.28))
        .overlay(alignment: .top) { sheet(variant, width: HostChooser.width).padding(.top, 60) }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
        .environment(\.drawsForCapture, true)
    }

    /// The iPad in landscape (capture at 1194x834): its queue with B-64's review below, and the
    /// chooser as a form sheet over both.
    static func pad(_ snapshot: CroisquesseinSnapshot, _ variant: Variant) -> some View {
        let read = Workspace158.reads(snapshot)
        let board = RemoteBoardState(snapshot: snapshot, host: host)
        let permitted = RemoteDestination.permitted(board: board, sessions: read.sessions, accounts: read.accounts)
        return HStack(spacing: 0) {
            ClientSidebar(permitted: permitted, shown: .projects, width: 320) { _ in }
            Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 16) {
                    Label(host.name, systemImage: "desktopcomputer").font(.headline)
                    HStack(alignment: .firstTextBaseline) {
                        Text(BoardStrings.string("board.title")).font(.largeTitle.bold())
                        Text(BoardStrings.itemCount(board.rows.count)).foregroundStyle(Palette.textSecondary)
                    }
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(0..<3, id: \.self) { column in
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(Array(board.rows.enumerated()).filter { $0.offset % 3 == column },
                                        id: \.element.id) {
                                    ItemCard(card: $0.element, emphasis: $0.element.id == review ? .focused : .none)
                                }
                            }
                            .frame(width: 246, alignment: .leading)
                        }
                    }
                }
                .padding(24)
                Spacer(minLength: 0)
                if let row = board.rows.first(where: { $0.id == review }) {
                    PadSelection(row: row, dependents: [], dispatch: control(row), host: host.name, close: {})
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .overlay(Color.black.opacity(0.28))
        .overlay { sheet(variant, width: 540) }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
    }
}

/// S-165's capture states over `Tests/Fixtures/state/workspace-158.json`: one search over the remote
/// Board, "client", keeping four of its five items with S-82's review open beside them, as cards and
/// as the list, in the Mac's narrowest window and a large one; the same list with the link dropped,
/// so the review explains and offers no start; a search that keeps nothing, with its way back; and
/// the iPad in landscape with the same search as cards and as the list, and its way back.
@MainActor
enum Polish165 {
    enum State: String, CaseIterable { case cards, list, stale, none }

    nonisolated static let query = "client"
    nonisolated static let review = "S-82"
    nonisolated static let narrow = CGSize(width: 1033, height: 562)
    nonisolated static let large = CGSize(width: 1920, height: 1080)
    nonisolated static let pad = CGSize(width: 1194, height: 834)
    /// Each registered state and its capture size.
    nonisolated static let captures: [(String, CGSize)] = [
        ("polish-165", narrow), ("polish-165-list", narrow), ("polish-165-large", large),
        ("polish-165-list-large", large), ("polish-165-stale", narrow), ("polish-165-none", narrow),
        ("polish-165-pad", pad), ("polish-165-pad-list", pad), ("polish-165-pad-none", pad),
    ]

    static func layout(_ state: State) -> RemoteBoardLayout { state == .cards ? .cards : .list }
    static func search(_ state: State) -> String { state == .none ? "Z-99" : query }

    static func mac(_ snapshot: CroisquesseinSnapshot, _ state: State) -> some View {
        let read = Workspace158.reads(snapshot)
        let permitted = RemoteDestination.permitted(board: read.board, sessions: read.sessions, accounts: read.accounts)
        let variant: Workspace158.Variant = state == .stale ? .stale : .review
        return HStack(spacing: 0) {
            ClientSidebar(permitted: permitted, shown: .projects) { _ in }
            Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
            RemoteBoardPanel(board: read.board, sessions: read.sessions, accounts: read.accounts,
                             updated: snapshot.now ?? Date(timeIntervalSince1970: 0), stale: state == .stale,
                             chosen: .board, permitted: permitted,
                             selected: .constant(state == .none ? nil : review),
                             review: { Workspace158.control($0, variant) }, query: search(state),
                             layout: layout(state), changeHost: {})
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
        .environment(\.drawsForCapture, true)
    }

    /// The iPad in landscape (capture at 1194x834): the real queue, drawn in plain stacks.
    static func pad(_ snapshot: CroisquesseinSnapshot, _ state: State) -> some View {
        let read = Workspace158.reads(snapshot)
        let permitted = RemoteDestination.permitted(board: read.board, sessions: read.sessions, accounts: read.accounts)
        return HStack(spacing: 0) {
            ClientSidebar(permitted: permitted, shown: .projects, width: 320) { _ in }
            Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
            PadQueue(board: read.board, updated: snapshot.now ?? Date(timeIntervalSince1970: 0), stale: false,
                     selected: .constant(state == .none ? nil : review),
                     dispatch: { Workspace158.control($0, .review) }, scope: permitted,
                     query: .constant(search(state)), layout: .constant(layout(state)), capture: true,
                     changeHost: {}, refresh: {})
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
    }
}

/// S-166's capture states over `Tests/Fixtures/state/polish-166.json`: five items with long titles,
/// one to a lane, so the Board has five columns. The Mac's narrowest remote window (capture at
/// 1033x562) reflows them whole, two to a row, under a one-line scope with host and freshness in
/// view, and its Settings keep the local mode above the fold. The iPad in narrow Split View at the
/// largest accessibility type (capture at 414x834) stacks its search under the Board's heading and
/// opens a review in place of the queue, with Back.
@MainActor
enum Polish166 {
    enum State: String, CaseIterable { case cards, list, settings, pad, padReview }
    nonisolated static let narrow = CGSize(width: 1033, height: 562)
    nonisolated static let split = CGSize(width: 414, height: 834)
    nonisolated static let review = "S-83"
    /// Each registered state and its capture size.
    nonisolated static let captures: [(String, CGSize)] = [
        ("polish-166", narrow), ("polish-166-list", narrow), ("polish-166-settings", narrow),
        ("polish-166-pad", split), ("polish-166-pad-review", split),
    ]

    static func view(_ snapshot: CroisquesseinSnapshot, _ state: State) -> AnyView {
        switch state {
        case .cards, .list: AnyView(mac(snapshot, state))
        case .settings: AnyView(settings(snapshot))
        case .pad, .padReview: AnyView(pad(snapshot, state))
        }
    }

    static func mac(_ snapshot: CroisquesseinSnapshot, _ state: State) -> some View {
        let read = Workspace158.reads(snapshot)
        let permitted = RemoteDestination.permitted(board: read.board, sessions: read.sessions, accounts: read.accounts)
        return HStack(spacing: 0) {
            ClientSidebar(permitted: permitted, shown: .projects) { _ in }
            Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
            RemoteBoardPanel(board: read.board, sessions: read.sessions, accounts: read.accounts,
                             updated: snapshot.now ?? Date(timeIntervalSince1970: 0), stale: false,
                             chosen: .board, permitted: permitted, selected: .constant(nil),
                             review: { Workspace158.control($0, .review) },
                             layout: state == .list ? .list : .cards, changeHost: {})
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
        .environment(\.drawsForCapture, true)
    }

    /// The Mac client's own Settings, connected, as the window first shows them.
    static func settings(_ snapshot: CroisquesseinSnapshot) -> some View {
        let read = Workspace158.reads(snapshot)
        let permitted = RemoteDestination.permitted(board: read.board, sessions: read.sessions, accounts: read.accounts)
        return HStack(spacing: 0) {
            ClientSidebar(permitted: permitted, shown: .settings) { _ in }
            Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
            ClientSettings(state: .fresh, host: read.board.host.name, updated: snapshot.now, permitted: permitted,
                           code: .constant(""), capture: true, mode: AnyView(ModeChoice(preview: true)),
                           connect: { _ in }, changeHost: {})
                .padding(30).frame(maxWidth: 640).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
        .environment(\.drawsForCapture, true)
    }

    /// The iPad's queue alone, as narrow Split View shows it with the sidebar collapsed.
    static func pad(_ snapshot: CroisquesseinSnapshot, _ state: State) -> some View {
        let read = Workspace158.reads(snapshot)
        let permitted = RemoteDestination.permitted(board: read.board, sessions: read.sessions, accounts: read.accounts)
        return PadQueue(board: read.board, updated: snapshot.now ?? Date(timeIntervalSince1970: 0), stale: false,
                        selected: .constant(state == .padReview ? review : nil),
                        dispatch: { Workspace158.control($0, .review) }, scope: permitted,
                        query: .constant(""), layout: .constant(.cards), capture: true, changeHost: {}, refresh: {})
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(Palette.textPrimary).background(Palette.ground)
            .environment(\.dynamicTypeSize, .accessibility5)
    }
}
/// S-197's capture over `Tests/Fixtures/state/recovery-197.json`: two projects each hold a B-26, a
/// search for the number keeps both, and the second's review says its tap sent nothing because the
/// item changed on the Studio between the press and the release.
@MainActor
enum Recovery197 {
    nonisolated static let query = "B-26"
    nonisolated static let review = "B-26 (2)"
    nonisolated static let size = CGSize(width: 1033, height: 562)

    static func control(_ row: RemoteBoardState.Row) -> DispatchControl {
        DispatchControl(enabled: true, dispatchable: row.status == .eligible && row.target != nil, outcome: nil,
                        declined: row.id == review ? .changed : nil) {}
    }

    static func mac(_ snapshot: CroisquesseinSnapshot) -> some View {
        let read = Workspace158.reads(snapshot)
        let permitted = RemoteDestination.permitted(board: read.board, sessions: read.sessions, accounts: read.accounts)
        return HStack(spacing: 0) {
            ClientSidebar(permitted: permitted, shown: .projects) { _ in }
            Rectangle().fill(Palette.tier2.opacity(0.35)).frame(width: 1)
            RemoteBoardPanel(board: read.board, sessions: read.sessions, accounts: read.accounts,
                             updated: snapshot.now ?? Date(timeIntervalSince1970: 0), stale: false,
                             chosen: .board, permitted: permitted, selected: .constant(review),
                             review: control, query: query, layout: .cards, changeHost: {})
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
        .environment(\.drawsForCapture, true)
    }
}
#if DEBUG
extension RemoteMode {
    /// B-22: the fixture loop's `dispatch` line sends the open review's Dispatch through the same
    /// `dispatch(_:)` its button calls, so a walkthrough with no pointer watches the outcome in the
    /// window. With no review open, or its item gone from the Board, it sends nothing and answers nil.
    /// S-197: after a `press`, the release sends the row shown at the press, as the button's does.
    func fixtureDispatch() async -> DispatchControl? {
        guard let item = selectedItem, let row = board?.rows.first(where: { $0.id == item }) else { return nil }
        await dispatch(released(item) ?? row)
        return board?.rows.first(where: { $0.id == item }).map(dispatchControl(for:))
            ?? dispatchEntries.first { $0.id == item }?.control
    }

    /// S-197: the open review's Dispatch goes down over the row it shows now.
    func fixturePress() {
        guard let item = selectedItem, let row = board?.rows.first(where: { $0.id == item }) else { return }
        press(row, down: true)
    }
}
#endif
