@testable import CroisquesseinKit
import CroisquesseinTestSupport
@testable import CroisquesseinUI
import Foundation
import Testing

// Its waits poll until the condition holds, bounded by this limit rather than a count of polls
// that a loaded machine spends first (B-35). The limit only stops a condition that never comes.
@Suite(.timeLimit(.minutes(5))) struct ServiceAccountActionsTests {
    @MainActor @Test func aCardSavesItsReserveInTheAgentAndTheNextDropIsRefusedAt72Percent() async throws {
        let bench = try await Bench.make(start: true)
        try await bench.configureDispatch(at: 72)
        let window = MainWindowModel(client: bench.client)
        await window.reload()
        let actions = try #require(window.accountActions)
        let other = ServiceClient(connector: bench.connector)
        let before = try await other.snapshot()
        #expect(before.ledger.account(.codex)?.window(.fiveHour).usedPercent == 72)
        #expect(before.rules.usage[.codex].reservePercent == 85)

        await actions.setRules(AccountRule(reservePercent: 70), limits: SessionLimits(), for: .codex)

        let card = AccountsViewModel(snapshot: window.snapshot).card(.codex)
        #expect(card?.reserveMark == 0.7)
        #expect(try await other.snapshot().rules.usage[.codex].reservePercent == 70)
        let answer = try await other.work(Bench.drop("S-901"))
        #expect(answer == .refused(["reserve: five-hour window at 72% is above the 70% reserve"]))
        #expect(bench.runner.workers.isEmpty)
        await bench.service.stop()
    }

    @MainActor @Test func accountCardsAndSettingsKeepOtherAccountsAndGlobalRulesIntact() async throws {
        let bench = try await Bench.make()
        let window = MainWindowModel(client: bench.client)
        await window.reload()
        let actions = try #require(window.accountActions)
        let settings = MenuBarModel(client: ServiceClient(connector: bench.connector))
        await settings.reload()

        let originalSettings = settings.accountRules
        let codex = AccountRule(reservePercent: 70, fiveHourCapacityGuess: 200_000)
        let limits = SessionLimits(maxMinutes: 2, maxTurns: 4)
        await actions.setRules(codex, limits: limits, for: .codex)

        var stale = originalSettings
        stale[.claudeCode] = AccountRule(reservePercent: 77, weeklyPacing: false)
        await settings.setAccountRules(stale).value
        var after = try await bench.client.state()
        #expect(after.accountRules[.codex] == codex)
        #expect(after.accountRules[.claudeCode] == stale[.claudeCode])

        async let card: Void = actions.setRules(AccountRule(reservePercent: 75), limits: limits, for: .codex)
        async let global = bench.client.send(.setRunawaySettings(RunawaySettings(noProgressMinutes: 6)))
        _ = try await (card, global)
        after = try await bench.client.state()
        #expect(after.runawaySettings.noProgressMinutes == 6)
        #expect(after.runawaySettings.limits(for: .codex) == limits)
        #expect(after.accountRules[.claudeCode] == stale[.claudeCode])
        await bench.service.stop()
    }

    @MainActor @Test func aCardCanaryRunsOnlyItsOwnCLIAndRefreshesItsNextAllowedTime() async throws {
        let bench = try await Bench.make()
        let codex = CanaryValue("cq-89abcdef0123456789abcdef")
        let claude = CanaryValue("cq-0123456789abcdef01234567")
        try await bench.store.recordCanaryRender(codex, for: .codex, at: bench.clock.now)
        try await bench.store.recordCanaryRender(claude, for: .claudeCode, at: bench.clock.now)
        let window = MainWindowModel(client: bench.client)
        await window.reload()
        let actions = try #require(window.accountActions)

        async let first: Void = actions.runCanary(.codex)
        async let duplicate: Void = actions.runCanary(.codex)
        await first
        await duplicate

        #expect(bench.runner.cliCommands == ["codex --version", "codex canary"])
        #expect(try await bench.store.canaryRecord(.codex).last?.passed == true)
        #expect(try await bench.store.canaryRecord(.claudeCode).last == nil)
        bench.clock.advance(by: .seconds(60))
        await actions.runCanary(.codex)
        let cooling = AccountsViewModel(snapshot: window.snapshot).card(.codex)?.canary
        #expect(cooling?.isEnabled == false)
        #expect(cooling?.remaining == 1_740.0)
        #expect(cooling?.nextAllowed == bench.clock.now + 29 * 60)
        #expect(bench.runner.cliCommands == ["codex --version", "codex canary"])

        _ = try await bench.client.send(.runCanaries)
        #expect(bench.runner.cliCommands == ["codex --version", "codex canary", "claude --version", "claude canary"])
        await bench.service.stop()
    }

    @MainActor @Test func accountActionsAreUnavailableBeforeConnectionAndAfterItFails() async throws {
        let bench = try await Bench.make()
        let window = MainWindowModel(client: bench.client)
        #expect(window.accountActions == nil)
        await window.reload()
        #expect(window.accountActions != nil)

        let connector = FailedConnection()
        let disconnected = MainWindowModel(client: ServiceClient(connector: connector))
        await disconnected.reload()
        #expect(disconnected.accountActions != nil)
        await connector.disconnect()
        await disconnected.reload()
        #expect(disconnected.unavailable != nil)
        #expect(disconnected.accountActions == nil)
        await connector.reconnect()
        await disconnected.reload()
        #expect(disconnected.accountActions != nil)
        await connector.failStore()
        await disconnected.reload()
        #expect(disconnected.accountActions == nil)
        await bench.service.stop()
    }

    @Test(.timeLimit(.minutes(1)))
    func pausingAndEditingLimitsLeaveTheRunningSessionAloneAndApplyToTheNextSession() async throws {
        let bench = try await Bench.make(start: true)
        defer { bench.runner.stopWorkers() }
        try await bench.configureDispatch(at: 72)
        let actions = ServiceAccountActions(client: bench.client, refresh: {})

        try await bench.dispatchAndWaitForSupervision("S-901")
        await actions.setRules(AccountRule(), limits: SessionLimits(maxMinutes: 0.5), for: .codex)
        await actions.setPaused(true, for: .codex)
        let paused = try await bench.client.snapshot()
        #expect(AccountsViewModel(snapshot: paused).card(.codex)?.paused == true)
        #expect(paused.sessions.running.map(\.item) == ["S-901"])
        #expect(try await bench.client.work(Bench.drop("S-902")) == .refused(["paused"]))

        bench.clock.advance(by: RunawayMonitor.checkInterval)
        let running = try await bench.waitFor("S-901's first supervision check") {
            await bench.service.liveState().sessions.state.running.first {
                $0.item == "S-901" && $0.diffstat != nil
            }
        }
        #expect(try await bench.store.sessions(item: "S-901").isEmpty)
        #expect(try await bench.store.liveLease(item: "S-901", repository: Bench.repository) != nil)
        let worktree = try #require(running.worktree)
        let release = URL(fileURLWithPath: worktree).appendingPathComponent(".fixture-worker-release")
        try Data().write(to: release, options: .withoutOverwriting)
        let completed = try await bench.session("S-901")
        #expect(completed.exit == .completed)
        #expect(completed.runaway == nil)

        await actions.setPaused(false, for: .codex)
        let resumed = try await bench.client.snapshot()
        #expect(AccountsViewModel(snapshot: resumed).card(.codex)?.paused == false)
        try await bench.dispatchAndWaitForSupervision("S-902")
        bench.clock.advance(by: RunawayMonitor.checkInterval)
        let limited = try await bench.session("S-902")
        #expect(limited.runaway?.rule == SessionCeilingRule.lengthName)
        await bench.service.stop()
    }

    private actor FailedConnection: ServiceConnection, ServiceConnector {
        private var available = true
        private var store = StoreStatus.open

        func connect() async throws -> any ServiceConnection { self }
        nonisolated func invalidate() {}
        func disconnect() { available = false }
        func reconnect() { available = true }
        func failStore() { store = .failed("fixture store failure") }

        func send(_ request: Data) async throws -> Data {
            guard available else { throw ServiceConnectionError.interrupted }
            var snapshot = CroisquesseinSnapshot.empty
            snapshot.accounts.store = store
            return try ServiceWire.encode(ServiceResponse.snapshot(snapshot))
        }
    }

    private struct Bench {
        static let repository = "example/alpha"
        let repo: TempRepo
        let runner: RecordingRunner
        let store: Store
        let clock: ManualClock
        let service: RunService
        let connector: InProcessServiceConnector
        let client: ServiceClient
        var home: URL { repo.folder.appendingPathComponent("home") }

        static func make(start: Bool = false) async throws -> Bench {
            let repo = try await TempRepo.make()
            let runner = RecordingRunner()
            let clock = ManualClock()
            let folder = repo.folder.appendingPathComponent("store")
            let home = repo.folder.appendingPathComponent("home")
            let store = try Store(folder: folder)
            let service = RunService(
                folder: folder, clock: clock, home: home, processRunner: runner, checkoutGit: repo.git)
            let connector = InProcessServiceConnector(service: service)
            let client = ServiceClient(connector: connector)
            let bench = Bench(
                repo: repo, runner: runner, store: store, clock: clock, service: service,
                connector: connector, client: client)
            try await bench.installFixtureCLIs()
            if start { await service.start() }
            return bench
        }

        private func installFixtureCLIs() async throws {
            let bin = home.appendingPathComponent("bin")
            let root = Repository.fixture("bin")
            let workerText = try String(contentsOf: Repository.fixture("streams/codex-landed.jsonl"), encoding: .utf8)
            let heldWorker = "#worker-gate\n" + workerText.replacingOccurrences(of: "Outcome: landed", with: "Outcome: built")
            try repo.write("worker.jsonl", heldWorker, in: home)
            for provider in Provider.allCases {
                let name = provider.executableName
                let fixture = provider == .codex ? "codex-canary-old" : "claude-canary-current"
                let canary = Repository.fixture("streams/\(fixture).jsonl")
                let script = """
                    #!/bin/bash
                    if [[ "${1:-}" == --version ]]; then
                        exec \(Self.quote(root.appendingPathComponent(name).path)) "$@"
                    fi
                    if [[ "${!#}" == \(Self.quote(Canary.question)) ]]; then
                        export CROISQUESSEIN_FIXTURE=\(Self.quote(canary.path))
                    else
                        export CROISQUESSEIN_FIXTURE="$HOME/worker.jsonl"
                    fi
                    exec \(Self.quote(root.appendingPathComponent(name).path)) "$@"
                    """
                try repo.write("bin/\(name)", script, in: home)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent(name).path)
            }
            _ = try await client.send(.setCLISearchPath(CLISearchPath(folders: [bin.path])))
        }

        func configureDispatch(at percent: Int) async throws {
            let sample = """
                {"timestamp":"\(ISO8601Text.text(clock.now))","payload":{"rate_limits":{"primary":{"used_percent":\(percent),"window_minutes":300,"resets_in_seconds":7200}}}}
                """
            try repo.write("sessions/usage.jsonl", sample, in: home)
            _ = try await client.send(.setUsageSettings(UsageSettings(
                claudeStatusFile: "", codexSessions: home.appendingPathComponent("sessions").path)))
            let value = CanaryValue("cq-fixture")
            try await store.recordCanaryRender(value, for: .codex, at: clock.now)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: clock.now, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: .codex)
            let queue = Self.quote(Repository.fixture("bin/queue").path) + " " +
                Self.quote(Repository.fixture("queues/unattended.json").path)
            _ = try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: queue)))
            _ = try await client.send(.setWorktreeSettings(WorktreeSettings(root: repo.worktreeRoot.path)))
            _ = try await client.send(.setCheckout(repository: Self.repository, folder: repo.clone.path))
            _ = try await client.send(.setPromptSettings(PromptSettings(templates: [.slice: "Work on {id}: {title}."])))
            await service.liveState().settled()
        }

        static func drop(_ item: String) -> WorkAction {
            .drop(item: item, repository: repository, account: .codex)
        }

        func dispatchAndWaitForSupervision(_ item: String) async throws {
            let answer = try await client.work(Self.drop(item))
            guard case .started = answer else {
                Issue.record("Expected \(item) to start, got \(answer)")
                throw CancellationError()
            }
            // The heartbeat and queue sleep at different deadlines. Do not wait for their task count.
            let deadline = clock.now.addingTimeInterval(RunawayMonitor.checkInterval.timeInterval)
            _ = try await waitFor("\(item)'s supervision timer") {
                clock.isSleeping(until: deadline) ? true : nil
            }
        }

        func session(_ item: String) async throws -> SessionRecord {
            try await waitFor("\(item)'s session record and released lease") {
                guard let record = try await store.sessions(item: item).first,
                      try await store.liveLease(item: item, repository: Self.repository) == nil else { return nil }
                return record
            }
        }

        func waitFor<Value>(_ description: String, _ read: () async throws -> Value?) async throws -> Value {
            // `description` names the wait for a reader; the test's time limit ends one that never
            // comes, not a deadline a loaded machine reaches first (B-35).
            try await pollFor(read)
        }

        private static func quote(_ value: String) -> String {
            "'" + value.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
        }
    }

    private final class RecordingRunner: ProcessRunner, @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String] = []
        private var workerProcesses: [RunningProcess] = []
        var cliCommands: [String] { lock.withLock { kept } }
        var workers: [String] { cliCommands.filter { $0.hasSuffix(" worker") } }

        func stopWorkers() {
            let processes = lock.withLock { workerProcesses }
            processes.forEach { $0.signal(SIGKILL) }
        }

        func start(_ request: ProcessRequest) throws -> RunningProcess {
            let process = try SystemProcessRunner().start(request)
            let name = request.executable.lastPathComponent
            if name == "claude" || name == "codex" {
                let action = request.arguments.first == "--version" ? "--version"
                    : (request.arguments.last == Canary.question ? "canary" : "worker")
                lock.withLock {
                    kept.append("\(name) \(action)")
                    if action == "worker" { workerProcesses.append(process) }
                }
            }
            return process
        }
    }
}
