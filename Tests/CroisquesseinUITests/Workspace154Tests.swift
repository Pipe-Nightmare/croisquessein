import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-154.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// The service in process over a temporary home, each tool's canary rendered and not yet run, and
/// the CLIs answered by a fake runner: the isolated harness of WORKSPACE.md. No config source is
/// set, so nothing renders or checks on its own; only the fixture folder's names are answered, so
/// no real CLI can be reached.
private struct CheckBench {
    static let value = CanaryValue("cq-fixture")
    let folder: URL
    let clock = ManualClock()
    let runner: FakeProcessRunner
    let store: Store
    let service: RunService
    let client: ServiceClient
    let binaries = Repository.fixture("bin").standardizedFileURL
    let repositories: [TempRepo]

    static func make(repositories count: Int = 0) async throws -> CheckBench {
        var repositories: [TempRepo] = []
        for _ in 0..<count { repositories.append(try await TempRepo.make()) }
        let bench = try CheckBench(repositories: repositories)
        for provider in Provider.allCases {
            try await bench.store.recordCanaryRender(value, for: provider, at: bench.clock.now)
        }
        return bench
    }

    private init(repositories: [TempRepo]) throws {
        self.repositories = repositories
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-154-\(UUID().uuidString)", isDirectory: true)
        let fixtures = binaries
        runner = FakeProcessRunner { request in
            let name = request.executable.lastPathComponent
            guard request.executable == fixtures.appendingPathComponent(name),
                  let tool = Provider.allCases.first(where: { $0.executableName == name }) else { return .exits(64) }
            if request.arguments == ["--version"] { return .exits(0, lines: ["1.0-fixture"]) }
            let answer = CheckBench.value.value
            if tool == .claudeCode {
                return .exits(0, lines: [#"{"type":"result","subtype":"success","is_error":false,"result":"\#(answer)"}"#])
            }
            return .exits(0, lines: [
                #"{"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"\#(answer)"}}"#,
                #"{"type":"turn.completed","usage":{"input_tokens":10,"cached_input_tokens":0,"output_tokens":5}}"#,
            ])
        }
        let storeFolder = folder.appendingPathComponent("store")
        store = try Store(folder: storeFolder)
        service = RunService(
            folder: storeFolder, clock: clock, home: folder.appendingPathComponent("home"),
            processRunner: runner, checkoutGit: repositories.first?.git)
        client = ServiceClient(connector: InProcessServiceConnector(service: service))
    }

    /// Configuration's actions, refreshing nothing: each test reads the snapshot itself.
    var configuration: ServiceConfigActions { ServiceConfigActions(client: client, refresh: {}) }
    /// An account card's actions (S-153's entry to the same check).
    var accounts: ServiceAccountActions { ServiceAccountActions(client: client, refresh: {}) }

    var canaryRuns: Int { runner.requests.filter { $0.arguments.last == Canary.question }.count }

    func start(searchFolders: [String]) async throws {
        await service.start()
        _ = try await client.send(.setCLISearchPath(CLISearchPath(folders: searchFolders)))
    }

    func model() async throws -> ConfigViewModel {
        let snapshot = try await client.snapshot()
        return ConfigViewModel(config: snapshot.config, now: clock.now)
    }

    func setup() async throws -> ConfigSetupModel {
        ConfigSetupModel(config: try await client.snapshot().config)
    }

    func close() async {
        await service.stop()
        try? FileManager.default.removeItem(at: folder)
    }
}

/// A service that refuses every request, so a refused rerun or change has a reason to show.
private actor RefusingTransport: ServiceConnector, ServiceConnection {
    var requests: [ServiceRequest] = []
    func connect() async throws -> any ServiceConnection { self }
    func send(_ data: Data) async throws -> Data {
        requests.append(try ServiceWire.decode(ServiceRequest.self, from: data))
        return try ServiceWire.encode(ServiceResponse.refused("the store could not be written"))
    }
    nonisolated func invalidate() {}
}

@Suite struct Workspace154Tests {
    // MARK: Tool health and tools

    @Test func toolsShowDiscoveryTargetsSourceRefreshAndHistoryWithTheFailedToolFirst() throws {
        let state = try workspace()
        let english = try localisation("en")
        let model = ConfigViewModel(config: state.config, now: state.now, metrics: state.metrics)
        #expect(model.tools.map(\.provider) == [.codex, .claudeCode])
        #expect(model.attention == 1)
        let codex = try #require(model.tool(.codex))
        #expect(codex.status == .unconfigured && codex.canary.state == .failed)
        #expect(codex.reason == "codex was not found on the CLI search path")
        #expect(codex.repair == .cliSearchPath)
        #expect(codex.rerun == .cooling(15 * 60))
        let claude = try #require(model.tool(.claudeCode))
        #expect(claude.repair == nil && claude.rerun == .allowed)
        #expect(model.source?.state == .clean && model.source?.commit?.hasPrefix("4f2c9e1a") == true)
        #expect(!model.history.isEmpty)

        let setup = ConfigSetupModel(config: state.config)
        #expect(setup.known)
        let clis = setup.clis(bundle: english)
        #expect(clis.map(\.text) == ["Found at /opt/homebrew/bin/claude, version 2.1.0", "Not found in any folder searched"])
        #expect(clis.map(\.mark.role) == [StatusRole.landed.role, StatusRole.failed.role])
        let groups = setup.toolGroups(bundle: english)
        #expect(groups.map(\.id) == [ConfigRepair.cliSearchPath.anchor, ConfigRepair.rulesSource.anchor,
                                     ConfigRepair.generatedFiles.anchor, "config.refresh"])
        let fields = Dictionary(uniqueKeysWithValues: groups.flatMap(\.fields).map { ($0.id, $0.value) })
        #expect(fields["cli.searchPath"] == "~/.local/bin:/opt/homebrew/bin")
        #expect(fields["target.codexRules"] == "~/.codex/AGENTS.md")
        #expect(fields["target.claudeCanary"] == "~/.claude/croisquessein-canary.md")
        #expect(fields["source.folder"] == "/Users/example/claude-config")
        #expect(fields["source.settle"] == "60")
        #expect(setup.refresh(bundle: english, locale: Locale(identifier: "en")) == "Renders 60 seconds after the source settles")
    }

