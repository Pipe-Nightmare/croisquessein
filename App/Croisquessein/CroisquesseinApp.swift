// The app target only composes: every view, string and title comes from the package.
import CroisquesseinUI
import SwiftUI

@main
struct CroisquesseinApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate // S-10: closing the window keeps the app
    @Environment(\.openWindow) private var openWindow
    @State private var notifications: NotificationAppIntegration
    // Connects to the background agent (S-10), which owns the runtime store (S-08); finds the CLIs (S-09).
    @State private var menuBar: MenuBarModel?

    init() {
        let notifications = NotificationAppIntegration()
        let local = MacMode.local(remote: UserDefaults.standard.bool(forKey: MacMode.key)) {
            notifications.install()
            return notifications.makeMenuBar()
        }
        _notifications = State(initialValue: notifications)
        _menuBar = State(initialValue: local)
    }

    var body: some Scene {
        WindowGroup(AppScenes.windowTitle, id: AppScenes.mainWindowID) {
            if let fixture = notifications.fixture {
                MainWindow(snapshot: fixture, navigation: notifications.navigation)
            } else if let menuBar {
                MainWindow(model: menuBar.window, runControl: menuBar.runControl, navigation: notifications.navigation)
            } else {
                RemoteScene()
            }
        }
        .onChange(of: notifications.activation) { _, _ in
            openWindow(id: AppScenes.mainWindowID)
        }
        menuBarScene
        Settings {
            if let menuBar {
                if notifications.fixture == nil {
                    // S-156: the same controls, and connected devices, as the sidebar's Settings.
                    SettingsView(model: menuBar, notifications: notifications)
                } else {
                    NotificationFixtureSettings(notifications: notifications)
                }
            } else {
                RemoteScene()
            }
        }
    }

    private var menuBarScene: some Scene {
        MenuBarExtra(isInserted: .constant(menuBar != nil && notifications.fixture == nil)) {
            if let menuBar {
                MenuBarContent(
                    accounts: menuBar.state, clis: menuBar.clis, service: menuBar.service, config: menuBar.config,
                    ledger: menuBar.ledger, sessions: menuBar.sessions, now: menuBar.window.snapshot.now,
                    inbox: menuBar.window.snapshot.inbox, runControl: menuBar.runControl
                ) { provider, paused in
                    Task { await menuBar.setPaused(paused, for: provider) }
                }
            }
        } label: {
            if let menuBar {
                // Labelled explicitly: otherwise the item's accessible name is the image's name.
                // Each glyph is a template image in Assets.xcassets, so macOS tints it for each bar;
                // S-39: its shape tells the state, named here as MenuBarIconState.glyphName names it.
                let state = menuBar.iconState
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
}
