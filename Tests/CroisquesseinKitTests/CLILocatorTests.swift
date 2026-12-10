import CroisquesseinTestSupport
import Darwin
import Foundation
import Testing
@testable import CroisquesseinKit

/// The fake CLIs' folder: the only search path a test may find a CLI in.
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

/// A fresh temporary folder, removed when the test ends.
private struct TempFolder: ~Copyable {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    func file(_ name: String, mode: Int16) throws -> URL {
        let file = url.appendingPathComponent(name)
        try Data("#!/bin/sh\necho 1.0.0\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
        return file
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Fails the test if a found CLI lies outside the fixture folder, so no test can reach a real one.
private func expectInsideFixtures(_ entries: [CLIEntry], sourceLocation: SourceLocation = #_sourceLocation) {
    for entry in entries {
        if case .found(let path, _) = entry.status {
            #expect(path.hasPrefix(fixtureBin.path + "/"), "\(path) is outside \(fixtureBin.path)", sourceLocation: sourceLocation)
        }
    }
}

@Suite struct CLILocatorTests {
    let home = URL(fileURLWithPath: "/nonexistent/croisquessein-home", isDirectory: true)

    @Test func bothFakesAreFoundWithTheirFixtureVersions() async throws {
        let locator = CLILocator(home: home)
        let entries = await locator.locateAll(in: CLISearchPath(folders: [fixtureBin.path]))
        expectInsideFixtures(entries)
        #expect(entries == [
            CLIEntry(provider: .claudeCode, status: .found(
                path: fixtureBin.appendingPathComponent("claude").path, version: "0.0.1-fixture")),
            CLIEntry(provider: .codex, status: .found(
                path: fixtureBin.appendingPathComponent("codex").path, version: "0.0.2-fixture")),
        ])
    }

    @Test func anEmptyPathFindsNeither() async {
        let fake = FakeProcessRunner { _ in .exits(0, lines: ["9.9.9"]) }
        let entries = await CLILocator(runner: fake, home: home).locateAll(in: CLISearchPath(folders: []))
        #expect(entries.map(\.status) == [.notFound(rejected: []), .notFound(rejected: [])])
        #expect(fake.requests.isEmpty)
        #expect(CLISearchPath(text: "").folders.isEmpty)
        #expect(CLISearchPath(text: " : :").folders.isEmpty)
    }

