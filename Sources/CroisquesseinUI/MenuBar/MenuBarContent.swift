import AppKit
import CroisquesseinKit
import Foundation
import SwiftUI

/// The menu bar item's menu, built only from the state it is given, so it can be captured
/// without a store. A hub file: later slices add their section here (S-09, S-10, S-13, …).
public struct MenuBarContent: View {
    let accounts: AccountsState
    let clis: [CLIEntry]
    let service: ServiceStatus
    let config: ConfigState
    /// S-39: usage, sessions and the snapshot's "now" for the at-a-glance lines.
    let glance: MenuBarGlance
    /// S-37: the account Dispatch would pick for the next eligible item, or none.
    let bestAccount: Provider?
    let setPaused: (Provider, Bool) -> Void
    private let runControl: RunControlModel?
    /// S-162: opens a line's exact record in the window, closed or not. Nil draws the lines as text.
    private let open: (@MainActor (MenuBarLink) -> Void)?
    @Environment(\.openWindow) private var openWindow

    public init(
        accounts: AccountsState, clis: [CLIEntry], service: ServiceStatus, config: ConfigState = ConfigState(),
        ledger: LedgerState = LedgerState(), sessions: SessionsState = SessionsState(), now: Date? = nil,
        inbox: InboxState = InboxState(), runControl: RunControlModel? = nil,
        open: (@MainActor (MenuBarLink) -> Void)? = nil, setPaused: @escaping (Provider, Bool) -> Void
    ) {
        self.accounts = accounts
        self.clis = clis
        self.service = service
        self.config = config
        glance = MenuBarGlance(accounts: accounts, ledger: ledger, config: config, sessions: sessions, now: now, inbox: inbox)
        bestAccount = ledger.bestAccount
        self.setPaused = setPaused
        self.runControl = runControl
        self.open = open
    }

    /// A line that opens `link` when the menu can open the window, otherwise plain text.
    @ViewBuilder private func line(_ text: String, systemImage: String? = nil, _ link: MenuBarLink) -> some View {
        if let open {
            Button { open(link) } label: {
                if let systemImage { Label(text, systemImage: systemImage) } else { Text(text) }
            }
        } else if let systemImage {
            Label(text, systemImage: systemImage)
        } else {
            Text(text)
        }
    }

    func startUnattended() async { await runControl?.startUnattended() }

    public var body: some View {
        // S-10: the window comes back from the menu, and the menu says whether the agent answers.
        Button(Strings.open()) {
            openWindow(id: AppScenes.mainWindowID)
            NSApplication.shared.activate()
        }
        Text(Strings.serviceLine(service))
        // S-39: the state, each account's usage and next reset, the session count and Pause all.
        Divider()
        // S-162: each line opens its exact record, as the notification for the same thing does.
        line(Strings.state(glance.state), systemImage: glance.state.symbol, glance.stateLink(config: config))
        ForEach(glance.parked, id: \.item) { session in line(Strings.parked(session), .parked(session)) }
        ForEach(glance.accounts) { account in
            line(Strings.accountName(account), .account(account.provider))
            Text(Strings.usage(account))
            Text(Strings.nextReset(account, now: glance.now))
        }
        line(InboxStrings.count(glance.inboxCount), systemImage: "tray", .inbox)
        line(Strings.sessions(glance.runningSessions), .sessions)
        if let bestAccount {
            line(Strings.bestAccount(bestAccount), .account(bestAccount))
        } else {
            Text(Strings.bestAccount(nil))
        }
        Button(Strings.pauseAll(glance.pauseAll)) {
            glance.pauseAll.press(setPaused: setPaused)
        }
        .disabled(!glance.pauseAll.isEnabled)
        if let runControl {
            // S-141: the start reuses the last reviewed selection and bound, which the line names.
            Button(RunControl.Strings.text("runControl.startUnattended")) {
                Task { await startUnattended() }
            }
            .disabled(!runControl.canStartUnattended)
            if let reviewed = RunScopeReviewModel.reviewedLine(runControl.reviewed) {
                Text(reviewed)
            }
        }
        // S-13: each tool whose last canary failed, until a canary passes.
        if !config.unconfigured.isEmpty {
            Divider()
            ForEach(config.unconfigured, id: \.provider) { tool in
                let lines = Strings.unconfiguredLines(tool)
                line(lines[0], systemImage: "exclamationmark.triangle.fill", .tool(tool.provider))
                ForEach(lines.dropFirst(), id: \.self) { Text($0) }
            }
        }
        // S-14: each tool whose canary is due after a render.
        if !config.due.isEmpty {
            Divider()
            ForEach(Strings.dueLines(config), id: \.self) { Label($0, systemImage: "clock") }
        }
        Divider()
        Text(EmptyWindow.Strings.noWorkSource())
        Divider()
        switch accounts.store {
        case .open:
            ForEach(accounts.accounts, id: \.provider) { account in
                Toggle(Strings.pause(account.provider), isOn: Binding(
                    get: { account.paused },
                    set: { setPaused(account.provider, $0) }))
            }
        case .newerDatabase(let found, let supported):
            Text(Strings.newerDatabase())
            Text(Strings.newerDatabaseDetail(found: found, supported: supported))
        case .failed(let reason):
            Text(Strings.storeFailed(reason))
        }
        Divider()
        // S-09: each CLI with its version, or why it is missing.
        ForEach(clis, id: \.provider) { entry in
            ForEach(Strings.cliLines(entry), id: \.self) { Text($0) }
        }
        // S-190: Settings is one page in the main window; the menu opens it there.
        SettingsMenuItem(open: open)
    }

