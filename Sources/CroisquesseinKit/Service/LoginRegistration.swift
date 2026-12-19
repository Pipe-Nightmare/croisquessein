import Foundation
import Observation
import ServiceManagement

// S-59: the background agent starts at login and launchd brings it back after a crash.
//
// Apple's Service Management documentation, read on 2026-12-10:
// - SMAppService: https://developer.apple.com/documentation/servicemanagement/smappservice
// - `agent(plistName:)`: the list must be in the calling app's `Contents/Library/LaunchAgents`.
//   https://developer.apple.com/documentation/servicemanagement/smappservice/agent(plistname:)
// - `register()`: "the LaunchAgent is immediately bootstrapped and may begin running. In addition
//   LaunchAgents registered with this method bootstrap on each subsequent login." An already
//   registered service returns `kSMErrorAlreadyRegistered`; one the user has not approved returns
//   `kSMErrorLaunchDeniedByUser`.
//   https://developer.apple.com/documentation/servicemanagement/smappservice/register()
// - `unregister()`: a running launch agent is terminated; an unregistered one returns
//   `kSMErrorJobNotFound`.
//   https://developer.apple.com/documentation/servicemanagement/smappservice/unregister()
// - `SMAppService.Status`: `enabled`, `notRegistered`, `requiresApproval` (registered, but the user
//   must act in System Settings) and `notFound` (the framework could not find the service).
//   https://developer.apple.com/documentation/servicemanagement/smappservice/status-swift.enum
// - `openSystemSettingsLoginItems()` opens System Settings at Login Items.
//   https://developer.apple.com/documentation/servicemanagement/smappservice/opensystemsettingsloginitems()

/// What the system's login-item service reports for the agent: one case per `SMAppService.Status`.
public enum LoginItemStatus: String, CaseIterable, Codable, Sendable {
    /// Registered and allowed: launchd starts it at login and keeps it alive.
    case enabled
    /// Not registered, so it does not start at login.
    case notRegistered
    /// Registered, but waiting for the user to allow it in System Settings → Login Items.
    case requiresApproval
    /// The system has no login item for the agent. macOS also reports this for an agent this copy
    /// of the app has never registered, so it is registered like `notRegistered` (B-12).
    case notFound

    /// The status line's key in the `App` table, `Resources/App.xcstrings`.
    public var textKey: String { "serviceSettings.status.\(rawValue)" }

    /// B-12: whether turning Start at login on registers the agent. A copy of the app that never
    /// registered it reads `notFound`, not `notRegistered`; leaving that alone meant the switch
    /// read on while nothing was registered.
    public var needsRegistering: Bool { self == .notRegistered || self == .notFound }
}

/// The system's login-item service for the background agent: `SystemLoginRegistrar` in the app,
/// `FakeLoginRegistrar` in tests, so no test registers a real login item.
public protocol LoginRegistrar: Sendable {
    var status: LoginItemStatus { get }
    func register() throws
    func unregister() async throws
    func openSystemSettings()
}

/// The real registrar: `SMAppService.agent(plistName:)` over the property list the app bundles in
/// `Contents/Library/LaunchAgents/`. Only the app may use it; it acts on the user's Login Items.
public struct SystemLoginRegistrar: LoginRegistrar {
    public let propertyListName: String

    public init(propertyListName: String = ServiceIdentity.propertyListName) {
        self.propertyListName = propertyListName
    }

    private var service: SMAppService { .agent(plistName: propertyListName) }

    public var status: LoginItemStatus {
        switch service.status {
        case .enabled: .enabled
        case .notRegistered: .notRegistered
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        @unknown default: .notFound
        }
    }

    public func register() throws {
        try service.register()
    }

    public func unregister() async throws {
        try await service.unregister()
    }

    public func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

/// Settings → Background service → Start at login. On until the user turns it off, so the first
/// launch registers the agent.
public struct LoginSettings: Codable, Equatable, Sendable {
    public var startsAtLogin: Bool

    public init(startsAtLogin: Bool = true) {
        self.startsAtLogin = startsAtLogin
    }

    /// The `settings` key it is stored under.
    public static let settingKey = "service.login"

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        startsAtLogin = try container.decodeIfPresent(Bool.self, forKey: .startsAtLogin) ?? true
    }

    private enum CodingKeys: String, CodingKey {
        case startsAtLogin
    }
}

extension Store {
    /// Settings → Background service, or on until the user sets it.
    public func loginSettings() throws -> LoginSettings {
        guard let text = try setting(LoginSettings.settingKey) else { return LoginSettings() }
        return try JSONDecoder().decode(LoginSettings.self, from: Data(text.utf8))
    }

    public func setLoginSettings(_ settings: LoginSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: LoginSettings.settingKey)
    }
}

