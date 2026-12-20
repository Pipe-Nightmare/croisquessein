import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-159.json")

/// The fixture, with each `(old, new)` text replaced first.
private func workspace(_ edits: [(String, String)] = []) throws -> CroisquesseinSnapshot {
    var text = try String(contentsOf: workspaceState, encoding: .utf8)
    for (old, new) in edits {
        #expect(text.contains(old), "\(old)")
        text = text.replacingOccurrences(of: old, with: new)
    }
    return try CroisquesseinSnapshot.decode(from: Data(text.utf8))
}

/// The remote package's own tables, where the remote rows' strings live.
private func remoteLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func code() throws -> String {
    try Enrollment(address: StudioAddress(ip: "127.0.0.1", port: 7482), pin: Data(repeating: 1, count: 32),
                   client: UUID(), secret: Data(repeating: 2, count: 32)).code()
}

/// S-91's session replaced by a later execution of the same item, on the same account: the first
/// ends, the second starts a minute before the fixture's "now".
private let replaced: [(String, String)] = [
    ("\"item\": \"S-91\", \"provider\": \"claude-code\", \"status\": \"running\", \"startedAt\": \"2026-12-18T15:12:00Z\"",
     "\"item\": \"S-91\", \"provider\": \"claude-code\", \"status\": \"running\", \"startedAt\": \"2026-12-18T15:59:00Z\""),
]

/// The Studio behind one fake connection, serving the fixture through its own projections. Each
/// action takes the next answer (none left: still under way); `hold` keeps the first back until
/// `release()`. Its Sessions read carries the reader's stop records the test gives it.
private actor Studio: StudioConnecting, StudioBoardReading, StudioSessionsReading, StudioAccountsReading, StudioActing {
    var snapshot: CroisquesseinSnapshot
    var failure: RemoteFailure?
    var stops: [RemoteSessionsState.StopReceipt] = []
    var answers: [Result<RemoteActionReceipt.Result, RemoteFailure>] = []
    var hold = false
    private var held: CheckedContinuation<Void, Never>?
    private(set) var sent: [RemoteActionRequest] = []

    init(_ snapshot: CroisquesseinSnapshot) { self.snapshot = snapshot }

    func fail(_ failure: RemoteFailure?) { self.failure = failure }
    func serve(_ snapshot: CroisquesseinSnapshot) { self.snapshot = snapshot }
    func record(_ stops: [RemoteSessionsState.StopReceipt]) { self.stops = stops }
    func answer(_ answers: [Result<RemoteActionReceipt.Result, RemoteFailure>], hold: Bool = false) {
        self.answers = answers
        self.hold = hold
    }
    func release() { held?.resume() }

    func connect(_ enrollment: Enrollment) throws -> StudioIdentity {
        if let failure { throw failure }
        return Workspace159.host
    }
    func board(_ enrollment: Enrollment) throws -> RemoteBoardState {
        if let failure { throw failure }
        return Workspace159.reads(snapshot).board
    }
    func sessions(_ enrollment: Enrollment) throws -> RemoteSessionsState {
        if let failure { throw failure }
        return RemoteSessionsState(snapshot: snapshot, host: Workspace159.host, stops: stops)
    }
    func accounts(_ enrollment: Enrollment) throws -> RemoteAccountsState {
        if let failure { throw failure }
        return Workspace159.reads(snapshot).accounts
    }
    func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) async throws -> RemoteActionReceipt {
        sent.append(request)
        if hold {
            hold = false
            await withCheckedContinuation { held = $0 }
        }
        guard !answers.isEmpty else {
            return RemoteActionReceipt(host: Workspace159.host, request: request.id, result: .pending)
        }
        return RemoteActionReceipt(host: Workspace159.host, request: request.id, result: try answers.removeFirst().get())
    }
}

@MainActor private func connected(_ studio: Studio) async throws -> RemoteMode {
    let mode = RemoteMode(storage: MemoryStorage(), client: studio, reader: studio, pause: { throw CancellationError() })
    await mode.connect(code: try code())
    await mode.refresh()
    return mode
}

