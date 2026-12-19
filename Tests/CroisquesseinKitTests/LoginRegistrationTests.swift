import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

/// S-59: the background agent is registered to start at login once, the Settings switch turns it
/// off for good, and Settings shows what the system reports. Every test runs against
/// `FakeLoginRegistrar` and an in-process run service, so none touches the user's Login Items.
/// Real login and crash relaunch cannot run headless; the demonstration covers them.
@Suite @MainActor struct LoginRegistrationTests {
    /// A controller over `registrar` whose agent keeps its store in `folder`, as one app launch
    /// would have. Its boot-out records itself in the registrar's calls, so the order shows.
    static func launch(_ registrar: FakeLoginRegistrar, folder: TemporaryFolder) -> LoginItemController {
        LoginItemController(
            registrar: registrar, client: InProcessServiceConnection.client(folder: folder.url),
            bootOutLoadedAgent: { registrar.record(.bootOut) })
    }

    /// Each key's English value in `Resources/App.xcstrings`.
    static func englishStrings() throws -> [String: String] {
        let data = try Data(contentsOf: Repository.url("Sources/CroisquesseinUI/Resources/App.xcstrings"))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        return strings.compactMapValues { entry in
            let localizations = entry["localizations"] as? [String: [String: Any]]
            let unit = localizations?["en"]?["stringUnit"] as? [String: Any]
            return unit?["value"] as? String
        }
    }

    @Test func theFirstLaunchRegistersTheAgentOnceAndASecondLaunchDoesNotRegisterItAgain() async throws {
        let folder = try TemporaryFolder()
        let registrar = FakeLoginRegistrar(status: .notRegistered)
        let first = Self.launch(registrar, folder: folder)
        await first.launch()
        #expect(registrar.calls == [.bootOut, .register])
        #expect(first.startsAtLogin)
        #expect(first.status == .enabled)
        #expect(first.failure == nil)

        let second = Self.launch(registrar, folder: folder)
        await second.launch()
        #expect(registrar.calls == [.bootOut, .register])
        #expect(second.status == .enabled)
    }

    @Test func aLaunchLeavesAnAgentWaitingForApprovalToTheUser() async throws {
        let folder = try TemporaryFolder()
        let registrar = FakeLoginRegistrar(status: .requiresApproval)
        let controller = Self.launch(registrar, folder: folder)
        await controller.launch()
        #expect(registrar.calls.isEmpty)
        #expect(controller.status == .requiresApproval)
    }
    /// B-12: macOS reports `notFound` for an agent this copy never registered. The switch read on,
    /// the service ran from the launcher, and Settings said macOS could not find it.
    @Test func aLaunchRegistersAnAgentTheSystemDoesNotFind() async throws {
        let folder = try TemporaryFolder()
        let registrar = FakeLoginRegistrar(status: .notFound)
        let controller = Self.launch(registrar, folder: folder)
        await controller.launch()
        #expect(registrar.calls == [.bootOut, .register])
        #expect(controller.status == .enabled)
        #expect(controller.failure == nil)
    }
    @Test func turningTheSwitchOnRegistersAnAgentTheSystemDoesNotFind() async throws {
        let folder = try TemporaryFolder()
        let registrar = FakeLoginRegistrar(status: .notFound)
        let controller = Self.launch(registrar, folder: folder)
        await controller.setStartsAtLogin(true).value
        #expect(registrar.calls == [.bootOut, .register])
        #expect(controller.status == .enabled)
    }
    @Test func aLaunchDoesNotRegisterAnAgentTheSystemDoesNotFindWhenTheSwitchIsOff() async throws {
        let folder = try TemporaryFolder()
        try await Store(folder: folder.url).setLoginSettings(LoginSettings(startsAtLogin: false))
        let registrar = FakeLoginRegistrar(status: .notFound)
        let controller = Self.launch(registrar, folder: folder)
        await controller.launch()
        #expect(registrar.calls.isEmpty)
        #expect(controller.status == .notFound)
    }

    @Test func turningTheSwitchOffUnregistersTheAgentAndItStaysOffAcrossARelaunch() async throws {
        let folder = try TemporaryFolder()
        let registrar = FakeLoginRegistrar(status: .enabled)
        let controller = Self.launch(registrar, folder: folder)
        await controller.launch()
        #expect(registrar.calls.isEmpty)

        await controller.setStartsAtLogin(false).value
        #expect(registrar.calls == [.unregister])
        #expect(!controller.startsAtLogin)
        #expect(controller.status == .notRegistered)

        let relaunched = Self.launch(registrar, folder: folder)
        await relaunched.launch()
        #expect(!relaunched.startsAtLogin)
        #expect(registrar.calls == [.unregister])
        #expect(relaunched.status == .notRegistered)
        let stored = try await Store(folder: folder.url).loginSettings()
        #expect(stored == LoginSettings(startsAtLogin: false))
    }

