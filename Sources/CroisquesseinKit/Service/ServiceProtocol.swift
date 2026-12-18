import Foundation

/// The background agent's names (D-06): its launchd label, which is also the Mach service the
/// app connects to, its executable and its property list inside the app bundle.
public enum ServiceIdentity {
    /// The launchd label and Mach service name, named for the app's bundle identifier.
    public static let label = "com.pipe-nightmare.croisquessein.agent"
    /// The launch argument (`-CroisquesseinServiceLabel <label>`) that gives the agent another
    /// label, so a demonstration or a check never meets the user's own agent. Read from the
    /// argument domain only, so it never persists.
    public static let labelOverrideKey = "CroisquesseinServiceLabel"
    /// The agent's executable, in the app's `Contents/MacOS/`.
    public static let executableName = "CroisquesseinAgent"
    /// The agent's launchd property list, in the app's `Contents/Library/LaunchAgents/`.
    public static let propertyListName = "\(label).plist"

    /// `label`, unless `defaults` names another.
    public static func label(defaults: UserDefaults = .standard) -> String {
        if let value = defaults.string(forKey: labelOverrideKey), !value.isEmpty { return value }
        return label
    }
}

/// One request from a client to the run service. Most can be retried on reconnect. The
/// service client sends a render once because it rotates the canary, and the store rate-limits
/// repeated canary requests.
public enum ServiceRequest: Codable, Equatable, Sendable {
    /// Read the service's state.
    case state
    case setPaused(Provider, paused: Bool)
    /// An account's usage rule, and its session limits when saved from the card.
    case setAccountRule(Provider, rule: AccountRule, limits: SessionLimits?)
    /// Ask only this tool for its canary, subject to the same cooldown as Config.
    case runCanary(Provider)
    case setCLISearchPath(CLISearchPath)
    case setConfigSettings(ConfigSettings)
    /// Render both tools' config from the stored source.
    case renderConfig
    /// Ask both tools for their canary, subject to the stored rate limit.
    case runCanaries
    case setWorkSourceSettings(WorkSourceSettings)
    /// Settings → Background service → Start at login (S-59).
    case setLoginSettings(LoginSettings)
    /// Settings → Worktrees (S-19).
    case setWorktreeSettings(WorktreeSettings)
    /// Settings → Runs: the grace period and verification-stop command (S-18).
    case setStopSettings(StopSettings)
    /// Settings → Environment: the variable names and paths added to each adapter's allowlist (S-25).
    case setEnvironmentSettings(EnvironmentSettings)
    /// Settings → Remote CI (S-69).
    case setRemoteCISettings(RemoteCISettings)
    /// Settings → Account rules: each account's reserve and weekly pacing (S-28).
    case setAccountRules(AccountRules)
    /// Settings → Runs: the runs folder, tail length and test command patterns (S-21).
    case setCaptureSettings(CaptureSettings)
    /// Settings → Prompts: the prompt template for each class (S-34).
    case setPromptSettings(PromptSettings)
    /// Settings → Runs: the outcome patterns (S-41).
    case setOutcomeSettings(OutcomeSettings)
    /// Replaces the list atomically. Malformed and duplicate rows are refused (S-95).
    case setMergeQueueSettings(MergeQueueSettings)
    /// Settings → Account order: each account's place in the cost order (S-37).
    case setAccountOrder(AccountOrder)
    /// Settings → Runs: the resume wait limit and hand-off limit (S-50).
    case setResumeSettings(ResumeSettings)
    /// Settings → Runs: an explicit third-worker request (S-46).
    case setWorkerPoolSettings(WorkerPoolSettings)
    case setWorkerSettings(WorkerSettings)
    /// Settings → Held results: the brief's held instruction and the tracker patterns (S-73).
    case setHeldSettings(HeldSettings)
    /// Settings → Usage: Claude Code's status file and Codex's sessions folder (S-78).
    case setUsageSettings(UsageSettings)
    /// Settings → Improvements: the factor a figure must exceed its median by to be flagged (S-60).
    case setImprovementSettings(ImprovementSettings)
    /// Settings → Runaway detection: the lease status command and the three thresholds (S-81).
    /// Each account's limits in it are ignored and kept as stored; a value out of range is refused.
    case setRunawaySettings(RunawaySettings)
    /// Read what the window shows, answered with `.snapshot` (S-77).
    case snapshot
    /// Settings → Checkouts: `repository`'s main checkout (S-80). An empty folder removes the row; a folder that
    /// is no main checkout is answered `.refused` with the reason and not stored.
    case setCheckout(repository: String, folder: String)
    /// Applies one board action. A reconnect repeats the same ID and receives its first answer.
    case work(WorkAction, requestID: UUID)
    /// Stop the session now on this account. A reconnect reuses the first answer.
    case stopSession(item: String, provider: Provider, requestID: UUID)
    /// Stop cleanly the one execution a Sessions read showed (S-149), by its identity: a replacement
    /// session of the same item has another, so a stale row never stops it. A reconnect reuses the
    /// first answer.
    case stopExecution(String, requestID: UUID)
    /// Start, schedule or stop work owned by the background agent.
    case runControl(HostedRunAction, requestID: UUID)
    /// Answer the current attended run's open gate or digest (S-88). Names the run and checkpoint
    /// number so a stale answer is refused rather than applied to a later gate.
    case answerCheckpoint(run: String, number: Int, answer: RunCheckpoint.Answer, requestID: UUID)
    /// Act on one inbox entry (S-88). Carries `InboxAction` directly so candidate actions need no
    /// request of their own. A reconnect with the same ID reuses its first answer.
    case inboxAction(InboxAction, entryID: String, requestID: UUID)
    /// Mark an accepted improvement as landed by hand (S-91). A reconnect reuses the first answer.
    case markImprovementLanded(fingerprint: String, requestID: UUID)
    /// Settings → Notifications: quiet hours and morning summary time (S-90).
    case setNotificationSettings(NotificationSettings)
    /// Read pending, due and posted notifications from the agent's durable outbox (S-90).
    case notifications
    /// Confirm that the app's notifier posted these notification IDs (S-90, D-60).
    case markNotificationsPosted([String])
    /// Judge `run`'s logged decisions again from their recorded inputs under `settings` (S-151), with
    /// the developer command's engine. Reads the decision log only: nothing is stored, no setting
    /// changes and no work starts, so a reconnect may send it again.
    case replay(run: String, settings: ReplaySettings)
}

