import AppKit
import CroisquesseinRemote
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

/// S-166's seed: S-158's five items, S-81 to S-84 in the CLIENTS lane and B-26 in another.
private let workspaceState = Repository.fixture("state/workspace-158.json")
/// The seed with each `(old, new)` text replaced first.
private func workspace(_ edits: [(String, String)] = []) throws -> CroisquesseinSnapshot {
    var text = try String(contentsOf: workspaceState, encoding: .utf8)
    for (old, new) in edits {
        #expect(text.contains(old), "\(old)")
        text = text.replacingOccurrences(of: old, with: new)
    }
    return try CroisquesseinSnapshot.decode(from: Data(text.utf8))
}
/// A title long enough to need many lines in a card column.
private let longTitle = "Browse the Studio queue from a client in a narrow window at the largest type, keeping the "
    + "heading, the search, every card's whole title and the way back to the same card in view"
/// The seed with each item in its own lane, so the Board has five columns, and S-81's title long.
private func fiveLanes() throws -> CroisquesseinSnapshot {
    try workspace([
        ("\"title\": \"Browse the Studio queue from a client\"", "\"title\": \"\(longTitle)\""),
        ("\"id\": \"S-82\", \"title\": \"Review one item before it starts\", \"repository\": \"example/alpha\",\n"
            + "        \"class\": 2, \"version\": \"v1.4.0\", \"lane\": \"CLIENTS\"",
         "\"id\": \"S-82\", \"title\": \"Review one item before it starts\", \"repository\": \"example/alpha\",\n"
            + "        \"class\": 2, \"version\": \"v1.4.0\", \"lane\": \"REMOTE-MAC\""),
        ("\"id\": \"S-83\", \"title\": \"Reopen a confirmed result after the reply is lost\", \"repository\": \"example/alpha\",\n"
            + "        \"class\": 2, \"version\": \"v1.4.0\", \"lane\": \"CLIENTS\"",
         "\"id\": \"S-83\", \"title\": \"Reopen a confirmed result after the reply is lost\", \"repository\": \"example/alpha\",\n"
            + "        \"class\": 2, \"version\": \"v1.4.0\", \"lane\": \"REMOTE-IPAD\""),
        ("\"id\": \"S-84\", \"title\": \"Name an item its source gives no revision\", \"repository\": \"example/alpha\",\n"
            + "        \"class\": 2, \"version\": \"v1.4.0\", \"lane\": \"CLIENTS\"",
         "\"id\": \"S-84\", \"title\": \"Name an item its source gives no revision\", \"repository\": \"example/alpha\",\n"
            + "        \"class\": 2, \"version\": \"v1.4.0\", \"lane\": \"SHELL\""),
    ])
}
/// The seed's Board cut to its first `count` items.
private func board(_ snapshot: CroisquesseinSnapshot, count: Int) -> RemoteBoardState {
    let full = Workspace158.reads(snapshot).board
    return RemoteBoardState(host: full.host, rows: Array(full.rows.prefix(count)), now: fixtureNow, configured: true,
                            readAt: fixtureNow, failedAt: nil)
}
private func remoteLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}
/// What a view's controls last set, as the test reads it; the view's own state starts from it.
@MainActor private final class Holder<Value> {
    var value: Value
    init(_ value: Value) { self.value = value }
}
/// A scene's state for the search, layout and review, as the remote scenes hold it, mirrored to the test.
private struct Harness<Content: View>: View {
    @State var query: String
    @State var layout: RemoteBoardLayout
    @State var selected: String?
    let mirror: @MainActor (String, RemoteBoardLayout, String?) -> Void
    let content: (Binding<String>, Binding<RemoteBoardLayout>, Binding<String?>) -> Content

