import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let baseState = Repository.fixture("state/polish-182.json")
private let utc = TimeZone(identifier: "UTC")!
/// beta/S-50's first attempt, on Claude Code, and its retry, which landed.
private let betaFirst = "00000000-0000-4000-8000-000000000450"
private let betaRetry = "00000000-0000-4000-8000-000000000451"
/// alpha's own S-50, added below: the same number in another project.
private let alphaSame = "00000000-0000-4000-8000-000000000195"

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func english() throws -> Bundle { try localisation("en") }

private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

/// polish-182 with no active work: no sessions and no hosted run, so Sessions is its idle page.
private func idle() throws -> CroisquesseinSnapshot {
    var state = try CroisquesseinSnapshot.decode(from: Data(contentsOf: baseState))
    state.sessions = SessionsState()
    state.hostedRun = nil
    state.runControl = nil
    return state
}

/// A stored attempt like beta/S-50's first, for `item` in `repository`, ending at `ended`.
private func attempt(_ execution: String, item: String, repository: String?, attempt number: Int = 1,
                     ended: String, in state: CroisquesseinSnapshot) throws -> ItemResult {
    var result = try #require(state.results?.result(execution: betaFirst))
    result.execution = execution
    result.item = item
    result.repository = repository
    result.attempt = number
    result.endedAt = at(ended)
    result.startedAt = result.endedAt.addingTimeInterval(-600)
    return result
}

/// Idle, with alpha's own S-50 in the queue and its attempt the newest: three recent attempts, two
/// projects' items numbered S-50, and beta/S-50 tried twice.
private func sameNumber() throws -> CroisquesseinSnapshot {
    var state = try idle()
    var row = try #require(state.queue.items.first { $0.id == "beta/S-50" })
    row.id = "alpha/S-50"
    row.repository = "example/alpha"
    row.title = "Badge export"
    state.queue.items.append(row)
    let added = try attempt(alphaSame, item: "alpha/S-50", repository: "example/alpha",
                            ended: "2026-12-18T10:05:00Z", in: state)
    state.results?.results.append(added)
    return state
}

/// `state` once newer attempts have been stored, each ending a minute after the last.
private func adding(_ count: Int, to state: CroisquesseinSnapshot) throws -> CroisquesseinSnapshot {
    var state = state
    for index in 0..<count {
        let execution = String(format: "00000000-0000-4000-8000-%012d", 900 + index)
        let added = try attempt(execution, item: "beta/S-61", repository: "example/beta",
                                attempt: 2 + index, ended: "2026-12-18T10:1\(index):00Z", in: state)
        state.results?.results.append(added)
    }
    return state
}

/// `SessionsView` in a real AppKit window that can be refreshed with a later snapshot, with clicks.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let navigation: Navigation
    let shell: NSWindow
    let host: NSHostingView<AnyView>

    init(_ state: CroisquesseinSnapshot, navigation: Navigation = Navigation(view: Navigation.sessions),
         size: CGSize = CGSize(width: 900, height: 900)) {
        self.navigation = navigation
        host = NSHostingView(rootView: AnyView(EmptyView()))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        shell.setContentSize(size)
        // A window that is not ordered in takes no clicks.
        shell.orderFront(nil)
        show(state)
    }

    deinit { MainActor.assumeIsolated { shell.close() } }

    /// Draws `state`, as a refresh of the store would.
    func show(_ state: CroisquesseinSnapshot) {
        host.rootView = AnyView(SessionsView(snapshot: state)
            .environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe)
            .environment(\.drawsForCapture, true)
            .environment(\.timeZone, utc))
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

    func frame(_ name: String) -> CGRect? { probe.shown.contains(name) ? probe.frames[name] : nil }

    /// Clicks the middle of the part probed as `name`; false when it is not drawn.
    func click(_ name: String) -> Bool {
        guard let frame = frame(name) else { return false }
        let point = NSPoint(x: frame.midX, y: host.bounds.height - frame.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: shell.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { return false }
            shell.sendEvent(event)
        }
        settle()
        return true
    }
}

/// Projects as a result opens it, with its Back button probed.
@MainActor private final class ProjectsShown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView

    init(_ state: CroisquesseinSnapshot, _ navigation: Navigation, size: CGSize = CGSize(width: 1400, height: 900)) {
        let view = ProjectsView(snapshot: state).environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe)
            .environment(\.timeZone, utc)
        let host = NSHostingView(rootView: AnyView(view.frame(width: size.width, height: size.height)))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        self.host = host
        for _ in 0..<6 {
            shell.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            shell.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    deinit { MainActor.assumeIsolated { shell.close() } }

    func frame(_ name: String) -> CGRect? { probe.frames[name] }
}

