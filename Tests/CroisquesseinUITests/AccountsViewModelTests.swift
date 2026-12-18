import CroisquesseinKit
import CroisquesseinRemote
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let mixedState = Repository.fixture("state/accounts-mixed.json")

private func snapshot(_ url: URL = mixedState) throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: url))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

private let utc = TimeZone(identifier: "UTC")!

/// Some locales put a no-break space between a number and its unit; compare plain spaces.
private func plain(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
}

@Suite struct AccountsViewModelTests {
    // MARK: Cards

    @Test func thereIsOneCardPerAccountInProviderOrderEachInItsHue() throws {
        let model = AccountsViewModel(snapshot: try snapshot())
        #expect(model.cards.map(\.provider) == Provider.allCases)
        #expect(model.cards.map(\.name) == ["Claude Code", "Codex"])
        #expect(model.card(.claudeCode)?.hue == Palette.accountClaudeCode)
        #expect(model.card(.codex)?.hue == Palette.accountCodex)
        // An empty state still has both cards, every window with no data.
        let empty = AccountsViewModel(snapshot: .empty)
        #expect(empty.cards.map(\.provider) == Provider.allCases)
        #expect(empty.cards.allSatisfy { $0.windows.allSatisfy { !$0.hasData } })
    }

    // MARK: Windows and sources

    @Test func eachWindowsFigureCarriesItsSourceWordAndAMissingWindowReadsNoData() throws {
        let model = AccountsViewModel(snapshot: try snapshot())
        let english = try localisation("en")
        let claude = try #require(model.card(.claudeCode))
        #expect(claude.windows.map(\.kind) == RemoteAccountsState.Window.allCases)
        let fiveHour = try #require(claude.window(.fiveHour))
        #expect(fiveHour.usedPercent == 62)
        #expect(fiveHour.source == .reported)
        #expect(AccountsStrings.source(fiveHour, bundle: english) == "reported")
        #expect(AccountsStrings.percent(62, locale: Locale(identifier: "en")) == "62%")
        let codex = try #require(model.card(.codex))
        let weekly = try #require(codex.window(.weekly))
        #expect(!weekly.hasData)
        #expect(weekly.source == nil)
        #expect(AccountsStrings.source(weekly, bundle: english) == "no data")
        #expect(weekly.fill == 0)
        // The cooled window is full and inferred, over the 40% the snapshot reported.
        let cooled = try #require(codex.window(.fiveHour))
        #expect(cooled.usedPercent == 100)
        #expect(cooled.source == .inferred)
        #expect(AccountsStrings.source(cooled, bundle: english) == "inferred")
        #expect(cooled.fill == 1)
    }

