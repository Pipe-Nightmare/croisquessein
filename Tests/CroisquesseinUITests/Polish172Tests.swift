import AppKit
@testable import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let alpha = "example/alpha"
private let beta = "example/beta"
private let lane = LaneKey(repository: alpha, lane: "WORKSPACE")

/// workspace-140.json with the setup read (a slice prompt, both checkouts) and the chooser naming
/// Codex, whose usage was read: alpha's WORKSPACE lane holds S-140, which can start, and S-141,
/// which waits on it; S-12, B-31, C-07 and beta's B-26 lie outside the lane.
private func polish() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-172.json")))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func laneScope() throws -> RunScope {
    try #require(ProjectsView.runScope(project: alpha, filters: WorkFilters(), lane: lane))
}

/// The lane's review over `state`, as Work lane reads it before anything starts.
private func review(_ state: CroisquesseinSnapshot, unavailable: [String: RunReview.Unavailable]? = nil) throws -> RunReview {
    RunReview(queue: state.queue, scope: try laneScope(), poolLimit: 2,
              unavailable: unavailable ?? ProjectsView.unavailable(in: state))
}

private func model(
    _ review: RunReview, _ check: RunScopeCheck?, bound: RunBound = .items(3), bundle: Bundle, locale: String = "en"
) -> RunScopeReviewModel {
    RunScopeReviewModel(review: review, mode: .unattended, bound: bound, projects: [alpha, beta], check: check,
                        bundle: bundle, boardBundle: bundle, runBundle: bundle, locale: Locale(identifier: locale),
                        timeZone: TimeZone(identifier: "UTC")!)
}

