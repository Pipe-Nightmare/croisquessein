import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import Observation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-163.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func boardLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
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

/// `view` in a real AppKit window of `size`, laid out and drawn as the app draws it, though never
/// ordered in: nothing takes the pointer or the keyboard. The caller closes the window.
@MainActor private func host<V: View>(_ view: V, size: CGSize) -> (window: NSWindow, view: NSHostingView<V>) {
    let host = NSHostingView(rootView: view)
    let shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered,
                         defer: false)
    shell.isReleasedWhenClosed = false
    shell.contentView = host
    shell.setContentSize(size)
    settle(shell, host)
    return (shell, host)
}

@MainActor private func settle(_ shell: NSWindow, _ host: NSView) {
    for _ in 0..<4 {
        shell.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        shell.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
}

@MainActor private func scrollers(_ view: NSView) -> [NSScrollView] {
    ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollers)
}

/// The scroller holding the most content: the queue's own.
@MainActor private func tallest(_ view: NSView) -> NSScrollView? {
    func height(_ scroller: NSScrollView) -> CGFloat { scroller.documentView?.frame.height ?? 0 }
    return scrollers(view).max { height($0) < height($1) }
}

/// The remote fixtures' moment.
private let fixtureNow = Date(timeIntervalSince1970: 1_797_177_600)

/// A queue of `count` rows spread over three projects in turn, each waiting on the row three
/// before it in its own project, with the last one waiting on a row in another project.
private func generated(_ count: Int, from base: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
    var state = base
    let projects = ["alpha", "beta", "gamma"]
    state.queue.items = (0..<count).map { index in
        let project = projects[index % 3]
        let number = index / 3 + 1
        var waits: [String] = []
        if index >= 3 { waits = ["\(project)/S-\(number - 1)"] }
        if index == count - 1 { waits = ["\(projects[(index + 1) % 3])/S-1"] }
        return QueueItem(id: "\(project)/S-\(number)", title: "Generated slice \(number) of \(project)",
                         repository: "example/\(project)", itemClass: .slice, version: "v1.4.0", lane: "BULK",
                         tier: .tier(2), waitsOnItems: waits, waitsOnDecisions: [], landing: "origin/master",
                         skill: "do-slice")
    }
    state.queue.decisions = []
    return state
}

/// Holds the iPad queue's selection, as the remote mode's model does.
@MainActor @Observable private final class PadSelectionHolder {
    var selected: String?
    var binding: Binding<String?> { Binding(get: { self.selected }, set: { self.selected = $0 }) }
}

/// S-163: the whole journey at compact widths, by keyboard on the Mac and by touch on the iPad. A
/// blocked row is followed to its prerequisite, that prerequisite's accounts and result, and Back
/// returns to the row on its page in its project; a long queue draws only what is in view; long
/// labels and a stale read keep clear of actions; every new label is in all five languages.
@Suite @MainActor struct Workspace163Tests {
    // MARK: Named rows, selection and focus return