/// Which engine answered: one per agent process, so two clients that read the same `id` share
/// one engine, and a client that reconnects can tell it reached the same one.
public struct EngineIdentity: Codable, Equatable, Sendable {
    public var id: UUID
    public var processID: Int32
    public var startedAt: Date

    public init(id: UUID = UUID(), processID: Int32, startedAt: Date) {
        self.id = id
        self.processID = processID
        self.startedAt = startedAt
    }
}

/// The stored merge queues and the agent's current read of each publication.
public struct MergeQueueState: Codable, Equatable, Sendable {
    public var settings: MergeQueueSettings
    public var issues: [String: QueueStatusIssue]

    public init(settings: MergeQueueSettings = MergeQueueSettings(), issues: [String: QueueStatusIssue] = [:]) {
        self.settings = settings
        self.issues = issues
    }
}

/// Everything the run service holds that a client shows.
public struct ServiceState: Codable, Equatable, Sendable {
    public var engine: EngineIdentity
    /// How many heartbeats the service has counted, and when it last did: it keeps counting
    /// with no client connected.
    public var heartbeats: Int
    public var lastHeartbeat: Date
    public var accounts: AccountsState
    public var cliSearchPath: CLISearchPath
    public var configSettings: ConfigSettings
    public var workSourceSettings: WorkSourceSettings
    /// Settings → Background service (S-59).
    public var loginSettings: LoginSettings
    /// Settings → Worktrees (S-19).
    public var worktreeSettings: WorktreeSettings
    /// Each tool's canary, from the store (S-13).
    public var config: ConfigState
    /// Settings → Runs (S-18).
    public var stopSettings: StopSettings
    /// Settings → Environment (S-25).
    public var environmentSettings: EnvironmentSettings
    /// Settings → Remote CI (S-69).
    public var remoteCISettings: RemoteCISettings
    /// Settings → Account rules (S-28).
    public var accountRules: AccountRules
    /// Settings → Runs, what a session's exit keeps (S-21).
    public var captureSettings: CaptureSettings
    /// Settings → Prompts (S-34).
    public var promptSettings: PromptSettings
    /// Settings → Runs, how an outcome is read (S-41).
    public var outcomeSettings: OutcomeSettings
    /// Absent in state from an older service.
    public var mergeQueues: MergeQueueState?
    /// Settings → Account order (S-37).
    public var accountOrder: AccountOrder
    /// Settings → Runs, when a stopped item resumes (S-50).
    public var resumeSettings: ResumeSettings
    /// Absent in state from an older service.
    public var workerPoolSettings: WorkerPoolSettings?
    public var workerSettings: WorkerSettings?
    /// Settings → Held results (S-73).
    public var heldSettings: HeldSettings
    /// Settings → Usage (S-78).
    public var usageSettings: UsageSettings
    /// Settings → Runaway detection, with each account's limits as stored (S-81).
    public var runawaySettings: RunawaySettings
    /// Settings → Checkouts (S-80): every stored row, then each repository the live queue names with none.
    public var checkouts: [Checkout]
    /// Settings → Improvements (S-60).
    public var improvementSettings: ImprovementSettings
    /// Absent in older agents and when the store is unavailable.
    public var hostedRun: HostedRunState?
    /// Settings → Notifications (S-90). Absent in older agents.
    public var notificationSettings: NotificationSettings?