    var body: some View {
        content($query, $layout, $selected)
            .onChange(of: query) { mirror(query, layout, selected) }
            .onChange(of: layout) { mirror(query, layout, selected) }
            .onChange(of: selected) { mirror(query, layout, selected) }
    }
}
/// `view` in a real AppKit window of `size`, laid out and drawn as the app draws it.
@MainActor private func host<V: View>(_ view: V, size: CGSize) -> (window: NSWindow, view: NSHostingView<V>) {
    let host = NSHostingView(rootView: view)
    let shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
                         defer: false)
    shell.isReleasedWhenClosed = false
    shell.contentView = host
    shell.setContentSize(size)
    // A window that is not ordered in takes no clicks; it need not be key or in an active app.
    shell.orderFront(nil)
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
/// Clicks the middle of the part the probe names, in the real view tree, as a person would.
@MainActor private func click(_ name: String, _ probe: LayoutProbe, _ shell: NSWindow, _ view: NSView) throws {
    #expect(probe.shown.contains(name), "\(name) is not drawn")
    let frame = try #require(probe.frames[name], "\(name)")
    let point = NSPoint(x: frame.midX, y: view.bounds.height - frame.midY)
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        shell.sendEvent(try #require(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: shell.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
    }
    settle(shell, view)
}
@MainActor private func scrollViews(_ view: NSView) -> [NSScrollView] {
    ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
}
/// The queue's scroll view: the vertical one drawn at `frame`'s left edge and width.
@MainActor private func queueScroller(_ frame: CGRect, in view: NSView) -> NSScrollView? {
    scrollViews(view).first { abs($0.convert($0.bounds, to: view).minX - frame.minX) < 1
        && abs($0.convert($0.bounds, to: view).width - frame.width) < 1 }
}
/// The part of the scroll view drawn at `frame` that shows its content, without its scroll bars.
@MainActor private func visibleSize(of frame: CGRect, in view: NSView) -> CGSize? {
    queueScroller(frame, in: view)?.contentView.bounds.size
}
/// How far the queue at `frame` is scrolled.
@MainActor private func offset(of frame: CGRect, in view: NSView) -> CGFloat? {
    queueScroller(frame, in: view)?.contentView.bounds.minY
}
/// Where the queue at `frame` is scrolled and how tall AppKit holds its content, for a failure message.
@MainActor private func scrollState(of frame: CGRect, in view: NSView) -> String {
    guard let scroller = queueScroller(frame, in: view) else { return "no queue scroll view" }
    let clip = scroller.contentView.bounds, document = scroller.documentView?.frame.height ?? 0
    return "scrolled to \(clip.minY) of \(document - clip.height) (document \(document) by \(clip.width))"
}
@MainActor private func visibleWidth(of frame: CGRect, in view: NSView) -> CGFloat? {
    visibleSize(of: frame, in: view)?.width
}
/// Scrolls the tallest vertical scroll view to its end, as a person reaching the last card would.
@MainActor private func scrollToEnd(_ shell: NSWindow, _ view: NSView) {
    guard let scroller = scrollViews(view).max(by: {
        ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0)
    }), let document = scroller.documentView else { return }
    let end = max(0, document.frame.height - scroller.contentView.bounds.height)
    scroller.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? end : 0))
    scroller.reflectScrolledClipView(scroller.contentView)
    settle(shell, view)
}
private let fixtureNow = Date(timeIntervalSince1970: 1_797_177_600)
/// The Mac's narrowest remote window: its 173-point sidebar beside the 860-point panel.
private let narrowest = CGSize(width: 1033, height: 562)

