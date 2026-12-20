import AppKit
import CroisquesseinKit
import CroisquesseinRemote
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// A service that never answers, as the app finds one that is not running.
private struct UnreachableConnector: ServiceConnector {
    func connect() async throws -> any ServiceConnection { throw ServiceConnectionError.invalidated }
}

/// Workspace memory kept in the test.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// The local app as it launches, with no window yet: a menu model whose service is not running and
/// whose login controller cannot register, the integration that holds the window's navigation and
/// the one set of installation controls, and a count of each time the app came forward.
@MainActor private final class LocalApp {
    let model = MenuBarModel(client: ServiceClient(connector: UnreachableConnector()),
                             defaultCLISearchPath: CLISearchPath(folders: []))
    let integration = NotificationAppIntegration()
    let settings: InstallationSettings
    private(set) var forward = 0
    var navigation: Navigation { integration.navigation }
    init() {
        settings = integration.installation(for: model, notifier: FakeNotifier())
        integration.activate = { [unowned self] in forward += 1 }
    }
    /// The menu bar item's Settings…, as MenuBarContent draws it.
    var menuItem: SettingsMenuItem { SettingsMenuItem { [integration] in integration.open($0) } }
    /// The app menu's Settings… (Command-comma): the same item where the app installs it.
    var command: SettingsMenuItem? {
        integration.opensSettingsInWindow(menuBar: model) ? SettingsMenuItem { [integration] in integration.open($0) } : nil
    }
    /// The sidebar's Settings, chosen in the open window.
    func sidebar() { navigation.destination = Navigation.settings }
}

/// What a repeat entry must leave alone: the page shown and every way back from it.
private struct Place: Equatable {
    let view: String?
    let item: String?
    let route: Navigation.RouteReturn?
    let returned: RouteCaller?
    @MainActor init(_ navigation: Navigation) {
        view = navigation.view
        item = navigation.item
        route = navigation.routeReturn
        returned = navigation.returnedTo
    }
}

/// S-190: the menu bar item, the sidebar and Command-comma reach one local Settings, the main
/// window's Settings page, once, whether the window is open or not, and a repeat entry keeps what
/// is being edited there. Related links still return in place; a remote client keeps its own
/// Settings window with its connection controls.
@Suite @MainActor struct Recovery190Tests {
    // MARK: One local Settings
    @Test func allThreeEntriesSelectTheSettingsPageOnceEvenWithTheWindowClosed() throws {
        let app = LocalApp()
        // Before: on Projects at a row, as a user leaves it.
        app.navigation.show(Navigation.projects, item: "alpha/S-1")
        // The menu, with no window open: the page is chosen first, then the app comes forward once.
        let menu = app.menuItem
        #expect(menu.opensWindow)
        menu.choose()
        #expect(app.navigation.view == Navigation.settings && app.navigation.item == nil)
        #expect(app.integration.activation == 1 && app.forward == 1)
        // The window that opens reads its saved place (Projects) and still lands on Settings.
        let store = MemoryStore()
        store.hosts["studio"] = WorkspaceMemory(view: Navigation.projects)
        app.navigation.launch(host: "studio", store: store)
        #expect(app.navigation.view == Navigation.settings)
        // Command-comma, from another destination, takes the same route once.
        app.navigation.show(Navigation.inbox)
        let command = try #require(app.command, "the local app replaces the system's Settings window")
        #expect(command.opensWindow)
        command.choose()
        #expect(app.navigation.view == Navigation.settings && app.navigation.item == nil)
        #expect(app.integration.activation == 2 && app.forward == 2)
        // The sidebar, in the open window: the same page, and nothing to bring forward.
        app.navigation.show(Navigation.metrics)
        app.sidebar()
        #expect(app.navigation.view == Navigation.settings && app.navigation.item == nil)
        #expect(app.integration.activation == 2 && app.forward == 2)
        // Every entry is the page the sidebar lists, which a window opens on as it is.
        #expect(Navigation.landing(for: Navigation.settings) == Navigation.settings)
        #expect(MenuBarLink.settings == MenuBarLink(view: Navigation.settings))
    }

