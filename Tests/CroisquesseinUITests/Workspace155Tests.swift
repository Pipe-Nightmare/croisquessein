import AppKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-155.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// The service in process over a temporary home, the isolated harness of WORKSPACE.md. Every process
/// it would start is answered by a fake runner that refuses, so no real command or CLI is reached.
/// Configuration edits through a menu model on the same client, as the window does; reopening is
/// a fresh model and a fresh snapshot read from the store.
@MainActor private struct RunBench {
    let folder: URL
    let service: RunService
    let client: ServiceClient

    static func make() async -> RunBench {
        let bench = RunBench()
        await bench.service.start()
        return bench
    }

    private init() {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-155-\(UUID().uuidString)", isDirectory: true)
        let storeFolder = folder.appendingPathComponent("store")
        service = RunService(
            folder: storeFolder, clock: ManualClock(), home: folder.appendingPathComponent("home"),
            processRunner: FakeProcessRunner { _ in .exits(64) })
        client = ServiceClient(connector: InProcessServiceConnector(service: service))
    }

    /// Configuration's editor as the app makes it: the menu model, read once.
    func open() async -> MenuBarModel {
        let model = MenuBarModel(client: client, defaultCLISearchPath: CLISearchPath(folders: []))
        await model.reload()
        return model
    }

    /// Each field of `group` as a reopened Configuration draws it from the store's snapshot.
    func fields(_ group: ConfigGroup) async throws -> [String: String] {
        let setup = ConfigSetupModel(config: try await client.snapshot().config)
        #expect(setup.known)
        let english = try localisation("en")
        return Dictionary(uniqueKeysWithValues: setup.runGroups(group, bundle: english, locale: Locale(identifier: "en"))
            .flatMap(\.fields).map { ($0.id, $0.value) })
    }

    func setup() async throws -> ConfigSetup {
        try #require(try await client.snapshot().config.setup)
    }

    func close() async {
        await service.stop()
        try? FileManager.default.removeItem(at: folder)
    }
}

@MainActor @Suite struct Workspace155Tests {
    // MARK: Execution

