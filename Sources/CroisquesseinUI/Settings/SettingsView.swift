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
///
/// S-175: quiet hours, login startup and connected devices come first, then compact Related
/// settings: one link per section kept elsewhere, each opening its exact section with Back here.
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
        InstallationSettingsForm(settings: settings, inSettingsWindow: true)
            .frame(minWidth: 520, minHeight: 360)
    }
}

/// S-156: the form both routes draw, from one `InstallationSettings`.
///
/// S-175: in the Settings window and the sidebar alike, a related link follows the same route with
/// the same caller, so both open the same place; Back returns to the form the link was in, which
/// scrolls to that link and gives it the keyboard focus.
struct InstallationSettingsForm: View {
    let settings: InstallationSettings
    /// Whether this is the Settings window's form rather than the sidebar's Settings.
    var inSettingsWindow = false
    @Environment(\.openWindow) private var openWindow
    @FocusState private var focused: RelatedSetting?

    var body: some View {
        ScrollViewReader { reader in
            Form {
                ForEach(SettingsPart.installation) { part in
                    switch part {
                    case .notifications:
                        if let permission = settings.permission {
                            NotificationSettingsSection(
                                permission: permission,
                                settings: Binding(get: { settings.notifications }, set: { settings.setNotifications($0) }))
                        }
                    case .service: ServiceSettingsSection(login: settings.login, service: settings.service) // S-59
                    // S-154 and S-155: S-09, S-11, S-31, S-52, S-19, S-34, S-80, S-18, S-46, S-25, S-21,
                    // S-50, S-81, S-41, S-95, S-73, S-69 and S-60 live in Configuration; S-153's S-78,
                    // S-28 and S-37 in Accounts → Rules. Both are related links below.
                    case .configuration, .accountRules: EmptyView()
                    }
                }
                // Mounted apart from the parts, as before: it needs no service, so a Mac whose service is
                // offline can still change how it connects.
                ConnectedDevicesSection()
                RelatedSettingsSection(focused: $focused, follow: follow)
            }
            .formStyle(.grouped)
            .onAppear { restore(in: reader) }
            .onChange(of: settings.navigation?.returnedTo) { _, _ in restore(in: reader) }
        }
    }

    /// Follows `link`'s route in the main window, remembering this form as the caller.
    private func follow(_ link: RelatedSetting) {
        settings.navigation?.follow(link.route(), link: link.rawValue, fromSettingsWindow: inSettingsWindow)
        openWindow(id: AppScenes.mainWindowID)
    }

    /// Back from a link this form followed: scroll to it and give it the keyboard focus.
    private func restore(in reader: ScrollViewProxy) {
        guard let navigation = settings.navigation, let caller = navigation.returnedTo,
              caller.settingsWindow == inSettingsWindow,
              let link = caller.link.flatMap(RelatedSetting.init(rawValue:)) else { return }
        navigation.returnedTo = nil
        reader.scrollTo(link.anchor, anchor: .center)
        focused = link
    }
}

/// S-175: Settings' compact links to the settings kept elsewhere, after the installation's own.
struct RelatedSettingsSection: View {
    var focused: FocusState<RelatedSetting?>.Binding?
    let follow: (RelatedSetting) -> Void

    var body: some View {
        Section {
            ForEach(SettingsPart.related) { part in
                switch part {
                case .accountRules: AccountRulesShortcutSection(focused: focused, follow: follow)
                case .configuration: ConfigurationShortcutSection(focused: focused, follow: follow)
                case .notifications, .service: EmptyView()
                }
            }
        } header: {
            Text(verbatim: PolishSetupStrings.text("setup.related"))
        } footer: {
            Text(verbatim: PolishSetupStrings.text("setup.related.footer"))
                .foregroundStyle(.secondary)
        }
    }
}

/// S-175: one related link: what it opens and where, with a chevron, as one compact row. Its spoken
/// name says both: "Open Prompts in Configuration".
struct RelatedSettingRow: View {
    let link: RelatedSetting
    var focused: FocusState<RelatedSetting?>.Binding?
    let follow: (RelatedSetting) -> Void

    var body: some View {
        let button = Button { follow(link) } label: {
            HStack(spacing: 8) {
                RelatedSettingLabel(link: link)
                Spacer(minLength: 12)
                Text(verbatim: link.place())
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.forward")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: PolishSetupStrings.open(link.title(), in: link.place())))
        .accessibilityIdentifier("settings.link.\(link.rawValue)")
        .id(link.anchor)
        if let focused {
            button.focused(focused, equals: link)
        } else {
            button
        }
    }
}

/// S-175: a related link's symbol in a column of one width, so every title starts at one edge.
struct RelatedSettingLabel: View {
    let link: RelatedSetting

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: link.symbol)
                .frame(width: 22, alignment: .center)
                .accessibilityHidden(true)
            Text(verbatim: link.title())
        }
    }
}