public enum LoginRegistrationError: Error, Equatable, LocalizedError {
    /// The job S-10's launcher loaded under the same label could not be removed (D-16).
    case bootOutFailed(String)

    public var errorDescription: String? {
        switch self {
        case .bootOutFailed(let reason): "the running background service could not be stopped: \(reason)"
        }
    }
}

/// Registers the background agent as a login item and keeps Settings → Background service in
/// step with what the system reports.
///
/// The setting lives in the agent's store (S-08), read and written through `client`. At each
/// launch, with the setting on and the agent not registered (or not found, B-12), it registers once;
/// any other status is left for the user, and a failure is shown, never retried. Before registering, the job
/// `AgentLauncher` loaded under the same label is booted out (D-16), since launchd holds one job
/// per label.
@MainActor @Observable
public final class LoginItemController {
    public private(set) var status: LoginItemStatus = .notRegistered
    public private(set) var startsAtLogin = true
    /// Why the last registration, unregistration or settings read failed, until the next attempt.
    public private(set) var failure: String?

    @ObservationIgnored private let registrar: (any LoginRegistrar)?
    @ObservationIgnored private let client: ServiceClient
    @ObservationIgnored private let bootOutLoadedAgent: @Sendable () async throws -> Void
    @ObservationIgnored private var lastChange: Task<Void, Never>?

    /// `registrar` is nil when this run must not touch Login Items: under another service label or
    /// store folder, so a demonstration or a scratch run never registers the user's agent.
    public init(
        registrar: (any LoginRegistrar)?, client: ServiceClient,
        bootOutLoadedAgent: @escaping @Sendable () async throws -> Void = {}
    ) {
        self.registrar = registrar
        self.client = client
        self.bootOutLoadedAgent = bootOutLoadedAgent
        status = registrar?.status ?? .notRegistered
    }

    /// Whether this run can change starting at login.
    public var isAvailable: Bool { registrar != nil }

    /// The status line's key in the `App` table.
    public var statusKey: String {
        isAvailable ? status.textKey : Self.unavailableKey
    }

    nonisolated public static let unavailableKey = "serviceSettings.status.unavailable"

    /// Whether Settings offers the button that opens System Settings → Login Items.
    public var offersSystemSettings: Bool {
        isAvailable && status == .requiresApproval
    }

    /// Once per app launch: reads the setting and, if it is on and the agent is not registered,
    /// registers it.
    public func launch() async {
        guard let registrar else { return }
        status = registrar.status
        do {
            startsAtLogin = try await client.state().loginSettings.startsAtLogin
        } catch {
            failure = Self.reason(error)
            return
        }
        if startsAtLogin, status.needsRegistering {
            await register(registrar)
        }
    }

    /// The Settings switch: takes the value at once, stores it, then registers or unregisters.
    /// Await the returned task to know all three are done.
    @discardableResult
    public func setStartsAtLogin(_ on: Bool) -> Task<Void, Never> {
        guard isAvailable else { return Task {} }
        startsAtLogin = on
        let previous = lastChange
        let task = Task { @MainActor in
            await previous?.value
            await self.apply(on)
        }
        lastChange = task
        return task
    }

    /// Reads the system's status again, e.g. after the user approved the agent in System Settings.
    public func refresh() {
        if let registrar { status = registrar.status }
    }

    public func openSystemSettings() {
        registrar?.openSystemSettings()
    }

    private func apply(_ on: Bool) async {
        guard let registrar else { return }
        failure = nil
        do {
            _ = try await client.send(.setLoginSettings(LoginSettings(startsAtLogin: on)))
        } catch {
            failure = Self.reason(error)
            refresh()
            return
        }
        let current = registrar.status
        if on, current.needsRegistering {
            await register(registrar)
        } else if !on, current == .enabled || current == .requiresApproval {
            await unregister(registrar)
        } else {
            status = current
        }
    }

    private func register(_ registrar: any LoginRegistrar) async {
        do {
            try await bootOutLoadedAgent()
            try registrar.register()
        } catch {
            failure = Self.reason(error)
        }
        status = registrar.status
        // Reconnect now, to the job the system registered or, if that failed, to one the
        // launcher loads again (D-16).
        _ = try? await client.state()
    }

    private func unregister(_ registrar: any LoginRegistrar) async {
        do {
            try await registrar.unregister()
        } catch {
            failure = Self.reason(error)
        }
        status = registrar.status
        // The system stopped the agent; the launcher loads it again for this session (D-16).
        _ = try? await client.state()
    }

    /// The words an error carries: its localized description, or this package's own text.
    static func reason(_ error: any Error) -> String {
        switch error {
        case let error as LocalizedError where error.errorDescription != nil: error.errorDescription ?? ""
        case let error as ServiceConnectionError: error.description
        default: (error as NSError).localizedDescription
        }
    }
}
