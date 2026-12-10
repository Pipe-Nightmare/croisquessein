import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

private func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("croisquessein-cli-menu-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// The menu's CLI lines for every entry, in English.
@MainActor private func menuLines(_ model: MenuBarModel) throws -> [String] {
    let english = try localisation("en")
    return model.clis.flatMap { MenuBarContent.Strings.cliLines($0, bundle: english) }
}

/// S-09's demonstration, headless: Settings → CLI search path drives what the menu lists.
@Suite @MainActor struct CLIMenuTests {
    let fixtureBin = Repository.fixture("bin").standardizedFileURL.path

    @Test func theFixtureFolderListsBothCLIsWithVersionsAndAnEmptyPathReadsNotFound() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = MenuBarModel(
            client: InProcessServiceConnection.client(folder: folder), defaultCLISearchPath: CLISearchPath(folders: []))
        await model.reload()
        #expect(try menuLines(model) == ["Claude Code: looking…", "Codex: looking…"])

        await model.setCLISearchPath(fixtureBin).value
        for entry in model.clis {
            guard case .found(let path, _) = entry.status else { continue }
            #expect(path.hasPrefix(fixtureBin + "/"), "\(path) is outside the fixtures")
        }
        #expect(try menuLines(model) == ["Claude Code 0.0.1-fixture", "Codex 0.0.2-fixture"])

        await model.setCLISearchPath("").value
        #expect(try menuLines(model) == ["Claude Code: not found", "Codex: not found"])
    }

    @Test func theSearchPathAndConfigSourceAreStoredAndReadBackAfterARelaunch() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = MenuBarModel(
            client: InProcessServiceConnection.client(folder: folder), defaultCLISearchPath: CLISearchPath(folders: []))
        await first.reload()
        await first.setCLISearchPath(fixtureBin + ":").value
        #expect(first.cliSearchPathText == fixtureBin + ":")
        let config = ConfigSettings(sourceFolder: "~/config", codexOverrideFile: "CODEX.md")
        await first.setConfigSettings(config).value

        let relaunched = MenuBarModel(
            client: InProcessServiceConnection.client(folder: folder), defaultCLISearchPath: .standard)
        await relaunched.reload()
        #expect(relaunched.cliSearchPathText == fixtureBin)
        #expect(relaunched.configSettings == config)
        await relaunched.locateCLIs()
        #expect(try menuLines(relaunched) == ["Claude Code 0.0.1-fixture", "Codex 0.0.2-fixture"])
    }

    @Test func aRejectedFileIsListedUnderNotFound() throws {
        let english = try localisation("en")
        let entry = CLIEntry(provider: .codex, status: .notFound(rejected: [
            .notExecutable(path: "/opt/homebrew/bin/codex"), .notAFile(path: "/usr/local/bin/codex"),
        ]))
        #expect(MenuBarContent.Strings.cliLines(entry, bundle: english) == [
            "Codex: not found", "/opt/homebrew/bin/codex is not executable", "/usr/local/bin/codex is not a file",
        ])
        let unreadable = CLIEntry(provider: .claudeCode, status: .versionUnreadable(
            path: "/Users/x/.local/bin/claude", problem: .timedOut))
        #expect(MenuBarContent.Strings.cliLines(unreadable, bundle: english) == [
            "Claude Code: found, but its version could not be read", "/Users/x/.local/bin/claude",
            "--version gave no answer in time",
        ])
        let blocked = CLIEntry(provider: .codex, status: .versionUnreadable(
            path: "/p/codex", problem: .exited(126, detail: "/p/codex: Operation not permitted")))
        #expect(MenuBarContent.Strings.cliLines(blocked, bundle: english) == [
            "Codex: found, but its version could not be read", "/p/codex",
            "--version exited with status 126", "/p/codex: Operation not permitted",
        ])
        #expect(MenuBarContent.Strings.settings(bundle: english) == "Settings…")
    }

    @Test(arguments: ["es", "de", "fr", "ja"])
    func everyCLIStringIsTranslatedAndKeepsItsValues(locale: String) throws {
        let bundle = try localisation(locale)
        let english = try localisation("en")
        let statuses: [CLIStatus] = [
            .checking,
            .notFound(rejected: [.notExecutable(path: "/p/codex"), .notAFile(path: "/q/codex")]),
            .versionUnreadable(path: "/p/codex", problem: .printedNothing),
            .versionUnreadable(path: "/p/codex", problem: .timedOut),
            .versionUnreadable(path: "/p/codex", problem: .exited(2, detail: "")),
            .versionUnreadable(path: "/p/codex", problem: .signalled(9)),
            .versionUnreadable(path: "/p/codex", problem: .couldNotStart("denied")),
        ]
        for status in statuses {
            let entry = CLIEntry(provider: .codex, status: status)
            let lines = MenuBarContent.Strings.cliLines(entry, bundle: bundle)
            #expect(lines.first?.contains("Codex") == true)
            #expect(lines != MenuBarContent.Strings.cliLines(entry, bundle: english), "\(status)")
        }
        let found = MenuBarContent.Strings.cliLines(
            CLIEntry(provider: .codex, status: .found(path: "/p/codex", version: "0.46.0")), bundle: bundle)
        #expect(found == ["Codex 0.46.0"])
        #expect(MenuBarContent.Strings.settings(bundle: bundle) != "menu.settings")
        for key in CLISettingsSection.Strings.keys {
            let value = CLISettingsSection.Strings.string(key, bundle: bundle)
            #expect(value != key && value != CLISettingsSection.Strings.string(key, bundle: english), "\(key)")
        }
    }
}
