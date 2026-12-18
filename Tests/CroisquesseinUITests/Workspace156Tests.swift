import AppKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-156.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// Quiet from 22:30 until 06:15 the next morning, the summary at 07:45, one kind let through.
private let overnight = NotificationSettings(
    quietHoursEnabled: true, startMinute: 22 * 60 + 30, endMinute: 6 * 60 + 15,
    allowedDuringQuietHours: [.allAccountsCooling], morningSummaryMinute: 7 * 60 + 45)

/// A service that never answers, as the app finds one that is not running.
private struct UnreachableConnector: ServiceConnector {
    func connect() async throws -> any ServiceConnection { throw ServiceConnectionError.invalidated }
}

/// The service in process over a temporary home, the isolated harness of WORKSPACE.md. Every process
/// it would start is answered by a fake runner that refuses, so no real command or CLI is reached,
/// and Login Items are a fake registrar. Each `open` is the app as it launches: a menu model, the
/// integration that shares its settings between the window and the Settings command, and a fake
/// notification center.
@MainActor private struct SettingsBench {
    let folder: URL
    let clock = ManualClock()
    let service: RunService
    let client: ServiceClient

    static func make() async -> SettingsBench {
        let bench = SettingsBench()
        await bench.service.start()
        return bench
    }

    private init() {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-156-\(UUID().uuidString)", isDirectory: true)
        service = RunService(
            folder: folder.appendingPathComponent("store"), clock: clock, home: folder.appendingPathComponent("home"),
            processRunner: FakeProcessRunner { _ in .exits(64) })
        client = ServiceClient(connector: InProcessServiceConnector(service: service))
    }

    struct App {
        let model: MenuBarModel
        let integration: NotificationAppIntegration
        let settings: InstallationSettings
    }

    func open(
        registrar: FakeLoginRegistrar, notifier: FakeNotifier = FakeNotifier(), client: ServiceClient? = nil
    ) async -> App {
        let client = client ?? self.client
        let model = MenuBarModel(
            client: client, defaultCLISearchPath: CLISearchPath(folders: []),
            login: LoginItemController(registrar: registrar, client: client))
        await model.reload()
        let integration = NotificationAppIntegration()
        let settings = integration.installation(for: model, notifier: notifier)
        return App(model: model, integration: integration, settings: settings)
    }

