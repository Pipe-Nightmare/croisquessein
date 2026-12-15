import CroisquesseinRemote
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinRemoteUI

@Suite @MainActor struct RemoteAccountsPresentationTests {
    private let host = StudioIdentity(version: StudioClient.version, name: "Fixture Studio")
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    private func board() -> RemoteBoardState {
        .init(host: host, rows: [], now: now, configured: true, readAt: now, failedAt: nil)
    }

    /// Claude Code with a known five-hour window and no weekly one; Codex as given.
    private func accounts(used: Double = 62, resetIn: TimeInterval = 7200, workers: Int = 1,
                          codex: RemoteAccountsState.Account? = nil) -> RemoteAccountsState {
        let claude = RemoteAccountsState.Account(
            provider: .claudeCode,
            windows: [.init(window: .fiveHour, usedPercent: used, source: .reported, resetsAt: now + resetIn)],
            cooling: nil, paused: false, workers: workers)
        let other = codex ?? .init(provider: .codex, windows: [], cooling: nil, paused: true, workers: 0)
        return .init(host: host, accounts: [claude, other], now: now)
    }

    private func cooling() -> RemoteAccountsState.Account {
        .init(provider: .codex,
              windows: [.init(window: .fiveHour, usedPercent: 100, source: .inferred, resetsAt: now + 5400),
                        .init(window: .weekly, usedPercent: 41, source: .estimated, resetsAt: now + 86_400 * 3)],
              cooling: .init(window: .fiveHour, until: now + 5400), paused: false, workers: 0)
    }

    private func localisation(_ locale: String) throws -> Bundle {
        try #require(AccountCapacityStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
    }

    private func draw(_ view: some View, width: CGFloat, height: CGFloat = 640) throws -> Data {
        let image = try #require(ImageRenderer(content: view.frame(width: width, height: height)).cgImage)
        return try #require(image.dataProvider?.data as Data?)
    }

    /// Reads a Board and, beside it, the accounts, failing the same way for both.
    private actor Client: StudioConnecting, StudioBoardReading, StudioAccountsReading {
        let board: RemoteBoardState
        var replies: [Result<RemoteAccountsState, RemoteFailure>]
        init(board: RemoteBoardState, _ replies: [Result<RemoteAccountsState, RemoteFailure>]) {
            self.board = board
            self.replies = replies
        }
        func connect(_ enrollment: Enrollment) -> StudioIdentity { board.host }
        func board(_ enrollment: Enrollment) -> RemoteBoardState { board }
        func accounts(_ enrollment: Enrollment) throws -> RemoteAccountsState { try replies.removeFirst().get() }
    }

    @Test func accountsArriveBesideTheBoardRefreshGoStaleThenClearWithTheHost() async throws {
        let first = accounts(), changed = accounts(used: 74, resetIn: 3600, workers: 2)
        let client = Client(board: board(), [.success(first), .success(changed), .failure(.unavailable),
                                             .failure(.refused)])
        let mode = RemoteMode(storage: MemoryStorage(), client: client, reader: client, now: { self.now },
                              pause: { throw CancellationError() })
        let enrollment = Enrollment(address: .init(ip: "127.0.0.1", port: 7482), pin: Data(repeating: 1, count: 32),
                                    client: UUID(), secret: Data(repeating: 2, count: 32))
        await mode.connect(code: try enrollment.code())
        #expect(mode.accounts == nil)
        await mode.refresh()
        #expect(mode.accounts == first && mode.status == .connected)
        let before = try #require(mode.accounts.map(RemoteAccountsViewModel.init(remote:))?.card(.claudeCode))
        #expect(before.window(.fiveHour)?.usedPercent == 62 && before.window(.fiveHour)?.countdown == 7200)
        #expect(before.workersInUse == 1)
        // A changed figure at the Studio arrives at the next read, with its reset and workers.
        await mode.refresh()
        let after = try #require(mode.accounts.map(RemoteAccountsViewModel.init(remote:))?.card(.claudeCode))
        #expect(after.window(.fiveHour)?.usedPercent == 74 && after.window(.fiveHour)?.countdown == 3600)
        #expect(after.workersInUse == 2)
        // Link loss keeps the last accounts, marked stale.
        await mode.refresh()
        #expect(mode.accounts == changed && mode.status == .stale)
        // A refused credential clears them with the Board.
        await mode.refresh()
        #expect(mode.accounts == nil && mode.board == nil && mode.status == .refused)
    }

