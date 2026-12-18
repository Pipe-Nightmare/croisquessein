import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import Observation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-163.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

/// Workspace memory kept in the test.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]

    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// The window's navigation on the Studio, attached to memory kept in the test, on `project`.
@MainActor private func window(on project: String?) -> Navigation {
    let navigation = Navigation()
    navigation.attach(host: "Studio", store: MemoryStore())
    navigation.open(project: project)
    return navigation
}

/// `view` in a real AppKit window of `size`, laid out and drawn as the app draws it, though never
/// ordered in: nothing takes the pointer or the keyboard. The caller closes the window.
@MainActor private func host<V: View>(_ view: V, size: CGSize) -> (window: NSWindow, view: NSHostingView<V>) {
    let host = NSHostingView(rootView: view)
    let shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered,
                         defer: false)
    shell.isReleasedWhenClosed = false
    shell.contentView = host
    shell.setContentSize(size)
    settle(shell, host)
    return (shell, host)
}

@MainActor private func settle(_ shell: NSWindow, _ host: NSView) {
    for _ in 0..<4 {
        shell.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        shell.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
}

/// A queue of `count` rows spread over three projects in turn, each waiting on the row three
/// before it in its own project, with the last one waiting on a row in another project.
private func generated(_ count: Int, from base: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
    var state = base
    let projects = ["alpha", "beta", "gamma"]
    state.queue.items = (0..<count).map { index in
        let project = projects[index % 3]
        let number = index / 3 + 1
        var waits: [String] = []
        if index >= 3 { waits = ["\(project)/S-\(number - 1)"] }
        if index == count - 1 { waits = ["\(projects[(index + 1) % 3])/S-1"] }
        return QueueItem(id: "\(project)/S-\(number)", title: "Generated slice \(number) of \(project)",
                         repository: "example/\(project)", itemClass: .slice, version: "v1.4.0", lane: "BULK",
                         tier: .tier(2), waitsOnItems: waits, waitsOnDecisions: [], landing: "origin/master",
                         skill: "do-slice")
    }
    state.queue.decisions = []
    return state
}

/// S-163 at scale, outside the gate and outside scoped coverage, which refuses a skipped test:
/// `CROISQUESSEIN_SOAK=1 swift test --filter Workspace163SoakTests`.
@Suite @MainActor struct Workspace163SoakTests {
    /// 2,125 generated rows across three projects, outside the gate: `CROISQUESSEIN_SOAK=1`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CROISQUESSEIN_SOAK"] == "1"))
    func twoThousandRowsFindTheLastAndReturnFromABlockerInPlace() throws {
        let state = generated(2_125, from: try workspace())
        let last = try #require(state.queue.items.last)
        let navigation = window(on: nil)
        navigation.search = last.id
        let found = ProjectsListModel(snapshot: state, query: navigation.query)
        #expect(found.shown.map(\.id) == [last.id])
        ProjectsView.openFirstMatch(found, in: navigation)
        navigation.search = ""
        let all = ProjectsListModel(snapshot: state)
        let page = try #require(all.pageIndex(of: last.id, size: 8))
        #expect(page == all.page(page, size: 8).count - 1)

        // Its blocker sits in another project; follow it, then Back to the list.
        let trace = try #require(ItemTraceModel(snapshot: state, item: last.id))
        guard case .item(let blocker)? = trace.waits.first else {
            Issue.record("expected a blocker, got \(trace.waits)")
            return
        }
        navigation.trace(to: blocker.id)
        navigation.returnToList()
        #expect(navigation.item == last.id && all.pageIndex(of: navigation.item, size: 8) == page)

        // Drawn: the selected row's page and nothing else, however long the queue.
        let probe = LayoutProbe()
        let size = CGSize(width: 1200, height: 600)
        let (shell, view) = host(ProjectsView(snapshot: state).environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe).frame(width: size.width, height: size.height), size: size)
        defer { shell.close() }
        settle(shell, view)
        #expect(probe.drawn.contains(last.id) && probe.drawn.count <= ProjectsView.pageSize(for: size.height),
                "\(probe.drawn.sorted()) drawn, \(probe.seen.count) ever")
    }
}
