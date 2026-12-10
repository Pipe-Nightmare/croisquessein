// The app target only composes: every view, string and title comes from the package.
import CroisquesseinUI
import SwiftUI

@main
struct CroisquesseinApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate // S-10: closing the window keeps the app
    // Connects to the background agent (S-10), which owns the runtime store (S-08); finds the CLIs (S-09).
    @State private var menuBar = MenuBarModel.launch()

    var body: some Scene {
        WindowGroup(AppScenes.windowTitle, id: AppScenes.mainWindowID) {
            MainWindow()
        }
        MenuBarExtra {
            MenuBarContent(
                accounts: menuBar.state, clis: menuBar.clis, service: menuBar.service, config: menuBar.config
            ) { provider, paused in
                Task { await menuBar.setPaused(paused, for: provider) }
            }
        } label: {
            // Labelled explicitly: otherwise the item's accessible name is the image's name.
            // MenuBarGlyph is a template image in Assets.xcassets, so macOS tints it for each bar.
            Label(AppScenes.menuBarTitle, image: "MenuBarGlyph")
                .accessibilityLabel(AppScenes.menuBarTitle)
        }
        Settings {
            SettingsView(model: menuBar)
        }
    }
}
