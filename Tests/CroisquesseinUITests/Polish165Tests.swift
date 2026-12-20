import AppKit
import CroisquesseinRemote
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI
/// S-165's seed: S-158's five items, S-81 to S-84 in the CLIENTS lane and B-26 in another.
private let workspaceState = Repository.fixture("state/workspace-158.json")
/// The seed, with each `(old, new)` text replaced first.
private func workspace(_ edits: [(String, String)] = []) throws -> CroisquesseinSnapshot {
    var text = try String(contentsOf: workspaceState, encoding: .utf8)
    for (old, new) in edits {
        #expect(text.contains(old), "\(old)")
        text = text.replacingOccurrences(of: old, with: new)
    }
    return try CroisquesseinSnapshot.decode(from: Data(text.utf8))
}
/// The remote package's own tables, where both clients' Board strings live.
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
/// What each review's Dispatch was asked to send, by the row's own target.
@MainActor private final class Sent {
    var targets: [String?] = []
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
/// Clicks the middle of the part the probe names, in the real view tree, as a person would: the
/// window is ordered in to take the click, though the pointer never moves.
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
private let fixtureNow = Date(timeIntervalSince1970: 1_797_177_600)
/// The part of the scroll view drawn at `frame` that shows its content, without its scroll bars.
@MainActor private func visibleWidth(of frame: CGRect, in view: NSView) -> CGFloat? {
    func scrollers(_ view: NSView) -> [NSScrollView] {
        ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollers)
    }
    return scrollers(view).first { abs($0.convert($0.bounds, to: view).minX - frame.minX) < 1
        && abs($0.convert($0.bounds, to: view).width - frame.width) < 1 }?.contentView.bounds.width
}
/// The Mac's remote Board panel at its least width, as the narrowest remote window draws it.
private let macSize = CGSize(width: 860, height: 562)

@MainActor @Suite struct Polish165Tests {
    /// The Mac's panel over `board`, its search, layout and review held by the test.
    private func mac(_ board: RemoteBoardState, query: Holder<String>, layout: Holder<RemoteBoardLayout>,
                     selected: Holder<String?>, stale: Bool = false, probe: LayoutProbe? = nil,
                     control: @escaping @MainActor (RemoteBoardState.Row) -> DispatchControl) -> some View {
        Harness(query: query.value, layout: layout.value, selected: selected.value, mirror: {
            query.value = $0; layout.value = $1; selected.value = $2
        }) { text, shown, choice in
            RemoteBoardPanel(board: board, sessions: nil, updated: fixtureNow, stale: stale, chosen: .board,
                             permitted: RemoteDestination.allCases, selected: choice, review: control,
                             search: text, layoutChoice: shown, changeHost: {})
        }
        .environment(\.layoutProbe, probe)
    }

    private func pad(_ board: RemoteBoardState, query: Holder<String>, layout: Holder<RemoteBoardLayout>,
                     selected: Holder<String?>, probe: LayoutProbe? = nil,
                     control: @escaping @MainActor (RemoteBoardState.Row) -> DispatchControl) -> some View {
        Harness(query: query.value, layout: layout.value, selected: selected.value, mirror: {
            query.value = $0; layout.value = $1; selected.value = $2
        }) { text, shown, choice in
            PadQueue(board: board, updated: fixtureNow, stale: false, selected: choice, dispatch: control,
                     query: text, layout: shown, changeHost: {}, refresh: {})
        }
        .environment(\.layoutProbe, probe)
    }

    private func control(_ sent: Sent, enabled: Bool = true,
                         outcome: @escaping (String) -> BoardDispatch.Outcome? = { _ in nil })
        -> @MainActor (RemoteBoardState.Row) -> DispatchControl {
        { row in
            DispatchControl(enabled: enabled, dispatchable: row.status == .eligible && row.target != nil,
                            outcome: outcome(row.id)) { sent.targets.append(row.target) }
        }
    }

    // MARK: One search, either layout

    /// The probed items in reading order: by column, then down it.
    private func order(_ ids: [String], _ probe: LayoutProbe, prefix: String) -> [String] {
        ids.filter { probe.shown.contains(prefix + $0) }.sorted { left, right in
            let a = probe.frames[prefix + left] ?? .zero, b = probe.frames[prefix + right] ?? .zero
            return (a.minX.rounded(), a.minY) < (b.minX.rounded(), b.minY)
        }
    }

