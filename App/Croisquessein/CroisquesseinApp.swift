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
    // S-157: in remote mode, the one Studio connection the window and the Settings command share.
    @State private var remote: RemoteSession?

    init() {
        let notifications = NotificationAppIntegration()
        let remote = MacMode.isRemote()
        let local = MacMode.local(remote: remote) {
            notifications.install()
            return notifications.makeMenuBar()
        }
        _notifications = State(initialValue: notifications)
        _menuBar = State(initialValue: local)
        _remote = State(initialValue: MacMode.client(remote: remote))
    }

    var body: some Scene {
        // B-43: one main window. `openWindow` brings this one forward instead of opening another,
        // so Settings, the menu bar and notifications never leave a second window behind.
        Window(AppScenes.windowTitle, id: AppScenes.mainWindowID) {
            Group {
                if let fixture = notifications.fixture {
                    MainWindow(snapshot: fixture, navigation: notifications.navigation)
                } else if let menuBar {
                    MainWindow(model: menuBar.window, runControl: menuBar.runControl, navigation: notifications.navigation)
                } else if let remote {
                    RemoteScene(session: remote)
                }
            }
            .recoverableWindowFrame()
        }
        // S-173, both modes: a new window aims for 1280×800, fitted to its display; the content's
        // minimum is the window's, and a restored frame stays as chosen while it fits a display.
        .defaultSize(WindowFrame.preferred)
        .windowResizability(.contentMinSize)
        .onChange(of: notifications.activation) { _, _ in
            openWindow(id: AppScenes.mainWindowID)
        }
        // S-190: on this Mac, Settings… (Command-comma) opens the main window's Settings page, as the
        // menu bar item and the sidebar do, so there is one local Settings. A remote client keeps the
        // system's Settings window, which holds its connection.
        .commands {
            if notifications.opensSettingsInWindow(menuBar: menuBar) {
                CommandGroup(replacing: .appSettings) {
                    SettingsMenuItem { notifications.open($0) }
                        .keyboardShortcut(",", modifiers: .command)
                }
            }
        }
        menuBarScene
        Settings {
            if let menuBar {
                if notifications.fixture == nil {
                    // S-156: the same controls, and connected devices, as the sidebar's Settings.
                    // S-190: no local command opens this window now; it stays, as S-190 removes no editor.
                    SettingsView(model: menuBar, notifications: notifications)
                } else {
                    NotificationFixtureSettings(notifications: notifications)
                }
            } else if let remote {
                // S-157: the client's own connection settings, the same connection as its window.
                RemoteScene(session: remote, settingsOnly: true)
            }
        }
    }

    private var menuBarScene: some Scene {
        MenuBarExtra(isInserted: .constant(menuBar != nil && notifications.fixture == nil)) {
            if let menuBar {
                MenuBarContent(
                    accounts: menuBar.state, clis: menuBar.clis, service: menuBar.service, config: menuBar.config,
                    ledger: menuBar.ledger, sessions: menuBar.sessions, now: menuBar.window.snapshot.now,
                    inbox: menuBar.window.snapshot.inbox, runControl: menuBar.runControl,
                    // S-162: each line opens its exact record, as its notification does.
                    open: { notifications.open($0) }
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
