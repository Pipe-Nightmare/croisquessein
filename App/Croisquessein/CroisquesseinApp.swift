// The app target only composes: every view, string and title comes from the package.
import CroisquesseinUI
import SwiftUI

@main
struct CroisquesseinApp: App {
    var body: some Scene {
        WindowGroup(AppScenes.windowTitle, id: AppScenes.mainWindowID) {
            MainWindow()
        }
        MenuBarExtra {
            EmptyMenu()
        } label: {
            // Labelled explicitly: otherwise the item's accessible name is the image's name.
            // MenuBarGlyph is a template image in Assets.xcassets, so macOS tints it for each bar.
            Label(AppScenes.menuBarTitle, image: "MenuBarGlyph")
                .accessibilityLabel(AppScenes.menuBarTitle)
        }
    }
}
