import CroisquesseinKit
import SwiftUI

/// The Settings window: one section per area, each bound to a setting the model stores.
///
/// A hub file (LANES.md): a slice registers its section with one line in `body`, editing a value
/// the model reads from and writes to the store. Each section keeps its strings in its own table,
/// `Resources/<Section>Settings.xcstrings` (D-12).
///
/// S-153: usage sources, account rules and account order have one home, Accounts → Rules; here a
/// shortcut opens it in the main window. S-154: the command-line tools, config source, work source,
/// decision writer, worktrees, prompts and checkouts have one home, Configuration, opened the same way.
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
            if let notifications {
                NotificationSettingsSection(
                    notifier: notifications.notifier,
                    settings: binding(\.notificationSettings) { _ = model.setNotificationSettings($0) })
            }
            // S-154: S-09, S-11, S-31, S-52, S-19, S-34 and S-80 live in Configuration.
            ConfigurationShortcutSection { openConfiguration() }
            ServiceSettingsSection(login: model.login) // S-59
            RunSettingsSection(settings: binding(\.stopSettings) { _ = model.setStopSettings($0) }) // S-18
            RunWorkerSettingsSection(settings: binding(\.workerPoolSettings) { _ = model.setWorkerPoolSettings($0) }) // S-46
            WorkerPolicySection(settings: binding(\.workerSettings) { _ = model.setWorkerSettings($0) })
            EnvironmentSettingsSection(settings: binding(\.environmentSettings) { _ = model.setEnvironmentSettings($0) }) // S-25
            RemoteCISettingsSection(
                settings: binding(\.remoteCISettings) { _ = model.setRemoteCISettings($0) },
                repositories: model.checkouts.map(\.repository)) // S-69, S-70
            PullRequestSettingsSection(settings: binding(\.outcomeSettings) { _ = model.setOutcomeSettings($0) })
            AccountRulesShortcutSection { openAccountRules() } // S-153: S-78, S-28 and S-37 live in Accounts → Rules
            RunCaptureSettingsSection(settings: binding(\.captureSettings) { _ = model.setCaptureSettings($0) }) // S-21
            RunOutcomeSettingsSection(settings: binding(\.outcomeSettings) { _ = model.setOutcomeSettings($0) }) // S-41
            MergeQueueSettingsSection(state: model.mergeQueues) { settings in // S-95
                await model.setMergeQueueSettings(settings).value
                return model.mergeQueueRefusal
            }
            RunResumeSettingsSection(settings: binding(\.resumeSettings) { _ = model.setResumeSettings($0) }) // S-50
            HeldSettingsSection(settings: binding(\.heldSettings) { _ = model.setHeldSettings($0) }) // S-73
            RunawaySettingsSection(settings: binding(\.runawaySettings) { _ = model.setRunawaySettings($0) }, refusals: model.runawayRefusals) // S-81
            ImprovementSettingsSection(settings: binding(\.improvementSettings) { _ = model.setImprovementSettings($0) }) // S-60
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

/// S-154: where the tools and project sources went. One line saying so and one action opening
/// Configuration in the main window, so the standard Settings command still reaches their editor.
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
