import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

@Suite struct MetricsViewModelTests {
    private func snapshot() throws -> CroisquesseinSnapshot {
        try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/metrics-month.json")))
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
}