/// S-175: what a related link opens: Accounts → Rules for the account limits, otherwise one part of
/// Configuration. The Settings window and the sidebar's Settings list the same links in this order.
public enum RelatedSetting: String, CaseIterable, Identifiable, Sendable {
    case accountLimits, tools, workSource, prompts, execution, landing, integrations

    public var id: Self { self }

    /// The part of Settings that lists it.
    var part: SettingsPart { self == .accountLimits ? .accountRules : .configuration }

    /// The row's scroll anchor in Settings.
    var anchor: String { "settings.link.\(rawValue)" }

    /// The route it follows, named by its title so a target that has gone can still be named.
    public func route(bundle: Bundle? = nil) -> SettingRoute {
        let label = title(bundle: bundle)
        return switch self {
        case .accountLimits: .accountLimits
        case .tools: .configuration(ConfigSetupModel.toolsAnchor, label: label)
        case .workSource: .configuration(ConfigSetupModel.workSourceAnchor, label: label)
        case .prompts: .configuration(ConfigSetupModel.promptsAnchor, label: label)
        case .execution: .configuration(ConfigGroup.execution.anchor, label: label)
        case .landing: .configuration(ConfigGroup.landing.anchor, label: label)
        case .integrations: .configuration(ConfigGroup.integrations.anchor, label: label)
        }
    }

    /// The row's title, as the section it opens is headed there.
    public func title(bundle: Bundle? = nil) -> String {
        switch self {
        case .accountLimits: PolishSetupStrings.text("setup.link.limits", bundle: bundle)
        case .tools: ConfigArea.tools.title(bundle: bundle)
        case .workSource: WorkSourceSettingsSection.Strings.string(WorkSourceSettingsSection.Strings.titleKey, bundle: bundle)
        case .prompts: ConfigArea.prompts.title(bundle: bundle)
        case .execution: ConfigArea.execution.title(bundle: bundle)
        case .landing: ConfigArea.landing.title(bundle: bundle)
        case .integrations: ConfigArea.integrations.title(bundle: bundle)
        }
    }

    /// Where it opens: "Accounts" or "Configuration".
    public func place(bundle: Bundle? = nil) -> String {
        PolishSetupStrings.text(self == .accountLimits ? "setup.where.accounts" : "setup.where.configuration", bundle: bundle)
    }

    var symbol: String {
        switch self {
        case .accountLimits: "gauge.with.dots.needle.33percent"
        case .tools: "hammer"
        case .workSource: "tray.and.arrow.down"
        case .prompts: "text.bubble"
        case .execution: "play.circle"
        case .landing: "arrow.down.to.line"
        case .integrations: "puzzlepiece.extension"
        }
    }
}

/// S-175: Back above a setting a link opened: to Settings, or to the view that followed the route.
/// The window returns to its caller's destination and selection; a link followed in the Settings
/// window brings that window forward again. Command-[ does the same.
struct SettingsReturnLink: View {
    @Environment(\.navigation) private var navigation
    @Environment(\.openSettings) private var openSettings

    /// Whether a route is open on the destination `navigation` shows.
    @MainActor static func shows(in navigation: Navigation?) -> Bool {
        guard let navigation, let route = navigation.routeReturn else { return false }
        return navigation.view == route.route.view
    }

