import CroisquesseinRemote
import CroisquesseinTestSupport
import Darwin
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let liveState = Repository.fixture("state/sessions-live.json")
private let english = Locale(identifier: "en")

private func snapshot(_ url: URL = liveState) throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: url))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(SessionsStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

private func model(_ url: URL = liveState) throws -> SessionsViewModel {
    let state = try snapshot(url)
    return SessionsViewModel(sessions: state.sessions, now: state.now)
}

/// Records every stop it is asked for.
private actor RecordingActions: SessionActions {
    private(set) var stops: [String] = []
    func stopCleanly(item: String, provider: Provider) async { stops.append("\(item) on \(provider.rawValue)") }
}

/// Records every folder it is asked to open, instead of opening Finder.
private final class RecordingOpener: WorktreeOpener, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [URL] = []
    var opened: [URL] { lock.withLock { stored } }
    func open(_ folder: URL) { lock.withLock { stored.append(folder) } }
}

/// Records the signals a session is sent.
private final class Signals: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Int32] = []
    var sent: [Int32] { lock.withLock { stored } }
    func append(_ signal: Int32) { lock.withLock { stored.append(signal) } }
}

@Suite struct SessionsViewModelTests {
    // MARK: A row

    @Test func aRowHoldsItemAccountElapsedTokensDiffstatAndLease() throws {
        let row = try #require(try model().row("S-36"))
        let en = try localisation("en")
        #expect(row.item == "S-36")
        #expect(row.provider == .claudeCode)
        #expect(row.name == "Claude Code")
        #expect(row.hue == Palette.accountClaudeCode)
        // 09:12 to the snapshot's 10:00.
        #expect(row.elapsed == TimeInterval(48 * 60))
        #expect(row.elapsedText(bundle: en, locale: english) == "48 minutes")
        #expect(row.tokens == 182_340)
        #expect(row.tokensText(bundle: en, locale: english) == "182,340")
        #expect(row.diffstat == RemoteSessionsState.Diffstat(files: 4, insertions: 156, deletions: 12))
        #expect(row.filesText(bundle: en, locale: english) == "4 files")
        #expect(row.linesText == "+156 \u{2212}12")
        #expect(row.lease == RemoteSessionsState.Lease(state: .holding, kind: "build"))
        #expect(row.lease.text(bundle: en, locale: english) == "Holding the build lease")
        #expect(row.worktree?.path == "/Users/example/Worktrees/croisquessein/feat-s-36-decision-log")
        #expect(try model().row("S-23")?.hue == Palette.accountCodex)
    }

    @Test func rowsKeepTheEngineOrderNewestFirst() throws {
        #expect(try model().rows.map(\.item) == ["S-36", "S-23", "S-31", "S-15"])
        #expect(try model().runningCount == 2)
    }

    @Test func anEndedSessionsElapsedRunsToItsEndAndARunningOneToNow() throws {
        let parked = try #require(try model().row("S-31"))
        #expect(parked.elapsed == TimeInterval(36 * 60))
        let finished = try #require(try model().row("S-15"))
        #expect(finished.elapsedText(bundle: try localisation("en"), locale: english) == "1 hour, 12 minutes")
    }

    @Test func withoutANowTheLatestRecordedMomentStandsIn() throws {
        var state = try snapshot()
        state.now = nil
        let model = SessionsViewModel(sessions: state.sessions)
        // The latest moment recorded is S-23's start at 09:38.
        #expect(model.row("S-23")?.elapsed == TimeInterval(0))
        #expect(model.row("S-36")?.elapsed == TimeInterval(26 * 60))
        #expect(model.row("S-31")?.elapsed == TimeInterval(36 * 60))
    }

    @Test func unrecordedFiguresSayNotRecordedAndAShortRunSaysUnderAMinute() throws {
        let en = try localisation("en")
        let sessions = SessionsState(sessions: [
            LiveSession(item: "S-40", provider: .codex, status: .running),
            LiveSession(item: "S-41", provider: .codex, status: .running, startedAt: date("2026-12-11T09:59:30Z"),
                        tokens: 0, diffstat: SessionDiffstat(files: 0)),
        ])
        let model = SessionsViewModel(sessions: sessions, now: date("2026-12-11T10:00:00Z"))
        let bare = try #require(model.row("S-40"))
        #expect(bare.elapsed == nil)
        #expect(bare.elapsedText(bundle: en, locale: english) == "Not recorded")
        #expect(bare.tokensText(bundle: en, locale: english) == "Not recorded")
        #expect(bare.filesText(bundle: en, locale: english) == "Not recorded")
        #expect(bare.linesText == nil)
        #expect(bare.lease == .none)
        #expect(bare.lease.text(bundle: en, locale: english) == "No lease")
        #expect(bare.worktree == nil)
        let fresh = try #require(model.row("S-41"))
        #expect(fresh.elapsedText(bundle: en, locale: english) == "Under a minute")
        #expect(fresh.tokensText(bundle: en, locale: english) == "0")
        #expect(fresh.filesText(bundle: en, locale: english) == "No changes")
        #expect(fresh.linesText == nil)
    }