    @Test func everySourceWordIsItsOwnInEveryLocale() throws {
        let figures = [RemoteAccountsState.Source.reported, .estimated, .inferred, nil].map { source in
            AccountWindowFigure(
                kind: .fiveHour, usedPercent: source == nil ? nil : 10, source: source, resetsAt: nil, countdown: nil)
        }
        for locale in requiredLocales {
            let bundle = try localisation(locale)
            let words = figures.map { AccountsStrings.source($0, bundle: bundle) }
            #expect(Set(words).count == words.count, "\(locale): \(words)")
            #expect(!words.contains { $0.hasPrefix("accounts.") }, "\(locale): \(words)")
        }
        let english = try localisation("en")
        #expect(figures.map { AccountsStrings.source($0, bundle: english) }
            == ["reported", "estimated", "inferred", UsageWindowReading.noData])
    }

    @Test func aFigureOverOneHundredPercentDrawsAFullBar() {
        let over = AccountWindowFigure(kind: .weekly, usedPercent: 104.5, source: .reported, resetsAt: nil, countdown: nil)
        #expect(over.fill == 1)
    }

    // MARK: Cooling

    @Test func aCoolingAccountGivesTheCoolingRoleSymbolWordAndReturnTime() throws {
        let model = AccountsViewModel(snapshot: try snapshot())
        let cooling = try #require(model.card(.codex)?.cooling)
        #expect(cooling.status == .cooling)
        #expect(cooling.status.role.name == "statusCooling")
        #expect(cooling.status.symbol == "snowflake")
        let english = try localisation("en")
        let design = try #require(BoardStrings.resources.url(forResource: "en", withExtension: "lproj").flatMap(Bundle.init))
        #expect(cooling.status.word(bundle: design) == "Cooling")
        #expect(cooling.window == .fiveHour)
        #expect(cooling.until == date("2026-12-10T16:30:00Z"))
        #expect(cooling.remaining == TimeInterval(90 * 60))
        let returns = AccountsStrings.returns(
            cooling, now: model.now, bundle: english, locale: Locale(identifier: "en_GB"), timeZone: utc)
        #expect(plain(returns) == "Back at 16:30, in 1 hour, 30 minutes")
        #expect(model.card(.claudeCode)?.cooling == nil)
    }

    @Test func aCoolingReturnOnAnotherDayNamesTheWeekdayAndWithoutNowHasNoCountdown() throws {
        let english = try localisation("en")
        let cooling = AccountCooling(window: .weekly, until: date("2026-12-12T09:00:00Z"), remaining: nil)
        let text = AccountsStrings.returns(
            cooling, now: nil, bundle: english, locale: Locale(identifier: "en_GB"), timeZone: utc)
        #expect(plain(text) == "Back at Sat 09:00")
        let model = AccountsViewModel(ledger: try snapshot().ledger, config: ConfigState(), now: nil)
        #expect(model.card(.codex)?.cooling?.remaining == nil)
        #expect(model.card(.claudeCode)?.window(.fiveHour)?.countdown == nil)
    }

    // MARK: Countdown

    @Test(arguments: [
        ("en", "Resets in 2 hours"), ("es", "Se restablece en 2 horas"), ("de", "Zurückgesetzt in 2 Stunden"),
        ("fr", "Réinitialisation dans 2 heures"), ("ja", "2時間後にリセット"),
    ])
    func theCountdownTwoHoursBeforeAResetReadsTwoHoursInEachLocale(locale: String, expected: String) throws {
        let state = try snapshot()
        #expect(state.now == date("2026-12-10T15:00:00Z"))
        let model = AccountsViewModel(snapshot: state)
        let figure = try #require(model.card(.claudeCode)?.window(.fiveHour))
        #expect(figure.resetsAt == date("2026-12-10T17:00:00Z"))
        #expect(figure.countdown == TimeInterval(2 * 3600))
        let text = AccountsStrings.reset(figure, now: model.now, bundle: try localisation(locale),
                                         locale: Locale(identifier: locale))
        #expect(plain(text) == expected)
    }

    @Test func aCountdownRoundsUpToTheMinuteAndAPassedResetReadsZero() {
        let en = Locale(identifier: "en")
        #expect(AccountsStrings.countdown(30, locale: en) == "1 minute")
        #expect(AccountsStrings.countdown(3 * 86_400 + 4 * 3600 + 59, locale: en) == "3 days, 4 hours")
        #expect(AccountsViewModel.remaining(until: date("2026-12-10T14:00:00Z"), now: date("2026-12-10T15:00:00Z")) == 0)
        #expect(AccountsViewModel.remaining(until: nil, now: date("2026-12-10T15:00:00Z")) == nil)
    }

    @Test func aResetWithoutNowShowsItsMomentAndNoResetSaysSo() throws {
        let english = try localisation("en")
        let en = Locale(identifier: "en_GB")
        let atMoment = AccountWindowFigure(
            kind: .weekly, usedPercent: 41, source: .reported, resetsAt: date("2026-12-14T09:00:00Z"), countdown: nil)
        #expect(plain(AccountsStrings.reset(atMoment, now: nil, bundle: english, locale: en, timeZone: utc))
            == "Resets Mon 09:00")
        let none = AccountWindowFigure(kind: .weekly, usedPercent: 41, source: .reported, resetsAt: nil, countdown: nil)
        #expect(AccountsStrings.reset(none, now: nil, bundle: english) == "No reset stated")
    }

    // MARK: Config status

    @Test(arguments: [
        (ToolConfig.Status.configured, "Configured", "statusLanded", true),
        (.unconfigured, "Unconfigured", "statusFailed", false),
        (.due, "Canary due", "statusWaiting", false),
    ])
    func eachCanaryStateGivesItsWordRoleAndWhetherTheToolGetsWork(
        status: ToolConfig.Status, word: String, role: String, getsWork: Bool
    ) throws {
        let config = ConfigState(tools: [ToolConfig(provider: .codex, status: status, reason: "answered an old canary")])
        let card = try #require(AccountsViewModel(ledger: LedgerState(), config: config, now: nil).card(.codex))
        #expect(AccountsStrings.config(card.config, bundle: try localisation("en")) == word)
        #expect(card.config.role.name == role)
        #expect(card.config.getsWork == getsWork)
        #expect(NSImage(systemSymbolName: card.config.symbol, accessibilityDescription: nil) != nil)
    }

    @Test func anUnconfiguredToolsCardShowsS13sStateWithItsReason() throws {
        let config = ConfigState(tools: [
            ToolConfig(provider: .claudeCode, status: .configured),
            ToolConfig(provider: .codex, status: .unconfigured, reason: "answered canary 3, expected 4"),
        ])
        let model = AccountsViewModel(ledger: LedgerState(), config: config, now: nil)
        #expect(model.card(.claudeCode)?.config == .configured)
        #expect(model.card(.codex)?.config == .unconfigured(reason: "answered canary 3, expected 4"))
        // A tool whose canary has never been rendered or run says so, and gets no work.
        let none = AccountsViewModel(ledger: LedgerState(), config: ConfigState(), now: nil)
        #expect(none.card(.codex)?.config == .notRun)
        #expect(none.card(.codex)?.config.getsWork == false)
        #expect(AccountsStrings.config(.notRun, bundle: try localisation("en")) == "No canary yet")
    }

    @Test func everyConfigWordIsItsOwnInEveryLocale() throws {
        let statuses: [AccountConfigStatus] = [.configured, .unconfigured(reason: nil), .due, .notRun]
        #expect(Set(statuses.map(\.symbol)).count == statuses.count)
        for locale in requiredLocales {
            let bundle = try localisation(locale)
            let words = statuses.map { AccountsStrings.config($0, bundle: bundle) }
            #expect(Set(words).count == words.count, "\(locale): \(words)")
            #expect(!words.contains { $0.hasPrefix("accounts.") }, "\(locale): \(words)")
        }
    }

    // MARK: Workers

    @Test func workersInUseCountRunningSessionsOnThatAccount() throws {
        let sessions = [
            AccountSession(provider: .codex, isRunning: true), AccountSession(provider: .codex, isRunning: true),
            AccountSession(provider: .codex, isRunning: false), AccountSession(provider: .claudeCode, isRunning: false),
        ]
        let model = AccountsViewModel(snapshot: try snapshot(), sessions: sessions)
        #expect(model.card(.codex)?.workersInUse == 2)
        #expect(model.card(.claudeCode)?.workersInUse == 0)
        #expect(AccountsViewModel(snapshot: try snapshot()).cards.map(\.workersInUse) == [0, 0])
    }

    @Test(arguments: [
        ("en", [0: "0 workers in use", 1: "1 worker in use", 2: "2 workers in use"]),
        ("es", [0: "0 trabajadores en uso", 1: "1 trabajador en uso", 2: "2 trabajadores en uso"]),
        ("de", [0: "0 Worker im Einsatz", 1: "1 Worker im Einsatz", 2: "2 Worker im Einsatz"]),
        ("fr", [0: "0 agent en service", 1: "1 agent en service", 2: "2 agents en service"]),
        ("ja", [0: "使用中のワーカー：0", 1: "使用中のワーカー：1", 2: "使用中のワーカー：2"]),
    ])
    func workersUsePluralFormsInAllFiveLocales(locale: String, expected: [Int: String]) throws {
        let bundle = try localisation(locale)
        for (count, text) in expected {
            #expect(AccountsStrings.workers(count, bundle: bundle, locale: Locale(identifier: locale)) == text)
        }
    }

    // MARK: Anchors

    @Test func eachCardExposesAStableAnchorNamedForItsAccount() throws {
        let mixed = AccountsViewModel(snapshot: try snapshot())
        let empty = AccountsViewModel(snapshot: .empty)
        #expect(mixed.cards.map(\.anchor.name) == ["account.claude-code", "account.codex"])
        #expect(mixed.cards.map(\.anchor) == empty.cards.map(\.anchor))
        #expect(mixed.card(.codex)?.anchor == AccountAnchor(provider: .codex))
        #expect(Set(mixed.cards.map(\.anchor)).count == mixed.cards.count)
    }
}

