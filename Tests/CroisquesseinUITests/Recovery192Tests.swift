import AppKit
import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI
/// S-192: at 900 × 450 the Projects page shows three short rows at once, with the project's name
/// beside Work project and the whole next line with the pager. recovery-192.json is polish-170.json
/// with its queue replaced by nine short, ordinary, eligible alpha slices, S-301 to S-309.
private let alpha = "example/alpha"
private let compact = CGSize(width: 900, height: 450)
private let nine = (301...309).map { "alpha/S-\($0)" }
private func snapshot() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/recovery-192.json")))
}
private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}
/// Projects with alpha open at `place`, as the `recovery-192` capture draws it.
@MainActor private func projects(_ state: CroisquesseinSnapshot, _ place: ProjectPlace = ProjectPlace()) -> some View {
    MainWindow.workspaceCapture(state, selection: Navigation.projects, run: .idle,
                                memory: .capture132(place, project: alpha))
}
/// The probed frames of `view` drawn at `size` in a borderless window. A queue row an earlier pass
/// drew and then removed keeps its last frame in the probe, so rows not drawn now are left out.
@MainActor private func frames(_ view: some View, size: CGSize) -> [String: CGRect] {
    let probe = LayoutProbe()
    let host = NSHostingView(rootView: view.environment(\.layoutProbe, probe).frame(width: size.width, height: size.height))
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                          backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.close() }
    for _ in 0..<6 {
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    return probe.frames.filter { !($0.key.hasPrefix("row.") && !probe.shown.contains($0.key)) }
}
/// The drawn queue rows, by key, without their parts' frames.
private func rows(_ frames: [String: CGRect]) -> [String: CGRect] {
    frames.filter { $0.key.hasPrefix("row.") && $0.key.split(separator: ".").count == 2 }
}
/// Whether two frames share a line: each one's vertical middle falls within the other.
private func shareALine(_ a: CGRect, _ b: CGRect) -> Bool {
    a.minY <= b.midY && b.midY <= a.maxY && b.minY <= a.midY && a.midY <= b.maxY
}

@MainActor @Suite struct Recovery192Tests {
    // MARK: Three rows at 900 × 450

    @Test func theCaptureIsRegisteredOverNineShortOrdinaryRows() throws {
        #expect(ViewCatalog.entry(named: "recovery-192") != nil)
        let state = try snapshot()
        let shown = ProjectsListModel(snapshot: state, project: alpha, query: WorkQuery()).shown
        #expect(shown.map(\.id) == nine)
        #expect(shown.allSatisfy { $0.status == .eligible })
    }

