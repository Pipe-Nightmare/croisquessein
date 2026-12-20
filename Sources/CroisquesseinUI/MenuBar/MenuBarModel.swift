import CroisquesseinKit
import Foundation
import Observation

/// Whether the app reaches the background agent's run service (D-06), as the menu shows it.
public enum ServiceStatus: Equatable, Sendable {
    /// No answer yet.
    case connecting
    /// The service answered; this is the engine that did.
    case running(EngineIdentity)
    /// The service could not be reached or started, with the reason.
    case unavailable(String)
}

/// The menu bar item's live state, read from the run service in the background agent: the app
/// holds no engine state, only a client (D-06). A store the agent cannot open is kept as a
/// visible status, never hidden. It also holds the user settings Settings and Configuration edit
/// (S-155: Execution, Landing and Integrations through `RunSettingsEditor`), and each CLI's status
/// under the current search path.
@MainActor @Observable
public final class MenuBarModel {
    public private(set) var state = AccountsState()
    public private(set) var service: ServiceStatus = .connecting
    /// Each provider's CLI, `.checking` until `locateCLIs()` has looked.
    public private(set) var clis: [CLIEntry] = CLIEntry.checking
    /// The CLI search path as typed in Settings, colons and all.
    public private(set) var cliSearchPathText: String
    public private(set) var configSettings = ConfigSettings()
    public private(set) var workSourceSettings = WorkSourceSettings()
    public private(set) var worktreeSettings = WorktreeSettings()
    public private(set) var remoteCISettings = RemoteCISettings()
    /// Account rules (S-28), edited in Accounts → Rules since S-153.
    public private(set) var accountRules = AccountRules()
    /// Each tool's canary, as the service last reported it (S-13).
    public private(set) var config = ConfigState()
    /// Settings → Runs (S-18).
    public private(set) var stopSettings = StopSettings()
    /// Settings → Environment (S-25).
    public private(set) var environmentSettings = EnvironmentSettings()
    /// Settings → Runs, what a session's exit keeps (S-21).
    public private(set) var captureSettings = CaptureSettings()
    /// Settings → Prompts (S-34).
    public private(set) var promptSettings = PromptSettings()
    /// Settings → Runs, how an outcome is read (S-41).
    public private(set) var outcomeSettings = OutcomeSettings()
    public private(set) var mergeQueues = MergeQueueState()
    public private(set) var mergeQueueRefusal: String?
    /// Account order (S-37), edited in Accounts → Rules since S-153.
    public private(set) var accountOrder = AccountOrder.standard
    /// Settings → Runs, when a stopped item resumes (S-50).
    public private(set) var resumeSettings = ResumeSettings()
    public private(set) var workerPoolSettings = WorkerPoolSettings()
    public private(set) var workerSettings = WorkerSettings()
    public private(set) var heldSettings = HeldSettings()
    /// Where each account's usage figures are read from (S-78), edited in Accounts → Rules since S-153.
    public private(set) var usageSettings = UsageSettings()
    /// Settings → Runaway detection, with each account's limits as last read (S-81).
    public private(set) var runawaySettings = RunawaySettings()
    /// Why the runaway settings as typed were not stored; empty once a value in range is stored.
    public private(set) var runawayRefusals: [RunawaySettingsRefusal] = []
    /// Settings → Checkouts (S-80): the rows the service last stored, then each repository the live snapshot's queue
    /// names with none. The queue side follows the snapshot the Board shows, not the settings read at launch, so a
    /// queue that answers after launch lists its repositories here without a relaunch (B-11).
    public var checkouts: [Checkout] {
        CheckoutSettings(checkouts: storedCheckouts).rows(queue: window.snapshot.queue.items.map(\.repository))
    }
    /// The rows with a folder from the service's last answer; the queue-only rows are rebuilt from the snapshot.
    private var storedCheckouts: [Checkout] = []
    /// Why the service refused the folder last given for each repository, until one is stored (S-80).
    public private(set) var checkoutRefusals: [String: String] = [:]
    public private(set) var improvementSettings = ImprovementSettings()
    /// Settings → Notifications: quiet hours and morning summary time (S-90).
    public private(set) var notificationSettings = NotificationSettings()
    /// Settings → Background service: starting the agent at login (S-59).
    public let login: LoginItemController
    /// The main window's live snapshot, read through the same client (S-77).
    public let window: MainWindowModel
    public let runControl: RunControlModel