/// The anchors a preference change last reported.
private final class AnchorsSeen: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [AccountAnchor] = []
    var anchors: [AccountAnchor] { lock.withLock { value } }
    func set(_ anchors: [AccountAnchor]) { lock.withLock { value = anchors } }
}

/// The Accounts view as captured: the catalog entry, the anchors it publishes, and the pixels its
/// hue and cooling roles draw.
@MainActor @Suite struct AccountsCaptureTests {
    private func counts(_ colors: [HexColor], in bitmap: CaptureBitmap) -> [Int] {
        let targets = colors.map { color in
            UInt32(color.red) | UInt32(color.green) << 8 | UInt32(color.blue) << 16 | 0xFF00_0000
        }
        var totals = Array(repeating: 0, count: targets.count)
        bitmap.pixels.withUnsafeBytes { rgba in
            for offset in stride(from: 0, to: rgba.count, by: 4) {
                let pixel = UInt32(littleEndian: rgba.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                for index in targets.indices where targets[index] == pixel {
                    totals[index] += 1
                }
            }
        }
        return totals
    }

    @Test func theAccountsViewIsAMainViewInTheCatalog() throws {
        let entry = try #require(ViewCatalog.entry(named: "accounts"))
        guard case .sidebar(let title, let symbol) = entry.placement else {
            Issue.record("the accounts view is a main view")
            return
        }
        #expect(title() == "Accounts")
        #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil)
    }

    @Test func theViewPublishesOneAnchorPerAccount() throws {
        let seen = AnchorsSeen()
        let view = AccountsView(snapshot: try snapshot())
            .onPreferenceChange(AccountAnchorKey.self) { value in
                seen.set(value.keys.sorted { $0.name < $1.name })
            }
            .frame(width: 1280, height: 800)
        let renderer = ImageRenderer(content: view)
        _ = renderer.nsImage
        #expect(seen.anchors == Provider.allCases.map(AccountAnchor.init(provider:)))
    }

    @Test(arguments: [CaptureAppearance.light, .dark])
    func theMixedCaptureDrawsEachHueAndTheCoolingRole(appearance: CaptureAppearance) throws {
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        let bitmap = try #require(Capture.render(view: "accounts", snapshot: try snapshot(), appearance: appearance))
        let roles = [Palette.accountClaudeCode, Palette.accountCodex, StatusRole.cooling.role, StatusRole.failed.role]
        let mixedCounts = counts(roles.map { $0.value(in: scheme) }, in: bitmap)
        for (role, count) in zip(roles.dropLast(), mixedCounts) {
            #expect(count > 1000, "\(role) in \(appearance)")
        }
        // Nothing in the mixed state fails, waits or is unconfigured.
        #expect(mixedCounts.last == 0)
        // Without a cooling account, the cooling role is not drawn at all.
        var calm = try snapshot()
        calm.ledger.accounts = calm.ledger.accounts.map { usage in
            var usage = usage
            usage.cooldown = nil
            return usage
        }
        let calmBitmap = try #require(Capture.render(view: "accounts", snapshot: calm, appearance: appearance))
        #expect(counts([StatusRole.cooling.role.value(in: scheme)], in: calmBitmap) == [0])
    }

    @Test func theSameStateCapturedTwiceIsPixelIdentical() throws {
        let state = try snapshot()
        let first = Capture.render(view: "accounts", snapshot: state, appearance: .light)
        let second = Capture.render(view: "accounts", snapshot: state, appearance: .light)
        #expect(first != nil && first == second)
    }
}

private let remoteCIState = Repository.fixture("state/accounts-remote-ci.json")

/// The remote CI card beside the accounts (S-71).
@Suite struct RemoteCICardTests {
    @Test func aSaturatedKindGivesTheWaitingSymbolRoleAndWordAndAnIdleKindNone() throws {
        let model = AccountsViewModel(snapshot: try snapshot(remoteCIState))
        let card = model.remoteCI
        #expect(card.kinds.map(\.name) == ["macos-latest", "ubuntu-latest"])
        let macOS = try #require(card.kind("macos-latest"))
        #expect(macOS.queued == 12)
        #expect(macOS.running == 3)
        let saturation = try #require(macOS.saturation)
        #expect(saturation.role.name == "statusWaiting")
        #expect(saturation.symbol == "clock")
        #expect(AccountsStrings.saturated(saturation, bundle: try localisation("en")) == "Saturated")
        let ubuntu = try #require(card.kind("ubuntu-latest"))
        #expect(ubuntu.saturation == nil)
        #expect(ubuntu.queued == 0)
        #expect(AccountsStrings.oldestWait(ubuntu, bundle: try localisation("en")) == "Nothing waiting")
        #expect(macOS.oldestWait == TimeInterval(25 * 60))
        #expect(AccountsStrings.oldestWait(macOS, bundle: try localisation("en"), locale: Locale(identifier: "en"))
            == "Oldest wait 25 minutes")
    }

