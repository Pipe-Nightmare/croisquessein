import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-131.json")
private let alpha = "example/alpha"
private let beta = "example/beta"
/// An eligible row in beta: the one selected first, with Work this item.
private let ready = "beta/S-14"
/// A row waiting on S-12 in beta: the one searched for. No lane or release names it as next.
private let waiting = "beta/S-13"

/// The fixture's attempt `number`'s execution and selection key.
private func execution(_ number: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", number) }
private func key(_ number: Int) -> String { Navigation.resultKey(execution(number)) }

/// `workspace-131.json`, optionally without `removing`, and with two attempts: one at each project's
/// B-26, so two results share a display number.
private func workspace(removing: String? = nil) throws -> CroisquesseinSnapshot {
    var root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: workspaceState)) as? [String: Any])
    var queue = try #require(root["queue"] as? [String: Any])
    let items = try #require(queue["items"] as? [[String: Any]])
    queue["items"] = items.filter { $0["id"] as? String != removing }
    root["queue"] = queue
    func attempt(_ number: Int, _ repository: String, _ item: String, reported: String) -> [String: Any] {
        ["execution": execution(number), "repository": repository, "item": item, "run": "run-\(number)",
         "stage": "single", "attempt": 1, "startedAt": "2026-12-17T0\(number):00:00Z",
         "endedAt": "2026-12-17T0\(number):30:00Z", "exit": "completed", "reported": reported, "step": "marked",
         "reason": "fixture", "evidence": "\(item)/session.jsonl"]
    }
    root["results"] = ["results": [
        attempt(1, alpha, "alpha/B-26", reported: "failed"), attempt(2, beta, "beta/B-26", reported: "failed"),
        attempt(3, beta, waiting, reported: "failed"),
    ]]
    return try CroisquesseinSnapshot.decode(from: JSONSerialization.data(withJSONObject: root))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// Workspace memory kept in the test.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// The window's navigation on the Studio, attached to memory kept in the test, on `project`.
@MainActor private func window(on project: String?) -> Navigation {
    let navigation = Navigation()
    navigation.attach(host: "Studio", store: MemoryStore())
    navigation.open(project: project)
    return navigation
}

/// What the inspector shows for the window's selection, as Projects computes it.
@MainActor private func inspection(
    _ state: CroisquesseinSnapshot, _ navigation: Navigation, lane: LaneKey? = nil, release: ReleaseKey? = nil
) -> ProjectsInspection {
    let list = ProjectsListModel(snapshot: state, project: navigation.project, query: navigation.query)
    return ProjectsInspection(snapshot: state, list: list, place: navigation.place, selection: navigation.item,
                              tracing: navigation.isTracing, opened: navigation.opened, lane: lane, release: release)
}

/// The parts Projects draws for `navigation` in a real AppKit window, never ordered in.
@MainActor private func drawn(_ state: CroisquesseinSnapshot, _ navigation: Navigation) -> Set<String> {
    drawn(AnyView(ProjectsView(snapshot: state).environment(\.navigation, navigation)))
}

/// The parts `view` draws in a real AppKit window at 1280 by 800, never ordered in.
@MainActor private func drawn(_ view: AnyView) -> Set<String> {
    let probe = LayoutProbe()
    let size = CGSize(width: 1280, height: 800)
    let host = NSHostingView(rootView: view.environment(\.layoutProbe, probe).frame(width: size.width, height: size.height))
    let shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered,
                         defer: false)
    shell.isReleasedWhenClosed = false
    shell.contentView = host
    defer { shell.close() }
    for _ in 0..<4 {
        shell.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        shell.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    return Set(probe.frames.keys)
}

/// S-167: an invisible queue item never supplies the current action. A selection the open tab
/// does not show is remembered and named with the way back to it, but opens no detail and no
/// action; returning shows the earlier row again; followed prerequisites and exact links still open
/// what they name, even where two projects share a number.
@Suite @MainActor struct Polish167Tests {
    // MARK: Filtered, removed and another project