    @Test func executionRoundTripsEverySetting() async throws {
        let bench = await RunBench.make()
        defer { Task { await bench.close() } }
        let editor = await bench.open()

        _ = await editor.setWorkerPoolSettings(WorkerPoolSettings(allowThirdWorker: true)).value
        var workers = editor.workerSettings
        workers[.codex].policy.capable = "Atlas"
        workers[.codex].policy.fast = "Swiftlet"
        workers[.codex].policy.excluded = ["Legacy"]
        workers[.codex].policy.allowance = .init(
            model: "Atlas", start: Date(timeIntervalSince1970: 1_800_000_000),
            end: Date(timeIntervalSince1970: 1_800_086_400), factor: 2)
        _ = await editor.setWorkerSettings(workers).value
        var environment = editor.environmentSettings
        environment.codexVariables = "LANG, GH_HOST"
        environment.claudeCodePaths = "~/BuildDrive/scratch"
        _ = await editor.setEnvironmentSettings(environment).value
        _ = await editor.setStopSettings(StopSettings(gracePeriod: 25, verificationStopCommand: "lease-stop {session}")).value
        var runaway = editor.runawaySettings
        runaway.noProgressMinutes = 20
        runaway.repeatLimit = 4
        runaway.burnMultiple = 2.5
        runaway.leaseStatusCommand = "build-lease-status.sh --json"
        _ = await editor.setRunawaySettings(runaway).value
        #expect(editor.runawayRefusals.isEmpty)
        var capture = editor.captureSettings
        capture.runsFolder = "~/BuildDrive/runs"
        capture.tailLines = 300
        _ = await editor.setCaptureSettings(capture).value
        _ = await editor.setResumeSettings(ResumeSettings(waitLimitMinutes: 120, handoffLimit: 1)).value

        // Reopened: a fresh editor reads every value back from the store.
        let reopened = await bench.open()
        #expect(reopened.workerPoolSettings.allowThirdWorker)
        #expect(reopened.workerSettings[.codex].policy.capable == "Atlas")
        #expect(reopened.workerSettings[.codex].policy.allowance?.factor == 2)
        #expect(reopened.environmentSettings.codexVariables == "LANG, GH_HOST")
        #expect(reopened.stopSettings.gracePeriod == 25)
        #expect(reopened.runawaySettings.noProgressMinutes == 20 && reopened.runawaySettings.burnMultiple == 2.5)
        #expect(reopened.captureSettings.tailLines == 300)
        #expect(reopened.resumeSettings.waitLimitMinutes == 120)

        // And Configuration → Execution shows them from the store's snapshot, in its own group.
        let fields = try await bench.fields(.execution)
        #expect(fields["runWorker.third"] == "On")
        #expect(fields["workerPolicy.codex.default"] == "Atlas")
        #expect(fields["workerPolicy.codex.fast"] == "Swiftlet")
        #expect(fields["workerPolicy.codex.exclude"] == "Legacy")
        #expect(fields["workerPolicy.codex.promotion"] == "Atlas ×2")
        #expect(fields["workerPolicy.claude-code.promotion"] == "Off")
        #expect(fields["environment.codex.variables"] == "LANG, GH_HOST")
        #expect(fields["environment.claudeCode.paths"] == "~/BuildDrive/scratch")
        #expect(fields["run.grace"] == "25")
        #expect(fields["run.verificationStop"] == "lease-stop {session}")
        #expect(fields["runaway.quietMinutes"] == "20" && fields["runaway.repeatLimit"] == "4")
        #expect(fields["runaway.burnMultiple"] == "2.5")
        #expect(fields["runaway.leaseCommand"] == "build-lease-status.sh --json")
        #expect(fields["runCapture.runsFolder"] == "~/BuildDrive/runs" && fields["runCapture.tail"] == "300")
        #expect(fields["runResume.waitLimit"] == "120" && fields["runResume.handoffLimit"] == "1")
        let setup = try await bench.setup()
        #expect(ConfigSetupModel(config: ConfigState(setup: setup)).variableCount == 2)
        // None of it is in another group.
        #expect(try await bench.fields(.landing).keys.allSatisfy { !$0.hasPrefix("run.") && !$0.hasPrefix("workerPolicy.") })
        // The state answer still carries no setup: only the snapshot does.
        #expect(try await bench.client.state().config.setup == nil)
    }

    // MARK: Landing

