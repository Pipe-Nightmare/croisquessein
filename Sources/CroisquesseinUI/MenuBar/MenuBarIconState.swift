import CroisquesseinKit
import Foundation
import os
import SwiftUI

/// What the menu bar item's glyph says at a glance (SPEC.md, Menu bar item). The cases are in
/// precedence order: a problem never hides behind activity, so needs attention wins over all
/// accounts cooling, which wins over running, which wins over idle.
public enum MenuBarIconState: String, CaseIterable, Sendable {
    /// The Inbox has entries, a tool is unconfigured, or a session is parked.
    case needsAttention
    /// Every account is cooling after a limit error (S-27): nothing can take work.
    case allCooling
    /// At least one session is running.
    case running
    /// Nothing is running and nothing is wrong.
    case idle

    public init(
        config: ConfigState = ConfigState(), ledger: LedgerState = LedgerState(),
        sessions: SessionsState = SessionsState(), inbox: InboxState = InboxState()
    ) {
        if !inbox.entries.isEmpty || !config.unconfigured.isEmpty || !sessions.parked.isEmpty {
            self = .needsAttention
        } else if Provider.allCases.allSatisfy({ ledger.account($0)?.cooldown != nil }) {
            self = .allCooling
        } else if !sessions.running.isEmpty {
            self = .running
        } else {
            self = .idle
        }
    }

    public init(snapshot: CroisquesseinSnapshot) {
        self.init(config: snapshot.config, ledger: snapshot.ledger, sessions: snapshot.sessions, inbox: snapshot.inbox)
    }

    /// The template image in the app's `Assets.xcassets`: S-07's glyph for idle, and the glyph
    /// with a badge in its open centre for the rest, so the state is told by shape, never by
    /// colour, in the bar.
    public var glyphName: String {
        switch self {
        case .needsAttention: "MenuBarGlyphAttention"
        case .allCooling: "MenuBarGlyphCooling"
        case .running: "MenuBarGlyphRunning"
        case .idle: "MenuBarGlyph"
        }
    }

    /// The status the open menu draws beside the state's word; idle has none.
    public var status: StatusRole? {
        switch self {
        case .needsAttention: .attention
        case .allCooling: .cooling
        case .running: .running
        case .idle: nil
        }
    }

    /// The SF Symbol beside the state's word in the open menu.
    public var symbol: String { status?.symbol ?? "moon.zzz" }

    /// The colour of the symbol in the open menu, where the palette may be used.
    public var role: PaletteRole { status?.role ?? Palette.textSecondary }

    /// The word's key in the `MenuBar` table.
    public var wordKey: String { "menu.state.\(rawValue)" }
}

/// One account as the menu lists it: its usage per window with each figure's source, whether it
/// is paused or cooling, and its next reset.
public struct MenuBarAccountLine: Identifiable, Equatable, Sendable {
    public let provider: Provider
    public let paused: Bool
    /// Every window, in `UsageWindowKind` order, each with its figure or "no data".
    public let windows: [AccountWindowFigure]
    public let cooling: AccountCooling?
    /// The earliest reset still ahead among the windows (S-30's next reset), nil when none is known.
    public let nextReset: Date?
    /// Seconds from the snapshot's "now" to `nextReset`; nil without either.
    public let nextResetIn: TimeInterval?

    public var id: String { provider.rawValue }
    public var hue: PaletteRole { AccountCardModel.hue(provider) }
}

/// Everything the menu shows at a glance, built from the snapshot alone so the open menu and its
/// capture say the same thing.
public struct MenuBarGlance: Equatable, Sendable {
    public let state: MenuBarIconState
    public let accounts: [MenuBarAccountLine]
    /// Sessions whose process is live.
    public let runningSessions: Int
    public let inboxCount: Int
    /// Sessions parked for a human, which put the glyph in needs attention.
    public let parked: [LiveSession]
    public let pauseAll: PauseAll
    public let now: Date?

    public init(snapshot: CroisquesseinSnapshot) {
        self.init(
            accounts: snapshot.accounts, ledger: snapshot.ledger, config: snapshot.config,
            sessions: snapshot.sessions, now: snapshot.now, inbox: snapshot.inbox)
    }

    public init(
        accounts: AccountsState, ledger: LedgerState = LedgerState(), config: ConfigState = ConfigState(),
        sessions: SessionsState = SessionsState(), now: Date? = nil, inbox: InboxState = InboxState()
    ) {
        state = MenuBarIconState(config: config, ledger: ledger, sessions: sessions, inbox: inbox)
        inboxCount = inbox.entries.count
        runningSessions = sessions.running.count
        parked = sessions.parked
        pauseAll = PauseAll(accounts: accounts)
        self.now = now
        let cards = AccountsViewModel(ledger: ledger, config: config, now: now)
        self.accounts = cards.cards.map { card in
            let usage = ledger.account(card.provider)
            let ahead = card.windows.compactMap(\.resetsAt).filter { reset in now.map { reset > $0 } ?? true }
            let next = usage?.nextReset ?? ahead.min()
            return MenuBarAccountLine(
                provider: card.provider,
                paused: accounts.accounts.first { $0.provider == card.provider }?.paused ?? false,
                windows: card.windows, cooling: card.cooling, nextReset: next,
                nextResetIn: AccountsViewModel.remaining(until: next, now: now))
        }
    }

    public func account(_ provider: Provider) -> MenuBarAccountLine? {
        accounts.first { $0.provider == provider }
    }
}

