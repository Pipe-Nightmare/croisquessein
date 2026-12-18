import CroisquesseinKit
import SwiftUI

@MainActor @Observable
final class NotificationPermission {
    enum Status: String {
        case idle, requested, allowed, denied, failed
    }

    private let notifier: any Notifier
    private(set) var status: Status = .idle

    init(notifier: any Notifier) {
        self.notifier = notifier
    }

    /// The Settings button is the only caller that can trigger an OS permission prompt.
    func allow() async {
        guard status != .requested else { return }
        status = .requested
        do {
            status = try await notifier.requestPermission() ? .allowed : .denied
        } catch {
            status = .failed
        }
    }
}

/// The app posts notifications under its own macOS identity while it is running in the menu bar (D-60).
/// When `liveSettings` is provided, preferences are stored in the background agent; fixture mode keeps them local.
struct NotificationSettingsSection: View {
    @AppStorage("notifications.settings") private var stored = Data()
    @State private var permission: NotificationPermission
    private let liveSettings: Binding<NotificationSettings>?
    private let settingsChanged: (NotificationSettings) -> Void
    private let fixtureAction: (() -> Void)?

    init(
        notifier: any Notifier,
        settings: Binding<NotificationSettings>? = nil,
        settingsChanged: @escaping (NotificationSettings) -> Void = { _ in },
        fixtureAction: (() -> Void)? = nil
    ) {
        self.init(permission: NotificationPermission(notifier: notifier), settings: settings,
                  settingsChanged: settingsChanged, fixtureAction: fixtureAction)
    }

    /// S-156: with the installation's one `permission`, so the sidebar and the Settings command
    /// show the same answer, and opening either never asks macOS.
    init(
        permission: NotificationPermission,
        settings: Binding<NotificationSettings>? = nil,
        settingsChanged: @escaping (NotificationSettings) -> Void = { _ in },
        fixtureAction: (() -> Void)? = nil
    ) {
        _permission = State(initialValue: permission)
        self.liveSettings = settings
        self.settingsChanged = settingsChanged
        self.fixtureAction = fixtureAction
    }

    private var settings: NotificationSettings {
        if let liveSettings { return liveSettings.wrappedValue }
        return (try? JSONDecoder().decode(NotificationSettings.self, from: stored)) ?? .init()
    }

    var body: some View {
        Section(NotifyStrings.string("notify.settings.title")) {
            Button(NotifyStrings.string("notify.settings.allow")) {
                Task { await permission.allow() }
            }
            .disabled(permission.status == .requested)
            if permission.status != .idle {
                Text(NotifyStrings.string("notify.settings.permission.\(permission.status.rawValue)"))
                    .foregroundStyle(.secondary)
            }
            // S-156: a refusal changes nothing below; the times are kept for when macOS allows them.
            if permission.status == .denied {
                Text(WorkspaceStrings.text("workspace.settings.permission.kept"))
                    .foregroundStyle(.secondary)
            }
            NotificationTiming(settings: Binding(get: { settings }, set: { value in
                if let liveSettings {
                    liveSettings.wrappedValue = value
                } else if let encoded = try? JSONEncoder().encode(value) {
                    stored = encoded
                }
                settingsChanged(value)
            }))
            QuietHoursSummary(settings: settings)
            if let fixtureAction {
                Button(NotifyStrings.string("notify.settings.postFixture"), action: fixtureAction)
                    .disabled(permission.status != .allowed)
            }
        }
        .onAppear {
            if liveSettings == nil { settingsChanged(settings) }
        }
    }
}

struct NotificationTiming: View {
    @Binding var settings: NotificationSettings
    @Environment(\.drawsForCapture) private var drawsForCapture

    var body: some View {
        Text(NotifyStrings.string("notify.settings.appRunningNote"))
            .foregroundStyle(.secondary)
        hour("notify.settings.morningSummaryTime", key: \.morningSummaryMinute)
        option("notify.settings.quietHours", isOn: $settings.quietHoursEnabled)
        if settings.quietHoursEnabled {
            hour("notify.settings.start", key: \.startMinute)
            hour("notify.settings.end", key: \.endMinute)
            Text(NotifyStrings.string("notify.settings.exceptions")).foregroundStyle(.secondary)
            ForEach(NotificationKind.allCases, id: \.self) { kind in
                option("notify.title.\(kind.rawValue)", isOn: Binding(
                    get: { settings.allowedDuringQuietHours.contains(kind) },
                    set: { allowed in
                        if allowed { settings.allowedDuringQuietHours.insert(kind) }
                        else { settings.allowedDuringQuietHours.remove(kind) }
                    }))
            }
        }
    }

    @ViewBuilder private func option(_ label: String, isOn: Binding<Bool>) -> some View {
        if drawsForCapture {
            Label(NotifyStrings.string(label), systemImage: isOn.wrappedValue ? "checkmark.square.fill" : "square")
        } else {
            Toggle(NotifyStrings.string(label), isOn: isOn)
        }
    }

    @ViewBuilder private func hour(_ label: String, key: WritableKeyPath<NotificationSettings, Int>) -> some View {
        let selection = time(key)
        if drawsForCapture {
            LabeledContent(NotifyStrings.string(label), value: selection.wrappedValue.formatted(date: .omitted, time: .shortened))
        } else {
            DatePicker(NotifyStrings.string(label), selection: selection, displayedComponents: .hourAndMinute)
        }
    }

    private func time(_ key: WritableKeyPath<NotificationSettings, Int>) -> Binding<Date> {
        let calendar = Calendar.current
        // Use a fixed day that has no local daylight-saving transition. The preference is a daily
        // wall-clock time, independent of the date used to display it.
        let date = calendar.date(from: DateComponents(year: 2026, month: 1, day: 15)) ?? .now
        return Binding(
            get: {
                let minute = min(max(settings[keyPath: key], 0), 1439)
                return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date) ?? date
            },
            set: {
                let parts = calendar.dateComponents([.hour, .minute], from: $0)
                settings[keyPath: key] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            })
    }
}

/// Runs the same Settings section in the isolated debug app, with no background service.
public struct NotificationFixtureSettings: View {
    public let notifications: NotificationAppIntegration

    public init(notifications: NotificationAppIntegration) {
        self.notifications = notifications
    }

    public var body: some View {
        Form {
            NotificationSettingsSection(
                notifier: notifications.notifier, settingsChanged: notifications.settingsChanged,
                fixtureAction: notifications.fixtureAction)
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, minHeight: 360)
    }
}

struct NotificationSettingsCapture: View {
    let settings: NotificationSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(NotifyStrings.string("notify.settings.title")).typeStyle(.title)
            VStack(alignment: .leading, spacing: 12) {
                Text(NotifyStrings.string("notify.settings.allow"))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                NotificationTiming(settings: .constant(settings))
                QuietHoursSummary(settings: settings)
            }
            .padding(16)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// S-156: what the stored quiet hours mean, in words: a window that runs past midnight says it
/// ends the next morning, one that starts and ends at the same minute holds nothing back, and the
/// kinds still allowed through are counted.
struct QuietHoursSummary: View {
    let settings: NotificationSettings

    var body: some View {
        ForEach(WorkspaceStrings.quietHours(settings), id: \.self) { line in
            Text(verbatim: line).foregroundStyle(.secondary)
        }
    }
}
