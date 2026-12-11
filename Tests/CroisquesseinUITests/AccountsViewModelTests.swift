import CroisquesseinKit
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
        #expect(claude.windows.map(\.kind) == UsageWindowKind.allCases)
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
        let figures = [UsageSnapshot.Source.reported, .estimated, .inferred, nil].map { source in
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
        #expect(cooling.status.word(bundle: english) == "Cooling")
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
    private func count(_ color: HexColor, in bitmap: CaptureBitmap) -> Int {
        var total = 0
        for i in stride(from: 0, to: bitmap.pixels.count, by: 4)
        where bitmap.pixels[i] == color.red && bitmap.pixels[i + 1] == color.green && bitmap.pixels[i + 2] == color.blue
            && bitmap.pixels[i + 3] == 255 {
            total += 1
        }
        return total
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
        for role in [Palette.accountClaudeCode, Palette.accountCodex, StatusRole.cooling.role] {
            #expect(count(role.value(in: scheme), in: bitmap) > 1000, "\(role) in \(appearance)")
        }
        // Nothing in the mixed state fails, waits or is unconfigured.
        #expect(count(StatusRole.failed.role.value(in: scheme), in: bitmap) == 0)
        // Without a cooling account, the cooling role is not drawn at all.
        var calm = try snapshot()
        calm.ledger.accounts = calm.ledger.accounts.map { usage in
            var usage = usage
            usage.cooldown = nil
            return usage
        }
        let calmBitmap = try #require(Capture.render(view: "accounts", snapshot: calm, appearance: appearance))
        #expect(count(StatusRole.cooling.role.value(in: scheme), in: calmBitmap) == 0)
    }

    @Test func theSameStateCapturedTwiceIsPixelIdentical() throws {
        let state = try snapshot()
        let first = Capture.render(view: "accounts", snapshot: state, appearance: .light)
        let second = Capture.render(view: "accounts", snapshot: state, appearance: .light)
        #expect(first != nil && first == second)
    }
}
