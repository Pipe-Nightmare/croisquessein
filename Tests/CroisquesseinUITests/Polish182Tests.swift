import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let waitingState = Repository.fixture("state/polish-182.json")
private let sessionsState = Repository.fixture("state/workspace-147.json")
private let emptyState = Repository.fixture("state/empty.json")
/// beta/S-50's earlier Claude Code session, as the store recorded it.
private let earlierResult = "00000000-0000-4000-8000-000000000450"

private func snapshot(_ url: URL) throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: url))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func english() throws -> Bundle { try localisation("en") }

private func worker(_ item: String, in model: SessionRunsModel) throws -> SessionRunsModel.Worker {
    try #require(model.workers.first { $0.item == item })
}

/// The fixture with no workers: what an idle page draws beside its history.
private func idle(_ state: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
    var shown = state
    shown.sessions = SessionsState()
    return shown
}

/// One running session of beta/S-50 waiting for UI access since `since`, at `now`.
private func waiting(since: Date?, now: Date, kind: String? = "ui-gate") -> CroisquesseinSnapshot {
    var state = CroisquesseinSnapshot.empty
    state.now = now
    state.sessions = SessionsState(sessions: [
        LiveSession(item: "beta/S-50", provider: .codex, status: .running, startedAt: now.addingTimeInterval(-600),
                    lease: SessionLease(state: .waiting, kind: kind, since: since), run: "run-20261218T090000Z"),
    ])
    return state
}

/// `SessionsView` in a real AppKit window of `size`, laid out until it settles, with clicks.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let navigation: Navigation
    let shell: NSWindow
    let host: NSView

    init(_ state: CroisquesseinSnapshot, navigation: Navigation = Navigation(view: Navigation.sessions),
         size: CGSize = CGSize(width: 1100, height: 2000)) {
        self.navigation = navigation
        let root = SessionsView(snapshot: state)
            .environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe)
            .environment(\.drawsForCapture, true)
            .environment(\.timeZone, TimeZone(identifier: "UTC")!)
        let host = NSHostingView(rootView: AnyView(root))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        shell.setContentSize(size)
        self.host = host
        // A window that is not ordered in takes no clicks.
        shell.orderFront(nil)
        settle()
    }

    deinit { MainActor.assumeIsolated { shell.close() } }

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

/// S-182: active workers and idle Sessions read at a glance. In one run a worker that is working, one
/// waiting for UI access and one stopped each lead with their own state, apart from the run's; a wait
/// is timed only from a known start. Replaced sessions keep their output collapsed under how they
/// ended, with their result link, and a link to one opens it. An idle page says so once, centred, with
/// the latest stored attempts where there are any and an honest line where there are none.
@Suite @MainActor struct Polish182Tests {
    // MARK: Worker states