    @Test func aResumedItemsTwoSessionsAreTwoRows() {
        let sessions = SessionsState(sessions: [
            LiveSession(item: "S-22", provider: .codex, status: .running),
            LiveSession(item: "S-22", provider: .claudeCode, status: .stopped),
        ])
        let rows = SessionsViewModel(sessions: sessions).rows
        #expect(rows.count == 2)
        #expect(Set(rows.map(\.id)).count == 2)
    }

    // MARK: Breathing

    @Test(arguments: [
        (LiveSession.Status.running, true),
        (.stopped, false),
        (.parked, false),
        (.finished, false),
    ])
    func breathingIsOnOnlyForARunningSession(status: LiveSession.Status, breathes: Bool) throws {
        let sessions = SessionsState(sessions: [LiveSession(item: "S-35", provider: .claudeCode, status: status)])
        let row = try #require(SessionsViewModel(sessions: sessions).rows.first)
        #expect(row.breathes == breathes)
        // The mark the row draws at the top of a breath: a halo only while it breathes.
        let breath = Motion.breathe(0.5, live: row.breathes)
        #expect((breath.haloOpacity > 0) == breathes)
        #expect(breathes || breath == .still)
    }

    @Test func theFixturesRunningRowBreathesAndItsWaitingRowKeepsStill() throws {
        let model = try model()
        #expect(model.row("S-36")?.breathes == true)
        #expect(model.row("S-23")?.status == .running)
        #expect(model.row("S-23")?.breathes == false)
        #expect(model.rows.filter(\.breathes).map(\.item) == ["S-36"])
    }

    @Test func eachStatusIsASymbolARoleAndAWord() throws {
        let en = try localisation("en")
        let marks = RemoteSessionsState.Status.allCases.map(\.mark)
        #expect(marks.map { $0.word(bundle: en) } == ["Running", "Stopped", "Parked", "Finished"])
        #expect(Set(marks.map(\.symbol)).count == marks.count)
        #expect(RemoteSessionsState.Status.running.mark.role == StatusRole.running.role)
        #expect(RemoteSessionsState.Status.parked.mark.role == StatusRole.failed.role)
    }

    // MARK: Lease

    @Test func aSessionWaitingOnALeaseShowsTheWaitingWordAndWhatItWaitsFor() throws {
        let row = try #require(try model().row("S-23"))
        #expect(row.lease.state == .waiting)
        #expect(row.lease.mark.role == StatusRole.waiting.role)
        #expect(row.lease.mark.symbol == StatusRole.waiting.symbol)
        #expect(row.lease.text(bundle: try localisation("en"), locale: english) == "Waiting for the build lease")
    }

    @Test func anUnnamedLeaseStillSaysHoldingOrWaiting() throws {
        let en = try localisation("en")
        #expect(RemoteSessionsState.Lease(state: .waiting).text(bundle: en, locale: english) == "Waiting for a lease")
        #expect(RemoteSessionsState.Lease(state: .holding, kind: "").text(bundle: en, locale: english) == "Holding a lease")
    }

    // MARK: Actions

    @Test func stopCleanlyCallsTheCleanStopForThatSessionExactlyOnce() async throws {
        let actions = RecordingActions()
        let row = try #require(try model().row("S-23"))
        await SessionsViewModel.stop(row, with: actions)
        #expect(await actions.stops == ["S-23 on codex"])
    }

    @Test func stopCleanlyLeavesASessionThatIsNotRunningAlone() async throws {
        let actions = RecordingActions()
        for item in ["S-31", "S-15"] {
            let row = try #require(try model().row(item))
            #expect(!row.canStop)
            await SessionsViewModel.stop(row, with: actions)
        }
        #expect(await actions.stops.isEmpty)
    }