    @Test func landingSettingsSaveIndependentlyAndRefusalsKeepEarlierSaves() async throws {
        let bench = await RunBench.make()
        defer { Task { await bench.close() } }
        let editor = await bench.open()

        // Pull request commands, then outcome patterns: both edit one stored value, and neither save
        // takes back the other's fields.
        var outcomes = editor.outcomeSettings
        outcomes.pullRequestStatusCommand = "gh pr view {number}"
        outcomes.pullRequestUpdateLimit = 3
        _ = await editor.setOutcomeSettings(outcomes).value
        outcomes = editor.outcomeSettings
        outcomes.landed = "Outcome: landed\nmerged into master"
        _ = await editor.setOutcomeSettings(outcomes).value

        // A merge queue location, then held results.
        let alpha = bench.folder.appendingPathComponent("lockkeeper/alpha").path
        let stored = MergeQueueSettings(rows: [.init(repository: "example/alpha", key: "alpha-queue", home: alpha)])
        await editor.setMergeQueueSettings(stored).value
        #expect(editor.mergeQueueRefusal == nil)
        var held = editor.heldSettings
        held.batchSize = 4
        _ = await editor.setHeldSettings(held).value

        // A relative queue folder is refused before it is sent, and by the service if sent anyway;
        // the stored row stays.
        let relative = MergeQueueSettings(rows: [.init(repository: "example/alpha", key: "alpha-queue", home: "lockkeeper/alpha")])
        #expect(throws: MergeQueueSettings.Refusal.relativeHome) { try relative.validated() }
        await editor.setMergeQueueSettings(relative).value
        #expect(editor.mergeQueueRefusal == MergeQueueSettings.Refusal.relativeHome.description)
        // A runaway threshold out of range is kept as typed with its reason, and not sent.
        var runaway = editor.runawaySettings
        runaway.noProgressMinutes = 20
        _ = await editor.setRunawaySettings(runaway).value
        runaway.noProgressMinutes = 0
        _ = await editor.setRunawaySettings(runaway).value
        #expect(editor.runawayRefusals == [.noProgressMinutes])

        let reopened = await bench.open()
        #expect(reopened.outcomeSettings.pullRequestStatusCommand == "gh pr view {number}")
        #expect(reopened.outcomeSettings.pullRequestUpdateLimit == 3)
        #expect(reopened.outcomeSettings.landed == "Outcome: landed\nmerged into master")
        #expect(reopened.mergeQueues.settings == stored)
        #expect(reopened.heldSettings.batchSize == 4)
        #expect(reopened.runawaySettings.noProgressMinutes == 20)

        let fields = try await bench.fields(.landing)
        #expect(fields["pullRequest.command"] == "gh pr view {number}")
        #expect(fields["pullRequest.updateLimit"] == "3")
        #expect(fields["runOutcome.landed"] == "Outcome: landed\nmerged into master")
        #expect(fields["runOutcome.failed"] == "Outcome: failed")
        #expect(fields["mergeQueue.example/alpha"] == "alpha-queue · \(alpha)")
        #expect(fields["held.batchSize"] == "4")
        // The status file is not there yet, and the row says so.
        let english = try localisation("en")
        let setup = ConfigSetupModel(config: try await bench.client.snapshot().config)
        let queue = try #require(setup.runGroups(.landing, bundle: english).first { $0.id == ConfigRunSection.mergeQueue.anchor })
        #expect(queue.fields.first?.note == "Status file missing")
        #expect(setup.runFooter(.landing, bundle: english, locale: Locale(identifier: "en")) == "1 merge queue followed")
    }

    // MARK: Integrations and ownership

    @Test func integrationsPersistRemoteBuildAndImprovementCommands() async throws {
        let bench = await RunBench.make()
        defer { Task { await bench.close() } }
        let editor = await bench.open()
        var remote = editor.remoteCISettings
        remote.command = "ci-queue --json"
        remote.intervalMinutes = 5
        remote.repositoryRunners = ["example/beta": "ubuntu-latest"]
        _ = await editor.setRemoteCISettings(remote).value
        var improvements = editor.improvementSettings
        improvements.filingCommand = "file-improvement --repo {repository}"
        _ = await editor.setImprovementSettings(improvements).value

        let reopened = await bench.open()
        #expect(reopened.remoteCISettings.command == "ci-queue --json")
        #expect(reopened.improvementSettings.filingCommand == "file-improvement --repo {repository}")
        let fields = try await bench.fields(.integrations)
        #expect(fields["remoteCI.command"] == "ci-queue --json")
        #expect(fields["remoteCI.interval"] == "5")
        #expect(fields["remoteCI.runner.example/beta"] == "ubuntu-latest")
        #expect(fields["improvement.filingCommand"] == "file-improvement --repo {repository}")
        #expect(try await bench.fields(.execution)["remoteCI.command"] == nil)
    }

