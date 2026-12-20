import AppKit
import CroisquesseinRemote
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI
/// S-197: one remote request followed from the tap to the host's receipt. recovery-197.json is
/// polish-166.json with two projects' B-26: alpha's (S-84's place, given a revision) and beta's.
private let state = Repository.fixture("state/recovery-197.json")
/// beta's B-26 revision as the fixture gives it, and as it reads once the item has moved on.
private let revision = "b026a0c2b7d4e816f0a1b2c3d4e5f60718293a4b"
private let movedOn = "b026ffffb7d4e816f0a1b2c3d4e5f60718293a4b"
private let fixtureNow = Date(timeIntervalSince1970: 1_797_177_600)
/// The second of the two matches for the shared number: beta's B-26.
private let second = "B-26 (2)"
private func snapshot(_ edits: [(String, String)] = []) throws -> CroisquesseinSnapshot {
    var text = try String(contentsOf: state, encoding: .utf8)
    for (old, new) in edits {
        #expect(text.contains(old), "\(old)")
        text = text.replacingOccurrences(of: old, with: new)
    }
    return try CroisquesseinSnapshot.decode(from: Data(text.utf8))
}
private func localisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}
private func code() throws -> String {
    try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: 7482), pin: Data(repeating: 1, count: 32),
                   client: UUID(), secret: Data(repeating: 2, count: 32)).code()
}
/// The isolated host behind one fake connection, serving the fixture through the Studio's own
/// projections. Each Dispatch takes the next answer (none left: still under way); `hold` keeps the
/// first back until `release()`. Its Sessions read carries the host's records the test gives it.
private actor Host: StudioConnecting, StudioBoardReading, StudioSessionsReading, StudioActing {
    var snapshot: CroisquesseinSnapshot
    var records: [RemoteSessionsState.DispatchReceipt] = []
    var answers: [Result<@Sendable (RemoteActionRequest) -> RemoteActionReceipt, RemoteFailure>] = []
    var hold = false
    var failure: RemoteFailure?
    private var held: CheckedContinuation<Void, Never>?
    private(set) var sent: [RemoteActionRequest] = []
    init(_ snapshot: CroisquesseinSnapshot) { self.snapshot = snapshot }
    func serve(_ snapshot: CroisquesseinSnapshot) { self.snapshot = snapshot }
    func record(_ records: [RemoteSessionsState.DispatchReceipt]) { self.records = records }
    func answer(_ answers: [Result<@Sendable (RemoteActionRequest) -> RemoteActionReceipt, RemoteFailure>],
                hold: Bool = false) {
        self.answers = answers
        self.hold = hold
    }
    func release() { held?.resume() }
    func fail(_ failure: RemoteFailure?) { self.failure = failure }
    func connect(_ enrollment: Enrollment) throws -> StudioIdentity { Workspace158.host }
    func board(_ enrollment: Enrollment) throws -> RemoteBoardState {
        if let failure { throw failure }
        return Workspace158.reads(snapshot).board
    }
    func sessions(_ enrollment: Enrollment) throws -> RemoteSessionsState {
        if let failure { throw failure }
        let read = Workspace158.reads(snapshot).sessions
        return RemoteSessionsState(host: read.host, rows: read.rows, now: read.now, dispatches: records)
    }
    func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) async throws -> RemoteActionReceipt {
        sent.append(request)
        if hold {
            hold = false
            await withCheckedContinuation { held = $0 }
        }
        guard !answers.isEmpty else {
            return RemoteActionReceipt(host: Workspace158.host, request: request.id, result: .pending)
        }
        return try answers.removeFirst().get()(request)
    }
}
private func started() -> @Sendable (RemoteActionRequest) -> RemoteActionReceipt {
    { RemoteActionReceipt(host: Workspace158.host, request: $0.id, result: .applied,
                          dispatch: .init(account: .codex, execution: Workspace158.execution)) }
}
private func refused(_ reason: RemoteDispatchOutcome.Reason, at: Date? = nil)
    -> @Sendable (RemoteActionRequest) -> RemoteActionReceipt {
    { RemoteActionReceipt(host: Workspace158.host, request: $0.id, result: .refused,
                          dispatch: .init(reason: reason, canaryAt: at)) }
}
@MainActor private func connected(_ host: Host) async throws -> RemoteMode {
    let mode = RemoteMode(storage: MemoryStorage(), client: host, reader: host, pause: { throw CancellationError() })
    await mode.connect(code: try code())
    await mode.refresh()
    return mode
}
@MainActor private extension RemoteMode {
    func row(_ id: String) -> RemoteBoardState.Row? { board?.rows.first { $0.id == id } }
    /// The selected item's review, as both shells build it from the latest read.
    func review(bundle: Bundle? = nil) -> RemoteReview? {
        guard let board else { return nil }
        let model = RemoteBoardPresentation(board, selected: selectedItem)
        return model.selection.map {
            RemoteReview(row: $0, host: host ?? "", dependents: model.dependents, control: dispatchControl(for: $0),
                         bundle: bundle, locale: Locale(identifier: "en"))
        }
    }
}
/// Lets each tapped Dispatch's task reach the host, or not: for checking that nothing was sent.
private func settle() async {
    for _ in 0..<40 { await Task.yield() }
    try? await Task.sleep(for: .milliseconds(30))
}
@MainActor private func eventually(_ condition: @MainActor () async -> Bool) async {
    try? await pollUntil(every: .milliseconds(2)) { await condition() }
}
// MARK: The real view tree
/// `view` in a real AppKit window of `size`, laid out and drawn as the app draws it.
@MainActor private func window<V: View>(_ view: V, size: CGSize) -> (shell: NSWindow, view: NSHostingView<V>) {
    let hosted = NSHostingView(rootView: view)
    let shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
                         defer: false)
    shell.isReleasedWhenClosed = false
    shell.contentView = hosted
    shell.setContentSize(size)
    // A window that is not ordered in takes no clicks; it need not be key or in an active app.
    shell.orderFront(nil)
    draw(shell, hosted)
    return (shell, hosted)
}
@MainActor private func draw(_ shell: NSWindow, _ view: NSView) {
    for _ in 0..<4 {
        shell.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        shell.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
}
/// The middle of the part the probe names, in the window's coordinates.
@MainActor private func point(_ name: String, _ probe: LayoutProbe, _ view: NSView) throws -> NSPoint {
    #expect(probe.shown.contains(name), "\(name) is not drawn")
    let frame = try #require(probe.frames[name], "\(name)")
    return NSPoint(x: frame.midX, y: view.bounds.height - frame.midY)
}
/// One half of a click at `point`, as a person's button press or release; the pointer never moves.
@MainActor private func mouse(_ type: NSEvent.EventType, at point: NSPoint, _ shell: NSWindow) throws {
    shell.sendEvent(try #require(NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: shell.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
}
@MainActor private func click(_ name: String, _ probe: LayoutProbe, _ shell: NSWindow, _ view: NSView) throws {
    let at = try point(name, probe, view)
    try mouse(.leftMouseDown, at: at, shell)
    try mouse(.leftMouseUp, at: at, shell)
}
/// Either client's queue over the model's latest read, searched for `query`, as each scene draws it.
@MainActor private func client(_ name: String, _ mode: RemoteMode, query: String, probe: LayoutProbe) -> AnyView {
    let board = mode.board!
    let selected = Binding(get: { mode.selectedItem }, set: { mode.selectedItem = $0 })
    if name == "mac" {
        return AnyView(RemoteBoardPanel(board: board, sessions: mode.sessions, updated: fixtureNow, stale: false,
                                        chosen: .board, permitted: RemoteDestination.allCases,
                                        dispatches: mode.dispatchEntries, selected: selected,
                                        review: mode.dispatchControl(for:), search: .constant(query),
                                        layoutChoice: .constant(.cards), changeHost: {})
            .environment(\.layoutProbe, probe))
    }
    return AnyView(PadQueue(board: board, updated: fixtureNow, stale: false, selected: selected,
                            dispatch: mode.dispatchControl(for:), notices: mode.dispatchNotices,
                            query: .constant(query), layout: .constant(.cards), changeHost: {}, refresh: {})
        .environment(\.layoutProbe, probe))
}
private func size(_ client: String) -> CGSize {
    client == "mac" ? CGSize(width: 1033, height: 900) : CGSize(width: 1194, height: 834)
}
// Serialized: a press held across a read in one window must not meet another test's click.
@MainActor @Suite(.serialized, .timeLimit(.minutes(5))) struct Recovery197Tests {
    // MARK: The intended row
    @Test(arguments: ["mac", "pad"])
    func aReadBetweenPressAndReleaseSendsNothingAndSaysSoOnTheSecondMatch(_ name: String) async throws {
        let english = try localisation("en")
        let host = Host(try snapshot())
        await host.answer([.success(started())])
        let mode = try await connected(host)
        // Two projects share the number: one search for it keeps both, by their safe labels.
        let board = try #require(mode.board)
        let matches = RemoteBoardPresentation(board, selected: nil, query: "B-26").matches
        #expect(matches.map(\.id) == ["B-26", second])
        let old = try #require(mode.row(second)?.target)
        let probe = LayoutProbe()
        let (shell, hosted) = window(client(name, mode, query: "B-26", probe: probe), size: size(name))
        defer { shell.close() }
        func redraw() {
            hosted.rootView = client(name, mode, query: "B-26", probe: probe)
            draw(shell, hosted)
        }
        try click("card." + second, probe, shell, hosted)
        #expect(mode.selectedItem == second)
        redraw()
        // Press on the second match's Dispatch, then the Studio's next read moves its target on.
        let button = try point("dispatch." + second, probe, hosted)
        try mouse(.leftMouseDown, at: button, shell)
        draw(shell, hosted)
        await host.serve(try snapshot([(revision, movedOn)]))
        await mode.refresh()
        let fresh = try #require(mode.row(second)?.target)
        #expect(fresh != old)
        redraw()
        try mouse(.leftMouseUp, at: button, shell)
        draw(shell, hosted)
        await settle()
        // Nothing reached the host, and the row says why, in place, with its Dispatch still offered.
        #expect(await host.sent.isEmpty, "\(name): a changed target is never sent")
        #expect(mode.declinedTaps[second]?.notice == .changed && mode.boardDispatches.isEmpty)
        redraw()
        #expect(probe.shown.contains("dispatch.\(second).note"), "\(name)")
        let control = mode.dispatchControl(for: try #require(mode.row(second)))
        #expect(control.noteText(bundle: english)
            == "Nothing was sent: this item changed on the Studio after it was shown. Check it, then try again.")
        let first = try #require(mode.row("B-26"))
        #expect(control.canTap && mode.dispatchControl(for: first).declined == nil)
        // The next tap sends the target now shown, once, and the notice gives way to its outcome.
        try click("dispatch." + second, probe, shell, hosted)
        await eventually { await host.sent.count == 1 }
        await eventually { mode.boardDispatches[second]?.outcome.isSettled == true }
        #expect(await host.sent.map(\.action) == [.dispatch(target: fresh)])
        #expect(mode.declinedTaps.isEmpty)
        #expect(mode.dispatchControl(for: try #require(mode.row(second))).outcome
            == .started(account: .codex, execution: Workspace158.execution))
    }
    @Test func aPressDraggedAwayIsForgottenSoTheKeyboardSendsWhatItShows() async throws {
        let host = Host(try snapshot())
        await host.answer([.success(started())])
        let mode = try await connected(host)
        let pressed = mode.dispatchControl(for: try #require(mode.row(second)))
        pressed.press(true)
        pressed.press(false)
        await settle()
        await host.serve(try snapshot([(revision, movedOn)]))
        await mode.refresh()
        let fresh = try #require(mode.row(second))
        // Keyboard and VoiceOver press nothing: the activation sends the row it was drawn for.
        mode.dispatchControl(for: fresh).act()
        await eventually { await host.sent.count == 1 }
        let target = try #require(fresh.target)
        #expect(await host.sent.map(\.action) == [.dispatch(target: target)])
        #expect(mode.declinedTaps.isEmpty)
    }
    @Test func anItemThatLeavesTheQueueMidTapIsListedAsNotSent() async throws {
        let english = try localisation("en")
        let host = Host(try snapshot())
        let mode = try await connected(host)
        mode.selectedItem = second
        let control = try #require(mode.review()?.control)
        control.press(true)
        // beta's B-26 leaves the queue: alpha's keeps the number alone.
        var gone = try snapshot()
        gone.queue.items.removeAll { $0.id == "beta/B-26" }
        await host.serve(gone)
        await mode.refresh()
        #expect(mode.row(second) == nil)
        control.act()
        await settle()
        #expect(await host.sent.isEmpty)
        // It is said where both clients list what has left the Board: the Mac's column, the iPad's notices.
        let entry = try #require(mode.dispatchEntries.first { $0.id == second })
        #expect(!entry.control.dispatchable && entry.control.declined == .gone && entry.title.hasPrefix("Keep the search"))
        #expect(mode.dispatchNotices.map(\.id) == [second])
        #expect(entry.control.noteText(bundle: english) == "Nothing was sent: this item has left the Studio’s queue.")
        // A disconnect clears what this host was told nothing about.
        mode.disconnect()
        #expect(mode.declinedTaps.isEmpty && mode.dispatchEntries.isEmpty)
    }
    @Test func aTapWithNoFreshReadSaysWhyAndSendsNothing() async throws {
        let english = try localisation("en")
        let host = Host(try snapshot())
        let mode = try await connected(host)
        let row = try #require(mode.row(second))
        // Offline: the link drops after the row was drawn. The Board stays, and the tap names the
        // missing read instead of a button that did nothing.
        await host.fail(.unavailable)
        await mode.refresh()
        #expect(mode.state == .stale && mode.board != nil)
        await mode.dispatch(row)
        #expect(mode.declinedTaps[second]?.notice == .offline)
        #expect(mode.dispatchControl(for: row).noteText(bundle: english)
            == "Nothing was sent: this client has no fresh read of the Studio. Reconnect, then try again.")
        await host.fail(nil)
        let held = try await connected(host)
        let ineligible = try #require(held.row("S-83"))
        #expect(ineligible.status != .eligible)
        await held.dispatch(ineligible)
        #expect(held.declinedTaps["S-83"]?.notice == .ineligible)
        #expect(held.dispatchControl(for: ineligible).noteText(bundle: english)
            == "Nothing was sent: this item can no longer start.")
        // S-83 is now listed beside the cards, though it offers no Dispatch.
        #expect(held.dispatchEntries.contains { $0.id == "S-83" && !$0.control.dispatchable })
        await settle()
        #expect(await host.sent.isEmpty)
        // Each reason the client declines maps to a notice, but an open outcome, which speaks already.
        typealias Reason = RemoteMode.DispatchDeclined
        let offline: [Reason] = [.notConnected, .noSessionsRead, .readOnly, .noBoard, .sourceUnread, .sourceFailed]
        #expect(offline.allSatisfy { DeclinedTap.Notice($0) == .offline })
        #expect(DeclinedTap.Notice(.notOnBoard) == .gone && DeclinedTap.Notice(.rowChanged) == .changed)
        #expect(DeclinedTap.Notice(.noTarget) == .noTarget && DeclinedTap.Notice(.openOutcome) == nil)
    }
    // MARK: One host receipt
    @Test func aValidTapShowsPendingThenOneHostReceipt() async throws {
        let english = try localisation("en")
        let host = Host(try snapshot())
        await host.answer([.success(started())], hold: true)
        let mode = try await connected(host)
        mode.selectedItem = second
        let target = try #require(mode.row(second)?.target)
        try #require(mode.review()?.control).act()
        await eventually { await host.sent.count == 1 }
        let pending = try #require(mode.review(bundle: english)?.control)
        #expect(pending.outcome == .pending && !pending.canTap)
        #expect(pending.noteText(bundle: english) == RemoteText.dispatchPending.text(english))
        await host.release()
        await eventually { mode.boardDispatches[second]?.outcome.isSettled == true }
        #expect(mode.review()?.control?.outcome == .started(account: .codex, execution: Workspace158.execution))
        #expect(await host.sent.map(\.action) == [.dispatch(target: target)])
    }
    @Test func aLostReplyReconcilesFromTheHostRecordWithoutASecondStart() async throws {
        let host = Host(try snapshot())
        await host.answer([.failure(.unavailable)])
        let mode = try await connected(host)
        mode.selectedItem = second
        try #require(mode.review()?.control).act()
        await eventually { mode.boardDispatches[second]?.outcome == .unknown }
        // Unknown: the review offers no second attempt while the host may have started it.
        mode.review()?.control?.act()
        await settle()
        let request = try #require(await host.sent.first)
        #expect(await host.sent.count == 1)
        await host.record([.init(request: request.id, result: .applied,
                                 dispatch: .init(account: .codex, execution: Workspace158.execution))])
        await mode.refresh()
        #expect(mode.status == .connected)
        #expect(mode.review()?.control?.outcome == .started(account: .codex, execution: Workspace158.execution))
        mode.review()?.control?.act()
        await settle()
        #expect(await host.sent.count == 1, "the host's record settles it; nothing is sent again")
    }
    // MARK: Waits and setup, before another attempt
    @Test func theConfiguredWaitOrMissingTemplateShowsBeforeAnotherAttempt() async throws {
        let english = try localisation("en")
        let canary = Date(timeIntervalSince1970: 1_797_179_400)
        let host = Host(try snapshot())
        await host.answer([.success(refused(.canaryDue, at: canary)), .success(refused(.noAccount))])
        let mode = try await connected(host)
        mode.selectedItem = second
        try #require(mode.review()?.control).act()
        await eventually { mode.boardDispatches[second]?.outcome.isSettled == true }
        let waiting = try #require(mode.review(bundle: english)?.control)
        #expect(waiting.outcome == .waiting(.canaryDue, at: canary) && waiting.canTap)
        let time = canary.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Locale(identifier: "en")))
        #expect(waiting.noteText(bundle: english, locale: Locale(identifier: "en"))?.contains(time) == true)
        waiting.act()
        await eventually { mode.boardDispatches[second]?.outcome == .waiting(.noAccount) }
        #expect(await host.sent.count == 2, "each attempt is its own request, after the wait was shown")
        // No template for defects: the Studio withholds beta's B-26 target (B-24) and keeps alpha's
        // slice, the review says so before any attempt, and a tap from a row drawn before the read
        // sends nothing.
        var setup = try snapshot()
        setup.config = ConfigState(setup: ConfigSetup(prompts: PromptSettings(templates: [.slice: "Work on {id}."]),
                                                      checkouts: []))
        let tapped = mode.dispatchControl(for: try #require(mode.row(second)))
        tapped.press(true)
        await host.serve(setup)
        await mode.refresh()
        let withheld = try #require(mode.row(second))
        #expect(withheld.target == nil && mode.row("B-26")?.target != nil)
        let review = try #require(mode.review(bundle: english))
        #expect(review.readiness == "The Studio doesn't offer this item to clients." && !review.dispatchable)
        tapped.act()
        await settle()
        #expect(await host.sent.count == 2)
        #expect(mode.declinedTaps[second]?.notice == .changed)
        await mode.dispatch(withheld)
        #expect(mode.declinedTaps[second]?.notice == .noTarget)
        #expect(mode.dispatchControl(for: withheld).noteText(bundle: english)
            == "Nothing was sent: the Studio doesn’t offer this item to clients.")
        await settle()
        #expect(await host.sent.count == 2)
    }
    // MARK: Nothing disclosed
    @Test func neitherClientShowsARepositoryPathOrTarget() async throws {
        let host = Host(try snapshot())
        let mode = try await connected(host)
        let targets = mode.board?.rows.compactMap(\.target) ?? []
        #expect(targets.count >= 2)
        mode.selectedItem = second
        let control = try #require(mode.review()?.control)
        control.press(true)
        await host.serve(try snapshot([(revision, movedOn)]))
        await mode.refresh()
        control.act()
        await settle()
        for locale in ["en", "es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            let review = try #require(mode.review(bundle: bundle))
            var lines = review.lines + (mode.board?.rows ?? []).flatMap { [$0.id, $0.title, $0.lane] }
            lines += mode.dispatchEntries.compactMap { $0.control.noteText(bundle: bundle) }
            lines += DeclinedTap.Notice.allCases.map { $0.text(bundle) }
            for line in lines {
                #expect(!line.contains("/") && !line.contains("example") && !targets.contains { line.contains($0) },
                        "\(locale): \(line)")
            }
        }
    }
    // MARK: Languages
    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyNotSentReasonReadsApartInEachLanguage(locale: String) throws {
        let bundle = try localisation(locale)
        let texts = DeclinedTap.Notice.allCases.map { $0.text(bundle) }
        for (notice, text) in zip(DeclinedTap.Notice.allCases, texts) {
            #expect(!text.isEmpty && !text.hasPrefix("polish.clients.") && !text.contains("%"), "\(locale): \(notice)")
        }
        #expect(Set(texts).count == texts.count, "\(locale): \(texts)")
        // Each opens by saying nothing was sent, so a reader knows the Studio heard nothing.
        let opening = texts.map { $0.prefix(4) }
        #expect(Set(opening).count == 1, "\(locale): \(opening)")
        if locale != "en" {
            let english = try localisation("en")
            #expect(zip(texts, DeclinedTap.Notice.allCases.map { $0.text(english) }).allSatisfy { $0 != $1 })
        }
        #expect(PolishClientsText.keys.filter { $0.hasPrefix("polish.clients.notSent.") }.count
            == DeclinedTap.Notice.allCases.count)
    }
    // MARK: The walkthrough's lines
    #if DEBUG
    @Test func theFixtureLinesPressAndReleaseAsTheButtonDoes() async throws {
        let host = Host(try snapshot())
        await host.answer([.success(refused(.noAccount)), .success(started())])
        let mode = try await connected(host)
        // Nothing open: no press is kept and nothing is sent.
        mode.fixturePress()
        #expect(await mode.fixtureDispatch() == nil)
        mode.selectedItem = second
        // A: one valid tap answers once, with the host's reason.
        #expect(await mode.fixtureDispatch()?.outcome == .waiting(.noAccount))
        // B: pressed, then the Studio moves the item on: the release sends nothing and says so.
        mode.fixturePress()
        await host.serve(try snapshot([(revision, movedOn)]))
        await mode.refresh()
        let changed = try #require(await mode.fixtureDispatch())
        #expect(changed.declined == .changed && changed.outcome == nil)
        #expect(await host.sent.count == 1)
        // C: the next line sends the target now shown.
        let resent = try #require(await mode.fixtureDispatch())
        #expect(resent.declined == nil && resent.outcome == .started(account: .codex, execution: Workspace158.execution))
        let target = try #require(mode.row(second)?.target)
        #expect(await host.sent.map(\.action).last == .dispatch(target: target))
    }
    #endif
    // MARK: Capture
    @Test func theNotSentReviewIsRegisteredAndDrawsApartInLightAndDark() throws {
        let fixture = try snapshot()
        #expect(ViewCatalog.entries.contains { $0.name == "recovery-197" })
        let read = Workspace158.reads(fixture).board
        #expect(read.rows.map(\.id).contains(Recovery197.review))
        #expect(Recovery197.control(try #require(read.rows.first { $0.id == Recovery197.review })).declined == .changed)
        var drawn: [[UInt8]] = []
        for appearance in [CaptureAppearance.light, .dark] {
            let bitmap = try #require(Capture.render(view: "recovery-197", snapshot: fixture, appearance: appearance,
                                                     size: Recovery197.size))
            drawn.append(bitmap.pixels)
        }
        #expect(Set(drawn).count == 2)
    }
}