    /// Strings in the `MenuBar` table, `Resources/MenuBar.xcstrings`.
    public enum Strings {
        public static let table = "MenuBar"

        /// "Pause Codex": a menu item checked while the account is paused.
        public static func pause(_ provider: Provider, bundle: Bundle? = nil) -> String {
            format("menu.pause", bundle ?? .module, provider.displayName)
        }

        /// "This database is from a newer Croisquessein"
        public static func newerDatabase(bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: "menu.store.newer", value: nil, table: table)
        }

        /// "Version 99; this build reads up to 1. It was left untouched."
        public static func newerDatabaseDetail(found: Int, supported: Int, bundle: Bundle? = nil) -> String {
            format("menu.store.newer.detail", bundle ?? .module, found, supported)
        }

        /// "Croisquessein couldn't open its database: <reason>"
        public static func storeFailed(_ reason: String, bundle: Bundle? = nil) -> String {
            format("menu.store.failed", bundle ?? .module, reason)
        }

        /// "Open Croisquessein"
        public static func open(bundle: Bundle? = nil) -> String {
            format("menu.open", bundle ?? .module, AppIdentity.name)
        }

        /// "Background service running", "…: connecting…" or "… unavailable: <reason>".
        public static func serviceLine(_ status: ServiceStatus, bundle: Bundle? = nil) -> String {
            let bundle = bundle ?? .module
            switch status {
            case .connecting: return bundle.localizedString(forKey: "menu.service.connecting", value: nil, table: table)
            case .running: return bundle.localizedString(forKey: "menu.service.running", value: nil, table: table)
            case .unavailable(let reason): return format("menu.service.unavailable", bundle, reason)
            }
        }

        /// The warning for a tool whose last canary failed: "Codex is unconfigured and gets no work",
        /// then "Canary failed: <reason>".
        public static func unconfiguredLines(_ tool: ToolConfig, bundle: Bundle? = nil) -> [String] {
            let bundle = bundle ?? .module
            return [format("menu.canary.unconfigured", bundle, tool.provider.displayName)]
                + (tool.reason.map { [format("menu.canary.reason", bundle, $0)] } ?? [])
        }

        /// Every line of the menu's canary warning, tool by tool; empty when no tool is unconfigured.
        public static func canaryWarning(_ config: ConfigState, bundle: Bundle? = nil) -> [String] {
            config.unconfigured.flatMap { unconfiguredLines($0, bundle: bundle) }
        }

        /// One line per tool whose canary is due: "Codex's canary is due before its next item".
        public static func dueLines(_ config: ConfigState, bundle: Bundle? = nil) -> [String] {
            let bundle = bundle ?? .module
            return config.due.map { format("menu.canary.due", bundle, $0.provider.displayName) }
        }

        // MARK: At a glance (S-39)

        /// "Running", "Idle", "Needs attention", "All accounts cooling".
        public static func state(_ state: MenuBarIconState, bundle: Bundle? = nil) -> String {
            format(state.wordKey, bundle ?? .module)
        }

        /// The menu bar item's accessible name: "Croisquessein: Running".
        public static func glyphLabel(_ state: MenuBarIconState, bundle: Bundle? = nil) -> String {
            format("menu.glyph.label", bundle ?? .module, AppIdentity.name, self.state(state, bundle: bundle))
        }