    @Test func twoAccountsKeepTheStudiosOrderAndAKnownAndAnUnavailableWindowDiffer() throws {
        let model = RemoteAccountsViewModel(remote: accounts())
        #expect(model.cards.map(\.provider) == [.claudeCode, .codex])
        #expect(model.cards.map(\.name) == ["Claude Code", "Codex"])
        #expect(model.cards.map(\.hue) == [Palette.accountClaudeCode, Palette.accountCodex])
        #expect(model.cards.map(\.anchorName) == ["account.claude-code", "account.codex"])
        let claude = try #require(model.card(.claudeCode))
        let known = try #require(claude.window(.fiveHour)), missing = try #require(claude.window(.weekly))
        let english = try localisation("en")
        #expect(known.hasData && known.fill == 0.62 && known.sourceKey == "accounts.source.reported")
        #expect(!missing.hasData && missing.fill == 0 && missing.sourceKey == "accounts.source.none")
        #expect(AccountCapacityStrings.source(known, bundle: english) == "reported")
        #expect(AccountCapacityStrings.source(missing, bundle: english) == "no data")
        #expect(AccountCapacityStrings.used(known, bundle: english, locale: Locale(identifier: "en")) == "62% used")
        #expect(AccountCapacityStrings.used(missing, bundle: english) == "no data")
        #expect(!claude.isUnavailable)
        // Codex sent no window at all: every window reads no data and the card says so.
        #expect(try #require(model.card(.codex)).isUnavailable)
        // The two windows draw differently, and so does an unavailable account's card.
        let figures = try [known, missing].map {
            try draw(WindowFigureView(figure: $0, now: now, role: claude.hue, reserve: nil), width: 300, height: 120)
        }
        #expect(figures[0] != figures[1])
        let cards = try model.cards.map { try draw(RemoteAccountCard(card: $0, now: now), width: 420, height: 420) }
        #expect(cards[0] != cards[1])
    }

    @Test func coolingAndPauseStayDistinct() throws {
        let model = RemoteAccountsViewModel(remote: accounts(codex: cooling()))
        let codex = try #require(model.card(.codex))
        #expect(codex.cooling?.window == .fiveHour && codex.cooling?.remaining == 5400 && !codex.paused)
        #expect(codex.cooling?.status == .cooling)
        let paused = try #require(RemoteAccountsViewModel(remote: accounts()).card(.codex))
        #expect(paused.paused && paused.cooling == nil)
        let english = try localisation("en")
        let returns = AccountCapacityStrings.returns(
            try #require(codex.cooling), now: now, bundle: english, locale: Locale(identifier: "en_GB"),
            timeZone: TimeZone(identifier: "UTC")!)
        #expect(returns.hasPrefix("Back at ") && returns.hasSuffix("in 1 hour, 30 minutes"))
        #expect(AccountCapacityStrings.string("accounts.paused", bundle: english) == "Paused")
        let both = RemoteAccountsState.Account(provider: .codex, windows: cooling().windows,
                                               cooling: cooling().cooling, paused: true, workers: 0)
        let frames = try [codex, paused, AccountCapacity(both, now: now)].map {
            try draw(RemoteAccountCard(card: $0, now: now), width: 420, height: 460)
        }
        #expect(Set(frames).count == 3)
    }

    @Test func aRemoteCardHasNoRulesCanaryOrReserveAndCountsFromTheStudiosClock() throws {
        // Without the Studio's "now" there is no countdown: the client's clock is never read.
        let undated = RemoteAccountsState(host: host, accounts: accounts().accounts, now: nil)
        let figure = try #require(RemoteAccountsViewModel(remote: undated).card(.claudeCode)?.window(.fiveHour))
        #expect(figure.countdown == nil && figure.resetsAt == now + 7200)
        let english = try localisation("en")
        let reset = AccountCapacityStrings.reset(figure, now: nil, bundle: english, locale: Locale(identifier: "en_GB"),
                                                 timeZone: TimeZone(identifier: "UTC")!)
        #expect(reset.hasPrefix("Resets "))
        #expect(AccountCapacity.remaining(until: now - 10, now: now) == 0)
        #expect(AccountCapacityStrings.string("accounts.resetUnknown", bundle: english) == "No reset stated")
        let unreset = AccountWindowFigure(kind: .weekly, usedPercent: 3, source: .estimated, resetsAt: nil, countdown: nil)
        #expect(AccountCapacityStrings.reset(unreset, now: now, bundle: english) == "No reset stated")
        // A reserve mark draws only where the Mac passes one.
        let plain = try draw(WindowFigureView(figure: figure, now: now, role: Palette.accountCodex, reserve: nil),
                             width: 300, height: 120)
        let marked = try draw(WindowFigureView(figure: figure, now: now, role: Palette.accountCodex,
                                               reserve: (mark: 0.8, percent: 80)), width: 300, height: 120)
        #expect(plain != marked)
    }

