import AppKit
import CroisquesseinKit
import Observation

/// Keeps the notification center's weak delegate alive and routes a click to the app window.
@MainActor @Observable
public final class NotificationAppIntegration {
    public let navigation = Navigation()
    public private(set) var activation = 0
    public let fixture: CroisquesseinSnapshot?
    @ObservationIgnored private(set) lazy var notifier = UserNotifier { [weak self] destination in
        guard let self else { return }
        self.navigation.show(destination.view, item: destination.item)
        self.activation += 1
        NSApplication.shared.activate()
    }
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