    @Test func aRowTheSearchHidesSuppliesNoActionAndClearingShowsItAgain() throws {
        let state = try workspace()
        let navigation = window(on: beta)
        navigation.item = ready
        #expect(inspection(state, navigation) == .item(ready, linked: false))
        #expect(drawn(state, navigation).contains("inspector.work"))
        // Searching for the other row leaves the selected one out of the list: it is remembered,
        // and named, but has no detail and no Work this item.
        navigation.search = "S-13"
        let hidden = ProjectsInspection.Hidden(key: ready, number: "S-14", project: nil, reason: .narrowed)
        #expect(inspection(state, navigation) == .hidden(hidden))
        #expect(navigation.item == ready && navigation.place.selection == ready)
        #expect(inspection(state, navigation).shown == nil)
        let parts = drawn(state, navigation)
        #expect(!parts.contains("inspector.work") && !parts.contains("inspector.title"), "\(parts.sorted())")
        #expect(parts.contains("hidden.title") && parts.contains("hidden.show"), "\(parts.sorted())")
        // A filter hides it the same way.
        navigation.search = ""
        navigation.filter(.lane, "CHART")
        #expect(inspection(state, navigation) == .hidden(hidden))
        // The labelled return clears the search and filters and the row opens again with its actions.
        navigation.clearSearchAndFilters()
        #expect(inspection(state, navigation) == .item(ready, linked: false))
        // Selecting the row the search found is what the inspector then shows.
        navigation.search = "S-13"
        navigation.item = waiting
        #expect(inspection(state, navigation) == .item(waiting, linked: false))
    }

    @Test func aRowRemovedOnRefreshKeepsOnlyItsSavedOutcome() throws {
        let navigation = window(on: beta)
        navigation.item = waiting
        let removed = try workspace(removing: waiting)
        // The queue no longer holds it: no item detail, so no queue action, only its saved result.
        let shown = inspection(removed, navigation)
        #expect(shown == .result(waiting, linked: false))
        #expect(ItemInspectorModel(snapshot: removed, item: shown.shown) == nil)
        #expect(ResultDetailModel(snapshot: removed, selection: shown.shown)?.result?.execution == execution(3))
        let parts = drawn(removed, navigation)
        #expect(!parts.contains("inspector.work"), "\(parts.sorted())")
        // Lanes and Roadmap only draw rows the queue holds: a prompt there.
        navigation.tab = .lanes
        #expect(inspection(removed, navigation) == .prompt(.lanes))
        navigation.tab = .roadmap
        #expect(inspection(removed, navigation) == .prompt(.roadmap))
    }