    @Test func aMultiPageQueueNamesEachRowAndReturnsThroughPrerequisiteAccountAndResultLinks() throws {
        let state = try workspace()
        let english = try localisation("en")
        let board = try boardLocalisation("en")

        // Every row on every page of all projects has its own spoken name; the two B-26 rows
        // differ by their project.
        let all = ProjectsListModel(snapshot: state)
        var names: [String] = []
        for index in 0..<all.page(0, size: 4).count {
            for row in all.page(index, size: 4).rows {
                names.append(WorkspaceStrings.row(row, project: ProjectName.short(row.repository, among: all.projects),
                                                  bundle: english, boardBundle: board))
            }
        }
        #expect(names.count == state.queue.items.count && Set(names).count == names.count)
        #expect(names.contains { $0.contains("B-26 in alpha") } && names.contains { $0.contains("B-26 in beta") })

        // Alpha four rows to a page: the blocked row is on the second.
        let navigation = window(on: "example/alpha")
        let alpha = ProjectsListModel(snapshot: state, project: "example/alpha")
        #expect(alpha.page(0, size: 4).count == 3)
        #expect(alpha.pageIndex(of: Workspace163.blocked, size: 4) == 1)
        let selection = ProjectsView.selection(in: navigation, shown: Set(alpha.page(1, size: 4).rows.map(\.id)))
        selection.wrappedValue = Workspace163.blocked
        #expect(navigation.place.selection == Workspace163.blocked && !navigation.isTracing)
        // No row is chosen for the user: clearing a selection the page does not show keeps it.
        ProjectsView.selection(in: navigation, shown: []).wrappedValue = nil
        #expect(navigation.item == Workspace163.blocked)

        // Its prerequisite sits in another project: followed beside the list, which stays put.
        let blocked = try #require(ItemTraceModel(snapshot: state, item: Workspace163.blocked))
        guard case .item(let prerequisite)? = blocked.waits.first else {
            Issue.record("expected an item wait, got \(blocked.waits)")
            return
        }
        #expect(prerequisite.id == "beta/B-26")
        navigation.trace(to: prerequisite.id)
        #expect(navigation.item == "beta/B-26" && navigation.project == "example/alpha")
        #expect(navigation.place.selection == Workspace163.blocked)
        #expect(alpha.pageIndex(of: navigation.item, size: 4) == nil, "the page does not move to a row it lacks")

        // The prerequisite is ready, but both accounts are unavailable: each says why.
        let ready = try #require(ItemTraceModel(snapshot: state, item: "beta/B-26"))
        let blocks = try #require(ready.noAccount)
        #expect(blocks.map(\.provider) == [.claudeCode, .codex])

        // Its saved attempt opens beside the list too, without turning the Results filter on.
        let attempt = try #require(state.results?.results(item: "beta/B-26").first)
        navigation.trace(result: attempt.execution)
        let shown = try #require(ResultDetailModel(snapshot: state, selection: navigation.item))
        #expect(shown.result?.execution == attempt.execution && navigation.place.results == nil)
        #expect(navigation.place.selection == Workspace163.blocked)

        // Back twice returns to the blocked row, its project and its page.
        navigation.back()
        #expect(navigation.item == "beta/B-26")
        navigation.back()
        #expect(navigation.item == Workspace163.blocked && !navigation.isTracing)
        #expect(alpha.pageIndex(of: navigation.item, size: 4) == 1)

        // An account link leaves Projects; coming back by the sidebar lands on the same row.
        navigation.trace(to: "beta/B-26")
        AccountLink(blocks[0]).open(in: navigation)
        #expect(navigation.view == "accounts")
        navigation.destination = Navigation.projects
        #expect(navigation.item == Workspace163.blocked && navigation.project == "example/alpha")
    }

    @Test func aPrerequisiteThatLeftTheQueueOpensItsSavedResultAndBackReturns() throws {
        let state = try workspace()
        let trace = try #require(ItemTraceModel(snapshot: state, item: "alpha/S-157"))
        #expect(trace.waits == [.missing("alpha/S-149")])
        #expect(trace.savedWaits == ["alpha/S-149"])

        let navigation = window(on: "example/alpha")
        navigation.item = "alpha/S-157"
        navigation.trace(to: "alpha/S-149")
        #expect(ItemInspectorModel(snapshot: state, item: navigation.item) == nil)
        let result = try #require(ResultDetailModel(snapshot: state, selection: navigation.item))
        #expect(result.result?.step == .closed && !result.inQueue)
        navigation.back()
        #expect(navigation.item == "alpha/S-157" && navigation.place.selection == "alpha/S-157")

        // Without saved history, or for a row the queue holds, there is nothing to open.
        var bare = state
        bare.results = nil
        #expect(try #require(ItemTraceModel(snapshot: bare, item: "alpha/S-157")).savedWaits.isEmpty)
        #expect(try #require(ItemTraceModel(snapshot: state, item: Workspace163.blocked)).savedWaits.isEmpty)
    }

