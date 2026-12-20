import AppKit
import CroisquesseinKit
import CroisquesseinRemote
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

/// S-173's seed: the S-130 workspace, populated in every destination.
private let workspaceState = Repository.fixture("state/workspace-130.json")

private func json(_ url: URL) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
}

/// The S-130 workspace with live sessions, open questions and a run's activity added from their
/// own fixtures, so Sessions and Decisions both have something to draw.
private func populated() throws -> CroisquesseinSnapshot {
    var root = try json(workspaceState)
    root["sessions"] = try json(Repository.fixture("state/sessions-live.json"))["sessions"]
    root["inbox"] = try json(Repository.fixture("state/inbox-all.json"))["inbox"]
    root["decisions"] = try json(Repository.fixture("state/decisions-run.json"))["decisions"]
    return try CroisquesseinSnapshot.decode(from: JSONSerialization.data(withJSONObject: root))
}

/// The same workspace with nothing in it: no queue, run or ledger.
private func emptied() throws -> CroisquesseinSnapshot {
    var root = try json(workspaceState)
    for key in ["queue", "runControl", "hostedRun", "ledger"] { root.removeValue(forKey: key) }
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
/// The ten sidebar destinations, in sidebar order.
@MainActor private var destinations: [String] { ViewCatalog.sidebarSections.flatMap(\.entries).map(\.name) }

/// A resizable AppKit window holding `view` as SwiftUI's window does under `.contentMinSize`: the
/// content's minimum is the window's, and a larger minimum makes the window grow. Never ordered
/// in, so nothing takes the pointer or the keyboard. The caller closes it.
@MainActor private final class Shell<V: View> {
    let window: NSWindow
    let host: NSHostingView<V>

    init(_ view: V, content size: CGSize) {
        host = NSHostingView(rootView: view)
        host.sizingOptions = [.minSize]
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(size)
        settle()
    }

    var content: CGSize { window.contentRect(forFrameRect: window.frame).size }

    func settle() {
        for _ in 0..<5 {
            window.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.04))
        }
    }

    func close() { window.close() }
}

/// The remote fixtures' Studio behind one fake connection, serving `snapshot`'s reads.
private actor Studio: StudioConnecting, StudioBoardReading, StudioSessionsReading, StudioAccountsReading, StudioActing {
    let snapshot: CroisquesseinSnapshot
    init(_ snapshot: CroisquesseinSnapshot) { self.snapshot = snapshot }
    func connect(_ enrollment: Enrollment) throws -> StudioIdentity { Workspace157.host }
    func board(_ enrollment: Enrollment) throws -> RemoteBoardState { RemoteBoardState(snapshot: snapshot, host: Workspace157.host) }
    func sessions(_ enrollment: Enrollment) throws -> RemoteSessionsState { RemoteSessionsState(snapshot: snapshot, host: Workspace157.host) }
    func accounts(_ enrollment: Enrollment) throws -> RemoteAccountsState { RemoteAccountsState(snapshot: snapshot, host: Workspace157.host) }
    func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) throws -> RemoteActionReceipt {
        RemoteActionReceipt(host: Workspace157.host, request: request.id, result: .pending)
    }
}

@MainActor private func connected(_ snapshot: CroisquesseinSnapshot) async throws -> RemoteMode {
    let studio = Studio(snapshot)
    let mode = RemoteMode(storage: MemoryStorage(), client: studio, reader: studio, pause: { throw CancellationError() })
    let code = try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: 7482), pin: Data(repeating: 1, count: 32),
                              client: UUID(), secret: Data(repeating: 2, count: 32)).code()
    await mode.connect(code: code)
    await mode.refresh()
    return mode
}

/// Two displays side by side as AppKit gives their visible areas: a 1920×1080 main display under
/// a 25-point menu bar, and a 1440×900 one to its right.
private let main = CGRect(x: 0, y: 0, width: 1920, height: 1055)
private let side = CGRect(x: 1920, y: 0, width: 1440, height: 875)
/// The frame the local window takes at its minimum content, with a 28-point title bar.
private let minimumFrame = CGSize(width: 700, height: 478)

@MainActor @Suite struct Polish173Tests {
    // MARK: Moving between destinations keeps the frame