    /// Each account's usage windows as the agent's ledger last read them (S-78), for the menu's
    /// at-a-glance lines: the window's live snapshot, read again by `reload()`.
    public var ledger: LedgerState { window.snapshot.ledger }
    public var sessions: SessionsState { window.snapshot.sessions }

    public var iconState: MenuBarIconState {
        MenuBarIconState(config: config, ledger: ledger, sessions: sessions, inbox: window.snapshot.inbox)
    }

    @ObservationIgnored private let client: ServiceClient
    var serviceClient: ServiceClient { client }
    @ObservationIgnored private let locator: CLILocator
    @ObservationIgnored private var lastWrite: Task<Void, Never>?
    @ObservationIgnored private var locating: Task<Void, Never>?
    @ObservationIgnored private var locateGeneration = 0

    /// Talks to the run service through `client`. Accounts and settings arrive once `reload()`
    /// has read them. `defaultCLISearchPath` applies until then; tests pass an empty one, so a
    /// test that never sets a path cannot reach a real CLI. `login` defaults to a controller that
    /// cannot register, so a test never touches Login Items.
    public init(
        client: ServiceClient, locator: CLILocator = CLILocator(), defaultCLISearchPath: CLISearchPath = .standard,
        login: LoginItemController? = nil
    ) {
        self.client = client
        self.login = login ?? LoginItemController(registrar: nil, client: client)
        let runControl = RunControlModel(client: client)
        self.runControl = runControl
        window = MainWindowModel(client: client, runControl: runControl)
        self.locator = locator
        cliSearchPathText = defaultCLISearchPath.text
        // S-154: Configuration edits the tools and project sources in the window; the menu's
        // copies and the CLIs it found follow each stored change.
        window.setupChanged = { [weak self] in await self?.setupChanged() }
        // S-155: Configuration edits execution, landing and integrations through the same setters
        // and validations Settings used.
        window.runSettings = self
    }

    /// Reads the settings again after Configuration stored a change, then looks for the CLIs.
    func setupChanged() async {
        do {
            apply(try await client.state(), settings: true)
        } catch {
            service = .unavailable(String(describing: error))
            return
        }
        await locateCLIs()
    }

    /// For the app's launch: connects to the background agent, loading it from the app bundle's
    /// launchd property list if it is not running, then reads its state and looks for each CLI.
    /// `-CroisquesseinStoreFolder` and `-CroisquesseinServiceLabel` pass through to the agent. With
    /// neither given, it then registers the agent to start at login if Settings says so (S-59);
    /// with either, it never touches Login Items.
    public static func launch(
        appBundle: URL = Bundle.main.bundleURL, defaults: UserDefaults = .standard
    ) -> MenuBarModel {
        let label = ServiceIdentity.label(defaults: defaults)
        let moved = defaults.string(forKey: Store.folderOverrideKey) != nil
        let storeFolder = moved ? Store.folder(defaults: defaults) : nil
        let launcher = AgentLauncher(label: label, appBundle: appBundle, storeFolder: storeFolder)
        let client = ServiceClient(connector: XPCServiceConnector(machServiceName: label, launcher: launcher))
        let isolated = isolatedService(defaults: defaults)
        let ownAgent = isolated == nil
        let login = LoginItemController(
            registrar: ownAgent ? SystemLoginRegistrar() : nil, client: client,
            bootOutLoadedAgent: { try await launcher.bootOut() })
        let model = MenuBarModel(client: client, login: login)
        model.window.isolatedService = isolated
        Task {
            await model.reload()
            await login.launch()
            await model.locateCLIs()
        }
        Task { await model.window.watch() }
        return model
    }

