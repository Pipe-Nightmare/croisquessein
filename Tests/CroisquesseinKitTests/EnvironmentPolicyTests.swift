import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// The fake CLIs' folder: the only place a test may run a CLI from.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

extension EnvironmentPolicy {
    /// `provider`'s default policy with the fake CLIs' `CROISQUESSEIN_FIXTURE` allowed, for tests
    /// that run a fake CLI through an adapter.
    static func fixture(_ provider: Provider) -> EnvironmentPolicy {
        EnvironmentPolicy(provider: provider).allowing(["CROISQUESSEIN_FIXTURE"])
    }
}

@Suite struct EnvironmentPolicyTests {
    /// A scratch folder holding a stream file and a worktree, removed by `cleanUp()`.
    struct Scratch {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-env-\(UUID().uuidString)", isDirectory: true)
        var worktree: URL { folder.appendingPathComponent("worktree", isDirectory: true) }
        var home: URL { folder.appendingPathComponent("home", isDirectory: true) }

        init() throws {
            try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        }

        func stream(_ lines: [String]) throws -> URL {
            let file = folder.appendingPathComponent("stream-\(UUID().uuidString).jsonl")
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file)
            return file
        }

        /// What Croisquessein's own environment might hold: what the fake needs, a locale, a
        /// provider token and a variable nobody allowlisted.
        func source(_ stream: URL, extra: [String: String] = [:]) -> [String: String] {
            [
                "PATH": "\(fixtureBin.path):/usr/bin:/bin", "HOME": home.path, "CROISQUESSEIN_FIXTURE": stream.path,
                "LANG": "en_GB.UTF-8", "ANTHROPIC_API_KEY": "fixture-not-a-key", "OPENAI_API_KEY": "fixture-not-a-key",
                "CROISQUESSEIN_UNLISTED": "not allowlisted",
            ].merging(extra) { _, new in new }
        }