    /// Sessions → Decisions twice keeps the chosen frame, populated and empty, at the default size
    /// and at compact ones; the window's minimum never moves.
    @Test(arguments: [CGSize(width: 1280, height: 800), CGSize(width: 900, height: 450), CGSize(width: 700, height: 450)])
    func sessionsAndDecisionsKeepTheChosenFrame(size: CGSize) throws {
        for snapshot in [try populated(), try emptied()] {
            let navigation = Navigation()
            navigation.show(Navigation.sessions)
            let shell = Shell(MainWindow(snapshot: snapshot, navigation: navigation), content: size)
            defer { shell.close() }
            let chosen = shell.window.frame
            for view in [Navigation.questions, Navigation.sessions, Navigation.questions, Navigation.sessions] {
                navigation.show(view)
                shell.settle()
                #expect(shell.window.frame == chosen, "\(view) at \(size)")
                #expect(shell.window.contentMinSize == WindowFrame.minimum, "\(view)")
            }
        }
    }

    /// Every one of the ten destinations lays out within the same minimum and keeps the frame, at
    /// 900×450 and 1920 wide, so no choice makes the window jump.
    @Test(arguments: [CGSize(width: 900, height: 450), CGSize(width: 1920, height: 1000)])
    func everyDestinationKeepsTheFrame(size: CGSize) throws {
        #expect(destinations.count == 10)
        for snapshot in [try populated(), try emptied()] {
            let navigation = Navigation()
            let shell = Shell(MainWindow(snapshot: snapshot, navigation: navigation), content: size)
            defer { shell.close() }
            let chosen = shell.window.frame
            for _ in 0..<2 {
                for view in destinations {
                    navigation.show(view)
                    shell.settle()
                    #expect(shell.window.frame == chosen, "\(view) at \(size)")
                    #expect(shell.window.contentMinSize == WindowFrame.minimum, "\(view)")
                }
            }
        }
    }

    /// At the smallest window, 700×450, no destination makes the window wider or taller: Activity
    /// lays out in the 526 points beside the sidebar too (B-36).
    @Test func atTheMinimumNoDestinationWidensOrGrowsTaller() throws {
        for snapshot in [try populated(), try emptied()] {
            let navigation = Navigation()
            let shell = Shell(MainWindow(snapshot: snapshot, navigation: navigation), content: WindowFrame.minimum)
            defer { shell.close() }
            let chosen = shell.window.frame
            for view in destinations {
                navigation.show(view)
                shell.settle()
                #expect(shell.window.frame == chosen, "\(view) \(shell.window.frame)")
                #expect(shell.window.contentMinSize == WindowFrame.minimum, "\(view) \(shell.window.contentMinSize)")
            }
        }
    }

    /// Activity with every item's timeline open, as a filter or the person leaves it, keeps the
    /// smallest window's frame too: its time, kind and event no longer need 573 points (B-36).
    @Test func atTheMinimumActivityWithEveryTimelineOpenKeepsTheFrame() throws {
        // S-179's items, with attempts, hand-offs and results, each timeline open.
        let snapshot = try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/workspace-150.json")))
        let model = ActivityModel(snapshot: snapshot)
        var place = ActivityPlace()
        for group in model.projects.flatMap(\.items) { place.toggle(item: group, in: model) }
        #expect(model.projects.flatMap(\.items).allSatisfy { place.isOpen($0, in: model) })
        let host = "polish-173-b36"
        ActivityMemory.shared.keep(place, host: host, link: nil)
        defer { ActivityMemory.shared.keep(ActivityPlace(), host: host, link: nil) }
        let navigation = Navigation()
        navigation.attach(host: host, store: MemoryStore())
        let probe = LayoutProbe()
        let shell = Shell(MainWindow(snapshot: snapshot, navigation: navigation).environment(\.layoutProbe, probe),
                          content: WindowFrame.minimum)
        defer { shell.close() }
        let chosen = shell.window.frame
        for view in [Navigation.activity, Navigation.sessions, Navigation.activity] {
            navigation.show(view)
            shell.settle()
            #expect(shell.window.frame == chosen, "\(view) \(shell.window.frame)")
            #expect(shell.window.contentMinSize == WindowFrame.minimum, "\(view) \(shell.window.contentMinSize)")
        }
        // Every drawn item and event ends inside the window rather than under its edge.
        let drawn = probe.frames.filter { $0.key.hasPrefix("activity.item.") || $0.key.hasPrefix("activity.decision:")
            || $0.key.hasPrefix("activity.attempt:") }
        #expect(drawn.count > 5, "\(drawn.keys.sorted())")
        for (name, frame) in drawn {
            #expect(frame.maxX <= WindowFrame.minimum.width + 0.5, "\(name) \(frame)")
        }
    }

