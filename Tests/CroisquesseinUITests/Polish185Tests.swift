import AppKit
@testable import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let alpha = "example/alpha"
private let beta = "example/beta"
private let d70 = "decision:example/alpha:D-70"
private let d04 = "decision:example/beta:D-04"
private let workspaceState = Repository.fixture("state/workspace-161.json")

/// workspace-161.json with `change` made to its JSON first: alpha's S-43 waits on D-70 and beta's
/// S-21 on D-04, and both decisions are open questions in the Inbox and the decisions read.
private func workspace(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> CroisquesseinSnapshot {
    var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: workspaceState)) as? [String: Any])
    change(&json)
    return try CroisquesseinSnapshot.decode(from: JSONSerialization.data(withJSONObject: json))
}

/// The fixture with only `kept` of D-70 and D-04 left as questions: the others leave the Inbox and
/// the decisions read, while the items still wait on them.
private func linked(_ kept: Set<String>) throws -> CroisquesseinSnapshot {
    try workspace { json in
        var inbox = json["inbox"] as! [String: Any]
        inbox["entries"] = (inbox["entries"] as! [[String: Any]]).filter { entry in
            let id = entry["id"] as! String
            return !id.hasPrefix("decision:") || kept.contains(id)
        }
        json["inbox"] = inbox
        var queue = json["queue"] as! [String: Any]
        queue["decisions"] = (queue["decisions"] as! [[String: Any]]).filter { decision in
            kept.contains("decision:\(decision["repository"] as! String):\(decision["id"] as! String)")
        }
        json["queue"] = queue
    }
}

private func polish() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-185.json")))
}

private func current(_ state: CroisquesseinSnapshot) -> WorkspaceStatus {
    WorkspaceStatus(host: "Studio", lastRefresh: state.now)
}

