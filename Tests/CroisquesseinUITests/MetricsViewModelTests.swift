@testable import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

@Suite struct MetricsViewModelTests {
    private func snapshot(_ name: String = "state/metrics-month.json") throws -> CroisquesseinSnapshot {
        try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture(name)))
    }

    @Test func switchingPeriodsSelectsTheWholePeriodsFiguresAndCommitSplit() throws {
        let state = try snapshot().metrics
        let week = MetricsViewModel(metrics: state, period: .week)
        let month = MetricsViewModel(metrics: state, period: .month)
        for index in Provider.allCases.indices {
            let provider = Provider.allCases[index]
            let figures = try #require(state.account(provider))
            #expect(week.accounts[index].provider == provider)
            #expect(week.accounts[index].periods.map(\.days) == [7, 30])
            #expect(week.accounts[index].selected == figures.period(days: 7))
            #expect(month.accounts[index].selected == figures.period(days: 30))
            #expect(week.accounts[index].selected != month.accounts[index].selected)
        }
        #expect(week.accounts.map { $0.selected?.figures.completedItems } == [4, 3])
        #expect(month.accounts.map { $0.selected?.figures.completedItems } == [14, 8])
        #expect(week.accounts[0].selected?.commits.map(\.commit) == ["b2b2b2b"])
        #expect(month.accounts[0].selected?.commits.map(\.commit) == ["a1a1a1a", "b2b2b2b"])
    }

    @Test func aMissingPeriodDoesNotPresentZeroAsMeasured() {
        let model = MetricsViewModel(metrics: MetricsState(), period: .month)
        #expect(model.accounts.count == Provider.allCases.count)
        #expect(model.accounts.allSatisfy { $0.selected == nil && $0.periods.isEmpty })
        #expect(ConfigViewModel(config: ConfigState()).history.isEmpty)
    }

    @Test func aSmallCommitSampleShowsTooFewItemsInsteadOfARate() throws {
        let model = MetricsViewModel(metrics: try snapshot().metrics, period: .month)
        let commits = try #require(model.accounts.first { $0.provider == .codex }?.selected?.commits)
        #expect(commits.map(\.commit) == ["a1a1a1a", "b2b2b2b"])
        let recent = try #require(commits.last?.figures)
        #expect(recent.completedItems == 1)
        #expect(recent.tooFewItems && recent.firstAttempt.rate == nil && recent.tokensPerCompletedItem == nil)
        #expect(MetricsStrings.rate(recent.firstAttempt, tooFewItems: recent.tooFewItems)
            == MetricsStrings.string("metrics.tooFew"))
        #expect(MetricsStrings.rate(nil) == MetricsStrings.string("metrics.unavailable"))
        let oneOfEight = MetricsRatio(count: 1, of: 8, tooFewItems: false)
        #expect(MetricsStrings.rate(oneOfEight, locale: Locale(identifier: "en")) == "13%")
    }

    @Test func configHistoryShowsNewestFirstAndKeepsTheAccountsSeparate() throws {
        let state = try snapshot()
        let model = ConfigViewModel(config: state.config, now: state.now, metrics: state.metrics)
        #expect(model.history.map(\.commit) == ["b2b2b2b", "a1a1a1a"])
        #expect(model.history.map(\.firstSeenAt) == [
            ISO8601DateFormatter().date(from: "2026-12-20T10:00:00Z"),
            ISO8601DateFormatter().date(from: "2026-11-20T10:00:00Z"),
        ])
        let current = try #require(model.history.first)
        #expect(current.accounts.map(\.provider) == Provider.allCases)
        #expect(current.accounts.map { $0.rate?.rate } == [0.75, nil])
        #expect(current.accounts.map(\.tooFewItems) == [false, true])
        let prior = try #require(model.history.last)
        #expect(prior.accounts.map { $0.rate?.rate } == [1, 6.0 / 7.0])
    }

    @Test func configUsesDatesRatherThanInputOrderAndAcceptsEarlierStateFiles() throws {
        var metrics = try snapshot().metrics
        metrics.accounts.reverse()
        for account in metrics.accounts.indices {
            for period in metrics.accounts[account].periods.indices {
                metrics.accounts[account].periods[period].commits.reverse()
            }
        }
        #expect(ConfigViewModel(config: ConfigState(), metrics: metrics).history.map(\.commit) == ["b2b2b2b", "a1a1a1a"])

        for account in metrics.accounts.indices {
            for period in metrics.accounts[account].periods.indices {
                for commit in metrics.accounts[account].periods[period].commits.indices {
                    metrics.accounts[account].periods[period].commits[commit].firstSeenAt = nil
                }
            }
        }
        let saved = try JSONEncoder().encode(CroisquesseinSnapshot(metrics: metrics))
        #expect(!String(decoding: saved, as: UTF8.self).contains("firstSeenAt"))
        let earlier = try CroisquesseinSnapshot.decode(from: saved)
        #expect(ConfigViewModel(config: ConfigState(), metrics: earlier.metrics).history.map(\.commit)
            == ["a1a1a1a", "b2b2b2b"])
    }

    @Test func accountSeriesUseThePaletteRoles() throws {
        let model = MetricsViewModel(metrics: try snapshot().metrics, period: .month)
        #expect(model.accounts.map(\.hue) == [Palette.accountClaudeCode, Palette.accountCodex])
    }

    @Test func fixtureMatchesTheStoredMonthScenario() async throws {
        let state = try snapshot()
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/metrics.json"))
        let record = try #require(export.metrics?.first)
        #expect(record.now == state.now)
        #expect(record.metrics == state.metrics)
    }

    @Test(arguments: [
        ("en", "1 item completed", "2 items completed", "7 days"),
        ("es", "1 tarea completada", "2 tareas completadas", "7 días"),
        ("de", "1 abgeschlossene Aufgabe", "2 abgeschlossene Aufgaben", "7 Tage"),
        ("fr", "1 tâche terminée", "2 tâches terminées", "7 jours"),
        ("ja", "1 件完了", "2 件完了", "7 日"),
    ])
    func pluralCountsResolveInEachLocale(language: String, one: String, two: String, days: String) throws {
        let folder = try #require(Bundle.module.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        let locale = Locale(identifier: language)
        #expect(MetricsStrings.count("metrics.itemsCompleted", 1, bundle: folder, locale: locale) == one)
        #expect(MetricsStrings.count("metrics.itemsCompleted", 2, bundle: folder, locale: locale) == two)
        #expect(MetricsStrings.count("metrics.days", 7, bundle: folder, locale: locale) == days)
        #expect(try missingValues(in: Repository.url("Sources/CroisquesseinUI/Resources/Metrics.xcstrings")).isEmpty)
    }

    @MainActor @Test func metricsIsAvailableInTheMainWindowAndCaptureTool() throws {
        let entry = try #require(ViewCatalog.entry(named: "metrics"))
        guard case .sidebar(let title, let symbol) = entry.placement else {
            Issue.record("Metrics must be a main window view")
            return
        }
        #expect(title() == MetricsStrings.string("metrics.title"))
        #expect(symbol == "chart.bar.xaxis")
        #expect(ViewCatalog.mainViews.contains { $0.name == "metrics" })
    }

    @MainActor @Test(arguments: [CaptureAppearance.light, .dark])
    func theAccountCardsAndChartDrawBothAccountColours(appearance: CaptureAppearance) throws {
        let bitmap = try #require(Capture.render(view: "metrics", snapshot: try snapshot(), appearance: appearance))
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        for role in [Palette.accountClaudeCode, Palette.accountCodex] {
            let hue = role.value(in: scheme)
            var matchingPixels = 0
            for offset in stride(from: 0, to: bitmap.pixels.count, by: 4) {
                let red = bitmap.pixels[offset]
                let green = bitmap.pixels[offset + 1]
                let blue = bitmap.pixels[offset + 2]
                let alpha = bitmap.pixels[offset + 3]
                if red == hue.red && green == hue.green && blue == hue.blue && alpha == 255 {
                    matchingPixels += 1
                }
            }
            #expect(matchingPixels > 500, "The chart should draw bars as well as the account dot")
        }
    }

    @Test func eachVerdictGivesItsOwnSymbolWordAndStatusRole() {
        let verdicts: [ImprovementEffect.Verdict] = [.moved, .notMoved, .wrongWay, .tooFewItems, .waitingForChange]
        let styles = verdicts.map(MetricsViewModel.verdictStyle(for:))
        #expect(Set(styles.map(\.statusRole)).count == verdicts.count)
        #expect(Set(styles.map(\.symbol)).count == verdicts.count)
        #expect(Set(styles.map { $0.word() }).count == verdicts.count)
        #expect(styles.allSatisfy { !$0.word().isEmpty && !$0.symbol.isEmpty })
        #expect(MetricsViewModel.verdictStyle(for: .moved).statusRole == .landed)
        #expect(MetricsViewModel.verdictStyle(for: .notMoved).statusRole == .attention)
        #expect(MetricsViewModel.verdictStyle(for: .wrongWay).statusRole == .failed)
        #expect(MetricsViewModel.verdictStyle(for: .tooFewItems).statusRole == .running)
        #expect(MetricsViewModel.verdictStyle(for: .waitingForChange).statusRole == .waiting)
    }

    @Test func improvementFiguresReadInTheirCategoryUnitsAndNeverShowARateWhenTooFewOrWaiting() {
        let english = Locale(identifier: "en")
        #expect(MetricsViewModel.formatFigures([12_400], for: .tokens, locale: english) == "12,400")
        #expect(MetricsViewModel.formatFigures([8_200], for: .codeHealth, locale: english) == "8,200")
        #expect(MetricsViewModel.formatFigures([0.75], for: .brief, locale: english) == "75%")
        #expect(MetricsViewModel.formatFigures([0.857], for: .rulesAndSkills, locale: english) == "86%")
        #expect(MetricsViewModel.formatFigures([0.2], for: .tooling, locale: english) == "20%")
        #expect(MetricsViewModel.formatFigures([0.15, 0.1], for: .dispatch, locale: english) == "15% / 10%")
        #expect(MetricsViewModel.formatFigures([270], for: .testsAndBuilds, locale: english) == "4 min, 30 sec")
        #expect(MetricsViewModel.formatFigures([45], for: .testsAndBuilds, locale: english) == "45 sec")
        #expect(MetricsViewModel.formatFigures([], for: .tokens, locale: english)
            == MetricsStrings.string("metrics.unavailableValue"))

        let now = Date(timeIntervalSince1970: 1_798_000_000)
        let tooFew = MetricsViewModel.ImprovementRow(effect: ImprovementEffect(
            fingerprint: "tests-and-builds|test/run.sh", rowID: "H-1", repository: "example/repo",
            category: .testsAndBuilds, target: "test/run.sh", acceptedAt: now, landedAt: now,
            baseline: .init(items: 12, figures: [270]), after: .init(items: 4, figures: [180]),
            verdict: .tooFewItems, canMarkLanded: false))
        #expect(tooFew.baselineText(locale: english) == "4 min, 30 sec")
        #expect(tooFew.afterText(locale: english) == MetricsStrings.string("metrics.tooFew"))
        #expect(tooFew.itemsCountedText(locale: english) == "4 items")

        let waiting = MetricsViewModel.ImprovementRow(effect: ImprovementEffect(
            fingerprint: "tooling|scripts/build-lease.sh", rowID: "H-2", repository: "example/tools",
            category: .tooling, target: "scripts/build-lease.sh", acceptedAt: now, landedAt: nil,
            baseline: .init(items: 2, figures: nil), after: nil,
            verdict: .waitingForChange, canMarkLanded: true))
        #expect(waiting.baselineText(locale: english) == MetricsStrings.string("metrics.tooFew"))
        #expect(waiting.afterText(locale: english) == MetricsStrings.string("metrics.improvements.verdict.waitingForChange"))
        #expect(waiting.itemsCountedText(locale: english) == nil)

        let noBaseline = MetricsViewModel.ImprovementRow(effect: ImprovementEffect(
            fingerprint: "brief|slice", rowID: "H-3", repository: nil,
            category: .brief, target: "slice", acceptedAt: now, landedAt: now,
            baseline: nil, after: .init(items: 10, figures: nil),
            verdict: .notMoved, canMarkLanded: false))
        #expect(noBaseline.baselineText(locale: english) == MetricsStrings.string("metrics.unavailableValue"))
        #expect(noBaseline.afterText(locale: english) == MetricsStrings.string("metrics.unavailableValue"))
    }

    @Test func markLandedAppearsOnlyOnWaitingRowsThatNeedAPersonAndCallsEffectCheck() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("s66-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let store = try Store(folder: scratch)
        let acceptedAt = Date(timeIntervalSince1970: 1_798_000_000)
        let clock = ManualClock(now: acceptedAt)
        let check = EffectCheck(store: store, clock: clock)
        let actions = MetricsEffectActions(check: check)

        let tooling = try #require(ImprovementFingerprint(category: .tooling, target: "scripts/build-lease.sh", worktree: ""))
        try await store.insertEffectFixture(
            ImprovementCandidate(fingerprint: tooling, raisedAt: acceptedAt, sightings: []),
            filedAs: "H-45", at: acceptedAt)

        let rules = try #require(ImprovementFingerprint(category: .rulesAndSkills, target: "CLAUDE.md", worktree: ""))
        try await store.insertEffectFixture(
            ImprovementCandidate(fingerprint: rules, raisedAt: acceptedAt, sightings: []),
            filedAs: "H-46", at: acceptedAt)

        let initial = MetricsViewModel(metrics: MetricsState(), period: .month, improvements: try await check.state())
        let toolingRow = try #require(initial.improvements.first { $0.fingerprint == tooling.key })
        let rulesRow = try #require(initial.improvements.first { $0.fingerprint == rules.key })

        #expect(toolingRow.canMarkLanded)
        #expect(!rulesRow.canMarkLanded)
        #expect(try await rulesRow.markLanded(using: actions) == false)

        // Even if a fixture marks canMarkLanded on a non-waiting or rules-and-skills effect, the row guards it.
        let movedRow = MetricsViewModel.ImprovementRow(effect: ImprovementEffect(
            fingerprint: "tokens|slice", rowID: "H-41", repository: nil, category: .tokens, target: "slice",
            acceptedAt: acceptedAt, landedAt: acceptedAt, baseline: .init(items: 10, figures: [100]),
            after: .init(items: 10, figures: [70]), verdict: .moved, canMarkLanded: true))
        #expect(!movedRow.canMarkLanded)
        #expect(try await movedRow.markLanded(using: actions) == false)

        clock.advance(by: .seconds(600))
        #expect(try await toolingRow.markLanded(using: actions))

        let updated = try await check.state()
        let updatedTooling = try #require(updated.checks.first { $0.fingerprint == tooling.key })
        #expect(updatedTooling.landedAt == clock.now)
        #expect(!updatedTooling.canMarkLanded)
        #expect(updatedTooling.verdict == .tooFewItems)

        let decisions = try await store.decisions(item: "H-45")
        #expect(decisions.contains { $0.reason == "improvement marked landed by the person at the Mac" })
        await store.close()
    }

    @Test(arguments: [
        ("en", "1 item", "4 items", "Moved", "Not moved", "Waiting for the change"),
        ("es", "1 tarea", "4 tareas", "Mejoró", "Sin cambios", "Esperando el cambio"),
        ("de", "1 Aufgabe", "4 Aufgaben", "Verbessert", "Unverändert", "Wartet auf die Änderung"),
        ("fr", "1 tâche", "4 tâches", "Amélioré", "Inchangé", "En attente du changement"),
        ("ja", "1 件", "4 件", "改善あり", "変化なし", "変更待ち"),
    ])
    func improvementStringsAndPluralsResolveInAllFiveLocales(
        language: String, one: String, four: String, moved: String, notMoved: String, waiting: String
    ) throws {
        let folder = try #require(Bundle.module.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        let locale = Locale(identifier: language)
        #expect(MetricsStrings.count("metrics.improvements.items", 1, bundle: folder, locale: locale) == one)
        #expect(MetricsStrings.count("metrics.improvements.items", 4, bundle: folder, locale: locale) == four)
        #expect(MetricsViewModel.verdictStyle(for: .moved).word(bundle: folder) == moved)
        #expect(MetricsViewModel.verdictStyle(for: .notMoved).word(bundle: folder) == notMoved)
        #expect(MetricsViewModel.verdictStyle(for: .waitingForChange).word(bundle: folder) == waiting)
        for category in ImprovementCategory.allCases {
            let localized = MetricsStrings.category(category, bundle: folder)
            #expect(!localized.isEmpty && localized != "metrics.improvements.category.\(category.rawValue)")
        }
        #expect(try missingValues(in: Repository.url("Sources/CroisquesseinUI/Resources/Metrics.xcstrings")).isEmpty)
    }

    @MainActor @Test(arguments: [CaptureAppearance.light, .dark])
    func improvementsFixtureDrawsAllVerdictsAndStatusRoles(appearance: CaptureAppearance) throws {
        let state = try snapshot("state/metrics-improvements.json")
        let model = MetricsViewModel(metrics: state.metrics, period: .month, improvements: state.improvements)
        #expect(model.improvements.map(\.verdict) == [.moved, .notMoved, .wrongWay, .tooFewItems, .waitingForChange])
        #expect(model.improvements.filter(\.canMarkLanded).map(\.rowID) == ["H-45"])

        let bitmap = try #require(Capture.render(
            view: "metrics", snapshot: state, appearance: appearance, size: CGSize(width: 1280, height: 1000)))
        let scheme: ColorScheme = appearance == .dark ? .dark : .light
        for role in [StatusRole.landed, .attention, .failed, .running, .waiting].map(\.role) {
            let hue = role.value(in: scheme)
            var matchingPixels = 0
            for offset in stride(from: 0, to: bitmap.pixels.count, by: 4) {
                if bitmap.pixels[offset] == hue.red && bitmap.pixels[offset + 1] == hue.green
                    && bitmap.pixels[offset + 2] == hue.blue && bitmap.pixels[offset + 3] == 255 {
                    matchingPixels += 1
                }
            }
            #expect(matchingPixels > 50, "Each verdict's status role \(role.name) should be drawn visibly")
        }
    }
}
