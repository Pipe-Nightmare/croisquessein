import CroisquesseinKit
import SwiftUI

/// S-156: the one set of installation controls: the background service, notifications, quiet
/// hours, the morning summary and connected devices. The Settings command and the sidebar's
/// Settings destination draw the same object, so both show one registration, one service status and
/// one notification permission, and an edit through either is the other's on its next look.
///
/// It edits through the menu model, which outlives every window: closing the window that made an
/// edit neither cancels the edit nor touches work the service is running (D-06).
@MainActor @Observable
public final class InstallationSettings {
    public let model: MenuBarModel
    /// The notification permission both routes show, or nil with no notifier (a test, a capture).
    /// Only its `allow()` asks macOS.
    let permission: NotificationPermission?
    @ObservationIgnored let navigation: Navigation?

    public init(model: MenuBarModel, notifier: (any Notifier)? = nil, navigation: Navigation? = nil) {
        self.model = model
        permission = notifier.map(NotificationPermission.init)
        self.navigation = navigation
    }

    /// What the app last heard from the background service.
    public var service: ServiceStatus { model.service }

    /// The login-item registration, read from the system, never inferred from the service.
    public var login: LoginItemController { model.login }

    public var notifications: NotificationSettings { model.notificationSettings }

    /// Takes quiet hours and the summary time at once, then stores them in the agent. Allowed
    /// whatever macOS answered about notifications.
    @discardableResult
    public func setNotifications(_ settings: NotificationSettings) -> Task<Void, Never> {
        model.setNotificationSettings(settings)
    }

    /// The service's line: "Background service running", "…connecting…" or "…unavailable: <reason>".
    public func serviceLine(bundle: Bundle? = nil) -> String {
        MenuBarContent.Strings.serviceLine(service, bundle: bundle)
    }

    /// The registration's line, as macOS reports it.
    public func loginLine(bundle: Bundle? = nil) -> String {
        ServiceSettingsSection.Strings.string(login.statusKey, bundle: bundle)
    }
}

/// The Settings window: how this installation behaves (S-156: the same form the sidebar's Settings
/// destination shows). One section per area, each bound to a setting the model stores.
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
    /// The installation's controls, shared with the window when the app made them.
    let settings: InstallationSettings

    /// The app's own: `notifications` holds the one `InstallationSettings` the window shows too.
    public init(model: MenuBarModel, notifications: NotificationAppIntegration? = nil) {
        settings = notifications?.installation(for: model) ?? InstallationSettings(model: model)
    }

    public init(settings: InstallationSettings) {
        self.settings = settings
    }

    public var body: some View {
        InstallationSettingsForm(settings: settings)
            .frame(minWidth: 520, minHeight: 360)
    }
}

/// S-156: the form both routes draw, from one `InstallationSettings`.
struct InstallationSettingsForm: View {
    let settings: InstallationSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            ForEach(SettingsPart.allCases) { part in
                switch part {
                case .notifications:
                    if let permission = settings.permission {
                        NotificationSettingsSection(
                            permission: permission,
                            settings: Binding(get: { settings.notifications }, set: { settings.setNotifications($0) }))
                    }
                // S-154 and S-155: S-09, S-11, S-31, S-52, S-19, S-34, S-80, S-18, S-46, S-25, S-21,
                // S-50, S-81, S-41, S-95, S-73, S-69 and S-60 live in Configuration.
                case .configuration: ConfigurationShortcutSection { openConfiguration() }
                case .service: ServiceSettingsSection(login: settings.login, service: settings.service) // S-59
                case .accountRules: AccountRulesShortcutSection { openAccountRules() } // S-153: S-78, S-28, S-37
                }
            }
            // Mounted apart from the parts, as before: it needs no service, so a Mac whose service is
            // offline can still change how it connects.
            ConnectedDevicesSection()
        }
        .formStyle(.grouped)
    }

    /// Opens the main window at Configuration (S-154).
    private func openConfiguration() {
        ConfigurationShortcutSection.open(in: settings.navigation)
        openWindow(id: AppScenes.mainWindowID)
    }

    /// Opens the main window at Accounts → Rules.
    private func openAccountRules() {
        AccountRulesShortcutSection.open(in: settings.navigation)
        openWindow(id: AppScenes.mainWindowID)
    }
}

