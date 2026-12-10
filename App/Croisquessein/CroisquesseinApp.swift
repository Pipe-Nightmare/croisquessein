// The app target only composes: every view, string and title comes from the package.
import CroisquesseinUI
import SwiftUI

@main
struct CroisquesseinApp: App {
    @State private var menuBar = MenuBarModel.launch() // opens the runtime store (S-08), finds the CLIs (S-09)
    var body: some Scene {
        WindowGroup(AppScenes.windowTitle, id: AppScenes.mainWindowID) {
            MainWindow()
        }
        MenuBarExtra {
            MenuBarContent(accounts: menuBar.state, clis: menuBar.clis) { provider, paused in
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
