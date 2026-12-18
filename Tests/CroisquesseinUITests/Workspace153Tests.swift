import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-153.json")
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private let en = Locale(identifier: "en")

private func quote(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// Every write Accounts → Rules or a card hands on, kept in order.
private final class RecordingActions: AccountActions, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [String] = []
    var calls: [String] { lock.withLock { kept } }

    private func keep(_ call: String) { lock.withLock { kept.append(call) } }
    func setPaused(_ paused: Bool, for provider: Provider) async { keep("pause \(provider.rawValue)") }
    func setRules(_ rule: AccountRule, limits: SessionLimits, for provider: Provider) async {
        keep("rules \(provider.rawValue) \(rule.reservePercent)")
    }
    func runCanary(_ provider: Provider) async { keep("canary \(provider.rawValue)") }
    func setAccountOrder(_ order: AccountOrder) async { keep("order \(AccountOrderSection.ranked(order).map(\.rawValue))") }
    func setUsageSources(_ sources: UsageSettings) async { keep("sources \(sources.codexSessions)") }
}

/// The service in process, started, over a temporary home, with Codex's usage read from a sessions
/// folder the test writes and its setup check passed: the isolated harness of WORKSPACE.md.
private struct UsageBench {
    let folder: URL
    let clock = ManualClock()
    let store: Store
    let service: RunService
    let connector: InProcessServiceConnector
    var client: ServiceClient { ServiceClient(connector: connector) }
    var home: URL { folder.appendingPathComponent("home") }
    var sessions: URL { home.appendingPathComponent("sessions") }

    init() async throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-153-\(UUID().uuidString)", isDirectory: true)
        let storeFolder = folder.appendingPathComponent("store")
        store = try Store(folder: storeFolder)
        service = RunService(folder: storeFolder, clock: clock, home: folder.appendingPathComponent("home"),
                             processRunner: FakeProcessRunner { _ in .exits(127, stderr: "no CLI here") })
        connector = InProcessServiceConnector(service: service)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let value = CanaryValue("cq-fixture")
        try await store.recordCanaryRender(value, for: .codex, at: clock.now)
        try await store.recordCanaryResult(
            CanaryResult(ranAt: clock.now, asked: value.value, answer: value.value, passed: true, reason: nil),
            for: .codex)
        await service.start()
    }

    /// Codex's five-hour window at `percent`, as its sessions log reports it.
    func codexUsed(_ percent: Int) throws {
        let line = """
            {"timestamp":"\(ISO8601Text.text(clock.now))","payload":{"rate_limits":{"primary":{"used_percent":\(percent),"window_minutes":300,"resets_in_seconds":7200}}}}
            """
        try Data(line.utf8).write(to: sessions.appendingPathComponent("usage.jsonl"))
    }

    func close() async {
        await service.stop()
        try? FileManager.default.removeItem(at: folder)
    }
}

/// The service in process over a queue file with both fake CLIs and one checkout, as Workspace139
/// reviews a start: enough for the dispatcher's automatic choice, which a review never launches.
private struct ReviewBench {
    static let alpha = "example/alpha"
    let repo: TempRepo
    let service: RunService
    let client: ServiceClient