    func close() async {
        await service.stop()
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Lays `view` out in a window-sized host, as either route shows it.
@MainActor private func host<V: View>(_ view: V) -> NSHostingView<some View> {
    let host = NSHostingView(rootView: view.frame(width: 700, height: 800))
    host.layoutSubtreeIfNeeded()
    return host
}

@MainActor @Suite struct Workspace156Tests {
    // MARK: One set of controls

    @Test func bothRoutesShowOneRegistrationAndServiceStatusIndependently() async throws {
        let bench = await SettingsBench.make()
        defer { Task { await bench.close() } }
        let english = try localisation("en")
        let registrar = FakeLoginRegistrar(status: .notRegistered)
        let app = await bench.open(registrar: registrar)

        // The sidebar's destination and the Settings command draw the one object.
        let command = SettingsView(model: app.model, notifications: app.integration)
        #expect(app.model.window.installation === app.settings)
        #expect(command.settings === app.settings)
        #expect(app.integration.installation(for: app.model) === app.settings, "made once")
        #expect(SettingsView(model: app.model).settings !== app.settings, "a test's Settings shares nothing")

        // Running, but not registered to start at login.
        #expect(app.settings.serviceLine(bundle: english) == "Background service running")
        #expect(app.settings.loginLine(bundle: english) == "Does not start at login")

        // Registering through one route is what the other shows; the service line does not move.
        await app.settings.login.setStartsAtLogin(true).value
        #expect(registrar.calls == [.register])
        let window = try #require(app.model.window.installation)
        #expect(window.loginLine(bundle: english) == "Starts at login, and macOS restarts it if it stops unexpectedly")
        #expect(window.serviceLine(bundle: english) == "Background service running")

        // A service that does not answer leaves the registration as macOS reports it.
        let offline = await bench.open(registrar: registrar, client: ServiceClient(connector: UnreachableConnector()))
        guard case .unavailable = offline.settings.service else {
            Issue.record("expected the service unavailable, got \(offline.settings.service)")
            return
        }
        #expect(offline.settings.serviceLine(bundle: english).hasPrefix("Background service unavailable"))
        #expect(offline.settings.loginLine(bundle: english) == window.loginLine(bundle: english))
        #expect(offline.settings.login.isAvailable)

        // Both routes lay out, with the app's settings and, in the window, without them.
        for view in [AnyView(command), AnyView(InstallationSettingsPage().environment(\.installationSettings, app.settings)),
                     AnyView(SettingsView(settings: offline.settings)), AnyView(InstallationSettingsPage())] {
            #expect(host(view).fittingSize.width > 0)
        }
    }

    @Test func onlyTheAllowActionAsksAndARefusalKeepsTheTimesEditable() async throws {
        let bench = await SettingsBench.make()
        defer { Task { await bench.close() } }
        let notifier = FakeNotifier(grantsPermission: false)
        let app = await bench.open(registrar: FakeLoginRegistrar(), notifier: notifier)

        // Opening either route asks nothing.
        let command = host(SettingsView(model: app.model, notifications: app.integration))
        let sidebar = host(InstallationSettingsPage().environment(\.installationSettings, app.settings))
        #expect(command.fittingSize.height > 0 && sidebar.fittingSize.height > 0)
        #expect(await notifier.permissionRequests == 0)
        let permission = try #require(app.settings.permission)
        #expect(permission.status == .idle)

        // The explicit action asks once; both routes read the refusal.
        await permission.allow()
        #expect(await notifier.permissionRequests == 1)
        #expect(SettingsView(model: app.model, notifications: app.integration).settings.permission?.status == .denied)
        #expect(app.model.window.installation?.permission?.status == .denied)

        // Quiet hours and the summary time still store after the refusal.
        await app.settings.setNotifications(overnight).value
        #expect(app.settings.notifications == overnight)
        let reopened = await bench.open(registrar: FakeLoginRegistrar())
        #expect(reopened.settings.notifications == overnight)
        #expect(await notifier.permissionRequests == 1, "storing never asks")
        // The refused form still lays out with its note.
        #expect(host(SettingsView(settings: app.settings)).fittingSize.height > 0)
    }

    // MARK: Across midnight

    @Test func quietHoursAcrossMidnightSaveAndReopenFromTheOtherRoute() async throws {
        let bench = await SettingsBench.make()
        defer { Task { await bench.close() } }
        let first = await bench.open(registrar: FakeLoginRegistrar())

        // Saved from the window's Settings destination…
        let window = try #require(first.model.window.installation)
        await window.setNotifications(overnight).value

        // …and read again by the Settings command after a relaunch.
        let relaunched = await bench.open(registrar: FakeLoginRegistrar())
        let command = SettingsView(model: relaunched.model, notifications: relaunched.integration)
        #expect(command.settings.notifications == overnight)

        // The window wraps past midnight, as the policy reads it.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func at(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: hour, minute: minute))!
        }
        #expect(overnight.quietUntil(at(23, 0), in: calendar) == at(6, 15).addingTimeInterval(86400))
        #expect(overnight.quietUntil(at(1, 0), in: calendar) == at(6, 15))
        #expect(overnight.quietUntil(at(7, 0), in: calendar) == nil)

        // And Settings says so in words: until the next morning, one kind let through.
        let english = try localisation("en")
        let gb = Locale(identifier: "en_GB")
        let utc = TimeZone(secondsFromGMT: 0)!
        let night = WorkspaceStrings.quietHours(overnight, bundle: english, locale: gb, timeZone: utc)
        #expect(night.count == 2 && night[0].hasPrefix("Quiet from 22:30 until ") && night[0].hasSuffix("6:15 the next morning"),
                "\(night)")
        #expect(night.last == "1 kind of notification still arrives during quiet hours")
        let daytime = NotificationSettings(quietHoursEnabled: true, startMinute: 13 * 60, endMinute: 14 * 60)
        #expect(WorkspaceStrings.quietHours(daytime, bundle: english, locale: gb, timeZone: utc) == [
            "Quiet from 13:00 to 14:00", "Every notification waits until quiet hours end",
        ])
        let none = NotificationSettings(quietHoursEnabled: true, startMinute: 600, endMinute: 600)
        #expect(WorkspaceStrings.quietHours(none, bundle: english, locale: gb, timeZone: utc) == [
            "Quiet hours start and end at the same time, so nothing is held back.",
        ])
        #expect(none.quietUntil(at(10, 0), in: calendar) == nil)
        #expect(WorkspaceStrings.quietHours(NotificationSettings(), bundle: english).isEmpty, "off says nothing")
    }

    @Test func closingTheWindowLeavesActiveWorkAndTheEditIntact() async throws {
        let bench = await SettingsBench.make()
        defer { Task { await bench.close() } }
        let app = await bench.open(registrar: FakeLoginRegistrar())

        // Work the service holds: a run scheduled at the next reset.
        let control = RunControlModel(client: bench.client, clock: bench.clock)
        control.observe(try await bench.client.state().hostedRun)
        control.mode = .unattended
        control.itemCount = 2
        await control.schedule(at: RunReset(provider: .codex, at: bench.clock.now.addingTimeInterval(3600)))
        let scheduled = try #require(control.pending)

        // An edit in the window's Settings, then the window goes before the edit lands.
        var window: NSView? = host(
            InstallationSettingsPage().environment(\.installationSettings, app.settings))
        #expect(window?.fittingSize.width ?? 0 > 0)
        let edit = app.settings.setNotifications(overnight)
        window = nil
        await edit.value

        #expect(AppDelegate().applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared) == false)
        #expect(try await bench.client.state().notificationSettings == overnight)
        #expect(try await bench.client.state().hostedRun?.pending == scheduled, "the scheduled run is untouched")
    }

    // MARK: Languages

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyLabelReadsInEachLanguageWithItsCounts(locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        let language = Locale(identifier: locale)
        for key in WorkspaceStrings.settingsKeys {
            let value = WorkspaceStrings.text(key, bundle: bundle)
            #expect(value != key && !value.isEmpty, "\(locale): \(key)")
            // A plural key reads as its rule's name here; its forms are compared by count below.
            if locale != "en", !value.hasPrefix("%#@") {
                #expect(value != WorkspaceStrings.text(key, bundle: english), "\(locale): \(key)")
            }
        }
        // The service's and the registration's lines, each status in its own words.
        let service = [ServiceStatus.connecting, .running(EngineIdentity(processID: 1, startedAt: .now)),
                       .unavailable("x")].map { MenuBarContent.Strings.serviceLine($0, bundle: bundle) }
        #expect(Set(service).count == 3, "\(locale): \(service)")
        let login = ServiceSettingsSection.Strings.statusKeys.map { ServiceSettingsSection.Strings.string($0, bundle: bundle) }
        #expect(Set(login).count == login.count && !login.contains { $0.hasPrefix("serviceSettings.") }, "\(locale)")

        // Quiet hours read without a placeholder left, overnight differently from within a day.
        let timeZone = TimeZone(secondsFromGMT: 0)!
        let night = WorkspaceStrings.quietHours(overnight, bundle: bundle, locale: language, timeZone: timeZone)
        let day = WorkspaceStrings.quietHours(
            NotificationSettings(quietHoursEnabled: true, startMinute: 22 * 60 + 30, endMinute: 23 * 60 + 15),
            bundle: bundle, locale: language, timeZone: timeZone)
        #expect(night.count == 2 && night.first != day.first, "\(locale): \(night) / \(day)")
        for line in night + day {
            #expect(!line.contains("%@") && !line.contains("%lld") && !line.contains("%1$"), "\(locale): \(line)")
        }

        // Zero, one and many kinds let through read differently.
        func allowed(_ kinds: [NotificationKind]) -> String {
            var settings = overnight
            settings.allowedDuringQuietHours = Set(kinds)
            return WorkspaceStrings.quietHours(settings, bundle: bundle, locale: language, timeZone: timeZone)[1]
        }
        let zero = allowed([]), one = allowed([.allAccountsCooling]), many = allowed(Array(NotificationKind.allCases.prefix(3)))
        #expect(zero != one && one != many && !zero.contains("0") && many.contains("3"), "\(locale): \(zero) / \(one) / \(many)")

        // The sidebar names the destination in this language, as its accessible label too.
        #expect(WorkspaceStrings.text("workspace.settings", bundle: bundle)
            != WorkspaceStrings.text("workspace.group.management", bundle: bundle))
    }

    // MARK: Sidebar and captures

    @Test func settingsSitsUnderManagementAndEveryStateIsRegisteredForCapture() throws {
        let management = try #require(ViewCatalog.sidebarSections.first { $0.group == .management })
        #expect(management.entries.map(\.name) == ["accounts", "metrics", Navigation.configuration, Navigation.settings])
        let navigation = Navigation()
        navigation.destination = Navigation.settings
        #expect(navigation.view == Navigation.settings && navigation.item == nil)

        let names = Set(ViewCatalog.entries.map(\.name))
        let captures = ["workspace-156", "workspace-156-registered", "workspace-156-quiet", "workspace-156-offline",
                        "workspace-156-command"]
        for name in captures { #expect(names.contains(name), "\(name)") }

        // The states compared: running but unregistered, then registered; refused with quiet hours
        // overnight; and the service unreachable while still registered.
        let state = try workspace()
        #expect(state.hostedRun?.running == true && state.inbox.entries.count == 2)
        let unregistered = Workspace156.state(.unregistered, snapshot: state)
        let registered = Workspace156.state(.registered, snapshot: state)
        #expect(unregistered.service == registered.service)
        #expect(unregistered.login == .notRegistered && !unregistered.startsAtLogin)
        #expect(registered.login == .enabled && registered.startsAtLogin)
        let quiet = Workspace156.state(.quiet, snapshot: state)
        #expect(quiet.permission == .denied && quiet.notifications == overnight)
        let offline = Workspace156.state(.offline, snapshot: state)
        #expect(offline.login == .enabled)
        guard case .unavailable = offline.service else {
            Issue.record("offline capture should show the service unavailable")
            return
        }
        for name in captures {
            #expect(Capture.render(view: name, snapshot: state, appearance: .light) != nil, "\(name)")
        }
    }
}
