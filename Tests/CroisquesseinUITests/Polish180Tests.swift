import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let traced = Repository.fixture("state/polish-180.json")
private let metricsState = Repository.fixture("state/workspace-160.json")

private func polish() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: traced))
}

/// workspace-160.json with `change` made to its JSON first.
private func workspace(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> CroisquesseinSnapshot {
    var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: metricsState)) as? [String: Any])
    change(&json)
    return try CroisquesseinSnapshot.decode(from: JSONSerialization.data(withJSONObject: json))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func date(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }

/// The fixture's attempt `number`'s execution.
private func execution(_ number: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", number) }

/// Workspace memory kept in the test.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// `view` for `navigation` in a real AppKit window of `size`, laid out until it settles.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView

    init(_ view: some View, _ navigation: Navigation, size: CGSize) {
        let root = view.environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe)
            .environment(\.timeZone, TimeZone(identifier: "UTC")!)
        let host = NSHostingView(rootView: AnyView(root))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        self.host = host
        for _ in 0..<6 {
            shell.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            shell.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    func frame(_ name: String) -> CGRect? { probe.frames[name] }
}

/// S-180: every Metrics total leads to what contributed to it. A link beside the total opens only
/// that account's activity in the chosen period, the same records the chart's selected bar opens,
/// and Back returns to that total. Rates show the observations they count, and zero observations
/// and evidence Activity does not hold are told apart.
@Suite @MainActor struct Polish180Tests {
    // MARK: Scope

    @Test func theLinkBesideATotalAndTheChartsBarOpenTheSameScopedRecords() throws {
        let state = try polish()
        let now = try #require(state.now)
        let model = MetricsViewModel(snapshot: state, place: MetricsPlace(days: 7))
        let trace = try #require(model.traces[.claudeCode])
        #expect(trace.state == .sessions && trace.sessions == 2 && trace.days == 7)
        #expect(trace.evidence.filter == DecisionLogFilter(account: .claudeCode, period: ActivityPeriod(days: 7, end: now)))
        // The keyboard route: the link beside the total.
        let byLink = Navigation(view: Navigation.metrics)
        MetricsViewModel.open(trace.evidence, at: trace.place, in: byLink)
        // The chart route: select the bar, then open what is behind it.
        let byChart = Navigation(view: Navigation.metrics)
        byChart.metricsPlace = MetricsViewModel.select(.claudeCode, days: 7, in: MetricsPlace())
        let selected = MetricsViewModel(snapshot: state, place: byChart.metricsPlace)
        MetricsViewModel.open(try #require(selected.evidence[.claudeCode]), at: selected.place, in: byChart)
        #expect(byLink.view == Navigation.activity && byLink.item == byChart.item)
        #expect(byLink.metricsPlace == byChart.metricsPlace && byLink.activityReturn == byChart.activityReturn)
        // Activity holds only Claude Code's events of the last 7 days: nothing from S-110, 13 days ago.
        let filter = Navigation.activityFilter(in: try #require(byLink.item))
        let activity = ActivityModel(snapshot: state, filter: filter)
        #expect(activity.shown == trace.evidence.events && activity.shown > 0)
        #expect(activity.events.allSatisfy { $0.account == .claudeCode && filter.period?.contains($0.at) == true })
        #expect(Set(activity.events.map(\.item)) == ["alpha/S-120", "alpha/S-121", "alpha/S-122"])
        // Its attempts are the exact ones that ran there, each to inspect in place.
        let attempts = activity.projects.flatMap(\.items).flatMap(\.attempts).map(\.execution)
        #expect(attempts.contains(execution(1)) && attempts.contains(execution(3)) && !attempts.contains(execution(6)))
        var place = ActivityPlace(filter: filter)
        place.select(execution(3), in: activity)
        #expect(place.selection == execution(3))
    }

    @Test func equalTotalsInEachPeriodOpenTheirOwnContributorsAndBackReturnsToTheSameTotal() throws {
        let state = try polish()
        let week = MetricsViewModel(snapshot: state, place: MetricsPlace(days: 7))
        let month = MetricsViewModel(snapshot: state, place: MetricsPlace(days: 30))
        let claudeWeek = try #require(week.traces[.claudeCode])
        let claudeMonth = try #require(month.traces[.claudeCode])
        // The same total in both periods conceals another contributor in the longer one.
        #expect(week.accounts[0].selected?.figures.completedItems == month.accounts[0].selected?.figures.completedItems)
        #expect(claudeWeek.sessions == 2 && claudeMonth.sessions == 3)
        #expect(claudeWeek.evidence.filter != claudeMonth.evidence.filter)
        #expect(claudeMonth.evidence.events > claudeWeek.evidence.events)
        let navigation = Navigation(view: Navigation.metrics)
        for (trace, extra) in [(claudeWeek, false), (claudeMonth, true)] {
            navigation.metricsPlace = MetricsPlace(days: trace.days)
            MetricsViewModel.open(trace.evidence, at: trace.place, in: navigation)
            let filter = Navigation.activityFilter(in: try #require(navigation.item))
            #expect(filter.period?.days == trace.days)
            let items = Set(ActivityModel(snapshot: state, filter: filter).events.map(\.item))
            #expect(items.contains("alpha/S-110") == extra, "\(trace.days)")
            // Back lands on Metrics in that period with that account's total selected.
            navigation.returnFromActivity()
            #expect(navigation.view == Navigation.metrics)
            #expect(navigation.metricsPlace == MetricsPlace(days: trace.days, focus: .account(.claudeCode)))
            let back = MetricsViewModel(snapshot: state, place: navigation.metricsPlace)
            #expect(back.focusedAccount == .claudeCode && back.traces[.claudeCode] == trace)
        }
        // Switching provider opens that account's own records; Codex's two periods hold the same.
        let codexWeek = try #require(week.traces[.codex])
        let codexMonth = try #require(month.traces[.codex])
        #expect(codexWeek.evidence.filter.account == .codex && codexWeek.evidence.events == codexMonth.evidence.events)
        MetricsViewModel.open(codexWeek.evidence, at: codexWeek.place, in: navigation)
        let codex = ActivityModel(snapshot: state, filter: Navigation.activityFilter(in: try #require(navigation.item)))
        #expect(codex.shown > 0 && codex.events.allSatisfy { $0.account == .codex })
        navigation.returnFromActivity()
        #expect(navigation.metricsPlace == MetricsPlace(days: 7, focus: .account(.codex)))
        // A selected commit's comparison carries the period too.
        let compared = MetricsViewModel(snapshot: state, place: MetricsPlace(days: 7, focus: .commit(.claudeCode, "e4f5a6b")))
        #expect(compared.comparison?.evidence == claudeWeek.evidence)
    }

    @Test func aPeriodKeepsOnlyWhatHappenedAfterItsStartAndUpToItsEnd() throws {
        let end = try date("2026-12-18T09:20:00Z")
        let period = ActivityPeriod(days: 7, end: end)
        #expect(period.start == end - 7 * 86_400)
        #expect(!period.contains(period.start) && period.contains(period.start + 1) && period.contains(end))
        #expect(!period.contains(end + 1))
        let filter = DecisionLogFilter(account: .codex, period: period)
        #expect(filter.keeps(project: "p", run: "r", item: "i", account: .codex, at: end))
        // Without a time an event belongs to no period; without a period any time is kept.
        #expect(!filter.keeps(project: "p", run: "r", item: "i", account: .codex))
        #expect(DecisionLogFilter(account: .codex).keeps(project: "p", run: "r", item: "i", account: .codex))
        // The decision log keeps the same rule for its entries.
        let decision = try #require(try polish().decisions.decisions.first)
        let entries = DecisionLogViewModel(
            decisions: DecisionsState(decisions: [decision]),
            filter: DecisionLogFilter(period: ActivityPeriod(days: 30, end: end))).entries
        #expect(entries.count == 1)
        #expect(DecisionLogViewModel(decisions: DecisionsState(decisions: [decision]),
                                     filter: DecisionLogFilter(period: period)).entries.isEmpty)
    }

    @Test func activityLinksCarryThePeriodAndAMalformedOneIsNoPeriod() throws {
        let end = try date("2026-12-18T09:00:00Z")
        let filter = DecisionLogFilter(account: .claudeCode, period: ActivityPeriod(days: 30, end: end))
        let key = Navigation.activityKey(filter)
        #expect(Navigation.activityFilter(in: key) == filter)
        #expect(key != Navigation.activityKey(DecisionLogFilter(account: .claudeCode, period: ActivityPeriod(days: 7, end: end))))
        for broken in ["filter:account=codex&days=7", "filter:account=codex&until=2026-12-18T09:00:00Z",
                       "filter:account=codex&days=0&until=2026-12-18T09:00:00Z",
                       "filter:account=codex&days=7&until=yesterday"] {
            #expect(Navigation.activityFilter(in: broken) == DecisionLogFilter(account: .codex), "\(broken)")
        }
        // Clearing the period keeps every other filter; Reset clears it with the rest.
        var place = ActivityPlace(filter: filter)
        place.filter.period = nil
        #expect(place.filter == DecisionLogFilter(account: .claudeCode))
        place = ActivityPlace(filter: filter)
        place.reset()
        #expect(place.filter == .none)
    }

    // MARK: Explanations

    @Test func zeroObservationsAndEvidenceActivityDoesNotHoldReadDifferently() throws {
        let state = try workspace()
        let week = MetricsViewModel(snapshot: state, place: MetricsPlace(days: 7))
        let month = MetricsViewModel(snapshot: state, place: MetricsPlace(days: 30))
        // Codex: no session ended in 7 days, and 5 in 30 days that Activity has no event of.
        let none = try #require(week.traces[.codex])
        let unrecorded = try #require(month.traces[.codex])
        #expect(none.state == .none && unrecorded.state == .unrecorded && unrecorded.sessions == 5)
        let english = try localisation("en")
        let locale = Locale(identifier: "en")
        #expect(MetricsTraceStrings.trace(none, bundle: english, locale: locale) == "No sessions ended in this period.")
        #expect(MetricsTraceStrings.trace(unrecorded, bundle: english, locale: locale)
            == "Activity holds no record of these 5 sessions.")
        // Claude Code's 7 days: four sessions, two events in the period.
        let claude = try #require(week.traces[.claudeCode])
        #expect(claude.state == .sessions && claude.evidence.events == 2)
        #expect(MetricsTraceStrings.trace(claude, bundle: english, locale: locale) == "View 4 contributing sessions")
        // Events with no ended session yet offer the activity itself.
        let started = try workspace { json in
            var metrics = json["metrics"] as! [String: Any]
            var accounts = metrics["accounts"] as! [[String: Any]]
            var periods = accounts[0]["periods"] as! [[String: Any]]
            var figures = periods[0]["figures"] as! [String: Any]
            figures["sessions"] = 0
            periods[0]["figures"] = figures
            accounts[0]["periods"] = periods
            metrics["accounts"] = accounts
            json["metrics"] = metrics
        }
        let activity = try #require(MetricsViewModel(snapshot: started, place: MetricsPlace(days: 7)).traces[.claudeCode])
        #expect(activity.state == .activity)
        #expect(MetricsTraceStrings.trace(activity, bundle: english, locale: locale) == "Open 2 events in Activity")
        // An account with no figures for the period has no total to trace.
        let empty = MetricsViewModel(snapshot: CroisquesseinSnapshot(), place: MetricsPlace())
        #expect(empty.traces.isEmpty)
        // Rates show what they count; nothing to count reads apart from a rate.
        #expect(MetricsTraceStrings.observed(MetricsRatio(count: 1, of: 3, tooFewItems: false), bundle: english,
                                             locale: locale) == "1 of 3")
        #expect(MetricsTraceStrings.observed(MetricsRatio(count: 0, of: 0, tooFewItems: false), bundle: english,
                                             locale: locale) == "No observations")
    }

    // MARK: Return

    @Test func anAttemptFollowedFromTracedEvidenceReturnsToItAndToTheTotal() throws {
        let state = try polish()
        let navigation = Navigation(view: Navigation.metrics)
        navigation.attach(host: "polish-180-return", store: MemoryStore())
        let trace = try #require(MetricsViewModel(snapshot: state, place: MetricsPlace(days: 7)).traces[.claudeCode])
        MetricsViewModel.open(trace.evidence, at: trace.place, in: navigation)
        let link = try #require(navigation.item)
        // Follow one exact attempt's result into Projects.
        let activity = ActivityModel(snapshot: state, filter: Navigation.activityFilter(in: link))
        let result = try #require(activity.projects.flatMap(\.items).first { $0.item == "alpha/S-121" }?.resultLinks.first)
        ActivityModel.open(result, in: navigation)
        #expect(navigation.view == Navigation.projects && navigation.item == Navigation.resultKey(execution(3)))
        #expect(navigation.activityReturn == nil && navigation.heldActivity?.link == link)
        // Activity from the sidebar returns to the same scoped records with Back to Metrics.
        navigation.destination = Navigation.activity
        #expect(navigation.item == link && navigation.activityReturn == Navigation.metrics)
        #expect(navigation.heldActivity == nil)
        navigation.returnFromActivity()
        #expect(navigation.view == Navigation.metrics && navigation.metricsPlace == trace.place)
        // Going anywhere else first forgets the evidence.
        MetricsViewModel.open(trace.evidence, at: trace.place, in: navigation)
        ActivityModel.open(result, in: navigation)
        navigation.destination = Navigation.overview
        navigation.destination = Navigation.activity
        #expect(navigation.item == nil && navigation.activityReturn == nil)
        // A result opened from Activity no figure opened holds nothing.
        navigation.show(Navigation.activity, item: link)
        ActivityModel.open(result, in: navigation)
        #expect(navigation.heldActivity == nil)
    }

    // MARK: Window

    @Test func theLinkSitsBesideEachTotalAndWrapsUnderItInANarrowWindow() throws {
        let state = try polish()
        for (size, beside) in [(CGSize(width: 1920, height: 1080), true), (CGSize(width: 700, height: 800), false)] {
            let navigation = Navigation(view: Navigation.metrics)
            navigation.metricsPlace = MetricsPlace(days: 7)
            let shown = Shown(MetricsView(snapshot: state), navigation, size: size)
            defer { shown.shell.close() }
            #expect(shown.host.frame.size == size, "\(size) \(shown.host.frame)")
            for provider in Provider.allCases {
                let total = try #require(shown.frame("metrics.total.\(provider.rawValue)"), "\(size) \(provider)")
                let link = try #require(shown.frame("metrics.trace.\(provider.rawValue)"), "\(size) \(provider)")
                #expect(link.maxX <= size.width + 0.5 && link.width >= 40, "\(size) \(link)")
                if beside {
                    #expect(link.minX >= total.maxX && link.minY < total.maxY, "\(size) \(provider) \(total) \(link)")
                } else {
                    #expect(link.minY >= total.maxY - 0.5, "\(size) \(provider) \(total) \(link)")
                }
            }
        }
    }

    @Test func tracedActivityDrawsOnlyThePeriodsEventsWithBackAtSmallAndLargeSizes() throws {
        let state = try polish()
        let trace = try #require(MetricsViewModel(snapshot: state, place: MetricsPlace(days: 7)).traces[.claudeCode])
        let all = ActivityModel(snapshot: state)
        let kept = ActivityModel(snapshot: state, filter: trace.evidence.filter)
        let hidden = all.projects.flatMap(\.items).filter { group in
            !kept.projects.flatMap(\.items).contains { $0.id == group.id }
        }
        #expect(hidden.contains { $0.item == "alpha/S-110" })
        for (index, size) in [CGSize(width: 700, height: 600), CGSize(width: 1920, height: 1080)].enumerated() {
            let navigation = Navigation(view: Navigation.metrics)
            navigation.attach(host: "polish-180-window-\(index)", store: MemoryStore())
            MetricsViewModel.open(trace.evidence, at: trace.place, in: navigation)
            let shown = Shown(DecisionLogView(snapshot: state), navigation, size: size)
            defer { shown.shell.close() }
            #expect(shown.host.frame.size == size, "\(size) \(shown.host.frame)")
            for group in kept.projects.flatMap(\.items) {
                let card = try #require(shown.frame("activity.item.\(group.id)"), "\(size) \(group.item)")
                #expect(card.maxX <= size.width + 0.5, "\(size) \(card)")
            }
            for group in hidden {
                #expect(shown.frame("activity.item.\(group.id)") == nil, "\(size) \(group.item)")
            }
        }
    }

    /// The window at 760 points as `workspace-160-activity` captures it: the account filter opens
    /// every timeline, and the page still fits beside the sidebar. A page wider than the window is
    /// centred across both edges, pushing the sidebar off the left and the cards' links and
    /// chevrons off the right (B-38), so the sidebar keeps its full width and the page's own
    /// background shows past the cards at the right edge.
    @Test(arguments: [CaptureAppearance.light, .dark])
    func aFilteredActivityWithEveryTimelineOpenFitsA760PointWindow(appearance: CaptureAppearance) throws {
        let state = try polish()
        let filter = DecisionLogFilter(account: .claudeCode)
        let model = ActivityModel(snapshot: state, filter: filter)
        let groups = model.projects.flatMap(\.items)
        #expect(groups.count >= 3 && groups.allSatisfy { ActivityPlace(filter: filter).isOpen($0, in: model) })
        let frame = try #require(Capture.render(view: "workspace-160-activity", snapshot: state,
                                                appearance: appearance, size: CGSize(width: 760, height: 800)))
        func colour(_ x: CGFloat, _ y: CGFloat) -> (r: Double, g: Double, b: Double, a: Double) {
            frame.rgba(x: Int(x * Renderer.scale), y: Int(y * Renderer.scale))
        }
        func same(_ a: (r: Double, g: Double, b: Double, a: Double), _ b: (r: Double, g: Double, b: Double, a: Double)) -> Bool {
            abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) < 0.03
        }
        // Below the sidebar's last entry, its background runs from the window's left edge to its own.
        let sidebar = colour(2, 380), page = colour(MainWindow.sidebarWidth + 8, 500)
        #expect(same(colour(MainWindow.sidebarWidth - 4, 380), sidebar), "\(appearance)")
        #expect(!same(sidebar, page), "\(appearance)")
        // At the right edge the page's background, not a card cut by the window.
        #expect(same(colour(757, 500), page), "\(appearance)")
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyTraceLabelReadsInEveryLocaleWithZeroOneAndMany(language: String) throws {
        let bundle = try localisation(language)
        let english = try localisation("en")
        let locale = Locale(identifier: language)
        #expect(PolishFollowupStrings.keys.filter(MetricsTraceStrings.keys.contains) == MetricsTraceStrings.keys)
        for key in MetricsTraceStrings.keys {
            let text = MetricsTraceStrings.text(key, bundle: bundle)
            #expect(!text.isEmpty && text != key, "\(language) \(key)")
            if language != "en" {
                let counted = MetricsTraceStrings.counted.contains(key)
                let shown = counted ? String(format: text, locale: locale, 2) : text
                let source = counted
                    ? String(format: MetricsTraceStrings.text(key, bundle: english), locale: locale, 2)
                    : MetricsTraceStrings.text(key, bundle: english)
                #expect(shown != source, "\(language) \(key)")
            }
        }
        // Zero, one and many sessions read differently, the number shown where there is one.
        let sessions = [0, 1, 2].map { MetricsTraceStrings.sessions($0, bundle: bundle, locale: locale) }
        #expect(Set(sessions).count == 3 && !sessions[0].contains("0") && sessions[2].contains("2"),
                "\(language) \(sessions)")
        #expect(MetricsTraceStrings.unrecorded(5, bundle: bundle, locale: locale).contains("5"))
        if language != "ja" {
            #expect(MetricsTraceStrings.unrecorded(1, bundle: bundle, locale: locale)
                != MetricsTraceStrings.unrecorded(2, bundle: bundle, locale: locale).replacingOccurrences(of: "2", with: "1"))
            #expect(MetricsTraceStrings.within(1, bundle: bundle, locale: locale)
                != MetricsTraceStrings.within(7, bundle: bundle, locale: locale).replacingOccurrences(of: "7", with: "1"))
        }
        // Visible and spoken words name the account and the period.
        for days in [7, 30] {
            let within = MetricsTraceStrings.within(days, bundle: bundle, locale: locale)
            #expect(within.contains("\(days)"), "\(language) \(within)")
            for text in [MetricsTraceStrings.scope(.claudeCode, days: days, bundle: bundle, locale: locale),
                         MetricsTraceStrings.hint(.codex, days: days, bundle: bundle, locale: locale)] {
                #expect(text.contains(within) && (text.contains("Claude Code") || text.contains("Codex")),
                        "\(language) \(text)")
            }
        }
        let observed = MetricsTraceStrings.observed(MetricsRatio(count: 1, of: 3, tooFewItems: false),
                                                    bundle: bundle, locale: locale)
        #expect(observed.contains("1") && observed.contains("3"), "\(language) \(observed)")
        #expect(MetricsTraceStrings.observed(MetricsRatio(count: 0, of: 0, tooFewItems: false), bundle: bundle,
                                             locale: locale) == MetricsTraceStrings.text("followup.metrics.observed.none",
                                                                                         bundle: bundle))
    }

    // MARK: Captures

    @Test func theTracedCapturesDrawInBothAppearancesApartFromTheirNeighbours() throws {
        let state = try polish()
        #expect(ViewCatalog.names.contains("polish-180"))
        #expect(!ViewCatalog.mainViews.map(\.name).contains("polish-180"))
        var frames: [CaptureBitmap] = []
        for view in ["polish-180", "polish-179", "workspace-160-selected"] {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(
                    view: view, snapshot: state, appearance: appearance, size: CGSize(width: 1280, height: 900))))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }
}