    @Test func turningTheSwitchBackOnBootsOutTheLauncherJobAndRegisters() async throws {
        let folder = try TemporaryFolder()
        let registrar = FakeLoginRegistrar(status: .notRegistered)
        let controller = Self.launch(registrar, folder: folder)
        await controller.setStartsAtLogin(false).value
        #expect(registrar.calls.isEmpty)

        await controller.setStartsAtLogin(true).value
        #expect(registrar.calls == [.bootOut, .register])
        #expect(controller.startsAtLogin)
        #expect(controller.status == .enabled)
    }

    @Test func turningTheSwitchOffAlsoUnregistersAnAgentWaitingForApproval() async throws {
        let folder = try TemporaryFolder()
        let registrar = FakeLoginRegistrar(status: .requiresApproval)
        let controller = Self.launch(registrar, folder: folder)
        await controller.setStartsAtLogin(false).value
        #expect(registrar.calls == [.unregister])
        #expect(controller.status == .notRegistered)
    }

    @Test func eachReportedStateMapsToItsOwnVisibleStatusText() async throws {
        let english = try Self.englishStrings()
        var texts: [LoginItemStatus: String] = [:]
        for status in LoginItemStatus.allCases {
            let folder = try TemporaryFolder()
            let controller = Self.launch(FakeLoginRegistrar(status: status), folder: folder)
            #expect(controller.statusKey == status.textKey)
            #expect(controller.offersSystemSettings == (status == .requiresApproval), "\(status)")
            let text = try #require(english[controller.statusKey], "\(controller.statusKey) has no English text")
            texts[status] = text
        }
        #expect(texts[.enabled] == "Starts at login, and macOS restarts it if it stops unexpectedly")
        #expect(texts[.notRegistered] == "Does not start at login")
        #expect(texts[.requiresApproval] == "Waiting for your approval in System Settings")
        #expect(Set(texts.values).count == LoginItemStatus.allCases.count)
        #expect(english[LoginItemController.unavailableKey].map { !texts.values.contains($0) } == true)
    }

    @Test func theApprovalStateOpensLoginItemsInSystemSettings() async throws {
        let folder = try TemporaryFolder()
        let registrar = FakeLoginRegistrar(status: .requiresApproval)
        let controller = Self.launch(registrar, folder: folder)
        #expect(controller.offersSystemSettings)
        controller.openSystemSettings()
        #expect(registrar.calls == [.openSystemSettings])

        // Approved in System Settings: the next look reads it.
        registrar.status = .enabled
        controller.refresh()
        #expect(controller.status == .enabled)
        #expect(!controller.offersSystemSettings)
    }