    /// S-187: the agent's label when a launch argument isolates this app from the user's own agent
    /// or store, so its window can say which agent it reads; nil for the user's own.
    public nonisolated static func isolatedService(defaults: UserDefaults) -> String? {
        let label = ServiceIdentity.label(defaults: defaults)
        let moved = defaults.string(forKey: Store.folderOverrideKey) != nil
        return label == ServiceIdentity.label && !moved ? nil : label
    }
    /// Reads the service's accounts and settings, and the live snapshot the menu's usage lines
    /// come from (S-78).
    public func reload() async {
        do {
            apply(try await client.state(), settings: true)
        } catch {
            service = .unavailable(String(describing: error))
            return
        }
        await window.reload()
    }

    public func setPaused(_ paused: Bool, for provider: Provider) async {
        do {
            apply(try await client.send(.setPaused(provider, paused: paused)), settings: false)
        } catch {
            service = .unavailable(String(describing: error))
        }
    }

    /// Takes the service's answer. Settings are taken only on a read, so a write never replaces
    /// what the user is still typing.
    private func apply(_ answer: ServiceState, settings: Bool) {
        state = answer.accounts
        config = answer.config
        service = .running(answer.engine)
        if let mergeQueues = answer.mergeQueues { self.mergeQueues = mergeQueues }
        if settings {
            cliSearchPathText = answer.cliSearchPath.text
            configSettings = answer.configSettings
            workSourceSettings = answer.workSourceSettings
            worktreeSettings = answer.worktreeSettings
            stopSettings = answer.stopSettings
            environmentSettings = answer.environmentSettings
            remoteCISettings = answer.remoteCISettings
            accountRules = answer.accountRules
            captureSettings = answer.captureSettings
            promptSettings = answer.promptSettings
            outcomeSettings = answer.outcomeSettings
            accountOrder = answer.accountOrder
            resumeSettings = answer.resumeSettings
            workerPoolSettings = answer.workerPoolSettings ?? WorkerPoolSettings()
            workerSettings = answer.workerSettings ?? WorkerSettings()
            heldSettings = answer.heldSettings
            usageSettings = answer.usageSettings
            runawaySettings = answer.runawaySettings
            runawayRefusals = []
            storedCheckouts = answer.checkouts.filter(\.isSet)
            improvementSettings = answer.improvementSettings
            if let notificationSettings = answer.notificationSettings {
                self.notificationSettings = notificationSettings
                window.morningSummaryMinute = notificationSettings.morningSummaryMinute
            }
        }
    }

    /// Looks for each CLI in the current search path. A newer call supersedes one in flight.
    public func locateCLIs() async {
        locateGeneration += 1
        let generation = locateGeneration
        let path = CLISearchPath(text: cliSearchPathText)
        let locator = locator
        locating?.cancel()
        let task = Task { @MainActor in
            let found = await locator.locateAll(in: path)
            guard generation == self.locateGeneration, !Task.isCancelled else { return }
            self.clis = found
            self.window.discovered(found) // S-154: Configuration shows them beside the search path
        }
        locating = task
        await task.value
    }

    /// Takes the search path as typed, at once, then stores it and looks for the CLIs again.
    /// Await the returned task to know both are done.
    @discardableResult
    public func setCLISearchPath(_ text: String) -> Task<Void, Never> {
        cliSearchPathText = text
        let path = CLISearchPath(text: text)
        return write(.setCLISearchPath(path)) { await self.locateCLIs() }
    }

    /// Takes Settings → Config source at once, then stores it.
    @discardableResult
    public func setConfigSettings(_ settings: ConfigSettings) -> Task<Void, Never> {
        configSettings = settings
        return write(.setConfigSettings(settings)) {}
    }

