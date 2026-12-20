import AppKit
import CroisquesseinKit
import Observation

/// Keeps the notification center's weak delegate alive and routes a click to the app window.
/// Since S-162 a click, or a menu line, opens its exact record from the app's latest snapshot by
/// key, whether or not the window is open: the window comes back already there.
@MainActor @Observable
public final class NotificationAppIntegration {
    public let navigation = Navigation()
    /// Bumped each time the window should come forward; the app opens the window on each change.
    public private(set) var activation = 0
    public let fixture: CroisquesseinSnapshot?
    @ObservationIgnored private(set) lazy var notifier = UserNotifier { [weak self] destination in
        await self?.open(destination)
    }
    /// S-162: the menu model whose snapshot a click is read against. The app holds it.
    @ObservationIgnored private weak var menuModel: MenuBarModel?
    /// Brings the app forward after `activation` changes; tests replace it.
    @ObservationIgnored var activate: @MainActor () -> Void = { NSApplication.shared.activate() }
    @ObservationIgnored private lazy var policy = NotificationPolicy(notifier: notifier)
    @ObservationIgnored private var relayTask: Task<Void, Never>?
    /// S-156: the installation settings the Settings command and the window's Settings destination
    /// share, made once for the app's menu model.
    @ObservationIgnored private var installation: InstallationSettings?

    public init(defaults: UserDefaults = .standard, bundle: Bundle = .main) {
        #if DEBUG
        if bundle.bundleIdentifier?.hasSuffix(".notification-fixture") == true {
            // An inline fixture avoids asking the app for access to a worktree or build volume.
            fixture = defaults.string(forKey: "CroisquesseinNotificationFixture")
                .flatMap { Data(base64Encoded: $0) }
                .flatMap { try? CroisquesseinSnapshot.decode(from: $0) } ?? .empty
        } else {
            fixture = nil
        }
        #else
        fixture = nil
        #endif
    }

    public func makeMenuBar() -> MenuBarModel {
        if fixture == nil {
            let model = MenuBarModel.launch()
            menuModel = model
            startRelay(client: model.serviceClient)
            _ = installation(for: model)
            return model
        }
        return MenuBarModel(client: ServiceClient(connector: FixtureConnector()), defaultCLISearchPath: .init(folders: []))
    }

    /// Starts draining due notifications from the background agent while the menu bar app is alive (S-90, D-60).
    func startRelay(client: ServiceClient, notifier: (any Notifier)? = nil) {
        relayTask?.cancel()
        let relay = NotificationRelay(client: client, notifier: notifier ?? self.notifier)
        relayTask = Task { await relay.watch() }
    }

    /// S-156: `model`'s one set of installation controls, made on first use and handed to its
    /// window, so the sidebar and the Settings command draw the same object. `notifier` stands in
    /// for the app's own in tests, which must not reach the notification center.
    public func installation(for model: MenuBarModel, notifier: (any Notifier)? = nil) -> InstallationSettings {
        if let installation, installation.model === model { return installation }
        let made = InstallationSettings(model: model, notifier: notifier ?? self.notifier, navigation: navigation)
        installation = made
        model.window.installation = made
        return made
    }

    /// S-162: the snapshot clicks and menu lines are read against: the fixture's, or the menu
    /// model's latest, which the app keeps reading while the window is closed.
    var snapshot: CroisquesseinSnapshot {
        fixture ?? menuModel?.window.snapshot ?? .empty
    }

    /// Opens a clicked notification's exact record and brings the window forward (S-162). A click
    /// that launched the app is read against the service's first answer, not the empty snapshot
    /// before it, so an open request is never mistaken for closed work.
    func open(_ destination: NotificationMessage.Destination, model: MenuBarModel? = nil) async {
        if let model { menuModel = model }
        if fixture == nil, let window = menuModel?.window, window.lastRefresh == nil {
            await window.reload()
        }
        navigation.open(notification: destination, in: snapshot)
        bringForward()
    }

    /// Opens a menu line's record in the window, closed or not (S-162).
    public func open(_ link: MenuBarLink) {
        navigation.show(link.view, item: link.item)
        bringForward()
    }

    /// S-190: whether the app menu's Settings… (Command-comma) opens the main window's Settings page:
    /// on this Mac with its own service (`menuBar`), not on a remote client, whose Settings window
    /// holds its connection, nor in the notification fixture build, whose Settings window posts it.
    public func opensSettingsInWindow(menuBar: MenuBarModel?) -> Bool {
        menuBar != nil && fixture == nil
    }
    private func bringForward() {
        activation += 1
        activate()
    }

    private struct FixtureConnector: ServiceConnector {
        func connect() async throws -> any ServiceConnection { throw ServiceConnectionError.invalidated }
    }

    public func install() {
        _ = notifier
    }

    func settingsChanged(_ settings: NotificationSettings) {
        if fixture != nil { Task { await policy.updateSettings(settings) } }
    }

    var fixtureAction: (() -> Void)? {
        guard let item = fixture?.inbox.entries.first else { return nil }
        return { Task { await self.policy.submit(.inbox(item)) } }
    }
}
