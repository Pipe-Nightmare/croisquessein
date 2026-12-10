// The app target only composes: every view, string and title comes from the package.
import CroisquesseinUI
import SwiftUI

@main
struct CroisquesseinApp: App {
    var body: some Scene {
        WindowGroup(AppScenes.windowTitle, id: AppScenes.mainWindowID) {
            EmptyWindow()
        }
        MenuBarExtra {
            EmptyMenu()
        } label: {
            // Labelled explicitly: otherwise the item's accessible name is the symbol's name.
            Label(AppScenes.menuBarTitle, systemImage: AppScenes.menuBarSymbol)
                .accessibilityLabel(AppScenes.menuBarTitle)
        }
    }
}
