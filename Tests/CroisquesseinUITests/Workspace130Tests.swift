import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-130.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func boardLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private struct AgentStopped: Error {}

/// A service whose snapshot can fail on demand, and which records the run actions it is sent.
private final class WorkspaceConnection: ServiceConnector, ServiceConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var failing = false
    private var sent: [HostedRunAction] = []
    private let snapshot: CroisquesseinSnapshot

    init(snapshot: CroisquesseinSnapshot) { self.snapshot = snapshot }

    var actions: [HostedRunAction] { lock.withLock { sent } }
    func fail(_ value: Bool) { lock.withLock { failing = value } }

    func connect() async throws -> any ServiceConnection { self }
    func invalidate() {}

    func send(_ data: Data) async throws -> Data {
        let request = try ServiceWire.decode(ServiceRequest.self, from: data)
        switch request {
        case .snapshot:
            if lock.withLock({ failing }) { throw AgentStopped() }
            return try ServiceWire.encode(ServiceResponse.snapshot(snapshot))
        case .runControl(let action, _):
            lock.withLock { sent.append(action) }
            var run = snapshot.hostedRun
            run?.stopping = true
            let state = ServiceState(
                engine: EngineIdentity(processID: 0, startedAt: .distantPast), heartbeats: 0,
                lastHeartbeat: .distantPast, accounts: AccountsState(), cliSearchPath: .init(folders: []),
                configSettings: ConfigSettings(), workSourceSettings: WorkSourceSettings(), hostedRun: run)
            return try ServiceWire.encode(ServiceResponse.state(state))
        default:
            return try ServiceWire.encode(ServiceResponse.refused("unexpected request"))
        }
    }
}

/// S-130: Projects opens from the sidebar on the ranked queue, under the host and the last good
/// refresh; a run shows in the toolbar only while active or scheduled.
@Suite @MainActor struct Workspace130Tests {
    // MARK: Opening Projects

    @Test func aSingleClickOpensProjectsAndARowSelectsByKeyboardOrPointer() throws {
        // Projects sits under Workspace, after Overview (S-161).
        let sections = ViewCatalog.sidebarSections
        #expect(sections.map(\.group) == [.workspace, .attention, .management])
        #expect(sections.first?.entries.map(\.name) == [Navigation.overview, Navigation.projects, Navigation.sessions])
        #expect(sections.flatMap(\.entries).map(\.name).sorted() == ViewCatalog.mainViews.map(\.name).sorted())

        // One sidebar selection opens Projects, clearing the previous destination's row.
        let navigation = Navigation(view: "accounts", item: "codex")
        navigation.destination = Navigation.projects
        #expect(navigation.view == Navigation.projects && navigation.item == nil)

        // The list's one selection binding takes a click and an arrow key alike.
        let selection = ProjectsView.selection(in: navigation)
        selection.wrappedValue = "S-131"
        #expect(navigation.item == "S-131")
        selection.wrappedValue = "S-12"
        #expect(navigation.item == "S-12" && selection.wrappedValue == "S-12")
        // Choosing the open destination again keeps the row; another destination clears it.
        navigation.destination = Navigation.projects
        #expect(navigation.item == "S-12")
        navigation.destination = nil
        #expect(navigation.view == nil && navigation.item == nil)

        // A jump to the board, from the decision log or a link, lands on the row in Projects.
        navigation.show(Navigation.board, item: "S-130")
        #expect(navigation.view == Navigation.projects && navigation.item == "S-130")
    }

    @Test func projectsListsTheQueueInRankOrderWithItsCounts() throws {
        let model = ProjectsListModel(snapshot: try workspace())
        #expect(model.rows.map(\.rank) == [1, 2, 3, 4, 5])
        #expect(model.rows.map(\.id) == ["B-26", "S-130", "S-131", "S-12", "B-4"])
        #expect(model.rows.map(\.status) == [.eligible, .eligible, .waitingOnItem, .waitingOnDecision, .eligible])
        #expect(model.total == 5 && model.ready == 3 && model.waiting == 2)
        #expect(model.staleMark == nil && model.emptyState == nil)

        let empty = ProjectsListModel(snapshot: .empty)
        #expect(empty.rows.isEmpty && empty.total == 0 && empty.emptyState == .noWorkSource)
    }

