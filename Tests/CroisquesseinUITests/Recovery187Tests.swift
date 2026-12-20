import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

/// S-187: one disposable window on a known queue. The launcher's guards run against stand-ins for the
/// app, the dev tool and `open`, so no test loads an agent, opens a window or touches launchd beyond a
/// read-only `launchctl print`.
private let script = Repository.url("test/recovery-window.sh")
private let queueFixture = Repository.fixture("queues/recovery-187.json")
private let ownLabel = "com.pipe-nightmare.croisquessein.agent"

/// The fixture rows the disposable window must show, by ID.
private func fixtureIDs() throws -> Set<String> {
    let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: queueFixture)) as? [String: Any])
    let items = try #require(root["items"] as? [[String: Any]])
    return Set(items.compactMap { $0["id"] as? String })
}

/// A fresh folder under the temporary directory; the caller removes it.
private func scratch(_ name: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("recovery-187-\(name)-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.resolvingSymlinksInPath()
}

private func write(_ text: String, to url: URL, executable: Bool = false) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
    if executable {
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }
}

/// A stand-in app bundle: Croisquessein's identity and a bundled agent unless told otherwise. Its main
/// executable's contents are `build`, so its digest is known.
private func fakeApp(in folder: URL, bundle: String = "com.pipe-nightmare.croisquessein", build: String = "candidate")
    throws -> URL {
    let app = folder.appendingPathComponent("Croisquessein.app", isDirectory: true)
    let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": bundle], format: .xml, options: 0)
    try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try plist.write(to: app.appendingPathComponent("Contents/Info.plist"))
    try write("#!/bin/bash\n# \(build)\nsleep 30\n", to: app.appendingPathComponent("Contents/MacOS/Croisquessein"), executable: true)
    try write("#!/bin/bash\n", to: app.appendingPathComponent("Contents/MacOS/CroisquesseinAgent"), executable: true)
    try write("<plist/>\n", to: app.appendingPathComponent("Contents/Library/LaunchAgents/\(ownLabel).plist"))
    return app
}

/// The SHA-256 the launcher compares, of `app`'s main executable.
private func digest(of app: URL) throws -> String {
    let result = try execute("/usr/bin/shasum", ["-a", "256", app.appendingPathComponent("Contents/MacOS/Croisquessein").path])
    return String(result.output.prefix(64))
}

