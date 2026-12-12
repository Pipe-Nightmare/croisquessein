import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

private func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("croisquessein-usage-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// Settings → Usage (S-78): Claude Code's status file and Codex's sessions folder, each with its
/// default shown, stored through the agent and labelled in every locale.
@Suite @MainActor struct UsageSettingsTests {
    typealias Strings = UsageSettingsSection.Strings

    @Test func theSectionReadsAndWritesTheStoredPaths() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await model.reload()
        #expect(model.usageSettings == UsageSettings(
            claudeStatusFile: "~/.claude/croisquessein-status.json", codexSessions: "~/.codex/sessions"))
        let settings = UsageSettings(claudeStatusFile: "/tmp/status.json", codexSessions: "")
        await model.setUsageSettings(settings).value
        #expect(model.usageSettings == settings)
        let relaunched = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await relaunched.reload()
        #expect(relaunched.usageSettings == settings)
    }

    @Test func theMenuIsGivenTheAgentsLedger() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = MenuBarModel(client: InProcessServiceConnection.client(folder: folder))
        await model.reload()
        // Unstarted, the agent has read no source: every window reads "no data", never zero.
        #expect(model.ledger.accounts.map(\.provider) == Provider.allCases)
        #expect(model.ledger.accounts.allSatisfy { $0.windows.allSatisfy { !$0.hasData } })
        #expect(model.ledger == model.window.snapshot.ledger)
    }

    @Test func theSectionIsLabelledInEnglishWithEachDefault() throws {
        let english = try localisation("en")
        #expect(Strings.string(Strings.titleKey, bundle: english) == "Usage")
        #expect(Strings.string(Strings.claudeStatusFileKey, bundle: english) == "Claude Code status file")
        #expect(Strings.string(Strings.codexSessionsKey, bundle: english) == "Codex sessions folder")
        #expect(Strings.defaultPath(UsageSettings.defaultCodexSessions, bundle: english) == "Default: ~/.codex/sessions")
        #expect(Strings.string(Strings.footerKey, bundle: english).contains("“no data”, never zero"))
    }

    @Test(arguments: ["es", "de", "fr", "ja"])
    func everyLabelIsTranslatedAndKeepsItsPath(_ locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        for key in Strings.keys {
            let value = Strings.string(key, bundle: bundle)
            #expect(value != key && value != Strings.string(key, bundle: english), "\(key)")
        }
        #expect(Strings.defaultPath("~/.codex/sessions", bundle: bundle).contains("~/.codex/sessions"))
    }
}