    @Test func changingProjectNeverCarriesAnotherProjectsRowOrAHiddenOne() throws {
        let state = try workspace()
        let navigation = window(on: beta)
        navigation.item = ready
        // Alpha has no row of its own yet: a prompt, never beta's row.
        navigation.open(project: alpha)
        #expect(navigation.item == nil && inspection(state, navigation) == .prompt(.queue))
        navigation.item = "alpha/S-131"
        navigation.search = "B-26"
        #expect(inspection(state, navigation) == .hidden(
            .init(key: "alpha/S-131", number: "S-131", project: nil, reason: .narrowed)))
        // Back on beta its own row opens with its actions.
        navigation.open(project: beta)
        #expect(inspection(state, navigation) == .item(ready, linked: false))
        // All projects name a hidden row with its project, since numbers repeat.
        navigation.open(project: nil)
        navigation.item = "beta/B-26"
        navigation.search = "S-13"
        #expect(inspection(state, navigation) == .hidden(
            .init(key: "beta/B-26", number: "B-26", project: "beta", reason: .narrowed)))
    }

    // MARK: Each tab's own detail

    @Test func queueLanesRoadmapAndResultsEachShowTheirOwnDetailAndReturnRestoresTheRow() throws {
        let state = try workspace()
        let navigation = window(on: beta)
        navigation.item = waiting
        #expect(inspection(state, navigation) == .item(waiting, linked: false))
        // Lanes draws each lane's next item; S-13 waits, so the tab names it and offers Queue.
        navigation.tab = .lanes
        #expect(inspection(state, navigation) == .hidden(.init(key: waiting, number: "S-13", project: nil,
                                                               reason: .tab(.lanes))))
        #expect(!drawn(state, navigation).contains("inspector.work"))
        // Its lane opened, S-13 is one of the rows drawn.
        let forecast = LaneKey(repository: beta, lane: "FORECAST")
        #expect(inspection(state, navigation, lane: forecast) == .item(waiting, linked: false))
        // A lane's next item chosen there opens with its actions.
        let lanes = ProjectLanesModel(list: ProjectsListModel(snapshot: state, project: beta), queue: state.queue)
        #expect(lanes.group(forecast)?.next?.id == ready)
        navigation.tab = .roadmap
        #expect(inspection(state, navigation) == .hidden(.init(key: waiting, number: "S-13", project: nil,
                                                               reason: .tab(.roadmap))))
        let release = ReleaseKey(repository: beta, version: "v1.4.0")
        #expect(inspection(state, navigation, release: release) == .item(waiting, linked: false))
        // Results owns an attempt selection: turning it on selects none rather than the queue row.
        navigation.tab = .queue
        navigation.showsResults = true
        #expect(navigation.item == nil && inspection(state, navigation) == .prompt(.results))
        #expect(!drawn(state, navigation).contains("inspector.work"))
        navigation.item = key(3)
        #expect(inspection(state, navigation) == .result(key(3), linked: false))
        // Returning to the queue restores the row it left; Results keeps its own attempt.
        navigation.showsResults = false
        #expect(navigation.item == waiting && inspection(state, navigation) == .item(waiting, linked: false))
        navigation.showsResults = true
        #expect(navigation.item == key(3))
        navigation.showsResults = false
        #expect(navigation.place.queueRow == waiting && navigation.place.resultSelection == key(3))
        #expect(navigation.place.selection == waiting && navigation.place.row == nil)
        // A queue row that reaches Results some other way supplies nothing there either.
        let place = ProjectPlace(selection: ready, results: true)
        let list = ProjectsListModel(snapshot: state, project: beta)
        #expect(ProjectsInspection(snapshot: state, list: list, place: place, selection: ready)
                == .hidden(.init(key: ready, number: "S-14", project: nil, reason: .results)))
        // Nothing selected: each tab says how to choose there.
        navigation.item = nil
        for (tab, prompt) in [(ProjectTab.queue, ProjectsInspection.Prompt.queue), (.lanes, .lanes), (.roadmap, .roadmap)] {
            navigation.tab = tab
            #expect(inspection(state, navigation) == .prompt(prompt))
        }
        // Memory written before S-167 has no separate row or attempt.
        let old = try JSONDecoder().decode(ProjectPlace.self, from: Data(#"{"tab":"queue","filters":[],"selection":"x"}"#.utf8))
        #expect(old.row == nil && old.result == nil && old.queueRow == "x" && old.resultSelection == nil)
    }

    // MARK: Followed prerequisites and exact links

    @Test func aFollowedPrerequisiteAndExactLinksOpenTheNamedTargetWithRepeatedNumbers() throws {
        let state = try workspace()
        let navigation = window(on: beta)
        navigation.item = waiting
        navigation.search = "S-13"
        // S-13's prerequisite is outside the search: followed, it opens, labelled by Back to S-13.
        navigation.trace(to: "beta/S-12")
        #expect(navigation.isTracing && inspection(state, navigation) == .item("beta/S-12", linked: false))
        navigation.back()
        #expect(inspection(state, navigation) == .item(waiting, linked: false))
        // A link to beta's B-26 opens beta's, never alpha's, though the search leaves it out.
        navigation.open(project: nil)
        navigation.search = "S-13"
        navigation.show(Navigation.projects, item: "beta/B-26")
        navigation.reveal("beta/B-26", in: nil)
        #expect(navigation.opened == "beta/B-26")
        #expect(inspection(state, navigation) == .item("beta/B-26", linked: true))
        #expect(drawn(state, navigation).contains("linked"))
        // Moving on forgets the link: a new search hides it like any other row.
        navigation.search = "S-1"
        #expect(navigation.opened == nil)
        #expect(inspection(state, navigation) == .hidden(
            .init(key: "beta/B-26", number: "B-26", project: "beta", reason: .narrowed)))
        // An exact result link opens that attempt, beta's B-26, though both projects have one.
        navigation.open(result: execution(2), project: beta)
        navigation.search = ""
        navigation.open(result: execution(2), project: beta)
        #expect(inspection(state, navigation) == .result(key(2), linked: false))
        #expect(ResultDetailModel(snapshot: state, selection: key(2))?.repository == beta)
        // Searched away, the link still opens it, labelled; a search typed afterwards hides it.
        navigation.search = "S-13"
        navigation.open(result: execution(2), project: beta)
        #expect(inspection(state, navigation) == .result(key(2), linked: true))
        navigation.search = "S-1"
        #expect(inspection(state, navigation) == .hidden(.init(key: key(2), number: "B-26", project: nil,
                                                               reason: .narrowed)))
        // Changing tab forgets it too.
        navigation.show(Navigation.projects, item: ready)
        #expect(navigation.opened == ready)
        navigation.tab = .lanes
        #expect(navigation.opened == nil)
    }

    // MARK: Words

    @Test func everyLabelIsInFiveLanguagesWithItsNumberAndProject() throws {
        let table = Repository.url("Sources/CroisquesseinUI/Resources/PolishProjects.xcstrings")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: table)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        #expect(Set(strings.keys) == Set(PolishProjectsStrings.keys))
        #expect(try missingValues(in: table).isEmpty)
        let hidden = ProjectsInspection.Hidden(key: "beta/B-26", number: "B-26", project: "beta", reason: .results)
        let own = ProjectsInspection.Hidden(key: "beta/S-13", number: "S-13", project: nil, reason: .narrowed)
        for locale in ["en", "es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            for key in PolishProjectsStrings.keys {
                #expect(PolishProjectsStrings.text(key, bundle: bundle) != key, "\(locale) \(key)")
            }
            // Visible and spoken titles name the number, and the project where numbers repeat.
            let title = PolishProjectsStrings.hiddenTitle(hidden, bundle: bundle)
            #expect(title.contains("B-26") && title.contains("beta"), "\(locale) \(title)")
            let action = PolishProjectsStrings.hiddenAction(hidden, bundle: bundle)
            #expect(action.contains("B-26") && action.contains("beta"), "\(locale) \(action)")
            #expect(PolishProjectsStrings.hiddenTitle(own, bundle: bundle).contains("S-13"))
            #expect(PolishProjectsStrings.hiddenAction(own, bundle: bundle)
                    == PolishProjectsStrings.text("projects.hidden.clear", bundle: bundle))
            for reason in [ProjectsInspection.Hidden.Reason.narrowed, .tab(.lanes), .tab(.roadmap), .results] {
                #expect(!PolishProjectsStrings.hiddenReason(reason, bundle: bundle).isEmpty)
            }
            #expect(PolishProjectsStrings.prompt(.queue, bundle: bundle)
                    == WorkspaceStrings.text("workspace.inspector.empty", bundle: bundle))
        }
        let english = try localisation("en")
        #expect(PolishProjectsStrings.hiddenTitle(hidden, bundle: english) == "B-26 in beta isn't shown here")
        #expect(PolishProjectsStrings.hiddenAction(
            .init(key: "beta/S-13", number: "S-13", project: nil, reason: .tab(.lanes)), bundle: english)
                == "Show S-13 in Queue")
        #expect(PolishProjectsStrings.hiddenAction(hidden, bundle: english) == "Show B-26 in beta in Queue")
    }

    @Test func thePolishCaptureDrawsTheLinkedTargetsNoteAboveItsDetail() throws {
        let entry = try #require(ViewCatalog.entry(named: "polish-167"))
        let parts = drawn(AnyView(entry.makeView(try workspace()).environment(\.drawsForCapture, true)))
        #expect(parts.contains("linked") && parts.contains("inspector.title"), "\(parts.sorted())")
        // The same place without the link: the row is hidden and offers only its way back.
        let plain = drawn(AnyView(MainWindow.workspaceCapture(
            try workspace(), selection: Navigation.projects, run: .idle,
            memory: .capture132(ProjectPlace(selection: "beta/B-26", search: "S-13")))
            .environment(\.drawsForCapture, true)))
        #expect(!plain.contains("linked") && !plain.contains("inspector.work") && plain.contains("hidden.show"),
                "\(plain.sorted())")
    }
}
