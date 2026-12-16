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
}
