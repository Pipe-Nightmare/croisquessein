import CroisquesseinKit
import SwiftUI

/// The Settings window: how this installation behaves. One section per area, each bound to a
/// setting the model stores.
///
/// A hub file (LANES.md): a slice registers its section in `SettingsPart`, editing a value the model
/// reads from and writes to the store. Each section keeps its strings in its own table,
/// `Resources/<Section>Settings.xcstrings` (D-12).
///
/// S-153: usage sources, account rules and account order have one home, Accounts → Rules; here a
/// shortcut opens it in the main window. S-154: the command-line tools, config source, work source,
/// decision writer, worktrees, prompts and checkouts have one home, Configuration, opened the same way.
/// S-155: so do execution, landing and integrations; no section is edited in both places.
public struct SettingsView: View {
    private let model: MenuBarModel
    private let notifications: NotificationAppIntegration?
    @Environment(\.openWindow) private var openWindow

    public init(model: MenuBarModel, notifications: NotificationAppIntegration? = nil) {
        self.model = model
        self.notifications = notifications
    }

    public var body: some View {
        Form {
            ForEach(SettingsPart.allCases) { part in
                switch part {
                case .notifications:
                    if let notifications {
                        NotificationSettingsSection(
                            notifier: notifications.notifier,
                            settings: binding(\.notificationSettings) { _ = model.setNotificationSettings($0) })
                    }
                // S-154 and S-155: S-09, S-11, S-31, S-52, S-19, S-34, S-80, S-18, S-46, S-25, S-21,
                // S-50, S-81, S-41, S-95, S-73, S-69 and S-60 live in Configuration.
                case .configuration: ConfigurationShortcutSection { openConfiguration() }
                case .service: ServiceSettingsSection(login: model.login) // S-59
                case .accountRules: AccountRulesShortcutSection { openAccountRules() } // S-153: S-78, S-28, S-37
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, minHeight: 360)
    }

    /// Opens the main window at Configuration (S-154).
    private func openConfiguration() {
        ConfigurationShortcutSection.open(in: notifications?.navigation)
        openWindow(id: AppScenes.mainWindowID)
    }

    /// Opens the main window at Accounts → Rules.
    private func openAccountRules() {
        AccountRulesShortcutSection.open(in: notifications?.navigation)
        openWindow(id: AppScenes.mainWindowID)
    }

    /// A binding that reads the model's value and hands every edit to `set`.
    private func binding<Value>(
        _ keyPath: KeyPath<MenuBarModel, Value>, set: @escaping (Value) -> Void
    ) -> Binding<Value> {
        Binding(get: { model[keyPath: keyPath] }, set: { set($0) })
    }
}

/// S-155: what Settings mounts, in order, by the section each part draws. Nothing Configuration
/// mounts (`ConfigRunSection`) is here, so each setting has one editable owner.
enum SettingsPart: CaseIterable, Identifiable {
    case notifications
    case configuration
    case service
    case accountRules

    var id: Self { self }

    /// The section's type name in source.
    var typeName: String {
        switch self {
        case .notifications: "NotificationSettingsSection"
        case .configuration: "ConfigurationShortcutSection"
        case .service: "ServiceSettingsSection"
        case .accountRules: "AccountRulesShortcutSection"
        }
    }
}

/// S-153: where usage sources, account rules and account order went. One line saying so and one
/// action opening Accounts → Rules in the main window, so the standard Settings command still
/// reaches them through their one editor.
struct AccountRulesShortcutSection: View {
    let open: () -> Void

    /// Shows Accounts scrolled to Rules.
    @MainActor static func open(in navigation: Navigation?) {
        navigation?.show("accounts", item: AccountRulesPanel.anchor)
    }

    var body: some View {
        Section {
            Text(verbatim: WorkspaceStrings.text("workspace.rules.shortcut.detail"))
                .foregroundStyle(.secondary)
            Button(WorkspaceStrings.text("workspace.rules.shortcut.open"), action: open)
                .accessibilityIdentifier("settings.accountRules")
        } header: {
            Text(verbatim: WorkspaceStrings.text("workspace.rules.shortcut"))
        }
    }
}

/// S-154: where the tools and project sources went, and S-155 execution, landing and integrations.
/// One line saying so and one action opening Configuration in the main window, so the standard
/// Settings command still reaches their editors.
struct ConfigurationShortcutSection: View {
    let open: () -> Void

    /// Shows Configuration.
    @MainActor static func open(in navigation: Navigation?) {
        navigation?.show(Navigation.configuration)
    }

    var body: some View {
        Section {
            Text(verbatim: WorkspaceStrings.text("workspace.config.shortcut.detail"))
                .foregroundStyle(.secondary)
            Button(WorkspaceStrings.text("workspace.config.shortcut.open"), action: open)
                .accessibilityIdentifier("settings.configuration")
        } header: {
            Text(verbatim: WorkspaceStrings.text("workspace.config.shortcut"))
        }
    }
}