private func overview(_ state: CroisquesseinSnapshot, status: WorkspaceStatus? = nil) -> OverviewModel {
    OverviewModel(snapshot: state, status: status ?? current(state))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private let utc = TimeZone(identifier: "UTC")!

@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// A view in a real AppKit window of `size`, laid out until it settles.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    init(_ view: some View, size: CGSize) {
        let host = NSHostingView(rootView: AnyView(view.environment(\.layoutProbe, probe)
            .environment(\.drawsForCapture, true).frame(width: size.width, height: size.height)))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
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

/// S-185: every Overview count says what it counts and opens exactly the records it counted. Work
/// waiting on decisions is counted apart from the questions the user can answer, since a blocked
/// item need not carry one; Back returns to Overview with the list left as it was.
@MainActor @Suite struct Polish185Tests {
    // MARK: Questions apart from blocked work

    @Test(arguments: [[d70, d04], [d70], []])
    func blockedWorkKeepsItsCountWhileLinkedQuestionsGoFromTwoToZero(kept: [String]) throws {
        let model = overview(try linked(Set(kept)))
        // The two items waiting on decisions stay two, and so does each project's blocked count.
        #expect(model.blocked.map(\.id) == ["alpha/S-43", "beta/S-21"])
        #expect(model.blocked.map(\.decisions) == [["D-70"], ["D-04"]])
        for project in [alpha, beta] {
            let row = try #require(model.projects.first { $0.repository == project })
            #expect(row.held.first { $0.state == .waitingOnDecision }?.count == 1, "\(project)")
            #expect(row.needsAttention)
        }
        // Only the decisions still asked are questions for the user.
        #expect(model.questions == kept.count && model.linkedQuestions == kept.count)
        #expect(model.unanswerable == 2 - kept.count)
        #expect(Set(model.blocked.flatMap(\.questions)) == Set(kept))
        #expect(model.blocked.filter(\.answerable).count == kept.count)
        let english = try localisation("en")
        let words = Locale(identifier: "en")
        let questions = PolishProjectsStrings.questions(model.questions, bundle: english, locale: words)
        #expect(questions == ["No questions for you", "1 question for you", "2 questions for you"][kept.count])
        #expect(PolishProjectsStrings.blocked(model.blocked.count, bundle: english, locale: words) == "2 items wait on decisions")
        if model.unanswerable > 0 {
            let line = PolishProjectsStrings.unanswerable(model.unanswerable, bundle: english, locale: words)
            #expect(line == ["", "1 of them has no question for you to answer",
                             "2 of them have no question for you to answer"][model.unanswerable])
        }
    }

    @Test func aBlockedItemWithAQuestionAlreadyAnsweredElsewhereIsNotCountedAsAQuestion() throws {
        // A question nothing waits on is still one for the user; a blocked item still needs none.
        let state = try workspace { json in
            var queue = json["queue"] as! [String: Any]
            queue["items"] = (queue["items"] as! [[String: Any]]).map { item in
                var item = item
                if item["id"] as? String == "beta/S-21" { item["waitsOnDecisions"] = ["D-99"] }
                return item
            }
            json["queue"] = queue
        }
        let model = overview(state)
        #expect(model.questions == 2 && model.linkedQuestions == 1 && model.unanswerable == 1)
        #expect(model.blocked.first { $0.id == "beta/S-21" }?.decisions == ["D-99"])
    }

    // MARK: Each count opens precisely its records

    @Test(arguments: [[d70, d04], [d70], []])
    func eachCountOpensPreciselyTheRecordsItCounted(kept: [String]) throws {
        let state = try linked(Set(kept))
        let model = overview(state)
        let navigation = Navigation()
        // A search and filter left on all projects give way to exactly what was counted.
        navigation.open(project: nil)
        navigation.search = "harbour"
        navigation.filter(.lane, "CHART")
        OverviewModel.open(OverviewModel.blockedLink, in: navigation)
        #expect(navigation.view == Navigation.projects && navigation.project == nil)
        let shown = ProjectsListModel(snapshot: state, project: navigation.project, query: navigation.query).shown
        #expect(shown.map(\.id) == model.blocked.map(\.id))
        #expect(navigation.search.isEmpty && navigation.query.filters.state == .waitingOnDecision)
        // Questions for you opens Decisions, which lists exactly the questions counted.
        OverviewModel.open(.decisions, in: navigation)
        #expect(navigation.view == Navigation.questions)
        let decisions = DecisionsViewModel(snapshot: state)
        #expect(decisions.count == model.questions && Set(decisions.questions.map(\.id)) == Set(kept))
        // Every project's held count opens its own rows, as S-161 did.
        for project in model.exceptions {
            for held in project.held + project.residual {
                OverviewModel.open(.list(project: project.repository, state: held.state), in: navigation)
                let rows = ProjectsListModel(snapshot: state, project: navigation.project, query: navigation.query).shown
                #expect(rows.count == held.count && rows.allSatisfy { $0.status == held.state }, "\(project.repository)")
            }
        }
    }

    @Test func eachBlockedItemExplainsAnUnavailableDecisionOnArrivalAndLinksAnOpenOne() throws {
        let state = try linked([d70])
        let english = try localisation("en")
        // beta's S-21 waits on D-04, which is no longer asked: it says so and offers nothing to answer.
        let unavailable = try #require(ItemTraceModel(snapshot: state, item: "beta/S-21"))
        #expect(unavailable.waits == [.ruling("D-04", request: nil)])
        #expect(WorkspaceStrings.wait(unavailable.waits[0], bundle: english) == "D-04 has no open request")
        #expect(unavailable.nextStep == .answer(decision: "D-04", request: nil))
        // B-42: its next step does not ask for an answer nobody can give.
        let step = try #require(unavailable.nextStep)
        #expect(WorkspaceStrings.nextStep(step, bundle: english) == "D-04 has no question to answer yet")
        // alpha's S-43 links its open question, which opens that exact request.
        let open = try #require(ItemTraceModel(snapshot: state, item: "alpha/S-43"))
        #expect(open.waits == [.ruling("D-70", request: d70)])
        let navigation = Navigation()
        OverviewModel.open(OverviewModel.blockedLink, in: navigation)
        navigation.item = "alpha/S-43"
        navigation.open(request: d70)
        #expect(navigation.view == Navigation.inbox && navigation.item == d70)
        // The one Overview explained before the list opened is the same row.
        #expect(overview(state).blocked.filter { !$0.answerable }.map(\.id) == ["beta/S-21"])
    }

    // MARK: Back to Overview

    @Test func backReturnsToOverviewAndTheListKeepsItsPlace() throws {
        let store = MemoryStore()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: store)
        navigation.show(Navigation.overview)
        #expect(!navigation.returnsToOverview)
        // Open blocked work, pick a row, then follow its owed ruling to the Inbox: Back stays.
        OverviewModel.open(OverviewModel.blockedLink, in: navigation)
        #expect(navigation.returnsToOverview && navigation.overviewBackTakesShortcut)
        navigation.item = "alpha/S-43"
        navigation.open(request: d70)
        #expect(navigation.view == Navigation.inbox && navigation.returnsToOverview)
        navigation.returnToOverview()
        #expect(navigation.view == Navigation.overview && !navigation.returnsToOverview)
        // Projects reopens on the list the count opened, at the row that was chosen.
        navigation.sidebarTag = Navigation.projects
        #expect(navigation.query.filters.state == .waitingOnDecision && navigation.item == "alpha/S-43")
        #expect(!navigation.returnsToOverview, "a destination chosen in the sidebar is not Overview's")
        // Back does nothing without a way back.
        navigation.returnToOverview()
        #expect(navigation.view == Navigation.projects)
        // Every count Overview opens offers it, and the questions count lands on Decisions.
        for link: OverviewModel.Link in [.inbox, .decisions, .sessions, .accounts, .project(beta), .item("beta/S-19"),
                                         .result(execution: "00000000-0000-4000-8000-000000001611", project: beta),
                                         .history(item: "S-36")] {
            navigation.show(Navigation.overview)
            OverviewModel.open(link, in: navigation)
            #expect(navigation.returnsToOverview, "\(link)")
            navigation.returnToOverview()
            #expect(navigation.view == Navigation.overview, "\(link)")
        }
    }

    @Test func overviewBackGivesCommandBracketToADestinationsOwnBack() throws {
        let navigation = Navigation()
        navigation.show(Navigation.overview)
        // A setting's route keeps its own Back to Overview, so this adds none.
        OverviewModel.open(.route(view: Navigation.configuration, item: "work.queue"), in: navigation)
        #expect(navigation.routeReturn != nil && !navigation.returnsToOverview && !navigation.overviewBackTakesShortcut)
        navigation.show(Navigation.overview)
        // A followed item in Projects has its own Back, which keeps the shortcut.
        OverviewModel.open(OverviewModel.blockedLink, in: navigation)
        navigation.item = "beta/S-21"
        #expect(navigation.overviewBackTakesShortcut)
        navigation.trace(to: "alpha/S-43")
        #expect(navigation.returnsToOverview && !navigation.overviewBackTakesShortcut)
        navigation.back()
        #expect(navigation.overviewBackTakesShortcut)
        // So does an attempt opened in Results, and a question opened in Decisions.
        navigation.show(Navigation.overview)
        OverviewModel.open(.result(execution: "00000000-0000-4000-8000-000000001611", project: beta), in: navigation)
        #expect(navigation.returnsToOverview && !navigation.overviewBackTakesShortcut)
        navigation.show(Navigation.overview)
        OverviewModel.open(.decisions, in: navigation)
        #expect(navigation.overviewBackTakesShortcut)
        navigation.open(question: d70)
        #expect(navigation.returnsToOverview && !navigation.overviewBackTakesShortcut)
        // Another host starts with no way back.
        navigation.attach(host: "Other", store: MemoryStore())
        #expect(!navigation.returnsToOverview)
        // Outside a window there is nothing to mark.
        OverviewModel.open(.decisions, in: nil)
    }

    // MARK: Refresh, stale data and reconciled counts

    @Test func theRefreshTimeShowsOnceAndStaleDataSaysWhereItIsFrom() throws {
        let state = try workspace()
        let now = try #require(state.now)
        let english = try localisation("en")
        let words = Locale(identifier: "en_GB")
        let window = overview(state)
        #expect(!window.namesRefreshTime)
        let health = PolishProjectsStrings.health(window.health, timed: window.namesRefreshTime, bundle: english,
                                                  locale: words, timeZone: utc)
        let header = WorkspaceStrings.lastRefresh(now, bundle: english, locale: words, timeZone: utc)
        #expect(health == "Up to date" && header.hasSuffix("9:30"))
        let failed = WorkspaceStatus(host: "Studio", lastRefresh: now, failure: "interrupted")
        let stale = overview(state, status: failed)
        #expect(stale.health == .stale(since: now))
        #expect(PolishProjectsStrings.health(stale.health, timed: false, bundle: english)
                == "Last refresh failed; these counts are from the last good refresh")
        // Without the header, as in a bare capture, the line keeps the time.
        let bare = OverviewModel(snapshot: state, status: nil)
        #expect(bare.namesRefreshTime)
        #expect(PolishProjectsStrings.health(bare.health, timed: true, bundle: english, locale: words, timeZone: utc)
                .hasSuffix("9:30"))
        #expect(PolishProjectsStrings.health(.missing, timed: false, bundle: english) == "Background service not reached yet")
    }

    @Test func projectCountsAddUpToTheirTotalAndEligibleAndStartableStayApart() throws {
        // gamma’s S-8 has a landing reported: a state that is neither ready nor held.
        let state = try polish()
        let model = overview(state)
        for project in model.projects {
            let counted = project.held.map(\.count).reduce(0, +) + project.ready + project.residual.map(\.count).reduce(0, +)
            #expect(counted == project.total, "\(project.repository)")
            #expect(project.residual.allSatisfy { $0.state != .eligible && !OverviewModel.heldStates.contains($0.state) })
        }
        let gammaRow = try #require(model.projects.first { $0.repository == "example/gamma" })
        #expect(!gammaRow.residual.isEmpty, "\(gammaRow)")
        let navigation = Navigation()
        for other in gammaRow.residual {
            OverviewModel.open(.list(project: "example/gamma", state: other.state), in: navigation)
            let rows = ProjectsListModel(snapshot: state, project: "example/gamma", query: navigation.query).shown
            #expect(rows.count == other.count && rows.allSatisfy { $0.status == other.state })
        }
        // The eligible total is every project's ready rows, and startable never exceeds it (S-171).
        #expect(model.ready == model.projects.map(\.ready).reduce(0, +))
        if case .verified(let startable, _) = model.capacity { #expect(startable <= model.ready) }
        // The blocked count is the projects' waiting-on-decision rows together.
        #expect(model.blocked.count == model.projects.compactMap { $0.held.first { $0.state == .waitingOnDecision }?.count }
            .reduce(0, +))
    }

    // MARK: Layout and captures

    @Test func theCountsFitAndTheEmptyStatesSitCentredAtSmallAndLargeWidths() throws {
        let state = try polish()
        let idle = Workspace161.idle(state)
        for size in [CGSize(width: 727, height: 900), CGSize(width: 1747, height: 1028)] {
            let window = Shown(OverviewView(snapshot: state).environment(\.workspaceStatus, current(state)), size: size)
            defer { window.close() }
            for name in ["overview.questions", "overview.blocked"] {
                let frame = try #require(window.frame(name), "\(name) in \(window.names)")
                #expect(frame.minX >= 0 && frame.maxX <= size.width, "\(name) \(frame) at \(size)")
            }
            let empty = Shown(OverviewView(snapshot: idle).environment(\.workspaceStatus, current(idle)), size: size)
            defer { empty.close() }
            let none = try #require(empty.frame("overview.projects.none"), "\(empty.names)")
            // The state spans the content's width, so its centred words sit in the middle.
            #expect(abs(none.midX - size.width / 2) < 2 && none.width > size.width - 60, "\(none) at \(size)")
        }
    }

    @Test func everyDesignedStateDrawsInBothAppearances() throws {
        let state = try polish()
        let size = CGSize(width: 1280, height: 1100)
        var drawn: [CaptureBitmap] = []
        for name in ["polish-185", "polish-185-none", "polish-185-list"] {
            let light = try #require(Capture.render(view: name, snapshot: state, appearance: .light, size: size), "\(name)")
            let dark = try #require(Capture.render(view: name, snapshot: state, appearance: .dark, size: size), "\(name)")
            #expect(light != dark, "\(name)")
            drawn.append(light)
        }
        for index in drawn.indices.dropFirst() { #expect(drawn[index] != drawn[0]) }
    }

    // MARK: Labels

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyLabelReadsInEachLanguageWithZeroOneAndMany(language: String) throws {
        let bundle = try localisation(language)
        let locale = Locale(identifier: language)
        for key in PolishProjectsStrings.overviewKeys {
            let text = PolishProjectsStrings.text(key, bundle: bundle)
            #expect(!text.isEmpty && text != key, "\(language) \(key)")
        }
        let counted: [(Int) -> String] = [
            { PolishProjectsStrings.questions($0, bundle: bundle, locale: locale) },
            { PolishProjectsStrings.blocked($0, bundle: bundle, locale: locale) },
        ]
        for label in counted {
            let zero = label(0), one = label(1), many = label(3)
            #expect(![zero, one, many].joined().contains("%"), "\(language) \(many)")
            #expect(!zero.contains("0") && one.contains("1") && many.contains("3"), "\(language): \(zero) / \(one) / \(many)")
            #expect(Set([zero, one, many]).count == 3)
        }
        let one = PolishProjectsStrings.unanswerable(1, bundle: bundle, locale: locale)
        let two = PolishProjectsStrings.unanswerable(2, bundle: bundle, locale: locale)
        #expect(one.contains("1") && two.contains("2") && !(one + two).contains("%"), "\(language) \(one) \(two)")
        let current = PolishProjectsStrings.health(.current(at: date("2026-12-18T09:30:00Z")), timed: false, bundle: bundle)
        let stale = PolishProjectsStrings.health(.stale(since: date("2026-12-18T09:27:00Z")), timed: false, bundle: bundle)
        #expect(current != stale && !current.contains("9") && !stale.contains("9"), "\(language)")
        // Back names Overview in the same language, and is what VoiceOver reads.
        let back = PolishProjectsStrings.backToOverview(bundle: bundle)
        #expect(back.contains(OverviewStrings.text("workspace.overview.title", bundle: bundle)) && !back.contains("%"))
        if language == "en" { #expect(back == "Back to Overview") }
    }
}