    /// A window the person made smaller than the default keeps that size through navigation.
    @Test func aSmallerChosenSizeIsKept() throws {
        let navigation = Navigation()
        let shell = Shell(MainWindow(snapshot: try populated(), navigation: navigation), content: WindowFrame.preferred)
        defer { shell.close() }
        shell.window.setContentSize(CGSize(width: 760, height: 480))
        shell.settle()
        let chosen = shell.window.frame
        for view in [Navigation.sessions, Navigation.questions, Navigation.projects, Navigation.questions] {
            navigation.show(view)
            shell.settle()
            #expect(shell.window.frame == chosen, "\(view)")
        }
        #expect(shell.content == CGSize(width: 760, height: 480))
    }

    // MARK: The remote window

    /// The remote window keeps its frame across its destinations, twice, connected to a populated
    /// and an empty Studio, at its smallest size and at the default.
    @Test(arguments: [CGSize(width: 1033, height: 562), CGSize(width: 1280, height: 800)])
    func theRemoteWindowKeepsTheChosenFrame(size: CGSize) async throws {
        var empty = try populated()
        empty.queue.items = []
        for snapshot in [try populated(), empty] {
            let mode = try await connected(snapshot)
            #expect(mode.destinations.count > 1)
            let shell = Shell(RemoteScene(model: mode), content: size)
            defer { shell.close() }
            let chosen = shell.window.frame
            let minimum = shell.window.contentMinSize
            for _ in 0..<2 {
                for destination in mode.destinations {
                    mode.destination = destination
                    shell.settle()
                    #expect(shell.window.frame == chosen, "\(destination) at \(size)")
                    #expect(shell.window.contentMinSize == minimum, "\(destination)")
                }
            }
        }
    }

    // MARK: Fresh and restored frames

    /// A new window aims for 1280×800; on a smaller display it is fitted inside the visible area.
    @Test func aNewWindowFitsItsDisplay() {
        let fresh = CGRect(origin: CGPoint(x: 320, y: 140), size: WindowFrame.preferred)
        #expect(WindowFrame.recovered(fresh, screens: [main], minimum: minimumFrame) == fresh)
        let laptop = CGRect(x: 0, y: 0, width: 1280, height: 775)
        let fitted = WindowFrame.recovered(CGRect(x: 0, y: -25, width: 1280, height: 828), screens: [laptop],
                                           minimum: minimumFrame)
        #expect(laptop.contains(fitted) && fitted.size == laptop.size)
        let small = CGRect(x: 0, y: 0, width: 1024, height: 615)
        let shrunk = WindowFrame.recovered(CGRect(x: 0, y: 0, width: 1280, height: 828), screens: [small],
                                           minimum: minimumFrame)
        #expect(small.contains(shrunk) && shrunk.size == small.size)
    }

    /// A saved frame that fits a display is kept as chosen, however small, on either display.
    @Test func aUsableSavedFrameIsKept() {
        for saved in [CGRect(x: 200, y: 300, width: 760, height: 520), CGRect(x: 2100, y: 100, width: 1200, height: 700),
                      CGRect(x: 40, y: 20, width: 700, height: 478)] {
            #expect(WindowFrame.recovered(saved, screens: [main, side], minimum: minimumFrame) == saved)
        }
        // Partly off the side, its title bar still in reach: the person put it there.
        let edge = CGRect(x: 1500, y: 200, width: 900, height: 600)
        #expect(WindowFrame.recovered(edge, screens: [main], minimum: minimumFrame) == edge)
    }

    /// A frame saved on a display that has gone opens on the main display at its own size.
    @Test func aRemovedDisplaysFrameMovesToTheMainDisplay() {
        let saved = CGRect(x: 2100, y: 100, width: 1200, height: 700)
        let moved = WindowFrame.recovered(saved, screens: [main], minimum: minimumFrame)
        #expect(main.contains(moved) && moved.size == saved.size)
        #expect(moved.midX == main.midX && moved.midY == main.midY.rounded())
        // Taller than the main display too: fitted.
        let tall = WindowFrame.recovered(CGRect(x: 2100, y: 0, width: 1400, height: 1400), screens: [main],
                                         minimum: minimumFrame)
        #expect(main.contains(tall) && tall.height == main.height && tall.width == 1400)
    }

