import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

struct RemoteAccountProjectionTests {
    private let host = StudioIdentity(version: StudioClient.version, name: "Studio")

    private func fixture() throws -> CroisquesseinSnapshot {
        try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/accounts-mixed.json")))
    }

    private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

    @Test func twoAccountsKeepTheirOrderWithAKnownAndAnUnavailableWindow() throws {
        let state = RemoteAccountsState(snapshot: try fixture(), host: host)
        #expect(state.host == host && state.now == date("2026-12-10T15:00:00Z"))
        #expect(state.accounts.map(\.provider) == [.claudeCode, .codex])
        let claude = state.accounts[0], codex = state.accounts[1]
        #expect(claude.windows.map(\.window) == [.fiveHour, .weekly])
        #expect(claude.windows[0] == .init(window: .fiveHour, usedPercent: 62, source: .reported,
                                            resetsAt: date("2026-12-10T17:00:00Z")))
        // Codex named no weekly window: it crosses as no figure and no source, not as zero.
        #expect(codex.windows[1] == .init(window: .weekly, usedPercent: nil, source: nil, resetsAt: nil))
        // The cooled window reads full and inferred, over the 40% the snapshot reported.
        #expect(codex.windows[0].usedPercent == 100 && codex.windows[0].source == .inferred)
        #expect(codex.cooling == .init(window: .fiveHour, until: date("2026-12-10T16:30:00Z")))
        #expect(claude.cooling == nil && !claude.paused && !codex.paused)
        #expect(claude.workers == 0 && codex.workers == 0)
    }

    @Test func pauseAndCooldownStayDistinctAndRunningSessionsCountAsWorkers() throws {
        var snapshot = try fixture()
        snapshot.accounts = AccountsState(accounts: [Account(provider: .claudeCode, paused: true),
                                                     Account(provider: .codex)])
        snapshot.sessions = SessionsState(sessions: [
            LiveSession(item: "S-1", provider: .claudeCode, status: .running),
            LiveSession(item: "S-2", provider: .claudeCode, status: .running),
            LiveSession(item: "S-3", provider: .codex, status: .finished),
            LiveSession(item: "S-4", provider: .codex, status: .parked),
        ])
        let state = RemoteAccountsState(snapshot: snapshot, host: host)
        let claude = state.accounts[0], codex = state.accounts[1]
        // Paused and not cooling; cooling and not paused.
        #expect(claude.paused && claude.cooling == nil)
        #expect(!codex.paused && codex.cooling != nil)
        // Only running sessions are workers in use; a paused account's running sessions carry on.
        #expect(claude.workers == 2 && codex.workers == 0)
        // A missing account in the ledger still crosses, with no figures.
        let empty = RemoteAccountsState(snapshot: CroisquesseinSnapshot(), host: host)
        #expect(empty.accounts.map(\.provider) == [.claudeCode, .codex])
        #expect(empty.accounts.allSatisfy { $0.windows.allSatisfy { $0.usedPercent == nil && $0.source == nil } })
        #expect(empty.now == nil)
    }

    @Test func theSourceIsACategoryAndNoPathCommandRuleOrCanaryCrosses() throws {
        var snapshot = try fixture()
        let secret = "/Users/someone/.codex/status.json"
        snapshot.ledger.accounts[0].failure = UsageFailure(at: date("2026-12-10T14:59:00Z"),
                                                           reason: "cat \(secret) exited 1")
        snapshot.ledger.accounts[0].note = "no status file at \(secret)"
        snapshot.rules = AccountRulesState()
        let data = try JSONEncoder().encode(RemoteAccountsState(snapshot: snapshot, host: host))
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(!text.contains("status.json") && !text.contains("exited") && !text.contains("cat "))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["host", "accounts", "now"])
        let accounts = try #require(object["accounts"] as? [[String: Any]])
        // No config status, rules, reserve, canary, capacity evidence or read failure.
        #expect(Set(accounts[0].keys) == ["provider", "windows", "paused", "workers"])
        #expect(Set(accounts[1].keys) == ["provider", "windows", "cooling", "paused", "workers"])
        let windows = try #require(accounts[0]["windows"] as? [[String: Any]])
        #expect(Set(windows[0].keys) == ["window", "usedPercent", "source", "resetsAt"])
        #expect(windows[0]["source"] as? String == "reported")
        // Every source category the ledger knows has its wire name.
        for source in [UsageSnapshot.Source.reported, .estimated, .inferred] {
            #expect(RemoteAccountsState.Source(rawValue: source.rawValue) != nil)
        }
        for kind in UsageWindowKind.allCases {
            #expect(RemoteAccountsState.Window(kind).rawValue == kind.rawValue)
        }
    }

    @Test func aFigureWithoutAPercentCarriesNoSourceAndWorkersNeverGoNegative() {
        let figure = RemoteAccountsState.Figure(window: .weekly, usedPercent: nil, source: .estimated, resetsAt: nil)
        #expect(figure.source == nil)
        let account = RemoteAccountsState.Account(provider: .codex, windows: [], cooling: nil, paused: false, workers: -1)
        #expect(account.workers == 0)
        #expect(account.windows.map(\.window) == RemoteAccountsState.Window.allCases)
    }
}