    @Test func eachMovedSectionHasOneEditableOwner() {
        // WORKSPACE.md → Settings registrations, in order.
        #expect(ConfigGroup.execution.sections.map(\.typeName) == [
            "RunSettingsSection", "RunWorkerSettingsSection", "WorkerPolicySection", "EnvironmentSettingsSection",
            "RunCaptureSettingsSection", "RunResumeSettingsSection", "RunawaySettingsSection",
        ])
        #expect(ConfigGroup.landing.sections.map(\.typeName) == [
            "PullRequestSettingsSection", "RunOutcomeSettingsSection", "MergeQueueSettingsSection", "HeldSettingsSection",
        ])
        #expect(ConfigGroup.integrations.sections.map(\.typeName) == ["RemoteCISettingsSection", "ImprovementSettingsSection"])
        let mounted = ConfigGroup.allCases.flatMap(\.sections)
        #expect(mounted.count == ConfigRunSection.allCases.count && Set(mounted).count == mounted.count)
        // Settings mounts none of them, nor the tools, project sources or account rules.
        let movedEarlier = [
            "CLISettingsSection", "ConfigSettingsSection", "WorkSourceSettingsSection", "DecisionToolSettingsSection",
            "WorktreeSettingsSection", "PromptSettingsSection", "CheckoutSettingsSection", "UsageSettingsSection",
            "AccountRulesSettingsSection", "AccountOrderSection",
        ]
        let settings = Set(SettingsPart.allCases.map(\.typeName))
        #expect(settings.isDisjoint(with: mounted.map(\.typeName) + movedEarlier))
        #expect(settings == ["NotificationSettingsSection", "ConfigurationShortcutSection", "ServiceSettingsSection",
                             "AccountRulesShortcutSection"])
    }

    @Test func theWindowEditsThroughTheAppsSettingsAndOpensAGroup() async throws {
        let bench = await RunBench.make()
        defer { Task { await bench.close() } }
        let editor = await bench.open()
        #expect(editor.window.runSettings === editor)
        #expect(MainWindowModel(client: bench.client).runSettings == nil)

        let navigation = Navigation(view: Navigation.configuration, item: ConfigGroup.landing.anchor)
        #expect(ConfigGroup(anchor: navigation.item) == .landing)
        #expect(ConfigGroup(anchor: "config.tool.codex") == nil && ConfigGroup(anchor: nil) == nil)
        #expect(Set(ConfigGroup.allCases.map(\.anchor)).count == 3)

        // Each group draws the Settings sections with the app's settings, and the stored values without.
        let state = try workspace()
        for part in [ConfigPart.execution, .landing, .integrations, .all] {
            for live in [true, false] {
                let view = ConfigView(snapshot: state, part: part)
                    .environment(\.navigation, navigation)
                    .environment(\.runSettingsEditor, live ? editor : nil)
                let host = NSHostingView(rootView: view.frame(width: 1100, height: 900))
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.width > 0)
            }
        }
        let settings = NSHostingView(rootView: SettingsView(model: editor).frame(width: 600, height: 500))
        settings.layoutSubtreeIfNeeded()
        #expect(settings.fittingSize.height > 0)
    }

    // MARK: Fixture

    @Test func theFixtureShowsEachGroupsStoredValues() throws {
        let state = try workspace()
        let english = try localisation("en")
        let en = Locale(identifier: "en")
        let setup = ConfigSetupModel(config: state.config)
        func fields(_ group: ConfigGroup) -> [String: String] {
            Dictionary(uniqueKeysWithValues: setup.runGroups(group, bundle: english, locale: en).flatMap(\.fields)
                .map { ($0.id, $0.value) })
        }
        #expect(setup.runGroups(.execution, bundle: english).map(\.title) == [
            "Runs", "Concurrent workers", "Worker model and effort", "Environment", "Session records", "Resuming",
            "Runaway detection",
        ])
        #expect(fields(.execution)["run.grace"] == "15")
        #expect(fields(.execution)["workerPolicy.codex.effort"] == "high")
        #expect(fields(.landing)["mergeQueue.example/beta"] == "beta-queue · /Volumes/Queue/beta")
        #expect(fields(.landing)["held.batchSize"] == "4")
        #expect(fields(.integrations)["remoteCI.threshold"] == "8")
        #expect(fields(.integrations)["improvement.factor"] == "2.5×")
        #expect(setup.runFooter(.execution, bundle: english, locale: en) == "2 variables passed beyond the defaults")
        #expect(setup.runFooter(.landing, bundle: english, locale: en) == "2 merge queues followed")
        #expect(setup.runFooter(.integrations, bundle: english, locale: en).isEmpty)
        // An empty field shows its section's prompt.
        let claude = setup.runGroups(.execution, bundle: english).flatMap(\.fields)
            .first { $0.id == "environment.codex.paths" }
        #expect(claude?.value == "" && claude?.prompt.isEmpty == false)
        // The setup survives encoding, and a state file without the groups reads as their defaults.
        let decoded = try JSONDecoder().decode(ConfigState.self, from: try JSONEncoder().encode(state.config))
        #expect(decoded == state.config)
        let bare = try JSONDecoder().decode(ConfigSetup.self, from: Data("{}".utf8))
        #expect(bare.execution == ExecutionSetup() && bare.landing == LandingSetup() && bare.integrations == IntegrationSetup())
        let parts = try JSONDecoder().decode(ExecutionSetup.self, from: Data("{}".utf8))
        #expect(parts == ExecutionSetup())
    }

    // MARK: Languages

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyLabelReadsInEachLanguageWithItsCounts(locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        let language = Locale(identifier: locale)
        for key in WorkspaceStrings.runGroupKeys + ["workspace.config.shortcut.detail"] {
            let value = WorkspaceStrings.text(key, bundle: bundle)
            #expect(value != key && !value.isEmpty, "\(locale): \(key)")
        }
        if locale != "en" {
            for key in ["workspace.config.execution", "workspace.config.landing", "workspace.config.integrations",
                        "workspace.config.landing.detail", "workspace.config.on", "workspace.config.shortcut.detail"] {
                #expect(WorkspaceStrings.text(key, bundle: bundle) != WorkspaceStrings.text(key, bundle: english),
                        "\(locale): \(key)")
            }
        }
        // The three group titles read differently from each other in every language.
        let titles = ConfigGroup.allCases.map { WorkspaceStrings.text($0.titleKey, bundle: bundle) }
        #expect(Set(titles).count == 3, "\(locale): \(titles)")

        let setup = ConfigSetupModel(config: try workspace().config)
        for group in ConfigGroup.allCases {
            let blocks = setup.runGroups(group, bundle: bundle, locale: language)
            #expect(blocks.map(\.id) == group.sections.map(\.anchor))
            for block in blocks {
                #expect(!block.title.isEmpty, "\(locale): \(block.id)")
                for field in block.fields {
                    for text in [field.label, field.prompt, field.note ?? ""] {
                        #expect(!text.contains("%@") && !text.contains("%lld") && !text.contains("%1$"), "\(locale): \(text)")
                    }
                    #expect(!field.label.isEmpty, "\(locale): \(field.id)")
                }
            }
        }

        // Zero, one and many read differently wherever a count is shown.
        let counted: [(Int) -> String] = [
            { WorkspaceStrings.variables($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.mergeQueues($0, bundle: bundle, locale: language) },
        ]
        for count in counted {
            let zero = count(0), one = count(1), many = count(6)
            #expect(zero != one && one != many && !zero.contains("0") && many.contains("6"),
                    "\(locale): \(zero) / \(one) / \(many)")
        }
    }

    // MARK: Captures

    @Test func everyDesignedStateIsRegisteredForCapture() throws {
        let names = Set(ViewCatalog.entries.map(\.name))
        for name in ["workspace-155", "workspace-155-landing", "workspace-155-integrations", "workspace-155-refused",
                     "workspace-155-reopened"] {
            #expect(names.contains(name), "\(name)")
        }
        let state = try workspace()
        let english = try localisation("en")
        // The refusal sits under example/alpha's stored row, which keeps its folder.
        let refused = try #require(Workspace155.refused.fieldRefusals.first)
        let landing = ConfigSetupModel(config: state.config).runGroups(.landing, bundle: english).flatMap(\.fields)
        let alpha = try #require(landing.first { $0.id == refused.key })
        #expect(alpha.value == "alpha-queue · ~/BuildDrive/lockkeeper/alpha")
        #expect(refused.value == MergeQueueSettingsSection.Strings.string(MergeQueueSettingsSection.Strings.refusalKey(.relativeHome)))
        // Reopened after one change in each group, and nothing else.
        let reopened = try #require(Workspace155.reopened(state).config.setup)
        var expected = try #require(state.config.setup)
        expected.execution.stop.gracePeriod = 30
        expected.landing.outcomes.pullRequestUpdateLimit = 1
        expected.integrations.remoteCI.intervalMinutes = 10
        #expect(reopened == expected && reopened != state.config.setup)
    }
}
