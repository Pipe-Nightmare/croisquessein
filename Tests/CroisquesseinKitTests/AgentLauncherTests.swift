import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

/// S-10: the app loads the agent into launchd from the bundled property list, through
/// `launchctl`, which tests replace with a `FakeProcessRunner`.
@Suite struct AgentLauncherTests {
    /// A fake `Croisquessein.app` holding only the property list the build bundles.
    static func appBundle(in folder: TemporaryFolder) throws -> URL {
        let app = folder.url.appendingPathComponent("Croisquessein.app", isDirectory: true)
        let agents = app.appendingPathComponent("Contents/Library/LaunchAgents", isDirectory: true)
        try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: Repository.url("App/CroisquesseinAgent/\(ServiceIdentity.propertyListName)"),
            to: agents.appendingPathComponent(ServiceIdentity.propertyListName))
        return app
    }

    /// launchd as the fake sees it: nothing loaded until a bootstrap succeeds.
    static func fakeLaunchd(loaded: Bool = false, bootstrapStatus: Int32 = 0) -> FakeProcessRunner {
        let state = LoadedFlag(loaded)
        return FakeProcessRunner { request in
            switch request.arguments.first {
            case "print": return .exits(state.value ? 0 : 113)
            case "bootstrap":
                if bootstrapStatus == 0 { state.value = true }
                return .exits(bootstrapStatus, stderr: bootstrapStatus == 0 ? "" : "Bootstrap failed: 5\n")
            default: return .exits(64)
            }
        }
    }

    final class LoadedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Bool
        init(_ value: Bool) { stored = value }
        var value: Bool {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    @Test func anUnloadedAgentIsBootstrappedFromTheResolvedBundledList() async throws {
        let folder = try TemporaryFolder()
        let app = try Self.appBundle(in: folder)
        let launchd = Self.fakeLaunchd()
        let launcher = AgentLauncher(
            label: "com.example.demo", appBundle: app, storeFolder: URL(fileURLWithPath: "/tmp/scratch-store"),
            runner: launchd, userID: 501, scratchFolder: folder.url.appendingPathComponent("scratch"))
        try await launcher.ensureLoaded()

        let file = launcher.resolvedPropertyListURL
        #expect(launchd.requests.map(\.arguments) == [
            ["print", "gui/501/com.example.demo"], ["bootstrap", "gui/501", file.path],
        ])
        #expect(launchd.requests.allSatisfy { $0.executable == AgentLauncher.launchctl && $0.environment.isEmpty })
        let list = try #require(
            try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        #expect(list["Label"] as? String == "com.example.demo")
        #expect(list["BundleProgram"] == nil)
        #expect(list["RunAtLoad"] as? Bool == true)
        #expect(list["MachServices"] as? [String: Bool] == ["com.example.demo": true])
        #expect(list["AssociatedBundleIdentifiers"] as? [String] == ["com.pipe-nightmare.croisquessein"])
        #expect(list["ProgramArguments"] as? [String] == [
            app.appendingPathComponent("Contents/MacOS/CroisquesseinAgent").path,
            "-CroisquesseinServiceLabel", "com.example.demo",
            "-CroisquesseinStoreFolder", "/tmp/scratch-store",
        ])
    }

    @Test func aDevelopmentHomeIsPassedOnlyToASeparatelyLabelledAgent() throws {
        let folder = try TemporaryFolder()
        let app = try Self.appBundle(in: folder)
        for label in [ServiceIdentity.label, "com.example.dev-home"] {
            let launcher = AgentLauncher(label: label, appBundle: app, home: folder.url)
            let list = try #require(try PropertyListSerialization.propertyList(
                from: launcher.resolvedPropertyList(), format: nil) as? [String: Any])
            let arguments = try #require(list["ProgramArguments"] as? [String])
            let base = [launcher.agentExecutable.path, "-\(ServiceIdentity.labelOverrideKey)", label]
            let override = ["-\(AgentLauncher.homeOverrideKey)", folder.url.path]
            #expect(arguments == (label == ServiceIdentity.label ? base : base + override))
        }
    }

    @Test func aLoadedAgentIsLeftAsItIs() async throws {
        let folder = try TemporaryFolder()
        let launchd = Self.fakeLaunchd(loaded: true)
        let launcher = AgentLauncher(
            appBundle: try Self.appBundle(in: folder), runner: launchd, userID: 501, scratchFolder: folder.url)
        try await launcher.ensureLoaded()
        #expect(launchd.requests.map(\.arguments) == [["print", "gui/501/\(ServiceIdentity.label)"]])
    }

    @Test func aFailedBootstrapIsReportedWithLaunchctlsWords() async throws {
        let folder = try TemporaryFolder()
        let launcher = AgentLauncher(
            appBundle: try Self.appBundle(in: folder), runner: Self.fakeLaunchd(bootstrapStatus: 5), userID: 501,
            scratchFolder: folder.url)
        let expected = ServiceConnectionError.launchFailed("launchctl bootstrap gui/501 failed: Bootstrap failed: 5")
        await #expect(throws: expected) { try await launcher.ensureLoaded() }
    }

    @Test func anAppWithoutTheBundledListCannotLaunchTheAgent() async throws {
        let folder = try TemporaryFolder()
        let app = folder.url.appendingPathComponent("Bare.app")
        let launcher = AgentLauncher(appBundle: app, runner: Self.fakeLaunchd(), userID: 501, scratchFolder: folder.url)
        await #expect(throws: ServiceConnectionError.self) { try await launcher.ensureLoaded() }
    }

    @Test func theServiceLabelCanBeMovedByALaunchArgumentOnly() throws {
        let defaults = try #require(UserDefaults(suiteName: "croisquessein-label-\(UUID().uuidString)"))
        #expect(ServiceIdentity.label(defaults: defaults) == "com.pipe-nightmare.croisquessein.agent")
        defaults.set("com.example.demo", forKey: ServiceIdentity.labelOverrideKey)
        #expect(ServiceIdentity.label(defaults: defaults) == "com.example.demo")
    }
}