    /// Takes Settings → Work source at once, then stores it.
    @discardableResult
    public func setWorkSourceSettings(_ settings: WorkSourceSettings) -> Task<Void, Never> {
        workSourceSettings = settings
        return write(.setWorkSourceSettings(settings)) {}
    }

    /// Takes Settings → Worktrees at once, then stores it.
    @discardableResult
    public func setWorktreeSettings(_ settings: WorktreeSettings) -> Task<Void, Never> {
        worktreeSettings = settings
        return write(.setWorktreeSettings(settings)) {}
    }

    /// Takes Settings → Runs at once, then stores it.
    @discardableResult
    public func setStopSettings(_ settings: StopSettings) -> Task<Void, Never> {
        stopSettings = settings
        return write(.setStopSettings(settings)) {}
    }

    /// Takes Settings → Environment at once, then stores it.
    @discardableResult
    public func setEnvironmentSettings(_ settings: EnvironmentSettings) -> Task<Void, Never> {
        environmentSettings = settings
        return write(.setEnvironmentSettings(settings)) {}
    }

    /// Takes Settings → Remote CI at once, then stores it (S-69).
    @discardableResult
    public func setRemoteCISettings(_ settings: RemoteCISettings) -> Task<Void, Never> {
        remoteCISettings = settings
        return write(.setRemoteCISettings(settings)) {}
    }

    /// Takes the account rules at once and sends only the accounts edited here. S-153: the window's
    /// snapshot is read again after each, so Accounts → Rules and every card show the stored rule.
    @discardableResult
    public func setAccountRules(_ rules: AccountRules) -> Task<Void, Never> {
        let changed = Provider.allCases.filter { accountRules[$0] != rules[$0] }
        accountRules = rules
        for provider in changed {
            _ = write(.setAccountRule(provider, rule: rules[provider], limits: nil)) { await self.window.reload() }
        }
        return lastWrite ?? Task {}
    }

    /// Takes Settings → Runs' capture settings at once, then stores them (S-21).
    @discardableResult
    public func setCaptureSettings(_ settings: CaptureSettings) -> Task<Void, Never> {
        captureSettings = settings
        return write(.setCaptureSettings(settings)) {}
    }

    /// Takes Settings → Prompts at once, then stores it (S-34).
    @discardableResult
    public func setPromptSettings(_ settings: PromptSettings) -> Task<Void, Never> {
        promptSettings = settings
        return write(.setPromptSettings(settings)) {}
    }

    /// Takes Settings → Runs' outcome settings at once, then stores them (S-41).
    @discardableResult
    public func setOutcomeSettings(_ settings: OutcomeSettings) -> Task<Void, Never> {
        outcomeSettings = settings
        return write(.setOutcomeSettings(settings)) {}
    }

    /// Takes the account order at once, then stores it (S-37) and reads the window's snapshot
    /// again, so Accounts → Rules shows it (S-153).
    @discardableResult
    public func setAccountOrder(_ order: AccountOrder) -> Task<Void, Never> {
        accountOrder = order
        return write(.setAccountOrder(order)) { await self.window.reload() }
    }

    /// Requests a third worker across accounts.
    public func setWorkerPoolSettings(_ settings: WorkerPoolSettings) -> Task<Void, Never> {
        workerPoolSettings = settings
        return write(.setWorkerPoolSettings(settings)) {}
    }

    public func setWorkerSettings(_ settings: WorkerSettings) -> Task<Void, Never> {
        workerSettings = settings
        return write(.setWorkerSettings(settings)) {}
    }

    /// Takes Settings → Runs' resume settings at once, then stores them (S-50).
    @discardableResult
    public func setResumeSettings(_ settings: ResumeSettings) -> Task<Void, Never> {
        resumeSettings = settings
        return write(.setResumeSettings(settings)) {}
    }