@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// A view in a real AppKit window of `size`, laid out until it settles.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView
    init(_ view: some View, size: CGSize, capture: Bool = true) {
        let host = NSHostingView(rootView: AnyView(view.environment(\.layoutProbe, probe)
            .environment(\.drawsForCapture, capture).frame(width: size.width, height: size.height)))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        self.host = host
        redraw()
    }
    func redraw() {
        for _ in 0..<6 {
            shell.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            shell.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
    func frame(_ name: String) -> CGRect? { probe.frames[name] }
    var names: String { probe.frames.keys.sorted().joined(separator: " ") }
    func close() { shell.close() }
}

/// The content of a 900 by 450 window beside the sidebar, and of a 1920 by 1080 one.
private let small = CGSize(width: 727, height: 398)
private let large = CGSize(width: 1747, height: 1028)

/// S-172: the review of a selected run states its exact scope before anything starts: the lane or
/// project beside what can start, what waits and the run's limit; the rows left out folded under
/// their count; and no promise of a start where nothing can start, the read is uncertain or stale.
@Suite(.serialized) @MainActor struct Polish172Tests {
    // MARK: Done when

    @Test func theConfirmationNamesTheLaneBesideStartableWaitingAndLimitCounts() throws {
        let state = try polish()
        let english = try localisation("en")
        let lane = try review(state)
        let check = RunScopeCheck.check(lane, in: state)
        #expect(check == RunScopeCheck(verdict: .ready(.codex), startable: 1, waiting: 1))
        let shown = model(lane, check, bundle: english)
        #expect(shown.summary == ["Lane: WORKSPACE", "1 can start", "1 waiting", "At most 3 items"])
        // The lane is said once, in the summary; the project stays above it.
        #expect(shown.headingTarget == ["Project: alpha"])
        #expect(model(lane, nil, bundle: english).headingTarget == shown.target)
        #expect(shown.spokenSummary == "Lane: WORKSPACE: 1 can start, 1 waiting, At most 3 items")
        #expect(shown.verdict?.text == "S-140 starts first, on Codex" && shown.verdict?.role == .landed)
        #expect(shown.promisesStart && !shown.isStale)
        #expect(shown.startableCandidates.map(\.number) == ["S-140"])
        #expect(shown.waiting.map(\.number) == ["S-141"])
        // A whole project names the project; an end time is the limit.
        let project = RunReview(queue: state.queue, scope: RunScope(repository: alpha), poolLimit: 2)
        let end = try #require(state.now).addingTimeInterval(5400)
        let whole = model(project, RunScopeCheck.check(project, in: state), bound: .until(end), bundle: english)
        #expect(whole.scopeName == "Project: alpha")
        #expect(whole.limitCount == "Until " + end.formatted(Date.FormatStyle(
            date: .abbreviated, time: .shortened, locale: Locale(identifier: "en"), timeZone: TimeZone(identifier: "UTC")!)))
    }

    // MARK: Tests

    @Test func aOneMatchListWarnsBesideTheFiltersWhileTheReviewCoversTheLane() throws {
        let state = try polish()
        let english = try localisation("en")
        let filters = WorkFilters(lane: "WORKSPACE")
        let one = ProjectsListModel(snapshot: state, project: alpha, query: WorkQuery(search: "S-140", filters: filters))
        #expect(one.shown.map(\.number) == ["S-140"])
        let scope = ProjectsView.runScope(project: alpha, filters: one.query.filters)
        #expect(scope == RunScope(repository: alpha, lane: "WORKSPACE"))
        let warning = try #require(ProjectsView.listScopeWarning(one, scope: scope, queue: state.queue, bundle: english))
        #expect(warning.text == "Work lane takes from all 2 items, not only those listed")
        #expect(warning.spoken == "Lane: WORKSPACE. Work lane takes from all 2 items, not only those listed")
        // No warning where the list shows every row the run covers, the filters alone narrow it, or
        // no project is open.
        let both = ProjectsListModel(snapshot: state, project: alpha, query: WorkQuery(search: "S-14", filters: filters))
        #expect(both.shown.count == 2)
        #expect(ProjectsView.listScopeWarning(both, scope: scope, queue: state.queue) == nil)
        let filtered = ProjectsListModel(snapshot: state, project: alpha, query: WorkQuery(filters: filters))
        #expect(ProjectsView.listScopeWarning(filtered, scope: scope, queue: state.queue) == nil)
        let all = ProjectsListModel(snapshot: state, query: WorkQuery(search: "S-140"))
        #expect(ProjectsView.listScopeWarning(all, scope: nil, queue: state.queue) == nil)
        // The state filter hides rows a run still takes, so it warns too.
        let ready = ProjectsListModel(snapshot: state, project: alpha,
                                      query: WorkQuery(filters: WorkFilters(lane: "WORKSPACE", state: .eligible)))
        #expect(ProjectsView.listScopeWarning(ready, scope: scope, queue: state.queue, bundle: english)?.text
            == warning.text)
        // The search only narrows the list: the review still covers one startable and one waiting row
        // under the limit of three.
        let lane = RunReview(queue: state.queue, scope: try #require(scope), poolLimit: 2,
                             unavailable: ProjectsView.unavailable(in: state))
        let shown = model(lane, RunScopeCheck.check(lane, in: state), bound: .items(3), bundle: english)
        #expect(shown.summary == ["Lane: WORKSPACE", "1 can start", "1 waiting", "At most 3 items"])
        // In the window the warning sits on the find bar's line, within the window, at both sizes.
        let entry = try #require(ViewCatalog.entry(named: "polish-172-list"))
        for size in [small, large] {
            let window = Shown(entry.makeView(state), size: size)
            defer { window.close() }
            let shownWarning = try #require(window.frame("list.scopeWarning"), "\(window.names)")
            #expect(shownWarning.maxX <= size.width && shownWarning.minX >= 0, "\(shownWarning) at \(size)")
        }
    }

    @Test func fourExclusionsFoldUnderACountWithReasonsApartFromWaitingAndTheLaneIsKept() async throws {
        let state = try polish()
        let english = try localisation("en")
        let lane = try review(state)
        let shown = model(lane, RunScopeCheck.check(lane, in: state), bundle: english)
        #expect(shown.excludedCount == "4 items left out")
        #expect(shown.excluded.map(\.text) == ["B-31: lane LOOP", "B-26: in beta", "S-12: lane BOARD", "C-07: lane DOCS"])
        #expect(shown.excludedToggle(open: false) == "4 items left out. Show reasons")
        #expect(shown.excludedToggle(open: true) == "4 items left out. Hide reasons")
        #expect(shown.waitingTitle == "Waiting in this selection" && shown.excludedTitle == "Left out of this run")
        // Waiting rows are included and never listed as left out, and the other way round.
        #expect(Set(shown.waiting.map(\.id)).isDisjoint(with: shown.excluded.map(\.id)))
        #expect(shown.waiting.first?.text.hasPrefix("S-141: ") == true)
        // Folded, the count shows and no reason does; unfolded, the reasons follow the count.
        let folded = try #require(ViewCatalog.entry(named: "polish-172"))
        let open = try #require(ViewCatalog.entry(named: "polish-172-open"))
        for size in [small, large] {
            let closed = Shown(folded.makeView(state), size: size)
            defer { closed.close() }
            let toggle = try #require(closed.frame("runReview.excluded"), "\(closed.names)")
            #expect(closed.frame("runReview.excluded.rows") == nil)
            let summary = try #require(closed.frame("runReview.summary"))
            let verdict = try #require(closed.frame("runReview.verdict"))
            let waiting = try #require(closed.frame("runReview.waiting"))
            #expect(summary.maxY <= verdict.minY && verdict.maxY <= waiting.minY && waiting.maxY <= toggle.minY)
            let unfolded = Shown(open.makeView(state), size: size)
            defer { unfolded.close() }
            let rows = try #require(unfolded.frame("runReview.excluded.rows"), "\(unfolded.names)")
            let start = try #require(unfolded.frame("runReview.start"))
            #expect(try #require(unfolded.frame("runReview.excluded")).maxY <= rows.minY && rows.maxY <= start.minY)
            #expect(rows.height > closed.frame("runReview.summary")!.height)
        }
        // Confirming sends the reviewed lane, whatever the list's filters became since, and the
        // indicator keeps naming the lane while the run runs.
        let control = RunControlModel(capture: RunControlState(mode: .unattended, itemCount: 3), now: state.now)
        await control.review(try laneScope(), in: state.queue, unavailable: ProjectsView.unavailable(in: state))
        let widened = ProjectsView.runScope(project: alpha, filters: WorkFilters())
        #expect(widened != control.reviewRequest?.scope)
        #expect(control.reviewRequest?.scope == RunScope(repository: alpha, lane: "WORKSPACE"))
        var run = HostedRunState()
        run.run = "run-172"
        run.running = true
        run.request = control.reviewRequest
        let running = RunControlModel(capture: RunControlState(), now: state.now, run: run)
        #expect(RunIndicator.keptScope(running, bundle: english, boardBundle: english) == "Project: alpha, Lane: WORKSPACE")
        run.running = false
        let ended = RunControlModel(capture: RunControlState(), now: state.now, run: run)
        #expect(RunIndicator.keptScope(ended, bundle: english) == nil)
    }

    @Test func zeroStartableUncertainAndStaleReviewsCannotPromiseAStart() throws {
        let state = try polish()
        let english = try localisation("en")
        // Zero: S-140 now waits as well, so the lane has nothing to take.
        var waits = state
        let index = try #require(waits.queue.items.firstIndex { $0.id == "alpha/S-140" })
        waits.queue.items[index].waitsOnItems = ["alpha/S-12"]
        let zero = try review(waits)
        let zeroCheck = RunScopeCheck.check(zero, in: waits)
        #expect(zeroCheck == RunScopeCheck(verdict: .nothing, startable: 0, waiting: 2))
        let zeroModel = model(zero, zeroCheck, bundle: english)
        #expect(!zeroModel.promisesStart && zeroModel.startableCount == "None can start")
        #expect(zeroModel.summary == ["Lane: WORKSPACE", "None can start", "2 waiting", "At most 3 items"])
        #expect(zeroModel.verdict?.text == WorkspaceStrings.text("workspace.runReview.none", bundle: english))
        // A missing prompt holds the only startable row: nothing can start, and it waits with its reason.
        var noPrompt = state
        noPrompt.config.setup?.prompts.templates[.slice] = nil
        let held = try review(noPrompt)
        let heldCheck = RunScopeCheck.check(held, in: noPrompt)
        #expect(heldCheck.verdict == .nothing && heldCheck.startable == 0 && heldCheck.waiting == 2)
        let heldModel = model(held, heldCheck, bundle: english)
        #expect(heldModel.waiting.map(\.text).first == "S-140: Needs a slice prompt")
        #expect(heldModel.startableCandidates.isEmpty && !heldModel.promisesStart)
        // Uncertain: no setup read, no account named, or a queue never read. Eligible only.
        var noSetup = state
        noSetup.config.setup = nil
        var noAccount = state
        noAccount.ledger.bestAccount = nil
        var unread = state
        unread.queue.queueRead = CommandRead(isSet: true)
        for uncertain in [noSetup, noAccount, unread] {
            let reviewed = try review(uncertain)
            let check = RunScopeCheck.check(reviewed, in: uncertain)
            #expect(check.verdict == .uncertain)
            let shown = model(reviewed, check, bundle: english)
            #expect(!shown.promisesStart && shown.startableCount == "1 eligible" && !shown.isStale)
            #expect(shown.verdict?.text.hasPrefix("Not confirmed") == true)
        }
        // Blocked: every account refuses new work.
        var paused = state
        for index in paused.accounts.accounts.indices { paused.accounts.accounts[index].paused = true }
        let blocked = RunScopeCheck.check(try review(paused), in: paused)
        #expect(blocked.verdict == .blocked && !blocked.promisesStart)
        // Stale: a refresh changed the queue, the last read failed, or the window's refresh did.
        let before = try review(state)
        var changed = state
        changed.queue.items.removeAll { $0.id == "alpha/S-141" }
        var failedRead = state
        failedRead.queue.queueRead.failure = CommandFailure(at: try #require(state.now), problem: .exited(1, stderr: ""))
        let checks = [
            RunScopeCheck.check(before, in: changed),
            RunScopeCheck.check(before, in: failedRead),
            RunScopeCheck.check(before, in: state,
                                status: WorkspaceStatus(host: "Studio", lastRefresh: state.now, failure: "offline")),
        ]
        for check in checks {
            #expect(check.verdict == .stale && !check.promisesStart)
            let shown = model(before, check, bundle: english)
            #expect(shown.isStale && shown.verdict?.text == "Out of date: the queue changed after this review")
            #expect(shown.reviewAgain == "Review again")
        }
        // Reviewing again keeps the reviewed lane and is current over the refreshed queue.
        let again = RunReview(queue: changed.queue, scope: before.scope, poolLimit: before.poolLimit,
                              unavailable: ProjectsView.unavailable(in: changed))
        #expect(again.scope == before.scope)
        #expect(RunScopeCheck.check(again, in: changed).verdict == .ready(.codex))
        // Without a check, the review keeps promising what it did before S-172.
        #expect(model(before, nil, bundle: english).promisesStart)
        #expect(model(before, nil, bundle: english).verdict == nil)
    }

    @Test func cancelPerformsNoWorkAndKeepsTheListAsItWas() async throws {
        let state = try polish()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.show(Navigation.projects)
        navigation.open(project: alpha)
        navigation.filter(.lane, "WORKSPACE")
        navigation.search = "S-140"
        ProjectsView.selection(in: navigation).wrappedValue = "alpha/S-140"
        let place = navigation.place
        let control = RunControlModel(capture: RunControlState(mode: .unattended, itemCount: 3), now: state.now)
        await control.review(try laneScope(), in: state.queue, unavailable: ProjectsView.unavailable(in: state))
        #expect(control.review != nil)
        control.dismissReview()
        #expect(control.review == nil && control.pending == nil && control.active == nil && control.problem == nil)
        #expect(control.reviewed == nil)
        #expect(navigation.place == place && navigation.project == alpha)
        #expect(ProjectsView.selection(in: navigation).wrappedValue == "alpha/S-140")
    }

    // MARK: Words

    @Test func everyLabelIsInFiveLanguagesWithZeroOneAndManyCounts() throws {
        let table = Repository.url("Sources/CroisquesseinUI/Resources/PolishProjects.xcstrings")
        #expect(try missingValues(in: table).isEmpty)
        let state = try polish()
        let lane = try review(state)
        let end = try #require(state.now).addingTimeInterval(5400)
        for locale in ["en", "es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            let words = Locale(identifier: locale)
            for key in PolishProjectsStrings.scopeKeys {
                #expect(PolishProjectsStrings.text(key, bundle: bundle) != key, "\(locale) \(key)")
            }
            let checks = [0, 1, 3].map { RunScopeCheck(verdict: .ready(.codex), startable: $0, waiting: $0) }
            let models = checks.map { model(lane, $0, bound: .items(max(1, $0.startable)), bundle: bundle, locale: locale) }
            for counted in [models.map(\.startableCount), models.map(\.waitingCount)] {
                #expect(Set(counted).count == 3 && counted[2].contains("3") && !counted.joined().contains("%"),
                        "\(locale) \(counted)")
                #expect(!counted[0].contains("0"), "\(locale) \(counted[0])")
            }
            let eligible = [0, 1, 3].map {
                String(format: PolishProjectsStrings.text("projects.scope.eligible", bundle: bundle), locale: words, $0)
            }
            #expect(Set(eligible).count == 3 && eligible[2].contains("3") && !eligible.joined().contains("%"),
                    "\(locale) \(eligible)")
            let limits = [1, 3].map { model(lane, checks[1], bound: .items($0), bundle: bundle, locale: locale).limitCount }
            #expect(Set(limits).count == 2 && limits[1].contains("3") && !limits.joined().contains("%"), "\(locale) \(limits)")
            let until = model(lane, checks[1], bound: .until(end), bundle: bundle, locale: locale).limitCount
            #expect(!until.contains("%") && until != limits[0], "\(locale) \(until)")
            let shown = models[1]
            #expect(shown.summary.first == shown.scopeName && shown.scopeName.contains("WORKSPACE"), "\(locale)")
            #expect(shown.summary.dropFirst().allSatisfy { shown.spokenSummary.contains($0) }, "\(locale) \(shown.spokenSummary)")
            #expect(shown.spokenSummary.contains("WORKSPACE"))
            let verdicts: [RunScopeCheck.Verdict] = [.ready(.codex), .nothing, .blocked, .uncertain, .stale]
            let lines = verdicts.compactMap { model(lane, RunScopeCheck(verdict: $0, startable: 1, waiting: 1),
                                                    bundle: bundle, locale: locale).verdict?.text }
            #expect(Set(lines).count == verdicts.count && !lines.joined().contains("%"), "\(locale) \(lines)")
            #expect(lines[0].contains("S-140") && lines[0].contains("Codex"), "\(locale) \(lines[0])")
            let toggles = [shown.excludedToggle(open: false), shown.excludedToggle(open: true)]
            #expect(Set(toggles).count == 2 && toggles.allSatisfy { $0.contains(shown.excludedCount) }, "\(locale)")
            let work = WorkspaceStrings.text("workspace.workLane", bundle: bundle)
            let warnings = [1, 2, 4].map { PolishProjectsStrings.listScope(work, covers: $0, bundle: bundle, locale: words) }
            #expect(Set(warnings).count == 3 && warnings.allSatisfy { $0.contains(work) } && warnings[2].contains("4")
                    && !warnings.joined().contains("%"), "\(locale) \(warnings)")
            let spoken = PolishProjectsStrings.listScopeSpoken(shown.scopeName, warning: warnings[1], bundle: bundle)
            #expect(spoken.contains(shown.scopeName) && spoken.contains(warnings[1]), "\(locale) \(spoken)")
        }
    }

    // MARK: Capture

    @Test func everyDesignedStateDrawsTheSummaryWithinTheReviewAtBothSizes() throws {
        let state = try polish()
        for name in ["polish-172", "polish-172-open", "polish-172-stale"] {
            let entry = try #require(ViewCatalog.entry(named: name))
            for size in [small, large] {
                let window = Shown(entry.makeView(state), size: size)
                defer { window.close() }
                let summary = try #require(window.frame("runReview.summary"), "\(name) \(window.names)")
                let start = try #require(window.frame("runReview.start"), "\(name)")
                #expect(summary.width <= 404 + 0.5 && summary.minX >= 0 && summary.maxX <= size.width, "\(name) \(summary)")
                #expect(summary.maxY <= start.minY, "\(name)")
                #expect((window.frame("runReview.again") != nil) == (name == "polish-172-stale"), "\(name)")
            }
        }
    }
}