/// Where one of the menu's lines opens in the window (S-162): the same exact records the Mac
/// notifications open, by key, so a line and the notification for the same thing land together.
public struct MenuBarLink: Equatable, Sendable {
    /// The destination's catalog name.
    public let view: String
    /// The item, account anchor or queue key selected there, or nil for the destination alone.
    public let item: String?

    public init(view: String, item: String? = nil) {
        self.view = view
        self.item = item
    }

    /// Accounts' catalog name: where the cooling notification and each account line lead.
    public static let accounts = "accounts"

    /// The Inbox count: every open request.
    public static let inbox = MenuBarLink(view: Navigation.inbox)
    /// The sessions line: Sessions.
    public static let sessions = MenuBarLink(view: Navigation.sessions)

    /// An account's line, or the best account: that account's card in Accounts.
    public static func account(_ provider: Provider) -> MenuBarLink {
        MenuBarLink(view: accounts, item: AccountAnchor(provider: provider).name)
    }

    /// A parked session: its item's newest worker in Sessions.
    public static func parked(_ session: LiveSession) -> MenuBarLink {
        MenuBarLink(view: Navigation.sessions, item: session.item)
    }

    /// An unconfigured tool's warning: its health in Configuration.
    public static func tool(_ provider: Provider) -> MenuBarLink {
        MenuBarLink(view: Navigation.configuration, item: provider.rawValue)
    }
}

extension MenuBarGlance {
    /// Where the state line opens: what needs attention first (the Inbox, else a parked session,
    /// else the unconfigured tool), Accounts while every account cools, Sessions while one runs,
    /// and Overview when idle.
    public func stateLink(config: ConfigState = ConfigState()) -> MenuBarLink {
        switch state {
        case .needsAttention:
            if inboxCount > 0 { return .inbox }
            if let session = parked.first { return .parked(session) }
            if let tool = config.unconfigured.first { return .tool(tool.provider) }
            return .inbox
        case .allCooling: return MenuBarLink(view: MenuBarLink.accounts)
        case .running: return .sessions
        case .idle: return MenuBarLink(view: Navigation.overview)
        }
    }
}

/// The menu's Pause all: one press pauses every account, and a press while every account is
/// paused resumes them all. Each press is logged.
public struct PauseAll: Equatable, Sendable {
    /// True when the press pauses; false when every account is already paused and it resumes.
    public let pauses: Bool
    /// Every account the press changes, in store order.
    public let providers: [Provider]

    public init(accounts: AccountsState) {
        let open = accounts.store == .open ? accounts.accounts : []
        pauses = !(!open.isEmpty && open.allSatisfy(\.paused))
        providers = open.map(\.provider)
    }

    /// False when there is no account to act on: the store did not open.
    public var isEnabled: Bool { !providers.isEmpty }

    /// The log's line for a press, in English like the engine's own log: "Pause all from the
    /// menu: paused Claude Code, Codex".
    public var logLine: String {
        let names = providers.map(\.displayName).joined(separator: ", ")
        return "Pause all from the menu: \(pauses ? "paused" : "resumed") \(names)"
    }

    /// Asks for every account's new pause state, then logs the press.
    public func press(
        setPaused: (Provider, Bool) -> Void, log: (String) -> Void = PauseAll.log
    ) {
        guard isEnabled else { return }
        for provider in providers { setPaused(provider, pauses) }
        log(logLine)
    }

    /// Writes `line` to the unified log, subsystem `com.pipe-nightmare.croisquessein`, category `menu-bar`.
    public static func log(_ line: String) {
        logger.notice("\(line, privacy: .public)")
    }

    private static let logger = Logger(subsystem: "com.pipe-nightmare.croisquessein", category: "menu-bar")
}

/// The menu bar glyph drawn in SwiftUI from the same shapes as the app's template images, for
/// captures: the package cannot read the app's asset catalog. `MenuBarTests` checks the SVGs.
public struct MenuBarGlyphShape: Shape {
    public let state: MenuBarIconState

    public init(state: MenuBarIconState) {
        self.state = state
    }

    /// The master's 1024-unit square, as in `docs/brand/croisquessein-glyph.svg`.
    private static let side: CGFloat = 1024

    public func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / Self.side
        let origin = CGPoint(x: rect.midX - Self.side * scale / 2, y: rect.midY - Self.side * scale / 2)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
        }
        func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: origin.x + (x - r) * scale, y: origin.y + (y - r) * scale,
                                   width: 2 * r * scale, height: 2 * r * scale))
        }
        func stroked(_ path: Path, width: CGFloat) -> Path {
            path.strokedPath(StrokeStyle(lineWidth: width * scale, lineCap: .round))
        }
        var track = Path()
        track.addArc(center: point(512, 512), radius: 380 * scale, startAngle: .degrees(52),
                     endAngle: .degrees(308), clockwise: false)
        var glyph = stroked(track, width: 190)
        glyph.addPath(disc(892, 512, 95))
        switch state {
        case .idle:
            break
        case .running:
            glyph.addPath(disc(512, 512, 120))
        case .needsAttention:
            glyph.addPath(Path(roundedRect: CGRect(x: origin.x + 457 * scale, y: origin.y + 300 * scale,
                                                   width: 110 * scale, height: 250 * scale),
                               cornerRadius: 55 * scale))
            glyph.addPath(disc(512, 660, 58))
        case .allCooling:
            var flake = Path()
            for (from, to) in [((512.0, 362.0), (512.0, 662.0)), ((382.1, 437.0), (641.9, 587.0)),
                               ((382.1, 587.0), (641.9, 437.0))] {
                flake.move(to: point(from.0, from.1))
                flake.addLine(to: point(to.0, to.1))
            }
            glyph.addPath(stroked(flake, width: 80))
        }
        return glyph
    }
}
