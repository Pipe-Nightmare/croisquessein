import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

/// S-10: the app's client reaches one engine, and comes back to it after losing its connection.
@Suite struct ServiceClientTests {
    static let requests: [ServiceRequest] = [
        .state,
        .setPaused(.codex, paused: true),
        .setPaused(.claudeCode, paused: false),
        .setCLISearchPath(CLISearchPath(folders: ["/opt/homebrew/bin", "~/.local/bin"])),
        .setCLISearchPath(CLISearchPath(folders: [])),
        .setConfigSettings(ConfigSettings(sourceFolder: "~/config", codexOverrideFile: "CODEX.md")),
        .renderConfig,
        .runCanaries,
        .setWorkSourceSettings(WorkSourceSettings(queueCommand: "backlog queue", decisionsCommand: "backlog owed")),
        .setLoginSettings(LoginSettings(startsAtLogin: false)),
        .setWorktreeSettings(WorktreeSettings(root: "~/Worktrees")),
        .setStopSettings(StopSettings(gracePeriod: 4.5, verificationStopCommand: "verify-app.sh --stop --repo {worktree}")),
        .setEnvironmentSettings(EnvironmentSettings(claudeCodeVariables: "GH_HOST", codexPaths: "~/scripts")),
        .setRemoteCISettings(RemoteCISettings(command: "ci-queue --account example", intervalMinutes: 5)),
        .setAccountRules(AccountRules(codex: AccountRule(reservePercent: 70, weeklyPacing: false))),
        .setCaptureSettings(CaptureSettings(runsFolder: "~/Runs", tailLines: 40, testCommands: "swift test")),
        .setPromptSettings(PromptSettings(templates: [.slice: "Run /do-slice {id}.", .chore: "Run /fix-issue {id}."])),
        .setOutcomeSettings(OutcomeSettings(landed: "Result: merged")),
        .setMergeQueueSettings(MergeQueueSettings(rows: [
            .init(repository: "example/alpha", key: "alpha", home: "/nonexistent/croisquessein-s95-lockkeeper"),
        ])),
        .setAccountOrder(AccountOrder(places: [.claudeCode: 1, .codex: 1])),
        .setResumeSettings(ResumeSettings(waitLimitMinutes: 90, handoffLimit: 5)),
        .setWorkerPoolSettings(WorkerPoolSettings(allowThirdWorker: true)),
        .setWorkerSettings(WorkerSettings()),
        .setHeldSettings(HeldSettings(instruction: "", trackerPatterns: "ISSUES.md\nbacklog/*")),
        .setUsageSettings(UsageSettings(claudeStatusFile: "~/status.json", codexSessions: "")),
        .setImprovementSettings(ImprovementSettings(flagFactor: 3)),
        .setRunawaySettings(RunawaySettings(
            noProgressMinutes: 20, repeatLimit: 4, leaseStatusCommand: "lease-status {worktree}", burnMultiple: 2.5)),
        .setAccountRule(.claudeCode, rule: AccountRule(reservePercent: 77), limits: nil),
        .setAccountRule(.codex, rule: AccountRule(reservePercent: 71), limits: SessionLimits(maxMinutes: 12)),
        .runCanary(.codex),
        .snapshot,
        .setCheckout(repository: "example/alpha", folder: ""), // S-80: an empty folder removes the row
        .setNotificationSettings(NotificationSettings(quietHoursEnabled: true, startMinute: 22 * 60, endMinute: 7 * 60, morningSummaryMinute: 8 * 60 + 30)),
    ]

    static func sampleState() -> ServiceState {
        ServiceState(
            engine: EngineIdentity(processID: 4242, startedAt: Date(timeIntervalSince1970: 1_800_000_000.125)),
            heartbeats: 7, lastHeartbeat: Date(timeIntervalSince1970: 1_800_000_210.125),
            accounts: AccountsState(accounts: [Account(provider: .codex, paused: true)], store: .failed("disk full")),
            cliSearchPath: CLISearchPath(folders: ["/a", "/b"]),
            configSettings: ConfigSettings(sourceFolder: "/s"),
            workSourceSettings: WorkSourceSettings(queueCommand: "q"),
            loginSettings: LoginSettings(startsAtLogin: false),
            config: ConfigState(tools: [ToolConfig(
                provider: .codex, status: .unconfigured, reason: "gave no answer",
                lastRun: Date(timeIntervalSince1970: 1_800_000_000), nextAllowed: Date(timeIntervalSince1970: 1_800_001_800))]))
    }

    static let workRequests: [ServiceRequest] = [
        .work(.dispatch(item: "S-10"), requestID: UUID()),
        .work(.drop(item: "S-10", repository: "example/alpha", account: .codex), requestID: UUID()),
        .work(.setTier(item: "S-10", tier: 3), requestID: UUID()),
        .work(.setParked(item: "S-10", parked: true), requestID: UUID()),
        .markImprovementLanded(fingerprint: "tooling|test/run.sh", requestID: UUID()),
    ]

