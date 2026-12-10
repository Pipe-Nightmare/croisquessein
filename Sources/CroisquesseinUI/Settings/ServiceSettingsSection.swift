import AppKit
import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Background service: whether the agent starts at login, and what the system reports
/// about its registration (S-59). The controller stores the switch and registers the agent; this
/// view only shows it.
public struct ServiceSettingsSection: View {
    private let login: LoginItemController
    @Environment(\.colorScheme) private var colorScheme

    public init(login: LoginItemController) {
        self.login = login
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
            statusLine(Strings.string(login.statusKey), look: look)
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

    /// The status's symbol and colour: never colour alone, the words always beside them.
    private var look: (symbol: String, role: PaletteRole) {
        guard login.isAvailable else { return ("minus.circle", Palette.textSecondary) }
        switch login.status {
        case .enabled: return (StatusRole.landed.symbol, StatusRole.landed.role)
        case .notRegistered: return ("minus.circle", Palette.textSecondary)
        case .requiresApproval: return (StatusRole.attention.symbol, StatusRole.attention.role)
        case .notFound: return (StatusRole.failed.symbol, StatusRole.failed.role)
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