    @Test func aDueCheckReadsDifferentlyFromAFailedOne() throws {
        let english = try localisation("en")
        let state = Workspace154.due(try workspace())
        let model = ConfigViewModel(config: state.config, now: state.now)
        let claude = try #require(model.tool(.claudeCode))
        let codex = try #require(model.tool(.codex))
        #expect(claude.status == .due && claude.canary.state == .due && claude.repair == nil && claude.getsNoWork)
        #expect(codex.canary.state == .failed && codex.repair == .cliSearchPath)
        #expect(claude.canary.mark.word(bundle: english) == "Due")
        #expect(codex.canary.mark.word(bundle: english) == "Failed")
        #expect(claude.canary.mark.role != codex.canary.mark.role && claude.canary.mark.symbol != codex.canary.mark.symbol)
    }

    @Test func eachFailureOpensTheEditorThatRepairsIt() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let written = TargetState(renderedAt: now, written: true, readsInPlace: false)
        func row(_ reason: String?, target: TargetState? = written, status: ToolConfig.Status = .unconfigured) -> ConfigToolRow {
            ConfigViewModel.row(.codex, ToolConfig(
                provider: .codex, status: status, reason: reason, lastRun: now - 3600, nextAllowed: now - 1800,
                target: target), now: now)
        }
        #expect(row("codex was not found on the CLI search path").repair == .cliSearchPath)
        #expect(row("/bin/codex could not report its version: exited 1").repair == .cliSearchPath)
        #expect(row("Codex answered the wrong answer").repair == .rulesSource)
        let refused = TargetState(
            renderedAt: now, written: false, reason: "not rendered: /h/.codex/AGENTS.md is not written by Croisquessein",
            readsInPlace: false)
        #expect(row(nil, target: refused).repair == .generatedFiles)
        #expect(row(nil, target: refused).rerun == .needsRender)
        #expect(row(nil, status: .configured).repair == nil)
        #expect(row(nil, status: .configured).rerun == .allowed)
        #expect(ConfigViewModel.row(.codex, nil, now: now).rerun == .needsRender)
    }

    @MainActor @Test func aFailedCanaryInTheInboxOpensItsToolInConfiguration() throws {
        let state = try workspace()
        let entry = try #require(state.inbox.entries.first { $0.kind == .failedCanary })
        #expect(entry.target.surface == .toolHealth)
        let navigation = Navigation()
        navigation.open(entry.target)
        #expect(navigation.view == Navigation.configuration)
        #expect(ConfigViewModel.focus(navigation.item) == .codex)
        #expect(ConfigViewModel.focus("claude-code") == .claudeCode)
        #expect(ConfigViewModel.focus("Claude Code") == .claudeCode)
        #expect(ConfigViewModel.focus("B-26") == nil && ConfigViewModel.focus(nil) == nil)
        #expect(ToolHealthSection.anchor(.codex) != ToolHealthSection.anchor(.claudeCode))
    }

    // MARK: Repair and rerun

    @Test func aCorrectionAndPermittedRerunThroughEitherEntryRefreshesOneStatus() async throws {
        let bench = try await CheckBench.make()
        defer { Task { await bench.close() } }
        try await bench.start(searchFolders: [])
        // Codex's check from Configuration, with no folder searched: it fails, saying why.
        #expect(await bench.configuration.runCanary(.codex) == nil)
        var model = try await bench.model()
        let failed = try #require(model.tool(.codex))
        #expect(failed.status == .unconfigured && failed.repair == .cliSearchPath)
        #expect(model.tool(.claudeCode)?.status == .due)
        #expect(bench.canaryRuns == 0)

        // The correction is stored and the CLI found under it; the floor still holds the rerun.
        #expect(await bench.configuration.apply(.searchPath(CLISearchPath(folders: [bench.binaries.path]))) == nil)
        #expect(try await bench.setup().setup.searchPath.folders == [bench.binaries.path])
        model = try await bench.model()
        #expect(model.tool(.codex)?.rerun == .cooling(Canary.interval))
        // A rerun inside the floor reuses the failure: the reason stays in view and nothing runs.
        #expect(await bench.configuration.runCanary(.codex) == nil)
        model = try await bench.model()
        #expect(model.tool(.codex)?.status == .unconfigured)
        #expect(model.tool(.codex)?.reason == "codex was not found on the CLI search path")
        #expect(bench.canaryRuns == 0)

        // Once permitted, Configuration's rerun passes Codex alone.
        bench.clock.advance(by: .seconds(Canary.interval))
        #expect(await bench.configuration.runCanary(.codex) == nil)
        model = try await bench.model()
        #expect(model.tool(.codex)?.status == .configured && model.tool(.codex)?.repair == nil)
        #expect(model.tool(.claudeCode)?.status == .due)
        #expect(bench.canaryRuns == 1)

        // The account card's Run canary is the same check: it passes Claude Code alone.
        await bench.accounts.runCanary(.claudeCode)
        model = try await bench.model()
        #expect(model.tool(.claudeCode)?.status == .configured)
        #expect(model.tool(.codex)?.status == .configured)
        #expect(bench.canaryRuns == 2)
        #expect(model.attention == 0)
    }

    @Test func aRefusalKeepsTheErrorVisible() async throws {
        let transport = RefusingTransport()
        let actions = ServiceConfigActions(client: ServiceClient(connector: transport), refresh: {})
        let refusal = try #require(await actions.runCanary(.codex))
        #expect(refusal == "the store could not be written")
        #expect(await actions.apply(.searchPath(CLISearchPath(folders: ["/x"]))) == "the store could not be written")
        #expect(await transport.requests == [.runCanary(.codex), .setCLISearchPath(CLISearchPath(folders: ["/x"]))])
        let english = try localisation("en")
        #expect(WorkspaceStrings.rerunRefused(refusal, bundle: english)
            == "Not rerun: the store could not be written. The last result stays until a check passes.")

        // An engine with no checker refuses rather than silently doing nothing.
        let none = ConfigEngineActions(pipeline: nil, checker: nil)
        #expect(await none.runCanary(.codex) != nil)
        #expect(await none.apply(.searchPath(.standard)) != nil)

        // Typed text the setup cannot take is refused before it is sent, and the stored value stays.
        let setup = ConfigSetupModel(config: try workspace().config)
        #expect(setup.change("source.settle", to: "soon") == .failure(.seconds(typed: "soon")))
        #expect(setup.change("source.settle", to: "-1") == .failure(.seconds(typed: "-1")))
        #expect(setup.change("source.settle", to: "60") == nil)
        #expect(setup.change("unknown.field", to: "x") == nil)
        #expect(ConfigSetupModel.Refusal.seconds(typed: "soon").text(bundle: english).contains("soon"))

        // A checkout the service cannot use is refused with its reason, and the stored row stays.
        let bench = try await CheckBench.make(repositories: 1)
        defer { Task { await bench.close() } }
        await bench.service.start()
        let alpha = bench.repositories[0].clone.path
        #expect(await bench.configuration.apply(.checkout(repository: "example/alpha", folder: alpha)) == nil)
        let missing = bench.folder.appendingPathComponent("missing").path
        let refused = await bench.configuration.apply(.checkout(repository: "example/alpha", folder: missing))
        #expect(refused?.contains("missing") == true)
        #expect(try await bench.setup().setup.checkouts.map(\.folder) == [alpha])
    }

    // MARK: Project sources

    @Test func projectFieldsRoundTripForTwoDistinctProjects() async throws {
        let bench = try await CheckBench.make(repositories: 2)
        defer { Task { await bench.close() } }
        await bench.service.start()
        let actions = bench.configuration
        var setup = try await bench.setup()
        #expect(setup.known && setup.checkoutCount == 0 && setup.promptCount == 0)
        let typed: [(String, String)] = [
            ("work.queue", "fixture-queue --json"),
            ("work.decisions", "fixture-decisions --json"),
            ("work.writer", "decision-resolve --repo {repository} --id {decision} --ruling {ruling}"),
            ("worktree.root", bench.folder.appendingPathComponent("worktrees").path),
            ("prompt.slice", "Build {id}: {title}."),
            ("prompt.urgentDefect", "Fix {id}."),
            ("checkout.example/alpha", bench.repositories[0].clone.path),
            ("checkout.example/beta", bench.repositories[1].clone.path),
            ("source.settle", "30"),
            ("target.codexRules", "~/.codex/rules/AGENTS.md"),
        ]
        for (id, text) in typed {
            setup = try await bench.setup()
            // A checkout row the queue does not name yet is typed by its repository all the same.
            let change = try #require(setup.change(id, to: text), "\(id)")
            #expect(await actions.apply(try change.get()) == nil, "\(id)")
        }
        setup = try await bench.setup()
        let english = try localisation("en")
        let fields = Dictionary(uniqueKeysWithValues: (setup.projectGroups(bundle: english) + setup.toolGroups(bundle: english))
            .flatMap(\.fields).map { ($0.id, $0.value) })
        for (id, text) in typed {
            #expect(fields[id] == text, "\(id)")
        }
        #expect(setup.setup.checkouts.map(\.repository) == ["example/alpha", "example/beta"])
        #expect(setup.checkoutCount == 2 && setup.promptCount == 2)
        #expect(setup.setup.settings.settleSeconds == 30)
        // Text that is already stored sends nothing.
        #expect(setup.change("work.queue", to: "fixture-queue --json") == nil)
        #expect(setup.change("checkout.example/beta", to: bench.repositories[1].clone.path) == nil)
        // The state answer carries none of it: only the snapshot does.
        #expect(try await bench.client.state().config.setup == nil)
        // The fixture's setup survives encoding.
        let state = try workspace()
        let decoded = try JSONDecoder().decode(ConfigState.self, from: try JSONEncoder().encode(state.config))
        #expect(decoded == state.config)
        #expect(ConfigSetupModel(config: ConfigState()).known == false)
    }

    @MainActor @Test func theWindowAddsWhereTheAppFoundEachCLI() async throws {
        let bench = try await CheckBench.make()
        defer { Task { await bench.close() } }
        await bench.service.start()
        let window = MainWindowModel(client: bench.client)
        await window.reload()
        #expect(window.snapshot.config.setup?.clis == [])
        let found = [CLIEntry(provider: .codex, status: .found(path: "/fixture/codex", version: "0.0.2"))]
        window.discovered(found)
        #expect(window.snapshot.config.setup?.clis == found)
        await window.reload()
        #expect(window.snapshot.config.setup?.clis == found)
        var changed = 0
        window.setupChanged = { changed += 1 }
        let actions = try #require(window.configActions)
        #expect(await actions.apply(.worktrees(WorktreeSettings(root: "/fixture/worktrees"))) == nil)
        #expect(changed == 1)
        #expect(window.snapshot.config.setup?.worktrees.root == "/fixture/worktrees")
    }

    @MainActor @Test func settingsOpensConfigurationAndTheViewDrawsOutsideACapture() throws {
        let navigation = Navigation()
        ConfigurationShortcutSection.open(in: navigation)
        #expect(navigation.view == Navigation.configuration)
        let state = try workspace()
        for part in [ConfigPart.all, .health, .tools, .projects] {
            let view = ConfigView(snapshot: state, part: part).environment(\.navigation, navigation)
            let host = NSHostingView(rootView: view.frame(width: 1100, height: 700))
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width > 0)
        }
        let shortcut = NSHostingView(rootView: Form { ConfigurationShortcutSection {} })
        shortcut.layoutSubtreeIfNeeded()
        #expect(shortcut.fittingSize.height > 0)
    }

    // MARK: Languages

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyLabelReadsInEachLanguageWithItsCounts(locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        let language = Locale(identifier: locale)
        for key in WorkspaceStrings.configKeys {
            let value = WorkspaceStrings.text(key, bundle: bundle)
            #expect(value != key && !value.isEmpty, "\(locale): \(key)")
        }
        if locale != "en" {
            for key in ["workspace.config.health", "workspace.config.rerun", "workspace.config.tools",
                        "workspace.config.projects", "workspace.config.repair.cliSearchPath",
                        "workspace.config.shortcut.open"] {
                #expect(WorkspaceStrings.text(key, bundle: bundle) != WorkspaceStrings.text(key, bundle: english),
                        "\(locale): \(key)")
            }
        }
        let state = try workspace()
        let setup = ConfigSetupModel(config: state.config)
        var sentences = (setup.toolGroups(bundle: bundle) + setup.projectGroups(bundle: bundle))
            .flatMap { [$0.title] + $0.fields.flatMap { [$0.label] + [$0.note].compactMap { $0 } } }
        // A field with no prompt shows none; every prompt given is a sentence.
        sentences += (setup.toolGroups(bundle: bundle) + setup.projectGroups(bundle: bundle))
            .flatMap(\.fields).map(\.prompt).filter { !$0.isEmpty }
        sentences += setup.clis(bundle: bundle).map(\.text)
        sentences += Provider.allCases.flatMap { provider in
            [WorkspaceStrings.rerun(provider, bundle: bundle)]
                + ConfigRepair.allCases.map { WorkspaceStrings.repair($0, for: provider, bundle: bundle) }
        }
        sentences.append(WorkspaceStrings.rerunRefused("x", bundle: bundle))
        sentences.append(ConfigSetupModel.Refusal.seconds(typed: "soon").text(bundle: bundle))
        sentences.append(ConfigSetupModel.text(.versionUnreadable(path: "/p", problem: .printedNothing), bundle: bundle))
        for sentence in sentences {
            #expect(!sentence.contains("%@") && !sentence.contains("%lld") && !sentence.contains("%1$")
                    && !sentence.isEmpty, "\(locale): \(sentence)")
        }
        #expect(WorkspaceStrings.rerun(.codex, bundle: bundle).contains("Codex"))
        #expect(WorkspaceStrings.repair(.cliSearchPath, for: .codex, bundle: bundle).contains("Codex"))
        #expect(setup.clis(bundle: bundle)[0].text.contains("/opt/homebrew/bin/claude"))

        // Zero, one and many read differently wherever a count is shown.
        let counted: [(Int) -> String] = [
            { WorkspaceStrings.attention($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.settle($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.checkouts($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.prompts($0, bundle: bundle, locale: language) },
        ]
        for count in counted {
            let zero = count(0), one = count(1), many = count(6)
            #expect(zero != one && one != many && !zero.contains("0") && many.contains("6"),
                    "\(locale): \(zero) / \(one) / \(many)")
        }
    }

    // MARK: Captures

    @MainActor @Test func everyDesignedStateIsRegisteredForCapture() throws {
        let names = Set(ViewCatalog.entries.map(\.name))
        for name in ["workspace-154", "workspace-154-repair", "workspace-154-rerun", "workspace-154-passed",
                     "workspace-154-due", "workspace-154-refused", "workspace-154-projects"] {
            #expect(names.contains(name), "\(name)")
        }
        let state = try workspace()
        let corrected = Workspace154.corrected(state)
        let model = ConfigViewModel(config: corrected.config, now: corrected.now)
        #expect(model.tool(.codex)?.rerun == .allowed)
        #expect(corrected.config.setup?.cli(.codex)?.status != state.config.setup?.cli(.codex)?.status)
        let passed = Workspace154.passed(state)
        let after = ConfigViewModel(config: passed.config, now: passed.now)
        #expect(after.tool(.codex)?.status == .configured && after.tool(.claudeCode)?.status == .configured)
        #expect(!passed.inbox.entries.contains { $0.kind == .failedCanary })
        #expect(Workspace154.refused.checkRefusals[.codex] != nil && Workspace154.refused.fieldRefusals["source.settle"] != nil)
    }
}
