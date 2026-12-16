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

public struct RemoteScene: View {
    @State private var model: RemoteMode
    @State private var code = ""
    @Environment(\.scenePhase) private var phase
    private let preview: Bool
    public init() {
        preview = false
        _model = State(initialValue: RemoteMode())
    }

    init(model: RemoteMode) {
        preview = true
        _model = State(initialValue: model)
    }

    public var body: some View {
        Group {
            if let board = model.board, let updated = model.updated {
                RemoteBoardPanel(board: board, sessions: model.sessions, accounts: model.accounts, updated: updated,
                                 stale: model.status == .stale, accountControl: model.control(for:),
                                 sessionStop: model.stopControl(for:), stopNotices: model.stopNotices,
                                 dispatches: model.dispatchEntries, followed: model.followNotices) {
                    model.disconnect()
                }
            } else {
                setup
            }
        }
        .task {
            guard !preview else { return }
            #if DEBUG
            // An isolated walkthrough supplies a single enrollment through a pipe.
            if ServiceIdentity.label() != ServiceIdentity.label,
               UserDefaults.standard.bool(forKey: "CroisquesseinRemoteFixture") {
                model = RemoteMode(storage: MemoryStorage())
                let input = await Task.detached { readLine() }.value
                await model.connect(code: input ?? "")
                let summary = "Fixture connection " + model.status.rawValue + " " + (model.host ?? "—") + "\n"
                FileHandle.standardOutput.write(Data(summary.utf8))
                await model.watch {
                    var receipt = "Fixture Board \(model.status.rawValue) rows \(model.board?.rows.count ?? 0)\n"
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
                return
            }
            #endif
            // A code dropped in Application Support enrolls with nobody at this Mac (H-03).
            await model.restore(from: .client())
        }
        .task(id: phase == .active ? model.pollID : nil) {
            guard !preview, phase == .active, model.pollID != nil else { return }
            #if DEBUG
            if ServiceIdentity.label() != ServiceIdentity.label,
               UserDefaults.standard.bool(forKey: "CroisquesseinRemoteFixture") { return }
            #endif
            await model.watch()
        }
    }

    private var setup: some View {
        VStack(spacing: 24) {
            Label(RemoteText.remote.text(), systemImage: "network")
                .font(.headline).foregroundStyle(Palette.textSecondary)
            VStack(spacing: 18) {
                Image(systemName: symbol).font(.system(size: 44, weight: .medium))
                    .foregroundStyle(model.status == .connected ? Palette.tier1 : Palette.tier3)
                    .accessibilityHidden(true)
                Text(model.status.text()).font(.title2.bold())
                    .accessibilityLabel(RemoteText.status.text() + " · " + model.status.text())
                if let host = model.host, let updated = model.updated {
                    Text(verbatim: host).font(.largeTitle.bold())
                    Text(RemoteText.update.text() + " · " + updated.formatted())
                        .foregroundStyle(Palette.textSecondary)
                }
                Divider()
                if preview {
                    FieldCaption(text: RemoteText.code.text())
                } else {
                    SecureField(RemoteText.code.text(), text: $code)
                        .textFieldStyle(.roundedBorder)
                }
                Button(RemoteText.connect.text()) {
                    let value = code
                    code = ""
                    Task { await model.connect(code: value) }
                }
                .disabled(model.status == .connecting)
                .buttonStyle(ConnectionButton())
                .keyboardShortcut(.defaultAction)
            }
            .multilineTextAlignment(.center)
            .padding(28).frame(width: 420)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 22))
            ModeChoice(preview: preview ? true : nil)
        }
        .padding(30).frame(minWidth: 520, maxWidth: .infinity, minHeight: 530, maxHeight: .infinity)
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
    }

    private var symbol: String {
        switch model.status {
        case .connected: "checkmark.shield.fill"
        case .idle, .connecting: "desktopcomputer"
        default: "exclamationmark.shield.fill"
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
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(RemoteText.title.text(), systemImage: "network").font(.title.bold())
            ModeChoice(preview: preview ? false : nil)
            Divider()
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
                ScrollView {
                    ForEach(state?.clients ?? [], id: \.self) { client in
                        HStack {
                            Text(verbatim: client.uuidString).monospaced()
                            Spacer()
                            Button(RemoteText.revoke.text(), role: .destructive) { perform(.revoke(client)) }
                        }
                    }
                }.frame(height: 105)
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
            Button(RemoteText.close.text()) { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .buttonStyle(ConnectionButton())
        .disabled(busy)
        .padding(28).frame(width: 520)
        .frame(maxWidth: preview ? .infinity : nil, maxHeight: preview ? .infinity : nil)
        .foregroundStyle(Palette.textPrimary).background(Palette.ground)
        .onAppear { if !preview { perform(.status) } }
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
    let changeHost: () -> Void

    init(board: RemoteBoardState, sessions: RemoteSessionsState?, accounts: RemoteAccountsState? = nil, updated: Date,
         stale: Bool, pane: StudioPane = .board,
         accountControl: (@MainActor (AccountCapacity) -> AccountControl)? = nil,
         sessionStop: (@MainActor (SessionRowModel) -> SessionStopControl)? = nil, stopNotices: [SessionStop] = [],
         dispatches: [DispatchEntry]? = nil, followed: [RemoteBoardState.Execution] = [],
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
        self.changeHost = changeHost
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
            HStack(spacing: 16) {
                Label(board.host.name, systemImage: "desktopcomputer").font(.title2.bold())
                Label(stale ? staleText : RemoteText.fresh.text(),
                      systemImage: stale ? "wifi.slash" : "checkmark.shield.fill")
                    .font(.headline)
                    .foregroundStyle(stale ? StatusRole.attention.role : Palette.tier1)
                Spacer()
                PaneSwitch(pane: $pane)
                Text(RemoteText.update.text() + " · " + updated.formatted(date: .abbreviated, time: .standard))
                    .monospacedDigit().foregroundStyle(Palette.textSecondary)
                Button(RemoteText.changeHost.text(), action: changeHost).buttonStyle(ConnectionButton())
            }
            .padding(20).background(Palette.surface)
            if pane == .sessions {
                sessionsPane
            } else if pane == .accounts {
                accountsPane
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
                DispatchList(entries: dispatches, followed: followed) { pane = .sessions }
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

    /// The Board with a Dispatch column longer than the window (B-18): `count` eligible cards.
    static func longDispatchCapture(count: Int = 100) -> Self {
        let fixture = DispatchFixture.long(count: count)
        return Self(board: fixture.board, sessions: fixture.sessions, updated: fixture.now, stale: false,
                    dispatches: fixture.entries(enabled: true), changeHost: {})
    }

    private var staleText: String {
        switch pane {
        case .board: RemoteText.stale.text()
        case .sessions: SessionsStrings.string("sessions.remote.stale")
        case .accounts: AccountCapacityStrings.string("accounts.remote.stale")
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

    var body: some View {
        HStack(spacing: 4) {
            ForEach(StudioPane.allCases, id: \.self) { choice in
                Button { pane = choice } label: {
                    Label(choice.title, systemImage: choice.symbol)
                        .font(.headline)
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
        .accessibilityElement(children: .contain)
        .accessibilityLabel(RemoteText.view.text())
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
