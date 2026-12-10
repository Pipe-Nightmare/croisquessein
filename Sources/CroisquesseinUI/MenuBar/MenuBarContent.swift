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
    let setPaused: (Provider, Bool) -> Void
    @Environment(\.openWindow) private var openWindow

    public init(
        accounts: AccountsState, clis: [CLIEntry], service: ServiceStatus, config: ConfigState = ConfigState(),
        setPaused: @escaping (Provider, Bool) -> Void
    ) {
        self.accounts = accounts
        self.clis = clis
        self.service = service
        self.config = config
        self.setPaused = setPaused
    }

    public var body: some View {
        // S-10: the window comes back from the menu, and the menu says whether the agent answers.
        Button(Strings.open()) {
            openWindow(id: AppScenes.mainWindowID)
            NSApplication.shared.activate()
        }
        Text(Strings.serviceLine(service))
        // S-13: each tool whose last canary failed, until a canary passes.
        if !config.unconfigured.isEmpty {
            Divider()
            ForEach(config.unconfigured, id: \.provider) { tool in
                let lines = Strings.unconfiguredLines(tool)
                Label(lines[0], systemImage: "exclamationmark.triangle.fill")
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
        SettingsLink { Text(Strings.settings()) }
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
