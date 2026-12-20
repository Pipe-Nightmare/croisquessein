import CroisquesseinKit
import CroisquesseinRemote
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

@Suite @MainActor struct RemoteModeTests {
    @Test func onlyLocalModeBuildsTheXPCClient() {
        var launches = 0
        func launch() -> XPCServiceConnector {
            launches += 1
            return XPCServiceConnector(machServiceName: "fixture")
        }
        #expect(MacMode.local(remote: true, launch: launch) == nil)
        #expect(launches == 0)
        #expect(MacMode.local(remote: false, launch: launch)?.machServiceName == "fixture")
        #expect(launches == 1)
    }

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func localizedConnectionAndAccessibility(_ language: String) throws {
        let path = try #require(BoardStrings.resources.path(forResource: language, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        for key in RemoteText.allCases {
            let text = key.text(bundle)
            #expect(!text.isEmpty && !text.hasPrefix("remote."))
        }
    }

    @Test func capturesDistinguishConnectionFromRefusal() throws {
        let connected = try #require(Capture.render(view: "remote-connected", snapshot: .empty, appearance: .dark))
        let refused = try #require(Capture.render(view: "remote-refused", snapshot: .empty, appearance: .dark))
        #expect(connected.pixels != refused.pixels)
    }

    private struct Client: StudioConnecting {
        var failure: RemoteFailure?
        func connect(_ enrollment: Enrollment) throws -> StudioIdentity {
            if let failure { throw failure }
            return StudioIdentity(version: 1, name: "Studio")
        }
    }

    @Test func remembersOnlyAuthenticatedSetupAndClearsRejectedIdentity() async throws {
        let storage = MemoryStorage()
        let mode = RemoteMode(storage: storage, client: Client())
        await mode.connect(code: "")
        #expect(mode.status == .idle)
        let code = try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: 7482),
                                  pin: Data(repeating: 1, count: 32), client: UUID(),
                                  secret: Data(repeating: 2, count: 32)).code()
        await mode.connect(code: code)
        #expect(mode.status == .connected && mode.host == "Studio" && mode.updated != nil)
        let saved = storage.read()
        #expect(saved != nil)
        await mode.connect(code: "invalid")
        #expect(mode.status == .refused && mode.host == nil && mode.updated == nil)
        #expect(saved == storage.read())
        for (error, text) in [(RemoteFailure.incompatible, RemoteText.incompatible), (.refused, .refused),
                              (.untrusted, .untrusted), (.invalidAddress, .invalidAddress),
                              (.unavailable, .unavailable), (.storage, .storage)] {
            let retry = RemoteMode(storage: storage, client: Client(failure: error))
            await retry.connect(code: "")
            #expect(retry.status == text && retry.host == nil && retry.updated == nil)
        }
    }

    // MARK: - S-126: Dispatch on the Mac's remote panel

    /// A remote Studio that records what it is asked to start.
    private actor Studio: StudioConnecting, StudioBoardReading, StudioSessionsReading, StudioActing {
        let board: RemoteBoardState
        private(set) var sent: [RemoteActionRequest] = []
        init(board: RemoteBoardState) { self.board = board }
        func connect(_ enrollment: Enrollment) -> StudioIdentity { board.host }
        func board(_ enrollment: Enrollment) -> RemoteBoardState { board }
        func sessions(_ enrollment: Enrollment) -> RemoteSessionsState {
            .init(host: board.host, rows: [], now: board.now)
        }
        func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) -> RemoteActionReceipt {
            sent.append(request)
            return RemoteActionReceipt(host: board.host, request: request.id, result: .refused,
                                       dispatch: .init(reason: .noAccount))
        }
    }

    @Test func theRemoteMacsDispatchGoesToTheStudioAndStartsNoLocalAgent() async throws {
        let fixture = DispatchFixture(outcome: nil)
        let studio = Studio(board: fixture.board)
        let mode = RemoteMode(storage: MemoryStorage(), client: studio, reader: studio,
                              pause: { throw CancellationError() })
        await mode.connect(code: try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: 7482),
                                                pin: Data(repeating: 1, count: 32), client: UUID(),
                                                secret: Data(repeating: 2, count: 32)).code())
        await mode.refresh()
        // The panel lists the eligible cards with a target, in the Board's order.
        #expect(mode.dispatchEntries.map(\.id) == ["S-201", "S-203"])
        var launches = 0
        #expect(MacMode.local(remote: true) { launches += 1 } == nil)
        let card = try #require(mode.board?.rows.first)
        await mode.dispatch(card)
        // One typed request crossed to the Studio; nothing local was launched to start it.
        #expect(await studio.sent.map(\.action) == [.dispatch(target: try #require(card.target))])
        #expect(launches == 0)
        #expect(mode.dispatchControl(for: card).outcome == .waiting(.noAccount))
        // The remote Board draws no local actions: its cards are read-only, and the panel draws.
        #expect(!BoardView(remote: fixture.board).allowsMutations)
        let panel = RemoteBoardPanel(board: fixture.board, sessions: nil, updated: Date(timeIntervalSince1970: 0),
                                     stale: false, dispatches: mode.dispatchEntries) {}
        #expect(ImageRenderer(content: panel.environment(\.drawsForCapture, true).frame(width: 1280, height: 800))
            .cgImage != nil)
    }

    #if DEBUG
    /// B-22: the isolated walkthrough's `dispatch` line sends the open review's item once, through the
    /// Dispatch button's own path, and sends nothing with no review open or an item not on the Board.
    @Test func theFixtureDispatchLineSendsTheOpenReviewThroughTheButtonsPath() async throws {
        let fixture = DispatchFixture(outcome: nil)
        let studio = Studio(board: fixture.board)
        let mode = RemoteMode(storage: MemoryStorage(), client: studio, reader: studio,
                              pause: { throw CancellationError() })
        await mode.connect(code: try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: 7482),
                                                pin: Data(repeating: 1, count: 32), client: UUID(),
                                                secret: Data(repeating: 2, count: 32)).code())
        await mode.refresh()
        #expect(await mode.fixtureDispatch() == nil)
        mode.selectedItem = "S-999"
        #expect(await mode.fixtureDispatch() == nil)
        #expect(await studio.sent.isEmpty)
        let card = try #require(mode.board?.rows.first)
        mode.selectedItem = card.id
        let control = try #require(await mode.fixtureDispatch())
        #expect(await studio.sent.map(\.action) == [.dispatch(target: try #require(card.target))])
        #expect(control.outcome == .waiting(.noAccount))
        #expect(mode.dispatchControl(for: card).outcome == .waiting(.noAccount))
    }
    #endif

    @Test func dispatchCapturesDrawEveryStateInLightAndDarkForBothShells() throws {
        for shell in ["remote-dispatch", "pad-dispatch"] {
            let states = ["", "-pending", "-started", "-refused", "-unknown"]
                + (shell == "remote-dispatch" ? ["-waiting", "-offline"] : [])
            var drawn: [[UInt8]] = []
            for state in states {
                for appearance in [CaptureAppearance.light, .dark] {
                    let bitmap = try #require(Capture.render(view: shell + state, snapshot: .empty, appearance: appearance))
                    drawn.append(bitmap.pixels)
                }
            }
            #expect(Set(drawn).count == drawn.count, "\(shell)")
        }
    }

    // MARK: - S-127: the same execution followed through landing on both shells

    @Test func followCapturesDrawPendingAndConfirmedInLightAndDarkForBothShells() throws {
        var drawn: [[UInt8]] = []
        for name in ["remote-follow-pending", "remote-follow-confirmed", "pad-follow-pending", "pad-follow-confirmed"] {
            for appearance in [CaptureAppearance.light, .dark] {
                let bitmap = try #require(Capture.render(view: name, snapshot: .empty, appearance: appearance))
                drawn.append(bitmap.pixels)
            }
        }
        #expect(Set(drawn).count == drawn.count)
        // The Mac that dispatched S-201 follows its own execution in its entry and S-203's beside it;
        // the iPad, which dispatched neither, follows both.
        let fixture = DispatchFixture(outcome: DispatchFixture.started, follow: .confirmed)
        #expect(fixture.entries(enabled: true).first { $0.id == "S-201" }?.control.follow == .confirmed)
        #expect(fixture.others.map(\.item) == ["S-203"] && fixture.executions.map(\.item) == ["S-201", "S-203"])
    }

    // MARK: - B-18: a Dispatch column longer than the window scrolls inside it

    /// The MacBook's window, 900 × 562, with a hundred eligible cards: the panel keeps to the window,
    /// so its header stays in view, and the Dispatch column scrolls on its own down to its last entry.
    @Test func aLongDispatchColumnScrollsInsideTheWindowAndKeepsTheHeader() throws {
        let window = CGSize(width: 900, height: 562)
        let panel = RemoteBoardPanel.longDispatchCapture(count: 100)
        #expect(panel.dispatches?.count == 100)
        let host = NSHostingView(rootView: panel)
        let shell = NSWindow(contentRect: CGRect(origin: .zero, size: window), styleMask: [.titled],
                             backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        defer { shell.close() }
        shell.contentView = host
        shell.setContentSize(window)
        for _ in 0..<3 {
            shell.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            shell.displayIfNeeded()
        }
        func scrollers(_ view: NSView) -> [NSScrollView] {
            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollers)
        }
        // Without its own scroller the column grew to thousands of points and the window centred the
        // overflow, pushing the header out of view. Now the column's scroller sits at the window's
        // right edge, inside the window, from just below the header down to the window's bottom.
        let column = try #require(scrollers(host).first { scroller in
            let frame = scroller.convert(scroller.bounds, to: host)
            return frame.maxX >= window.width - 1 && frame.width < 400
        })
        let frame = column.convert(column.bounds, to: host)
        #expect(host.bounds.contains(frame), "\(frame) in \(host.bounds)")
        let header = host.isFlipped ? frame.minY : host.bounds.maxY - frame.maxY
        #expect(header > 40 && header < 160, "\(header) points left for the header")
        let visible = column.contentView.bounds.height
        let document = try #require(column.documentView)
        let content = document.frame.height
        #expect(visible > 300 && visible <= window.height)
        #expect(content > visible * 5, "\(content) points of entries in \(visible)")
        // Its last entry can be reached: scrolled to the end, the clip shows the document's bottom.
        column.contentView.scroll(to: NSPoint(x: 0, y: content - visible))
        column.reflectScrolledClipView(column.contentView)
        #expect(abs(column.contentView.documentVisibleRect.maxY - content) < 1)
        #expect(abs(column.contentView.documentVisibleRect.minY - (content - visible)) < 1)
    }

    @Test func theLongDispatchCaptureDrawsInLightAndDark() throws {
        let light = try #require(Capture.render(view: "remote-dispatch-long", snapshot: .empty, appearance: .light))
        let dark = try #require(Capture.render(view: "remote-dispatch-long", snapshot: .empty, appearance: .dark))
        let short = try #require(Capture.render(view: "remote-dispatch", snapshot: .empty, appearance: .light))
        #expect(light.pixels != dark.pixels && light.pixels != short.pixels)
    }

    // MARK: - B-20: a click on a Dispatch in the window sends one request, or says why not

    private static func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// The MacBook's window with a hundred dispatchable entries, the Board scrolled deep: a click
    /// on a card in the real view tree opens that card's review beside the Board (S-158, S-165), and
    /// a click on the review's Dispatch sends one request for it and shows its outcome, as a tap on
    /// the MacBook should have.
    @Test func aClickOnAScrolledDispatchInTheWindowSendsOneRequest() async throws {
        let fixture = DispatchFixture.long(count: 100)
        let studio = Studio(board: fixture.board)
        let mode = RemoteMode(storage: MemoryStorage(), client: studio, reader: studio,
                              pause: { throw CancellationError() })
        await mode.connect(code: try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: 7482),
                                                pin: Data(repeating: 1, count: 32), client: UUID(),
                                                secret: Data(repeating: 2, count: 32)).code())
        await mode.refresh()
        let size = CGSize(width: 900, height: 562)
        let host = NSHostingView(rootView: RemoteScene(model: mode))
        let shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled],
                             backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        defer { shell.close() }
        shell.contentView = host
        shell.setContentSize(size)
        // A window that is not ordered in takes no clicks; it need not be key or in an active app.
        shell.orderFront(nil)
        func settle() {
            for _ in 0..<3 {
                shell.layoutIfNeeded()
                host.layoutSubtreeIfNeeded()
                shell.displayIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
        }
        settle()
        func scrollers(_ view: NSView) -> [NSScrollView] {
            ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollers)
        }
        // S-165: the cards scroll beside the review column, which keeps to the window's trailing edge.
        let column = try #require(scrollers(host).first { scroller in
            let frame = scroller.convert(scroller.bounds, to: host)
            return frame.maxX >= size.width - 1 && frame.width < 400
        })
        let cards = try #require(scrollers(host).first { scroller in
            let frame = scroller.convert(scroller.bounds, to: host)
            return frame.maxX < column.convert(column.bounds, to: host).minX && frame.width > 300
        })
        let document = try #require(cards.documentView)
        cards.contentView.scroll(to: NSPoint(x: 0, y: 5_000))
        cards.reflectScrolledClipView(cards.contentView)
        settle()
        // The second column holds the hundred eligible cards; the first, the three S-2xx items.
        let cardX = RemoteBoardPanel.cardWidth + 16 + 20 + 74
        func click(_ document: NSView, _ y: CGFloat, x: CGFloat = 74) async throws {
            let point = document.convert(NSPoint(x: x, y: document.isFlipped ? y : document.bounds.height - y), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                shell.sendEvent(try #require(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: shell.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }
            for _ in 0..<4 {
                Self.spin(0.01)
                await Task.yield()
            }
        }
        // Click down the scrolled cards, as a person would, until one opens; nothing sends.
        let visible = cards.contentView.documentVisibleRect
        var y = visible.minY + 5
        while mode.selectedItem == nil, y < visible.maxY - 5 {
            try await click(document, y, x: cardX)
            y += 10
        }
        let reviewed = try #require(mode.selectedItem)
        #expect(await studio.sent.isEmpty, "a card sends nothing")
        #expect(try #require(Int(reviewed.dropFirst(2))) > 320, "\(reviewed) lies below the Board's first screen")
        settle()
        // The review fills the column beside the Board: click up from its foot to its Dispatch, short of Back.
        let review = try #require(column.documentView)
        let shownReview = column.contentView.documentVisibleRect
        y = shownReview.maxY - 5
        while await studio.sent.isEmpty, mode.selectedItem != nil, y > shownReview.minY + 5 {
            try await click(review, y)
            y -= 10
        }
        let sent = await studio.sent
        #expect(sent.count == 1 && mode.selectedItem == reviewed)
        // The click reached an entry below the window's first screen, and its outcome is shown.
        let shown = mode.dispatchEntries.filter { $0.control.outcome != nil }
        #expect(shown.count == 1)
        let entry = try #require(shown.first)
        #expect(entry.id == reviewed && !["S-201", "S-203"].contains(entry.id))
        #expect(entry.control.outcome == .waiting(.noAccount))
        #expect(sent.map(\.action) == [.dispatch(target: try #require(fixture.board.rows.first { $0.id == entry.id }?.target))])
    }

    /// A Dispatch that cannot be sent names why, which the client logs, rather than doing nothing.
    @Test func aDispatchThatCannotBeSentSaysWhy() async throws {
        let fixture = DispatchFixture(outcome: nil)
        let studio = Studio(board: fixture.board)
        let mode = RemoteMode(storage: MemoryStorage(), client: studio, reader: studio,
                              pause: { throw CancellationError() })
        let card = try #require(fixture.board.rows.first)
        #expect(mode.dispatchDeclined(card) == .notConnected)
        await mode.connect(code: try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: 7482),
                                                pin: Data(repeating: 1, count: 32), client: UUID(),
                                                secret: Data(repeating: 2, count: 32)).code())
        await mode.refresh()
        #expect(mode.dispatchDeclined(card) == nil)
        let older = RemoteBoardState.Row(id: card.id, title: "An older title", lane: card.lane, rank: card.rank,
                                         tier: card.tier, placement: nil, dependencies: [], decisions: [],
                                         confirmed: nil, journey: nil, target: card.target)
        #expect(mode.dispatchDeclined(older) == .rowChanged)
        let waiting = try #require(fixture.board.rows.first { $0.id == "S-202" })
        #expect(mode.dispatchDeclined(waiting) == .notEligible)
        await mode.dispatch(older)
        #expect(await studio.sent.isEmpty)
        await mode.dispatch(card)
        let sent = await studio.sent
        #expect(mode.dispatchDeclined(card) == nil) // a wait may be sent again
        #expect(sent.count == 1)
        mode.disconnect()
        #expect(mode.dispatchDeclined(card) == .notConnected)
    }
}