    // MARK: Refresh

    @Test func aFailedReloadKeepsTheLastSuccessTimeAndDisablesWrites() async throws {
        let state = try workspace()
        let connection = WorkspaceConnection(snapshot: state)
        let clock = ManualClock()
        let model = MainWindowModel(client: ServiceClient(connector: connection), clock: clock, host: "Studio")

        // Before the first answer nothing can be written and the header says so.
        #expect(model.status == WorkspaceStatus(host: "Studio", lastRefresh: nil))
        #expect(!model.status.writesEnabled && model.workActions == nil)
        let english = try localisation("en")
        #expect(WorkspaceStrings.lastRefresh(nil, bundle: english) == "Not refreshed yet")

        await model.reload()
        let good = clock.now
        #expect(model.lastRefresh == good && model.status.writesEnabled)
        #expect(model.workActions != nil && model.configActions != nil && model.sessionActions != nil)

        clock.advance(by: .seconds(120))
        connection.fail(true)
        await model.reload()
        #expect(model.lastRefresh == good, "a failed reload keeps the last success time")
        #expect(model.unavailable != nil && model.snapshot == state)
        #expect(!model.status.writesEnabled)
        #expect(model.workActions == nil && model.configActions == nil && model.sessionActions == nil)
        #expect(model.accountActions == nil && model.inboxActions == nil && model.metricsActions == nil)
        #expect(!ProjectsView.canWorkProject(status: model.status, hasRunControl: true, capture: false))

        connection.fail(false)
        clock.advance(by: .seconds(2))
        await model.reload()
        #expect(model.lastRefresh == clock.now && model.status.writesEnabled && model.workActions != nil)
        #expect(ProjectsView.canWorkProject(status: model.status, hasRunControl: true, capture: false))
        // A window without a run control offers Work project but cannot open it.
        #expect(!ProjectsView.canWorkProject(status: model.status, hasRunControl: false, capture: false))
    }

    // MARK: The run indicator