    @Test(arguments: requests + workRequests)
    func eachRequestRoundTripsOnTheWireUnchanged(request: ServiceRequest) throws {
        #expect(try ServiceWire.decode(ServiceRequest.self, from: ServiceWire.encode(request)) == request)
    }

    @Test func eachResponseRoundTripsOnTheWireUnchanged() throws {
        let newer = Self.sampleState()
        var refusedStore = newer
        refusedStore.accounts.store = .newerDatabase(found: 9, supported: 1)
        let snapshot = CroisquesseinSnapshot(
            accounts: newer.accounts, now: Date(timeIntervalSince1970: 1_800_000_000), config: newer.config)
        let decision = Decision(
            at: newer.lastHeartbeat, run: "run-test", item: "S-10", repository: "example/alpha",
            account: .codex, reason: "chosen by hand")
        let responses: [ServiceResponse] = [
            .state(newer), .state(refusedStore), .snapshot(snapshot), .refused("unknown request"),
            .work(.started(decision)), .work(.changed(decision)),
            .work(.waiting(decision, wait: "held: no known reset")),
            .work(.refused(["paused"])), .work(.failed("disk full")),
            .markImprovementLanded(true),
            .notifications(NotificationsState(
                settings: NotificationSettings(quietHoursEnabled: true),
                pending: [.runFinished(id: "run-1", occurredAt: newer.lastHeartbeat)],
                due: [],
                posted: [PostedNotification(
                    message: .runFinished(id: "run-0", occurredAt: newer.lastHeartbeat),
                    postedAt: newer.lastHeartbeat)])),
        ]
        for response in responses {
            #expect(try ServiceWire.decode(ServiceResponse.self, from: ServiceWire.encode(response)) == response)
        }
    }

