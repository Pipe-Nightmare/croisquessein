import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

private let rulesState = Repository.fixture("state/accounts-rules.json")

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }
private let utc = TimeZone(identifier: "UTC")!
private let english = Locale(identifier: "en")
/// Thursday 14:12. Codex's five-hour window is at 72% and resets at 16:30.
private let now = date("2026-12-10T14:12:00Z")

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// Some locales put a no-break space between a number and its unit; compare plain spaces.
private func plain(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
}

/// A fresh temporary folder, removed when the test ends.
private struct TempFolder: ~Copyable {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-account-actions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Codex reporting 72% of its five-hour window and 20% of its week, behind its weekly pace.
private struct CodexAt72: UsageSource {
    let provider = Provider.codex
    func read() async -> UsageRead {
        .snapshot(UsageSnapshot(provider: .codex, source: .reported, observedAt: now, windows: [
            UsageWindow(kind: .fiveHour, usedPercent: 72, resetsAt: date("2026-12-10T16:30:00Z")),
            UsageWindow(kind: .weekly, usedPercent: 20, resetsAt: date("2026-12-15T12:00:00Z")),
        ]))
    }
}

/// Every line the actions logged.
private final class LogLines: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [String] = []
    var lines: [String] { lock.withLock { kept } }
    func append(_ line: String) { lock.withLock { kept.append(line) } }
}

/// A store, a ledger over Codex's source, a manual clock, a canary checker with no CLI and the
/// card's engine actions over them, logging into `log`.
private struct Bench {
    let store: Store
    let ledger: Ledger
    let clock = ManualClock(now: now)
    let checker: CanaryChecker
    let log = LogLines()
    let actions: AccountEngineActions

    init(in folder: URL) async throws {
        store = try Store(folder: folder.appendingPathComponent("store"))
        ledger = try await Ledger(store: store, sources: [CodexAt72()], probes: [], clock: clock)
        checker = CanaryChecker(store: store, clock: clock, adapters: [], scratch: folder)
        let log = log
        actions = AccountEngineActions(store: store, checker: checker) { log.append($0) }
    }

    /// The Accounts view as the stored state draws it now, with `sessions` running.
    func model(sessions: [AccountSession] = []) async throws -> AccountsViewModel {
        AccountsViewModel(
            ledger: await ledger.refresh(), config: try await store.configState(), now: clock.now, sessions: sessions,
            accounts: AccountsState(accounts: try await store.accounts()),
            rules: AccountRulesState(usage: try await store.accountRules(), limits: try await store.runawaySettings().accounts))
    }

    func card(_ provider: Provider = .codex, sessions: [AccountSession] = []) async throws -> AccountCardModel {
        try #require(try await model(sessions: sessions).card(provider))
    }
}

@Suite struct AccountActionsTests {
    // MARK: Reserve

    @Test func settingCodexsReserveTo70MovesItsMarkAndRefusesTheNextDecisionAt72() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        let before = try await bench.card()
        #expect(before.rule.reservePercent == AccountRule.defaultReservePercent)
        #expect(before.reserveMark == 0.85)
        #expect(before.window(.fiveHour)?.usedPercent == 72)
        // At the default 85%, 72% leaves Codex free to take work as far as its usage goes.
        #expect(await bench.ledger.eligibility(for: .codex).mayTakeWork)

        var draft = AccountRulesDraft(before)
        draft.reservePercent = 70
        await draft.save(with: bench.actions)