    @Test(arguments: [(5, false), (6, true)])
    func aKindIsSaturatedOnlyWhenItsQueueIsLongerThanTheThreshold(queued: Int, saturated: Bool) {
        let state = RemoteCIState(
            read: CommandRead(isSet: true, readAt: date("2026-12-10T14:00:00Z")),
            reading: RemoteCIReading(observedAt: date("2026-12-10T14:00:00Z"), runnerKinds: [
                RunnerQueue(name: "macos-latest", running: 1, queued: queued, oldestQueuedAt: date("2026-12-10T13:50:00Z")),
            ]))
        let card = RemoteCICardModel(state: state, now: date("2026-12-10T15:00:00Z"))
        #expect(RemoteCICardModel.defaultThreshold == 5)
        #expect((card.kind("macos-latest")?.saturation != nil) == saturated)
        #expect(RemoteCICardModel(state: state, now: nil, threshold: queued).kind("macos-latest")?.saturation == nil)
    }

    @Test func aStaleReadingSaysSoWithItsAgeAndFailureAndKeepsItsFigures() throws {
        let state = try snapshot(remoteCIState)
        let card = AccountsViewModel(snapshot: state).remoteCI
        guard case .stale(let age, let failure) = card.freshness else {
            Issue.record("the fixture's reading is stale: \(card.freshness)")
            return
        }
        #expect(age == TimeInterval(48 * 60))
        #expect(failure == "exited 1: gh: HTTP 502 from api.github.com")
        let english = try localisation("en")
        #expect(AccountsStrings.remoteCISource(card, bundle: english) == "stale")
        #expect(AccountsStrings.remoteCIStatus(card, now: state.now, bundle: english, locale: Locale(identifier: "en"))
            == "Stale: read 48 minutes ago")
        #expect(!card.kinds.isEmpty)
        let withoutNow = RemoteCICardModel(state: state.remoteCI, now: nil)
        #expect(plain(AccountsStrings.remoteCIStatus(
            withoutNow, now: nil, bundle: english, locale: Locale(identifier: "en_GB"),
            timeZone: TimeZone(identifier: "UTC")!)) == "Stale: read at Thu 14:12")
    }

    @Test func noDataGivesItsOwnTextAndNoFiguresNeverAZero() throws {
        let english = try localisation("en")
        let failure = CommandFailure(at: date("2026-12-10T14:00:00Z"), problem: .timedOut)
        let cases: [(RemoteCIState, RemoteCICardModel.NoData, String)] = [
            (RemoteCIState(), .notSet, "No remote CI command set"),
            (RemoteCIState(read: CommandRead(isSet: true)), .notRead, "Not read yet"),
            (RemoteCIState(read: CommandRead(isSet: true, failure: failure)), .failed("timed out"),
             "The command has never answered"),
        ]
        for (state, reason, text) in cases {
            let card = RemoteCICardModel(state: state, now: date("2026-12-10T15:00:00Z"))
            #expect(card.freshness == .noData(reason))
            #expect(!card.hasData)
            #expect(card.kinds.isEmpty, "no data shows no kinds, never zero jobs")
            #expect(AccountsStrings.remoteCISource(card, bundle: english) == UsageWindowReading.noData)
            #expect(AccountsStrings.remoteCIStatus(card, now: nil, bundle: english) == text)
        }
        // A fresh reading says how old it is, and zero is shown only when the command reported it.
        let fresh = RemoteCIState(
            read: CommandRead(isSet: true, readAt: date("2026-12-10T14:58:00Z")),
            reading: RemoteCIReading(observedAt: date("2026-12-10T14:58:00Z"), runnerKinds: [
                RunnerQueue(name: "ubuntu-latest", running: 0, queued: 0, oldestQueuedAt: nil),
            ]))
        let card = RemoteCICardModel(state: fresh, now: date("2026-12-10T15:00:00Z"))
        #expect(card.freshness == .fresh(age: 120))
        #expect(AccountsStrings.remoteCISource(card, bundle: english) == "reported")
        #expect(AccountsStrings.remoteCIStatus(card, now: nil, bundle: english, locale: Locale(identifier: "en"))
            == "Read 2 minutes ago")
        #expect(AccountsStrings.age(20, locale: Locale(identifier: "en")) == "0 minutes")
    }

    @Test func theAccountsCardUsesTheThresholdFromSettingsViaTheSnapshot() throws {
        var state = try snapshot(remoteCIState)
        state.remoteCI.threshold = 12
        let model = AccountsViewModel(snapshot: state)
        #expect(model.remoteCI.threshold == 12)
        #expect(model.remoteCI.kind("macos-latest")?.saturation == nil)
    }

    @Test func theRemoteCICardIsNotADropTarget() throws {
        let model = AccountsViewModel(snapshot: try snapshot(remoteCIState))
        #expect(model.dropTargets == Provider.allCases.map(AccountAnchor.init(provider:)))
        #expect(model.dropTargets == model.cards.map(\.anchor))
    }

    @Test(arguments: [
        ("en", [1: "1 job queued", 12: "12 jobs queued"], [0: "0 jobs running", 1: "1 job running"]),
        ("es", [1: "1 trabajo en cola", 12: "12 trabajos en cola"], [0: "0 trabajos en ejecución", 1: "1 trabajo en ejecución"]),
        ("de", [1: "1 Job in der Warteschlange", 12: "12 Jobs in der Warteschlange"], [0: "0 Jobs laufen", 1: "1 Job läuft"]),
        ("fr", [1: "1 tâche en attente", 12: "12 tâches en attente"], [0: "0 tâche en cours", 2: "2 tâches en cours"]),
        ("ja", [1: "待機中のジョブ：1件", 12: "待機中のジョブ：12件"], [0: "実行中のジョブ：0件", 1: "実行中のジョブ：1件"]),
    ])
    func jobCountsUsePluralFormsInAllFiveLocales(locale: String, queued: [Int: String], running: [Int: String]) throws {
        let bundle = try localisation(locale)
        let at = Locale(identifier: locale)
        for (count, text) in queued { #expect(AccountsStrings.jobsQueued(count, bundle: bundle, locale: at) == text) }
        for (count, text) in running { #expect(AccountsStrings.jobsRunning(count, bundle: bundle, locale: at) == text) }
    }

    @Test func everyRemoteCIWordIsItsOwnInEveryLocale() throws {
        let keys = [
            "accounts.remoteCI.title", "accounts.remoteCI.saturated", "accounts.remoteCI.stale",
            "accounts.remoteCI.notSet", "accounts.remoteCI.notRead", "accounts.remoteCI.failed",
            "accounts.remoteCI.nothingWaiting",
        ]
        for locale in requiredLocales {
            let bundle = try localisation(locale)
            let words = keys.map { AccountsStrings.string($0, bundle: bundle) }
            #expect(Set(words).count == words.count, "\(locale): \(words)")
            #expect(!words.contains { $0.hasPrefix("accounts.") }, "\(locale): \(words)")
        }
    }
}

/// The remote CI card as captured: below the accounts since S-152, so the capture is tall enough
/// to hold that section.
@MainActor @Suite struct RemoteCICaptureTests {
    private func count(_ color: HexColor, in bitmap: CaptureBitmap) -> Int {
        var total = 0
        for i in stride(from: 0, to: bitmap.pixels.count, by: 4)
        where bitmap.pixels[i] == color.red && bitmap.pixels[i + 1] == color.green && bitmap.pixels[i + 2] == color.blue
            && bitmap.pixels[i + 3] == 255 {
            total += 1
        }
        return total
    }

    @Test(arguments: [CaptureAppearance.light, .dark])
    func theSaturatedKindAndTheStaleMarkAreDrawnAndTheAnchorsStayTheAccounts(appearance: CaptureAppearance) throws {
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        let state = try snapshot(remoteCIState)
        let tall = CGSize(width: 1280, height: 1600)
        let bitmap = try #require(Capture.render(view: "accounts", snapshot: state, appearance: appearance, size: tall))
        #expect(count(StatusRole.waiting.role.value(in: scheme), in: bitmap) > 500, "saturated in \(appearance)")
        #expect(count(StatusRole.attention.role.value(in: scheme), in: bitmap) > 50, "stale in \(appearance)")
        var none = state
        none.remoteCI = RemoteCIState()
        let plainBitmap = try #require(Capture.render(view: "accounts", snapshot: none, appearance: appearance, size: tall))
        #expect(count(StatusRole.waiting.role.value(in: scheme), in: plainBitmap) == 0)
    }

    @Test func theViewPublishesOnlyTheAccountsAnchorsBesideRemoteCI() throws {
        let seen = AnchorsSeen()
        let view = AccountsView(snapshot: try snapshot(remoteCIState))
            .onPreferenceChange(AccountAnchorKey.self) { value in
                seen.set(value.keys.sorted { $0.name < $1.name })
            }
            .frame(width: 1280, height: 800)
        _ = ImageRenderer(content: view).nsImage
        #expect(seen.anchors == Provider.allCases.map(AccountAnchor.init(provider:)))
    }

    // MARK: Remote (S-103)

    @Test func theMacsCardsAndARemoteClientsCardsComeFromOneProjection() throws {
        var state = try snapshot()
        state.accounts = AccountsState(accounts: [Account(provider: .claudeCode, paused: true), Account(provider: .codex)])
        state.sessions = SessionsState(sessions: [LiveSession(item: "S-1", provider: .codex, status: .running),
                                                  LiveSession(item: "S-2", provider: .codex, status: .stopped)])
        // As the Accounts view passes them: one per running session.
        let local = AccountsViewModel(snapshot: state, sessions: state.sessions.running.map {
            AccountSession(provider: $0.provider, isRunning: true)
        })
        let remote = RemoteAccountsViewModel(remote: RemoteAccountsState(
            snapshot: state, host: StudioIdentity(version: StudioClient.version, name: "Studio")))
        #expect(local.cards.map(\.capacity) == remote.cards)
        #expect(remote.now == local.now)
        #expect(remote.card(.claudeCode)?.paused == true && remote.card(.claudeCode)?.cooling == nil)
        #expect(remote.card(.codex)?.paused == false && remote.card(.codex)?.cooling != nil)
        #expect(remote.card(.codex)?.workersInUse == 1 && local.card(.codex)?.workersInUse == 1)
        // The remote card holds the shared part only: no config status, rules, limits or canary.
        let fields = Mirror(reflecting: try #require(remote.cards.first)).children.compactMap(\.label)
        #expect(fields == ["provider", "windows", "cooling", "paused", "workersInUse"])
    }

    @Test func theMacsStringsStillResolveFromTheSharedTableInEveryLocale() throws {
        let keys = ["accounts.title", "accounts.paused", "accounts.paused.note", "accounts.source.none",
                    "accounts.window.weekly", "accounts.reserveMark", "accounts.resetUnknown"]
        for locale in requiredLocales {
            let bundle = try localisation(locale)
            let shared = try #require(AccountCapacityStrings.resources.path(forResource: locale, ofType: "lproj")
                .flatMap(Bundle.init(path:)))
            for key in keys {
                let word = AccountsStrings.string(key, bundle: bundle)
                #expect(word == AccountCapacityStrings.string(key, bundle: shared) && word != key, "\(locale): \(key)")
            }
            // The Mac's own keys stay in its own table.
            #expect(AccountsStrings.string("accounts.action.pause", bundle: bundle) != "accounts.action.pause")
        }
        #expect(AccountsStrings.string("accounts.source.reported") == AccountCapacityStrings.string("accounts.source.reported"))
    }

    @MainActor @Test func theRemoteAccountsCaptureDrawsCardsEmptyAndStaleInBothAppearances() throws {
        #expect(ViewCatalog.names.contains("remote-accounts") && ViewCatalog.names.contains("remote-accounts-stale"))
        #expect(!ViewCatalog.mainViews.map(\.name).contains("remote-accounts"))
        var state = try snapshot()
        state.accounts = AccountsState(accounts: [Account(provider: .claudeCode, paused: true), Account(provider: .codex)])
        var changed = state
        changed.ledger.accounts[0].snapshot?.windows[0].usedPercent = 88
        let size = CGSize(width: 1120, height: 680)
        var frames: [CaptureBitmap] = []
        for (view, snapshot) in [("remote-accounts", state), ("remote-accounts", changed), ("remote-accounts-stale", state)] {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(view: view, snapshot: snapshot, appearance: appearance, size: size)))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }
}
