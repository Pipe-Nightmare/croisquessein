import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI
/// S-186's seed: the S-185 workspace with Configuration's and Metrics' records added, so all ten
/// destinations have something to draw.
private let populatedState = Repository.fixture("state/polish-186.json")
private let emptyState = Repository.fixture("state/empty.json")
private let beta = "example/beta"
/// beta's B-25, closed with a saved result.
private let savedResult = "00000000-0000-4000-8000-000000001611"
private func snapshot(_ url: URL = populatedState) throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: url))
}
private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}
/// The page's width inside a window `width` points wide: the sidebar, its divider and the margins.
@MainActor private func page(_ width: CGFloat) -> CGFloat { width - MainWindow.sidebarWidth - 1 - 2 * PageLayout.margin }
/// Where a capture's page starts: right of the sidebar and its one-point divider.
@MainActor private var pageLeft: CGFloat { MainWindow.sidebarWidth + 1 }
/// Workspace memory kept in the test, so nothing reads or writes the app's defaults.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var saved: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { saved[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { saved[host] = memory }
}
/// The workspace header's foot in a capture: the toolbar strip, the header line and its separator.
private let headerFoot: CGFloat = 72
/// The first ink in `bitmap` below the workspace header and right of the sidebar, in points: the
/// leftmost column and the topmost row whose pixels differ from the page's ground. The band is
/// the title row's, so a card further down cannot answer for a missing title.
@MainActor private func firstInk(_ bitmap: CaptureBitmap) -> (x: CGFloat, y: CGFloat)? {
    let scale = Renderer.scale
    let ground = bitmap.rgba(x: Int((pageLeft + 4) * scale), y: Int((headerFoot + 4) * scale))
    func ink(_ x: Int, _ y: Int) -> Bool {
        let p = bitmap.rgba(x: x, y: y)
        return abs(p.r - ground.r) + abs(p.g - ground.g) + abs(p.b - ground.b) > 0.25
    }
    let top = Int((headerFoot + 2) * scale), bottom = Int((headerFoot + 70) * scale)
    let left = Int((pageLeft + 2) * scale), right = Int((pageLeft + 260) * scale)
    var minX: Int?, minY: Int?
    for y in top..<bottom {
        for x in left..<right where ink(x, y) {
            minX = min(minX ?? x, x)
            minY = min(minY ?? y, y)
        }
    }
    guard let minX, let minY else { return nil }
    return (CGFloat(minX) / scale, CGFloat(minY) / scale)
}
@MainActor @Suite struct Polish186Tests {
    // MARK: One page margin in every destination