    @Test func theEngineStopIsTheAdaptersCleanStopOfThatSession() async throws {
        let signals = Signals()
        let session = AgentSession(
            item: "S-36", processGroup: 4242, events: AsyncStream { $0.finish() },
            signal: { signals.append($0) }, exit: { SessionExit(status: 0, signal: nil, stderr: "") })
        let adapter = ClaudeAdapter(
            executable: URL(fileURLWithPath: "/usr/bin/false"),
            runner: FakeProcessRunner { _ in FakeProcessRunner.Script() },
            clock: ManualClock(now: date("2026-12-11T10:00:00Z")), environment: [:])
        let asked = Signals()
        let actions = SessionEngineActions(
            session: { item in item == "S-36" ? session : nil },
            adapter: { provider in
                asked.append(provider == .claudeCode ? 1 : 2)
                return provider == .claudeCode ? adapter : nil
            })
        await actions.stopCleanly(item: "S-36", provider: .claudeCode)
        // S-18's clean stop interrupts the session's own group, and it exits within the grace.
        #expect(signals.sent == [SIGINT])
        // No live session for the item: nothing is stopped, and no adapter is asked for.
        await actions.stopCleanly(item: "S-99", provider: .claudeCode)
        // No adapter for the account: nothing is stopped.
        await actions.stopCleanly(item: "S-36", provider: .codex)
        #expect(signals.sent == [SIGINT])
        #expect(asked.sent == [1, 2])
    }

