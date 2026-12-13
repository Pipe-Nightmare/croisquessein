import CroisquesseinKit
import SwiftUI

/// The Settings window: one section per area, each bound to a setting the model stores.
///
/// A hub file (LANES.md): a slice registers its section with one line in `body`, editing a value
/// the model reads from and writes to the store. Each section keeps its strings in its own table,
/// `Resources/<Section>Settings.xcstrings` (D-12).
public struct SettingsView: View {
    private let model: MenuBarModel
    private let notifications: NotificationAppIntegration?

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
            CLISettingsSection(searchPath: binding(\.cliSearchPathText) { _ = model.setCLISearchPath($0) }) // S-09
            ConfigSettingsSection(settings: binding(\.configSettings) { _ = model.setConfigSettings($0) }) // S-11
            WorkSourceSettingsSection(settings: binding(\.workSourceSettings) { _ = model.setWorkSourceSettings($0) }) // S-31
            DecisionToolSettingsSection(settings: binding(\.workSourceSettings) { _ = model.setWorkSourceSettings($0) }) // S-52
            ServiceSettingsSection(login: model.login) // S-59
            WorktreeSettingsSection(settings: binding(\.worktreeSettings) { _ = model.setWorktreeSettings($0) }) // S-19
            RunSettingsSection(settings: binding(\.stopSettings) { _ = model.setStopSettings($0) }) // S-18
            RunWorkerSettingsSection(settings: binding(\.workerPoolSettings) { _ = model.setWorkerPoolSettings($0) }) // S-46
            WorkerPolicySection(settings: binding(\.workerSettings) { _ = model.setWorkerSettings($0) })
            EnvironmentSettingsSection(settings: binding(\.environmentSettings) { _ = model.setEnvironmentSettings($0) }) // S-25
            RemoteCISettingsSection(
                settings: binding(\.remoteCISettings) { _ = model.setRemoteCISettings($0) },
                repositories: model.checkouts.map(\.repository)) // S-69, S-70
            PullRequestSettingsSection(settings: binding(\.outcomeSettings) { _ = model.setOutcomeSettings($0) })
            UsageSettingsSection(settings: binding(\.usageSettings) { _ = model.setUsageSettings($0) }) // S-78
            AccountRulesSettingsSection(rules: binding(\.accountRules) { _ = model.setAccountRules($0) }) // S-28
            RunCaptureSettingsSection(settings: binding(\.captureSettings) { _ = model.setCaptureSettings($0) }) // S-21
            PromptSettingsSection(settings: binding(\.promptSettings) { _ = model.setPromptSettings($0) }) // S-34
            RunOutcomeSettingsSection(settings: binding(\.outcomeSettings) { _ = model.setOutcomeSettings($0) }) // S-41
            MergeQueueSettingsSection(state: model.mergeQueues) { settings in // S-95
                await model.setMergeQueueSettings(settings).value
                return model.mergeQueueRefusal
            }
            AccountOrderSection(order: binding(\.accountOrder) { _ = model.setAccountOrder($0) }) // S-37
            RunResumeSettingsSection(settings: binding(\.resumeSettings) { _ = model.setResumeSettings($0) }) // S-50
            HeldSettingsSection(settings: binding(\.heldSettings) { _ = model.setHeldSettings($0) }) // S-73
            RunawaySettingsSection(settings: binding(\.runawaySettings) { _ = model.setRunawaySettings($0) }, refusals: model.runawayRefusals) // S-81
            CheckoutSettingsSection(rows: model.checkouts, refusals: model.checkoutRefusals) { _ = model.setCheckout(repository: $0, folder: $1) } // S-80
            ImprovementSettingsSection(settings: binding(\.improvementSettings) { _ = model.setImprovementSettings($0) }) // S-60
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, minHeight: 360)
    }

    /// A binding that reads the model's value and hands every edit to `set`.
    private func binding<Value>(
        _ keyPath: KeyPath<MenuBarModel, Value>, set: @escaping (Value) -> Void
    ) -> Binding<Value> {
        Binding(get: { model[keyPath: keyPath] }, set: { set($0) })
    }
}