        /// "Codex", "Codex · cooling" or "Codex · paused".
        public static func accountName(_ line: MenuBarAccountLine, bundle: Bundle? = nil) -> String {
            let name = line.provider.displayName
            if line.cooling != nil { return format("menu.account.cooling", bundle ?? .module, name) }
            if line.paused { return format("menu.account.paused", bundle ?? .module, name) }
            return name
        }

        /// Every window with its figure and source: "Five-hour 62% (reported) · Weekly (no data)".
        public static func usage(_ line: MenuBarAccountLine, bundle: Bundle? = nil, locale: Locale = .current) -> String {
            let bundle = bundle ?? .module
            return line.windows.map { figure in
                let window = AccountsStrings.windowName(figure.kind, bundle: bundle)
                let source = AccountsStrings.source(figure, bundle: bundle)
                guard let used = figure.usedPercent else { return format("menu.account.window.none", bundle, window, source) }
                return format("menu.account.window", bundle, window, AccountsStrings.percent(used, locale: locale), source)
            }.joined(separator: " · ")
        }

        /// "Next reset in 2 hours"; without a "now", "Next reset Thu 17:00"; with none, "No reset known".
        public static func nextReset(
            _ line: MenuBarAccountLine, now: Date?, bundle: Bundle? = nil, locale: Locale = .current,
            timeZone: TimeZone = .current
        ) -> String {
            let bundle = bundle ?? .module
            if let remaining = line.nextResetIn {
                return format("menu.account.nextReset.in", bundle, AccountsStrings.countdown(remaining, locale: locale))
            }
            if let reset = line.nextReset {
                return format("menu.account.nextReset.at", bundle,
                              AccountsStrings.moment(reset, now: now, locale: locale, timeZone: timeZone))
            }
            return format("menu.account.nextReset.none", bundle)
        }

        /// "2 sessions running", with each locale's plural forms, or "No sessions running".
        /// "Best account now: Codex", or "Best account now: none" (S-37).
        public static func bestAccount(_ provider: Provider?, bundle: Bundle? = nil) -> String {
            let bundle = bundle ?? .module
            guard let provider else { return format("menu.bestAccount.none", bundle) }
            return format("menu.bestAccount", bundle, provider.displayName)
        }

        public static func sessions(_ count: Int, bundle: Bundle? = nil, locale: Locale = .current) -> String {
            let bundle = bundle ?? .module
            guard count > 0 else { return format("menu.sessions.none", bundle) }
            return String(format: bundle.localizedString(forKey: "menu.sessions", value: nil, table: table),
                          locale: locale, count)
        }

        /// "S-14 parked on Codex".
        public static func parked(_ session: LiveSession, bundle: Bundle? = nil) -> String {
            format("menu.parked", bundle ?? .module, session.item, session.provider.displayName)
        }

        /// "Pause all", or "Resume all" while every account is paused.
        public static func pauseAll(_ pauseAll: PauseAll, bundle: Bundle? = nil) -> String {
            format(pauseAll.pauses ? "menu.pauseAll" : "menu.resumeAll", bundle ?? .module)
        }

        /// "Settings…"
        public static func settings(bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: "menu.settings", value: nil, table: table)
        }

        /// The menu's lines for one CLI: "Claude Code 2.1.0", or "Codex: not found" followed by one
        /// line per file with the right name that could not be used.
        public static func cliLines(_ entry: CLIEntry, bundle: Bundle? = nil) -> [String] {
            let bundle = bundle ?? .module
            let name = entry.provider.displayName
            switch entry.status {
            case .checking:
                return [format("menu.cli.checking", bundle, name)]
            case .found(_, let version):
                return [format("menu.cli.found", bundle, name, version)]
            case .versionUnreadable(let path, let problem):
                return [format("menu.cli.versionUnreadable", bundle, name), path] + problemLines(problem, bundle)
            case .notFound(let rejected):
                return [format("menu.cli.notFound", bundle, name)] + rejected.map { rejection in
                    switch rejection {
                    case .notExecutable(let path): format("menu.cli.notExecutable", bundle, path)
                    case .notAFile(let path): format("menu.cli.notAFile", bundle, path)
                    }
                }
            }
        }

        /// Why `--version` gave no version, and the first line it wrote to standard error, if any.
        private static func problemLines(_ problem: CLIVersionProblem, _ bundle: Bundle) -> [String] {
            switch problem {
            case .exited(let status, let detail):
                [format("menu.cli.problem.exited", bundle, status)] + (detail.isEmpty ? [] : [detail])
            case .signalled(let signal): [format("menu.cli.problem.signalled", bundle, signal)]
            case .printedNothing: [format("menu.cli.problem.printedNothing", bundle)]
            case .timedOut: [format("menu.cli.problem.timedOut", bundle)]
            case .couldNotStart(let reason): [format("menu.cli.problem.couldNotStart", bundle, reason)]
            }
        }

        private static func format(_ key: String, _ bundle: Bundle, _ arguments: any CVarArg...) -> String {
            let pattern = bundle.localizedString(forKey: key, value: nil, table: table)
            return String(format: pattern, arguments: arguments)
        }
    }
}