@MainActor @Suite struct Polish166Tests {
    private func scene(_ snapshot: CroisquesseinSnapshot) async throws -> RemoteMode {
        let studio = Fixed(Workspace158.reads(snapshot))
        let mode = RemoteMode(storage: MemoryStorage(), client: studio, reader: studio,
                              pause: { throw CancellationError() })
        await mode.connect(code: try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: 7482),
                                                pin: Data(repeating: 1, count: 32), client: UUID(),
                                                secret: Data(repeating: 2, count: 32)).code())
        await mode.refresh()
        return mode
    }

    private func pad(_ board: RemoteBoardState, query: Holder<String>, layout: Holder<RemoteBoardLayout>,
                     selected: Holder<String?>, type: DynamicTypeSize, probe: LayoutProbe) -> some View {
        Harness(query: query.value, layout: layout.value, selected: selected.value, mirror: {
            query.value = $0; layout.value = $1; selected.value = $2
        }) { text, shown, choice in
            PadQueue(board: board, updated: fixtureNow, stale: false, selected: choice,
                     dispatch: { Workspace158.control($0, .review) }, query: text, layout: shown,
                     changeHost: {}, refresh: {})
        }
        .environment(\.dynamicTypeSize, type)
        .environment(\.layoutProbe, probe)
    }

    // MARK: The Mac's narrowest remote window

    /// Five columns no longer run off the Board's edge: they wrap whole, two to a row, beside the
    /// review, and the list keeps one column. Host, freshness and a one-line scope stay above them.
    @Test(arguments: [RemoteBoardLayout.cards, .list], [562.0, 1400.0])
    func fiveColumnsReflowWholeUnderTheHostInTheNarrowestWindow(_ layout: RemoteBoardLayout, height: Double) async throws {
        let mode = try await scene(try fiveLanes())
        let model = RemoteBoardPresentation(try #require(mode.board), selected: nil, query: "")
        #expect(model.columns.count == 5)
        let probe = LayoutProbe()
        let size = CGSize(width: narrowest.width, height: height)
        let (shell, hosted) = host(RemoteScene(model: mode).environment(\.layoutProbe, probe), size: size)
        defer { shell.close() }
        if layout == .list { try click("board.layout.list", probe, shell, hosted) }
        let frames = probe.frames
        let bar = try #require(frames["board.bar"]), content = try #require(frames["board.content"])
        let shown = try #require(visibleWidth(of: content, in: hosted))
        // Host and freshness head the window, on screen, above the Board's bar.
        for name in ["remote.host", "remote.freshness", "client.scope"] {
            let part = try #require(frames[name], "\(name)")
            #expect(part.minY >= 0 && part.maxY <= bar.minY, "\(name) \(part) above \(bar)")
        }
        // The scope takes one line, so the Board starts in the top half of the narrowest window.
        #expect(try #require(frames["client.scope"]).height < 24)
        #expect(bar.maxY < 562 / 2, "\(bar)")
        let prefix = layout == .cards ? "card." : "row."
        let items = model.matches.map(\.id).filter { probe.shown.contains(prefix + $0) }.compactMap { frames[prefix + $0] }
        #expect(items.count >= (height < 600 ? 1 : 5), "\(layout) \(height): \(items)")
        #expect(items.contains { $0.minY < 562 }, "a card above the fold")
        for item in items {
            // Whole: inside what the Board shows, none behind its edge or the review.
            #expect(item.minX >= content.minX + 19 && item.maxX <= content.minX + shown - 19,
                    "\(layout): \(item) in \(shown) of \(content)")
            for other in items where other != item { #expect(!item.intersects(other)) }
        }
        let edges = Set(items.map { Int($0.minX.rounded()) })
        #expect(edges.count == (layout == .cards && items.count > 1 ? 2 : 1), "\(layout): \(items)")
        // Every column is in the Board's one vertical scroll: nothing scrolls sideways.
        #expect(scrollViews(hosted).allSatisfy { ($0.documentView?.frame.width ?? 0) <= $0.contentView.bounds.width + 1 },
                "\(layout): a scroll view wider than it shows")
    }

    @Test func columnsWrapWholeInTheBoardsOrder() throws {
        let model = RemoteBoardPresentation(Workspace158.reads(try fiveLanes()).board, selected: nil, query: "")
        let columns = model.columns
        // The narrowest Board (518 points) holds two; a 1920-point window's holds five.
        #expect(RemoteBoardPanel.columnsPerRow(fitting: 518) == 2)
        #expect(RemoteBoardPanel.columnsPerRow(fitting: 1405) == 5)
        #expect(RemoteBoardPanel.columnsPerRow(fitting: 120) == 1, "at least one, however narrow")
        let rows = RemoteBoardPanel.columnRows(columns, fitting: 518)
        #expect(rows.map(\.count) == [2, 2, 1] && rows.flatMap { $0 } == columns)
        #expect(RemoteBoardPanel.columnRows(columns, fitting: 1405) == [columns])
        #expect(RemoteBoardPanel.columnRows([], fitting: 518).isEmpty)
    }

    /// A remote card shows its whole title; the local Board's card keeps its three lines.
    @Test func aRemoteCardShowsItsWholeLongTitle() throws {
        let row = try #require(Workspace158.reads(try fiveLanes()).board.rows.first { $0.id == "S-81" })
        func height(_ complete: Bool) -> CGFloat {
            let view = NSHostingView(rootView: ItemCard(card: row, emphasis: .none, complete: complete).frame(width: 220))
            return view.fittingSize.height
        }
        #expect(height(true) > height(false) + 20, "\(height(true)) vs \(height(false))")
        let probe = LayoutProbe()
        let model = RemoteBoardPresentation(Workspace158.reads(try fiveLanes()).board, selected: nil, query: "")
        let (shell, _) = host(VStack { RemoteCardColumns(model: model, selected: .constant(nil), width: 220) }
            .environment(\.layoutProbe, probe), size: CGSize(width: 1400, height: 900))
        defer { shell.close() }
        let card = try #require(probe.frames["card.S-81"])
        #expect(abs(card.height - height(true)) < 2, "\(card.height) vs \(height(true))")
    }

    /// The local mode at the next launch sits under the connection, above the narrowest window's fold.
    @Test func macSettingsShowTheLocalModeAboveTheFold() async throws {
        let mode = try await scene(try workspace())
        mode.destination = .settings
        let probe = LayoutProbe()
        let (shell, _) = host(RemoteScene(model: mode).environment(\.layoutProbe, probe), size: narrowest)
        defer { shell.close() }
        let choice = try #require(probe.frames["client.mode"])
        #expect(choice.minY > 0 && choice.maxY <= narrowest.height - 10, "\(choice)")
        // The scope there stays whole: Settings is where it is read in full.
        #expect(try #require(probe.frames["client.scope"]).height > 24)
    }

    // MARK: The iPad at accessibility type

    /// At the largest type, in narrow Split View or full landscape, the search sits under the
    /// Board's heading, the host keeps Change host clear of it, and the columns stack whole.
    @Test(arguments: [CGSize(width: 414, height: 834), CGSize(width: 1194, height: 834)], [0, 1, 5])
    func atAccessibilityTypeTheSearchSitsUnderTheHeadingAndCardsStackWhole(_ size: CGSize, count: Int) throws {
        let board = board(try fiveLanes(), count: count)
        let probe = LayoutProbe()
        let view = pad(board, query: Holder(""), layout: Holder(.cards), selected: Holder(nil), type: .accessibility5,
                       probe: probe)
        let (shell, hosted) = host(view, size: size)
        defer { shell.close() }
        // The queue's width without its scroll bar, which mouse-only Macs such as CI's always show.
        let shown = try #require(visibleWidth(of: CGRect(origin: .zero, size: size), in: hosted), "\(size)")
        let title = try #require(probe.frames["pad.title"]), search = try #require(probe.frames["pad.search"])
        #expect(search.minY >= title.maxY && search.height >= PadQueue.minimumTarget, "\(search) under \(title)")
        #expect(search.minX >= 0 && search.maxX <= shown, "\(search) in \(shown)")
        let hostLabel = try #require(probe.frames["pad.host"]), change = try #require(probe.frames["pad.changeHost"])
        #expect(!hostLabel.intersects(change) && change.height >= PadQueue.minimumTarget && change.maxX <= shown,
                "\(change) in \(shown)")
        let cards = board.rows.compactMap { probe.frames["card." + $0.id] }
        #expect(cards.count == board.rows.filter { probe.shown.contains("card." + $0.id) }.count)
        #expect(count == 0 ? cards.isEmpty : !cards.isEmpty, "\(count) \(size)")
        #expect(Set(cards.map { Int($0.minX.rounded()) }).count <= 1, "stacked: \(cards)")
        for card in cards {
            #expect(card.minX >= 13 && card.maxX <= shown - 13 && card.minY > search.maxY, "\(card) in \(shown)")
        }
        // At the default type the search stays in the navigation bar, not in the queue.
        let plain = LayoutProbe()
        let (other, _) = host(pad(board, query: Holder(""), layout: Holder(.cards), selected: Holder(nil),
                                  type: .large, probe: plain), size: size)
        defer { other.close() }
        #expect(!plain.shown.contains("pad.search") && plain.shown.contains("pad.title"))
    }

    /// A review at the largest type replaces the queue rather than covering its heading, and Back
    /// returns to the same card, with the search and layout kept, in either layout.
    @Test(arguments: [RemoteBoardLayout.cards, .list], [CGSize(width: 414, height: 420), CGSize(width: 1194, height: 420)])
    func atAccessibilityTypeAReviewReplacesTheQueueAndBackReturnsToTheCard(_ layout: RemoteBoardLayout,
                                                                         size: CGSize) throws {
        let board = board(try fiveLanes(), count: 5)
        let probe = LayoutProbe()
        let query = Holder(""), shown = Holder(layout), selected = Holder<String?>(nil)
        let view = pad(board, query: query, layout: shown, selected: selected, type: .accessibility5, probe: probe)
        let (shell, hosted) = host(view, size: size)
        defer { shell.close() }
        scrollToEnd(shell, hosted)
        // What the queue shows, without its scroll bars, which mouse-only Macs such as CI's always show.
        let queue = CGRect(origin: .zero, size: size)
        let visible = try #require(visibleSize(of: queue, in: hosted), "\(size)")
        let prefix = layout == .cards ? "card." : "row."
        // The lowest item wholly on screen once the queue has scrolled.
        let onScreen: [(String, CGRect)] = board.rows.compactMap { (row: RemoteBoardState.Row) -> (String, CGRect)? in
            guard probe.shown.contains(prefix + row.id), let frame = probe.frames[prefix + row.id],
                  frame.minY >= 0, frame.maxY <= visible.height, frame.maxX <= visible.width else { return nil }
            return (row.id, frame)
        }
        let last = try #require(onScreen.max { $0.1.minY < $1.1.minY }?.0)
        #expect(try #require(probe.frames["pad.title"]).maxY < 0, "the queue has scrolled past its heading")
        let before = scrollState(of: queue, in: hosted), place = offset(of: queue, in: hosted)
        try click(prefix + last, probe, shell, hosted)
        #expect(selected.value == last)
        hosted.rootView = view
        settle(shell, hosted)
        #expect(probe.shown.contains("review") && probe.shown.contains("review.back"))
        #expect(!probe.shown.contains("pad.title") && !probe.shown.contains("pad.search"),
                "the review stands alone, over no heading")
        try click("review.back", probe, shell, hosted)
        hosted.rootView = view
        settle(shell, hosted)
        #expect(selected.value == nil && shown.value == layout && query.value.isEmpty)
        let card = try #require(probe.frames[prefix + last])
        let back = try #require(visibleSize(of: queue, in: hosted), "\(size)")
        let after = scrollState(of: queue, in: hosted)
        #expect(probe.shown.contains(prefix + last) && card.minY >= 0 && card.maxY <= back.height
                    && card.maxX <= back.width,
                "back at \(last): \(card) in \(back) of \(size), \(after); before the review \(before)")
        #expect(offset(of: queue, in: hosted) == place, "Back keeps the queue's place: \(after), was \(before)")
    }

    @Test func aSearchTypedUnderTheHeadingNarrowsAndClearsAtLargeType() throws {
        let board = board(try fiveLanes(), count: 5)
        let probe = LayoutProbe()
        let query = Holder("REMOTE"), shown = Holder(RemoteBoardLayout.cards), selected = Holder<String?>(nil)
        let view = pad(board, query: query, layout: shown, selected: selected, type: .accessibility3, probe: probe)
        let (shell, hosted) = host(view, size: CGSize(width: 414, height: 2400))
        defer { shell.close() }
        #expect(probe.drawn == ["S-82", "S-83"], "\(probe.drawn)")
        let clear = try #require(probe.frames["review.search.clear"])
        #expect(clear.width >= PadQueue.minimumTarget && clear.height >= PadQueue.minimumTarget)
        try click("review.search.clear", probe, shell, hosted)
        #expect(query.value.isEmpty)
        hosted.rootView = view
        settle(shell, hosted)
        #expect(probe.drawn.count == 5)
    }

    @Test func theQueueCompactsAtNarrowWidthsAndAccessibilityTypeOnly() {
        #expect(PadQueue.compact(width: 599, typeSize: .large))
        #expect(!PadQueue.compact(width: 1194, typeSize: .xxxLarge))
        #expect(PadQueue.compact(width: 1194, typeSize: .accessibility1))
    }

    // MARK: Languages

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func theShortScopeReadsInEachLanguageAndTheWholeScopeIsSpoken(locale: String) throws {
        let bundle = try remoteLocalisation(locale)
        let language = Locale(identifier: locale)
        let permitted = RemoteDestination.allCases
        let short = ScopeNote.lines(permitted, short: true, bundle: bundle, locale: language)
        let full = ScopeNote.lines(permitted, short: false, bundle: bundle, locale: language)
        #expect(short[0] != ScopeNote.shortKey && !short[0].isEmpty, "\(locale)")
        #expect(short[0].count * 2 < full[0].count, "\(locale): \(short[0])")
        #expect(short[1] == full[1] && full == ClientText.scope(permitted, bundle: bundle, locale: language))
        let spoken = ScopeNote.spoken(permitted, bundle: bundle, locale: language)
        #expect(spoken.contains(full[0]) && spoken.contains(full[1]), "\(locale)")
        // How many views stay on the Studio, with zero, one and plural forms read apart.
        let kept = [0, 1, 6].map { ClientText.kept($0, bundle: bundle, locale: language) }
        #expect(Set(kept).count == 3 && kept[1].contains("1") && kept[2].contains("6"), "\(locale): \(kept)")
        // The clear button's spoken name and the search prompt.
        #expect(RemoteBoardText.text("polish.clients.search.clear", bundle: bundle) != "polish.clients.search.clear")
        #expect(ReviewText.text("review.search", bundle: bundle) != "review.search")
    }

    // MARK: Captures

    @Test func everyLargeTypeStateIsRegisteredAndDrawsApartInLightAndDark() throws {
        let state = try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-166.json")))
        #expect(Workspace158.reads(state).board.rows.count == 5)
        #expect(RemoteBoardPresentation(Workspace158.reads(state).board, selected: nil, query: "").columns.count == 5)
        let names = Set(ViewCatalog.entries.map(\.name))
        var drawn: [[UInt8]] = []
        for (name, size) in Polish166.captures {
            #expect(names.contains(name), "\(name)")
            for appearance in [CaptureAppearance.light, .dark] {
                let bitmap = try #require(Capture.render(view: name, snapshot: state, appearance: appearance, size: size),
                                          "\(name)")
                drawn.append(bitmap.pixels)
            }
        }
        #expect(drawn.count == Polish166.captures.count * 2)
        #expect(Set(drawn).count == drawn.count, "every state and appearance draws apart")
    }
}

/// A Studio that always answers with the same three reads.
private struct Fixed: StudioConnecting, StudioBoardReading, StudioSessionsReading, StudioAccountsReading {
    let read: (board: RemoteBoardState, sessions: RemoteSessionsState, accounts: RemoteAccountsState)
    init(_ read: (board: RemoteBoardState, sessions: RemoteSessionsState, accounts: RemoteAccountsState)) {
        self.read = read
    }
    func connect(_ enrollment: Enrollment) throws -> StudioIdentity { Workspace158.host }
    func board(_ enrollment: Enrollment) throws -> RemoteBoardState { read.board }
    func sessions(_ enrollment: Enrollment) throws -> RemoteSessionsState { read.sessions }
    func accounts(_ enrollment: Enrollment) throws -> RemoteAccountsState { read.accounts }
}