    @Test func aRegistrationErrorIsShownWithItsReasonAndIsNotRetried() async throws {
        let folder = try TemporaryFolder()
        let registrar = FakeLoginRegistrar(
            status: .notRegistered, registerError: FakeLoginRegistrar.Failure("Operation not permitted"))
        let controller = Self.launch(registrar, folder: folder)
        await controller.launch()
        #expect(controller.failure == "Operation not permitted")
        #expect(controller.status == .notRegistered)
        #expect(controller.startsAtLogin)
        for _ in 0..<5 { controller.refresh() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(registrar.calls == [.bootOut, .register])
        #expect(controller.failure == "Operation not permitted")
        let english = try Self.englishStrings()
        #expect(english["serviceSettings.failed"] == "Could not change starting at login: %@")
    }

    @Test func anUnregistrationErrorIsShownWithItsReason() async throws {
        let folder = try TemporaryFolder()
        let registrar = FakeLoginRegistrar(
            status: .enabled, unregisterError: FakeLoginRegistrar.Failure("Job not found"))
        let controller = Self.launch(registrar, folder: folder)
        await controller.setStartsAtLogin(false).value
        #expect(registrar.calls == [.unregister])
        #expect(controller.failure == "Job not found")
        #expect(controller.status == .enabled)
    }

    @Test func aBootOutThatFailsStopsTheRegistrationAndIsShown() async throws {
        let folder = try TemporaryFolder()
        let registrar = FakeLoginRegistrar(status: .notRegistered)
        let controller = LoginItemController(
            registrar: registrar, client: InProcessServiceConnection.client(folder: folder.url),
            bootOutLoadedAgent: { throw LoginRegistrationError.bootOutFailed("launchctl bootout failed: 5") })
        await controller.launch()
        #expect(registrar.calls.isEmpty)
        #expect(controller.failure == "the running background service could not be stopped: launchctl bootout failed: 5")
    }

    @Test func aRunUnderAnotherLabelOrStoreNeverTouchesLoginItems() async throws {
        let folder = try TemporaryFolder()
        let controller = LoginItemController(
            registrar: nil, client: InProcessServiceConnection.client(folder: folder.url))
        await controller.launch()
        await controller.setStartsAtLogin(false).value
        #expect(!controller.isAvailable)
        #expect(!controller.offersSystemSettings)
        #expect(controller.statusKey == LoginItemController.unavailableKey)
        // Nothing was stored either: the switch is disabled in this run.
        #expect(try await Store(folder: folder.url).loginSettings() == LoginSettings())
    }

    @Test func startingAtLoginIsOnUntilTheUserTurnsItOff() async throws {
        let folder = try TemporaryFolder()
        let store = try Store(folder: folder.url)
        #expect(try await store.loginSettings() == LoginSettings(startsAtLogin: true))
        try await store.setLoginSettings(LoginSettings(startsAtLogin: false))
        #expect(try await store.loginSettings() == LoginSettings(startsAtLogin: false))
        #expect(try JSONDecoder().decode(LoginSettings.self, from: Data("{}".utf8)) == LoginSettings())
    }

    // MARK: - The bundled property list and the launcher's boot-out (D-16)

    @Test func theBundledListStartsTheAgentAtLoadAndKeepsItAliveAfterAnAbnormalExit() throws {
        let file = Repository.url("App/CroisquesseinAgent/\(ServiceIdentity.propertyListName)")
        let list = try #require(
            try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        #expect(list["RunAtLoad"] as? Bool == true)
        #expect(list["KeepAlive"] as? [String: Bool] == ["SuccessfulExit": false])
        #expect(list["BundleProgram"] as? String == "Contents/MacOS/CroisquesseinAgent")
    }

    @Test func theLaunchersResolvedListKeepsKeepAliveSoItsJobComesBackToo() throws {
        let folder = try TemporaryFolder()
        let launcher = AgentLauncher(
            label: "com.example.demo", appBundle: try AgentLauncherTests.appBundle(in: folder),
            runner: Self.fakeLaunchd(loaded: false), userID: 501, scratchFolder: folder.url)
        let list = try #require(
            try PropertyListSerialization.propertyList(from: launcher.resolvedPropertyList(), format: nil)
                as? [String: Any])
        #expect(list["KeepAlive"] as? [String: Bool] == ["SuccessfulExit": false])
    }

    /// launchd as the fake sees it, for boot-out: `print` answers loaded or not, `bootout` ends
    /// with `bootoutStatus` and unloads the job when it succeeds.
    static func fakeLaunchd(loaded: Bool, bootoutStatus: Int32 = 0, unloads: Bool = true) -> FakeProcessRunner {
        let state = AgentLauncherTests.LoadedFlag(loaded)
        return FakeProcessRunner { request in
            switch request.arguments.first {
            case "print": return .exits(state.value ? 0 : 113)
            case "bootout":
                if bootoutStatus == 0, unloads { state.value = false }
                return .exits(bootoutStatus, stderr: bootoutStatus == 0 ? "" : "Boot-out failed: 5: Input/output error\n")
            default: return .exits(64)
            }
        }
    }

    @Test func bootOutRemovesALoadedJobUnderItsLabel() async throws {
        let folder = try TemporaryFolder()
        let launchd = Self.fakeLaunchd(loaded: true)
        let launcher = AgentLauncher(
            appBundle: try AgentLauncherTests.appBundle(in: folder), runner: launchd, userID: 501,
            scratchFolder: folder.url)
        try await launcher.bootOut()
        #expect(launchd.requests.map(\.arguments) == [
            ["print", "gui/501/\(ServiceIdentity.label)"], ["bootout", "gui/501/\(ServiceIdentity.label)"],
        ])
    }

    @Test func bootOutLeavesAnUnloadedLabelAlone() async throws {
        let folder = try TemporaryFolder()
        let launchd = Self.fakeLaunchd(loaded: false)
        let launcher = AgentLauncher(
            appBundle: try AgentLauncherTests.appBundle(in: folder), runner: launchd, userID: 501,
            scratchFolder: folder.url)
        try await launcher.bootOut()
        #expect(launchd.requests.map(\.arguments) == [["print", "gui/501/\(ServiceIdentity.label)"]])
    }

    @Test func aBootOutThatLeavesTheJobLoadedIsReportedWithLaunchctlsWords() async throws {
        let folder = try TemporaryFolder()
        let launcher = AgentLauncher(
            appBundle: try AgentLauncherTests.appBundle(in: folder),
            runner: Self.fakeLaunchd(loaded: true, bootoutStatus: 5, unloads: false), userID: 501,
            scratchFolder: folder.url)
        let expected = LoginRegistrationError.bootOutFailed(
            "launchctl bootout gui/501/\(ServiceIdentity.label) failed: Boot-out failed: 5: Input/output error")
        await #expect(throws: expected) { try await launcher.bootOut() }
    }
}