    @Test func openWorktreeCallsTheOpenerWithThatSessionsPath() throws {
        let opener = RecordingOpener()
        SessionsViewModel.openWorktree(try #require(try model().row("S-23")), with: opener)
        #expect(opener.opened.map(\.path) == ["/Users/example/Worktrees/croisquessein/feat-s-23-stuck-session-parked"])
        #expect(opener.opened.first?.hasDirectoryPath == true)
        // A session with no worktree recorded opens nothing.
        let bare = try #require(SessionsViewModel(sessions: SessionsState(sessions: [
            LiveSession(item: "S-40", provider: .codex, status: .running),
        ])).rows.first)
        SessionsViewModel.openWorktree(bare, with: opener)
        #expect(opener.opened.count == 1)
    }

    // MARK: Tail

    @Test func theTailShowsAtMostTheConfiguredLines() throws {
        let state = try snapshot()
        let model = SessionsViewModel(sessions: state.sessions, now: state.now)
        let row = try #require(model.row("S-36"))
        #expect(model.tailLines == SessionsViewModel.defaultTailLines)
        #expect(row.tail.count == 3)
        // The newest lines, oldest first, exactly as printed.
        #expect(row.tail.last == "✔ Suite DecisionLogViewModelTests passed after 0.412 seconds")
        #expect(row.tail.first == "Editing Tests/CroisquesseinUITests/DecisionLogViewModelTests.swift")
        let two = SessionsViewModel(sessions: state.sessions, now: state.now, tailLines: 2)
        #expect(two.row("S-36")?.tail == Array(state.sessions.sessions[0].tail.suffix(2)))
        // A shorter tail is shown whole, and at least one line is always kept.
        #expect(two.row("S-15")?.tail == ["Pushed feat/s-15-config-view", "landed"])
        #expect(SessionsViewModel(sessions: state.sessions, tailLines: 0).row("S-36")?.tail.count == 1)
    }

    // MARK: State

    @Test func aStateFileWithOnlyItemProviderAndStatusStillDecodes() throws {
        let state = try snapshot(Repository.fixture("state/menubar-running.json"))
        let first = try #require(state.sessions.sessions.first)
        #expect(first == LiveSession(item: "S-14", provider: .codex, status: .running))
        #expect(first.lease == .none)
        #expect(first.tail.isEmpty)
    }

    @Test func aSessionRoundTripsThroughItsJSON() throws {
        let state = try snapshot()
        let data = try JSONEncoder().encode(state)
        #expect(try CroisquesseinSnapshot.decode(from: data) == state)
        let bare = try JSONEncoder().encode(LiveSession(item: "S-40", provider: .codex, status: .running))
        let text = String(decoding: bare, as: UTF8.self)
        #expect(!text.contains("lease") && !text.contains("tail"))
    }

    @Test func aBadStartTimeNamesItsField() throws {
        let json = #"{"version": 1, "sessions": {"sessions": [{"item": "S-1", "provider": "codex", "status": "running", "startedAt": "soon"}]}}"#
        #expect(throws: SnapshotDecodingError.self) { try CroisquesseinSnapshot.decode(from: Data(json.utf8)) }
        do {
            _ = try CroisquesseinSnapshot.decode(from: Data(json.utf8))
        } catch {
            #expect(error.field == "sessions.sessions[0].startedAt")
        }
    }

    // MARK: Strings

    @Test func everySessionsStringHasAllFiveLocales() throws {
        let catalog = Repository.url("Sources/CroisquesseinRemoteUI/Resources/Sessions.xcstrings")
        #expect(try missingValues(in: catalog).isEmpty)
        let keys = [
            "sessions.title", "sessions.empty", "sessions.empty.detail", "sessions.status.running",
            "sessions.status.stopped", "sessions.status.parked", "sessions.status.finished",
            "sessions.label.elapsed", "sessions.label.tokens", "sessions.label.changes", "sessions.label.output",
            "sessions.elapsed.underMinute", "sessions.unknown", "sessions.changes.none", "sessions.lease.none",
            "sessions.lease.holding.unnamed", "sessions.lease.waiting.unnamed", "sessions.tail.empty",
            "sessions.action.stop", "sessions.action.open", "sessions.action.unavailable", "sessions.action.noWorktree",
            "sessions.remote.empty", "sessions.remote.empty.detail", "sessions.remote.stale",
        ]
        for locale in requiredLocales {
            let bundle = try localisation(locale)
            for key in keys {
                let value = SessionsStrings.string(key, bundle: bundle)
                #expect(value != key && !value.isEmpty, "\(locale): \(key)")
            }
            let words = RemoteSessionsState.Status.allCases.map { $0.mark.word(bundle: bundle) }
            #expect(Set(words).count == words.count, "\(locale): \(words)")
            let waiting = RemoteSessionsState.Lease(state: .waiting, kind: "build").text(bundle: bundle, locale: Locale(identifier: locale))
            #expect(waiting.contains("build"), "\(locale): \(waiting)")
        }
    }

    @Test(arguments: [
        ("en", "1 file", "2 running"),
        ("de", "1 Datei", "2 laufen"),
        ("es", "1 archivo", "2 en curso"),
        ("fr", "1 fichier", "2 en cours"),
        ("ja", "1件のファイル", "2件実行中"),
    ])
    func countsTakeEachLocalesPlurals(locale: String, oneFile: String, twoRunning: String) throws {
        let bundle = try localisation(locale)
        let row = try #require(SessionsViewModel(sessions: SessionsState(sessions: [
            LiveSession(item: "S-31", provider: .codex, status: .running, diffstat: SessionDiffstat(files: 1, insertions: 8)),
        ])).rows.first)
        #expect(row.filesText(bundle: bundle, locale: Locale(identifier: locale)) == oneFile)
        #expect(SessionsStrings.runningCount(2, bundle: bundle, locale: Locale(identifier: locale)) == twoRunning)
    }

    // MARK: Remote

    private func remote(_ state: CroisquesseinSnapshot) -> RemoteSessionsState {
        RemoteSessionsState(snapshot: state, host: StudioIdentity(version: StudioClient.version, name: "Studio"))
    }

    @Test func aRemoteRowShowsTheSameSessionWithoutOutputWorktreeOrControls() throws {
        let state = try snapshot()
        let local = SessionsViewModel(sessions: state.sessions, now: state.now)
        let received = try JSONDecoder().decode(RemoteSessionsState.self, from: JSONEncoder().encode(remote(state)))
        let model = SessionsViewModel(remote: received)
        let en = try localisation("en")
        #expect(model.isRemote && !model.showsLocalDetail && local.showsLocalDetail)
        // Only the finished session stays behind; the running ones and the parked one cross over.
        #expect(model.rows.map(\.item) == ["S-36", "S-23", "S-31"])
        #expect(model.runningCount == local.runningCount)
        for item in ["S-36", "S-23", "S-31"] {
            let mine = try #require(local.row(item)), theirs = try #require(model.row(item))
            #expect(theirs.id == mine.id)
            #expect(theirs.provider == mine.provider && theirs.status == mine.status && theirs.lease == mine.lease)
            #expect(theirs.elapsedText(bundle: en, locale: english) == mine.elapsedText(bundle: en, locale: english))
            #expect(theirs.tokensText(bundle: en, locale: english) == mine.tokensText(bundle: en, locale: english))
            #expect(theirs.filesText(bundle: en, locale: english) == mine.filesText(bundle: en, locale: english))
            #expect(theirs.linesText == mine.linesText)
            #expect(theirs.tail.isEmpty && theirs.worktree == nil && !mine.tail.isEmpty && mine.worktree != nil)
        }
        let row = try #require(model.row("S-23"))
        #expect(row.lease.text(bundle: en, locale: english) == "Waiting for the build lease")
        // Without a worktree, Open worktree has nothing to reveal.
        let opener = RecordingOpener()
        SessionsViewModel.openWorktree(row, with: opener)
        #expect(opener.opened.isEmpty)
    }

    @Test func emptyAndStaleRemoteStatesHaveTheirOwnWordsInEveryLocale() throws {
        let host = StudioIdentity(version: StudioClient.version, name: "Studio")
        let empty = SessionsViewModel(remote: RemoteSessionsState(snapshot: CroisquesseinSnapshot(), host: host))
        let local = SessionsViewModel(sessions: SessionsState())
        #expect(empty.rows.isEmpty && empty.runningCount == 0)
        for locale in requiredLocales {
            let bundle = try localisation(locale)
            let remoteText = empty.emptyText(bundle: bundle), localText = local.emptyText(bundle: bundle)
            #expect(remoteText.title == SessionsStrings.string("sessions.remote.empty", bundle: bundle))
            #expect(remoteText.detail == SessionsStrings.string("sessions.remote.empty.detail", bundle: bundle))
            #expect(remoteText.title != localText.title && remoteText.detail != localText.detail, "\(locale)")
            let stale = SessionsStrings.string("sessions.remote.stale", bundle: bundle)
            #expect(stale != "sessions.remote.stale" && stale != RemoteText.stale.text(remoteLocalisation(locale)), "\(locale)")
            #expect(RemoteText.view.text(remoteLocalisation(locale)) != "remote.view", "\(locale)")
        }
    }

    private func remoteLocalisation(_ locale: String) -> Bundle? {
        BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:))
    }

    @MainActor @Test func theRemoteSessionsCaptureDrawsActiveEmptyAndStaleInBothAppearances() throws {
        #expect(ViewCatalog.names.contains("remote-sessions") && ViewCatalog.names.contains("remote-sessions-stale"))
        #expect(!ViewCatalog.mainViews.map(\.name).contains("remote-sessions"))
        let state = try snapshot()
        var empty = state
        empty.sessions = SessionsState()
        let size = CGSize(width: 1120, height: 680)
        var frames: [CaptureBitmap] = []
        for (view, snapshot) in [("remote-sessions", state), ("remote-sessions", empty), ("remote-sessions-stale", state)] {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(view: view, snapshot: snapshot, appearance: appearance, size: size)))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }

    // MARK: Capture

    @MainActor @Test func theSessionsViewIsInTheCatalogAndTheSidebar() throws {
        #expect(ViewCatalog.names.contains("sessions"))
        #expect(ViewCatalog.mainViews.map(\.name).contains("sessions"))
    }

    @MainActor @Test func theCapturePairIsDarkSurfacedAndLightSurfacedAndTheMarkMovesAcrossTheStrip() throws {
        let state = try snapshot()
        let size = CGSize(width: 1280, height: 800)
        let dark = try #require(Capture.render(view: "sessions", snapshot: state, appearance: .dark, size: size))
        let light = try #require(Capture.render(view: "sessions", snapshot: state, appearance: .light, size: size))
        #expect(dark != light)
        let rest = try #require(Capture.render(view: "sessions", snapshot: state, appearance: .dark, size: size, phase: 0))
        let peak = try #require(Capture.render(view: "sessions", snapshot: state, appearance: .dark, size: size, phase: 0.5))
        let loop = try #require(Capture.render(view: "sessions", snapshot: state, appearance: .dark, size: size, phase: 1))
        // The breath moves the frame, and comes back to rest at the loop's seam.
        #expect(rest != peak)
        #expect(rest == loop)
        // With nothing breathing, no frame differs.
        var still = state
        still.sessions.sessions = state.sessions.sessions.filter { $0.item != "S-36" }
        let a = try #require(Capture.render(view: "sessions", snapshot: still, appearance: .dark, size: size, phase: 0))
        let b = try #require(Capture.render(view: "sessions", snapshot: still, appearance: .dark, size: size, phase: 0.5))
        #expect(a == b)
    }
}
