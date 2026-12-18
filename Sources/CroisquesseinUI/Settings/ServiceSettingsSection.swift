import AppKit
import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Background service: whether the agent starts at login, and what the system reports
/// about its registration (S-59). The controller stores the switch and registers the agent; this
/// view only shows it.
///
/// S-156: it also says whether the service answers right now, on its own line. The two never stand
/// in for each other (D-06): a service can run for this session without being registered, and a
/// registered one can be unreachable.
public struct ServiceSettingsSection: View {
    private let login: LoginItemController
    private let service: ServiceStatus?
    @Environment(\.colorScheme) private var colorScheme

    /// `service` is what the app last heard from the agent, or nil to leave that line out.
    public init(login: LoginItemController, service: ServiceStatus? = nil) {
        self.login = login
        self.service = service
    }

    /// Strings in the `App` table, `Resources/App.xcstrings`.
    public enum Strings {
        public static let table = "App"
        public static let titleKey = "serviceSettings.title"
        public static let startAtLoginKey = "serviceSettings.startAtLogin"
        public static let openLoginItemsKey = "serviceSettings.openLoginItems"
        public static let failedKey = "serviceSettings.failed"
        public static let footerKey = "serviceSettings.footer"
        /// Every status line's key: one per reported status, and one for a run that cannot register.
        public static let statusKeys = LoginItemStatus.allCases.map(\.textKey) + [LoginItemController.unavailableKey]
        public static let keys = [titleKey, startAtLoginKey, openLoginItemsKey, failedKey, footerKey] + statusKeys

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }

        /// "Could not change starting at login: <reason>".
        public static func failed(_ reason: String, bundle: Bundle? = nil) -> String {
            String(format: string(failedKey, bundle: bundle), reason)
        }
    }

    public var body: some View {
        Section {
            Toggle(Strings.string(Strings.startAtLoginKey), isOn: startsAtLogin)
                .disabled(!login.isAvailable)
            statusLine(Strings.string(login.statusKey), look: Self.look(login.status, available: login.isAvailable))
            if let service {
                statusLine(MenuBarContent.Strings.serviceLine(service), look: Self.look(service))
            }
            if login.offersSystemSettings {
                Button(Strings.string(Strings.openLoginItemsKey)) { login.openSystemSettings() }
            }
            if let failure = login.failure {
                statusLine(Strings.failed(failure), look: (StatusRole.failed.symbol, StatusRole.failed.role))
            }
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
        .onAppear { login.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Back from System Settings, where the user may have approved the agent.
            login.refresh()
        }
    }

    private var startsAtLogin: Binding<Bool> {
        Binding(get: { login.startsAtLogin }, set: { login.setStartsAtLogin($0) })
    }

    /// The registration's symbol and colour: never colour alone, the words always beside them.
    static func look(_ status: LoginItemStatus, available: Bool) -> (symbol: String, role: PaletteRole) {
        guard available else { return ("minus.circle", Palette.textSecondary) }
        switch status {
        case .enabled: return (StatusRole.landed.symbol, StatusRole.landed.role)
        case .notRegistered: return ("minus.circle", Palette.textSecondary)
        case .requiresApproval: return (StatusRole.attention.symbol, StatusRole.attention.role)
        case .notFound: return (StatusRole.failed.symbol, StatusRole.failed.role)
        }
    }

    /// S-156: whether the service answers, with the menu's symbol roles.
    static func look(_ service: ServiceStatus) -> (symbol: String, role: PaletteRole) {
        switch service {
        case .connecting: (StatusRole.waiting.symbol, StatusRole.waiting.role)
        case .running: (StatusRole.running.symbol, StatusRole.running.role)
        case .unavailable: (StatusRole.attention.symbol, StatusRole.attention.role)
        }
    }

    private func statusLine(_ text: String, look: (symbol: String, role: PaletteRole)) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: look.symbol).foregroundStyle(look.role.color(in: colorScheme))
        }
    }
}