    // MARK: The narrow layout

    @Test func theNarrowLayoutsBackUnwindsToTheRowItLeftInItsProjectAndPage() throws {
        let state = try workspace()
        let english = try localisation("en")
        // Side by side where both fit; otherwise the detail replaces the list.
        guard case .split = ProjectsView.columns(width: 965, selection: "x", hasDetail: true, listedAt: nil) else {
            Issue.record("expected the split at 965 points")
            return
        }
        #expect(ProjectsView.columns(width: 640, selection: "x", hasDetail: true, listedAt: nil) == .detail)
        #expect(ProjectsView.columns(width: 640, selection: nil, hasDetail: false, listedAt: nil) == .list)
        // Back shows the list at the row it left; choosing another row opens that row's detail.
        #expect(ProjectsView.columns(width: 640, selection: "x", hasDetail: true, listedAt: .some("x")) == .list)
        #expect(ProjectsView.columns(width: 640, selection: "y", hasDetail: true, listedAt: .some("x")) == .detail)
        #expect(ProjectsView.columns(width: 640, selection: nil, hasDetail: false, listedAt: .some(nil)) == .list)

        // Two prerequisites deep, then Back to the list: the whole trace unwinds to the row the
        // list was left from, in its project, on its page.
        let navigation = window(on: "example/alpha")
        navigation.item = Workspace163.blocked
        navigation.trace(to: "beta/B-26")
        let attempt = try #require(state.results?.results(item: "beta/B-26").first)
        navigation.trace(result: attempt.execution)
        #expect(navigation.trail.count == 2)
        navigation.returnToList()
        #expect(navigation.item == Workspace163.blocked && navigation.trail.isEmpty)
        #expect(navigation.project == "example/alpha" && navigation.place.selection == Workspace163.blocked)
        let alpha = ProjectsListModel(snapshot: state, project: "example/alpha")
        #expect(alpha.pageIndex(of: navigation.item, size: 4) == 1)
        #expect(ProjectsView.columns(width: 640, selection: navigation.item, hasDetail: true,
                                     listedAt: .some(navigation.item)) == .list)
        // Without a trace nothing moves.
        navigation.returnToList()
        #expect(navigation.item == Workspace163.blocked)

        // Back names the project the list keeps.
        #expect(WorkspaceStrings.backTo("alpha", bundle: english) == "Back to alpha")
        #expect(WorkspaceStrings.text("workspace.inspector.back", bundle: english) == "Back to list")
    }

    // MARK: Rows drawn

    @Test func twoPagesOfInputDrawOnlyThePageInViewAndSearchReachesTheWholeSource() throws {
        let state = try workspace()
        let alpha = ProjectsListModel(snapshot: state, project: "example/alpha")

        // The Mac's list draws the open page's rows and nothing from the next page.
        let navigation = window(on: "example/alpha")
        let probe = LayoutProbe()
        let size = CGSize(width: 700, height: 420)
        let (shell, _) = host(ProjectsView(snapshot: state).environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe).frame(width: size.width, height: size.height), size: size)
        defer { shell.close() }
        // Rows come from the first page only: a prefix of the list, never its last row, and no more
        // than a page of the whole height could hold.
        let seen = probe.seen
        #expect(!seen.isEmpty && seen.count <= ProjectsView.pageSize(for: size.height), "\(seen)")
        #expect(Set(seen) == Set(alpha.shown.prefix(seen.count).map(\.id)), "\(seen)")
        let lastRow = try #require(alpha.shown.last)
        #expect(seen.count < alpha.shown.count && !seen.contains(lastRow.id))

        // A row selected on the last page is the one drawn once the list learns its height, not
        // whichever row the default page size would have put there.
        let selectedProbe = LayoutProbe()
        let selecting = window(on: "example/alpha")
        selecting.item = lastRow.id
        let (selectedShell, selectedView) = host(ProjectsView(snapshot: state).environment(\.navigation, selecting)
            .environment(\.layoutProbe, selectedProbe).frame(width: 1180, height: size.height),
                                                 size: CGSize(width: 1180, height: size.height))
        defer { selectedShell.close() }
        settle(selectedShell, selectedView)
        #expect(selectedProbe.drawn.contains(lastRow.id), "\(selectedProbe.drawn.sorted())")
        #expect(ProjectsView.page(resizedFrom: 8, to: 4, at: 1, selected: 8) == 2)
        #expect(ProjectsView.page(resizedFrom: 8, to: 4, at: 1, selected: nil) == 2)
        #expect(ProjectsView.page(resizedFrom: 4, to: 8, at: 3, selected: nil) == 1)
        #expect(ProjectsView.page(resizedFrom: 6, to: 6, at: 3, selected: 0) == 3)

        // An opened release draws one page of its open rows, however many it holds, with the
        // pager below them (the `workspace-163-release` capture shows its second page).
        let roadmap = ProjectRoadmapModel(list: alpha, queue: state.queue)
        let release = try #require(roadmap.group(ReleaseKey(repository: "example/alpha", version: "v1.4.0")))
        #expect(release.rows.count == alpha.shown.count && release.rows.count > 8)
        let releasePage = WorkPage.of(release.rows, index: 0, size: 8)
        #expect(releasePage.rows.count == 8 && releasePage.count == 2 && releasePage.hasNext)
        #expect(WorkPage.of(release.rows, index: 5, size: 8).rows.map(\.id) == [try #require(release.rows.last).id])

        // The iPad draws the cards in view and a few beyond, not two pages' worth or more.
        let padProbe = LayoutProbe()
        let board = DispatchFixture.long(count: 120).board
        let (padShell, _) = host(PadQueue(board: board, updated: fixtureNow, stale: false, selected: .constant(nil),
                                          changeHost: {}, refresh: {})
            .environment(\.layoutProbe, padProbe), size: CGSize(width: 390, height: 844))
        defer { padShell.close() }
        #expect(!padProbe.drawn.isEmpty && padProbe.drawn.count <= 24, "\(padProbe.drawn.count) of 120 cards drawn")
        #expect(!padProbe.seen.contains(board.rows[119].id))

        // Search covers the whole source, not the page in view: the last row is found by its ID.
        let last = try #require(state.queue.items.last)
        let found = ProjectsListModel(snapshot: state, query: WorkQuery(place: ProjectPlace(search: last.shownID)))
        #expect(found.page(0, size: 4).rows.map(\.id) == [last.id])
        let padFound = RemoteBoardPresentation(board, selected: nil, query: board.rows[119].id)
        #expect(padFound.matches.map(\.id) == [board.rows[119].id])
    }

    // MARK: Long labels, stale status and touch

    @Test(arguments: [640.0, 520.0])
    func longLabelsAndAStaleReadKeepClearOfActionsAndDividers(_ width: Double) throws {
        // Long project names in every header, a long urgent title, and a failed read.
        let long = "example/the-harbour-charts-and-tide-tables-of-the-northern-reaches"
        let text = try String(contentsOf: workspaceState, encoding: .utf8).replacingOccurrences(of: "example/alpha", with: long)
        let state = CroisquesseinSnapshot.staleQueue(try CroisquesseinSnapshot.decode(from: Data(text.utf8)))
        let urgent = "alpha/S-150"
        for project in [long, nil] as [String?] {
            let navigation = window(on: project)
            navigation.item = urgent
            let probe = LayoutProbe()
            let size = CGSize(width: width, height: 760)
            let (shell, _) = host(ProjectsView(snapshot: state).environment(\.navigation, navigation)
                .environment(\.layoutProbe, probe).frame(width: size.width, height: size.height), size: size)
            defer { shell.close() }
            let frames = probe.frames
            let header = ["header.title", "header.items", "header.ready", "header.waiting", "header.work"]
                + (project == nil ? [] : ["header.pin"])
            let inspector = ["inspector.back", "inspector.number", "inspector.status", "inspector.work"]
            for name in header + inspector + ["tabs", "stale", "inspector.title", "inspector.read"] {
                let frame = try #require(frames[name], "\(name) drawn at \(width)")
                #expect(frame.minX >= -0.5 && frame.maxX <= width + 0.5, "\(name) \(frame) inside \(width)")
            }
            for group in [header, inspector] {
                for (index, name) in group.enumerated() {
                    for other in group[(index + 1)...] {
                        let overlap = frames[name]!.intersection(frames[other]!)
                        #expect(overlap.width < 0.5 || overlap.height < 0.5, "\(name) \(frames[name]!) and \(other) \(frames[other]!)")
                    }
                }
            }
            // Top to bottom without overlap: header, the tab strip and its rule, the stale banner,
            // then the detail's own header above its wrapping title and read line.
            let headerBottom = header.map { frames[$0]!.maxY }.max()!
            #expect(headerBottom <= frames["tabs"]!.minY + 0.5)
            #expect(frames["tabs"]!.maxY <= frames["stale"]!.minY + 0.5)
            #expect(frames["stale"]!.maxY <= frames["inspector.back"]!.minY + 0.5)
            let detailHeader = ["inspector.number", "inspector.status", "inspector.work"].map { frames[$0]!.maxY }.max()!
            #expect(frames["inspector.back"]!.maxY <= frames["inspector.number"]!.minY + 0.5)
            #expect(detailHeader <= frames["inspector.title"]!.minY + 0.5)
            #expect(frames["inspector.title"]!.maxY <= frames["inspector.read"]!.minY + 0.5)
        }
    }

    @Test(arguments: [700.0, 640.0, 520.0])
    func theHeaderNeverBreaksAProjectNameOrAnActionInsideAWord(_ width: Double) throws {
        let navigation = window(on: "example/alpha")
        let probe = LayoutProbe()
        let size = CGSize(width: width, height: 640)
        let (shell, _) = host(ProjectsView(snapshot: try workspace()).environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe).frame(width: size.width, height: size.height), size: size)
        defer { shell.close() }
        // Each label keeps one line: as tall as the line beside it, never two lines' worth.
        let frames = probe.frames
        let line = try #require(frames["header.items"]).height
        #expect(try #require(frames["header.title"]).height < line * 1.8, "\(frames["header.title"]!) at \(width)")
        for name in ["header.ready", "header.waiting"] {
            #expect(try #require(frames[name]).height < line * 1.5, "\(name) \(frames[name]!) at \(width)")
        }
        let work = try #require(frames["header.work"]).height
        #expect(try #require(frames["header.pin"]).height < work * 1.5,
                "pin \(frames["header.pin"]!) work \(frames["header.work"]!) at \(width)")
        for name in ["header.title", "header.items", "header.pin", "header.work"] {
            #expect(frames[name]!.maxX <= width + 0.5)
        }
    }

    @Test func theIPadsCompactBackReturnsToTheTappedCardWithoutMotion() throws {
        let board = DispatchFixture.long(count: 120).board
        let holder = PadSelectionHolder()
        let size = CGSize(width: 390, height: 844)
        let (shell, view) = host(PadQueue(board: board, updated: fixtureNow, stale: false, selected: holder.binding,
                                          changeHost: {}, refresh: {}), size: size)
        defer { shell.close() }
        let queue = try #require(tallest(view))
        // Scrolled far down, a card is tapped: its review replaces the queue at this width.
        let deep = (queue.documentView?.frame.height ?? 0) * 0.6
        queue.contentView.scroll(to: NSPoint(x: 0, y: deep))
        queue.reflectScrolledClipView(queue.contentView)
        settle(shell, view)
        #expect(queue.contentView.bounds.minY > size.height, "scrolled to \(queue.contentView.bounds.minY)")
        let tapped = board.rows[70].id
        holder.selected = tapped
        settle(shell, view)

        // Back: the queue returns where the tapped card is, not at its top.
        holder.selected = nil
        settle(shell, view)
        let returned = try #require(tallest(view))
        #expect(returned.contentView.bounds.minY > size.height, "scrolled to \(returned.contentView.bounds.minY)")
        // Every card is a 44-point touch target named by its item.
        #expect(PadQueue.minimumTarget >= 44)
    }

    @Test func touchAndKeyboardReachTheSameItemWithTheSameNames() throws {
        let state = try workspace()
        let english = try localisation("en")
        let board = try boardLocalisation("en")
        // Keyboard on the Mac: Command-F's search, then Return, opens the first match in its project.
        let navigation = window(on: nil)
        navigation.search = "S-156"
        let model = ProjectsListModel(snapshot: state, query: navigation.query)
        ProjectsView.openFirstMatch(model, in: navigation)
        #expect(navigation.item == Workspace163.blocked)
        let row = try #require(model.shown.first)
        let spoken = WorkspaceStrings.row(row, project: "alpha", bundle: english, boardBundle: board)
        #expect(spoken.contains(row.title) && spoken.contains("S-156") && spoken.contains("alpha"))

        // Touch on the iPad: the same search over the Studio's queue, a tap, then Back.
        let remote = RemoteBoardPresentation(DispatchFixture.long(count: 12).board, selected: nil, query: "S-305")
        let tapped = try #require(remote.matches.first)
        let review = RemoteBoardPresentation(DispatchFixture.long(count: 12).board, selected: tapped.id, query: "S-305")
        #expect(review.selection?.id == tapped.id)
        #expect(RemoteBoardPresentation(DispatchFixture.long(count: 12).board, selected: nil, query: "S-305").matches
            .map(\.id) == remote.matches.map(\.id), "Back keeps the search")

        // Reduce Motion: nothing in the journey moves. A running row's mark rests still, its halo
        // telling it from a still one; scrolling back to a row happens at once.
        let rest = Motion.breathe(1, live: true)
        #expect(rest != Motion.breathe(1, live: false) && rest.haloOpacity > 0)
        #expect(rest == Motion.breathe(0, live: true))
    }

    // MARK: Strings

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func visibleAndAccessibleLabelsCarryEveryLocale(_ locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        let language = Locale(identifier: locale)
        for key in ["workspace.inspector.backProject", "workspace.trace.result.spoken"] {
            let text = WorkspaceStrings.text(key, bundle: bundle)
            #expect(text != key && text.contains("%@"), "\(locale) \(key)")
            if locale != "en" {
                #expect(text != WorkspaceStrings.text(key, bundle: english), "\(locale) \(key) is translated")
            }
        }
        let back = WorkspaceStrings.backTo("alpha", bundle: bundle)
        let saved = WorkspaceStrings.savedResult("alpha/S-149", bundle: bundle)
        #expect(back.contains("alpha") && !back.contains("%"), "\(locale): \(back)")
        #expect(saved.contains("alpha/S-149") && !saved.contains("%"), "\(locale): \(saved)")
        #expect(!WorkspaceStrings.text("workspace.result.view", bundle: bundle).contains("workspace."))

        // The journey's counts at zero, one and many.
        let counts: [(Int) -> String] = [
            { WorkspaceStrings.items($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.ready($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.waiting($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.matches($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.queued($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.waitCount($0, bundle: bundle, locale: language) },
        ]
        // Ready, waiting, matches and in-the-queue read the same at any count in some languages; the others
        // change form.
        for (index, count) in counts.enumerated() {
            let zero = count(0), one = count(1), many = count(3)
            for text in [zero, one, many] { #expect(!text.isEmpty && !text.contains("%"), "\(locale): \(text)") }
            #expect(one.contains("1") && many.contains("3"), "\(locale): \(one) / \(many)")
            if locale != "ja", [0, 5].contains(index) {
                #expect(one.replacingOccurrences(of: "1", with: "") != many.replacingOccurrences(of: "3", with: ""),
                        "\(locale) has a plural form: \(one) / \(many)")
            }
        }
        let range = WorkspaceStrings.pageRange(WorkPage.of([], index: 0, size: 4), bundle: bundle, locale: language)
        #expect(!range.contains("%"), "\(locale): \(range)")
    }

    // MARK: Captures

    @Test func theWorkspaceCapturesDrawEachStateInBothAppearances() throws {
        let state = try workspace()
        let narrow = ["workspace-163", "workspace-163-traced", "workspace-163-saved", "workspace-163-result",
                      "workspace-163-list", "workspace-163-stale"]
        var frames: [CaptureBitmap] = []
        for (views, size) in [(narrow, CGSize(width: 700, height: 640)), (["workspace-163-release"], CGSize(width: 1180, height: 900))] {
            for view in views {
                #expect(ViewCatalog.names.contains(view))
                #expect(!ViewCatalog.mainViews.map(\.name).contains(view))
                for appearance in [CaptureAppearance.light, .dark] {
                    frames.append(try #require(Capture.render(view: view, snapshot: state, appearance: appearance, size: size)))
                }
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }

    @Test func theCaptureCommandWritesAWorkspacePairFromTheFixture() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-163-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for appearance in ["light", "dark"] {
            let result = Capture.run(arguments: [
                "--view", "workspace-163-list", "--state", workspaceState.path, "--appearance", appearance,
                "--out", out.path, "--size", "700x640",
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("workspace-163-list-\(appearance).png").path))
        }
    }

}

/// S-163 at scale, outside the gate and outside scoped coverage, which refuses a skipped test:
/// `CROISQUESSEIN_SOAK=1 swift test --filter Workspace163SoakTests`.
@Suite @MainActor struct Workspace163SoakTests {
    /// 2,125 generated rows across three projects, outside the gate: `CROISQUESSEIN_SOAK=1`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CROISQUESSEIN_SOAK"] == "1"))
    func twoThousandRowsFindTheLastAndReturnFromABlockerInPlace() throws {
        let state = generated(2_125, from: try workspace())
        let last = try #require(state.queue.items.last)
        let navigation = window(on: nil)
        navigation.search = last.id
        let found = ProjectsListModel(snapshot: state, query: navigation.query)
        #expect(found.shown.map(\.id) == [last.id])
        ProjectsView.openFirstMatch(found, in: navigation)
        navigation.search = ""
        let all = ProjectsListModel(snapshot: state)
        let page = try #require(all.pageIndex(of: last.id, size: 8))
        #expect(page == all.page(page, size: 8).count - 1)

        // Its blocker sits in another project; follow it, then Back to the list.
        let trace = try #require(ItemTraceModel(snapshot: state, item: last.id))
        guard case .item(let blocker)? = trace.waits.first else {
            Issue.record("expected a blocker, got \(trace.waits)")
            return
        }
        navigation.trace(to: blocker.id)
        navigation.returnToList()
        #expect(navigation.item == last.id && all.pageIndex(of: navigation.item, size: 8) == page)

        // Drawn: the selected row's page and nothing else, however long the queue.
        let probe = LayoutProbe()
        let size = CGSize(width: 1200, height: 600)
        let (shell, view) = host(ProjectsView(snapshot: state).environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe).frame(width: size.width, height: size.height), size: size)
        defer { shell.close() }
        settle(shell, view)
        #expect(probe.drawn.contains(last.id) && probe.drawn.count <= ProjectsView.pageSize(for: size.height),
                "\(probe.drawn.sorted()) drawn, \(probe.seen.count) ever")
    }
}
