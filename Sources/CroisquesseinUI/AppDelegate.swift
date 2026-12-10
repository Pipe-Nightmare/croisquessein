import AppKit

/// The app's lifecycle (S-10). Closing the last window leaves the app and its menu bar item
/// running; quitting the app leaves the background agent running, since launchd owns it.
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    override public init() {
        super.init()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
