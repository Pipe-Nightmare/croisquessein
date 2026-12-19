import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-132.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func boardLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private let alpha = "example/alpha"
private let beta = "example/beta"

/// Workspace memory kept in the test.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]

    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// The list Projects draws for `navigation`'s open project and query.
@MainActor private func list(_ state: CroisquesseinSnapshot, _ navigation: Navigation) -> ProjectsListModel {
    ProjectsListModel(snapshot: state, project: navigation.project, query: navigation.query)
}

/// S-132: a title or ID search, independent filters and a display sort narrow and reorder what
/// Projects shows, page by page, while every row keeps its queue rank and the service's next
/// dispatch stays where it was.
@Suite @MainActor struct Workspace132Tests {
    // MARK: Find

    @Test func commandFFindsTitleAndIDAcrossTwoRepositoriesAndOpensTheRightMatch() throws {
        let state = try workspace()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.show("accounts")

        // Command-F from another destination opens Projects in place and asks for the field.
        navigation.find()
        #expect(navigation.view == Navigation.projects && navigation.findRequests == 1)
        navigation.find()
        #expect(navigation.view == Navigation.projects && navigation.findRequests == 2)
        #expect(navigation.project == nil)

        // A project's own number, repeated in two repositories: both rows, at their queue ranks.
        navigation.search = "b-26"
        var model = list(state, navigation)
        #expect(model.shown.map(\.id) == ["alpha/B-26", "beta/B-26"])
        #expect(model.shown.map(\.rank) == [1, 2])
        #expect(Set(model.shown.map(\.repository)) == [alpha, beta])

        // A title word finds its row at rank 2, not renumbered to 1.
        navigation.search = "ZOOM"
        model = list(state, navigation)
        #expect(model.shown.map(\.id) == ["beta/B-26"])
        #expect(model.shown.first?.rank == 2)

        // Words narrow together, the project's name among them; a key with no number still finds.
        navigation.search = "beta B-26"
        #expect(list(state, navigation).shown.map(\.id) == ["beta/B-26"])
        navigation.search = "H-7"
        #expect(list(state, navigation).shown.map(\.id) == ["H-7"])
        navigation.search = "harbour chart"
        #expect(list(state, navigation).shown.map(\.rank) == [2, 10])
        navigation.search = "  "
        #expect(list(state, navigation).shown.count == 12 && !navigation.query.narrows)

        // Return opens the first match, in whichever project holds it; all projects stays open.
        navigation.search = "zoom"
        ProjectsView.openFirstMatch(list(state, navigation), in: navigation)
        #expect(navigation.item == "beta/B-26" && navigation.project == nil)
        #expect(navigation.place.selection == "beta/B-26")
        navigation.search = "nothing like this"
        ProjectsView.openFirstMatch(list(state, navigation), in: navigation)
        #expect(navigation.item == "beta/B-26", "no match opens nothing")

        // Searching changed nothing the service orders by.
        #expect(state.queue.nextItem?.id == "alpha/B-26")
        #expect(list(state, navigation).next?.id == "alpha/B-26")
    }

    @Test func eachProjectKeepsItsOwnSearchAcrossARelaunch() throws {
        let store = MemoryStore()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: store)
        navigation.open(project: alpha)
        navigation.search = "worktrees"
        navigation.open(project: beta)
        #expect(navigation.search.isEmpty, "beta has its own search")
        navigation.search = ""
        #expect(navigation.place.search == nil, "an empty search is no search")

