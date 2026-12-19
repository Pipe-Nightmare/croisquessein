import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-160.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

/// The fixture with `change` made to its JSON first.
private func workspace(_ change: (inout [String: Any]) -> Void) throws -> CroisquesseinSnapshot {
    var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: workspaceState)) as? [String: Any])
    change(&json)
    return try CroisquesseinSnapshot.decode(from: JSONSerialization.data(withJSONObject: json))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private let older = "a1b2c3d"
private let newer = Workspace160.newer

/// Marks improvements landed without a service, remembering which.
private final class RecordingActions: MetricsActions, @unchecked Sendable {
    private(set) var marked: [String] = []

    func markLanded(_ fingerprint: String) async throws -> Bool {
        marked.append(fingerprint)
        return true
    }
}

/// S-160: every Metrics figure leads to its evidence. Selecting an account's bar shows what is behind
/// it and opens that account's events in Activity, whose Back returns to the same period and bar; a
/// commit opens beside the configuration before it in the same account and period; an improvement
/// opens its filed item's events and keeps Mark landed. Worker-stage accounting sits apart from the
/// account totals, with failed and unresolved work included and missing costs unknown.
@Suite @MainActor struct Workspace160Tests {
    // MARK: Figures

    @Test func bothPeriodsCarryEveryFigureAndTheirOwnWorkerStages() throws {
        let state = try workspace()
        let week = MetricsViewModel(snapshot: state, place: MetricsPlace(days: 7))
        let month = MetricsViewModel(snapshot: state, place: MetricsPlace(days: 30))
        let claudeWeek = try #require(week.accounts.first { $0.provider == .claudeCode }?.selected?.figures)
        let claudeMonth = try #require(month.accounts.first { $0.provider == .claudeCode }?.selected?.figures)
        // Items by tier, first attempt, escalation, hand-offs, usage per completion, cooldown, runaway stops.
        #expect((1...3).map(claudeWeek.completed(tier:)) == [1, 0, 0])
        #expect((1...3).map(claudeMonth.completed(tier:)) == [4, 3, 1])
        #expect(claudeWeek.firstAttempt.count == 1 && claudeMonth.firstAttempt.count == 6)
        #expect(claudeWeek.escalation.count == 0 && claudeMonth.escalation.count == 1)
        #expect(claudeWeek.handoff.count == 1 && claudeMonth.handoff.count == 2)
        #expect(claudeWeek.tokensPerCompletedItem == 21_400 && claudeMonth.tokensPerCompletedItem == 12_000)
        #expect(claudeWeek.cooldownSeconds == 1_800 && claudeMonth.cooldownSeconds == 7_200)
        #expect(claudeWeek.runawayStops == 1 && claudeMonth.runawayStops == 1)
        // An account with no items in the week reads as too few, not as zero rates.
        let codexWeek = try #require(week.accounts.first { $0.provider == .codex }?.selected?.figures)
        #expect(codexWeek.completedItems == 0 && codexWeek.tooFewItems && codexWeek.tokensPerCompletedItem == nil)

        // Worker stages follow the period, apart from the account totals, failed and unresolved work included.
        #expect(week.stages.days == 7 && month.stages.days == 30)
        #expect(week.stages.cohorts.map(\.status) == [.landed, .failed, .pending])
        #expect(month.stages.cohorts.map(\.status) == [.landed, .landed, .failed, .pending, .abandoned])
        #expect(week.stages.outcomes?.delivered == 1 && week.stages.outcomes?.failed == 1 && week.stages.outcomes?.pending == 1)
        #expect(month.stages.outcomes?.delivered == 8 && month.stages.outcomes?.unknown == 1)
        #expect(!week.stages.isEmpty)
        // No worker records at all is its own state, not a row of zeros.
        let none = MetricsViewModel(metrics: MetricsState(), period: .week)
        #expect(none.stages.isEmpty && none.stages.cohorts.isEmpty && none.stages.models.isEmpty)
        #expect(MetricsState().itemPeriod(days: 7) == nil && MetricsState().workerCosts(days: 30) == nil)
    }