/// A stand-in `croisquessein-dev` that logs each call to `log`. `failing` refuses every request;
/// otherwise a snapshot answers with `rows`.
private func fakeDev(in folder: URL, log: URL, rows: [String], failing: Bool = false) throws -> URL {
    let items = rows.map { #"{"id":"\#($0)"}"# }.joined(separator: ",")
    let dev = folder.appendingPathComponent("croisquessein-dev")
    try write("""
        #!/bin/bash
        printf '%s\\n' "$*" >> '\(log.path)'
        for arg in "$@"; do [[ "$arg" == --boot-out ]] && exit 0; done
        \(failing ? "exit 1" : "")
        out=""; request=""
        while [[ $# -gt 0 ]]; do
          case "$1" in --out) out=$2; shift ;; --request) request=$2; shift ;; esac
          shift
        done
        case "$request" in
          *snapshot.json) printf '{"queue":{"items":[\(items)]}}' > "$out" ;;
          *) printf '{"engine":{"id":"00000000-0000-0000-0000-000000000187","processID":187}}' > "$out" ;;
        esac
        """, to: dev, executable: true)
    return dev
}

private struct Ran {
    let status: Int32
    let output: String
    let error: String
}

private func execute(_ executable: String, _ arguments: [String], environment: [String: String] = [:]) throws -> Ran {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
    let out = Pipe()
    let err = Pipe()
    process.standardOutput = out
    process.standardError = err
    try process.run()
    let output = out.fileHandleForReading.readDataToEndOfFile()
    let error = err.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return Ran(status: process.terminationStatus, output: String(decoding: output, as: UTF8.self),
               error: String(decoding: error, as: UTF8.self))
}

/// Everything the launcher needs, each valid until a test spoils one.
private struct Bench {
    let folder: URL
    let app: URL
    let run: URL
    let log: URL
    let opened: URL
    var environment: [String: String]

    init(rows: [String]? = nil, failing: Bool = false) throws {
        folder = try scratch("bench")
        app = try fakeApp(in: folder)
        run = folder.appendingPathComponent("run", isDirectory: true)
        log = folder.appendingPathComponent("dev.log")
        opened = folder.appendingPathComponent("open.log")
        let open = folder.appendingPathComponent("open")
        try write("#!/bin/bash\nprintf '%s\\n' \"$*\" >> '\(opened.path)'\n", to: open, executable: true)
        let dev = try fakeDev(in: folder, log: log, rows: try rows ?? fixtureIDs().sorted(), failing: failing)
        environment = [
            "RECOVERY_LABEL": "\(ownLabel).recovery-187-test-\(UUID().uuidString.prefix(8).lowercased())",
            "RECOVERY_EXPECT_BUILD": try digest(of: app),
            "RECOVERY_FIXTURES": Repository.url("Tests/Fixtures").path,
            "RECOVERY_ANSWER_TRIES": "2",
            "CROISQUESSEIN_DEV": dev.path,
            "RECOVERY_OPEN": open.path,
        ]
    }

    func launch() throws -> Ran {
        try execute(script.path, [app.path, run.path], environment: environment)
    }

    var devCalls: [String] {
        ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    var opens: Bool { FileManager.default.fileExists(atPath: opened.path) }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}

@Suite struct Recovery187Tests {
    // MARK: Refused before connecting

    @Test func theAppsOwnLabelIsRefusedBeforeAnythingConnects() throws {
        var bench = try Bench()
        defer { bench.remove() }
        bench.environment["RECOVERY_LABEL"] = ownLabel
        let result = try bench.launch()
        #expect(result.status == 64)
        #expect(result.error.contains("the app's own label"))
        #expect(bench.devCalls.isEmpty)
        #expect(!bench.opens)
        #expect(!FileManager.default.fileExists(atPath: bench.run.path))
    }

    @Test func aReusedStoreIsRefusedBeforeAnythingConnects() throws {
        let bench = try Bench()
        defer { bench.remove() }
        try write("earlier run\n", to: bench.run.appendingPathComponent("store/croisquessein.sqlite"))
        let result = try bench.launch()
        #expect(result.status == 64)
        #expect(result.error.contains("is not fresh"))
        #expect(bench.devCalls.isEmpty)
        #expect(!bench.opens)
        // The earlier run's file is left as it was.
        #expect(try String(contentsOf: bench.run.appendingPathComponent("store/croisquessein.sqlite"), encoding: .utf8) == "earlier run\n")
    }

    @Test func aMissingFixtureHomeIsRefusedBeforeAnythingConnects() throws {
        var bench = try Bench()
        defer { bench.remove() }
        let empty = bench.folder.appendingPathComponent("no-fixtures", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        bench.environment["RECOVERY_FIXTURES"] = empty.path
        let result = try bench.launch()
        #expect(result.status == 64)
        #expect(result.error.contains("missing fixture home"))
        #expect(bench.devCalls.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: bench.run.path))
    }

    @Test func anUnexpectedAppBuildIsRefusedBeforeAnythingConnects() throws {
        var bench = try Bench()
        defer { bench.remove() }
        let other = try fakeApp(in: bench.folder.appendingPathComponent("other"), build: "another build")
        bench.environment["RECOVERY_EXPECT_BUILD"] = try digest(of: other)
        let result = try bench.launch()
        #expect(result.status == 64)
        #expect(result.error.contains("unexpected app build"))
        #expect(bench.devCalls.isEmpty)
        #expect(!bench.opens)
    }

    @Test func anotherBundleOrAnAppWithoutItsAgentIsRefused() throws {
        let bench = try Bench()
        defer { bench.remove() }
        let pad = try fakeApp(in: bench.folder.appendingPathComponent("pad"), bundle: "com.pipe-nightmare.croisquessein.pad")
        var result = try execute(script.path, [pad.path, bench.run.path], environment: bench.environment)
        #expect(result.status == 64)
        #expect(result.error.contains("not com.pipe-nightmare.croisquessein"))
        try FileManager.default.removeItem(at: bench.app.appendingPathComponent("Contents/MacOS/CroisquesseinAgent"))
        result = try bench.launch()
        #expect(result.status == 64)
        #expect(result.error.contains("carries no background agent"))
        #expect(bench.devCalls.isEmpty)
    }

    // MARK: Failing after connecting

    @Test func aSetupFailureBootsOutItsOwnLabelAndOpensNothing() throws {
        let bench = try Bench(failing: true)
        defer { bench.remove() }
        let label = try #require(bench.environment["RECOVERY_LABEL"])
        let result = try bench.launch()
        #expect(result.status == 1)
        #expect(result.error.contains("did not take the fixture queue"))
        let calls = bench.devCalls
        #expect(calls.count == 2)
        #expect(calls.first?.contains("--label \(label) --store \(bench.run.path)/store") == true)
        #expect(calls.last == "service --label \(label) --boot-out")
        #expect(!bench.opens)
        #expect(!FileManager.default.fileExists(atPath: bench.run.appendingPathComponent("launch.env").path))
    }

    @Test func anAgentAnsweringWithAnotherQueueIsNeverOpened() throws {
        let bench = try Bench(rows: ["other/S-1"])
        defer { bench.remove() }
        let label = try #require(bench.environment["RECOVERY_LABEL"])
        let result = try bench.launch()
        #expect(result.status == 1)
        #expect(result.error.contains("never answered with the fixture queue"))
        #expect(!bench.opens)
        #expect(bench.devCalls.last == "service --label \(label) --boot-out")
        // The fixture home it made holds the fake CLIs and the queue the agent was given.
        let request = try String(contentsOf: bench.run.appendingPathComponent("requests/set-queue.json"), encoding: .utf8)
        #expect(request.contains("\(bench.run.path)/fixture-bin/queue \(bench.run.path)/queue.json"))
        #expect(FileManager.default.isExecutableFile(atPath: bench.run.appendingPathComponent("home/bin/claude").path))
        #expect(FileManager.default.isExecutableFile(atPath: bench.run.appendingPathComponent("home/bin/codex").path))
    }

    // MARK: Stopping

    @Test func stopQuitsOnlyTheRecordedInstanceAndBootsOutOnlyItsLabel() throws {
        let bench = try Bench()
        defer { bench.remove() }
        let label = try #require(bench.environment["RECOVERY_LABEL"])
        let executable = bench.app.appendingPathComponent("Contents/MacOS/Croisquessein")
        func instance(_ label: String) throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [executable.path, "-CroisquesseinServiceLabel", label]
            try process.run()
            return process
        }
        let recorded = try instance(label)
        let other = try instance("\(ownLabel).someone-else")
        defer { other.terminate() }
        try write("label=\(label)\npid=\(recorded.processIdentifier)\n", to: bench.run.appendingPathComponent("launch.env"))
        let result = try execute(script.path, ["--stop", bench.run.path], environment: bench.environment)
        #expect(result.status == 0, "\(result.error)")
        recorded.waitUntilExit()
        #expect(!recorded.isRunning)
        #expect(other.isRunning)
        #expect(bench.devCalls == ["service --label \(label) --boot-out"])
        #expect(try String(contentsOf: bench.run.appendingPathComponent("launch.env"), encoding: .utf8).contains("stopped="))
    }

    @Test func stopRefusesARunItDidNotOpen() throws {
        let bench = try Bench()
        defer { bench.remove() }
        let result = try execute(script.path, ["--stop", bench.run.path], environment: bench.environment)
        #expect(result.status == 64)
        #expect(bench.devCalls.isEmpty)
    }

    // MARK: The window on the fixture queue

    @Test @MainActor func theFixtureQueueArrivesThroughTheServiceAndOutlivesTheWindow() async throws {
        let folder = try scratch("service")
        defer { try? FileManager.default.removeItem(at: folder) }
        let expected = try fixtureIDs()
        #expect(expected.count == 9)
        let command = "\(Repository.fixture("bin/queue").path) \(queueFixture.path)"
        let service = RunService(folder: folder, clock: ManualClock(), home: folder)
        await service.start()
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: command)))
        await service.liveState().settled()
        let window = MainWindowModel(client: client, clock: ManualClock())
        await window.reload()
        #expect(Set(window.snapshot.queue.items.map(\.id)) == expected)
        // Two projects share B-26, and the window shows both by their own ID.
        #expect(window.snapshot.queue.items.filter { $0.shownID == "B-26" }.map(\.repository).sorted()
            == ["example/alpha", "example/beta"])
        // Closing the window leaves the agent; the reopened window reads the same rows over a new connection.
        let reopened = MainWindowModel(client: ServiceClient(connector: InProcessServiceConnector(service: service)), clock: ManualClock())
        await reopened.reload()
        #expect(reopened.snapshot.queue.items.map(\.id) == window.snapshot.queue.items.map(\.id))
        await service.stop()
        // The agent relaunched on the same store reads the stored source again.
        let relaunched = RunService(folder: folder, clock: ManualClock(), home: folder)
        await relaunched.start()
        await relaunched.liveState().settled()
        let afterRelaunch = MainWindowModel(client: ServiceClient(connector: InProcessServiceConnector(service: relaunched)), clock: ManualClock())
        await afterRelaunch.reload()
        #expect(Set(afterRelaunch.snapshot.queue.items.map(\.id)) == expected)
        await relaunched.stop()
    }

    // MARK: Naming the isolated agent

    @Test func onlyAnIsolatedLaunchNamesItsAgent() throws {
        let suite = "recovery-187-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(MenuBarModel.isolatedService(defaults: defaults) == nil)
        defaults.set("/tmp/recovery-store", forKey: Store.folderOverrideKey)
        #expect(MenuBarModel.isolatedService(defaults: defaults) == ServiceIdentity.label)
        defaults.set("\(ownLabel).recovery-187-ab12", forKey: ServiceIdentity.labelOverrideKey)
        #expect(MenuBarModel.isolatedService(defaults: defaults) == "\(ownLabel).recovery-187-ab12")
        defaults.removeObject(forKey: Store.folderOverrideKey)
        #expect(MenuBarModel.isolatedService(defaults: defaults) == "\(ownLabel).recovery-187-ab12")
    }

    @Test(arguments: [
        ("en", "Isolated service"), ("es", "Servicio aislado"), ("de", "Isolierter Dienst"),
        ("fr", "Service isolé"), ("ja", "分離されたサービス"),
    ])
    func theSubtitleNamesTheAgentInEveryLocale(locale: String, phrase: String) throws {
        let bundle = try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
        let label = "\(ownLabel).recovery-187-ab12"
        // The title bar shows and VoiceOver reads the same subtitle.
        #expect(RecoveryStrings.subtitle(isolatedService: label, bundle: bundle) == "\(phrase) \(label)")
        #expect(RecoveryStrings.subtitle(isolatedService: nil, bundle: bundle).isEmpty)
        #expect(RecoveryStrings.subtitle(isolatedService: "", bundle: bundle).isEmpty)
        for key in RecoveryStrings.keys {
            #expect(RecoveryStrings.text(key, bundle: bundle) != key, "\(locale): \(key)")
        }
    }

    @Test func theRecoveryCatalogHasEveryLocale() throws {
        #expect(try missingValues(in: Repository.url("Sources/CroisquesseinUI/Resources/Recovery.xcstrings")).isEmpty)
    }
}