    @Test func oneQueryNarrowsTheSameFiveItemsAsCardsOrListOnBothClients() throws {
        let board = Workspace158.reads(try workspace()).board
        let ids = board.rows.map(\.id)
        #expect(ids == ["S-81", "S-82", "S-83", "S-84", "B-26"])
        let narrowed = ["S-81", "S-82", "S-83", "S-84"]
        for client in ["mac", "pad"] {
            for layout in RemoteBoardLayout.allCases {
                let query = Holder("client"), shown = Holder(layout), selected = Holder<String?>(nil)
                let probe = LayoutProbe()
                let view = {
                    client == "mac"
                        ? AnyView(self.mac(board, query: query, layout: shown, selected: selected, probe: probe,
                                           control: self.control(Sent())))
                        : AnyView(self.pad(board, query: query, layout: shown, selected: selected, probe: probe,
                                           control: self.control(Sent())))
                }
                // Tall enough that every card is in view.
                let (shell, hosted) = host(view(), size: CGSize(width: client == "mac" ? 860 : 1194, height: 1400))
                defer { shell.close() }
                let prefix = layout == .cards ? "card." : "row."
                // The same four, in the Board's order, each drawn once: no second list beside them.
                #expect(order(ids, probe, prefix: prefix) == narrowed, "\(client) \(layout)")
                #expect(probe.drawn == Set(narrowed) && narrowed.allSatisfy { probe.copies[$0] == 1 },
                        "\(client) \(layout): \(probe.copies)")
                #expect(probe.shown.contains("board.list") == (layout == .list), "\(client) \(layout)")
                // Clearing brings every item back in the Board's order.
                query.value = ""
                hosted.rootView = AnyView(view().id("cleared"))
                settle(shell, hosted)
                let restored = order(ids, probe, prefix: prefix)
                // The list is the Board's order; the cards keep it within each column.
                #expect(layout == .list ? restored == ids : restored.filter { $0 != "B-26" } == narrowed && restored.contains("B-26"),
                        "\(client) \(layout): \(restored)")
                #expect(ids.allSatisfy { probe.copies[$0] == 1 }, "\(client) \(layout): \(probe.copies)")
            }
        }
    }

    @Test func aSearchThatKeepsNothingHasOneWayBackOnBothClients() throws {
        let board = Workspace158.reads(try workspace()).board
        let model = RemoteBoardPresentation(board, selected: nil, query: "Z-99")
        #expect(model.searchMissed && model.matches.isEmpty)
        #expect(!RemoteBoardPresentation(board, selected: nil, query: "").searchMissed)
        #expect(!RemoteBoardPresentation(board, selected: nil, query: "   ").searchMissed)
        // An empty Board says it is empty, not that a search missed.
        let empty = RemoteBoardState(host: board.host, rows: [], now: fixtureNow, configured: true, readAt: fixtureNow,
                                     failedAt: nil)
        #expect(!RemoteBoardPresentation(empty, selected: nil, query: "Z-99").searchMissed)
        for client in ["mac", "pad"] {
            for layout in RemoteBoardLayout.allCases {
                let query = Holder("Z-99"), shown = Holder(layout), selected = Holder<String?>(nil)
                let probe = LayoutProbe()
                let view = client == "mac"
                    ? AnyView(mac(board, query: query, layout: shown, selected: selected, probe: probe, control: control(Sent())))
                    : AnyView(pad(board, query: query, layout: shown, selected: selected, probe: probe, control: control(Sent())))
                let (shell, hosted) = host(view, size: client == "mac" ? macSize : CGSize(width: 1194, height: 834))
                defer { shell.close() }
                #expect(probe.drawn.isEmpty && probe.shown.contains("search.none"), "\(client) \(layout)")
                try click("search.clear", probe, shell, hosted)
                #expect(query.value.isEmpty && shown.value == layout, "\(client) \(layout)")
                hosted.rootView = view
                settle(shell, hosted)
                #expect(!probe.shown.contains("search.none") && !probe.drawn.isEmpty, "\(client) \(layout)")
            }
        }
    }

    @Test func twoProjectsWithOneNumberBothMatchAndEachReviewSendsItsOwnTarget() throws {
        // Two repositories each hold a B-26; the Studio keys them apart and shows neither path.
        let snapshot = try workspace([
            ("\"id\": \"B-26\"", "\"id\": \"beta/B-26\", \"displayID\": \"B-26\""),
            ("\"id\": \"S-84\"", "\"id\": \"alpha/B-26\", \"displayID\": \"B-26\""),
            ("\"skill\": \"do-slice\" }", "\"skill\": \"do-slice\", \"sourceRevision\": \"a026a0c2b7d4e816f0a1b2c3d4e5f60718293a4b\" }"),
        ])
        let board = Workspace158.reads(snapshot).board
        let twins = board.rows.filter { !["S-81", "S-82", "S-83"].contains($0.id) }
        #expect(twins.count == 2 && Set(twins.map(\.id)).count == 2 && Set(twins.compactMap(\.target)).count == 2)
        // The Studio labels them by their project number, the repeat counted (B-33), so one search
        // for that number keeps both, each still its own item with its own target.
        #expect(twins.map(\.id) == ["B-26", "B-26 (2)"])
        let query = "B-26"
        let found = RemoteBoardPresentation(board, selected: nil, query: query).matches
        #expect(found.map(\.id) == twins.map(\.id), "\(board.rows.map(\.id))")
        for client in ["mac", "pad"] {
            for layout in RemoteBoardLayout.allCases {
                let sent = Sent()
                let search = Holder(query), shown = Holder(layout), selected = Holder<String?>(nil)
                let probe = LayoutProbe()
                let view = client == "mac"
                    ? AnyView(mac(board, query: search, layout: shown, selected: selected, probe: probe, control: control(sent)))
                    : AnyView(pad(board, query: search, layout: shown, selected: selected, probe: probe, control: control(sent)))
                let (shell, hosted) = host(view, size: client == "mac" ? macSize : CGSize(width: 1194, height: 834))
                defer { shell.close() }
                for (index, row) in found.enumerated() {
                    // Choosing the item opens its own review; only its confirmation sends, its own reference.
                    try click((layout == .cards ? "card." : "row.") + row.id, probe, shell, hosted)
                    #expect(selected.value == row.id, "\(client) \(layout)")
                    hosted.rootView = view
                    settle(shell, hosted)
                    #expect(probe.shown.contains("review") && sent.targets.count == index, "choosing sends nothing")
                    try click("dispatch.\(row.id)", probe, shell, hosted)
                    #expect(sent.targets.last == row.target, "\(client) \(layout): \(row.id)")
                    try click("review.back", probe, shell, hosted)
                    #expect(selected.value == nil && search.value == query)
                    hosted.rootView = view
                    settle(shell, hosted)
                }
                #expect(sent.targets == found.map(\.target), "\(client) \(layout)")
            }
        }
    }

    // MARK: One review, safe explanations

    @Test func aCardOrRowOpensItsOwnReviewAndUnsafeOffersExplainWithoutAStart() throws {
        let board = Workspace158.reads(try workspace()).board
        let english = try remoteLocalisation("en")
        // S-82 is eligible with a target; S-83 waits on S-81; S-84's source gives no revision.
        let cases: [(String, Bool, BoardDispatch.Outcome?)] = [
            ("S-82", true, nil), ("S-83", false, nil), ("S-84", false, nil), ("S-82", true, .refused(.alreadyStarted)),
        ]
        for layout in RemoteBoardLayout.allCases {
            for (id, stale, outcome) in cases {
                let sent = Sent()
                let query = Holder("client"), shown = Holder(layout), selected = Holder<String?>(nil)
                let probe = LayoutProbe()
                let make = control(sent, enabled: !stale, outcome: { $0 == id ? outcome : nil })
                let view = mac(board, query: query, layout: shown, selected: selected, stale: stale, probe: probe,
                               control: make)
                // Tall enough that S-84's card is in view without scrolling.
                let (shell, hosted) = host(view, size: CGSize(width: macSize.width, height: 900))
                defer { shell.close() }
                #expect(probe.shown.contains("review.choose") && !probe.shown.contains("review"))
                try click((layout == .cards ? "card." : "row.") + id, probe, shell, hosted)
                #expect(selected.value == id)
                hosted.rootView = view
                settle(shell, hosted)
                #expect(probe.shown.contains("review") && !probe.shown.contains("review.choose"))
                #expect(probe.shown.contains("remote.freshness"))
                let row = try #require(board.rows.first { $0.id == id })
                let review = RemoteReview(row: row, host: board.host.name, control: make(row), bundle: english,
                                          locale: Locale(identifier: "en"))
                #expect(review.control?.canTap == false, "\(id) stale \(stale): no start")
                // The host's own reason stays: offline, waiting on S-81, no target, or the refusal.
                let reason = review.readiness ?? review.control?.noteText(bundle: english)
                #expect(!(reason ?? "").isEmpty, "\(id)")
                if id == "S-83" { #expect(review.waits?.contains("S-81") == true) }
                if id == "S-84" { #expect(review.readiness == ReviewText.text("review.noTarget", bundle: english)) }
                if outcome != nil {
                    #expect(review.control?.noteText(bundle: english) == RemoteText.reasonAlreadyStarted.text(english))
                }
                // Whatever Dispatch is drawn stays off: a click on it sends nothing.
                if probe.shown.contains("dispatch.\(id)") { try click("dispatch.\(id)", probe, shell, hosted) }
                #expect(sent.targets.isEmpty, "\(id) stale \(stale) \(layout)")
            }
        }
    }

    // MARK: Switching views keeps the place

    @Test func switchingLayoutKeepsQuerySelectionHostAndFreshnessWithOneReview() throws {
        let board = Workspace158.reads(try workspace()).board
        for client in ["mac", "pad"] {
            let query = Holder("client"), shown = Holder(RemoteBoardLayout.cards), selected = Holder<String?>("S-82")
            let probe = LayoutProbe()
            let view = client == "mac"
                ? AnyView(mac(board, query: query, layout: shown, selected: selected, stale: true, probe: probe,
                              control: control(Sent(), enabled: false)))
                : AnyView(pad(board, query: query, layout: shown, selected: selected, probe: probe, control: control(Sent())))
            let (shell, hosted) = host(view, size: client == "mac" ? macSize : CGSize(width: 1194, height: 834))
            defer { shell.close() }
            for next in [RemoteBoardLayout.list, .cards, .list] {
                try click("board.layout." + next.rawValue, probe, shell, hosted)
                #expect(shown.value == next, "\(client)")
                hosted.rootView = view
                settle(shell, hosted)
                #expect(query.value == "client" && selected.value == "S-82", "\(client) \(next)")
                #expect(probe.shown.contains("review"), "\(client) \(next): the review stays open")
                #expect(probe.copies["S-82", default: 0] == 1, "\(client) \(next): one list at a time")
                #expect(probe.shown.contains("board.list") == (next == .list), "\(client) \(next) \(probe.shown.sorted()) \(probe.drawn)")
                #expect(probe.shown.contains(next == .list ? "row.S-82" : "card.S-82"))
                if client == "mac" {
                    #expect(probe.shown.contains("remote.freshness"), "the stale mark stays")
                }
            }
        }
    }

    @Test func theSearchFollowsOneHostAndSurvivesItsReconnect() {
        let studio = UUID(), mini = UUID()
        var search = BoardSearch()
        search.follow(nil)
        search.query = "client"
        search.follow(studio)
        #expect(search.query == "client", "the first host keeps what was typed before it answered")
        search.follow(nil)
        search.follow(studio)
        #expect(search.query == "client", "a dropped link and a reconnect to the same host keep it")
        search.follow(mini)
        #expect(search.query.isEmpty, "another host's Board starts unsearched")
        search.query = "B-26"
        search.follow(mini)
        #expect(search.query == "B-26")
        #expect(BoardSearch(query: "x") == BoardSearch(query: "x"))
    }

    @Test func theRemoteSceneKeepsItsSearchLayoutAndReviewAcrossDestinations() async throws {
        // The Mac's own window: the search and layout live with the scene, so Sessions and back keep both.
        let read = Workspace158.reads(try workspace())
        let studio = Fixed(read)
        let mode = RemoteMode(storage: MemoryStorage(), client: studio, reader: studio,
                              pause: { throw CancellationError() })
        await mode.connect(code: try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: 7482),
                                                pin: Data(repeating: 1, count: 32), client: UUID(),
                                                secret: Data(repeating: 2, count: 32)).code())
        await mode.refresh()
        #expect(mode.board?.rows.count == 5)
        let probe = LayoutProbe()
        let (shell, hosted) = host(RemoteScene(model: mode, query: "b-26").environment(\.layoutProbe, probe),
                                   size: CGSize(width: 1033, height: 562))
        defer { shell.close() }
        #expect(probe.drawn == ["B-26"], "\(probe.drawn)")
        try click("board.layout.list", probe, shell, hosted)
        try click("row.B-26", probe, shell, hosted)
        #expect(mode.selectedItem == "B-26" && probe.shown.contains("review"))
        try click("client.sessions", probe, shell, hosted)
        #expect(mode.shown == .sessions && !probe.shown.contains("review"))
        try click("client.projects", probe, shell, hosted)
        #expect(mode.shown == .projects && mode.selectedItem == "B-26")
        #expect(probe.shown.contains("board.list") && probe.shown.contains("review"))
        #expect(probe.drawn == ["B-26"], "the search came back with the Board: \(probe.drawn)")
        try click("review.search.clear", probe, shell, hosted)
        #expect(probe.drawn.count == 5 && mode.selectedItem == "B-26")
    }

    // MARK: Whitespace and alignment

    /// Measured against what the scroll views show, so it holds for a trackpad's overlay scroll bars
    /// and for the always-shown bars of a Mac with a mouse (CI's runners), which narrow the Board and
    /// widen the review by their track.
    @Test(arguments: [CGSize(width: 860, height: 562), CGSize(width: 1746, height: 1080)])
    func theBoardBarCardsAndReviewKeepClearOfEachOther(_ size: CGSize) throws {
        let board = Workspace158.reads(try workspace()).board
        for layout in RemoteBoardLayout.allCases {
            let probe = LayoutProbe()
            let view = mac(board, query: Holder(""), layout: Holder(layout), selected: Holder<String?>("S-82"),
                           probe: probe, control: control(Sent()))
            let (shell, hosted) = host(view.frame(width: size.width, height: size.height), size: size)
            defer { shell.close() }
            let frames = probe.frames
            let bar = try #require(frames["board.bar"]), content = try #require(frames["board.content"])
            let review = try #require(frames["board.review"]), column = try #require(frames["review.column"])
            // What the Board's scroll view shows, its own scroll bar's track taken out.
            let shown = try #require(visibleWidth(of: content, in: hosted), "\(size) \(layout)")
            let search = try #require(frames["board.search"]), count = try #require(frames["board.count"])
            let switcher = try #require(frames["board.layout"])
            // The bar sits above the Board and the review, its parts on one line without touching.
            #expect(bar.maxY <= content.minY + 1 && bar.maxY <= review.minY + 1, "\(size) \(layout)")
            #expect(search.maxX < count.minX && count.maxX < switcher.minX, "\(size) \(layout)")
            #expect(abs(search.midY - switcher.midY) < 2, "\(size) \(layout): one baseline")
            #expect(switcher.maxX <= review.maxX - 19 && switcher.maxX >= review.maxX - 21,
                    "\(size) \(layout): the switch ends at the review's inset")
            // The review keeps its width at the trailing edge, any scroll bar beside it; the Board takes the rest.
            #expect(abs(column.width - (RemoteBoardPanel.reviewWidth + 40)) < 1 && abs(column.minX - review.minX) < 1,
                    "\(size) \(layout): \(column) in \(review)")
            #expect(abs(review.maxX - size.width) < 1, "\(size) \(layout): \(review)")
            #expect(content.maxX <= review.minX, "\(size) \(layout)")
            // Every item drawn sits inside the Board, clear of the review, none over another.
            let names = board.rows.map { (layout == .cards ? "card." : "row.") + $0.id }.filter { probe.shown.contains($0) }
            let items = names.compactMap { frames[$0] }
            // The narrowest window shows at least three items above the fold; a large one, all five.
            #expect(items.count >= (size.height < 600 ? 3 : 5), "\(size) \(layout): \(names)")
            for item in items {
                #expect(item.minX >= content.minX + 19 && item.maxX <= content.minX + shown - 19,
                        "\(size) \(layout): \(item) in \(shown) of \(content)")
                for other in items where other != item { #expect(!item.intersects(other)) }
            }
            if layout == .list {
                // One column of rows, aligned on one leading edge, no wider than a readable line.
                #expect(Set(items.map { Int($0.minX.rounded()) }).count == 1)
                #expect(items.allSatisfy { $0.width <= 821 })
            } else {
                // Two columns beside the review even in the narrowest window, one width, the widest
                // that fits; a large window draws them at their widest.
                #expect(Set(items.map { Int($0.width.rounded()) }).count == 1, "\(size): \(items)")
                #expect(items.allSatisfy { $0.width <= RemoteBoardPanel.cardWidth + 0.5
                    && $0.width >= RemoteBoardPanel.narrowestCard - 0.5 }, "\(size): \(items)")
                if size.width > 1200 { #expect(items.allSatisfy { abs($0.width - RemoteBoardPanel.cardWidth) < 1 }) }
                #expect(Set(items.map { Int($0.minX.rounded()) }).count == 2, "\(size): \(items)")
            }
        }
    }

    // MARK: Languages

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everySearchAndLayoutLabelReadsInEachLanguageWithItsCounts(locale: String) throws {
        let remote = try remoteLocalisation(locale)
        let language = Locale(identifier: locale)
        for key in RemoteBoardText.keys {
            let value = RemoteBoardText.text(key, bundle: remote)
            #expect(value != key && !value.isEmpty, "\(locale): \(key)")
        }
        // Cards and List, the switch's spoken name and the hint read apart.
        let words = RemoteBoardLayout.allCases.map { $0.title(bundle: remote) }
            + ["polish.clients.layout", "polish.clients.row.hint", "polish.clients.search.clear", "polish.clients.choose"]
                .map { RemoteBoardText.text($0, bundle: remote) }
        #expect(Set(words).count == words.count, "\(locale): \(words)")
        // The miss names what was asked, without the format's marker.
        let none = RemoteBoardText.none("  Z-99 ", bundle: remote)
        #expect(none.contains("Z-99") && !none.contains("%@") && !none.contains("  Z-99"), "\(locale): \(none)")
        // Zero, one and many items read apart, the zero form without a numeral.
        let all = [0, 1, 5].map { RemoteBoardText.all($0, bundle: remote, locale: language) }
        #expect(Set(all).count == 3 && !all[0].contains("0") && all[1].contains("1") && all[2].contains("5"),
                "\(locale): \(all)")
        let matches = [0, 1, 4].map { ReviewText.matches($0, bundle: remote, locale: language) }
        #expect(Set(matches).count == 3 && matches[1].contains("1") && matches[2].contains("4"), "\(locale): \(matches)")
        for line in all + matches { #expect(!line.contains("%lld") && !line.contains("%#@"), "\(locale): \(line)") }
    }

    // MARK: Captures

    @Test func everySearchStateIsRegisteredAndDrawsApartInLightAndDark() throws {
        let state = try workspace()
        let names = Set(ViewCatalog.entries.map(\.name))
        var drawn: [[UInt8]] = []
        for (name, size) in Polish165.captures {
            #expect(names.contains(name), "\(name)")
            for appearance in [CaptureAppearance.light, .dark] {
                let bitmap = try #require(Capture.render(view: name, snapshot: state, appearance: appearance, size: size),
                                          "\(name)")
                drawn.append(bitmap.pixels)
            }
        }
        #expect(drawn.count == Polish165.captures.count * 2)
        #expect(Set(drawn).count == drawn.count, "every state and appearance draws apart")
        #expect(Polish165.layout(.cards) == .cards && Polish165.layout(.list) == .list)
        #expect(Polish165.search(.none) == "Z-99" && Polish165.search(.cards) == Polish165.query)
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
