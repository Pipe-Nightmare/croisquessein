import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI
private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}
private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("croisquessein-runaway-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}
/// Settings → Runaway detection (S-81): the lease status command and the three thresholds, set
/// through the background service and read back by a relaunched app.
@Suite @MainActor struct RunawaySettingsTests {
    typealias Strings = RunawaySettingsSection.Strings
    static let changed = RunawaySettings(
        noProgressMinutes: 25, repeatLimit: 8, leaseStatusCommand: "lease-status --repo {worktree}", burnMultiple: 4.5)

    @Test func everyFieldStoredThroughTheServiceReadsBackAfterTheStoreReopens() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await first.reload()
        #expect(first.runawaySettings == RunawaySettings())
        await first.setRunawaySettings(Self.changed).value
        #expect(first.runawayRefusals.isEmpty)
        let relaunched = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await relaunched.reload()
        #expect(relaunched.runawaySettings == Self.changed)
        let store = try Store(folder: folder)
        #expect(try await store.runawaySettings() == Self.changed)
        await store.close()
    }

    @Test func anEmptyCommandGivesNoLeaseAdapterAndASetOneFillsInTheWorktree() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let client = InProcessServiceConnection.client(folder: folder)
        let runner = FakeProcessRunner { _ in .exits(0) }
        for empty in ["", "   "] {
            var settings = RunawaySettings()
            settings.leaseStatusCommand = empty
            let read = try await client.send(.setRunawaySettings(settings)).runawaySettings
            #expect(read.leaseAdapter(runner: runner, clock: ManualClock(), home: folder) == nil, "\(empty)")
        }
        let read = try await client.send(.setRunawaySettings(Self.changed)).runawaySettings
        let adapter = try #require(read.leaseAdapter(runner: runner, clock: ManualClock(), home: folder))
        #expect(adapter.template == "lease-status --repo {worktree}")
        #expect(adapter.command(for: URL(fileURLWithPath: "/tmp/work tree")) == "lease-status --repo '/tmp/work tree'")
    }

    @Test(arguments: [
        (RunawaySettings(noProgressMinutes: 0.5), [RunawaySettingsRefusal.noProgressMinutes]),
        (RunawaySettings(repeatLimit: 0), [.repeatLimit]),
        (RunawaySettings(burnMultiple: 1), [.burnMultiple]),
        (RunawaySettings(burnMultiple: 0), [.burnMultiple]),
        (RunawaySettings(noProgressMinutes: 0, repeatLimit: -1, burnMultiple: -2),
         [.noProgressMinutes, .repeatLimit, .burnMultiple]),
    ])
    func aValueOutsideItsRangeIsRefusedWithTheReason(
        settings: RunawaySettings, refusals: [RunawaySettingsRefusal]
    ) async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let client = InProcessServiceConnection.client(folder: folder)
        let before = try await client.state()
        await #expect(throws: ServiceConnectionError.refused(refusals.map(\.reason).joined(separator: "; "))) {
            try await client.send(.setRunawaySettings(settings))
        }
        #expect(try await client.state() == before)
        let model = MenuBarModel(client: client)
        await model.reload()
        await model.setRunawaySettings(settings).value
        #expect(model.runawayRefusals == refusals)
        #expect(try await client.state().runawaySettings == RunawaySettings())
        let english = try localisation("en")
        #expect(Strings.refused(refusals, bundle: english).allSatisfy { $0.hasPrefix("Not saved: ") })
        await model.setRunawaySettings(RunawaySettings()).value
        #expect(model.runawayRefusals.isEmpty)
        #expect(RunawaySettings(noProgressMinutes: 1, repeatLimit: 1, burnMultiple: 1.01).refusals.isEmpty)
    }

    /// JSON cannot carry these, so the model refuses them before anything is sent.
    @Test func aValueThatIsNotANumberIsRefusedBeforeItIsSent() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await model.reload()
        await model.setRunawaySettings(RunawaySettings(noProgressMinutes: .nan, burnMultiple: .infinity)).value
        #expect(model.runawayRefusals == [.noProgressMinutes, .burnMultiple])
        guard case .running = model.service else { Issue.record("\(model.service)"); return }
    }

    @Test func settingOneFieldLeavesTheOthersAndEachAccountsLimits() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let limits = SessionLimits(maxMinutes: 90, maxTurns: 40, maxChildAgents: 2)
        var stored = Self.changed
        stored.setLimits(limits, for: .codex)
        let store = try Store(folder: folder)
        try await store.setRunawaySettings(stored)
        await store.close()
        let model = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await model.reload()
        #expect(model.runawaySettings == stored)
        var edited = model.runawaySettings
        edited.burnMultiple = 6
        edited.accounts = [:] // a stale copy: the service keeps each account's limits as stored
        await model.setRunawaySettings(edited).value
        let relaunched = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await relaunched.reload()
        var expected = stored
        expected.burnMultiple = 6
        #expect(relaunched.runawaySettings == expected)
        #expect(relaunched.runawaySettings.limits(for: .codex) == limits)
        #expect(relaunched.runawaySettings.limits(for: .claudeCode) == SessionLimits())
    }

    @Test func eachAccountsLimitsShowReadOnlyAndNotSetWhenUnset() throws {
        let english = try localisation("en")
        let locale = Locale(identifier: "en")
        #expect(Strings.limit(minutes: nil, bundle: english, locale: locale) == "Not set")
        #expect(Strings.limit(count: nil, bundle: english, locale: locale) == "Not set")
        #expect(Strings.limit(minutes: 90, bundle: english, locale: locale) == "90 minutes")
        #expect(Strings.limit(count: 3, bundle: english, locale: locale) == "3")
        #expect(Strings.account(Strings.maxLengthKey, .codex, bundle: english) == "Codex maximum length")
        #expect(Strings.defaults(bundle: english, locale: locale)
            == "Defaults: 15 minutes quiet, a repeat limit of 5, 3 times the normal rate.")
    }

    @Test(arguments: [
        ("en", "1 minute", "15 minutes"),
        ("de", "1 Minute", "15 Minuten"),
        ("es", "1 minuto", "15 minutos"),
        ("fr", "1 minute", "15 minutes"),
        ("ja", "1分", "15分"),
    ])
    func minutesTakeEachLocalesPlurals(locale: String, one: String, fifteen: String) throws {
        let bundle = try localisation(locale)
        #expect(Strings.minutes(1, bundle: bundle, locale: Locale(identifier: locale)) == one)
        #expect(Strings.minutes(15, bundle: bundle, locale: Locale(identifier: locale)) == fifteen)
    }

    @Test(arguments: ["es", "de", "fr", "ja"])
    func everyLabelIsTranslated(_ locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        for key in Strings.keys where key != Strings.minutesKey { // plural; checked above
            let value = Strings.string(key, bundle: bundle)
            #expect(value != key && value != Strings.string(key, bundle: english), "\(key)")
        }
    }
}