    @Test func anActiveOrScheduledIndicatorOpensSessionsWithStopReachable() async throws {
        let state = try workspace()
        let pending = try #require(state.runControl?.pending)
        var idleControl = try #require(state.runControl)
        idleControl.pending = nil

        let scheduled = RunControlModel(capture: try #require(state.runControl), now: state.now)
        #expect(RunIndicator.Kind(scheduled) == .scheduled(pending.reset))
        let running = RunControlModel(capture: idleControl, now: state.now, run: state.hostedRun)
        #expect(RunIndicator.Kind(running) == .running(stopping: false))
        let idle = RunControlModel(capture: idleControl, now: state.now)
        #expect(RunIndicator.Kind(idle) == nil)

        // Idle keeps the toolbar clear; an active or scheduled run puts the indicator there.
        #expect(!MainWindow.showsRun(idle) && !MainWindow.showsRun(nil))
        #expect(MainWindow.showsRun(scheduled) && MainWindow.showsRun(running))

        // The indicator opens Sessions.
        let navigation = Navigation(view: Navigation.projects, item: "S-130")
        RunIndicator.open(in: navigation)
        #expect(navigation.view == Navigation.sessions && navigation.item == nil)

        // Its Stop reaches the service for the running run.
        let connection = WorkspaceConnection(snapshot: state)
        let live = RunControlModel(client: ServiceClient(connector: connection), clock: ManualClock())
        live.observe(state.hostedRun)
        #expect(RunIndicator.Kind(live) == .running(stopping: false))
        await live.stop()
        #expect(connection.actions == [.stop(run: "run-130", now: false)])
        #expect(RunIndicator.Kind(live) == .running(stopping: true))
    }

    // MARK: Strings

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func visibleAndAccessibleLabelsCarryEveryLocale(_ locale: String) throws {
        let bundle = try localisation(locale)
        let board = try boardLocalisation(locale)
        let language = Locale(identifier: locale)
        for key in WorkspaceStrings.keys {
            #expect(WorkspaceStrings.text(key, bundle: bundle) != key, "\(locale) \(key)")
        }
        for group in SidebarGroup.allCases {
            #expect(group.title(bundle: bundle) != "workspace.group.\(group.rawValue)", "\(locale) \(group)")
        }

        // Zero, singular and plural counts.
        for count in [WorkspaceStrings.items, WorkspaceStrings.ready, WorkspaceStrings.waiting] {
            let zero = count(0, bundle, language)
            let one = count(1, bundle, language)
            let many = count(2, bundle, language)
            #expect(!zero.contains("0") && !zero.isEmpty, "\(locale) zero: \(zero)")
            #expect(one.contains("1") && many.contains("2"), "\(locale): \(one) / \(many)")
            #expect(!one.contains("%") && !many.contains("%"), "\(locale): \(one) / \(many)")
        }
        if locale != "ja" {
            let one = WorkspaceStrings.items(1, bundle: bundle, locale: language).replacingOccurrences(of: "1", with: "")
            let many = WorkspaceStrings.items(2, bundle: bundle, locale: language).replacingOccurrences(of: "2", with: "")
            #expect(one != many, "\(locale) has a plural form")
        }

        // Accessible names carry their content in the locale's words.
        let row = try #require(ProjectsListModel(snapshot: try workspace()).rows.first { $0.id == "S-131" })
        let spoken = WorkspaceStrings.row(row, bundle: bundle, boardBundle: board, locale: language)
        for part in ["3", row.title, "S-131", "WORKSPACE", row.status.word(bundle: board)] {
            #expect(spoken.contains(part), "\(locale) row: \(spoken)")
        }
        #expect(!spoken.contains("%") && !spoken.contains("board.status"), "\(locale) row: \(spoken)")
        #expect(WorkspaceStrings.host("Studio", bundle: bundle).contains("Studio"))
        let utc = try #require(TimeZone(identifier: "UTC"))
        let refreshed = WorkspaceStrings.lastRefresh(
            try #require(try workspace().now), bundle: bundle, locale: language, timeZone: utc)
        #expect(refreshed.contains(":30") && !refreshed.contains("%"), "\(locale): \(refreshed)")
        let reset = RunReset(provider: .codex, at: try Date("2026-12-17T14:00:00Z", strategy: .iso8601))
        let scheduled = WorkspaceStrings.run(.scheduled(reset), bundle: bundle, locale: language, timeZone: utc)
        #expect(scheduled.contains("17") && scheduled.contains(":00") && !scheduled.contains("%"), "\(locale): \(scheduled)")
        let running = WorkspaceStrings.run(.running(stopping: false), bundle: bundle)
        let open = WorkspaceStrings.openSessions(running, bundle: bundle)
        #expect(open.hasPrefix(running) && open.count > running.count + 2, "\(locale): \(open)")
    }

    // MARK: Captures

    @Test func theWorkspaceCapturesDrawEachStateInBothAppearances() throws {
        let state = try workspace()
        let views = ["workspace-130", "workspace-130-scheduled", "workspace-130-running",
                     "workspace-130-sessions", "workspace-130-failed"]
        for view in views {
            #expect(ViewCatalog.names.contains(view))
            #expect(!ViewCatalog.mainViews.map(\.name).contains(view))
        }
        let size = CGSize(width: 1180, height: 640)
        var frames: [CaptureBitmap] = []
        for view in views {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(
                    Capture.render(view: view, snapshot: state, appearance: appearance, size: size, focus: "S-131")))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
        // The selected row is drawn: the same state without it differs.
        let unselected = Capture.render(view: "workspace-130", snapshot: state, appearance: .light, size: size)
        #expect(unselected != frames[0])
    }

    @Test func theCaptureCommandWritesAWorkspacePairFromTheFixture() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-130-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for appearance in ["light", "dark"] {
            let result = Capture.run(arguments: [
                "--view", "workspace-130", "--state", workspaceState.path, "--appearance", appearance,
                "--out", out.path, "--focus", "S-131", "--size", "900x560",
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("workspace-130-\(appearance).png").path))
        }
    }
}