    @Test func aRepeatEntryKeepsTheCurrentEditAndTheSameControls() {
        let app = LocalApp()
        app.menuItem.choose()
        // An edit in progress on the page: quiet hours from 22:30, taken at once.
        let overnight = NotificationSettings(quietHoursEnabled: true, startMinute: 22 * 60 + 30, endMinute: 6 * 60 + 15)
        app.settings.setNotifications(overnight)
        let before = Place(app.navigation)
        // Each entry again, while already there: nothing moves and nothing is drawn afresh.
        app.menuItem.choose()
        app.command?.choose()
        app.sidebar()
        #expect(Place(app.navigation) == before)
        #expect(app.settings.notifications == overnight)
        #expect(app.integration.installation(for: app.model) === app.settings, "one set of controls")
        #expect(app.model.window.installation === app.settings)
        // Each menu or Command-comma entry asks the one main window forward; none adds a window.
        #expect(app.integration.activation == 3)
    }

    // MARK: Links and return
    @Test func followTwoLinksFromTheSettingsPageAndReturnInPlace() throws {
        let app = LocalApp()
        app.command?.choose()
        for link in [RelatedSetting.prompts, .accountLimits] {
            app.navigation.follow(link.route(), link: link.rawValue)
            let route = link.route()
            #expect(app.navigation.view == route.view && app.navigation.item == route.item)
            #expect(SettingsReturnLink.shows(in: app.navigation))
            let caller = try #require(app.navigation.returnFromRoute())
            // Back to the page in the main window: no Settings window is opened for it.
            #expect(!caller.settingsWindow && caller.link == link.rawValue)
            #expect(SettingsReturnLink.title(caller) == "Back to Settings")
            #expect(app.navigation.view == Navigation.settings && app.navigation.returnedTo == caller)
            app.navigation.returnedTo = nil
        }
        // Command-comma from a followed link opens Settings and forgets that link's Back.
        app.navigation.follow(RelatedSetting.workSource.route(), link: RelatedSetting.workSource.rawValue)
        app.command?.choose()
        #expect(app.navigation.view == Navigation.settings && app.navigation.routeReturn == nil)
        #expect(!SettingsReturnLink.shows(in: app.navigation))
    }

    @Test func thePageKeepsServiceNotificationDeviceControlsAndItsRelatedLinks() {
        // Service and notifications are its own; account rules and configuration are links away.
        #expect(SettingsPart.installation == [.notifications, .service])
        #expect(SettingsPart.related == [.accountRules, .configuration])
        #expect(RelatedSetting.allCases.count == 7)
        // The live form draws them, with connected devices, for the page's own controls.
        let app = LocalApp()
        let form = NSHostingView(rootView: InstallationSettingsForm(settings: app.settings).frame(width: 700, height: 800))
        form.layoutSubtreeIfNeeded()
        #expect(form.fittingSize.height > 0)
    }

    // MARK: Remote client
    @Test func aRemoteClientKeepsItsSettingsWindowWithConnectionControlsOffline() {
        let integration = NotificationAppIntegration()
        // No local service: the app menu keeps the system's Settings window, and the item opens it.
        #expect(!integration.opensSettingsInWindow(menuBar: nil))
        #expect(!SettingsMenuItem(open: nil).opensWindow)
        SettingsMenuItem(open: nil).choose()
        #expect(integration.activation == 0 && integration.navigation.view == nil, "no local page, no main window")
        // Offline, the client's Settings still draws its connection: the mode choice and pairing.
        let probe = LayoutProbe()
        let mode = RemoteMode(storage: MemoryStorage(), status: .unavailable)
        let host = NSHostingView(rootView: RemoteScene(model: mode, settingsOnly: true)
            .environment(\.layoutProbe, probe).frame(width: 620, height: 700))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 620, height: 700), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        #expect(mode.state == .unavailable)
        #expect(probe.frames["client.mode"] != nil, "the connection settings draw while offline")
    }

    // MARK: Words
    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyEntryReadsTheSameSettingsTitleInEachLanguage(locale: String) throws {
        // S-190 adds no visible or spoken text: each entry uses the menu's existing title.
        let bundle = try localisation(locale)
        let title = MenuBarContent.Strings.settings(bundle: bundle)
        #expect(!title.isEmpty && title != "menu.settings")
    }
}
