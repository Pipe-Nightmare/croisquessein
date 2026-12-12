// The app target only composes: every view, string and title comes from the package.
import CroisquesseinUI
import SwiftUI

@main
struct CroisquesseinApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate // S-10: closing the window keeps the app
    @Environment(\.openWindow) private var openWindow
    @State private var notifications: NotificationAppIntegration
    // Connects to the background agent (S-10), which owns the runtime store (S-08); finds the CLIs (S-09).
    @State private var menuBar: MenuBarModel
    @State private var runControl: RunControlModel?

    init() {
        let notifications = NotificationAppIntegration()
        notifications.install()
        _notifications = State(initialValue: notifications)
        _menuBar = State(initialValue: notifications.makeMenuBar())
        _runControl = State(initialValue: notifications.fixture == nil ? RunControlModel.launch() : nil)
    }

    var body: some Scene {
        WindowGroup(AppScenes.windowTitle, id: AppScenes.mainWindowID) {
            if let fixture = notifications.fixture {
                MainWindow(snapshot: fixture, navigation: notifications.navigation)
            } else {
                MainWindow(model: menuBar.window, runControl: runControl, navigation: notifications.navigation)
            }
        }
        .onChange(of: notifications.activation) { _, _ in
            openWindow(id: AppScenes.mainWindowID)
        }
        menuBarScene
        Settings {
            if notifications.fixture == nil {
                SettingsView(model: menuBar, notifications: notifications)
            } else {
                NotificationFixtureSettings(notifications: notifications)
            }
        }
    }

    private var menuBarScene: some Scene {
        MenuBarExtra(isInserted: .constant(notifications.fixture == nil)) {
            MenuBarContent(
                accounts: menuBar.state, clis: menuBar.clis, service: menuBar.service, config: menuBar.config,
                ledger: menuBar.ledger, sessions: menuBar.window.snapshot.sessions, now: menuBar.window.snapshot.now,
                inbox: menuBar.window.snapshot.inbox, runControl: runControl
            ) { provider, paused in
                Task { await menuBar.setPaused(paused, for: provider) }
            }
        } label: {
            // Labelled explicitly: otherwise the item's accessible name is the image's name.
            // Each glyph is a template image in Assets.xcassets, so macOS tints it for each bar;
            // S-39: its shape tells the state, named here as MenuBarIconState.glyphName names it.
            let state = MenuBarIconState(
                config: menuBar.config, ledger: menuBar.ledger, sessions: menuBar.window.snapshot.sessions,
                inbox: menuBar.window.snapshot.inbox)
            Group {
                switch state {
                case .idle: Label(AppScenes.menuBarTitle, image: "MenuBarGlyph")
                case .running: Label(AppScenes.menuBarTitle, image: "MenuBarGlyphRunning")
                case .needsAttention: Label(AppScenes.menuBarTitle, image: "MenuBarGlyphAttention")
                case .allCooling: Label(AppScenes.menuBarTitle, image: "MenuBarGlyphCooling")
                }
            }
            .accessibilityLabel(MenuBarContent.Strings.glyphLabel(state))
        }
    }
}