    @Test func thePaneDrawsRegularCompactStaleAndEmptyDifferently() throws {
        let empty = RemoteAccountsState(host: host, accounts: [], now: now)
        #expect(RemoteAccountsViewModel(remote: empty).cards.isEmpty)
        let frames = try [
            draw(RemoteAccountsPane(accounts: accounts(), updated: now, stale: false), width: 834),
            draw(RemoteAccountsPane(accounts: accounts(), updated: now, stale: false, compact: true), width: 390, height: 900),
            draw(RemoteAccountsPane(accounts: accounts(), updated: now, stale: true), width: 834),
            draw(RemoteAccountsPane(accounts: empty, updated: now, stale: false), width: 834),
        ]
        #expect(Set(frames).count == frames.count)
        #expect(StudioPane.allCases.map(\.title) == [BoardStrings.string("board.title"), SessionsStrings.string("sessions.title"),
                                                     AccountCapacityStrings.string("accounts.title")])
        #expect(StudioPane.accounts.symbol == "gauge.with.dots.needle.67percent")
    }

    @Test(arguments: [390, 834])
    func drawsTheTabletAccountsTab(_ width: Int) {
        for state in [accounts(codex: cooling()), RemoteAccountsState(host: host, accounts: [], now: now), nil] {
            let view = PadAccounts(accounts: state, updated: now, stale: state == nil, refresh: {})
            let image = ImageRenderer(content: view.frame(width: CGFloat(width), height: 820)).cgImage
            #expect(image?.width == width)
        }
    }

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyRemoteSourceEmptyAndAccessibilityTextResolves(_ locale: String) throws {
        let bundle = try localisation(locale)
        let keys = ["accounts.title", "accounts.remote.empty", "accounts.remote.empty.detail", "accounts.remote.stale",
                    "accounts.remote.readOnly", "accounts.unavailable", "accounts.used", "accounts.paused",
                    "accounts.paused.note", "accounts.source.reported", "accounts.source.estimated",
                    "accounts.source.inferred", "accounts.source.none", "accounts.window.five-hour",
                    "accounts.window.weekly", "accounts.remote.pause", "accounts.remote.resume",
                    "accounts.remote.pending", "accounts.remote.refused", "accounts.remote.unknown",
                    "accounts.remote.offline"]
        let words = keys.map { AccountCapacityStrings.string($0, bundle: bundle) }
        for (key, word) in zip(keys, words) {
            #expect(word != key && !word.isEmpty, "\(locale): \(key)")
        }
        let sources = words[9...12]
        #expect(Set(sources).count == 4, "\(locale): \(sources)")
        let empty = RemoteAccountsViewModel.emptyText(bundle: bundle)
        #expect(empty.title == words[1] && empty.detail == words[2])
        let used = AccountCapacityStrings.used(
            AccountWindowFigure(kind: .fiveHour, usedPercent: 62, source: .reported, resetsAt: nil, countdown: nil),
            bundle: bundle, locale: Locale(identifier: locale))
        #expect(used.contains("62") && !used.contains("%@"), "\(locale): \(used)")
        #expect(AccountCapacityStrings.workers(2, bundle: bundle, locale: Locale(identifier: locale)).contains("2"))
        // Pause, resume and each outcome read differently; the VoiceOver labels name the account.
        #expect(Set(words[15...]).count == 6, "\(locale): \(words[15...])")
        #expect(AccountCapacityStrings.pauseAction(paused: false, bundle: bundle) == words[15])
        #expect(AccountCapacityStrings.pauseAction(paused: true, bundle: bundle) == words[16])
        let labels = [false, true].map {
            AccountCapacityStrings.pauseActionLabel(paused: $0, account: "Codex", bundle: bundle,
                                                    locale: Locale(identifier: locale))
        }
        #expect(labels.allSatisfy { $0.contains("Codex") && !$0.contains("%@") } && labels[0] != labels[1],
                "\(locale): \(labels)")
    }

    // MARK: Pause and resume (S-104)

    /// Reads the Board and accounts as queued, and answers each action as queued, counting them.
    private actor Acting: StudioConnecting, StudioBoardReading, StudioAccountsReading, StudioActing {
        let board: RemoteBoardState
        var reads: [Result<RemoteAccountsState, RemoteFailure>]
        var answers: [Result<RemoteActionReceipt.Result, RemoteFailure>]
        private(set) var sent: [RemoteActionRequest] = []
        init(board: RemoteBoardState, reads: [Result<RemoteAccountsState, RemoteFailure>],
             answers: [Result<RemoteActionReceipt.Result, RemoteFailure>]) {
            self.board = board
            self.reads = reads
            self.answers = answers
        }
        func connect(_ enrollment: Enrollment) -> StudioIdentity { board.host }
        func board(_ enrollment: Enrollment) -> RemoteBoardState { board }
        func accounts(_ enrollment: Enrollment) throws -> RemoteAccountsState { try reads.removeFirst().get() }
        func perform(_ request: RemoteActionRequest, _ enrollment: Enrollment) throws -> RemoteActionReceipt {
            sent.append(request)
            return RemoteActionReceipt(host: board.host, request: request.id, result: try answers.removeFirst().get())
        }
    }

    private func connected(_ client: Acting) async throws -> RemoteMode {
        let mode = RemoteMode(storage: MemoryStorage(), client: client, reader: client, now: { self.now },
                              pause: { throw CancellationError() })
        let enrollment = Enrollment(address: .init(ip: "127.0.0.1", port: 7482), pin: Data(repeating: 1, count: 32),
                                    client: UUID(), secret: Data(repeating: 2, count: 32))
        await mode.connect(code: try enrollment.code())
        await mode.refresh()
        return mode
    }

    /// Claude Code paused or not, Codex paused.
    private func claude(paused: Bool) -> RemoteAccountsState {
        let base = accounts()
        let claude = base.accounts[0]
        return .init(host: host, accounts: [
            .init(provider: .claudeCode, windows: claude.windows, cooling: nil, paused: paused, workers: 1),
            base.accounts[1]], now: now)
    }

    @Test func aPauseIsSentOnceAndTheNextReadShowsItThenResumeRestoresIt() async throws {
        let client = Acting(board: board(), reads: [.success(claude(paused: false)), .success(claude(paused: true)),
                                                    .success(claude(paused: false))],
                            answers: [.success(.applied), .success(.applied)])
        let mode = try await connected(client)
        #expect(mode.canAct)
        let card = try #require(mode.accounts.map(RemoteAccountsViewModel.init(remote:))?.card(.claudeCode))
        #expect(mode.control(for: card).canTap && mode.control(for: card).noteKey == nil)
        await mode.setPaused(.claudeCode, paused: true)
        #expect(mode.accounts?.accounts.first?.paused == true && mode.accountActions.isEmpty)
        await mode.setPaused(.claudeCode, paused: false)
        #expect(mode.accounts?.accounts.first?.paused == false && mode.accountActions.isEmpty)
        let sent = await client.sent
        #expect(sent.map(\.action) == [.setPaused(account: .claudeCode, paused: true),
                                       .setPaused(account: .claudeCode, paused: false)])
        #expect(Set(sent.map(\.id)).count == 2)
    }

    @Test func aDroppedReplyIsUnknownNeverResentAndClearsOnceAReadConfirmsIt() async throws {
        let client = Acting(board: board(), reads: [.success(claude(paused: false)), .failure(.unavailable),
                                                    .success(claude(paused: false)), .success(claude(paused: true))],
                            answers: [.failure(.unavailable)])
        let mode = try await connected(client)
        await mode.setPaused(.claudeCode, paused: true)
        // The reply and the re-read were both lost: the outcome is unknown and actions are off.
        #expect(mode.accountActions[.claudeCode]?.outcome == .unknown && mode.status == .stale && !mode.canAct)
        let card = try #require(mode.accounts.map(RemoteAccountsViewModel.init(remote:))?.card(.claudeCode))
        let control = mode.control(for: card)
        #expect(!control.canTap && control.noteKey == "accounts.remote.unknown")
        // Asking again while stale sends nothing.
        await mode.setPaused(.claudeCode, paused: true)
        // A read that does not show the pause keeps the outcome unknown; one that does clears it.
        await mode.refresh()
        #expect(mode.status == .connected && mode.accountActions[.claudeCode]?.outcome == .unknown)
        await mode.refresh()
        #expect(mode.accountActions.isEmpty && mode.canAct)
        #expect(await client.sent.count == 1)
    }

    @Test func aRefusalShowsAndAPendingClaimReadsAsUnknown() async throws {
        let client = Acting(board: board(), reads: [.success(claude(paused: false)), .success(claude(paused: false)),
                                                    .success(claude(paused: false))],
                            answers: [.success(.unlisted), .success(.pending)])
        let mode = try await connected(client)
        await mode.setPaused(.claudeCode, paused: true)
        #expect(mode.accountActions[.claudeCode]?.outcome == .refused && mode.canAct)
        let card = try #require(mode.accounts.map(RemoteAccountsViewModel.init(remote:))?.card(.claudeCode))
        #expect(mode.control(for: card).noteKey == "accounts.remote.refused" && mode.control(for: card).canTap)
        await mode.setPaused(.claudeCode, paused: true)
        #expect(mode.accountActions[.claudeCode]?.outcome == .unknown)
        #expect(RemoteActionReceipt.Result.allCases.filter(\.isRefusal) == [.unlisted, .conflict, .unavailable, .refused, .failed])
    }

    @Test(arguments: [RemoteFailure.refused, .untrusted])
    func trustLossOrARefusedCredentialClearsTheAccountsAndTheirActions(_ failure: RemoteFailure) async throws {
        let client = Acting(board: board(), reads: [.success(claude(paused: false)), .failure(.unavailable)],
                            answers: [.failure(failure)])
        let mode = try await connected(client)
        await mode.setPaused(.claudeCode, paused: true)
        #expect(mode.accounts == nil && mode.board == nil && mode.accountActions.isEmpty && !mode.canAct)
        #expect(mode.status == (failure == .refused ? .refused : .untrusted))
        // With no fresh read, nothing can be sent.
        await mode.setPaused(.codex, paused: false)
        #expect(await client.sent.count == 1)
    }

    @Test func linkLossDisablesTheControlAndEachStateDrawsDifferently() async throws {
        let client = Acting(board: board(), reads: [.success(claude(paused: false)), .failure(.unavailable)],
                            answers: [])
        let mode = try await connected(client)
        await mode.refresh()
        #expect(mode.status == .stale && mode.accounts != nil && !mode.canAct)
        await mode.setPaused(.claudeCode, paused: true)
        #expect(await client.sent.isEmpty && mode.accountActions.isEmpty)
        let card = try #require(mode.accounts.map(RemoteAccountsViewModel.init(remote:))?.card(.claudeCode))
        #expect(mode.control(for: card).noteKey == "accounts.remote.offline")
        let paused = try #require(RemoteAccountsViewModel(remote: claude(paused: true)).card(.claudeCode))
        let controls: [(AccountCapacity, AccountControl?)] = [
            (card, nil),
            (card, AccountControl(enabled: true, outcome: nil) { _ in }),
            (paused, AccountControl(enabled: true, outcome: nil) { _ in }),
            (card, AccountControl(enabled: true, outcome: .pending) { _ in }),
            (card, AccountControl(enabled: true, outcome: .refused) { _ in }),
            (card, AccountControl(enabled: false, outcome: .unknown) { _ in }),
            (card, AccountControl(enabled: false, outcome: nil) { _ in }),
        ]
        let frames = try controls.map { try draw(RemoteAccountCard(card: $0.0, now: now, control: $0.1), width: 420) }
        #expect(Set(frames).count == frames.count)
        #expect(!AccountControl(enabled: true, outcome: .pending) { _ in }.canTap)
        // The list and the tablet tab carry a control to every card.
        var asked: [String] = []
        let list = RemoteAccountsList(model: RemoteAccountsViewModel(remote: claude(paused: false))) { card in
            asked.append(card.id)
            return AccountControl(enabled: true, outcome: nil) { _ in }
        }
        _ = try draw(list, width: 834)
        #expect(Set(asked) == ["claude-code", "codex"], "\(asked)")
        let tab = PadAccounts(accounts: claude(paused: true), updated: now, stale: false,
                              control: mode.control(for:), refresh: {})
        #expect(ImageRenderer(content: tab.frame(width: 834, height: 820)).cgImage != nil)
    }
}