    /// Saves the complete validated list in one service write and keeps the service's read results.
    @discardableResult
    public func setMergeQueueSettings(_ settings: MergeQueueSettings) -> Task<Void, Never> {
        let previous = lastWrite
        let task = Task { @MainActor in
            await previous?.value
            do {
                let answer = try await client.send(.setMergeQueueSettings(settings))
                apply(answer, settings: false)
                if case .open = answer.accounts.store {
                    mergeQueueRefusal = nil
                } else {
                    mergeQueueRefusal = String(describing: answer.accounts.store)
                }
            } catch ServiceConnectionError.refused(let reason) {
                mergeQueueRefusal = reason
            } catch {
                mergeQueueRefusal = String(describing: error)
                service = .unavailable(String(describing: error))
            }
        }
        lastWrite = task
        return task
    }

    /// Takes Settings → Held results at once, then stores them (S-73).
    @discardableResult
    public func setHeldSettings(_ settings: HeldSettings) -> Task<Void, Never> {
        heldSettings = settings
        return write(.setHeldSettings(settings)) {}
    }

    /// Takes the usage sources at once, then stores them (S-78) and reads the window's snapshot
    /// again, so Accounts → Rules shows them (S-153).
    @discardableResult
    public func setUsageSettings(_ settings: UsageSettings) -> Task<Void, Never> {
        usageSettings = settings
        return write(.setUsageSettings(settings)) { await self.window.reload() }
    }

    /// Takes Settings → Runaway detection at once, then stores it (S-81). A value out of range is
    /// kept as typed, with the reasons in `runawayRefusals`, and not sent. The service ignores the
    /// account limits it carries, so each account card keeps what it set.
    @discardableResult
    public func setRunawaySettings(_ settings: RunawaySettings) -> Task<Void, Never> {
        runawaySettings = settings
        runawayRefusals = settings.refusals
        guard runawayRefusals.isEmpty else { return Task {} }
        return write(.setRunawaySettings(settings)) {}
    }

    /// Stores `folder` as `repository`'s checkout, or removes it when empty (S-80). The folder is sent once, when
    /// the user finishes typing it, since the service checks it: a refusal is kept in `checkoutRefusals`, never
    /// read as the service being unavailable, and the rows are taken from the answer so a warning shows.
    @discardableResult
    public func setCheckout(repository: String, folder: String) -> Task<Void, Never> {
        let previous = lastWrite
        let client = client
        let task = Task { @MainActor in
            await previous?.value
            do {
                let answer = try await client.send(.setCheckout(repository: repository, folder: folder))
                self.apply(answer, settings: false)
                self.storedCheckouts = answer.checkouts.filter(\.isSet)
                self.checkoutRefusals[repository] = nil
            } catch ServiceConnectionError.refused(let reason) {
                self.checkoutRefusals[repository] = reason
            } catch {
                self.service = .unavailable(String(describing: error))
            }
        }
        lastWrite = task
        return task
    }

    /// Takes Settings → Improvements at once, then stores them (S-60).
    @discardableResult
    public func setImprovementSettings(_ settings: ImprovementSettings) -> Task<Void, Never> {
        improvementSettings = settings
        return write(.setImprovementSettings(settings)) {}
    }

    /// Takes Settings → Notifications at once, then stores them in the agent (S-90).
    @discardableResult
    public func setNotificationSettings(_ settings: NotificationSettings) -> Task<Void, Never> {
        notificationSettings = settings
        // Overview's summary follows the time at once (S-161).
        window.morningSummaryMinute = settings.morningSummaryMinute
        return write(.setNotificationSettings(settings)) {}
    }

    /// Sends `request` after every earlier write, so writes land in the order made.
    private func write(
        _ request: ServiceRequest, then: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        let previous = lastWrite
        let client = client
        let task = Task { @MainActor in
            await previous?.value
            do {
                self.apply(try await client.send(request), settings: false)
            } catch {
                self.service = .unavailable(String(describing: error))
            }
            await then()
        }
        lastWrite = task
        return task
    }
}

/// S-155: Configuration's Execution, Landing and Integrations edit through the menu model's setters.
extension MenuBarModel: RunSettingsEditor {}
