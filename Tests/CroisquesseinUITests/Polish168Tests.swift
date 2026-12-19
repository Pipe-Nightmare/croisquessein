import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let alpha = "example/alpha"
private let beta = "example/beta"
/// Beta's row waiting on S-15: the only beta row the Waiting filter shows, and the one selected
/// before the search.
private let waiting = "beta/S-16"
/// Beta's eligible row the search names, which the Waiting filter hides.
private let found = "beta/S-15"
private let waitingFilter = "state=waitingOnItem"

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/workspace-132.json")))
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

@MainActor private func list(_ state: CroisquesseinSnapshot, _ navigation: Navigation) -> ProjectsListModel {
    ProjectsListModel(snapshot: state, project: navigation.project, query: navigation.query)
}

/// Projects for `navigation` in a real AppKit window of `size`, laid out until it settles.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView

    init(_ state: CroisquesseinSnapshot, _ navigation: Navigation, size: CGSize) {
        let view = ProjectsView(snapshot: state).environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe)
        let host = NSHostingView(rootView: AnyView(view))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        self.host = host
        settle()
    }

    func settle() {
        for _ in 0..<6 {
            shell.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            shell.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    func resize(to size: CGSize) {
        shell.setContentSize(size)
        settle()
    }

    /// The queue rows drawn now, top to bottom.
    var rows: [String] {
        probe.drawn.filter { probe.frames["row.\($0)"] != nil }
            .sorted { (probe.frames["row.\($0)"]?.minY ?? 0) < (probe.frames["row.\($1)"]?.minY ?? 0) }
    }

    /// Whether every drawn row lies wholly inside the list.
    var rowsWhollyVisible: Bool {
        guard let list = probe.frames["list"] else { return false }
        return rows.allSatisfy { probe.frames["row.\($0)"].map { list.insetBy(dx: -1, dy: -1).contains($0) } ?? false }
    }

    func close() { shell.close() }
}

/// The content of a 900 by 450 window beside the 173-point sidebar, under its toolbar.
private let small = CGSize(width: 727, height: 398)
/// A 1920 by 1080 window's content.
private let large = CGSize(width: 1747, height: 1028)

/// S-168: an exact number the filters hide can be shown without retyping the search or losing the
/// filters; pages count only rows wholly visible, and paging, resizing and refreshing keep the
/// place without leaving an old row's actions on screen.
@Suite @MainActor struct Polish168Tests {
    // MARK: Hidden exact matches

    @Test func anExactNumberOutsideWaitingOffersShowItAndBackRestoresTheFilter() throws {
        let state = try workspace()
        let navigation = window(on: beta)
        navigation.filter(.state, BoardStatus.waitingOnItem.rawValue)
        navigation.item = waiting
        // Command-F, then the number of a row the Waiting filter leaves out.
        let before = navigation.findRequests
        navigation.find()
        #expect(navigation.findRequests == before + 1)
        navigation.search = "s-15"
        var model = list(state, navigation)
        #expect(model.shown.isEmpty)
        let hidden = try #require(model.hiddenMatches)
        #expect(hidden.rows.map(\.id) == [found] && hidden.hiding == [.state] && hidden.number == "s-15")
        let english = try localisation("en")
        #expect(PolishProjectsStrings.matchTitle(hidden, project: { _ in nil }, bundle: english)
                == "S-15 matches the search, but the filters hide it")
        #expect(PolishProjectsStrings.searchAll(hidden.hiding, bundle: english) == "Search all states")
        #expect(PolishProjectsStrings.hiddenBy(model.query.filters, hiding: hidden.hiding, bundle: english)
                .hasPrefix("Hidden by State: "))
        // The callout and its two actions are drawn, and no "No matches" beside them.
        let window = Shown(state, navigation, size: CGSize(width: 1280, height: 800))
        defer { window.close() }
        let parts = Set(window.probe.frames.keys)
        #expect(parts.contains("match") && parts.contains("match.show") && parts.contains("match.all"),
                "\(parts.sorted())")
        // Show it lifts only the Waiting filter, keeps the search as typed and selects the row,
        // which then opens with its own detail.
        // (The callout's Show it runs exactly this.)
        ProjectsView.showMatch(hidden.rows[0], of: hidden, in: navigation)
        window.settle()
        #expect(navigation.search == "s-15" && navigation.place.filters.isEmpty && navigation.item == found)
        model = list(state, navigation)
        #expect(model.shown.map(\.id) == [found] && model.hiddenMatches == nil)
        let lifted = try #require(navigation.liftedHere)
        #expect(lifted.filters == [waitingFilter] && lifted.selection == waiting)
        let back = PolishProjectsStrings.restore(WorkFilters(names: lifted.filters), bundle: english)
        #expect(back.hasPrefix("Back to State: "))
        #expect(window.probe.frames["lifted.back"] != nil)
        // Back restores the Waiting filter and the row selected before, and the search stays.
        navigation.restoreFilters()
        #expect(navigation.place.filters == [waitingFilter] && navigation.search == "s-15")
        #expect(navigation.item == waiting && navigation.liftedHere == nil)
        #expect(list(state, navigation).hiddenMatches?.rows.map(\.id) == [found])
        // Search all states lifts the filter without moving the selection; Back again restores it.
        navigation.lift(hidden.hiding)
        #expect(navigation.place.filters.isEmpty && navigation.item == waiting && navigation.search == "s-15")
        navigation.restoreFilters()
        #expect(navigation.place.filters == [waitingFilter])
        // Return in the search field shows the one hidden match, as Show it does.
        ProjectsView.openFirstMatch(list(state, navigation), in: navigation)
        #expect(navigation.item == found && navigation.place.filters.isEmpty)
        navigation.restoreFilters()
        #expect(navigation.item == waiting)
    }

    @Test func noneOneAndDuplicateMatchesAreToldApart() throws {
        let state = try workspace()
        let navigation = window(on: nil)
        let english = try localisation("en")
        // Two projects' B-26, both hidden by Waiting: how many, and a Show for each project.
        navigation.filter(.state, BoardStatus.waitingOnItem.rawValue)
        navigation.search = "B-26"
        let several = try #require(list(state, navigation).hiddenMatches)
        #expect(several.rows.map(\.id) == ["alpha/B-26", "beta/B-26"])
        #expect(PolishProjectsStrings.matchTitle(several, project: { _ in nil }, bundle: english)
                == "2 items numbered B-26 match, but the filters hide them")
        let window = Shown(state, navigation, size: CGSize(width: 1280, height: 800))
        defer { window.close() }
        let parts = Set(window.probe.frames.keys)
        #expect(parts.contains("match.show.alpha/B-26") && parts.contains("match.show.beta/B-26")
                && !parts.contains("match.show"), "\(parts.sorted())")
        #expect(PolishProjectsStrings.showLabel("B-26", project: "beta", bundle: english) == "Show B-26 in beta")
        // One of them, by its project: the filter lifts and that project's row is selected.
        ProjectsView.showMatch(several.rows[1], of: several, in: navigation)
        #expect(navigation.item == "beta/B-26" && navigation.project == nil && navigation.place.filters.isEmpty)
        // Choosing a filter is the user's own and forgets the lift.
        navigation.filter(.lane, "LOOP")
        #expect(navigation.liftedHere == nil)
        // One shown, the other hidden: only the hidden one, named by its project.
        let one = try #require(list(state, navigation).hiddenMatches)
        #expect(one.rows.map(\.id) == ["beta/B-26"] && one.hiding == [.lane])
        #expect(PolishProjectsStrings.matchTitle(one, project: { _ in "beta" }, bundle: english)
                == "B-26 in beta matches the search, but the filters hide it")
        #expect(PolishProjectsStrings.searchAll(one.hiding, bundle: english) == "Search all lanes")
        #expect(PolishProjectsStrings.searchAll([.lane, .state], bundle: english) == "Search without filters")
        // None: a number nothing has, a partial number, two words, or no filter offer nothing.
        for search in ["S-99", "S-1", "B-26 harbour"] {
            navigation.search = search
            #expect(list(state, navigation).hiddenMatches == nil, "\(search)")
        }
        navigation.search = "B-26"
        navigation.clearSearchAndFilters()
        navigation.search = "B-26"
        #expect(list(state, navigation).hiddenMatches == nil)
        // A lift belongs to its project: opening another one forgets it.
        navigation.filter(.state, BoardStatus.waitingOnItem.rawValue)
        navigation.lift([.state])
        #expect(navigation.liftedHere != nil)
        navigation.open(project: alpha)
        #expect(navigation.liftedHere == nil && navigation.lifted == nil)
        navigation.restoreFilters()
        #expect(navigation.place.filters.isEmpty)
    }

    // MARK: Pages

    @Test func aPageAt900By450CountsOnlyWhollyVisibleRowsAndNextLeavesNoOldAction() throws {
        let state = try workspace()
        let navigation = window(on: nil)
        let model = list(state, navigation)
        let window = Shown(state, navigation, size: small)
        defer { window.close() }
        // Every row drawn is wholly inside the list, and the page holds exactly those rows: the
        // range below counts no row the pager cuts.
        let first = window.rows
        #expect(!first.isEmpty && window.rowsWhollyVisible, "\(first) \(window.probe.frames)")
        #expect(first == Array(model.shown.prefix(first.count).map(\.id)))
        let size = first.count
        #expect(size < 3, "S-132's page of at least three rows cut the third at this size")
        let range = PolishProjectsStrings.wholeQueue(model.page(0, size: size), bundle: try localisation("en"))
        #expect(range == "Whole queue · 1–\(size) of 12")
        // Down onto the page's last row, then Next: the selection stays where it was, and the
        // inspector names it with the way back instead of its detail and actions.
        navigation.item = first.last
        #expect(ProjectsInspection(snapshot: state, list: model, place: navigation.place, selection: navigation.item,
                                   page: (0, size)) == .item(try #require(first.last), linked: false))
        let turned = model.page(1, size: size)
        #expect(turned.first == size + 1 && turned.rows.first?.id == model.shown[size].id)
        let shown = ProjectsInspection(snapshot: state, list: model, place: navigation.place, selection: navigation.item,
                                       page: (turned.index, size))
        guard case let .hidden(hidden) = shown else {
            Issue.record("\(shown)")
            return
        }
        #expect(hidden.reason == .page(1) && shown.shown == nil)
        #expect(PolishProjectsStrings.hiddenAction(hidden, bundle: try localisation("en")) == "Go to page 1")
        // A search or Results is not a page: without one the inspector shows the row as before.
        #expect(ProjectsInspection(snapshot: state, list: model, place: navigation.place,
                                   selection: navigation.item).shown == first.last)
        // A row selected on a later page opens that page, wholly drawn, with its detail.
        let later = model.shown[size]
        navigation.item = later.id
        window.settle()
        #expect(window.rows.first == later.id && window.rowsWhollyVisible, "\(window.rows)")
        #expect(window.probe.frames["inspector.title"] != nil)
    }

    @Test func pageSizeComesFromWhollyVisibleRowsAtTheTallestRowMeasured() {
        #expect(ProjectsView.pageSize(for: 0) == 1)
        #expect(ProjectsView.pitch(tallestRow: 0) == ProjectsView.rowPitch)
        #expect(ProjectsView.pitch(tallestRow: 67) == 75)
        let two = ProjectsView.footerHeight + ProjectsView.listInset + 2 * 75
        #expect(ProjectsView.pageSize(for: two, pitch: 75) == 2)
        #expect(ProjectsView.pageSize(for: two - 1, pitch: 75) == 1)
    }

    @Test func resizeAndRefreshKeepTheRowAtTheTopOfThePage() throws {
        let state = try workspace()
        // A selection left on an earlier page no longer pulls a resize back to it.
        #expect(ProjectsView.page(resizedFrom: 2, to: 3, at: 2, selected: 1) == 1)
        // One on the page being resized still does.
        #expect(ProjectsView.page(resizedFrom: 2, to: 3, at: 2, selected: 5) == 1)
        #expect(ProjectsView.page(resizedFrom: 2, to: 1, at: 2, selected: 5) == 5)
        // A refresh that moves the top row turns to its new page; one that drops it stays put.
        #expect(ProjectsView.page(refreshing: ["a", "b", "c", "d", "e"], top: "e", at: 0, size: 2) == 2)
        #expect(ProjectsView.page(refreshing: ["a", "b"], top: "z", at: 1, size: 2) == 1)
        #expect(ProjectsView.page(refreshing: ["a"], top: nil, at: 0, size: 2) == 0)
        // In the window: page on, then widen and heighten it. The row at the top stays drawn.
        let navigation = window(on: nil)
        let window = Shown(state, navigation, size: small)
        defer { window.close() }
        let model = list(state, navigation)
        let top = model.shown[5].id
        navigation.item = top
        window.settle()
        #expect(window.rows.contains(top), "\(window.rows)")
        window.resize(to: large)
        #expect(window.rows.contains(top) && window.rowsWhollyVisible, "\(top) \(window.rows)")
        #expect(window.rows.count > 2)
        window.resize(to: small)
        #expect(window.rows.contains(top) && window.rowsWhollyVisible, "\(top) \(window.rows)")
    }

    // MARK: Words

    @Test func everyNewLabelIsInFiveLanguagesWithItsCountNumberAndProject() throws {
        let state = try workspace()
        let model = ProjectsListModel(snapshot: state, query: WorkQuery(
            search: "B-26", filters: WorkFilters(state: .waitingOnItem)))
        let several = try #require(model.hiddenMatches)
        let one = try #require(ProjectsListModel(snapshot: state, project: beta, query: WorkQuery(
            search: "S-15", filters: WorkFilters(state: .waitingOnItem))).hiddenMatches)
        let page = ProjectsListModel(snapshot: state).page(0, size: 3)
        for locale in ["en", "es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            let words = Locale(identifier: locale)
            for key in PolishProjectsStrings.matchKeys {
                #expect(PolishProjectsStrings.text(key, bundle: bundle) != key, "\(locale) \(key)")
            }
            let title = PolishProjectsStrings.matchTitle(several, project: { _ in nil }, bundle: bundle, locale: words)
            #expect(title.contains("B-26") && title.contains("2") && !title.contains("%"), "\(locale) \(title)")
            let named = PolishProjectsStrings.matchTitle(one, project: { _ in "beta" }, bundle: bundle)
            #expect(named.contains("S-15") && named.contains("beta"), "\(locale) \(named)")
            #expect(PolishProjectsStrings.showLabel("B-26", project: "beta", bundle: bundle).contains("beta"))
            #expect(PolishProjectsStrings.showIn("beta", bundle: bundle).contains("beta"))
            for dimensions: [WorkFilters.Dimension] in [[.lane], [.version], [.state], [.kind], [.lane, .kind]] {
                #expect(!PolishProjectsStrings.searchAll(dimensions, bundle: bundle).contains("projects."))
            }
            let whole = PolishProjectsStrings.wholeQueue(page, bundle: bundle, locale: words)
            #expect(whole.contains("1") && whole.contains("3") && whole.contains("12"), "\(locale) \(whole)")
            let filters = WorkFilters(state: .waitingOnItem)
            #expect(!PolishProjectsStrings.restore(filters, bundle: bundle).contains("%"))
            #expect(!PolishProjectsStrings.hiddenBy(filters, hiding: [.state], bundle: bundle).contains("%"))
            let away = ProjectsInspection.Hidden(key: waiting, number: "S-16", project: nil, reason: .page(2))
            #expect(PolishProjectsStrings.hiddenAction(away, bundle: bundle, locale: words).contains("2"))
            #expect(!PolishProjectsStrings.hiddenReason(.page(2), bundle: bundle).isEmpty)
        }
        // Zero, one and many are distinct words where the count is spoken.
        let english = try localisation("en")
        let format = PolishProjectsStrings.text("projects.match.several", bundle: english)
        #expect(String(format: format, 0, "B-26") == "No item numbered B-26 is hidden")
        #expect(String(format: format, 1, "B-26") == "1 item numbered B-26 matches, but the filters hide it")
        #expect(String(format: format, 3, "B-26") == "3 items numbered B-26 match, but the filters hide them")
        #expect(PolishProjectsStrings.wholeQueue(page, bundle: english) == "Whole queue · 1–3 of 12")
        #expect(PolishProjectsStrings.restore(WorkFilters(lane: "CHART"), bundle: english) == "Back to Lane: CHART")
    }

    // MARK: Capture

    @Test func thePolishCaptureDrawsTheCalloutForOneOrSeveralMatches() throws {
        let entry = try #require(ViewCatalog.entry(named: "polish-168"))
        let probe = LayoutProbe()
        let several = AnyView(entry.makeView(try workspace()).environment(\.drawsForCapture, true)
            .environment(\.layoutProbe, probe))
        _ = render(several)
        #expect(probe.frames["match"] != nil && probe.frames["match.show.alpha/B-26"] != nil, "\(probe.frames.keys.sorted())")
        let oneProbe = LayoutProbe()
        let one = try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-168.json")))
        _ = render(AnyView(entry.makeView(one).environment(\.drawsForCapture, true).environment(\.layoutProbe, oneProbe)))
        #expect(oneProbe.frames["match.show"] != nil, "\(oneProbe.frames.keys.sorted())")
    }
}

/// Draws `view` once in a window at 1280 by 800, as a capture's whole window.
@MainActor private func render(_ view: AnyView) -> NSView {
    let size = CGSize(width: 1280, height: 800)
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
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
    return host
}