@MainActor private extension RemoteMode {
    /// The rows both shells draw from the latest Sessions read.
    var rows: [SessionRowModel] { sessions.map { SessionsViewModel(remote: $0).rows } ?? [] }

    func row(_ item: String) -> SessionRowModel? { rows.first { $0.item == item } }

    func card(_ account: RemoteSessionsState.Account) -> AccountCapacity? {
        accounts.flatMap { RemoteAccountsViewModel(remote: $0).card(account) }
    }
}

/// Waits for what a task does, until the test's time limit cancels the wait (B-35).
@MainActor private func eventually(_ condition: @MainActor () async -> Bool) async {
    try? await pollUntil(every: .milliseconds(2)) { await condition() }
}

// Its waits poll until the condition holds, bounded by this limit rather than a count of polls
// that a loaded machine spends first (B-35). The limit only stops a condition that never comes.
@MainActor @Suite(.timeLimit(.minutes(5))) struct Workspace159Tests {
    // MARK: What a remote row shows

    @Test func remoteRowsShowTheirExecutionUsageChangesAndWaitsButNoOutputOrPaths() throws {
        let state = try workspace()
        let sessions = Workspace159.reads(state).sessions
        // Nothing of the output, the worktree or the run folder crosses the connection.
        let wire = String(decoding: try JSONEncoder().encode(sessions), as: UTF8.self)
        for secret in ["/fixtures", "worktrees", "secret prompt text", "Running Workspace159Tests", "run-159",
                       "Waiting for the UI gate", "example/alpha"] {
            #expect(!wire.contains(secret), "\(secret)")
        }
        let model = SessionsViewModel(remote: sessions)
        #expect(model.isRemote && !model.showsLocalDetail)
        #expect(model.rows.allSatisfy { $0.tail.isEmpty && $0.worktree == nil })
        let english = Locale(identifier: "en")
        let s91 = try #require(model.row("S-91"))
        let s92 = try #require(model.row("S-92"))
        #expect(s91.provider == .claudeCode && s91.status == .running && s91.lease.state == .holding)
        #expect(s91.tokensText(locale: english) == "48,120" && s91.linesText == "+156 \u{2212}12")
        #expect(s91.elapsedText(locale: english).contains("48"))
        #expect(s92.provider == .codex && s92.lease.state == .waiting && s92.lease.kind == "ui-gate")
        #expect(s92.linesText == nil && s92.tokensText(locale: english) == "9,310")
        // One of the two waits for a resource, and each names its own execution.
        #expect(SessionsList.waiting(model) == 1)
        #expect(s91.id != s92.id && OperateText.short(s91.id).count == 8)
        #expect(OperateText.run(s91.id) != OperateText.run(s92.id))
        #expect(OperateText.run(s91.id).contains(String(s91.id.prefix(8))))
        // Two identities from one start keep the mark that sets them apart.
        #expect(OperateText.short("0123456789abcdef·") == "01234567·")
    }

    // MARK: Stop one identified session

    @Test func aCleanStopNamesOneExecutionAndLeavesItsPeerAlone() async throws {
        let studio = Studio(try workspace())
        let mode = try await connected(studio)
        let s91 = try #require(mode.row("S-91"))
        let s92 = try #require(mode.row("S-92"))
        #expect(mode.stopControl(for: s91).canTap && mode.stopControl(for: s92).canTap)

        await studio.answer([.success(.applied)], hold: true)
        mode.stopControl(for: s91).act()
        await eventually { await studio.sent.count == 1 }
        // While S-91's stop is under way, S-92 keeps its own Stop and says nothing of S-91's.
        #expect(mode.stopControl(for: s91).outcome == .pending && !mode.stopControl(for: s91).canTap)
        #expect(mode.stopControl(for: s92).outcome == nil && mode.stopControl(for: s92).canTap)
        await studio.serve(Workspace159.state(try workspace(), stopped: true))
        await studio.release()
        await eventually { mode.sessionStops[s91.id]?.outcome == .stopped && mode.row("S-91")?.status == .stopped }

        #expect(await studio.sent.map(\.action) == [.stop(execution: s91.id)])
        #expect(mode.row("S-91")?.status == .stopped && mode.row("S-91")?.canStop == false)
        #expect(mode.row("S-92")?.status == .running && mode.row("S-92")?.id == s92.id)
        #expect(mode.stopControl(for: try #require(mode.row("S-92"))).canTap)
        #expect(mode.sessionStops[s92.id] == nil)
    }

    @Test func aStopCannotHitAReplacementOfTheSameItem() async throws {
        let studio = Studio(try workspace())
        let mode = try await connected(studio)
        let first = try #require(mode.row("S-91"))

        // The reply is lost: the stop stays unknown, and nothing is sent again.
        await studio.answer([.failure(.unavailable)])
        await mode.stop(first)
        #expect(mode.status == .connected && mode.sessionStops[first.id]?.outcome == .unknown)
        let request = try #require(await studio.sent.first?.id)

        // The Studio has stopped it and started the item again: a new execution, its own Stop.
        await studio.serve(try workspace(replaced))
        await mode.refresh()
        let replacement = try #require(mode.row("S-91"))
        #expect(replacement.id != first.id)
        #expect(mode.stopControl(for: replacement).outcome == nil && mode.stopControl(for: replacement).canTap)
        #expect(mode.stopNotices.map(\.execution) == [first.id] && mode.stopNotices.map(\.outcome) == [.unknown])
        #expect(await studio.sent.count == 1)

        // The Studio's record settles the first stop; the replacement is untouched.
        await studio.record([.init(request: request, execution: first.id, result: .applied)])
        await mode.refresh()
        #expect(mode.stopNotices.map(\.outcome) == [.stopped])
        #expect(mode.row("S-91")?.status == .running && mode.stopControl(for: replacement).outcome == nil)
        #expect(await studio.sent.count == 1)

        // Stopping the replacement names the replacement, never the first.
        await studio.answer([.success(.applied)])
        await mode.stop(replacement)
        #expect(await studio.sent.map(\.action) == [.stop(execution: first.id), .stop(execution: replacement.id)])
    }

    // MARK: Pause one account

    @Test func pausingOneAccountLeavesTheOtherAndItsRunningWork() async throws {
        let studio = Studio(try workspace())
        let mode = try await connected(studio)
        let codex = try #require(mode.card(.codex))
        let claude = try #require(mode.card(.claudeCode))
        #expect(!codex.paused && codex.workersInUse == 1 && claude.workersInUse == 1)

        await studio.answer([.success(.applied)], hold: true)
        mode.control(for: codex).act(true)
        await eventually { await studio.sent.count == 1 }
        #expect(mode.control(for: codex).outcome == .pending && !mode.control(for: codex).canTap)
        #expect(mode.control(for: claude).outcome == nil && mode.control(for: claude).canTap)
        await studio.serve(Workspace159.state(try workspace(), paused: true))
        await studio.release()
        await eventually { mode.accountActions.isEmpty && mode.card(.codex)?.paused == true }

        #expect(await studio.sent.map(\.action) == [.setPaused(account: .codex, paused: true)])
        #expect(mode.card(.codex)?.paused == true && mode.card(.claudeCode)?.paused == false)
        // Its running session carries on: still listed, still running, still its worker.
        #expect(mode.row("S-92")?.status == .running && mode.card(.codex)?.workersInUse == 1)
        #expect(mode.row("S-91")?.status == .running)

        // Resume asks for that one account again, the other way.
        await studio.answer([.success(.applied)])
        await studio.serve(try workspace())
        await mode.setPaused(.codex, paused: false)
        #expect(await studio.sent.last?.action == .setPaused(account: .codex, paused: false))
        #expect(mode.card(.codex)?.paused == false && mode.accountActions.isEmpty)
    }

    // MARK: Lost replies and the offline view

    @Test func unknownRepliesReconcileFromTheStudioWithoutReplay() async throws {
        let studio = Studio(try workspace())
        let mode = try await connected(studio)
        let s91 = try #require(mode.row("S-91"))

        await studio.answer([.failure(.unavailable), .failure(.unavailable)])
        await mode.setPaused(.codex, paused: true)
        await mode.stop(s91)
        #expect(mode.accountActions[.codex]?.outcome == .unknown)
        #expect(mode.sessionStops[s91.id]?.outcome == .unknown && !mode.stopControl(for: s91).canTap)
        // Reads alone send nothing again.
        await mode.refresh()
        await mode.refresh()
        #expect(await studio.sent.count == 2)
        #expect(mode.accountActions[.codex]?.outcome == .unknown && mode.sessionStops[s91.id]?.outcome == .unknown)

        // The Studio's state and record settle both, still without a second request.
        let stop = try #require(await studio.sent.last?.id)
        await studio.serve(Workspace159.state(try workspace(), stopped: true, paused: true))
        await studio.record([.init(request: stop, execution: s91.id, result: .applied)])
        await mode.refresh()
        #expect(mode.accountActions.isEmpty && mode.card(.codex)?.paused == true)
        #expect(mode.sessionStops[s91.id]?.outcome == .stopped)
        #expect(await studio.sent.count == 2)
    }

    @Test func offlineKeepsBothViewsAndDisablesEveryAction() async throws {
        let studio = Studio(try workspace())
        let mode = try await connected(studio)
        await studio.fail(.unavailable)
        await mode.refresh()
        #expect(mode.status == .stale && mode.sessions != nil && mode.accounts != nil)
        #expect(!mode.canStop && !mode.canAct)
        for row in mode.rows {
            let control = mode.stopControl(for: row)
            #expect(!control.canTap && control.noteKey == "sessions.remote.stop.offline", "\(row.item)")
        }
        for account in RemoteSessionsState.Account.allCases {
            let control = mode.control(for: try #require(mode.card(account)))
            #expect(!control.canTap && control.noteKey == "accounts.remote.offline", "\(account)")
        }
        await mode.stop(try #require(mode.row("S-91")))
        await mode.setPaused(.codex, paused: true)
        #expect(await studio.sent.isEmpty)
        #expect(mode.sessionStops.isEmpty && mode.accountActions.isEmpty)
    }

    // MARK: Capacity

    @Test func missingCapacityReadsApartFromZero() throws {
        let model = RemoteAccountsViewModel(remote: Workspace159.reads(try workspace()).accounts)
        let english = Locale(identifier: "en")
        let claude = try #require(model.card(.claudeCode))
        let codex = try #require(model.card(.codex))
        let weekly = try #require(claude.window(.weekly))
        // Zero is a reading: a figure, its source and its reset.
        #expect(weekly.hasData && weekly.usedPercent == 0 && weekly.source == .reported && !claude.isUnavailable)
        #expect(AccountCapacityStrings.percent(0, locale: english) == "0%")
        #expect(AccountCapacityStrings.used(weekly, locale: english).contains("0%"))
        #expect(AccountCapacityStrings.reset(weekly, now: model.now, locale: english) == "Resets in 3 days, 4 hours")
        // Missing is no reading at all, said in words rather than as zero.
        #expect(codex.isUnavailable && codex.windows.allSatisfy { !$0.hasData && $0.source == nil })
        for figure in codex.windows {
            #expect(AccountCapacityStrings.used(figure) == AccountCapacityStrings.string("accounts.source.none"))
            #expect(!AccountCapacityStrings.used(figure).contains("0"))
        }
    }

    // MARK: Languages

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyOperateLabelReadsInEachLanguageWithItsCounts(locale: String) throws {
        let remote = try remoteLocalisation(locale)
        let language = Locale(identifier: locale)
        for key in OperateText.keys {
            let value = ClientText.text(key, bundle: remote)
            #expect(value != key && !value.isEmpty, "\(locale): \(key)")
        }
        let rows = SessionsViewModel(remote: Workspace159.reads(try workspace()).sessions).rows
        for row in rows {
            let run = OperateText.run(row.id, bundle: remote, locale: language)
            let stop = OperateText.stop(item: row.item, execution: row.id, account: row.name, bundle: remote,
                                        locale: language)
            #expect(run.contains(OperateText.short(row.id)), "\(locale): \(run)")
            #expect(stop.contains(row.item) && stop.contains(OperateText.short(row.id)) && stop.contains(row.name),
                    "\(locale): \(stop)")
            for line in [run, stop] { #expect(!line.contains("%@") && !line.contains("client."), "\(locale): \(line)") }
            // The remote row's figures and lease read in the language too.
            #expect(row.lease.text(bundle: remote, locale: language) != "sessions.lease.waiting", "\(locale)")
        }
        // Zero, one and many waits read apart, the zero form without a numeral.
        let waits = [0, 1, 2].map { OperateText.waiting($0, bundle: remote, locale: language) }
        #expect(Set(waits).count == 3 && !waits[0].contains("0") && waits[2].contains("2"), "\(locale): \(waits)")
        // Running sessions and workers in use count in the same language.
        let running = [1, 2].map { SessionsStrings.runningCount($0, bundle: remote, locale: language) }
        let workers = [0, 1, 2].map { AccountCapacityStrings.workers($0, bundle: remote, locale: language) }
        #expect(Set(running).count == 2 && Set(workers).count == 3, "\(locale): \(running) \(workers)")
        for line in waits + running + workers {
            #expect(!line.contains("%lld") && !line.contains("%#@") && !line.isEmpty, "\(locale): \(line)")
        }
        // Pause and resume name the account they act on.
        for paused in [false, true] {
            let label = AccountCapacityStrings.pauseActionLabel(paused: paused, account: "Codex", bundle: remote,
                                                                locale: language)
            #expect(label.contains("Codex"), "\(locale): \(label)")
        }
    }

    // MARK: Captures

    @Test func everyStateIsRegisteredAndDrawsApartInLightAndDark() throws {
        let state = try workspace()
        let narrow = CGSize(width: 860 + ClientSidebar.width, height: 760)
        let tablet = CGSize(width: 1194, height: 834)
        var sizes: [String: CGSize] = ["workspace-159-pad": tablet, "workspace-159-pad-accounts": tablet]
        for variant in Workspace159.Variant.allCases {
            sizes[variant == .sessions ? "workspace-159" : "workspace-159-" + variant.rawValue] = narrow
        }
        let names = Set(ViewCatalog.entries.map(\.name))
        var drawn: [[UInt8]] = []
        for name in sizes.keys.sorted() {
            #expect(names.contains(name), "\(name)")
            for appearance in [CaptureAppearance.light, .dark] {
                let bitmap = try #require(Capture.render(view: name, snapshot: state, appearance: appearance,
                                                         size: sizes[name] ?? Renderer.defaultSize), "\(name)")
                drawn.append(bitmap.pixels)
            }
        }
        #expect(drawn.count == 22 && Set(drawn).count == drawn.count, "every state and appearance draws apart")

        // What each state holds: S-91's outcome alone, S-92's Stop always its own, offline all off.
        let rows = SessionsViewModel(remote: Workspace159.reads(state).sessions).rows
        let s91 = try #require(rows.first { $0.item == "S-91" })
        let s92 = try #require(rows.first { $0.item == "S-92" })
        #expect(Workspace159.stop(s91, .stopping).outcome == .pending)
        #expect(Workspace159.stop(s91, .unknown).outcome == .unknown)
        for variant in Workspace159.Variant.allCases {
            #expect(Workspace159.stop(s92, variant).outcome == nil)
            #expect(Workspace159.stop(s92, variant).canTap == !variant.stale, "\(variant)")
        }
        let cards = RemoteAccountsViewModel(remote: Workspace159.reads(Workspace159.state(state, paused: true)).accounts)
        #expect(cards.card(.codex)?.paused == true && cards.card(.claudeCode)?.paused == false)
        #expect(Workspace159.pause(try #require(cards.card(.codex)), .pauseUnknown).outcome == .unknown)
        #expect(Workspace159.pause(try #require(cards.card(.claudeCode)), .pauseUnknown).outcome == nil)
    }
}
