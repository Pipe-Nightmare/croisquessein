import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-150.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private let alpha = "example/alpha"
private let beta = "example/beta"
private let runA = "run-20261216T080000Z"
private let runB = "run-20261217T070000Z"
private let runC = "run-20261218T090000Z"
private let answerID = "answered:decision:example/alpha:D-70@1797490200"

/// The fixture's attempt `number`'s execution.
private func execution(_ number: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", number) }

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

private func group(_ model: ActivityModel, _ item: String) throws -> ActivityModel.ItemGroup {
    try #require(model.projects.flatMap(\.items).first { $0.item == item }, "\(item)")
}

/// What each of an item's events records, oldest first.
private func kinds(_ group: ActivityModel.ItemGroup) -> [ActivityModel.EventKind] { group.events.map(\.kind) }

/// S-150: Activity reads by item and attempt. Routing, answers, attempts and outcomes are grouped by
/// project and item, oldest first, under the exact attempt each belongs to; project, run, account
/// and item filters intersect and reset without losing the selected attempt; each event opens its
/// durable result, live session or recorded answer, or says why it cannot.
@Suite @MainActor struct Workspace150Tests {
    // MARK: Grouping

    @Test func eventsAreGroupedByProjectAndItemAndReadOldestFirstUnderTheirAttempts() throws {
        let model = ActivityModel(snapshot: try workspace())
        // 16 decisions, 5 stored attempts and one answer that resumed one item.
        #expect(model.total == 22 && model.shown == 22 && model.emptyState == nil)
        // Named projects by name, the run's stop (recorded without one) last.
        #expect(model.projects.map(\.project) == [alpha, beta, ""])
        // Within a project, the item with the newest activity first.
        #expect(model.projects[0].items.map(\.item) == ["alpha/S-122", "alpha/S-119", "alpha/S-121", "alpha/S-120"])
        #expect(model.projects[2].items.map(\.item) == [runB])
        for event in model.projects.flatMap({ $0.items.flatMap(\.events) }) {
            #expect(!event.text.isEmpty, "\(event.id)")
        }
        for item in model.projects.flatMap(\.items) {
            #expect(item.events.map(\.at) == item.events.map(\.at).sorted(), "\(item.item)")
        }

        // The closed item reads as a story: its first attempt, the park and answer between, then
        // the attempt that landed, each section oldest first.
        let closed = try group(model, "alpha/S-120")
        #expect(closed.title == nil)
        #expect(kinds(closed) == [
            .routing(.dispatch), .attempt, .routing(.outcome), .routing(.park), .answer, .routing(.unpark),
            .routing(.dispatch), .attempt, .routing(.outcome),
        ])
        #expect(closed.sections.map { $0.attempt?.number } == [1, nil, 2])
        #expect(closed.sections.map(\.events.count) == [3, 3, 3])
        // Its attempts compared: number, state, account and the reason for the latest step.
        #expect(closed.attempts.map(\.number) == [1, 2])
        #expect(closed.attempts.map(\.state) == [.outcome(.failed), .outcome(.landed)])
        #expect(closed.attempts.map(\.account) == [.claudeCode, .codex])
        #expect(closed.attempts.map(\.reason) == [
            "the build target does not compile on the Studio", "origin/master..HEAD counts 0 after a fetch",
        ])
        #expect(closed.attempts.map(\.run) == [runA, runB])

        // An item still in the queue keeps its title; an item whose attempt was handed off shows
        // both attempts of the one run apart.
        #expect(try group(model, "alpha/S-122").title == "Show each attempt's reason in Activity")
        let handedOff = try group(model, "alpha/S-121")
        #expect(kinds(handedOff) == [.routing(.dispatch), .attempt, .routing(.resume), .attempt, .routing(.outcome)])
        #expect(handedOff.sections.map { $0.attempt?.number } == [1, 2])
        #expect(handedOff.attempts.map(\.stage) == ["single", "handoff"])
        #expect(handedOff.attempts.map(\.state) == [.stopped, .outcome(.landed)])

        // Events at the same second: an attempt's end comes before the outcome taken on it.
        var tied = try workspace()
        tied.decisions.decisions[8].at = date("2026-12-17T07:45:00Z")
        let story = try group(ActivityModel(snapshot: tied), "alpha/S-120")
        #expect(Array(kinds(story).suffix(2)) == [.attempt, .routing(.outcome)])
    }

    @Test func eachDecisionNamesTheExactAttemptByWhatItDoes() throws {
        let state = try workspace()
        let history = try #require(state.results)
        let log = state.decisions.decisions
        let named = log.map { history.attempt(for: $0)?.execution }
        #expect(named == [
            execution(1), execution(1), nil, nil, execution(2), nil, execution(3), execution(4), execution(2), nil,
            execution(5), execution(4), nil, execution(5), nil, nil,
        ])
        // The resume names the attempt it began, never the one it replaced, which the older link
        // (newest attempt in the run that ended by then) took.
        #expect(ActivityResultLink.result(for: log[7], in: history)?.execution == execution(3))
        // A wait while an attempt is running names it; one outside every attempt names none.
        var during = log[9]
        during.at = date("2026-12-17T07:10:00Z")
        during.item = "alpha/S-121"
        during.repository = alpha
        #expect(history.attempt(for: during)?.execution == execution(3))
        // An outcome logged in another run than its attempt's falls back to the newest attempt at
        // the item that had ended by then; another repository's item of the same name is not it.
        var elsewhere = log[11]
        elsewhere.run = runC
        #expect(history.attempt(for: elsewhere)?.execution == execution(4))
        elsewhere.repository = "example/other"
        #expect(history.attempt(for: elsewhere) == nil)
        // A dispatch after every stored attempt at the item ended names none.
        var late = log[4]
        late.at = date("2026-12-17T09:00:00Z")
        #expect(history.attempt(for: late) == nil)
        #expect([Decision.Kind.dispatch, .wait, .tierChange, .park, .unpark, .outcome, .resume, .stop]
            .filter(\.startsAttempt) == [.dispatch, .resume])

        // Activity carries each attempt into its events and gives the attempt its account.
        let model = ActivityModel(snapshot: state)
        let events = model.events.filter { $0.execution == execution(4) }
        #expect(events.map(\.kind) == [.routing(.resume), .attempt, .routing(.outcome)])
        #expect(events.allSatisfy { $0.attempt == 2 })
        #expect(model.attempt(execution(4))?.account == .codex)
        #expect(model.attempt(execution(3))?.account == .claudeCode)
        #expect(model.attempt("unknown") == nil)
    }

    // MARK: Filters

    @Test func filteringACompletedRunRevealsTheExactAttemptAndReasonBehindEachEvent() throws {
        let state = try workspace()
        let model = ActivityModel(snapshot: state, filter: DecisionLogFilter(run: runB))
        #expect(model.events.allSatisfy { $0.run == runB })
        // The answer belongs to no run, so a run filter leaves it out.
        #expect(!model.events.contains { $0.kind == .answer })
        #expect(model.shown == 16 && model.total == 22)
        let logged = state.decisions.decisions.filter { $0.run == runB }
        for decision in logged {
            let event = try #require(model.events.first { $0.at == decision.at && $0.item == decision.item })
            // Every reason exactly as logged.
            #expect(event.text == decision.reason)
            #expect(event.details.contains(.init(key: "run", value: runB)))
            #expect(event.details.contains(.init(key: "kind", value: decision.kind.rawValue)))
            let attempt = state.results?.attempt(for: decision)
            #expect(event.execution == attempt?.execution, "\(decision.item) \(decision.kind)")
            #expect(event.attempt == attempt?.attempt)
            if let attempt {
                #expect(event.details.contains(.init(key: "execution", value: attempt.execution)))
            }
        }
        // Each ended attempt keeps its technical evidence verbatim.
        let landed = try #require(model.events.first { $0.id == "attempt:\(execution(4))" })
        #expect(landed.text == "completed" && landed.state == .outcome(.landed))
        #expect(landed.details.map(\.key) == [
            "execution", "run", "stage", "started", "ended", "exit", "reported", "step", "reason", "branch",
            "pullRequest", "evidence",
        ])
        #expect(landed.details.contains(.init(key: "stage", value: "handoff")))
        #expect(landed.details.contains(.init(key: "pullRequest", value: "#212")))
        #expect(landed.details.contains(.init(key: "started", value: "2026-12-17 07:30:30Z")))
        let crashed = try #require(model.events.first { $0.id == "attempt:\(execution(5))" })
        #expect(crashed.details.contains(.init(key: "missing", value: "receipt, outcome")))
        #expect(!crashed.details.contains { $0.key == "evidence" })
    }

    @Test func projectRunAccountAndItemFiltersIntersect() throws {
        let state = try workspace()
        let all = ActivityModel(snapshot: state)
        #expect(all.projectChoices == [alpha, beta])
        #expect(all.runs == [runC, runB, runA])
        #expect(all.items.first == "alpha/S-122" && all.items.count == 6)
        #expect(all.accounts == [.claudeCode, .codex])

        let betaOnly = ActivityModel(snapshot: state, filter: DecisionLogFilter(project: beta))
        #expect(betaOnly.projects.map(\.project) == [beta] && betaOnly.shown == 5)
        let codex = ActivityModel(snapshot: state, filter: DecisionLogFilter(account: .codex))
        #expect(codex.events.allSatisfy { $0.account == .codex })
        // An ended attempt is the account that began it: Codex's attempts are all kept.
        #expect(Set(codex.events.compactMap(\.execution)) == [execution(2), execution(4), execution(5)])
        let both = ActivityModel(snapshot: state, filter: DecisionLogFilter(project: alpha, run: runB, account: .codex))
        #expect(both.projects.flatMap(\.items).map(\.item) == ["alpha/S-121", "alpha/S-120"])
        #expect(both.events.allSatisfy { $0.project == alpha && $0.run == runB && $0.account == .codex })
        let one = ActivityModel(snapshot: state, filter: DecisionLogFilter(
            project: alpha, run: runB, item: "alpha/S-121", account: .codex))
        #expect(one.events.map(\.kind) == [.routing(.resume), .attempt])
        // An item filter keeps the answer that resumed it, between its two attempts.
        let item = ActivityModel(snapshot: state, filter: DecisionLogFilter(item: "alpha/S-120"))
        #expect(item.shown == 9 && item.events.contains { $0.kind == .answer })
        // Nothing in common: none kept, said as such, while the choices still list everything.
        let none = ActivityModel(snapshot: state, filter: DecisionLogFilter(project: beta, account: .claudeCode))
        #expect(none.shown == 0 && none.projects.isEmpty && none.emptyState == .noMatch)
        #expect(none.accounts == all.accounts && none.runs == all.runs)
        #expect(ActivityModel(snapshot: CroisquesseinSnapshot()).emptyState == .noDecisions)

        // The flat log filters by project too.
        let log = DecisionLogViewModel(decisions: state.decisions, filter: DecisionLogFilter(project: beta))
        #expect(log.entries.count == 4 && log.entries.allSatisfy { $0.repository == beta })
    }

    @Test func resetFromEmptyKeepsTheSelectedExecution() throws {
        let state = try workspace()
        let navigation = Navigation(view: Navigation.activity)
        var place = ActivityPlace()
        let all = ActivityModel(snapshot: state)
        place.select(execution(2), in: all)
        #expect(place.selection == execution(2))
        #expect(all.events(of: execution(2)).count == 3)
        #expect(place.expanded == ["attempt:\(execution(2))"])
        place.toggle("answer:\(answerID):alpha/S-120")
        place.filter = DecisionLogFilter(project: beta, account: .claudeCode)
        #expect(ActivityModel(snapshot: state, filter: place.filter).emptyState == .noMatch)
        let opened = place.expanded

        place.reset()
        #expect(place.filter == .none)
        #expect(place.selection == execution(2) && place.expanded == opened)
        #expect(ActivityModel(snapshot: state, filter: place.filter).attempt(place.selection)?.number == 2)
        // Resetting is Activity's own: the window stays where it was.
        #expect(navigation.view == Navigation.activity && navigation.item == nil)

        // Choosing the selected attempt again deselects it and closes its evidence only.
        place.select(execution(2), in: all)
        #expect(place.selection == nil && place.expanded == ["answer:\(answerID):alpha/S-120"])
        place.toggle("answer:\(answerID):alpha/S-120")
        #expect(place.expanded.isEmpty)
        // Selecting another attempt moves the selection and opens that attempt's evidence.
        place.select(execution(1), in: all)
        place.select(execution(4), in: all)
        #expect(place.selection == execution(4) && place.expanded == ["attempt:\(execution(1))", "attempt:\(execution(4))"])
    }

    // MARK: Opening

    @Test func anEventOpensItsDurableResultMatchingSessionOrRecordedAnswer() throws {
        let state = try workspace()
        let model = ActivityModel(snapshot: state)
        let closed = try group(model, "alpha/S-120")
        let dispatch = closed.events[6]
        #expect(dispatch.link == .result(execution: execution(2), project: alpha))
        let navigation = Navigation(view: Navigation.activity)
        ActivityModel.open(try #require(dispatch.link), in: navigation)
        #expect(navigation.view == Navigation.projects && navigation.item == Navigation.resultKey(execution(2)))
        #expect(navigation.showsResults && navigation.project == alpha)
        #expect(ResultDetailModel(snapshot: state, selection: navigation.item)?.result?.execution == execution(2))

        // The recorded answer opens in Decisions, on its answered record.
        let answer = try #require(closed.events.first { $0.kind == .answer })
        #expect(answer.link == .answer(id: answerID) && answer.decision == "D-70")
        #expect(answer.text == "Build releases on the MacBook")
        #expect(answer.details.contains(.init(key: "choice", value: "macbook")))
        ActivityModel.open(try #require(answer.link), in: navigation)
        #expect(navigation.view == Navigation.questions && navigation.item == answerID)
        #expect(DecisionsViewModel(snapshot: state).showsAnswered(item: navigation.item))

        // A dispatch whose attempt is still running opens its session in Sessions.
        let running = try #require(try group(model, "alpha/S-122").events.first)
        #expect(running.link == .session(item: "alpha/S-122") && running.unavailable == nil)
        ActivityModel.open(try #require(running.link), in: navigation)
        #expect(navigation.view == Navigation.sessions && navigation.item == "alpha/S-122")
        // A session that began before the dispatch is not the one it started.
        var earlier = state
        earlier.sessions.sessions[0].startedAt = date("2026-12-18T08:50:00Z")
        let stale = try #require(try group(ActivityModel(snapshot: earlier), "alpha/S-122").events.first)
        #expect(stale.link == nil && stale.unavailable == .notRecorded)

        // The item itself opens in Projects, where a closed item shows its saved result.
        ActivityModel.show(item: "alpha/S-120", in: navigation)
        #expect(navigation.view == Navigation.projects && navigation.item == "alpha/S-120")
    }

    @Test func unavailableEvidenceIsExplained() throws {
        let state = try workspace()
        let model = ActivityModel(snapshot: state)
        // An outcome the store holds no attempt for says so and opens nothing.
        let held = try #require(try group(model, "alpha/S-119").events.first)
        #expect(held.link == nil && held.unavailable == .notRecorded)
        // A stored attempt that kept no session evidence still opens, and says what is missing.
        let crashed = try group(model, "beta/B-26")
        #expect(crashed.events.map(\.unavailable) == [nil, nil, .noEvidence, .noEvidence, .noEvidence])
        #expect(crashed.events.map(\.link) == [
            nil, nil, .result(execution: execution(5), project: beta), .result(execution: execution(5), project: beta),
            .result(execution: execution(5), project: beta),
        ])
        // Routing about no attempt, and a run's stop, need no explanation.
        let stop = try #require(model.events.first { $0.kind == .routing(.stop) })
        #expect(stop.link == nil && stop.unavailable == nil && stop.execution == nil)

        // The store not open: no attempts, and each event that has one says why it cannot open.
        var closed = state
        closed.results = nil
        let unopened = ActivityModel(snapshot: closed)
        #expect(unopened.total == 17 && !unopened.events.contains { $0.kind == .attempt })
        let starts = unopened.events.filter {
            if case .routing(let kind) = $0.kind { kind.startsAttempt || kind == .outcome } else { false }
        }
        #expect(starts.count == 11)
        #expect(starts.filter { $0.item != "alpha/S-122" }.allSatisfy { $0.unavailable == .history && $0.link == nil })
        #expect(unopened.events.allSatisfy { $0.execution == nil })
        // The store open but its attempts unreadable: the reason, as the store gave it.
        var failed = state
        failed.results = ResultHistory(failure: "no such table: attempts")
        let unreadable = ActivityModel(snapshot: failed)
        #expect(try #require(try group(unreadable, "alpha/S-119").events.first).unavailable
            == .unreadable("no such table: attempts"))
        #expect(ActivityStrings.unavailable(.unreadable("no such table: attempts"), bundle: try localisation("en"))
            .contains("no such table: attempts"))
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func activityWordsAndCountsReadInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let english = try localisation("en")
        let locale = Locale(identifier: language)
        for key in ActivityStrings.keys {
            let text = ActivityStrings.text(key, bundle: bundle)
            #expect(!text.isEmpty && !text.hasPrefix("workspace."), "\(language) \(key)")
            // A counted key's raw text is its plural selector, the same in every table: compare what
            // it reads as for one event instead.
            let counted = ActivityStrings.counted.contains(key)
            if language != "en", key != "workspace.activity.spoken" {
                let shown = counted ? String(format: text, locale: locale, 1) : text
                let source = counted
                    ? String(format: ActivityStrings.text(key, bundle: english), locale: locale, 1)
                    : ActivityStrings.text(key, bundle: english)
                #expect(shown != source, "\(language) \(key)")
            }
        }
        // Zero, one and many each read differently, with the number where there is one.
        let counts = [0, 1, 2].map { ActivityStrings.count($0, bundle: bundle, locale: locale) }
        #expect(Set(counts).count == 3, "\(language) \(counts)")
        #expect(!counts[0].contains("0") && counts[1].contains("1") && counts[2].contains("2"))
        let filtered = ActivityStrings.filteredCount(3, of: 22, bundle: bundle, locale: locale)
        #expect(filtered.contains("3") && filtered.contains("22"))
        for detail in ActivityStrings.detailKeys {
            #expect(!ActivityStrings.detail(detail, bundle: bundle).hasPrefix("workspace."), "\(language) \(detail)")
        }

        // Each event's visible and spoken words name what it is, its account and its reason.
        let model = ActivityModel(snapshot: try workspace())
        let closed = try group(model, "alpha/S-120")
        let ended = closed.events[1]
        #expect(ActivityStrings.kind(ended, bundle: bundle, locale: locale).contains("1"))
        #expect(ActivityStrings.kind(closed.events[4], bundle: bundle).contains("D-70"))
        #expect(ActivityStrings.exit("limit reached", bundle: bundle).contains("limit reached"))
        let dispatch = closed.events[6]
        let spoken = ActivityStrings.spoken(dispatch, bundle: bundle, locale: locale)
        #expect(spoken.contains("2026-12-17 07:00:00Z") && spoken.contains("Codex")
            && spoken.contains("eligible again; Codex has the most headroom"))
        #expect(ActivityStrings.spoken(ended, bundle: bundle, locale: locale).contains("completed"))
        #expect(Set([ActivityModel.Link.result(execution: "x", project: nil), .session(item: "x"), .answer(id: "x")]
            .map { ActivityStrings.link($0, bundle: bundle) }).count == 3)
        #expect(ActivityStrings.project("", bundle: bundle) != "" && ActivityStrings.project(alpha, bundle: bundle) == alpha)
        #expect(WorkspaceStrings.attempts(0, bundle: bundle, locale: locale) != WorkspaceStrings.attempts(2, bundle: bundle, locale: locale))
    }

    // MARK: Captures

    static let views = [
        "workspace-150", "workspace-150-run", "workspace-150-compare", "workspace-150-empty",
        "workspace-150-unavailable", "workspace-150-none",
    ]

    @Test func activityIsTheRenamedDecisionLogInTheSidebar() throws {
        let attention = try #require(ViewCatalog.sidebarSections.first { $0.group == .attention })
        let activity = try #require(attention.entries.first { $0.name == Navigation.activity })
        guard case .sidebar(let title, _) = activity.placement else {
            Issue.record("Activity is not in the sidebar")
            return
        }
        #expect(title() == ActivityStrings.text("workspace.activity.title"))
        #expect(ActivityStrings.text("workspace.activity.title", bundle: try localisation("en")) == "Activity")
    }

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
                    view: view, snapshot: state, appearance: appearance, size: CGSize(width: 1180, height: 900))))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }

    @Test func theCaptureCommandWritesAnActivityPairFromTheFixture() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-150-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for appearance in ["light", "dark"] {
            let result = Capture.run(arguments: [
                "--view", "workspace-150-compare", "--state", workspaceState.path, "--appearance", appearance,
                "--out", out.path, "--size", "1180x900",
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("workspace-150-compare-\(appearance).png").path))
        }
    }
}
