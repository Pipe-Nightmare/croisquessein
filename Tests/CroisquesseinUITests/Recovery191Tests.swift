import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

/// The disposable queue commands the fake runner answers. None of them is a production command:
/// each is a name the runner recognises, and nothing is started.
private enum Fixture {
    /// Prints one example/alpha row.
    static let queue = "recovery-191-queue"
    /// Prints a good answer with no rows.
    static let empty = "recovery-191-empty"
    /// Exits 2 with a reason on standard error.
    static let broken = "recovery-191-broken"
    static let row = #"{"id":"S-7","title":"Item S-7","repository":"example/alpha","class":2,"version":"v1.0.0","#
        + #""lane":"LOOP","tier":1,"landing":"origin/master","brief":"SLICES.md","skill":"do-slice"}"#
    static let runner = FakeProcessRunner { request in
        // `/bin/sh -c <command>`: the command is the second argument.
        switch request.arguments.dropFirst().first ?? "" {
        case Fixture.queue: return .exits(0, lines: [#"{"format":1,"items":["# + Fixture.row + "]}"])
        case Fixture.empty: return .exits(0, lines: [#"{"format":1,"items":[]}"#])
        case Fixture.broken: return .exits(2, stderr: "recovery-191: no such queue")
        default: return .exits(64)
        }
    }
}

/// The service in process over a temporary store and home (WORKSPACE.md's isolated harness). A
/// relaunch is a second service on the same store: what it reads back is what was saved.
@MainActor private final class Bench {
    let folder: URL
    private(set) var service: RunService
    private(set) var client: ServiceClient
    init() async {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-191-\(UUID().uuidString)", isDirectory: true)
        let launched = Self.launch(folder)
        service = launched.0
        client = launched.1
        await service.start()
    }
    private static func launch(_ folder: URL) -> (RunService, ServiceClient) {
        let service = RunService(
            folder: folder.appendingPathComponent("store"), clock: ManualClock(), home: folder.appendingPathComponent("home"),
            processRunner: Fixture.runner)
        return (service, ServiceClient(connector: InProcessServiceConnector(service: service)))
    }
    /// Stops the service and starts a fresh one on the same store, as quitting and reopening does.
    func relaunch() async {
        await service.stop()
        let launched = Self.launch(folder)
        service = launched.0
        client = launched.1
        await service.start()
        await service.liveState().settled()
    }
    /// What the service holds now, read by a client of its own: never the editor's copy.
    func readBack() async throws -> CroisquesseinSnapshot {
        await service.liveState().settled()
        let independent = ServiceClient(connector: InProcessServiceConnector(service: service))
        return try await independent.snapshot()
    }
    func actions() -> ServiceConfigActions {
        ServiceConfigActions(client: client) {}
    }
    func editor() async -> MenuBarModel {
        let model = MenuBarModel(client: client, defaultCLISearchPath: CLISearchPath(folders: []))
        await model.reload()
        return model
    }
    func close() async {
        await service.stop()
        try? FileManager.default.removeItem(at: folder)
    }
}

/// `view` in a real AppKit window of `size`, laid out until it settles, reporting to `probe`.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView
    init(_ view: some View, size: CGSize) {
        let host = NSHostingView(rootView: AnyView(view.environment(\.layoutProbe, probe)))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        self.host = host
        settle()
    }
    func settle(_ rounds: Int = 6) {
        for _ in 0..<rounds {
            shell.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            shell.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
    func frame(_ name: String) -> CGRect? { probe.frames[name] }
    func close() { shell.close() }
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// polish-175 without a queue command and with no rows: the missing work source S-191 starts from.
private func missingSource() throws -> CroisquesseinSnapshot {
    var state = try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-175.json")))
    state.config.setup?.workSource.queueCommand = ""
    state.queue = QueueState()
    return state
}

/// Configuration's detail at the window's minimum size: the window less its sidebar.
@MainActor private var minimumDetail: CGSize {
    CGSize(width: WindowFrame.minimum.width - MainWindow.sidebarWidth, height: WindowFrame.minimum.height)
}

/// S-191: a configuration change made in Configuration is stored by the service, read back by a
/// client that is not the editor, survives a relaunch, and a malformed edit leaves the saved value.
@Suite @MainActor struct Recovery191Tests {
    // MARK: Save, refresh, relaunch
    @Test func aMissingQueueSourceOpensItsFieldAndASavedFixtureCommandShowsOneProjectAfterRelaunch() async throws {
        let bench = await Bench()
        defer { Task { await bench.close() } }
        // Nothing set: Projects says so and its route names the queue command's own field.
        let before = try await bench.readBack()
        #expect(before.queue.queueRead.status == .notSet)
        #expect(BoardViewModel(queue: before.queue).emptyState == .noWorkSource)
        let status = WorkspaceStatus(host: "isolated", lastRefresh: Date())
        #expect(MainWindow.recovery(for: Navigation.projects, status: status, live: true, snapshot: before) == .noSource)
        let navigation = Navigation(view: Navigation.projects)
        navigation.follow(.queueCommand)
        #expect(navigation.view == Navigation.configuration && navigation.item == "work.queue")
        let setup = ConfigSetupModel(config: before.config)
        #expect(setup.target(navigation.item) == .field("work.queue", block: ConfigSetupModel.workSourceAnchor))
        // The field the route names is the one that stores the command.
        let change = try #require(try setup.change("work.queue", to: "  \(Fixture.queue) ").map { try $0.get() })
        #expect(change == .workSource(WorkSourceSettings(queueCommand: Fixture.queue)))
        #expect(await bench.actions().apply(change) == nil)
        // Read back without the editor: stored, run, one project.
        let saved = try await bench.readBack()
        #expect(saved.config.setup?.workSource.queueCommand == Fixture.queue)
        #expect(saved.queue.queueRead.status == .fresh)
        #expect(Set(saved.queue.items.map(\.repository)) == ["example/alpha"])
        #expect(MainWindow.recovery(for: Navigation.projects, status: status, live: true, snapshot: saved) == nil)
        #expect(BoardViewModel(queue: saved.queue).emptyState == nil)
        // Quit and reopen: the new service has the command and reads the same project again.
        await bench.relaunch()
        let reopened = try await bench.readBack()
        #expect(reopened.config.setup?.workSource.queueCommand == Fixture.queue)
        #expect(reopened.queue.queueRead.status == .fresh)
        #expect(reopened.queue.items.map(\.id) == ["S-7"])
        // The reopened field shows the stored value, and storing it again changes nothing.
        let field = ConfigSetupModel(config: reopened.config).projectGroups()
            .flatMap(\.fields).first { $0.id == "work.queue" }
        #expect(field?.value == Fixture.queue)
        #expect(ConfigSetupModel(config: reopened.config).change("work.queue", to: Fixture.queue) == nil)
    }

    // MARK: Malformed input
    @Test func aMalformedEditIsRefusedAndTheSavedSettingStaysAfterRelaunch() async throws {
        let bench = await Bench()
        defer { Task { await bench.close() } }
        let english = try localisation("en")
        let first = try await bench.readBack()
        let settle = try #require(first.config.setup?.settings.settleSeconds)
        // A settle time that is not a number is refused before anything is sent.
        let setup = ConfigSetupModel(config: first.config)
        guard case .failure(let refusal)? = setup.change("source.settle", to: "soon") else {
            Issue.record("expected a refusal")
            return
        }
        #expect(refusal == .seconds(typed: "soon"))
        #expect(refusal.text(bundle: english).contains("soon"))
        // Runaway thresholds out of range are kept as typed with their reasons, and not sent.
        let editor = await bench.editor()
        let stored = editor.runawaySettings
        var broken = stored
        broken.repeatLimit = 0
        broken.burnMultiple = 1
        await editor.setRunawaySettings(broken).value
        #expect(editor.runawayRefusals == [.repeatLimit, .burnMultiple])
        #expect(editor.runawaySettings == broken)
        // A good edit next to them is stored, so the refusal cost nothing else.
        var stop = editor.stopSettings
        stop.gracePeriod += 5
        await editor.setStopSettings(stop).value
        let read = try await bench.readBack()
        #expect(read.config.setup?.settings.settleSeconds == settle)
        #expect(read.config.setup?.execution.runaway.repeatLimit == stored.repeatLimit)
        #expect(read.config.setup?.execution.runaway.burnMultiple == stored.burnMultiple)
        #expect(read.config.setup?.execution.stop.gracePeriod == stop.gracePeriod)
        // Reopened, the editor shows what was saved, not what was refused.
        await bench.relaunch()
        let reopened = await bench.editor()
        #expect(reopened.runawaySettings.repeatLimit == stored.repeatLimit)
        #expect(reopened.runawaySettings.burnMultiple == stored.burnMultiple)
        #expect(reopened.runawayRefusals.isEmpty)
        #expect(reopened.stopSettings.gracePeriod == stop.gracePeriod)
    }

    @Test func aFailedCommandReadsUnlikeAnEmptyQueueAndAFixedCommandRecovers() async throws {
        let bench = await Bench()
        defer { Task { await bench.close() } }
        let english = try localisation("en")
        let actions = bench.actions()
        let store = { (command: String) async throws -> CroisquesseinSnapshot in
            let setup = ConfigSetupModel(config: try await bench.readBack().config)
            let change = try #require(try setup.change("work.queue", to: command).map { try $0.get() })
            #expect(await actions.apply(change) == nil)
            return try await bench.readBack()
        }
        let empty = try await store(Fixture.empty)
        #expect(empty.queue.queueRead.status == .fresh && empty.queue.items.isEmpty)
        #expect(BoardViewModel(queue: empty.queue).emptyState == .emptyQueue)
        let failed = try await store(Fixture.broken)
        #expect(failed.config.setup?.workSource.queueCommand == Fixture.broken)
        #expect(failed.queue.queueRead.status == .failed)
        guard case .failed(let why)? = BoardViewModel(queue: failed.queue).emptyState else {
            Issue.record("expected the failed state, got \(String(describing: BoardViewModel(queue: failed.queue).emptyState))")
            return
        }
        #expect(why.contains("no such queue"), "\(why)")
        // The two read differently, in words and not only in colour.
        let emptyLine = BoardStrings.string(BoardEmptyState.emptyQueue.messageKey, bundle: english)
        let failedLine = BoardStrings.string(BoardEmptyState.failed(why).messageKey, bundle: english)
        #expect(emptyLine != failedLine)
        // Correcting the command brings the project back; a relaunch keeps the corrected one.
        let fixed = try await store(Fixture.queue)
        #expect(fixed.queue.queueRead.status == .fresh && fixed.queue.items.map(\.id) == ["S-7"])
        await bench.relaunch()
        #expect(try await bench.readBack().config.setup?.workSource.queueCommand == Fixture.queue)
    }

    // MARK: Words
    /// S-191 adds no text. What this journey shows and speaks reads in every language, the
    /// missing, failed and empty queue apart, and the group footers' counts in zero, one and many.
    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func theJourneysTextReadsInEachLanguage(locale: String) throws {
        let bundle = try localisation(locale)
        let words = Locale(identifier: locale)
        // The Board table lives in the shared remote UI module, so its own bundle answers.
        let lines = [BoardEmptyState.noWorkSource, .notRead, .failed("x"), .emptyQueue].map {
            BoardStrings.string($0.messageKey)
        }
        #expect(Set(lines).count == lines.count && !lines.contains { $0.hasPrefix("board.") }, "\(lines)")
        let refusal = ConfigSetupModel.Refusal.seconds(typed: "soon").text(bundle: bundle)
        #expect(refusal.contains("soon") && !refusal.contains("%"), "\(locale): \(refusal)")
        let groups = ConfigSetupModel(config: try missingSource().config).projectGroups(bundle: bundle)
        let queue = try #require(groups.flatMap(\.fields).first { $0.id == "work.queue" })
        #expect(queue.value.isEmpty && !queue.label.isEmpty && !queue.label.hasPrefix("workSourceSettings."), "\(locale)")
        for count in [0, 1, 3] {
            for line in [WorkspaceStrings.variables(count, bundle: bundle, locale: words),
                         WorkspaceStrings.mergeQueues(count, bundle: bundle, locale: words)] {
                #expect(!line.contains("%") && (count == 0 || line.contains("\(count)")), "\(locale) \(line)")
            }
        }
        #expect(WorkspaceStrings.mergeQueues(0, bundle: bundle, locale: words)
            != WorkspaceStrings.mergeQueues(1, bundle: bundle, locale: words))
    }

    // MARK: The mounted editors
    @Test func theMountedEditorsScrollToIntegrationsInsideBothEdgesAtTheMinimumWidth() async throws {
        let bench = await Bench()
        defer { Task { await bench.close() } }
        let editor = await bench.editor()
        let snapshot = try await bench.readBack()
        let navigation = Navigation(view: Navigation.configuration)
        let shown = Shown(
            ConfigView(snapshot: snapshot)
                .environment(\.navigation, navigation)
                .environment(\.runSettingsEditor, editor)
                .environment(\.configActions, bench.actions()),
            size: minimumDetail)
        defer { shown.close() }
        // Every group draws its live editors, each section a form of its own.
        for group in ConfigGroup.allCases {
            let frame = try #require(shown.frame(group.anchor), "\(group)")
            #expect(frame.minX >= 0 && frame.maxX <= minimumDetail.width + 0.5, "\(group): \(frame)")
            for section in group.sections {
                let part = try #require(shown.frame(section.anchor), "\(section)")
                #expect(part.height > 10 && part.maxX <= minimumDetail.width + 0.5, "\(section): \(part)")
            }
        }
        let integrations = try #require(shown.frame(ConfigGroup.integrations.anchor))
        #expect(integrations.minY > minimumDetail.height, "starts below the fold: \(integrations)")
        // Programmatic step: the window's route scrolls, as a link or the sidebar does; real wheel
        // input is recorded separately in the native matrix.
        navigation.item = ConfigGroup.integrations.anchor
        shown.settle(10)
        let reached = try #require(shown.frame(ConfigGroup.integrations.anchor))
        #expect(reached.minY >= -1 && reached.minY < minimumDetail.height, "scrolled to: \(reached)")
        let last = try #require(shown.frame(ConfigRunSection.improvement.anchor))
        #expect(last.minX >= 0 && last.maxX <= minimumDetail.width + 0.5, "\(last)")
    }
}
