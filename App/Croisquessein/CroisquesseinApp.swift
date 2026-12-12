// The app target only composes: every view, string and title comes from the package.
import CroisquesseinUI
import SwiftUI

@main
struct CroisquesseinApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate // S-10: closing the window keeps the app
    // Connects to the background agent (S-10), which owns the runtime store (S-08); finds the CLIs (S-09).
    @State private var menuBar = MenuBarModel.launch()
    @State private var runControl = RunControlModel.launch()

    var body: some Scene {
        WindowGroup(AppScenes.windowTitle, id: AppScenes.mainWindowID) {
            MainWindow(model: menuBar.window, runControl: runControl) // S-77: the agent's live queue, asked for while open
        }
        MenuBarExtra {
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
        Settings {
            SettingsView(model: menuBar)
        }
    }
}