/// S-156: Settings → Connected devices: the Studio connection, which needs no background service.
struct ConnectedDevicesSection: View {
    var body: some View {
        Section {
            Text(verbatim: WorkspaceStrings.text("workspace.settings.devices.detail"))
                .foregroundStyle(.secondary)
            RemoteSettings()
        } header: {
            Text(verbatim: WorkspaceStrings.text("workspace.settings.devices"))
        }
    }
}

extension Navigation {
    /// S-156: the sidebar's Settings destination, the same controls as the Settings command.
    nonisolated public static let settings = "settings"
}

/// S-156: the sidebar's Settings destination. In the app's window it draws the installation's own
/// form; a capture, or a window with no app behind it, draws `InstallationCaptureState` read-only.
struct InstallationSettingsPage: View {
    @Environment(\.installationSettings) private var settings
    @Environment(\.installationCapture) private var capture

    var body: some View {
        if let settings {
            InstallationSettingsForm(settings: settings)
        } else {
            InstallationSettingsCapture(state: capture ?? InstallationCaptureState())
        }
    }
}

/// S-156: what a capture of the installation's settings shows, since a capture has no app.
struct InstallationCaptureState: Equatable {
    var service: ServiceStatus = .connecting
    /// The registration, or nil when this run cannot change starting at login.
    var login: LoginItemStatus?
    var startsAtLogin = true
    var permission: NotificationPermission.Status = .idle
    var notifications = NotificationSettings()
}