extension MenuBarContent {
    /// The menu as a capture draws it (S-39): the bar with the state's glyph, and below it the
    /// at-a-glance lines in plain stacks, since a capture cannot open a real menu. The open menu
    /// may use the palette; the glyph in the bar is one colour, so its shape tells the state.
    public struct CaptureBody: View {
        public let snapshot: CroisquesseinSnapshot

        public init(snapshot: CroisquesseinSnapshot) {
            self.snapshot = snapshot
        }

        public var body: some View {
            let glance = MenuBarGlance(snapshot: snapshot)
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 0) {
                    Spacer()
                    MenuBarGlyphShape(state: glance.state)
                        .fill(Palette.textPrimary)
                        .frame(width: 18, height: 18)
                        .padding(.horizontal, 10)
                        .accessibilityLabel(Strings.glyphLabel(glance.state))
                }
                .frame(height: 24)
                .background(Palette.raised)
                VStack(alignment: .leading, spacing: 8) {
                    Label {
                        Text(Strings.state(glance.state)).fontWeight(.semibold)
                    } icon: {
                        Image(systemName: glance.state.symbol).foregroundStyle(glance.state.role)
                    }
                    ForEach(Strings.canaryWarning(snapshot.config), id: \.self) { Text($0) }
                    ForEach(glance.parked, id: \.item) { Text(Strings.parked($0)) }
                    MenuRule()
                    ForEach(glance.accounts) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Circle().fill(line.hue).frame(width: 8, height: 8)
                                Text(Strings.accountName(line)).fontWeight(.medium)
                            }
                            Text(Strings.usage(line)).foregroundStyle(Palette.textSecondary)
                            Text(Strings.nextReset(line, now: glance.now)).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    MenuRule()
                    Label(InboxStrings.count(glance.inboxCount), systemImage: "tray")
                    Text(Strings.sessions(glance.runningSessions))
                    Text(Strings.bestAccount(snapshot.ledger.bestAccount))
                    Text(Strings.pauseAll(glance.pauseAll))
                    // S-141: the unattended start and the reviewed run it reuses, once there is one.
                    if let reviewed = RunScopeReviewModel.reviewedLine(snapshot.hostedRun?.reviewed) {
                        Text(RunControl.Strings.text("runControl.startUnattended"))
                        Text(reviewed).foregroundStyle(Palette.textSecondary)
                    }
                }
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
                .padding(14)
                .frame(width: 360, alignment: .leading)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
                .padding(.trailing, 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .background(Palette.ground)
        }
    }

    /// A menu's separator, drawn in plain SwiftUI so a capture shows it.
    struct MenuRule: View {
        var body: some View {
            Rectangle().fill(Palette.textSecondary.opacity(0.3)).frame(height: 1)
        }
    }
}

/// S-190: "Settings…", in the menu bar item's menu and as the app menu's Command-comma. On this Mac
/// it opens the main window's Settings page through `open`, the route every menu line takes, so the
/// menu, the sidebar and Command-comma reach one Settings in one window, closed or not. Without
/// `open` (a remote client, the notification fixture build) it opens the Settings window, which
/// holds that client's connection.
public struct SettingsMenuItem: View {
    private let open: (@MainActor (MenuBarLink) -> Void)?
    public init(open: (@MainActor (MenuBarLink) -> Void)?) {
        self.open = open
    }
    /// Whether choosing it opens the main window's Settings page rather than the Settings window.
    var opensWindow: Bool { open != nil }
    /// What choosing it does on this Mac: the main window's Settings page.
    func choose() { open?(.settings) }
    public var body: some View {
        if opensWindow {
            Button(MenuBarContent.Strings.settings()) { choose() }
        } else {
            SettingsLink { Text(MenuBarContent.Strings.settings()) }
        }
    }
}