    @Test func oneRunDistinguishesWorkingWaitingForUIAccessAndStopped() throws {
        let bundle = try english()
        let model = SessionRunsModel(snapshot: try snapshot(waitingState))
        // The run is running while one of its workers waits and another has stopped.
        #expect(model.runs.map(\.state) == [.running])
        #expect(model.runs.first?.workers.map(\.activity) == [.waiting, .working, .stopped])
        let beta = try worker("beta/S-50", in: model)
        #expect(beta.waitKind == "ui-gate" && beta.waited == 4 * 60)
        #expect(SessionStateStrings.headline(beta, bundle: bundle, locale: Locale(identifier: "en"))
            == "Waiting for UI access, 4 minutes so far")
        let alpha = try worker("alpha/S-41", in: model)
        #expect(alpha.waitKind == nil && alpha.waited == nil)
        #expect(SessionStateStrings.headline(alpha, bundle: bundle) == "Working")
        let parked = try worker("alpha/S-77", in: model)
        #expect(SessionStateStrings.headline(parked, bundle: bundle) == "Stopped and parked")
        // Without a recorded start the wait is named but never timed.
        let untimed = try worker("beta/S-50", in: SessionRunsModel(snapshot: try snapshot(sessionsState)))
        #expect(untimed.activity == .waiting && untimed.waited == nil)
        #expect(SessionStateStrings.headline(untimed, bundle: bundle) == "Waiting for UI access")
    }

    @Test func aWaitIsTimedFromItsKnownStartByTheSnapshotsClock() throws {
        let bundle = try english()
        let locale = Locale(identifier: "en")
        let clock = ManualClock()
        let since = clock.now
        clock.advance(by: .seconds(30))
        let fresh = try worker("beta/S-50", in: SessionRunsModel(snapshot: waiting(since: since, now: clock.now)))
        #expect(fresh.waited == 30)
        #expect(SessionStateStrings.headline(fresh, bundle: bundle, locale: locale)
            == "Waiting for UI access, under a minute so far")
        clock.advance(by: .seconds(61 * 60 - 30))
        let long = try worker("beta/S-50", in: SessionRunsModel(snapshot: waiting(since: since, now: clock.now)))
        #expect(abs((long.waited ?? 0) - 61 * 60) < 0.001)
        #expect(SessionStateStrings.headline(long, bundle: bundle, locale: locale)
            == "Waiting for UI access, 1 hour, 1 minute so far")
        // A start after the snapshot's moment, or no moment at all, is not a wait to time.
        let ahead = waiting(since: clock.now.addingTimeInterval(60), now: clock.now)
        #expect(try worker("beta/S-50", in: SessionRunsModel(snapshot: ahead)).waited == nil)
        var timeless = waiting(since: since, now: clock.now)
        timeless.now = nil
        #expect(try worker("beta/S-50", in: SessionRunsModel(snapshot: timeless)).waited == nil)
        // Other leases name what they guard; an unnamed one says only that it waits.
        let build = try worker("beta/S-50", in: SessionRunsModel(snapshot: waiting(since: nil, now: clock.now, kind: "build")))
        #expect(SessionStateStrings.headline(build, bundle: bundle) == "Waiting for the build lease")
        let other = try worker("beta/S-50", in: SessionRunsModel(snapshot: waiting(since: nil, now: clock.now, kind: "sim")))
        #expect(SessionStateStrings.headline(other, bundle: bundle, locale: locale) == "Waiting for the sim lease")
        for kind in [nil, ""] as [String?] {
            let unnamed = try worker("beta/S-50", in: SessionRunsModel(snapshot: waiting(since: nil, now: clock.now, kind: kind)))
            #expect(unnamed.waitKind == nil)
            #expect(SessionStateStrings.headline(unnamed, bundle: bundle) == "Waiting for a lease")
        }
    }

    @Test func aLeaseStartRoundTripsAndOlderStateFilesStillRead() throws {
        let state = try snapshot(waitingState)
        let lease = try #require(state.sessions.sessions.first?.lease)
        #expect(lease == SessionLease(state: .waiting, kind: "ui-gate",
                                      since: try Date("2026-12-18T09:56:00Z", strategy: .iso8601)))
        let encoded = try JSONEncoder().encode(state.sessions)
        #expect(String(decoding: encoded, as: UTF8.self).contains("\"since\":\"2026-12-18T09:56:00Z\""))
        #expect(try JSONDecoder().decode(SessionsState.self, from: encoded) == state.sessions)
        #expect(try snapshot(sessionsState).sessions.sessions.first?.lease.since == nil)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(SessionLease.self, from: Data(#"{"state":"waiting","since":"soon"}"#.utf8))
        }
    }

    @Test func theWaitReasonLeadsBeforeAnyEarlierOutput() throws {
        let shown = Shown(try snapshot(waitingState))
        let headline = try #require(shown.frame("sessions.headline.beta/S-50"))
        let tail = try #require(shown.frame("sessions.tail.beta/S-50"))
        let earlier = try #require(shown.workerEarlier(in: SessionRunsModel(snapshot: try snapshot(waitingState))))
        let toggle = try #require(shown.frame("sessions.earlier.toggle.\(earlier)"))
        #expect(headline.maxY <= tail.minY && tail.maxY <= toggle.minY)
        // Earlier output starts collapsed under its reason.
        #expect(shown.frame("sessions.earlier.output.\(earlier)") == nil)
        #expect(shown.frame("sessions.result.\(earlierResult)") != nil)
    }

    @Test func narrowCardsWrapTheirControlsRatherThanClipThem() throws {
        let state = try snapshot(waitingState)
        let wide = Shown(state, size: CGSize(width: 1280, height: 2000))
        let narrow = Shown(state, size: CGSize(width: 760, height: 2400))
        for item in ["beta/S-50", "alpha/S-41", "alpha/S-77"] {
            for part in ["sessions.stop.\(item)", "sessions.open.\(item)"] {
                let full = try #require(wide.frame(part))
                let fitted = try #require(narrow.frame(part))
                // Each button keeps its whole width and stays inside the window.
                #expect(abs(fitted.width - full.width) < 1, "\(part)")
                #expect(fitted.maxX <= 760, "\(part)")
            }
            // Narrow, the buttons move below the item rather than squeezing it.
            let headline = try #require(narrow.frame("sessions.headline.\(item)"))
            #expect(try #require(narrow.frame("sessions.stop.\(item)")).maxY <= headline.minY)
        }
        let link = try #require(narrow.frame("sessions.result.\(earlierResult)"))
        #expect(abs(link.width - (wide.frame("sessions.result.\(earlierResult)")?.width ?? 0)) < 1)
    }

    // MARK: Earlier sessions

    @Test func anEarlierSessionOpensAndClosesUnderItsHandOffAndKeepsItsLinks() throws {
        let state = try snapshot(waitingState)
        let model = SessionRunsModel(snapshot: state)
        let beta = try worker("beta/S-50", in: model)
        let earlier = try #require(beta.earlier.first)
        #expect(earlier.exit == "limit reached" && earlier.handedTo == .codex && earlier.result == earlierResult)
        #expect(!EarlierOutput().isOpen(earlier.id, focus: nil, worker: beta.id))
        #expect(EarlierOutput(open: [earlier.id]).isOpen(earlier.id, focus: nil, worker: beta.id))
        let shown = Shown(state)
        #expect(shown.click("sessions.earlier.toggle.\(earlier.id)"))
        let output = try #require(shown.frame("sessions.earlier.output.\(earlier.id)"))
        #expect(output.minY >= (shown.frame("sessions.earlier.toggle.\(earlier.id)")?.maxY ?? .infinity))
        #expect(shown.click("sessions.earlier.toggle.\(earlier.id)"))
        #expect(shown.frame("sessions.earlier.output.\(earlier.id)") == nil)
        // Its result opens exactly that attempt in Results.
        #expect(shown.click("sessions.result.\(earlierResult)"))
        #expect(shown.navigation.view == Navigation.projects)
        #expect(shown.navigation.item == Navigation.resultKey(earlierResult))
    }

    @Test func aLinkToAnEarlierAttemptOpensItsOutput() throws {
        let state = try snapshot(waitingState)
        let key = Navigation.resultKey(earlierResult)
        let model = SessionRunsModel(snapshot: state, focus: key)
        let beta = try worker("beta/S-50", in: model)
        let earlier = try #require(beta.earlier.first)
        #expect(model.focus == .attempt(earlier.id, worker: beta.id))
        #expect(EarlierOutput().isOpen(earlier.id, focus: model.focus, worker: beta.id))
        let shown = Shown(state, navigation: Navigation(view: Navigation.sessions, item: key))
        #expect(shown.frame("sessions.earlier.output.\(earlier.id)") != nil)
    }

    // MARK: Idle

    @Test func anIdlePageBesideHistoryOffersTheLatestAttemptsCentred() throws {
        let state = idle(try snapshot(sessionsState))
        let model = SessionRunsModel(snapshot: state)
        // Its booked start stays apart; no worker is on the page.
        #expect(model.runs.isEmpty && model.scheduled != nil)
        #expect(model.recent.map(\.execution) == [
            "00000000-0000-4000-8000-000000000451", earlierResult, "00000000-0000-4000-8000-000000000477",
        ])
        let shown = Shown(state, size: CGSize(width: 900, height: 900))
        let page = try #require(shown.frame("sessions.empty"))
        let title = try #require(shown.frame("sessions.empty.title"))
        #expect(abs(title.midX - page.midX) < 1)
        // Idle is said once: no running count beside the title.
        #expect(shown.frame("sessions.running") == nil)
        let rows = model.recent.compactMap { shown.frame("sessions.recent.\($0.execution)") }
        #expect(rows.count == 3)
        #expect(Set(model.recent.compactMap { shown.frame("sessions.result.\($0.execution)")?.maxX.rounded() }).count == 1)
        #expect(shown.frame("sessions.history") != nil)
        #expect(SessionStateStrings.idle(hasHistory: true, bundle: try english()).contains("latest attempts"))
        #expect(shown.click("sessions.result.\(earlierResult)"))
        #expect(shown.navigation.item == Navigation.resultKey(earlierResult))
    }

    @Test func anIdlePageWithoutHistorySaysSoHonestly() throws {
        let state = try snapshot(emptyState)
        let model = SessionRunsModel(snapshot: state)
        #expect(model.isIdle && model.recent.isEmpty)
        let shown = Shown(state, size: CGSize(width: 700, height: 600))
        #expect(shown.frame("sessions.empty") != nil)
        #expect(shown.frame("sessions.history") == nil)
        #expect(shown.frame("sessions.running") == nil)
        #expect(SessionStateStrings.idle(hasHistory: false, bundle: try english())
            == "No worker is running on this Mac, and none has run yet. Workers appear here when a run starts.")
        // Ten stored attempts still list only the latest few.
        var many = state
        let base = try #require(try snapshot(sessionsState).results?.results.first)
        many.results = ResultHistory(results: (0..<10).map { index in
            var result = base
            result.execution = String(format: "00000000-0000-4000-8000-%012d", index)
            result.endedAt = base.endedAt.addingTimeInterval(Double(index) * 60)
            return result
        })
        #expect(SessionRunsModel(snapshot: many).recent.map(\.execution).first
            == "00000000-0000-4000-8000-000000000009")
        #expect(SessionRunsModel(snapshot: many).recent.count == SessionRunsModel.recentLimit)
        // A running page shows its count.
        #expect(Shown(try snapshot(waitingState)).frame("sessions.running") != nil)
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func statesAndIdleWordsReadInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let locale = Locale(identifier: language)
        let plain = SessionStateStrings.keys.filter { !SessionStateStrings.counted.contains($0) }
            .map { SessionStateStrings.text($0, bundle: bundle) }
        #expect(plain.allSatisfy { !$0.isEmpty && !$0.hasPrefix("followup.") })
        #expect(Set(plain).count == plain.count)
        for counted in [
            [0, 1, 2].map { SessionStateStrings.showEarlier($0, bundle: bundle, locale: locale) },
            [0, 1, 2].map { SessionStateStrings.recent($0, bundle: bundle, locale: locale) },
        ] {
            #expect(counted.allSatisfy { !$0.isEmpty && !$0.hasPrefix("followup.") && !$0.contains("%") })
            #expect(!counted[0].contains("0") && counted[2].contains("2"))
            #expect(Set(counted).count == 3)
        }
        let model = SessionRunsModel(snapshot: try snapshot(waitingState))
        let headlines = try ["beta/S-50", "alpha/S-41", "alpha/S-77"].map {
            SessionStateStrings.headline(try worker($0, in: model), bundle: bundle, locale: locale)
        }
        #expect(Set(headlines).count == 3)
        #expect(headlines[0].contains(SessionStateStrings.text("followup.sessions.waiting.ui", bundle: bundle)))
        #expect(headlines[0].contains("4") && !headlines[0].contains("%"))
        let spoken = SessionStateStrings.earlierSpoken(item: "beta/S-50", account: "Claude Code", bundle: bundle,
                                                       locale: locale)
        #expect(spoken.contains("beta/S-50") && spoken.contains("Claude Code"))
    }
}

extension Shown {
    /// beta/S-50's earlier session, by its execution.
    func workerEarlier(in model: SessionRunsModel) -> String? {
        model.workers.first { $0.item == "beta/S-50" }?.earlier.first?.id
    }
}