        let relaunched = Navigation()
        relaunched.attach(host: "Studio", store: store)
        relaunched.open(project: alpha)
        #expect(relaunched.search == "worktrees")
        let model = list(try workspace(), relaunched)
        #expect(model.shown.map(\.id) == ["alpha/H-12"] && model.shown.first?.rank == 11)
    }

    @Test func memoryWrittenBeforeSearchExistedStillReads() throws {
        let old = Data(#"{"tab":"queue","filters":["slices"],"sort":"title","selection":"beta/S-15"}"#.utf8)
        let place = try JSONDecoder().decode(ProjectPlace.self, from: old)
        #expect(place.search == nil && place.selection == "beta/S-15")
        // S-131's free-form filter name is not one of S-132's and hides nothing.
        let query = WorkQuery(place: place)
        #expect(query.filters.isEmpty && query.sort == WorkSort(.title))
    }

    // MARK: Filters

    @Test func projectLaneVersionStateAndKindIntersectIndependently() throws {
        let state = try workspace()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.open(project: nil)

        navigation.filter(.lane, "CHART")
        #expect(list(state, navigation).shown.map(\.id) == ["beta/B-26", "beta/S-15", "beta/S-16"])
        navigation.filter(.state, BoardStatus.eligible.rawValue)
        #expect(list(state, navigation).shown.map(\.id) == ["beta/B-26", "beta/S-15"])
        navigation.filter(.kind, String(QueueItem.ItemClass.slice.rawValue))
        #expect(list(state, navigation).shown.map(\.id) == ["beta/S-15"])
        #expect(list(state, navigation).shown.first?.rank == 7)

        // Changing one dimension leaves the others set.
        navigation.filter(.lane, "WORKSPACE")
        #expect(navigation.query.filters == WorkFilters(lane: "WORKSPACE", state: .eligible, kind: .slice))
        #expect(list(state, navigation).shown.map(\.id) == ["alpha/S-131"])
        navigation.filter(.lane, nil)
        navigation.filter(.state, nil)
        navigation.filter(.version, "v1.5.0")
        #expect(list(state, navigation).shown.map(\.id) == ["alpha/S-140"])
        navigation.filter(.state, BoardStatus.waitingOnDecision.rawValue)
        navigation.filter(.version, nil)
        #expect(list(state, navigation).shown.map(\.id) == ["beta/S-12"])

        // The project intersects too: alpha holds no CHART row, so nothing shows.
        navigation.open(project: alpha)
        #expect(navigation.query.filters.isEmpty, "alpha keeps its own filters")
        navigation.filter(.lane, "CHART")
        navigation.search = "chart"
        navigation.sort = WorkSort(.title, reversed: true)
        navigation.item = "alpha/S-132"
        let empty = list(state, navigation)
        #expect(empty.shown.isEmpty && empty.total == 7)
        #expect(empty.options(.lane).contains("CHART"), "the filter's own value stays on offer")
        #expect(empty.options(.lane).filter { $0 != "CHART" } == ["LOOP", "WORKSPACE", "LANES", "CHORES"])

        // One action clears the empty result; the project, sort and selection stay.
        navigation.clearSearchAndFilters()
        let cleared = list(state, navigation)
        #expect(cleared.shown.count == 7 && !navigation.query.narrows)
        #expect(navigation.project == alpha && navigation.sort == WorkSort(.title, reversed: true))
        #expect(navigation.item == "alpha/S-132")
        #expect(navigation.memory.places[WorkspaceMemory.allProjects]?.filters == ["state=waitingOnDecision", "kind=2"],
                "all projects keep their own filters")
    }

    @Test func filterNamesReadBackAndIgnoreWhatTheyDoNotKnow() {
        let filters = WorkFilters(lane: "CHART", version: "v1.4.0", state: .running, kind: .chore)
        #expect(filters.names == ["lane=CHART", "version=v1.4.0", "state=running", "kind=5"])
        #expect(WorkFilters(names: filters.names) == filters)
        #expect(WorkFilters(names: ["slices", "colour=red", "state=sideways", "kind=9", "kind=x", "lane="]).isEmpty)
        #expect(WorkFilters(names: ["lane=A", "lane=B"]).lane == "B")
    }

    // MARK: Sort and pages

    @Test func sortingAndPagingSevenRowsNeverMovesTheNextDispatchOrTheHeadings() throws {
        let state = try workspace()
        let order = state.queue.items.map(\.id)
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.open(project: alpha)

        let ranked = list(state, navigation)
        #expect(ranked.shown.map(\.rank) == [1, 3, 4, 6, 8, 9, 11])
        let headings = [ranked.total, ranked.ready, ranked.waiting]
        #expect(headings == [7, 5, 2])
        #expect(ranked.next?.id == "alpha/B-26" && ranked.next?.rank == 1)

        // Forward through three pages, past the end, and back again.
        var pages: [[Int]] = []
        var page = ranked.page(0, size: 3)
        #expect(!page.hasPrevious && page.hasNext && page.count == 3)
        while true {
            pages.append(page.rows.map(\.rank))
            guard page.hasNext else { break }
            page = ranked.page(page.index + 1, size: 3)
        }
        #expect(pages == [[1, 3, 4], [6, 8, 9], [11]])
        #expect((page.first, page.last, page.total) == (7, 7, 7) && !page.hasNext && page.hasPrevious)
        #expect(ranked.page(5, size: 3) == page, "past the end is the last page")
        page = ranked.page(page.index - 1, size: 3)
        #expect(page.rows.map(\.rank) == [6, 8, 9] && (page.first, page.last) == (4, 6))
        #expect(ranked.page(-1, size: 3).index == 0)

        // Reverse the sort: the pages turn over, the ranks stay printed on their rows.
        navigation.sort = WorkSort(.rank, reversed: true)
        let reversed = list(state, navigation)
        #expect(reversed.page(0, size: 3).rows.map(\.rank) == [11, 9, 8])
        #expect(reversed.page(2, size: 3).rows.map(\.id) == ["alpha/B-26"])
        navigation.sort = WorkSort(.title)
        let titled = list(state, navigation)
        #expect(titled.shown.first?.title == "A runaway-parked item whose session committed cannot be dispatched again")
        #expect(titled.shown.last?.title == "Read a whole brief beside the queue")
        navigation.sort = WorkSort(.number)
        #expect(list(state, navigation).shown.map(\.number) == ["B-26", "F-38", "H-12", "S-131", "S-132", "S-133", "S-140"])
        navigation.sort = WorkSort(.lane, reversed: true)
        #expect(list(state, navigation).shown.map(\.lane).first == "WORKSPACE")
        #expect(list(state, navigation).shown.prefix(3).map(\.rank) == [3, 4, 6], "ties keep dispatch order")

        // A selected row's page follows it, whatever the sort.
        #expect(reversed.pageIndex(of: "alpha/S-132", size: 3) == 1)
        #expect(reversed.pageIndex(of: "beta/B-26", size: 3) == nil)
        #expect(reversed.pageIndex(of: nil, size: 3) == nil)

        // Nothing the service orders by moved, and every heading stayed put.
        for model in [ranked, reversed, titled] {
            #expect([model.total, model.ready, model.waiting] == headings)
            #expect(model.next?.id == "alpha/B-26" && model.rows.map(\.rank) == ranked.rows.map(\.rank))
        }
        #expect(state.queue.items.map(\.id) == order && state.queue.nextItem?.id == "alpha/B-26")
        // In a project the service would not dispatch from next, no next is shown.
        #expect(ProjectsListModel(snapshot: state, project: beta).next == nil)
        #expect(ProjectsListModel(snapshot: state).next?.id == "alpha/B-26")
    }

    @Test func sortNamesReadBackAndPageSizeFitsTheSpace() {
        #expect(WorkSort().name == nil && WorkSort(name: nil) == WorkSort())
        #expect(WorkSort(.title, reversed: true).name == "-title")
        #expect(WorkSort(name: "-rank") == WorkSort(.rank, reversed: true))
        #expect(WorkSort(name: "colour") == WorkSort())
        #expect(ProjectsView.pageSize(for: 0) == 1)
        #expect(ProjectsView.pageSize(for: ProjectsView.footerHeight + ProjectsView.listInset + 7 * ProjectsView.rowPitch) == 7)
        let empty = ProjectsListModel(snapshot: CroisquesseinSnapshot())
        let page = empty.page(0, size: 0)
        #expect(page.rows.isEmpty && (page.first, page.last, page.total, page.count) == (0, 0, 0, 1))
    }

    // MARK: Strings

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func visibleAndAccessibleLabelsCarryEveryLocale(_ locale: String) throws {
        let bundle = try localisation(locale)
        let board = try boardLocalisation(locale)
        let language = Locale(identifier: locale)
        for key in WorkspaceStrings.findKeys {
            #expect(WorkspaceStrings.text(key, bundle: bundle) != key, "\(locale) \(key)")
        }

        // Zero, singular and plural match counts.
        let zero = WorkspaceStrings.matches(0, bundle: bundle, locale: language)
        let one = WorkspaceStrings.matches(1, bundle: bundle, locale: language)
        let many = WorkspaceStrings.matches(3, bundle: bundle, locale: language)
        #expect(!zero.isEmpty && !zero.contains("0") && !zero.contains("%"), "\(locale) zero: \(zero)")
        #expect(one.contains("1") && many.contains("3") && !one.contains("%") && !many.contains("%"), "\(locale)")
        if !["ja", "de"].contains(locale) {  // German "Treffer" and Japanese counts have one form.
            #expect(one.replacingOccurrences(of: "1", with: "") != many.replacingOccurrences(of: "3", with: ""),
                    "\(locale) has a plural form")
        }

        // The page range, a filter's face with a translated state, the sort and the next dispatch.
        let state = try workspace()
        let page = ProjectsListModel(snapshot: state).page(1, size: 5)
        let range = WorkspaceStrings.pageRange(page, bundle: bundle, locale: language)
        #expect(range.contains("6") && range.contains("10") && range.contains("12") && !range.contains("%"), "\(range)")
        let face = WorkspaceStrings.filter(.state, value: "eligible", bundle: bundle, boardBundle: board)
        #expect(face.contains(BoardStatus.eligible.word(bundle: board)), "\(locale): \(face)")
        #expect(face.contains(WorkspaceStrings.text("workspace.filter.state", bundle: bundle)) && !face.contains("%"))
        let any = WorkspaceStrings.filter(.lane, value: nil, bundle: bundle)
        #expect(any.contains(WorkspaceStrings.text("workspace.filter.any", bundle: bundle)), "\(locale): \(any)")
        let kind = WorkspaceStrings.filterValue(.kind, "2", boardBundle: board)
        #expect(kind == BoardStrings.className(.slice, bundle: board))
        #expect(WorkspaceStrings.filterValue(.lane, "CHART") == "CHART")
        #expect(WorkspaceStrings.filterValue(.state, "sideways") == "sideways")
        let reversed = WorkspaceStrings.sortValue(WorkSort(.title, reversed: true), bundle: bundle)
        #expect(reversed != WorkspaceStrings.sortValue(WorkSort(.title), bundle: bundle) && !reversed.contains("%"))
        #expect(WorkspaceStrings.sort(WorkSort(.number), bundle: bundle).contains("ID"))
        let next = try #require(ProjectsListModel(snapshot: state).next)
        let spoken = WorkspaceStrings.next(next, project: "alpha", bundle: bundle, locale: language)
        for part in ["1", "B-26", "alpha"] {
            #expect(spoken.contains(part), "\(locale) next: \(spoken)")
        }
        #expect(!spoken.contains("%"), "\(locale) next: \(spoken)")
    }

    // MARK: Captures

    @Test func theWorkspaceCapturesDrawEachStateInBothAppearances() throws {
        let state = try workspace()
        let views = ["workspace-132", "workspace-132-lane", "workspace-132-filtered", "workspace-132-sorted",
                     "workspace-132-page", "workspace-132-empty"]
        for view in views {
            #expect(ViewCatalog.names.contains(view))
            #expect(!ViewCatalog.mainViews.map(\.name).contains(view))
        }
        let size = CGSize(width: 1180, height: 640)
        var frames: [CaptureBitmap] = []
        for view in views {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(view: view, snapshot: state, appearance: appearance, size: size)))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }

    @Test func theCaptureCommandWritesAWorkspacePairFromTheFixture() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-132-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for appearance in ["light", "dark"] {
            let result = Capture.run(arguments: [
                "--view", "workspace-132", "--state", workspaceState.path, "--appearance", appearance,
                "--out", out.path, "--size", "900x560",
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("workspace-132-\(appearance).png").path))
        }
    }
}