    @Test func theCaptureFamilyNamesEveryDestinationInSidebarOrder() {
        let sidebar = ViewCatalog.sidebarSections.flatMap(\.entries).map(\.name)
        #expect(sidebar.count == 10)
        #expect(Polish186.destinations == sidebar)
        #expect(Polish186.entries.map(\.name) == sidebar.map { "polish-186-\($0)" })
        for name in Polish186.entries.map(\.name) { #expect(ViewCatalog.entry(named: name) != nil, "\(name)") }
    }

    @Test(arguments: [CaptureAppearance.light, .dark], [CGSize(width: 900, height: 450), CGSize(width: 1920, height: 1080)])
    func everyDestinationStartsItsTitleAtTheHeadersMarginAndHeight(appearance: CaptureAppearance, size: CGSize) throws {
        let state = try snapshot()
        var tops: [String: CGFloat] = [:]
        for name in Polish186.destinations {
            let bitmap = try #require(Capture.render(view: "polish-186-\(name)", snapshot: state, appearance: appearance, size: size))
            let ink = try #require(firstInk(bitmap), "\(name) draws no title below the header")
            // The title's first glyph sits on the header's 21-point margin, give or take its side bearing.
            #expect(ink.x >= pageLeft + PageLayout.margin && ink.x <= pageLeft + PageLayout.margin + 3,
                    "\(name) starts at \(ink.x - pageLeft) points, not \(PageLayout.margin)")
            tops[name] = ink.y
        }
        // Moving between destinations leaves the title where it was: within a point of Overview's.
        let overview = try #require(tops[Navigation.overview])
        for (name, top) in tops { #expect(abs(top - overview) <= 1.5, "\(name)'s title top \(top), Overview's \(overview)") }
    }

    @Test func settingsCarriesItsTitleInEveryLanguage() throws {
        for locale in ["en", "es", "de", "fr", "ja"] {
            let title = WorkspaceStrings.text("workspace.settings", bundle: try localisation(locale))
            #expect(!title.isEmpty && title != "workspace.settings", "\(locale)")
        }
        // The page draws it as other destinations do; without it the band under the header is empty.
        let bitmap = try #require(Capture.render(view: "polish-186-settings", snapshot: try snapshot(), appearance: .light))
        #expect(firstInk(bitmap) != nil)
    }

    @Test func aLongInboxKeepsItsTitleUnderTheHeaderInACapture() throws {
        // The populated Inbox is taller than 900 × 450; its capture cuts the foot, not the title.
        let bitmap = try #require(Capture.render(view: "polish-186-inbox", snapshot: try snapshot(), appearance: .light,
                                                 size: CGSize(width: 900, height: 450)))
        let ink = try #require(firstInk(bitmap))
        #expect(ink.y > headerFoot + 10 && ink.y < headerFoot + 50, "\(ink.y)")
    }

    @Test(arguments: [CaptureAppearance.light, .dark])
    func idleDestinationsDrawAtEverySizeWithNothingClaimedRunning(appearance: CaptureAppearance) throws {
        let empty = try snapshot(emptyState)
        for name in Polish186.destinations {
            for size in [CGSize(width: 900, height: 450), CGSize(width: 1920, height: 1080)] {
                let bitmap = try #require(Capture.render(view: "polish-186-\(name)", snapshot: empty, appearance: appearance, size: size))
                #expect(bitmap.width == Int(size.width * Renderer.scale) && bitmap.height == Int(size.height * Renderer.scale))
            }
        }
    }

    // MARK: Blocker to result and back, compact and wide

    @Test(arguments: [700, 900, 1280, 1920] as [CGFloat])
    func aJourneyFromABlockerToAResultReturnsToTheSameRowAtEveryWidth(window: CGFloat) throws {
        let state = try snapshot()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.show(Navigation.overview)
        // Overview's count of beta's items waiting on an item opens exactly those rows.
        OverviewModel.open(.list(project: beta, state: .waitingOnItem), in: navigation)
        #expect(navigation.view == Navigation.projects && navigation.project == beta && navigation.returnsToOverview)
        let rows = ProjectsListModel(snapshot: state, project: navigation.project, query: navigation.query).shown
        #expect(rows.map(\.id) == ["beta/S-20", "beta/B-26"])
        // The blocked row, then its prerequisite and that one's own, then a closed item's saved result.
        navigation.item = "beta/B-26"
        let wide = ProjectsView.inspectorSplit(for: page(window)) != nil
        #expect(wide == (window >= 900), "\(window) points: \(page(window)) for the page")
        let opened = ProjectsView.columns(width: page(window), selection: navigation.item, hasDetail: true, listedAt: nil)
        #expect(wide ? opened != .list && opened != .detail : opened == .detail)
        navigation.trace(to: "beta/S-20")
        navigation.trace(to: "beta/S-19")
        navigation.trace(result: savedResult)
        #expect(navigation.isTracing && navigation.item == Navigation.resultKey(savedResult))
        #expect(ResultDetailModel(snapshot: state, selection: navigation.item) != nil)
        // Nothing the list was showing moved underneath the trace.
        #expect(navigation.project == beta && navigation.query.filters.state == .waitingOnItem)
        if wide {
            // Wide: Back steps through each followed item to the blocked row, beside the list.
            navigation.back()
            #expect(navigation.item == "beta/S-19")
            navigation.back()
            navigation.back()
            #expect(navigation.item == "beta/B-26" && !navigation.isTracing)
        } else {
            // Compact: the detail stands in for the list, and Back to the list unwinds the whole trace.
            navigation.returnToList()
            #expect(navigation.item == "beta/B-26" && !navigation.isTracing)
            let listed = ProjectsView.columns(width: page(window), selection: navigation.item, hasDetail: true,
                                              listedAt: .some(navigation.item))
            #expect(listed == .list)
        }
        #expect(navigation.project == beta && navigation.query.filters.state == .waitingOnItem)
        #expect(ProjectsListModel(snapshot: state, project: navigation.project, query: navigation.query).shown.map(\.id) == rows.map(\.id))
        // And Back to Overview from the list the count opened.
        #expect(navigation.returnsToOverview)
        navigation.returnToOverview()
        #expect(navigation.view == Navigation.overview)
    }

    // MARK: The footer's next line beside the inspector (B-39)
    @Test(arguments: [CGSize(width: 900, height: 450), CGSize(width: 1100, height: 600), CGSize(width: 1920, height: 1080)])
    func theWholeNextLineShowsWithThePagerAndNoRowFallsBelowIt(size: CGSize) throws {
        let state = try snapshot(Repository.fixture("state/workspace-133.json"))
        let english = try localisation("en")
        let row = try #require(ProjectsListModel(snapshot: state, project: nil, query: WorkQuery()).shown.first)
        let line = WorkspaceStrings.next(row, project: "alpha", bundle: english, locale: Locale(identifier: "en"))
        #expect(line == "Next to dispatch: rank 1, B-41 in alpha")
        let entry = try #require(ViewCatalog.entry(named: "workspace-133"))
        let probe = LayoutProbe()
        let view = entry.makeView(state).environment(\.layoutProbe, probe).frame(width: size.width, height: size.height)
        let host = NSHostingView(rootView: view)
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
        let footer = try #require(probe.frames["footer"], "\(size)")
        let next = try #require(probe.frames["footer.next"], "\(size)")
        let pager = try #require(probe.frames["page.next"], "\(size)")
        // The whole line, as wrapped at the width it was given, fits the height it was given.
        let whole = NSHostingController(rootView: Label(line, systemImage: "arrow.forward.circle").typeStyle(.body))
            .sizeThatFits(in: CGSize(width: next.width, height: .greatestFiniteMagnitude))
        #expect(whole.height <= next.height + 1, "\(size): needs \(whole) in \(next.size)")
        // The line and the pager are both in the footer, and the footer is in the window.
        #expect(footer.contains(next.insetBy(dx: 1, dy: 1)) && footer.contains(pager.insetBy(dx: 1, dy: 1)),
                "\(size): footer \(footer), next \(next), pager \(pager)")
        #expect(footer.minY >= 0 && footer.maxY <= size.height + 1, "\(size): \(footer)")
        // No row of the page is drawn under the footer. Only rows drawn now count: a row a first
        // layout pass drew before the rows were measured keeps its last frame in the probe (S-192).
        let rows = probe.frames.filter {
            $0.key.hasPrefix("row.") && $0.key.split(separator: ".").count == 2 && probe.shown.contains($0.key)
        }
        #expect(!rows.isEmpty, "\(size)")
        for (name, frame) in rows {
            #expect(frame.maxY <= footer.minY + 1 && frame.minY >= 0, "\(size): \(name) \(frame) against footer \(footer)")
        }
    }
    @Test func aTallerFooterTakesItsRowsFromThePage() {
        let height = ProjectsView.footerHeight + ProjectsView.listInset + 3 * ProjectsView.rowPitch
        #expect(ProjectsView.pageSize(for: height) == 3)
        #expect(ProjectsView.pageSize(for: height, footer: 20) == 3)
        #expect(ProjectsView.pageSize(for: height, footer: ProjectsView.footerHeight + 30) == 2)
        #expect(ProjectsView.pageSize(for: 0, footer: 200) == 1)
    }
    // MARK: The iPad Board's counts at the largest type

    @Test(arguments: [DynamicTypeSize.large, .accessibility5])
    func theBoardsCountsStackAtLargestTypeAndShareALineOtherwise(type: DynamicTypeSize) throws {
        let seed = try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-166.json")))
        let board = Workspace158.reads(seed).board
        let probe = LayoutProbe()
        let view = PadQueue(board: board, updated: Date(timeIntervalSince1970: 1_797_177_600), stale: false,
                            selected: .constant(nil), dispatch: nil, query: .constant(""), layout: .constant(.cards),
                            changeHost: {}, refresh: {})
            .environment(\.dynamicTypeSize, type)
            .environment(\.layoutProbe, probe)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 744, height: 1133), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        for _ in 0..<5 {
            window.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let counts = probe.frames.filter { $0.key.hasPrefix("board.count.") }.values.sorted { $0.minY == $1.minY ? $0.minX < $1.minX : $0.minY < $1.minY }
        #expect(counts.count >= 2, "\(probe.frames.keys.sorted())")
        if type.isAccessibilitySize {
            // One count per line, each starting at the same edge, so none runs off the screen.
            #expect(Set(counts.map { $0.minX.rounded() }).count == 1, "\(counts)")
            #expect(zip(counts, counts.dropFirst()).allSatisfy { $0.maxY <= $1.minY + 0.5 }, "\(counts)")
        } else {
            #expect(Set(counts.map { $0.minY.rounded() }).count == 1, "\(counts)")
        }
    }
}