        func cleanUp() { try? FileManager.default.removeItem(at: folder) }
    }

    /// Runs the fake `provider` CLI headless through its adapter and returns its raw output lines.
    func printed(
        _ provider: Provider, policy: EnvironmentPolicy, source: [String: String], worktree: URL
    ) async throws -> [String] {
        let adapter: any AgentAdapter = switch provider {
        case .claudeCode:
            ClaudeAdapter(
                executable: fixtureBin.appendingPathComponent("claude"), runner: SystemProcessRunner(),
                clock: ManualClock(), environment: source, policy: policy)
        case .codex:
            CodexAdapter(
                executable: fixtureBin.appendingPathComponent("codex"), runner: SystemProcessRunner(),
                clock: ManualClock(), environment: source, policy: policy)
        }
        let events = try await adapter.launch(SessionRequest(item: "S-25", prompt: "Print.", worktree: worktree))
            .allEvents()
        return events.compactMap { if case .raw(let line) = $0 { line } else { nil } }
    }

    static func names(in lines: [String]) throws -> [String] {
        let line = try #require(lines.first { $0.hasPrefix("env-names: ") })
        return line.dropFirst("env-names: ".count).split(separator: " ").map(String.init)
    }

    @Test(arguments: Provider.allCases)
    func thePrintedEnvironmentHoldsOnlyTheAllowlistedNames(_ provider: Provider) async throws {
        let scratch = try Scratch()
        defer { scratch.cleanUp() }
        let stream = try scratch.stream(["#env-names"])
        let policy = EnvironmentPolicy.fixture(provider)
        let names = try Self.names(in: try await printed(
            provider, policy: policy, source: scratch.source(stream), worktree: scratch.worktree))
        #expect(names == ["CROISQUESSEIN_FIXTURE", "HOME", "LANG", "PATH"])
        #expect(names.allSatisfy(policy.variables.contains))
    }

    @Test func aVariableInCroisquesseinsOwnEnvironmentButNotAllowlistedIsAbsent() async throws {
        let scratch = try Scratch()
        defer { scratch.cleanUp() }
        let stream = try scratch.stream(["#env CROISQUESSEIN_S25_OWN CROISQUESSEIN_UNLISTED ANTHROPIC_API_KEY HOME"])
        // The test process's real environment, as the app would pass its own, plus one of its own.
        let own = ProcessInfo.processInfo.environment
            .merging(scratch.source(stream, extra: ["CROISQUESSEIN_S25_OWN": "set in Croisquessein"])) { _, new in new }
        let lines = try await printed(.claudeCode, policy: .fixture(.claudeCode), source: own, worktree: scratch.worktree)
        #expect(lines == [
            "CROISQUESSEIN_S25_OWN unset", "CROISQUESSEIN_UNLISTED unset", "ANTHROPIC_API_KEY unset",
            "HOME=\(scratch.home.path)",
        ])
    }

    @Test(arguments: Provider.allCases)
    func aVariableTheUserAddedInSettingsIsPresent(_ provider: Provider) async throws {
        let scratch = try Scratch()
        defer { scratch.cleanUp() }
        let stream = try scratch.stream(["#env CROISQUESSEIN_ADDED", "#env-names"])
        let settings = switch provider {
        case .claudeCode: EnvironmentSettings(claudeCodeVariables: "CROISQUESSEIN_ADDED")
        case .codex: EnvironmentSettings(codexVariables: "CROISQUESSEIN_ADDED")
        }
        let policy = EnvironmentPolicy(provider: provider, settings: settings).allowing(["CROISQUESSEIN_FIXTURE"])
        let lines = try await printed(
            provider, policy: policy, source: scratch.source(stream, extra: ["CROISQUESSEIN_ADDED": "yes"]),
            worktree: scratch.worktree)
        #expect(lines.first == "CROISQUESSEIN_ADDED=yes")
        #expect(try Self.names(in: lines).contains("CROISQUESSEIN_ADDED"))
        // Added for one adapter only: the other's policy still leaves it out.
        let other: Provider = provider == .claudeCode ? .codex : .claudeCode
        #expect(!EnvironmentPolicy(provider: other, settings: settings).variables.contains("CROISQUESSEIN_ADDED"))
    }

    @Test(arguments: Provider.allCases)
    func theWorkingDirectoryIsTheSessionsWorktree(_ provider: Provider) async throws {
        let scratch = try Scratch()
        defer { scratch.cleanUp() }
        let stream = try scratch.stream(["#env PWD"])
        let lines = try await printed(
            provider, policy: .fixture(provider), source: scratch.source(stream), worktree: scratch.worktree)
        let printed = try #require(lines.first?.split(separator: "=", maxSplits: 1).last.map(String.init))
        #expect(URL(fileURLWithPath: printed).resolvingSymlinksInPath() == scratch.worktree.resolvingSymlinksInPath())
    }

    @Test func eachListedPathIsTheCLIsDirectoryArgumentAndNoUnlistedPathIs() throws {
        let settings = EnvironmentSettings(
            claudeCodePaths: "~/scripts\n  /tmp/evidence  \n\n/tmp/evidence\nrelative/path",
            codexPaths: "/Users/shared/leases")
        let fake = FakeProcessRunner { _ in .exits(0) }
        let worktree = URL(fileURLWithPath: "/tmp/croisquessein-worktree-S-25", isDirectory: true)
        let request = SessionRequest(item: "S-25", prompt: "Do the slice.", worktree: worktree)
        let claude = ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: fake, clock: ManualClock(),
            environment: [:], policy: EnvironmentPolicy(provider: .claudeCode, settings: settings, home: "/Users/me"))
        #expect(claude.arguments(for: request) == [
            "--add-dir", "/Users/me/scripts", "--add-dir", "/tmp/evidence",
            "--permission-mode", "bypassPermissions", "-p", "--output-format", "stream-json", "--verbose",
            "Do the slice.",
        ])
        let codex = CodexAdapter(
            executable: fixtureBin.appendingPathComponent("codex"), runner: fake, clock: ManualClock(),
            environment: [:], policy: EnvironmentPolicy(provider: .codex, settings: settings, home: "/Users/me"))
        #expect(codex.arguments(for: request) == ["exec", "--json", "--add-dir", "/Users/shared/leases", "Do the slice."])
        // The launch passes exactly those arguments, in the worktree.
        _ = try claude.launch(request)
        _ = try codex.launch(request)
        #expect(fake.requests.map(\.arguments) == [claude.arguments(for: request), codex.arguments(for: request)])
        #expect(fake.requests.allSatisfy { $0.workingDirectory == worktree })
        // No path listed: no directory argument at all, and the canary never opens one.
        let plain = ClaudeAdapter(
            executable: fixtureBin.appendingPathComponent("claude"), runner: fake, clock: ManualClock(), environment: [:])
        #expect(!plain.arguments(for: request).contains("--add-dir"))
        #expect(!claude.canaryArguments().contains("--add-dir"))
    }

    @Test func theDefaultsNameNoCredentialAndARefusedNameIsDroppedEvenWhenAdded() {
        for provider in Provider.allCases {
            let defaults = EnvironmentPolicy(provider: provider)
            #expect(defaults.variables.allSatisfy { !EnvironmentPolicy.refusedVariables.contains($0) })
            #expect(defaults.variables.contains("HOME") && defaults.variables.contains("PATH"))
            #expect(defaults.paths.isEmpty)
            let added = EnvironmentPolicy(
                provider: provider, variables: ["ANTHROPIC_API_KEY", "OPENAI_API_KEY", "CODEX_API_KEY", "GH_HOST"])
            #expect(added.variables.contains("GH_HOST"))
            #expect(added.variables.allSatisfy { !EnvironmentPolicy.refusedVariables.contains($0) })
        }
        #expect(EnvironmentPolicy(provider: .claudeCode).variables.contains("CLAUDE_CONFIG_DIR"))
        #expect(!EnvironmentPolicy(provider: .claudeCode).variables.contains("CODEX_HOME"))
        #expect(EnvironmentPolicy(provider: .codex).variables.contains("CODEX_HOME"))
    }

    /// D-30 (Greg, 2026-12-15): both CLIs get the SSH agent by default, with nothing added in
    /// Settings, so a session can push over SSH; the provider tokens stay refused.
    @Test(arguments: Provider.allCases)
    func theDefaultPolicyPassesTheSSHAgent(_ provider: Provider) {
        let defaults = EnvironmentPolicy(provider: provider)
        #expect(defaults.variables.contains("SSH_AUTH_SOCK"))
        #expect(EnvironmentPolicy(provider: provider, settings: EnvironmentSettings()).variables.contains("SSH_AUTH_SOCK"))
        #expect(defaults.environment(from: ["SSH_AUTH_SOCK": "/tmp/agent.sock", "ANTHROPIC_API_KEY": "x"])
            == ["SSH_AUTH_SOCK": "/tmp/agent.sock"])
        #expect(EnvironmentPolicy.refusedVariables == [
            "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_AWS_API_KEY", "CLAUDE_CODE_OAUTH_REFRESH_TOKEN",
            "CLAUDE_CODE_OAUTH_TOKEN", "CODEX_API_KEY", "OPENAI_API_KEY",
        ])
    }

    @Test func settingsTextIsReadAsNamesAndPaths() {
        #expect(EnvironmentPolicy.variableNames(in: " GH_HOST, SSH_AUTH_SOCK\nNODE_OPTIONS ") == [
            "GH_HOST", "SSH_AUTH_SOCK", "NODE_OPTIONS",
        ])
        let policy = EnvironmentPolicy(provider: .codex, variables: ["9BAD", "BAD-NAME", "", "_OK1", "_OK1"])
        #expect(policy.variables.contains("_OK1"))
        #expect(!policy.variables.contains("9BAD") && !policy.variables.contains("BAD-NAME"))
        #expect(policy.variables == policy.variables.sorted() && Set(policy.variables).count == policy.variables.count)
        #expect(EnvironmentPolicy.paths(in: "~\n~/a\n /b \n\n~c", home: "/h") == ["/h", "/h/a", "/b", "~c"])
        #expect(EnvironmentPolicy(provider: .codex, paths: ["/h", "~c", "rel", "/h"]).paths == ["/h"])
    }

    @Test func settingsAreStoredAndAMissingFieldKeepsItsDefault() async throws {
        #expect(try JSONDecoder().decode(EnvironmentSettings.self, from: Data(#"{"codexPaths":"/x"}"#.utf8))
            == EnvironmentSettings(codexPaths: "/x"))
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-env-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder)
        #expect(try await store.environmentSettings() == EnvironmentSettings())
        let set = EnvironmentSettings(claudeCodeVariables: "GH_HOST", claudeCodePaths: "~/scripts", codexPaths: "/tmp/x")
        try await store.setEnvironmentSettings(set)
        #expect(try await store.environmentSettings() == set)
        await store.close()
    }

    @Test func theEnvPrintScenarioExportsTheChildsNamesWorkingDirectoryAndArguments() async throws {
        let export = try await ScenarioRunner().run(scenarioAt: Repository.fixture("scenarios/env-print.json"))
        let session = try #require(export.sessions.first)
        let raw = session.events.compactMap { if case .raw(let line) = $0 { line } else { nil } }
        #expect(raw == [
            "env-names: CROISQUESSEIN_ADDED CROISQUESSEIN_FIXTURE HOME LANG PATH",
            "CROISQUESSEIN_ADDED=added in Settings", "CROISQUESSEIN_UNLISTED unset", "ANTHROPIC_API_KEY unset",
        ])
        #expect(session.workingDirectory == export.worktree)
        let home = try #require(session.arguments.firstIndex(of: "--add-dir").map { session.arguments[$0 + 1] })
        #expect(home.hasSuffix("/home/shared-scripts"))
        #expect(Array(session.arguments.dropFirst(2)) == [
            "--add-dir", "/tmp/croisquessein-evidence", "--permission-mode", "bypassPermissions",
            "-p", "--output-format", "stream-json", "--verbose", "Print your environment.",
        ])
        #expect(session.exit == .completed)
    }
}