    @Test func attemptsAreAttributedToTheirRecordedModelsAndMissingCostsStayUnknown() throws {
        let state = try workspace()
        let week = try #require(state.metrics.workerCosts(days: 7))
        // In the order components first name them; an attempt whose usage named no model kept apart.
        #expect(week.models.map(\.model) == ["claude-sonnet-4-5", "claude-haiku-4-5", nil, "gpt-5-codex"])
        #expect(week.models.map(\.executions) == [1, 1, 1, 1])
        #expect(week.models.map(\.observedTokens) == [6_400, 1_800, nil, 3_100])
        #expect(week.models.map(\.complete) == [true, true, false, false])
        let month = try #require(state.metrics.workerCosts(days: 30))
        // One model across cohorts adds up; a share with no count leaves its model unknown.
        let sonnet = try #require(month.models.first { $0.model == "claude-sonnet-4-5" })
        #expect(sonnet.executions == 9 && sonnet.observedTokens == 54_400 && sonnet.complete)
        let codex = try #require(month.models.first { $0.model == "gpt-5-codex" })
        #expect(codex.executions == 4 && codex.observedTokens == 12_200 && !codex.complete)

        let en = try localisation("en")
        let locale = Locale(identifier: "en")
        #expect(MetricsStrings.cost(nil, complete: false, bundle: en, locale: locale) == "Cost unknown")
        #expect(MetricsStrings.cost(3_100, complete: false, bundle: en, locale: locale) == "At least 3,100 tokens")
        #expect(MetricsStrings.cost(8_200, complete: true, bundle: en, locale: locale) == "8,200 tokens")
        #expect(MetricsStrings.cost(0, complete: true, bundle: en, locale: locale) == "0 tokens")
        #expect(MetricsStrings.perLanding(10_233.3, bundle: en, locale: locale) == "10,233 tokens per landing")
        #expect(MetricsStrings.perLanding(nil, bundle: en, locale: locale) == nil)
        #expect(MetricsStrings.model(nil, bundle: en) == "Model not recorded")
        #expect(MetricsStrings.model("gpt-5-codex", bundle: en) == "gpt-5-codex")
        let failed = try #require(week.cohorts.first { $0.status == .failed })
        #expect(failed.total.observedTokens == nil && failed.tokensPerLanding == nil)
        #expect(MetricsStrings.statusRole(.landed) == .landed && MetricsStrings.statusRole(.pending) == .waiting)
        #expect(MetricsStrings.statusRole(.failed) == .failed && MetricsStrings.statusRole(.abandoned) == .attention)
        #expect(MetricsStrings.tier(nil, bundle: en) == "No tier recorded")
        #expect(MetricsStrings.status(.abandoned, bundle: en) == "Parked")
    }

    // MARK: Configuration comparisons