    var body: some View {
        if let navigation, Self.shows(in: navigation), let back = navigation.routeReturn {
            Button {
                if navigation.returnFromRoute()?.settingsWindow == true { openSettings() }
            } label: {
                Label(Self.title(back.caller), systemImage: "chevron.backward")
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .font(.callout.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .fixedSize()
            .keyboardShortcut("[", modifiers: .command)
            .accessibilityIdentifier("route.back")
            .probedFrame("route.back")
        }
    }

    /// "Back to Settings" for a link in either Settings, else "Back to" the caller's destination.
    static func title(_ caller: RouteCaller, bundle: Bundle? = nil) -> String {
        let settings = WorkspaceStrings.text("workspace.settings", bundle: bundle)
        guard !caller.settingsWindow, let view = caller.view, view != Navigation.settings else {
            return PolishSetupStrings.back(to: settings, bundle: bundle)
        }
        if case .sidebar(let title, _) = ViewCatalog.entry(named: view)?.placement {
            return PolishSetupStrings.back(to: title(), bundle: bundle)
        }
        return PolishSetupStrings.back(to: settings, bundle: bundle)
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
extension MenuBarLink {
    /// S-190: the main window's Settings page, where the menu's Settings… and Command-comma lead on
    /// this Mac, as the sidebar's Settings does.
    public static let settings = MenuBarLink(view: Navigation.settings)
}

/// S-156: the sidebar's Settings destination. In the app's window it draws the installation's own
/// form; a capture, or a window with no app behind it, draws `InstallationCaptureState` read-only.
struct InstallationSettingsPage: View {
    @Environment(\.installationSettings) private var settings
    @Environment(\.installationCapture) private var capture

    var body: some View {
        // S-186: titled like every other destination; the Settings command's window has its own.
        VStack(alignment: .leading, spacing: 0) {
            Text(WorkspaceStrings.text("workspace.settings"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .padding([.horizontal, .top], PageLayout.margin)
            if let settings {
                // On the page's ground, as the other destinations are, under the title.
                InstallationSettingsForm(settings: settings)
                    .scrollContentBackground(.hidden)
            } else {
                InstallationSettingsCapture(state: capture ?? InstallationCaptureState())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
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
                group(ServiceSettingsSection.Strings.string(ServiceSettingsSection.Strings.titleKey)) {
                    Label(ServiceSettingsSection.Strings.string(ServiceSettingsSection.Strings.startAtLoginKey),
                          systemImage: state.startsAtLogin ? "checkmark.square.fill" : "square")
                    line(ServiceSettingsSection.Strings.string(
                        state.login?.textKey ?? LoginItemController.unavailableKey),
                         look: ServiceSettingsSection.look(state.login ?? .notRegistered, available: state.login != nil))
                    line(MenuBarContent.Strings.serviceLine(state.service), look: ServiceSettingsSection.look(state.service))
                    secondary(ServiceSettingsSection.Strings.string(ServiceSettingsSection.Strings.footerKey))
                }
                group(WorkspaceStrings.text("workspace.settings.devices")) {
                    secondary(WorkspaceStrings.text("workspace.settings.devices.detail"))
                    button(RemoteText.title.text())
                }
                group(PolishSetupStrings.text("setup.related")) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(RelatedSetting.allCases) { link in
                            if link != RelatedSetting.allCases.first { Divider() }
                            HStack(spacing: 8) {
                                RelatedSettingLabel(link: link)
                                Spacer(minLength: 12)
                                Text(verbatim: link.place())
                                    .foregroundStyle(Palette.textSecondary)
                                Image(systemName: "chevron.forward")
                                    .foregroundStyle(Palette.textSecondary)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                    secondary(PolishSetupStrings.text("setup.related.footer"))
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
///
/// S-175: the installation's own controls first, then the related links.
enum SettingsPart: CaseIterable, Identifiable {
    case notifications
    case service
    case accountRules
    case configuration

    var id: Self { self }

    /// The parts that edit this installation, drawn first: notifications with quiet hours, then
    /// the background service with starting at login. Connected devices follow them.
    static let installation = allCases.filter { !$0.isRelated }
    /// The compact links to settings kept elsewhere, under Related settings.
    static let related = allCases.filter(\.isRelated)

    /// Whether it is a link to settings kept in another view.
    var isRelated: Bool { self == .accountRules || self == .configuration }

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

/// S-153: where usage sources, account rules and account order went: one action opening Accounts →
/// Rules in the main window, so the standard Settings command still reaches them through their one
/// editor. S-175: the Account limits row under Related settings.
struct AccountRulesShortcutSection: View {
    var focused: FocusState<RelatedSetting?>.Binding?
    let follow: (RelatedSetting) -> Void

    init(focused: FocusState<RelatedSetting?>.Binding? = nil, follow: @escaping (RelatedSetting) -> Void) {
        self.focused = focused
        self.follow = follow
    }

    /// A row whose link calls `open`.
    init(open: @escaping () -> Void) {
        self.init { _ in open() }
    }

    /// Shows Accounts scrolled to Rules.
    @MainActor static func open(in navigation: Navigation?) {
        navigation?.show("accounts", item: AccountRulesPanel.anchor)
    }

    var body: some View {
        ForEach(RelatedSetting.allCases.filter { $0.part == .accountRules }) { link in
            RelatedSettingRow(link: link, focused: focused, follow: follow)
        }
    }
}

/// S-154: where the tools and project sources went, and S-155 execution, landing and integrations.
/// S-175: one compact row per part of Configuration, each opening that exact part.
struct ConfigurationShortcutSection: View {
    var focused: FocusState<RelatedSetting?>.Binding?
    let follow: (RelatedSetting) -> Void

    init(focused: FocusState<RelatedSetting?>.Binding? = nil, follow: @escaping (RelatedSetting) -> Void) {
        self.focused = focused
        self.follow = follow
    }

    /// Rows whose links all call `open`.
    init(open: @escaping () -> Void) {
        self.init { _ in open() }
    }

    /// Shows Configuration.
    @MainActor static func open(in navigation: Navigation?) {
        navigation?.show(Navigation.configuration)
    }

    var body: some View {
        ForEach(RelatedSetting.allCases.filter { $0.part == .configuration }) { link in
            RelatedSettingRow(link: link, focused: focused, follow: follow)
        }
    }
}