    static func make() async throws -> ReviewBench {
        let repo = try await TempRepo.make()
        let home = repo.folder.appendingPathComponent("home")
        let bin = repo.folder.appendingPathComponent("bin")
        let folder = repo.folder.appendingPathComponent("store")
        let store = try Store(folder: folder)
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for provider in Provider.allCases {
            let executable = provider.executableName
            let script = """
                #!/bin/sh
                exec \(quote(fixtureBin.appendingPathComponent(executable).path)) "$@"
                """
            let wrapper = bin.appendingPathComponent(executable)
            try Data(script.utf8).write(to: wrapper)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
            let value = CanaryValue("cq-fixture")
            try await store.recordCanaryRender(value, for: provider, at: clock.now - 600)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: clock.now - 300, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
        let queueFile = repo.folder.appendingPathComponent("queue.json")
        let row: [String: Any] = [
            "id": "alpha.S-153", "displayID": "S-153", "title": "Edit account rules from one place",
            "repository": alpha, "class": 2, "version": "v1.4.0", "lane": "WORKSPACE", "tier": 2,
            "landing": "origin/master", "brief": "docs/slices/S-153.md", "skill": "do-slice",
        ]
        let queue: [String: Any] = ["format": 1, "currentVersion": "v1.4.0", "items": [row]]
        try JSONSerialization.data(withJSONObject: queue, options: [.sortedKeys]).write(to: queueFile)
        let service = RunService(folder: folder, clock: clock, home: home, checkoutGit: repo.git)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        let command = quote(fixtureBin.appendingPathComponent("queue").path) + " " + quote(queueFile.path)
        _ = try await client.send(.setCLISearchPath(CLISearchPath(folders: [bin.path])))
        _ = try await client.send(.setWorktreeSettings(WorktreeSettings(root: repo.worktreeRoot.path)))
        _ = try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: command)))
        _ = try await client.send(.setCheckout(repository: alpha, folder: repo.clone.path))
        _ = try await client.send(.setPromptSettings(PromptSettings(templates: [.slice: "Work on {id}: {title}."])))
        await service.start()
        await service.liveState().settled()
        return ReviewBench(repo: repo, service: service, client: client)
    }

    /// The account an automatic review of the bench's one row would take, or nil for none.
    func automaticChoice() async throws -> Provider? {
        let answer = try await client.work(.review(item: "alpha.S-153", repository: Self.alpha, account: nil))
        guard case .reviewed(let preview) = answer else {
            Issue.record("Expected a review, got \(answer)")
            throw CancellationError()
        }
        #expect(preview.choice == .automatic)
        return preview.account
    }
}

/// S-153: usage sources, limits and selection order live in Accounts → Rules, each rule with one
/// editor, and a reserve changed from a card is the rule Rules shows.
/// Lines logged from any task.
private final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [String] = []
    var all: [String] { lock.withLock { kept } }
    func append(_ line: String) { lock.withLock { kept.append(line) } }
}

/// A usage source that counts its reads, so a test can show a rule change reads none.
private final class CountingSource: UsageSource, @unchecked Sendable {
    let provider: Provider = .codex
    private let lock = NSLock()
    private var count = 0
    private let snapshot: UsageSnapshot

    init(fiveHour: Double, at time: Date) {
        snapshot = UsageSnapshot(
            provider: .codex, source: .reported, observedAt: time,
            windows: [UsageWindow(kind: .fiveHour, usedPercent: fiveHour, resetsAt: time.addingTimeInterval(3600))])
    }

    var reads: Int { lock.withLock { count } }

    func read() async -> UsageRead {
        lock.withLock { count += 1 }
        return .snapshot(snapshot)
    }
}

@Suite(.serialized) @MainActor struct Workspace153Tests {
    // MARK: Done when

    @Test func aReserveChangedFromACardIsTheRuleRulesShowsAndEligibilityFollowsAfterRefresh() async throws {
        let bench = try await UsageBench()
        defer { Task { await bench.close() } }
        try bench.codexUsed(72)
        let window = MainWindowModel(client: bench.client)
        await window.reload()
        let actions = try #require(window.accountActions)
        // The sources are set through Accounts → Rules, and the ledger reads them at once.
        await actions.setUsageSources(UsageSettings(claudeStatusFile: "", codexSessions: bench.sessions.path))
        await bench.service.liveState().settled()
        await window.reload()
        let english = try localisation("en")

        func codex() throws -> (card: AccountCardModel, rules: AccountCardModel) {
            let model = AccountRulesModel(snapshot: window.snapshot)
            return (try #require(AccountsViewModel(snapshot: window.snapshot).card(.codex)), try #require(model.card(.codex)))
        }
        var shown = try codex()
        #expect(shown.card.window(.fiveHour)?.usedPercent == 72)
        #expect(shown.rules.rule.reservePercent == 85)
        #expect(!shown.card.readiness.reasons.contains { if case .reserve = $0 { true } else { false } })

        // An invalid edit says why and stores nothing: the reserve and the eligibility stay.
        var refused = AccountRulesDraft(shown.card)
        #expect(refused.enterReserve("120") == .reserve(typed: "120"))
        #expect(refused.reservePercent == 85 && !refused.canSave)
        #expect(WorkspaceStrings.refusal(try #require(refused.refusal), kept: refused.reservePercent, bundle: english,
                                         locale: en) == "Enter the reserve as a whole percentage from 0 to 100. It stays at 85%.")
        await refused.save(with: actions)
        await window.reload()
        #expect(try codex().rules.rule.reservePercent == 85)
        #expect(try await bench.client.state().accountRules[.codex].reservePercent == 85)