    @Test func aNonExecutableFileWithTheRightNameIsNotFoundWithTheReason() async throws {
        let folder = try TempFolder()
        let plain = try folder.file("claude", mode: 0o644)
        let codexFolder = folder.url.appendingPathComponent("codex")
        try FileManager.default.createDirectory(at: codexFolder, withIntermediateDirectories: false)
        let entries = await CLILocator(home: home).locateAll(in: CLISearchPath(folders: [folder.url.path]))
        #expect(entries.map(\.status) == [
            .notFound(rejected: [.notExecutable(path: plain.path)]),
            .notFound(rejected: [.notAFile(path: codexFolder.path)]),
        ])
    }

    @Test func theFirstUsableFolderWinsAndEarlierRejectsAreSkipped() async throws {
        let folder = try TempFolder()
        _ = try folder.file("claude", mode: 0o644)
        let path = CLISearchPath(folders: ["/nonexistent/croisquessein-bin", folder.url.path, fixtureBin.path])
        let status = await CLILocator(home: home).locate(.claudeCode, in: path)
        #expect(status == .found(path: fixtureBin.appendingPathComponent("claude").path, version: "0.0.1-fixture"))
    }

    @Test func aLinkToTheCLIIsFollowedAndADanglingOneIsRejected() async throws {
        let folder = try TempFolder()
        let link = folder.url.appendingPathComponent("claude")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixtureBin.appendingPathComponent("claude"))
        let dangling = folder.url.appendingPathComponent("codex")
        try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: folder.url.appendingPathComponent("gone"))
        let entries = await CLILocator(home: home).locateAll(in: CLISearchPath(folders: [folder.url.path]))
        #expect(entries.map(\.status) == [
            .found(path: link.path, version: "0.0.1-fixture"),
            .notFound(rejected: [.notAFile(path: dangling.path)]),
        ])
    }

    @Test func versionIsAskedWithOnlyTheSearchPathAndHome() async throws {
        let fake = FakeProcessRunner { _ in .exits(0, lines: ["2.0.14 (Claude Code)"]) }
        let path = CLISearchPath(folders: ["~/bin", fixtureBin.path])
        let status = await CLILocator(runner: fake, home: home).locate(.claudeCode, in: path)
        #expect(status == .found(path: fixtureBin.appendingPathComponent("claude").path, version: "2.0.14"))
        #expect(fake.requests == [ProcessRequest(
            executable: fixtureBin.appendingPathComponent("claude"),
            arguments: ["--version"],
            environment: [
                "PATH": "\(home.path)/bin:\(fixtureBin.path):/usr/bin:/bin:/usr/sbin:/sbin",
                "HOME": home.path,
            ])])
    }

    @Test func aFailingVersionIsShownWithItsStatusAndFirstErrorLine() async {
        let fake = FakeProcessRunner { _ in .exits(2, stderr: "unknown option\nusage: codex") }
        let status = await CLILocator(runner: fake, home: home).locate(.codex, in: CLISearchPath(folders: [fixtureBin.path]))
        #expect(status == .versionUnreadable(
            path: fixtureBin.appendingPathComponent("codex").path, problem: .exited(2, detail: "unknown option")))

        let silent = FakeProcessRunner { _ in .exits(0, lines: ["", "  "]) }
        let quiet = await CLILocator(runner: silent, home: home).locate(.codex, in: CLISearchPath(folders: [fixtureBin.path]))
        #expect(quiet == .versionUnreadable(path: fixtureBin.appendingPathComponent("codex").path, problem: .printedNothing))

        let broken = FakeProcessRunner { _ in .init(ending: .cannotStart) }
        let failed = await CLILocator(runner: broken, home: home).locate(.codex, in: CLISearchPath(folders: [fixtureBin.path]))
        guard case .versionUnreadable(_, .couldNotStart(let reason)) = failed else {
            Issue.record("expected couldNotStart, got \(failed)")
            return
        }
        #expect(reason.contains("No such file or directory"))
    }

    @Test func aHungVersionIsKilledAfterTheTimeLimit() async {
        let clock = ManualClock()
        let fake = FakeProcessRunner { _ in .init(ending: .hangs) }
        let locator = CLILocator(runner: fake, clock: clock, home: home)
        let lookup = Task { await locator.locate(.claudeCode, in: CLISearchPath(folders: [fixtureBin.path])) }
        await clock.waitForSleepers(1)
        clock.advance(by: CLILocator.versionTimeLimit)
        #expect(await lookup.value == .versionUnreadable(
            path: fixtureBin.appendingPathComponent("claude").path, problem: .timedOut))
        #expect(fake.signals.map(\.signal) == [SIGKILL])
    }

    @Test(arguments: [
        (["2.0.14 (Claude Code)"], "2.0.14"),
        (["codex-cli 0.46.0"], "0.46.0"),
        (["", "codex-cli 0.47.0-alpha.2"], "0.47.0-alpha.2"),
        (["nightly"], "nightly"),
    ])
    func theVersionIsReadFromTheFirstLine(lines: [String], version: String) {
        #expect(CLILocator.version(from: lines) == version)
    }

    @Test func theStandardPathIsTheCommonInstallFoldersAndExpandsHome() {
        #expect(CLISearchPath.standard.folders == ["~/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"])
        #expect(CLISearchPath.standard.urls(home: home).map(\.path)
            == ["\(home.path)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"])
        #expect(CLISearchPath(text: " ~/.local/bin : /opt/homebrew/bin ").folders == ["~/.local/bin", "/opt/homebrew/bin"])
    }

    @Test func theSearchPathAndConfigSettingsSurviveAReopenAndAnEmptyPathStaysEmpty() async throws {
        let folder = try TempFolder()
        let first = try Store(folder: folder.url)
        #expect(try await first.cliSearchPath() == .standard)
        #expect(try await first.configSettings() == ConfigSettings())
        try await first.setCLISearchPath(CLISearchPath(folders: []))
        let config = ConfigSettings(sourceFolder: "~/config", codexOverrideFile: "CODEX.md")
        try await first.setConfigSettings(config)
        #expect(try await first.setting(CLISearchPath.settingKey) == "[]")
        await first.close()

        let reopened = try Store(folder: folder.url)
        #expect(try await reopened.cliSearchPath() == CLISearchPath(folders: []))
        #expect(try await reopened.configSettings() == config)
        try await reopened.setCLISearchPath(CLISearchPath(folders: ["/opt/homebrew/bin"]))
        #expect(try await reopened.setting(CLISearchPath.settingKey) == #"["/opt/homebrew/bin"]"#)
    }
}