        let after = try await bench.card()
        #expect(after.rule.reservePercent == 70)
        #expect(after.reserveMark == 0.7)
        let decision = await bench.ledger.accountEligibility(for: .codex)
        #expect(decision.refusals.contains(.reserve(window: .fiveHour, usedPercent: 72, reservePercent: 70)))
        #expect(bench.log.lines == [
            "Codex rules set from its card: reserve 85% → 70%; they apply from the next eligibility decision",
        ])
        // The other account's rules are untouched.
        #expect(try await bench.card(.claudeCode).rule == AccountRule())
    }

    @Test func theReserveIsHeldBetween0And100() {
        var draft = AccountRulesDraft(provider: .codex, rule: AccountRule(), limits: SessionLimits())
        draft.reservePercent = 140
        #expect(draft.reservePercent == 100)
        draft.reservePercent = -5
        #expect(draft.reservePercent == 0)
    }

    // MARK: Session limits

    @Test func aMaximumSessionLengthShowsOnTheCardAndClearingItReadsNotSet() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        let bundle = try localisation("en")
        let fresh = try await bench.card()
        #expect(AccountsStrings.maxLength(fresh.limits, bundle: bundle, locale: english) == "not set")
        #expect(AccountsStrings.maxTurns(fresh.limits, bundle: bundle, locale: english) == "not set")
        #expect(AccountsStrings.childAgents(fresh.limits, bundle: bundle, locale: english) == "not set")

        var draft = AccountRulesDraft(fresh)
        draft.maxMinutes = 90
        draft.maxTurns = 200
        await draft.save(with: bench.actions)
        let set = try await bench.card()
        #expect(set.limits == SessionLimits(maxMinutes: 90, maxTurns: 200))
        #expect(plain(AccountsStrings.maxLength(set.limits, bundle: bundle, locale: english)) == "1 hour, 30 minutes")
        #expect(AccountsStrings.maxTurns(set.limits, bundle: bundle, locale: english) == "200 turns")
        // S-24's rule reads the same stored limits the card shows.
        let stored = try await bench.store.runawaySettings().limits(for: .codex)
        #expect(SessionCeilingRule(limits: stored).maxMinutes == 90)

        draft = AccountRulesDraft(set)
        draft.maxMinutes = nil
        await draft.save(with: bench.actions)
        let cleared = try await bench.card()
        #expect(cleared.limits.maxMinutes == nil)
        #expect(AccountsStrings.maxLength(cleared.limits, bundle: bundle, locale: english) == "not set")
        #expect(SessionCeilingRule(limits: try await bench.store.runawaySettings().limits(for: .codex)).lengthStatus
            == "not set")
        #expect(bench.log.lines.last == "Codex rules set from its card: maximum length 90 minutes → not set; "
            + "they apply from the next eligibility decision")
    }

    @Test func aZeroOrNegativeLimitClearsItButNoChildAgentsIsALimit() {
        var draft = AccountRulesDraft(provider: .codex, rule: AccountRule(), limits: SessionLimits(maxMinutes: 30))
        draft.maxMinutes = 0
        draft.maxTurns = -3
        draft.maxChildAgents = 0
        #expect(draft.limits == SessionLimits(maxChildAgents: 0))
        draft.maxChildAgents = -1
        #expect(draft.limits.maxChildAgents == nil)
        draft.setCapacityGuess(0, for: .fiveHour)
        #expect(draft.capacityGuess(.fiveHour) == nil)
    }

    @Test func theTurnAndChildAgentValuesReadInEnglish() throws {
        let bundle = try localisation("en")
        #expect(AccountsStrings.maxTurns(SessionLimits(maxTurns: 1), bundle: bundle, locale: english) == "1 turn")
        #expect(AccountsStrings.childAgents(SessionLimits(maxChildAgents: 2), bundle: bundle, locale: english)
            == "at most 2")
    }

    // MARK: Pause and resume

    @Test func pauseAndResumeChangeTheAccountAreLoggedAndStopNoRunningSession() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        let running = [AccountSession(provider: .codex, isRunning: true)]
        #expect(try await bench.card(sessions: running).paused == false)

        await bench.actions.setPaused(true, for: .codex)
        let paused = try await bench.card(sessions: running)
        #expect(paused.paused)
        #expect(AccountsStrings.pauseTitle(paused, bundle: try localisation("en")) == "Resume")
        // The pause refuses new work; the session already running is still counted as running.
        #expect(paused.workersInUse == 1)
        #expect(await bench.ledger.accountEligibility(for: .codex).refusals.first == .paused)
        #expect(try await bench.card(.claudeCode).paused == false)

        await bench.actions.setPaused(false, for: .codex)
        let resumed = try await bench.card(sessions: running)
        #expect(!resumed.paused)
        #expect(resumed.workersInUse == 1)
        #expect(!(await bench.ledger.accountEligibility(for: .codex).refusals.contains(.paused)))
        #expect(bench.log.lines == [
            "Codex paused from its card; running sessions carry on",
            "Codex resumed from its card",
        ])
    }

    @Test func aWriteThatFailsIsLoggedAndLeavesTheStoredValue() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        await bench.store.close()
        await bench.actions.setPaused(true, for: .codex)
        await bench.actions.setRules(AccountRule(reservePercent: 10), limits: SessionLimits(), for: .codex)
        #expect(bench.log.lines.count == 2)
        #expect(bench.log.lines[0].hasPrefix("Could not pause Codex from its card: "))
        #expect(bench.log.lines[1].hasPrefix("Could not set the rules of Codex from its card: "))
    }

    // MARK: Run canary

    @Test func runCanaryInsideThe30MinuteLimitIsDisabledAndSaysWhenTheNextIsAllowed() throws {
        let model = AccountsViewModel(snapshot: try CroisquesseinSnapshot.decode(from: Data(contentsOf: rulesState)))
        let bundle = try localisation("en")
        // Codex's last canary started at 14:00, 12 minutes before the snapshot's 14:12.
        let codex = try #require(model.card(.codex)).canary
        #expect(!codex.isEnabled)
        #expect(codex.nextAllowed == date("2026-12-10T14:30:00Z"))
        let british = Locale(identifier: "en_GB")
        #expect(AccountsStrings.nextCanary(codex, now: model.now, bundle: bundle, locale: british, timeZone: utc)
            .map(plain) == "Next canary at 14:30, in 18 minutes")
        // Claude Code's started at 09:00: the button may ask and says nothing more.
        let claude = try #require(model.card(.claudeCode)).canary
        #expect(claude.isEnabled)
        #expect(AccountsStrings.nextCanary(claude, now: model.now, bundle: bundle) == nil)
        // At the moment the limit ends, the button may ask again.
        #expect(AccountCanaryButton(nextAllowed: codex.nextAllowed, now: date("2026-12-10T14:30:00Z")).isEnabled)
        // Without a "now" the limit cannot be judged here; the checker keeps it.
        #expect(AccountCanaryButton(nextAllowed: codex.nextAllowed, now: nil).isEnabled)
    }

    @Test func runCanaryAsksTheCheckerWhichLaunchesNothingInsideTheLimit() async throws {
        let folder = try TempFolder()
        let bench = try await Bench(in: folder.url)
        await bench.actions.runCanary(.codex)
        _ = try await bench.checker.rotate(for: [.codex])
        await bench.actions.runCanary(.codex)
        bench.clock.advance(by: .seconds(10 * 60))
        await bench.actions.runCanary(.codex)
        #expect(bench.log.lines == [
            "Codex canary from its card: not run, no canary has been rendered",
            "Codex canary from its card: failed: Codex's CLI was not found",
            "Codex canary from its card: not run, the last one started under 30 minutes ago",
        ])
        let card = try await bench.card()
        #expect(!card.canary.isEnabled)
        #expect(card.canary.nextAllowed == now.addingTimeInterval(Canary.interval))
        #expect(card.canary.remaining.map { Int($0.rounded()) } == 20 * 60)
    }

    // MARK: Settings and the sheet

    @Test func theSheetAndSettingsReadAndWriteTheSameStoredValue() async throws {
        let folder = try TempFolder()
        let service = RunService(folder: folder.url.appendingPathComponent("store"))
        let bench = try await Bench(in: folder.url)
        // Settings → Account rules writes through the run service.
        var rules = AccountRules()
        rules[.codex] = AccountRule(reservePercent: 60, weeklyPacing: false, fiveHourCapacityGuess: 900_000)
        _ = await service.handle(.setAccountRules(rules))
        // The sheet opens on what Settings stored.
        let draft = AccountRulesDraft(try await bench.card())
        #expect(draft.reservePercent == 60)
        #expect(!draft.weeklyPacing)
        #expect(draft.capacityGuess(.fiveHour) == 900_000)
        // What the sheet saves is what Settings reads next.
        var edited = draft
        edited.reservePercent = 75
        edited.setCapacityGuess(1_200_000, for: .weekly)
        await edited.save(with: bench.actions)
        guard case .state(let state) = await service.handle(.state) else {
            Issue.record("the service refused a read")
            return
        }
        #expect(state.accountRules[.codex] == AccountRule(
            reservePercent: 75, weeklyPacing: false, fiveHourCapacityGuess: 900_000, weeklyCapacityGuess: 1_200_000))
        #expect(state.accountRules[.claudeCode] == AccountRule())
        await service.stop()
    }

    // MARK: State file

    @Test func theRulesStateFileNamesTheRulesTheLimitsAndTheOpenSheet() throws {
        let snapshot = try CroisquesseinSnapshot.decode(from: Data(contentsOf: rulesState))
        let model = AccountsViewModel(snapshot: snapshot)
        #expect(model.sheet == .codex)
        let codex = try #require(model.card(.codex))
        #expect(codex.rule.reservePercent == 70)
        #expect(codex.rule.fiveHourCapacityGuess == 1_200_000)
        #expect(codex.limits == SessionLimits(maxMinutes: 90, maxTurns: 200))
        #expect(!codex.paused)
        let claude = try #require(model.card(.claudeCode))
        #expect(claude.paused)
        #expect(claude.rule == AccountRule())
        #expect(claude.limits == SessionLimits())
        // A state file with no rules has the defaults and no sheet open, and round-trips.
        let bare = try CroisquesseinSnapshot.decode(from: Data(#"{"version": 1}"#.utf8))
        #expect(bare.rules == AccountRulesState())
        #expect(AccountsViewModel(snapshot: bare).sheet == nil)
        let again = try CroisquesseinSnapshot.decode(from: JSONEncoder().encode(snapshot))
        #expect(again.rules == snapshot.rules)
    }

    @MainActor @Test func theAccountsCaptureDrawsTheRulesSheetOpen() throws {
        let snapshot = try CroisquesseinSnapshot.decode(from: Data(contentsOf: rulesState))
        var closed = snapshot
        closed.rules.sheet = nil
        let open = try #require(Capture.render(view: "accounts", snapshot: snapshot, appearance: .light))
        let shut = try #require(Capture.render(view: "accounts", snapshot: closed, appearance: .light))
        #expect(open.pngData() != shut.pngData())
    }

    // MARK: Strings

    @Test(arguments: ["es", "de", "fr", "ja"])
    func everyNewStringIsTranslatedAndKeepsItsValues(_ locale: String) throws {
        let bundle = try localisation(locale)
        let englishBundle = try localisation("en")
        let keys = [
            "accounts.action.pause", "accounts.action.resume", "accounts.action.setRules", "accounts.action.runCanary",
            "accounts.action.unavailable", "accounts.paused", "accounts.paused.note", "accounts.rules.reserve",
            "accounts.rules.maxLength", "accounts.rules.maxTurns", "accounts.rules.childAgents", "accounts.rules.notSet",
            "accounts.sheet.reserveHelp", "accounts.sheet.pacing", "accounts.sheet.on", "accounts.sheet.off",
            "accounts.sheet.fiveHourGuess", "accounts.sheet.weeklyGuess", "accounts.sheet.maxMinutes",
            "accounts.sheet.maxMinutesHelp", "accounts.sheet.maxTurns", "accounts.sheet.childAgents",
            "accounts.sheet.footer", "accounts.sheet.cancel", "accounts.sheet.save",
        ]
        for key in keys {
            let value = AccountsStrings.string(key, bundle: bundle)
            #expect(value != key && value != AccountsStrings.string(key, bundle: englishBundle), "\(key)")
        }
        let id = Locale(identifier: locale)
        #expect(AccountsStrings.sheetTitle(.codex, bundle: bundle).contains("Codex"))
        #expect(AccountsStrings.maxTurns(SessionLimits(maxTurns: 200), bundle: bundle, locale: id).contains("200"))
        #expect(AccountsStrings.childAgents(SessionLimits(maxChildAgents: 3), bundle: bundle, locale: id).contains("3"))
        let next = AccountsStrings.nextCanary(
            AccountCanaryButton(nextAllowed: date("2026-12-10T14:30:00Z"), now: now), now: now, bundle: bundle,
            locale: id, timeZone: utc)
        #expect(next.map { plain($0).contains("18") && $0.contains("30") } == true, "\(next ?? "nil")")
    }

    @Test(arguments: [("en", "1 turn", "2 turns"), ("es", "1 turno", "2 turnos"), ("de", "1 Zug", "2 Züge"),
                      ("fr", "1 tour", "2 tours"), ("ja", "1ターン", "2ターン")])
    func turnCountsTakeEachLocalesPluralForms(_ locale: String, _ one: String, _ two: String) throws {
        let bundle = try localisation(locale)
        let id = Locale(identifier: locale)
        #expect(AccountsStrings.maxTurns(SessionLimits(maxTurns: 1), bundle: bundle, locale: id) == one)
        #expect(AccountsStrings.maxTurns(SessionLimits(maxTurns: 2), bundle: bundle, locale: id) == two)
    }
}