/// S-156: the same sections in plain stacks, for captures: `ImageRenderer` draws a form's controls
/// blank. Toggles draw as checked boxes and times as text, as the notification capture does.
struct InstallationSettingsCapture: View {
    let state: InstallationCaptureState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.drawsForCapture) private var capturing

    var body: some View {
        Group {
            if capturing {
                // Taller than the capture: keep the top and let the foot go, as Configuration does.
                Color.clear.overlay(alignment: .topLeading) { content.fixedSize(horizontal: false, vertical: true) }
            } else {
                ScrollView(.vertical) { content }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
        // Every control draws as its value: this view never edits.
        .environment(\.drawsForCapture, true)
    }

    private var content: some View {
            VStack(alignment: .leading, spacing: 18) {
                group(NotifyStrings.string("notify.settings.title")) {
                    Text(NotifyStrings.string("notify.settings.allow"))
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    if state.permission != .idle {
                        secondary(NotifyStrings.string("notify.settings.permission.\(state.permission.rawValue)"))
                    }
                    if state.permission == .denied {
                        secondary(WorkspaceStrings.text("workspace.settings.permission.kept"))
                    }
                    NotificationTiming(settings: .constant(state.notifications))
                    QuietHoursSummary(settings: state.notifications)
                }
                group(WorkspaceStrings.text("workspace.config.shortcut")) {
                    secondary(WorkspaceStrings.text("workspace.config.shortcut.detail"))
                    button(WorkspaceStrings.text("workspace.config.shortcut.open"))
                }
                group(ServiceSettingsSection.Strings.string(ServiceSettingsSection.Strings.titleKey)) {
                    Label(ServiceSettingsSection.Strings.string(ServiceSettingsSection.Strings.startAtLoginKey),
                          systemImage: state.startsAtLogin ? "checkmark.square.fill" : "square")
                    line(ServiceSettingsSection.Strings.string(
                        state.login?.textKey ?? LoginItemController.unavailableKey),
                         look: ServiceSettingsSection.look(state.login ?? .notRegistered, available: state.login != nil))
                    line(MenuBarContent.Strings.serviceLine(state.service), look: ServiceSettingsSection.look(state.service))
                    secondary(ServiceSettingsSection.Strings.string(ServiceSettingsSection.Strings.footerKey))
                }
                group(WorkspaceStrings.text("workspace.rules.shortcut")) {
                    secondary(WorkspaceStrings.text("workspace.rules.shortcut.detail"))
                    button(WorkspaceStrings.text("workspace.rules.shortcut.open"))
                }
                group(WorkspaceStrings.text("workspace.settings.devices")) {
                    secondary(WorkspaceStrings.text("workspace.settings.devices.detail"))
                    button(RemoteText.title.text())
                }
            }
            .padding(21)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .typeStyle(.body)
            .foregroundStyle(Palette.textPrimary)
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: title)
                .typeStyle(.body)
                .fontWeight(.bold)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(.surface)
    }

    private func secondary(_ text: String) -> some View {
        Text(verbatim: text)
            .foregroundStyle(Palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func button(_ title: String) -> some View {
        Text(verbatim: title)
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }

    private func line(_ text: String, look: (symbol: String, role: PaletteRole)) -> some View {
        Label {
            Text(verbatim: text)
        } icon: {
            Image(systemName: look.symbol).foregroundStyle(look.role.color(in: colorScheme))
        }
    }
}

private struct InstallationSettingsKey: EnvironmentKey {
    static let defaultValue: InstallationSettings? = nil
}

private struct InstallationCaptureKey: EnvironmentKey {
    static let defaultValue: InstallationCaptureState? = nil
}

extension EnvironmentValues {
    /// S-156: the app's installation settings, which the window's Settings destination edits. Nil
    /// for a window with no app behind it.
    public var installationSettings: InstallationSettings? {
        get { self[InstallationSettingsKey.self] }
        set { self[InstallationSettingsKey.self] = newValue }
    }

    /// S-156: what a capture's Settings destination draws.
    var installationCapture: InstallationCaptureState? {
        get { self[InstallationCaptureKey.self] }
        set { self[InstallationCaptureKey.self] = newValue }
    }
}

extension WorkspaceStrings {
    /// S-156: every key the Settings destination adds.
    static let settingsKeys = [
        "workspace.settings", "workspace.settings.devices", "workspace.settings.devices.detail",
        "workspace.settings.permission.kept", "workspace.settings.quiet.sameDay", "workspace.settings.quiet.overnight",
        "workspace.settings.quiet.empty", "workspace.settings.quiet.exceptions",
    ]

    /// What quiet hours mean, line by line, or nothing while they are off: "Quiet from 22:30 until
    /// 06:15 the next morning", then "1 kind of notification still arrives during quiet hours".
    /// A window that starts and ends at the same minute holds nothing back, as the policy reads it.
    static func quietHours(
        _ settings: NotificationSettings, bundle: Bundle? = nil, locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> [String] {
        guard settings.quietHoursEnabled else { return [] }
        guard settings.startMinute != settings.endMinute else { return [text("workspace.settings.quiet.empty", bundle: bundle)] }
        let key = settings.startMinute < settings.endMinute ? "workspace.settings.quiet.sameDay" : "workspace.settings.quiet.overnight"
        let span = String(format: text(key, bundle: bundle), locale: locale,
                          clock(settings.startMinute, locale: locale, timeZone: timeZone),
                          clock(settings.endMinute, locale: locale, timeZone: timeZone))
        let allowed = String(format: text("workspace.settings.quiet.exceptions", bundle: bundle), locale: locale,
                             settings.allowedDuringQuietHours.count)
        return [span, allowed]
    }

    /// A minute of the day as the locale writes a short time.
    private static func clock(_ minute: Int, locale: Locale, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.date(from: DateComponents(year: 2026, month: 1, day: 15)) ?? Date(timeIntervalSince1970: 0)
        let minute = min(max(minute, 0), 1439)
        let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) ?? day
        return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: timeZone))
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