    public init(
        engine: EngineIdentity, heartbeats: Int, lastHeartbeat: Date, accounts: AccountsState,
        cliSearchPath: CLISearchPath, configSettings: ConfigSettings, workSourceSettings: WorkSourceSettings,
        loginSettings: LoginSettings = LoginSettings(), worktreeSettings: WorktreeSettings = WorktreeSettings(),
        config: ConfigState = ConfigState(), stopSettings: StopSettings = StopSettings(),
        environmentSettings: EnvironmentSettings = EnvironmentSettings(),
        remoteCISettings: RemoteCISettings = RemoteCISettings(), accountRules: AccountRules = AccountRules(),
        captureSettings: CaptureSettings = CaptureSettings(), promptSettings: PromptSettings = PromptSettings(),
        outcomeSettings: OutcomeSettings = OutcomeSettings(), mergeQueues: MergeQueueState? = nil,
        accountOrder: AccountOrder = .standard,
        resumeSettings: ResumeSettings = ResumeSettings(), workerPoolSettings: WorkerPoolSettings? = nil,
        workerSettings: WorkerSettings? = nil,
        heldSettings: HeldSettings = HeldSettings(), usageSettings: UsageSettings = UsageSettings(),
        runawaySettings: RunawaySettings = RunawaySettings(), checkouts: [Checkout] = [],
        improvementSettings: ImprovementSettings = ImprovementSettings(), hostedRun: HostedRunState? = nil,
        notificationSettings: NotificationSettings? = nil
    ) {
        self.engine = engine
        self.heartbeats = heartbeats
        self.lastHeartbeat = lastHeartbeat
        self.accounts = accounts
        self.cliSearchPath = cliSearchPath
        self.configSettings = configSettings
        self.workSourceSettings = workSourceSettings
        self.loginSettings = loginSettings
        self.worktreeSettings = worktreeSettings
        self.config = config
        self.stopSettings = stopSettings
        self.environmentSettings = environmentSettings
        self.remoteCISettings = remoteCISettings
        self.accountRules = accountRules
        self.captureSettings = captureSettings
        self.promptSettings = promptSettings
        self.outcomeSettings = outcomeSettings
        self.mergeQueues = mergeQueues
        self.accountOrder = accountOrder
        self.resumeSettings = resumeSettings
        self.workerPoolSettings = workerPoolSettings
        self.workerSettings = workerSettings
        self.heldSettings = heldSettings
        self.usageSettings = usageSettings
        self.runawaySettings = runawaySettings
        self.checkouts = checkouts
        self.improvementSettings = improvementSettings
        self.hostedRun = hostedRun
        self.notificationSettings = notificationSettings
    }
}

/// The service's answer to one request.
public enum ServiceResponse: Codable, Equatable, Sendable {
    /// The state after the request was applied.
    case state(ServiceState)
    /// What the window shows, the answer to `.snapshot` (S-77).
    case snapshot(CroisquesseinSnapshot)
    case work(WorkAnswer)
    /// The result of one inbox action (S-88).
    case inboxAction(InboxActionAnswer)
    /// Whether an accepted improvement was marked landed (S-91).
    case markImprovementLanded(Bool)
    /// The agent's pending, due and posted notifications (S-90).
    case notifications(NotificationsState)
    /// A run's decisions judged again, the answer to `.replay` (S-151).
    case replay(ReplayReport)
    /// The request could not be read, e.g. from a client of another version.
    case refused(String)
}

/// How requests and responses travel: JSON, the same in-process and over XPC. Dates keep
/// Foundation's default encoding, which round-trips exactly.
public enum ServiceWire {
    public static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    public static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        try JSONDecoder().decode(type, from: data)
    }
}

/// The XPC interface: one method carrying an encoded `ServiceRequest` and answering with an
/// encoded `ServiceResponse`, so the messages stay `Codable` value types.
@objc public protocol ServiceXPCProtocol {
    func handle(_ request: Data, reply: @escaping @Sendable (Data) -> Void)
}