    /// An oversized saved frame shrinks to its display with the title bar on screen, so every
    /// control and the window's own edges can be reached again.
    @Test func anOversizedSavedFrameIsFittedWithItsTitleBarInReach() {
        let saved = CGRect(x: -300, y: -200, width: 2600, height: 1600)
        let fitted = WindowFrame.recovered(saved, screens: [main, side], minimum: minimumFrame)
        #expect(fitted == main)
        #expect(WindowFrame.titleReachable(fitted, on: [main]))
        // Its title bar under the menu bar: pulled down whole, size kept.
        let high = CGRect(x: 100, y: 600, width: 1000, height: 700)
        let lowered = WindowFrame.recovered(high, screens: [main], minimum: minimumFrame)
        #expect(lowered == CGRect(x: 100, y: main.maxY - 700, width: 1000, height: 700))
        // A display smaller than the minimum: the minimum, top-left, title bar in reach.
        let tiny = CGRect(x: 0, y: 0, width: 640, height: 400)
        let least = WindowFrame.recovered(saved, screens: [tiny], minimum: minimumFrame)
        #expect(least.size == minimumFrame && least.minX == 0 && least.maxY == tiny.maxY)
        #expect(WindowFrame.titleReachable(least, on: [tiny]))
    }

    /// No display information leaves the frame alone rather than guessing.
    @Test func noDisplaysLeaveTheFrame() {
        let saved = CGRect(x: 5000, y: 5000, width: 900, height: 500)
        #expect(WindowFrame.recovered(saved, screens: [], minimum: minimumFrame) == saved)
    }

    /// The modifier the app puts on both modes' windows moves a real window that opened off every
    /// display back onto one.
    @Test func theWindowItselfIsRecovered() throws {
        let screens = NSScreen.screens.map(\.visibleFrame)
        try #require(!screens.isEmpty, "no display to recover onto")
        let shell = Shell(Color.clear.recoverableWindowFrame(), content: CGSize(width: 800, height: 500))
        defer { shell.close() }
        let far = screens.map(\.maxX).max()! + 4000
        shell.window.setFrameOrigin(CGPoint(x: far, y: 200))
        // The keeper checks again when the displays change, as when one is removed.
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        shell.settle()
        #expect(screens.contains { $0.intersects(shell.window.frame) })
        #expect(WindowFrame.titleReachable(shell.window.frame, on: screens))
        #expect(shell.content == CGSize(width: 800, height: 500))
    }

    // MARK: Labels at the compact size

    /// The header's visible and spoken words in every language, with the Inbox badge's zero, one
    /// and plural spoken forms, as the window shows them at its minimum width.
    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func theWindowsLabelsReadInEveryLanguage(locale: String) throws {
        let bundle = try localisation(locale)
        let language = Locale(identifier: locale)
        let host = WorkspaceStrings.host("Studio", bundle: bundle)
        #expect(host.contains("Studio") && !host.contains("workspace."))
        let refreshed = WorkspaceStrings.lastRefresh(Date(timeIntervalSince1970: 0), bundle: bundle, locale: language,
                                                     timeZone: TimeZone(identifier: "UTC")!)
        #expect(refreshed.contains(":00") && refreshed != WorkspaceStrings.text("workspace.refresh.never", bundle: bundle))
        for key in ["workspace.refresh.never", "workspace.refresh.failed"] {
            #expect(WorkspaceStrings.text(key, bundle: bundle) != key, "\(locale) \(key)")
        }
        let spoken = [0, 1, 3].map { SidebarRow.spoken($0, entry: Navigation.inbox, bundle: bundle, locale: language) }
        #expect(Set(spoken).count == 3 && spoken.allSatisfy { !$0.contains("workspace.") }, "\(spoken)")
        #expect(spoken[1].contains("1") && spoken[2].contains("3"))
        // A failed refresh beside the host and the time: one line in a wide window; in the
        // smallest, on its own line and wrapped rather than cut off.
        let failed = WorkspaceStatus(host: "Studio", lastRefresh: Date(timeIntervalSince1970: 0), failure: "x")
        func height(_ width: CGFloat) -> CGFloat {
            NSHostingView(rootView: WorkspaceHeader(status: failed).frame(width: width)).fittingSize.height
        }
        let wide = height(1600), narrow = height(WindowFrame.minimum.width - MainWindow.sidebarWidth - 1)
        #expect(narrow > wide * 1.4, "\(narrow) \(wide)")
    }
}