    @Test func aCommitIsComparedWithTheConfigurationBeforeItInTheSameAccountAndPeriod() throws {
        let state = try workspace()
        let claude = try #require(state.metrics.account(.claudeCode)?.period(days: 30))
        #expect(claude.commit(before: newer)?.commit == older)
        // The first configuration, and one with no first use, have nothing before them.
        #expect(claude.commit(before: older) == nil)
        #expect(claude.commit(before: "no commit") == nil)
        #expect(claude.commit(before: "unknown") == nil)
        // Codex used only the newer commit: the comparison never borrows Claude Code's older one.
        #expect(state.metrics.account(.codex)?.period(days: 30)?.commit(before: newer) == nil)

        let place = MetricsViewModel.compare(.claudeCode, newer, in: MetricsPlace())
        #expect(place == MetricsPlace(days: 30, focus: .commit(.claudeCode, newer)))
        let model = MetricsViewModel(snapshot: state, place: place)
        let comparison = try #require(model.comparison)
        #expect(comparison.account == .claudeCode && comparison.days == 30)
        #expect(comparison.current.commit == newer && comparison.previous?.commit == older)
        #expect(comparison.current.figures.completedItems == 3 && comparison.previous?.figures.completedItems == 4)
        // S-180: the account's events in the comparison's period.
        #expect(comparison.evidence.filter
            == DecisionLogFilter(account: .claudeCode, period: ActivityPeriod(days: 30, end: try #require(state.now))))
        // Compare again closes it; the first configuration compares with nothing.
        #expect(MetricsViewModel.compare(.claudeCode, newer, in: place) == MetricsPlace(days: 30))
        let first = MetricsViewModel(snapshot: state, place: MetricsPlace(focus: .commit(.codex, newer)))
        #expect(first.comparison?.previous == nil && first.comparison?.current.commit == newer)
        // A commit not used in the period selects nothing.
        let gone = MetricsViewModel(snapshot: state, place: MetricsPlace(days: 7, focus: .commit(.codex, newer)))
        #expect(gone.comparison == nil && gone.place == MetricsPlace(days: 7))
        let en = try localisation("en")
        #expect(MetricsStrings.comparisonTitle(newer, older, bundle: en) == "e4f5a6b against a1b2c3d")
    }

    // MARK: Evidence

    @Test func selectingABarOpensItsAccountsActivityAndBackReturnsToTheSameBar() throws {
        let state = try workspace()
        let navigation = Navigation(view: Navigation.metrics)
        // Selecting the 7-day bar from the 30-day view switches period and selects it.
        let place = MetricsViewModel.select(.claudeCode, days: 7, in: navigation.metricsPlace)
        #expect(place == MetricsPlace(days: 7, focus: .account(.claudeCode)))
        navigation.metricsPlace = place
        let model = MetricsViewModel(snapshot: state, place: navigation.metricsPlace)
        #expect(model.focusedAccount == .claudeCode)
        let evidence = try #require(model.evidence[.claudeCode])
        // S-180: only the account's events in the selected period, not its whole history.
        let week = ActivityPeriod(days: 7, end: try #require(state.now))
        #expect(evidence.filter == DecisionLogFilter(account: .claudeCode, period: week))
        #expect(evidence.events == 2 && evidence.isAvailable)

        MetricsViewModel.open(evidence, at: model.place, in: navigation)
        #expect(navigation.view == Navigation.activity && navigation.activityReturn == Navigation.metrics)
        let filter = Navigation.activityFilter(in: try #require(navigation.item))
        #expect(filter == DecisionLogFilter(account: .claudeCode, period: week))
        let activity = ActivityModel(snapshot: state, filter: filter)
        #expect(activity.shown == 2 && activity.events.allSatisfy { $0.account == .claudeCode })
        #expect(Set(activity.events.map(\.item)) == ["tools/H-45", "alpha/S-121"])

        // Back lands on Metrics at the same period with the same bar selected, and is then gone.
        navigation.returnFromActivity()
        #expect(navigation.view == Navigation.metrics && navigation.item == nil)
        #expect(navigation.metricsPlace == place && navigation.activityReturn == nil)
        navigation.returnFromActivity()
        #expect(navigation.view == Navigation.metrics)

        // Leaving Activity any other way forgets Back.
        MetricsViewModel.open(evidence, at: place, in: navigation)
        navigation.destination = Navigation.projects
        #expect(navigation.activityReturn == nil)
        navigation.returnFromActivity()
        #expect(navigation.view == Navigation.projects)

        // Selecting the same bar again clears it; another period clears any selection.
        #expect(MetricsViewModel.select(.claudeCode, days: 7, in: place) == MetricsPlace(days: 7))
        #expect(MetricsViewModel.choose(.month, in: place) == MetricsPlace(days: 30))
        #expect(MetricsViewModel.choose(.week, in: place) == place)
    }

    @Test func aFigureWithNothingRecordedOpensNothing() throws {
        let state = try workspace()
        let place = MetricsPlace(days: 7, focus: .account(.codex))
        let model = MetricsViewModel(snapshot: state, place: place)
        let evidence = try #require(model.evidence[.codex])
        #expect(evidence.events == 0 && !evidence.isAvailable)
        let navigation = Navigation(view: Navigation.metrics)
        MetricsViewModel.open(evidence, at: place, in: navigation)
        #expect(navigation.view == Navigation.metrics && navigation.activityReturn == nil)
        // Outside a window nothing opens either.
        MetricsViewModel.open(try #require(model.evidence[.claudeCode]), at: place, in: nil)
        // The older initialiser reads no log, so it offers no evidence.
        let unlinked = MetricsViewModel(metrics: state.metrics, period: .week, improvements: state.improvements)
        #expect(unlinked.evidence.values.allSatisfy { !$0.isAvailable })
        #expect(unlinked.improvements.allSatisfy { $0.evidence?.isAvailable == false })
    }

    @Test func activityLinksCarryEveryFilterAndOlderLinksStillOpen() {
        let filter = DecisionLogFilter(project: "example/a b&c=d", run: "run-1", item: "alpha/S-1+2", account: .codex)
        let key = Navigation.activityKey(filter)
        #expect(Navigation.activityFilter(in: key) == filter)
        #expect(Navigation.activityFilter(in: Navigation.activityKey(.none)) == .none)
        #expect(Navigation.activityFilter(in: Navigation.activityKey(DecisionLogFilter(account: .claudeCode)))
            == DecisionLogFilter(account: .claudeCode))
        // A history link and a run, as before S-160.
        #expect(Navigation.activityFilter(in: Navigation.historyKey("alpha/S-1")) == DecisionLogFilter(item: "alpha/S-1"))
        #expect(Navigation.activityFilter(in: "run-20261218T080000Z") == DecisionLogFilter(run: "run-20261218T080000Z"))
        // An unknown account name is no account filter.
        #expect(Navigation.activityFilter(in: "filter:account=other") == .none)
    }

    @Test func improvementsKeepBaselineEffectAndMarkLandedAndOpenTheirFiledItem() async throws {
        let state = try workspace()
        let place = MetricsPlace(days: 7)
        let model = MetricsViewModel(snapshot: state, place: place)
        #expect(model.improvements.map(\.rowID) == ["H-41", "H-43", "H-45"])
        let locale = Locale(identifier: "en")
        let moved = model.improvements[0]
        #expect(moved.baselineText(locale: locale) == "12,400" && moved.afterText(locale: locale) == "8,200")
        #expect(moved.verdict == .moved && !moved.canMarkLanded)
        let movedEvidence = try #require(moved.evidence)
        #expect(movedEvidence.filter == DecisionLogFilter(project: "example/croisquessein", item: "croisquessein/H-41"))
        #expect(movedEvidence.events == 2)
        // Nothing in Activity names H-43: no evidence, and it says why.
        #expect(model.improvements[1].evidence?.isAvailable == false)
        #expect(MetricsStrings.noEvidence("H-43", bundle: try localisation("en")) == "Nothing in Activity names H-43 yet.")
        // The waiting one keeps Mark landed beside its evidence.
        let waiting = model.improvements[2]
        #expect(waiting.canMarkLanded && waiting.evidence?.events == 1)
        let actions = RecordingActions()
        #expect(try await waiting.markLanded(using: actions))
        #expect(actions.marked == ["tooling|scripts/build-lease.sh"])

        let navigation = Navigation(view: Navigation.metrics)
        MetricsViewModel.open(try #require(waiting.evidence), at: place, in: navigation)
        let filter = Navigation.activityFilter(in: try #require(navigation.item))
        #expect(filter == DecisionLogFilter(project: "example/tools", item: "tools/H-45"))
        #expect(ActivityModel(snapshot: state, filter: filter).shown == 1)
        navigation.returnFromActivity()
        #expect(navigation.view == Navigation.metrics && navigation.metricsPlace == place)
    }

    @Test func anImprovementWhoseRowTwoProjectsShareIsNoEvidence() throws {
        // Without a repository, H-41 in two projects is ambiguous; with one, its own project's opens.
        let state = try workspace { json in
            var decisions = json["decisions"] as? [String: Any] ?? [:]
            var entries = decisions["decisions"] as? [[String: Any]] ?? []
            entries.append([
                "at": "2026-12-11T08:00:00Z", "run": "run-other", "item": "other/H-41", "repository": "example/other",
                "kind": "dispatch", "account": "codex", "reason": "eligible",
            ])
            decisions["decisions"] = entries
            json["decisions"] = decisions
            var improvements = json["improvements"] as? [String: Any] ?? [:]
            var checks = improvements["checks"] as? [[String: Any]] ?? []
            var anywhere = checks[0]
            anywhere["repository"] = nil
            anywhere["fingerprint"] = "tokens|anywhere"
            checks.append(anywhere)
            improvements["checks"] = checks
            json["improvements"] = improvements
        }
        let model = MetricsViewModel(snapshot: state, place: MetricsPlace())
        #expect(model.improvements[0].evidence?.events == 2)
        let anywhere = try #require(model.improvements.last)
        #expect(anywhere.repository == nil && anywhere.evidence?.isAvailable == false)
        #expect(model.evidence[.codex]?.events == 1)
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func metricsLabelsReadInEveryLocaleWithZeroOneAndMany(language: String) throws {
        let bundle = try localisation(language)
        let english = try localisation("en")
        let locale = Locale(identifier: language)
        // A unit word some languages borrow unchanged.
        let shared: Set<String> = language == "es" ? ["workspace.metrics.stages.tokens"] : []
        for key in MetricsStrings.keys {
            let text = MetricsStrings.text(key, bundle: bundle)
            #expect(!text.isEmpty && !text.hasPrefix("workspace."), "\(language) \(key)")
            if language != "en", !shared.contains(key) {
                let counted = MetricsStrings.counted.contains(key)
                let shown = counted ? String(format: text, locale: locale, 2) : text
                let source = counted
                    ? String(format: MetricsStrings.text(key, bundle: english), locale: locale, 2)
                    : MetricsStrings.text(key, bundle: english)
                #expect(shown != source, "\(language) \(key)")
            }
        }
        // Zero, one and many each read differently, the number shown where there is one.
        for label in [
            { MetricsStrings.completed($0, bundle: bundle, locale: locale) },
            { MetricsStrings.openEvidence($0, bundle: bundle, locale: locale) },
            { MetricsStrings.items($0, bundle: bundle, locale: locale) },
            { MetricsStrings.attempts($0, bundle: bundle, locale: locale) },
        ] as [(Int) -> String] {
            let counts = [0, 1, 2].map(label)
            #expect(Set(counts).count == 3, "\(language) \(counts)")
            #expect(!counts[0].contains("0") && counts[2].contains("2"), "\(language) \(counts)")
        }
        // The period: one day and several read differently, the number shown for several.
        #expect(MetricsStrings.period(1, bundle: bundle, locale: locale) != MetricsStrings.period(7, bundle: bundle, locale: locale))
        #expect(MetricsStrings.period(7, bundle: bundle, locale: locale).contains("7"))
        #expect(MetricsStrings.period(30, bundle: bundle, locale: locale).contains("30"))
        // Spoken and visible labels name what they act on.
        let period = MetricsStrings.period(7, bundle: bundle, locale: locale)
        #expect(MetricsStrings.inspect(period, bundle: bundle).contains(period))
        #expect(MetricsStrings.evidenceScope(.claudeCode, bundle: bundle).contains("Claude Code"))
        #expect(MetricsStrings.back(to: Navigation.metrics, bundle: bundle)
            .contains(MetricsStrings.string("metrics.title", bundle: bundle)))
        #expect(MetricsStrings.comparisonTitle(newer, older, bundle: bundle).contains(newer))
        #expect(MetricsStrings.noEvidence("H-43", bundle: bundle).contains("H-43"))
        #expect(MetricsStrings.cost(1_234, complete: false, bundle: bundle, locale: locale)
            != MetricsStrings.cost(1_234, complete: true, bundle: bundle, locale: locale))
        #expect(MetricsStrings.cost(nil, complete: true, bundle: bundle, locale: locale)
            == MetricsStrings.text("workspace.metrics.stages.unknown", bundle: bundle))
        #expect(Set(WorkerCosts.Status.allStatuses.map { MetricsStrings.status($0, bundle: bundle) }).count == 4)
        #expect(Set([QueueItem.WorkerTier.fast, .default, nil].map { MetricsStrings.tier($0, bundle: bundle) }).count == 3)
    }

    // MARK: Captures

    static let views = [
        "workspace-160", "workspace-160-selected", "workspace-160-none", "workspace-160-compare",
        "workspace-160-first", "workspace-160-activity",
    ]

    @Test func theWorkspaceCapturesDrawEachStateInBothAppearances() throws {
        let state = try workspace()
        for view in Self.views {
            #expect(ViewCatalog.names.contains(view))
            #expect(!ViewCatalog.mainViews.map(\.name).contains(view))
        }
        var frames: [CaptureBitmap] = []
        for view in Self.views {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(
                    view: view, snapshot: state, appearance: appearance, size: CGSize(width: 1280, height: 1400))))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }

    @Test func theCaptureCommandWritesAMetricsPairFromTheFixture() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-160-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for appearance in ["light", "dark"] {
            let result = Capture.run(arguments: [
                "--view", "workspace-160-selected", "--state", workspaceState.path, "--appearance", appearance,
                "--out", out.path, "--size", "1280x1400",
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("workspace-160-selected-\(appearance).png").path))
        }
    }
}

private extension WorkerCosts.Status {
    static let allStatuses: [WorkerCosts.Status] = [.landed, .pending, .failed, .abandoned]
}