    @Test func mergeQueueRowsAndTheirIdentityChecksSurviveAnAgentRelaunch() async throws {
        let folder = try TemporaryFolder()
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1100))
        let service = RunService(folder: folder.url, clock: clock, home: folder.url)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        try lockkeeperFixture("idle").write(to: folder.url.appendingPathComponent("queue-observation-v2.json"))
        let ready = MergeQueueSettings.Row(repository: "owner/ready", key: "example", home: "~")
        let mismatch = MergeQueueSettings.Row(repository: "owner/mismatch", key: "wrong", home: folder.url.path)
        let settings = MergeQueueSettings(rows: [ready, mismatch])
        let state = try await client.send(.setMergeQueueSettings(settings))
        let expected = MergeQueueState(settings: settings, issues: ["owner/mismatch": .wrongKey])
        #expect(state.mergeQueues == expected)
        await #expect(throws: ServiceConnectionError.refused(
            MergeQueueSettings.Refusal.duplicateRepository.description)) {
            try await client.send(.setMergeQueueSettings(MergeQueueSettings(rows: [ready, ready])))
        }
        #expect(try await client.state().mergeQueues == expected)

        await service.stop()
        let restarted = RunService(folder: folder.url, clock: clock, home: folder.url)
        let reconnected = ServiceClient(connector: InProcessServiceConnector(service: restarted))
        let reloaded = try await reconnected.state()
        #expect(reloaded.engine != state.engine)
        #expect(reloaded.mergeQueues == expected)
    }

    @Test func eachRequestReachesTheServiceThroughTheConnectionAndItsAnswerIsTheServicesState() async throws {
        let folder = try TemporaryFolder()
        let service = RunService(folder: folder.url, clock: ManualClock())
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        for request in Self.requests {
            if request == .snapshot { // S-77: answered with the window's snapshot, not the state
                #expect(try await client.snapshot().accounts == (await service.state()).accounts)
                continue
            }
            let answer = try await client.send(request)
            #expect(answer == (await service.state()), "\(request)")
            switch request {
            case .state, .snapshot, .renderConfig, .runCanaries, .work, .stopSession, .stopExecution, .runControl, .answerCheckpoint,
                 .inboxAction, .markImprovementLanded, .notifications, .markNotificationsPosted, .replay: break
            case .runCanary(let provider):
                #expect(answer.config.tool(provider) == nil)
            case .setAccountRule(let provider, let rule, let limits):
                #expect(answer.accountRules[provider] == rule)
                #expect(answer.runawaySettings.limits(for: provider) == (limits ?? SessionLimits()))
            case .setPaused(let provider, let paused):
                #expect(answer.accounts.accounts.first { $0.provider == provider }?.paused == paused)
            case .setCLISearchPath(let path): #expect(answer.cliSearchPath == path)
            case .setConfigSettings(let settings): #expect(answer.configSettings == settings)
            case .setWorkSourceSettings(let settings): #expect(answer.workSourceSettings == settings)
            case .setLoginSettings(let settings): #expect(answer.loginSettings == settings)
            case .setWorktreeSettings(let settings): #expect(answer.worktreeSettings == settings)
            case .setStopSettings(let settings): #expect(answer.stopSettings == settings)
            case .setEnvironmentSettings(let settings): #expect(answer.environmentSettings == settings)
            case .setRemoteCISettings(let settings): #expect(answer.remoteCISettings == settings)
            case .setAccountRules(let rules): #expect(answer.accountRules == rules)
            case .setCaptureSettings(let settings): #expect(answer.captureSettings == settings)
            case .setPromptSettings(let settings): #expect(answer.promptSettings == settings)
            case .setOutcomeSettings(let settings): #expect(answer.outcomeSettings == settings)
            case .setMergeQueueSettings(let settings): #expect(answer.mergeQueues?.settings == settings)
            case .setAccountOrder(let order): #expect(answer.accountOrder == order)
            case .setResumeSettings(let settings): #expect(answer.resumeSettings == settings)
            case .setWorkerPoolSettings(let settings): #expect(answer.workerPoolSettings == settings)
            case .setWorkerSettings(let settings): #expect(answer.workerSettings == settings)
            case .setHeldSettings(let settings): #expect(answer.heldSettings == settings)
            case .setUsageSettings(let settings): #expect(answer.usageSettings == settings)
            case .setRunawaySettings(let settings): #expect(answer.runawaySettings == settings)
            case .setCheckout(let repository, _): #expect(!answer.checkouts.contains { $0.repository == repository })
            case .setImprovementSettings(let settings): #expect(answer.improvementSettings == settings)
            case .setNotificationSettings(let settings): #expect(answer.notificationSettings == settings)
            }
        }
        #expect(await client.connections == 1)
    }

    @Test func afterTheConnectionIsInvalidatedTheClientReconnectsAndReadsTheIdenticalState() async throws {
        let folder = try TemporaryFolder()
        let connector = InProcessServiceConnector(service: RunService(folder: folder.url, clock: ManualClock()))
        let client = ServiceClient(connector: connector)
        let before = try await client.send(.setPaused(.codex, paused: true))
        connector.invalidateAll()
        let after = try await client.state()
        #expect(after == before)
        #expect(await client.connections == 2)
        #expect(connector.connections.count == 2)
        #expect(connector.connections.first?.isInvalidated == true)
        #expect(connector.connections.last?.isInvalidated == false)
    }

    @Test func twoClientsSeeOneEngineNeverTwo() async throws {
        let folder = try TemporaryFolder()
        let connector = InProcessServiceConnector(service: RunService(folder: folder.url, clock: ManualClock()))
        let app = ServiceClient(connector: connector)
        let relaunchedApp = ServiceClient(connector: connector)
        let first = try await app.send(.setPaused(.codex, paused: true))
        let second = try await relaunchedApp.state()
        #expect(first.engine.id == second.engine.id)
        #expect(second == first)
        connector.invalidateAll()
        #expect(try await app.state().engine == first.engine)
    }

    @Test func aRefusalIsReportedAndNotRetried() async throws {
        let client = ServiceClient(connector: AnsweringConnector(answer: try ServiceWire.encode(
            ServiceResponse.refused("unknown request"))))
        await #expect(throws: ServiceConnectionError.refused("unknown request")) { try await client.state() }
        #expect(await client.connections == 1)
    }

    @Test func aConnectionThatKeepsFailingIsReportedAfterOneReconnect() async throws {
        let client = ServiceClient(connector: AnsweringConnector(answer: Data()))
        await #expect(throws: ServiceConnectionError.interrupted) { try await client.state() }
        #expect(await client.connections == 2)
    }

    // The same messages over real XPC, to an anonymous listener in this process: no agent needed.
    @Test func theXPCTransportCarriesRequestsToTheServiceAndReconnects() async throws {
        let folder = try TemporaryFolder()
        let service = RunService(folder: folder.url, clock: ManualClock())
        let listener = ServiceXPCListener.anonymous(service: service)
        listener.resume()
        defer { listener.invalidate() }
        let client = ServiceClient(connector: XPCEndpointConnector(endpoint: listener.endpoint))
        let paused = try await client.send(.setPaused(.codex, paused: true))
        #expect(paused == (await service.state()))
        await client.disconnect()
        #expect(try await client.state() == paused)
        #expect(await client.connections == 2)
    }

    @Test func anInvalidatedXPCConnectionThrowsInvalidated() async throws {
        let folder = try TemporaryFolder()
        let listener = ServiceXPCListener.anonymous(service: RunService(folder: folder.url, clock: ManualClock()))
        listener.resume()
        defer { listener.invalidate() }
        let connection = XPCServiceConnection(NSXPCConnection(listenerEndpoint: listener.endpoint))
        connection.invalidate()
        await #expect(throws: ServiceConnectionError.invalidated) {
            try await connection.send(ServiceWire.encode(ServiceRequest.state))
        }
    }
}

/// Answers every request with the same bytes.
private struct AnsweringConnector: ServiceConnector {
    let answer: Data

    func connect() async throws -> any ServiceConnection {
        Answering(answer: answer)
    }

    private struct Answering: ServiceConnection {
        let answer: Data
        func send(_ request: Data) async throws -> Data { answer }
        func invalidate() {}
    }
}
