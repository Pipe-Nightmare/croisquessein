import AppKit
import Testing
@testable import CroisquesseinUI

/// S-10: the app outlives its window, so the menu bar item and the agent's client stay up.
@Suite @MainActor struct AppDelegateTests {
    @Test func closingTheLastWindowDoesNotTerminateTheApp() {
        #expect(AppDelegate().applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared) == false)
    }
}
