import CroisquesseinKit
import Foundation
import Testing

/// Finds this test bundle, whose folder also holds the built `croisquessein-dev`.
private final class BundleMarker {}

private struct Run {
    let status: Int32
    let output: String
    let error: String
}

/// Runs the built `croisquessein-dev` with `arguments`.
private func devTool(_ arguments: [String]) throws -> Run {
    let tool = Bundle(for: BundleMarker.self).bundleURL
        .deletingLastPathComponent()
        .appendingPathComponent("croisquessein-dev")
    try #require(FileManager.default.isExecutableFile(atPath: tool.path), "no executable at \(tool.path)")
    let process = Process()
    process.executableURL = tool
    process.arguments = arguments
    let output = Pipe()
    let error = Pipe()
    process.standardOutput = output
    process.standardError = error
    try process.run()
    let out = output.fileHandleForReading.readDataToEndOfFile()
    let err = error.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return Run(status: process.terminationStatus, output: String(decoding: out, as: UTF8.self),
               error: String(decoding: err, as: UTF8.self))
}

@Suite struct DevToolTests {
    @Test func versionPrintsThePackageVersionAndExitsZero() throws {
        let run = try devTool(["version"])
        #expect(run.status == 0)
        #expect(run.output == "\(AppIdentity.version)\n")
    }

    @Test func anUnknownCommandExitsNonZeroAndNamesIt() throws {
        let run = try devTool(["no-such-command"])
        #expect(run.status == 64)
        #expect(run.error.contains("unknown command 'no-such-command'"))
    }

    @Test func noCommandPrintsUsageAndExitsNonZero() throws {
        let run = try devTool([])
        #expect(run.status == 64)
        #expect(run.error.contains("version"))
    }

    /// S-77: `service` never meets the user's own agent or store, and reads its request first.
    @Test func serviceRefusesTheAppsOwnLabelAndTheUsersOwnStore() throws {
        let own = try devTool(["service", "--label", ServiceIdentity.label, "--boot-out"])
        #expect(own.status == 64)
        #expect(own.error.contains("the app's own label"))
        let store = try devTool([
            "service", "--app", "/nonexistent/Croisquessein.app", "--label", "\(ServiceIdentity.label).check",
            "--store", Store.folder().path, "--request", "/nonexistent/request.json",
        ])
        #expect(store.status == 64)
        #expect(store.error.contains("your own store folder"))
        let unreadable = try devTool([
            "service", "--app", "/nonexistent/Croisquessein.app", "--label", "\(ServiceIdentity.label).check",
            "--store", FileManager.default.temporaryDirectory.appendingPathComponent("croisquessein-check").path,
            "--request", "/nonexistent/request.json",
        ])
        #expect(unreadable.status == 66)
    }
}