/// S-195: the idle page names each recent attempt before Open result: the item's number and the
/// title its own project's queue gives it, its project, how it ended and which attempt it was, with
/// explicit words for what is not known. Open result routes by execution and Back returns to the
/// same attempt on the idle page, after refreshes, reordering and the queue row leaving.
@Suite @MainActor struct Recovery195Tests {
    // MARK: Identity

    @Test func threeRecentAttemptsNameTheirProjectTitleAndAttemptApart() throws {
        let state = try sameNumber()
        let model = SessionRunsModel(snapshot: state)
        #expect(model.isIdle)
        #expect(model.recent.map(\.execution) == [alphaSame, betaRetry, betaFirst])
        // Two projects' S-50s and beta's two attempts: one number, three attempts told apart.
        #expect(model.recent.map(\.number) == ["S-50", "S-50", "S-50"])
        #expect(model.recent.map(\.title) == ["Badge export", "Ledger export", "Ledger export"])
        #expect(model.recent.map(\.project) == ["example/alpha", "example/beta", "example/beta"])
        #expect(model.recent.map(\.result.attempt) == [1, 2, 1])
        let bundle = try english()
        let spoken = model.recent.map { RecoveryStrings.recentOpenSpoken($0, bundle: bundle, locale: Locale(identifier: "en")) }
        #expect(spoken == [
            "Open the result of attempt 1 at S-50, Badge export, in example/alpha",
            "Open the result of attempt 2 at S-50, Ledger export, in example/beta",
            "Open the result of attempt 1 at S-50, Ledger export, in example/beta",
        ])
        // What is seen: each row draws its title and project beside its own Open result.
        let shown = Shown(state)
        for recent in model.recent {
            let row = try #require(shown.frame("sessions.recent.\(recent.execution)"))
            let title = try #require(shown.frame("sessions.recent.title.\(recent.execution)"))
            let project = try #require(shown.frame("sessions.recent.project.\(recent.execution)"))
            let open = try #require(shown.frame("sessions.result.\(recent.execution)"))
            #expect(row.insetBy(dx: -1, dy: -1).contains(title) && row.insetBy(dx: -1, dy: -1).contains(project))
            #expect(title.maxX < open.minX && project.maxY <= row.maxY + 1)
        }
        #expect(shown.frame("sessions.recent.selected") == nil)
    }

    @Test func openingTheSecondShowsItsExecutionInResultsAndBackReturnsToIt() throws {
        let state = try sameNumber()
        let shown = Shown(state)
        #expect(shown.click("sessions.result.\(betaRetry)"))
        let navigation = shown.navigation
        #expect(navigation.view == Navigation.projects && navigation.item == Navigation.resultKey(betaRetry))
        #expect(navigation.memory.project == "example/beta")
        // Results shows that execution, not the other attempt at the item or alpha's S-50.
        let detail = try #require(ResultDetailModel(snapshot: state, selection: navigation.item))
        #expect(detail.result?.execution == betaRetry && detail.repository == "example/beta")
        #expect(navigation.returnsFromResult == .init(view: Navigation.sessions, item: Navigation.recentKey(betaRetry),
                                                      result: Navigation.resultKey(betaRetry)))
        let results = ProjectsShown(state, navigation)
        #expect(results.frame("result.back") != nil)
        #expect(WorkspaceStrings.backFromResult(to: Navigation.sessions, bundle: try english()) == "Back to Sessions")
        navigation.returnFromResult()
        #expect(navigation.view == Navigation.sessions && navigation.item == Navigation.recentKey(betaRetry))
        let model = SessionRunsModel(snapshot: state, focus: navigation.item)
        // The same attempt, ringed in the list; no stopped-attempt card for a landed one.
        #expect(model.selectedRecent == betaRetry && model.focus == nil)
        #expect(model.recent.map(\.execution) == [alphaSame, betaRetry, betaFirst])
        shown.show(state)
        let ring = try #require(shown.frame("sessions.recent.selected"))
        let row = try #require(shown.frame("sessions.recent.\(betaRetry)"))
        #expect(ring.contains(CGPoint(x: row.midX, y: row.midY)))
        #expect(navigation.returnsFromResult == nil)
    }

    @Test func aResultOpenedFromAWorkerOrStoppedAttemptGoesBackToSessionsAsItWas() {
        let navigation = Navigation(view: Navigation.sessions, item: Navigation.resultKey(betaFirst))
        SessionRunsModel.openResult(betaFirst, project: "example/beta", in: navigation)
        #expect(navigation.returnsFromResult?.item == Navigation.resultKey(betaFirst))
        navigation.returnFromResult()
        #expect(navigation.view == Navigation.sessions && navigation.item == Navigation.resultKey(betaFirst))
        // A recent row opened from outside Sessions selects nothing there.
        let elsewhere = Navigation(view: Navigation.overview)
        SessionRunsModel.openRecent(SessionRunsModel.Recent(
            ItemResult(execution: betaFirst, repository: "example/beta", item: "beta/S-50", run: "run-1", attempt: 1,
                       startedAt: at("2026-12-18T09:00:00Z"), endedAt: at("2026-12-18T09:10:00Z"), exit: "killed",
                       reported: nil, evidence: nil), queue: []), in: elsewhere)
        #expect(elsewhere.item == Navigation.resultKey(betaFirst) && elsewhere.returnsFromResult == nil)
        SessionRunsModel.openRecent(SessionRunsModel.Recent(
            ItemResult(execution: betaFirst, repository: nil, item: "beta/S-50", run: "run-1", attempt: 1,
                       startedAt: at("2026-12-18T09:00:00Z"), endedAt: at("2026-12-18T09:10:00Z"), exit: "killed",
                       reported: nil, evidence: nil), queue: []), in: nil)
    }

    // MARK: Unknown parts

    @Test func withoutItsQueueRowOrProjectAnAttemptKeepsWhatIsKnownAndSaysWhatIsNot() throws {
        var state = try sameNumber()
        // beta/S-50 leaves the queue; alpha's attempt is under a bare S-50 that only beta's queue
        // holds; one attempt was stored without a project, at an item only alpha's queue holds.
        state.queue.items.removeAll { $0.id == "beta/S-50" || $0.id == "alpha/S-50" }
        var bare = try #require(state.queue.items.first { $0.id == "beta/S-61" })
        bare.id = "S-50"
        bare.title = "Ledger export (beta)"
        state.queue.items.append(bare)
        let index = try #require(state.results?.results.firstIndex { $0.execution == alphaSame })
        state.results?.results[index].item = "S-50"
        let unrecordedAttempt = try attempt("00000000-0000-4000-8000-000000000196", item: "alpha/S-41",
                                            repository: nil, ended: "2026-12-18T10:06:00Z", in: state)
        state.results?.results.append(unrecordedAttempt)
        let model = SessionRunsModel(snapshot: state)
        #expect(model.recent.map(\.execution) == ["00000000-0000-4000-8000-000000000196", alphaSame, betaRetry])
        let unrecorded = model.recent[0], bareKey = model.recent[1], gone = model.recent[2]
        // No project recorded: never guessed from the queue, nor a title lent with it.
        #expect(unrecorded.project == nil && unrecorded.title == nil && unrecorded.number == "alpha/S-41")
        // Another project's row of the same number lends no title.
        #expect(bareKey.project == "example/alpha" && bareKey.title == nil && bareKey.number == "S-50")
        // A row that has left keeps the attempt's project, key and attempt.
        #expect(gone.project == "example/beta" && gone.title == nil && gone.number == "beta/S-50")
        #expect(gone.result.attempt == 2)
        let bundle = try english()
        #expect(RecoveryStrings.recentProject(unrecorded, bundle: bundle) == "Project not recorded")
        #expect(RecoveryStrings.recentTitle(bareKey, bundle: bundle) == "Title unavailable")
        #expect(RecoveryStrings.recentOpenSpoken(gone, bundle: bundle, locale: Locale(identifier: "en"))
            == "Open the result of attempt 2 at beta/S-50, Title unavailable, in example/beta")
        let shown = Shown(state)
        for recent in model.recent {
            #expect(shown.frame("sessions.recent.title.\(recent.execution)") != nil)
            #expect(shown.frame("sessions.recent.project.\(recent.execution)") != nil)
        }
        // After queue removal the second still opens its own execution and returns to it.
        #expect(shown.click("sessions.result.\(alphaSame)"))
        #expect(shown.navigation.item == Navigation.resultKey(alphaSame))
        #expect(ResultDetailModel(snapshot: state, selection: shown.navigation.item)?.result?.execution == alphaSame)
        shown.navigation.returnFromResult()
        #expect(SessionRunsModel(snapshot: state, focus: shown.navigation.item).selectedRecent == alphaSame)
    }

    // MARK: Refresh

    @Test func refreshAndReorderBetweenSelectionAndOpeningRouteByExecutionAndReturnToIt() throws {
        let first = try sameNumber()
        let shown = Shown(first)
        #expect(shown.frame("sessions.result.\(betaRetry)") != nil)
        // The store records a newer attempt before the click: beta's retry moves from second to third.
        let refreshed = try adding(1, to: first)
        shown.show(refreshed)
        #expect(SessionRunsModel(snapshot: refreshed).recent.map(\.execution)[2] == betaRetry)
        #expect(shown.click("sessions.result.\(betaRetry)"))
        #expect(shown.navigation.item == Navigation.resultKey(betaRetry))
        // Two more while the result is open: it is no longer among the latest three.
        let later = try adding(3, to: first)
        #expect(!SessionRunsModel(snapshot: later).recent.contains { $0.execution == betaRetry })
        shown.navigation.returnFromResult()
        let model = SessionRunsModel(snapshot: later, focus: shown.navigation.item)
        #expect(model.recent.count == SessionRunsModel.recentLimit + 1)
        #expect(model.recent.last?.execution == betaRetry && model.selectedRecent == betaRetry)
        shown.show(later)
        #expect(shown.frame("sessions.recent.\(betaRetry)") != nil && shown.frame("sessions.recent.selected") != nil)
        // Gone from the store altogether: said, never another row selected in its place.
        var forgotten = later
        forgotten.results?.results.removeAll { $0.execution == betaRetry }
        let lost = SessionRunsModel(snapshot: forgotten, focus: shown.navigation.item)
        #expect(lost.focus == .missing(betaRetry) && lost.selectedRecent == nil)
        #expect(lost.recent.count == SessionRunsModel.recentLimit)
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func recentIdentityWordsReadInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let locale = Locale(identifier: language)
        let plain = RecoveryStrings.recentKeys.map { RecoveryStrings.text($0, bundle: bundle) }
        #expect(plain.allSatisfy { !$0.isEmpty && !$0.hasPrefix("recovery.") })
        #expect(Set(plain).count == plain.count)
        let model = SessionRunsModel(snapshot: try sameNumber())
        var unknown = try sameNumber()
        unknown.queue.items.removeAll()
        let anonymous = (unknown.results?.results ?? []).map { var result = $0; result.repository = nil; return result }
        unknown.results?.results = anonymous
        let missing = try #require(SessionRunsModel(snapshot: unknown).recent.first)
        let spoken = (model.recent + [missing]).map { RecoveryStrings.recentOpenSpoken($0, bundle: bundle, locale: locale) }
        #expect(Set(spoken).count == 4)
        #expect(spoken.allSatisfy { !$0.contains("%") && $0.contains("S-50") })
        #expect(spoken[0].contains("Badge export") && spoken[0].contains("example/alpha") && spoken[0].contains("1"))
        #expect(spoken[1].contains("Ledger export") && spoken[1].contains("example/beta") && spoken[1].contains("2"))
        #expect(spoken[3].contains(RecoveryStrings.text("recovery.recent.project.unknown", bundle: bundle))
            && spoken[3].contains(RecoveryStrings.text("recovery.recent.title.unknown", bundle: bundle)))
        // Back names Sessions as its sidebar does, in the same language.
        let sessions = try #require(SessionsStrings.resources.path(forResource: language, ofType: "lproj")
            .flatMap(Bundle.init(path:)))
        let back = WorkspaceStrings.backFromResult(to: Navigation.sessions, bundle: bundle)
        #expect(back == PolishSetupStrings.back(to: SessionsStrings.string("sessions.title", bundle: sessions), bundle: bundle))
        #expect(!back.contains("%"))
        // The list's heading counts none, one and many, including a returned fourth.
        let counts = [0, 1, 4].map { SessionStateStrings.recent($0, bundle: bundle, locale: locale) }
        #expect(counts.allSatisfy { !$0.isEmpty && !$0.contains("%") })
        #expect(Set(counts).count == 3 && counts[2].contains("4") && !counts[0].contains("0"))
    }
}