        // From the card: 70%. Rules shows the same rule, and Codex is now above its reserve.
        var draft = AccountRulesDraft(shown.card)
        draft.enterReserve("70")
        await draft.save(with: actions)
        shown = try codex()
        #expect(shown.card.rule.reservePercent == 70 && shown.rules.rule == shown.card.rule)
        #expect(AccountRulesModel.lines(shown.rules, bundle: english, locale: en).first?.value == "70%")
        #expect(shown.card.readiness.reasons.contains(.reserve(window: .fiveHour, usedPercent: 72, reservePercent: 70)))

        // The menu bar's copy, read again, is the same stored rule.
        let menu = MenuBarModel(client: bench.client)
        await menu.reload()
        #expect(menu.accountRules[.codex].reservePercent == 70)

        // Back to 80% from Rules: the refusal clears on the next refresh.
        var again = AccountRulesDraft(shown.rules)
        again.reservePercent = 80
        await again.save(with: actions)
        #expect(try codex().card.readiness.reasons.allSatisfy { if case .reserve = $0 { false } else { true } })
    }

    /// A rule change is judged against the figures already read: the write never waits on a
    /// source, which over a large Codex sessions folder can take minutes.
    @Test func aRuleChangeIsJudgedFromFiguresAlreadyReadWithoutReadingASource() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-153-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = ManualClock()
        let store = try Store(folder: folder)
        let source = CountingSource(fiveHour: 72, at: clock.now)
        let ledger = try await Ledger(store: store, sources: [source], clock: clock)
        await ledger.refresh()
        #expect(source.reads == 1)
        #expect(await ledger.state.account(.codex)?.eligibility.mayTakeWork == true)

        try await store.setAccountRules(AccountRules(codex: AccountRule(reservePercent: 70)))
        await ledger.reassess()
        #expect(source.reads == 1)
        let refusals = await ledger.state.account(.codex)?.eligibility.refusals ?? []
        #expect(refusals.contains(.reserve(window: .fiveHour, usedPercent: 72, reservePercent: 70)))
        await store.close()
    }

    /// The engine's own actions store the order and sources Rules hands them, and a write the
    /// store refuses is logged and stores nothing.
    @Test func theEngineStoresOrderAndSourcesAndLogsAWriteItCannotMake() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-153-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder)
        let lines = LockedLines()
        let actions = AccountEngineActions(store: store, checker: nil) { lines.append($0) }
        let order = AccountOrder(places: [.claudeCode: 1, .codex: 2])
        let sources = UsageSettings(claudeStatusFile: "~/status.json", codexSessions: "~/sessions")
        await actions.setAccountOrder(order)
        await actions.setUsageSources(sources)
        #expect(try await store.accountOrder() == order)
        #expect(try await store.usageSettings() == sources)
        #expect(lines.all.isEmpty)

        await store.close()
        await actions.setAccountOrder(.standard)
        await actions.setUsageSources(UsageSettings())
        #expect(lines.all.count == 2)
        #expect(lines.all.first?.hasPrefix("Could not set the account order from Accounts: ") == true)
        #expect(lines.all.last?.hasPrefix("Could not set the usage sources from Accounts: ") == true)
    }

    /// The window's own bodies, outside a capture: Accounts with Rules below its cards and the
    /// rules sheet with its typed reserve field, a refusal showing, both draw.
    @MainActor
    @Test func accountsAndTheSheetDrawOutsideACapture() async throws {
        let snapshot = try workspace()
        let accounts = ImageRenderer(content: AccountsView(snapshot: snapshot).frame(width: 1280, height: 2400))
        #expect(accounts.nsImage != nil)
        let model = AccountRulesModel(accounts: AccountsViewModel(snapshot: snapshot), rules: snapshot.rules)
        let card = try #require(model.card(.codex))
        var draft = AccountRulesDraft(card)
        draft.enterReserve("120")
        let sheet = ImageRenderer(content: AccountRulesSheet(card: card, draft: draft, onCancel: {}, onSave: { _ in })
            .frame(width: 520, height: 720))
        #expect(sheet.nsImage != nil)
        let settings = ImageRenderer(content: AccountRulesShortcutSection {}.frame(width: 600, height: 200))
        #expect(settings.nsImage != nil)
    }

    @Test func aTypedReserveIsTakenOnlyAsAWholePercentageFrom0To100() {
        var draft = AccountRulesDraft(provider: .codex, rule: AccountRule(reservePercent: 85), limits: SessionLimits())
        for typed in ["120", "-5", "abc", "", "7.5", "101 %", "12345678901234567890"] {
            #expect(draft.enterReserve(typed) == .reserve(typed: typed), "\(typed)")
            #expect(draft.reservePercent == 85 && !draft.canSave, "\(typed)")
        }
        for (typed, value) in [("70", 70), (" 0 ", 0), ("100%", 100), ("80 %", 80), ("７５", 75), ("٩٠", 90)] {
            #expect(draft.enterReserve(typed) == nil, "\(typed)")
            #expect(draft.reservePercent == value && draft.canSave, "\(typed)")
        }
        // The stepper replaces a refused typed value.
        draft.enterReserve("nope")
        draft.reservePercent = 60
        #expect(draft.refusal == nil && draft.reservePercent == 60)
    }

    // MARK: One editor, two entries

    @Test func cancellingFromEitherEntryLeavesTheOtherUnchangedAndOneEditorStaysOpen() async throws {
        let state = try workspace()
        let accounts = AccountsViewModel(snapshot: state)
        let rules = AccountRulesModel(accounts: accounts, rules: state.rules)
        let recording = RecordingActions()
        for provider in Provider.allCases {
            let card = try #require(accounts.card(provider))
            let listed = try #require(rules.card(provider))
            // Both entries read the same stored rule and open the same editor over it.
            #expect(listed.rule == card.rule && listed.limits == card.limits)
            #expect(AccountRulesDraft(listed) == AccountRulesDraft(card))
        }

        // Opened from a card, Edit rules in Rules keeps that editor and its unsaved edit.
        let fromCard = AccountRulesEditor.open(.codex, from: .card, over: nil)
        #expect(fromCard.entry == .card && fromCard.id == "codex")
        #expect(AccountRulesEditor.open(.claudeCode, from: .rules, over: fromCard) == fromCard)
        let fromRules = AccountRulesEditor.open(.claudeCode, from: .rules, over: nil)
        #expect(fromRules.entry == .rules && fromRules.provider == .claudeCode)

        // Cancel stores nothing, from either entry: the other shows what it showed.
        var edited = AccountRulesDraft(try #require(rules.card(.codex)))
        edited.reservePercent = 40
        edited.weeklyPacing = false
        // (Cancel discards the draft; nothing is handed to the actions.)
        #expect(recording.calls.isEmpty)
        let reread = AccountRulesModel(snapshot: state)
        #expect(reread == rules)
        #expect(try #require(AccountsViewModel(snapshot: state).card(.codex)).rule.reservePercent == 85)
        // Saving hands one write to the actions, whichever entry opened it.
        await edited.save(with: recording)
        #expect(recording.calls == ["rules codex 40"])
    }

    @Test func rulesListsTheSameValuesTheCardShowsWithUnsetLimitsNotSet() throws {
        let state = try workspace()
        let english = try localisation("en")
        let rules = AccountRulesModel(snapshot: state)
        #expect(rules.cards.map(\.provider) == [.claudeCode, .codex])
        let codex = try #require(rules.card(.codex))
        #expect(AccountRulesModel.lines(codex, bundle: english, locale: en).map { "\($0.name): \($0.value)" } == [
            "Reserve: 85%", "Weekly pacing: On", "Five-hour capacity guess, in tokens: 1,200,000 tokens",
            "Weekly capacity guess, in tokens: 4,000,000 tokens", "Maximum length: 1 hour, 30 minutes",
            "Maximum turns: 200 turns", "Child agents: at most 1",
        ])
        let claude = try #require(rules.card(.claudeCode))
        let unset = AccountRulesModel.lines(claude, bundle: english, locale: en).filter { !$0.isSet }
        #expect(unset.map(\.id) == ["guess.five-hour", "maxLength", "maxTurns", "childAgents"])
        #expect(unset.allSatisfy { $0.value == "not set" })
    }

    // MARK: Order and sources

    @Test func aUsageSourceAndAccountOrderSaveReopenAndSteerTheAutomaticChoiceWhenEligible() async throws {
        let bench = try await ReviewBench.make()
        defer { Task { await bench.service.stop() } }
        let window = MainWindowModel(client: bench.client)
        await window.reload()
        let actions = try #require(window.accountActions)
        #expect(AccountRulesModel(snapshot: window.snapshot).order == .standard)
        #expect(try await bench.automaticChoice() == .codex) // Codex first by default

        let sources = UsageSettings(claudeStatusFile: "~/status/claude.json", codexSessions: "")
        let order = AccountOrder(places: [.claudeCode: 1, .codex: 2])
        await actions.setUsageSources(sources)
        await actions.setAccountOrder(order)

        // Reopened over a new connection, Rules shows what was stored, and so does the menu bar.
        let reopened = MainWindowModel(client: ServiceClient(connector: InProcessServiceConnector(service: bench.service)))
        await reopened.reload()
        let rules = AccountRulesModel(snapshot: reopened.snapshot)
        #expect(rules.sources == sources && rules.order == order)
        #expect(rules.ranked == [.claudeCode, .codex])
        let menu = MenuBarModel(client: bench.client)
        await menu.reload()
        #expect(menu.usageSettings == sources && menu.accountOrder == order)

        // The automatic preview follows the order while Claude Code is eligible, and skips it when not.
        #expect(try await bench.automaticChoice() == .claudeCode)
        await actions.setPaused(true, for: .claudeCode)
        #expect(try await bench.automaticChoice() == .codex)
    }

    @Test func rulesHandsOnOnlyChangesAndRanksTiesInListOrder() async {
        let sources = UsageSettings(claudeStatusFile: "~/.claude/s.json", codexSessions: "~/.codex/sessions")
        #expect(UsageSettingsSection.saving(sources, claudeStatusFile: " ~/.claude/s.json ") == nil)
        #expect(UsageSettingsSection.saving(sources, codexSessions: "  ")
                == UsageSettings(claudeStatusFile: "~/.claude/s.json", codexSessions: ""))
        #expect(UsageSettingsSection.saving(sources, claudeStatusFile: "/tmp/status.json")?.claudeStatusFile
                == "/tmp/status.json")

        #expect(AccountOrderSection.ranked(.standard) == [.codex, .claudeCode])
        #expect(AccountOrderSection.tied(.standard) == 0)
        let tied = AccountOrder(places: [.claudeCode: 1, .codex: 1])
        #expect(AccountOrderSection.ranked(tied) == [.claudeCode, .codex] && AccountOrderSection.tied(tied) == 2)
        // A shared first place names no first account: the tie note says how it is broken.
        #expect(AccountOrderSection.first(.standard) == .codex)
        #expect(AccountOrderSection.first(tied) == nil)
        #expect(AccountOrderSection.first(AccountOrder(places: [.claudeCode: 2, .codex: 2])) == nil)
        // An account with no place goes last.
        #expect(AccountOrderSection.ranked(AccountOrder(places: [.codex: 2])) == [.codex, .claudeCode])

        let recording = RecordingActions()
        await recording.setAccountOrder(tied)
        #expect(recording.calls == [#"order ["claude-code", "codex"]"#])
    }

    @Test func aStateWithoutOrderOrSourcesShowsTheDefaultsAndTheFixtureRoundTrips() throws {
        let state = try workspace()
        #expect(state.rules.order == AccountOrder(places: [.claudeCode: 1, .codex: 2]))
        #expect(state.rules.sources?.codexSessions == "~/Work/codex-sessions")
        #expect(state.rules.limits(for: .codex) == SessionLimits(maxMinutes: 90, maxTurns: 200, maxChildAgents: 1))
        let decoded = try JSONDecoder().decode(AccountRulesState.self, from: JSONEncoder().encode(state.rules))
        #expect(decoded == state.rules)

        let bare = try JSONDecoder().decode(AccountRulesState.self, from: Data("{}".utf8))
        #expect(bare.order == nil && bare.sources == nil)
        var older = state
        older.rules = bare
        let rules = AccountRulesModel(snapshot: older)
        #expect(rules.order == .standard && rules.sources == UsageSettings())
        #expect(!String(decoding: try JSONEncoder().encode(bare), as: UTF8.self).contains("order"))
    }

    // MARK: The Settings shortcut

    @Test func settingsShortcutsReuseTheStoredValuesAndOpenAccountsAtRules() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-153-menu-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let menu = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await menu.reload()
        let order = AccountOrder(places: [.claudeCode: 1, .codex: 2])
        await menu.setAccountOrder(order).value
        #expect(menu.window.snapshot.rules.order == order)
        let sources = UsageSettings(claudeStatusFile: "/tmp/status.json", codexSessions: "")
        await menu.setUsageSettings(sources).value
        #expect(menu.window.snapshot.rules.sources == sources)
        var rules = menu.accountRules
        rules[.codex].reservePercent = 60
        await menu.setAccountRules(rules).value
        #expect(menu.window.snapshot.rules.usage[.codex].reservePercent == 60)
        #expect(AccountRulesModel(snapshot: menu.window.snapshot).card(.codex)?.rule.reservePercent == 60)

        let navigation = Navigation()
        AccountRulesShortcutSection.open(in: navigation)
        #expect(navigation.view == "accounts" && navigation.item == AccountRulesPanel.anchor)
    }

    // MARK: Languages

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyLabelReadsInEachLanguageWithItsCounts(locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        let language = Locale(identifier: locale)
        for key in WorkspaceStrings.rulesKeys {
            let value = WorkspaceStrings.text(key, bundle: bundle)
            #expect(value != key && !value.isEmpty, "\(locale): \(key)")
        }
        if locale != "en" {
            for key in ["workspace.rules.title", "workspace.rules.detail", "workspace.rules.limits", "workspace.rules.edit",
                        "workspace.rules.order", "workspace.rules.sources", "workspace.rules.shortcut.open"] {
                #expect(WorkspaceStrings.text(key, bundle: bundle) != WorkspaceStrings.text(key, bundle: english),
                        "\(locale): \(key)")
            }
        }
        let state = try workspace()
        let rules = AccountRulesModel(snapshot: state)
        var sentences = Provider.allCases.flatMap { provider in
            [WorkspaceStrings.editRules(provider, bundle: bundle), WorkspaceStrings.orderFirst(provider, bundle: bundle)]
        }
        sentences += rules.cards.flatMap { AccountRulesModel.lines($0, bundle: bundle, locale: language) }
            .flatMap { [$0.name, $0.value] }
        sentences.append(WorkspaceStrings.tokens(1_200_000, bundle: bundle, locale: language))
        sentences.append(WorkspaceStrings.refusal(.reserve(typed: "120"), kept: 85, bundle: bundle, locale: language))
        sentences.append(AccountsStrings.string("accounts.sheet.footer", bundle: bundle))
        for sentence in sentences {
            #expect(!sentence.contains("%@") && !sentence.contains("%lld") && !sentence.isEmpty, "\(locale): \(sentence)")
        }
        #expect(WorkspaceStrings.editRules(.codex, bundle: bundle).contains("Codex"))
        #expect(WorkspaceStrings.refusal(.reserve(typed: "x"), kept: 85, bundle: bundle, locale: language).contains("85"))
        // The rules sheet points at Accounts → Rules now, not Settings.
        #expect(!AccountsStrings.string("accounts.sheet.footer", bundle: english).contains("Settings"))

        // Zero, one and many read differently wherever a count is shown.
        let counted: [(Int) -> String] = [
            { WorkspaceStrings.tied($0, bundle: bundle, locale: language) },
            { AccountsStrings.maxTurns(SessionLimits(maxTurns: $0 == 0 ? nil : $0), bundle: bundle, locale: language) },
        ]
        for count in counted {
            let zero = count(0), one = count(1), many = count(6)
            #expect(zero != one && one != many && !zero.contains("0") && many.contains("6"),
                    "\(locale): \(zero) / \(one) / \(many)")
        }
    }

    // MARK: Captures

    @Test func everyDesignedStateIsRegisteredForCapture() {
        let names = Set(ViewCatalog.entries.map(\.name))
        for name in ["workspace-153", "workspace-153-rules", "workspace-153-sheet", "workspace-153-refused",
                     "workspace-153-tied"] {
            #expect(names.contains(name), "\(name)")
        }
        let refused = Workspace153.refused((try? workspace()) ?? .empty)
        #expect(refused.refusal == .reserve(typed: "120") && refused.reservePercent == 85)
    }
}
