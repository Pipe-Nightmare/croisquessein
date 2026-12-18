import Foundation

/// S-155: Configuration → Execution as stored: how a worker is chosen, what it may see, how it is
/// stopped, what its exit keeps, when it resumes and when it is stopped as a runaway. Every part is
/// optional in a state file; a missing part reads as its default.
public struct ExecutionSetup: Codable, Equatable, Sendable {
    public var stop: StopSettings
    public var workerPool: WorkerPoolSettings
    public var worker: WorkerSettings
    public var environment: EnvironmentSettings
    public var capture: CaptureSettings
    public var resume: ResumeSettings
    public var runaway: RunawaySettings

    public init(
        stop: StopSettings = StopSettings(), workerPool: WorkerPoolSettings = WorkerPoolSettings(),
        worker: WorkerSettings = WorkerSettings(), environment: EnvironmentSettings = EnvironmentSettings(),
        capture: CaptureSettings = CaptureSettings(), resume: ResumeSettings = ResumeSettings(),
        runaway: RunawaySettings = RunawaySettings()
    ) {
        self.stop = stop
        self.workerPool = workerPool
        self.worker = worker
        self.environment = environment
        self.capture = capture
        self.resume = resume
        self.runaway = runaway
    }

    private enum CodingKeys: String, CodingKey {
        case stop, workerPool, worker, environment, capture, resume, runaway
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stop = try container.decodeIfPresent(StopSettings.self, forKey: .stop) ?? StopSettings()
        workerPool = try container.decodeIfPresent(WorkerPoolSettings.self, forKey: .workerPool) ?? WorkerPoolSettings()
        worker = try container.decodeIfPresent(WorkerSettings.self, forKey: .worker) ?? WorkerSettings()
        environment = try container.decodeIfPresent(EnvironmentSettings.self, forKey: .environment) ?? EnvironmentSettings()
        capture = try container.decodeIfPresent(CaptureSettings.self, forKey: .capture) ?? CaptureSettings()
        resume = try container.decodeIfPresent(ResumeSettings.self, forKey: .resume) ?? ResumeSettings()
        runaway = try container.decodeIfPresent(RunawaySettings.self, forKey: .runaway) ?? RunawaySettings()
    }
}

/// S-155: Configuration → Landing as stored: how an outcome is recognised and a pull request
/// followed (one `OutcomeSettings`, shared by both editors), where each merge queue publishes its
/// status, and how held results are batched.
public struct LandingSetup: Codable, Equatable, Sendable {
    public var outcomes: OutcomeSettings
    public var mergeQueues: MergeQueueState
    public var held: HeldSettings

    public init(
        outcomes: OutcomeSettings = OutcomeSettings(), mergeQueues: MergeQueueState = MergeQueueState(),
        held: HeldSettings = HeldSettings()
    ) {
        self.outcomes = outcomes
        self.mergeQueues = mergeQueues
        self.held = held
    }

    private enum CodingKeys: String, CodingKey {
        case outcomes, mergeQueues, held
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        outcomes = try container.decodeIfPresent(OutcomeSettings.self, forKey: .outcomes) ?? OutcomeSettings()
        mergeQueues = try container.decodeIfPresent(MergeQueueState.self, forKey: .mergeQueues) ?? MergeQueueState()
        held = try container.decodeIfPresent(HeldSettings.self, forKey: .held) ?? HeldSettings()
    }
}

/// S-155: Configuration → Integrations as stored: the remote build queue command and the
/// improvement filing settings.
public struct IntegrationSetup: Codable, Equatable, Sendable {
    public var remoteCI: RemoteCISettings
    public var improvements: ImprovementSettings

    public init(remoteCI: RemoteCISettings = RemoteCISettings(), improvements: ImprovementSettings = ImprovementSettings()) {
        self.remoteCI = remoteCI
        self.improvements = improvements
    }

    private enum CodingKeys: String, CodingKey {
        case remoteCI, improvements
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        remoteCI = try container.decodeIfPresent(RemoteCISettings.self, forKey: .remoteCI) ?? RemoteCISettings()
        improvements = try container.decodeIfPresent(ImprovementSettings.self, forKey: .improvements)
            ?? ImprovementSettings()
    }
}

extension ConfigSetup {
    /// S-155: the execution, landing and integration groups of `state`, as the service stored them.
    public mutating func takeRunGroups(from state: ServiceState) {
        execution = ExecutionSetup(
            stop: state.stopSettings, workerPool: state.workerPoolSettings ?? WorkerPoolSettings(),
            worker: state.workerSettings ?? WorkerSettings(), environment: state.environmentSettings,
            capture: state.captureSettings, resume: state.resumeSettings, runaway: state.runawaySettings)
        landing = LandingSetup(
            outcomes: state.outcomeSettings, mergeQueues: state.mergeQueues ?? MergeQueueState(), held: state.heldSettings)
        integrations = IntegrationSetup(remoteCI: state.remoteCISettings, improvements: state.improvementSettings)
    }
}