    @Test func threeWholeRowsShowBeforeSelectionWithTheProjectBesideWorkAndTheNextLineWithThePager() throws {
        let state = try snapshot()
        let drawn = frames(try #require(ViewCatalog.entry(named: "recovery-192")).makeView(state), size: compact)
        let footer = try #require(drawn["footer"])
        let shown = rows(drawn)
        // Three rows, each wholly above the pager and inside the window; the page mounts no more.
        #expect(shown.count == 3, "\(shown.keys.sorted())")
        #expect(Set(shown.keys) == Set(nine.prefix(3).map { "row.\($0)" }))
        for (name, frame) in shown {
            #expect(frame.minY >= 0 && frame.maxY <= footer.minY + 1, "\(name) \(frame) against footer \(footer)")
        }
        // The project's name and Work project on one line at the top of the page.
        let title = try #require(drawn["header.title"])
        let work = try #require(drawn["header.work"])
        #expect(shareALine(title, work), "title \(title), work \(work)")
        // The whole next line and the pager, both in the footer, the footer in the window.
        let next = try #require(drawn["footer.next"])
        let pager = try #require(drawn["page.next"])
        #expect(footer.contains(next.insetBy(dx: 1, dy: 1)) && footer.contains(pager.insetBy(dx: 1, dy: 1)))
        #expect(footer.maxY <= compact.height + 1, "\(footer)")
        let english = try localisation("en")
        let first = try #require(ProjectsListModel(snapshot: state, project: alpha, query: WorkQuery()).shown.first)
        let line = WorkspaceStrings.next(first, bundle: english, locale: Locale(identifier: "en"))
        #expect(line == "Next to dispatch: rank 1, S-301")
        let whole = NSHostingController(rootView: Label(line, systemImage: "arrow.forward.circle").typeStyle(.body))
            .sizeThatFits(in: CGSize(width: next.width, height: .greatestFiniteMagnitude))
        #expect(whole.height <= next.height + 1, "needs \(whole) in \(next.size)")
        // The filters fold into one menu so the find bar keeps to one line.
        let find = try #require(drawn["find"])
        #expect(drawn["find.filters"] != nil)
        #expect(find.height <= 36, "\(find)")
    }

    @Test func aTallWindowKeepsItsFiltersAndGapsAsTheyWere() throws {
        let state = try snapshot()
        let drawn = frames(projects(state), size: CGSize(width: 1280, height: 800))
        #expect(drawn["find.filters"] == nil)
        let header = try #require(drawn["header"])
        let tabs = try #require(drawn["tabs"])
        #expect(abs(tabs.minY - header.maxY - 17) <= 1, "header \(header), tabs \(tabs)")
        #expect(rows(drawn).count > 3, "\(rows(drawn).count)")
    }

    @Test func onlyAShortPageIsCompact() {
        #expect(!ProjectsView.isCompact(height: 0))
        #expect(ProjectsView.isCompact(height: 336))
        #expect(ProjectsView.isCompact(height: ProjectsView.compactHeight - 1))
        #expect(!ProjectsView.isCompact(height: ProjectsView.compactHeight))
        #expect(ProjectsView.sectionGap(compact: true) < ProjectsView.sectionGap(compact: false))
        #expect(ProjectsView.bottomMargin(compact: false) == PageLayout.margin)
        #expect(ProjectsView.bottomMargin(compact: true) < PageLayout.margin)
    }

    @Test func aOneMatchSearchKeepsTheProjectBesideWorkProjectAndSaysWhatARunCovers() throws {
        let state = try snapshot()
        let place = ProjectPlace(search: "S-309")
        let model = ProjectsListModel(snapshot: state, project: alpha, query: WorkQuery(place: place))
        #expect(model.shown.map(\.id) == ["alpha/S-309"])
        let english = try localisation("en")
        let scope = ProjectsView.runScope(project: alpha, filters: model.query.filters)
        // Search never narrows a run: the control still works the project, and the warning says so.
        #expect(ProjectsView.workTitle(scope, project: alpha, projects: model.projects, tracing: false, bundle: english)
                == "Work project")
        let warning = try #require(ProjectsView.listScopeWarning(model, scope: scope, queue: state.queue, bundle: english,
                                                                 locale: Locale(identifier: "en")))
        #expect(warning.text.contains("9") && warning.text.contains("Work project"), "\(warning.text)")
        #expect(warning.spoken.contains("alpha"), "\(warning.spoken)")
        let drawn = frames(projects(state, place), size: compact)
        let title = try #require(drawn["header.title"])
        let work = try #require(drawn["header.work"])
        #expect(shareALine(title, work), "title \(title), work \(work)")
        #expect(drawn["list.scopeWarning"] != nil)
        #expect(Set(rows(drawn).keys) == ["row.alpha/S-309"])
    }

    // MARK: Browsing to the ninth

    @Test func theNinthIsTwoPagesOfThreeAwayAndEachPageMountsThreeRows() throws {
        let state = try snapshot()
        let model = ProjectsListModel(snapshot: state, project: alpha, query: WorkQuery())
        // 900 × 450's list: three rows of a one-line title's pitch above the stacked footer.
        let height = 3 * ProjectsView.rowPitch + ProjectsView.listInset + 51
        let size = ProjectsView.pageSize(for: height, footer: 51)
        #expect(size == 3)
        #expect(model.pageIndex(of: nine[8], size: size) == 2)
        for index in 0..<3 {
            let page = model.page(index, size: size)
            #expect(page.rows.map(\.id) == Array(nine[(index * 3)..<(index * 3 + 3)]))
        }
        #expect(!model.page(2, size: size).hasNext)
    }

    @Test func anArrowAtAPagesEdgeTurnsThePageAndInsideItLeavesTheKeyToTheList() throws {
        // Down from each page's last row opens the next page on its first.
        let down = try #require(ProjectsView.step(from: nine[2], down: true, in: nine, size: 3))
        #expect(down.item == nine[3] && down.page == 1)
        let toLast = try #require(ProjectsView.step(from: nine[5], down: true, in: nine, size: 3))
        #expect(toLast.item == nine[6] && toLast.page == 2)
        // Up from a page's first row opens the previous page on its last.
        let up = try #require(ProjectsView.step(from: nine[3], down: false, in: nine, size: 3))
        #expect(up.item == nine[2] && up.page == 0)
        // Inside a page, at either end of the queue and with no shown selection, the list keeps the key.
        #expect(ProjectsView.step(from: nine[0], down: true, in: nine, size: 3) == nil)
        #expect(ProjectsView.step(from: nine[7], down: true, in: nine, size: 3) == nil)
        #expect(ProjectsView.step(from: nine[8], down: true, in: nine, size: 3) == nil)
        #expect(ProjectsView.step(from: nine[0], down: false, in: nine, size: 3) == nil)
        #expect(ProjectsView.step(from: nil, down: true, in: nine, size: 3) == nil)
        #expect(ProjectsView.step(from: "alpha/S-999", down: true, in: nine, size: 3) == nil)
        #expect(ProjectsView.step(from: nine[0], down: true, in: nine, size: 0) != nil)
    }

    @Test func theNinthStaysInViewWhenTheWindowGrowsAndShrinksOrTheSearchNarrowsToIt() throws {
        let state = try snapshot()
        // Inspected on the third page of three, then the window widened to eight a page and back.
        let wider = ProjectsView.page(resizedFrom: 3, to: 8, at: 2, selected: 8)
        #expect(wider == 1 && (wider * 8..<wider * 8 + 8).contains(8))
        #expect(ProjectsView.page(resizedFrom: 8, to: 3, at: wider, selected: 8) == 2)
        // A search that keeps it opens on its page; one that drops it leaves no page to open it on,
        // so the inspector names it as not shown (S-167) rather than showing another row.
        let kept = ProjectsListModel(snapshot: state, project: alpha, query: WorkQuery(place: ProjectPlace(search: "queue")))
        #expect(kept.pageIndex(of: nine[8], size: 3) == 0)
        let dropped = ProjectsListModel(snapshot: state, project: alpha, query: WorkQuery(place: ProjectPlace(search: "S-301")))
        #expect(dropped.pageIndex(of: nine[8], size: 3) == nil)
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func theFiltersMenuReadsInEveryLanguageForNoneOneAndMany(locale: String) throws {
        let bundle = try localisation(locale)
        let language = Locale(identifier: locale)
        for key in RecoveryStrings.filterKeys {
            let text = RecoveryStrings.text(key, bundle: bundle)
            #expect(!text.isEmpty && text != key, "\(locale) \(key)")
        }
        let none = RecoveryStrings.filters(0, bundle: bundle, locale: language)
        let one = RecoveryStrings.filters(1, bundle: bundle, locale: language)
        let many = RecoveryStrings.filters(3, bundle: bundle, locale: language)
        #expect(!none.contains("0") && !none.contains("%"), "\(locale): \(none)")
        #expect(one.contains("1") && many.contains("3"), "\(locale): \(one), \(many)")
        #expect(none == RecoveryStrings.text("recovery.filters.name", bundle: bundle), "\(locale)")
        let spokenNone = RecoveryStrings.filtersSpoken(0, bundle: bundle, locale: language)
        let spokenOne = RecoveryStrings.filtersSpoken(1, bundle: bundle, locale: language)
        let spokenMany = RecoveryStrings.filtersSpoken(3, bundle: bundle, locale: language)
        #expect(!spokenNone.contains("0") && !spokenNone.contains("%"), "\(locale): \(spokenNone)")
        #expect(spokenOne.contains("1") && spokenMany.contains("3"), "\(locale): \(spokenOne), \(spokenMany)")
        if locale == "en" {
            #expect([none, one, many] == ["Filters", "Filters (1)", "Filters (3)"])
            #expect([spokenNone, spokenOne, spokenMany]
                    == ["No filter narrows the list", "1 filter narrows the list", "3 filters narrow the list"])
        }
    }
}
