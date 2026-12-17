import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-135.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func boardLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private let alpha = "example/alpha"
private let beta = "example/beta"

/// The lane `lane` of `repository` in `model`.
private func group(_ model: ProjectLanesModel, _ repository: String, _ lane: String) throws -> LaneGroup {
    try #require(model.group(LaneKey(repository: repository, lane: lane)), "\(repository) \(lane)")
}

/// A queue row keyed `id` in `lane`, of class `kind`, waiting on `waits`.
private func item(
    _ id: String, lane: String, repository: String = "example/alpha", kind: QueueItem.ItemClass = .slice,
    waits: [String] = []
) -> QueueItem {
    QueueItem(id: id, title: id, repository: repository, itemClass: kind, version: "v1.4.0", lane: lane,
              tier: .tier(2), waitsOnItems: waits, landing: "origin/master", skill: "do-slice")
}

/// A queue command's output: `rows`, then the `lanes` field's JSON text when given.
private func queue(_ rows: [String], lanes: String? = nil) -> String {
    let field = lanes.map { #","lanes":\#($0)"# } ?? ""
    return #"{"format":1,"items":[\#(rows.joined(separator: ","))]\#(field)}"#
}

/// One row of a queue command's output.
private func row(_ id: String, lane: String, repository: String = "example/alpha", kind: Int = 2) -> String {
    #"{"id":"\#(id)","title":"\#(id)","repository":"\#(repository)","class":\#(kind),"version":"v1.4.0","lane":"\#(lane)","landing":"origin/master","skill":"do-slice"}"#
}

/// Workspace memory kept in the test.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]

    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// Which response the fake queue command gives next.
private final class Responses: @unchecked Sendable {
    private let lock = NSLock()
    private var scripts: [FakeProcessRunner.Script]

    init(_ scripts: [FakeProcessRunner.Script]) { self.scripts = scripts }

    func next() -> FakeProcessRunner.Script {
        lock.withLock { scripts.count > 1 ? scripts.removeFirst() : scripts[0] }
    }
}

/// S-135: Projects' Lanes tab groups the queue's own rows by repository and declared lane, each
/// with its owner, totals, ready and waiting counts and first eligible row in source order, the
/// same whichever work kind is filtered; legacy sources with incomplete lane metadata still group,
/// and say what they leave out.
@Suite @MainActor struct Workspace135Tests {
    // MARK: Groups and kinds

    @Test func aLaneWithAnIssueAndASliceStaysOneGroupWithSeparateKindFilters() throws {
        let state = try workspace()
        let all = ProjectLanesModel(snapshot: state)
        let loop = try group(all, alpha, "LOOP")
        #expect(loop.rows.map(\.id) == ["alpha/B-26", "alpha/S-139", "alpha/H-8"])
        #expect(loop.kinds == [.init(kind: .urgentDefect, count: 1), .init(kind: .slice, count: 1), .init(kind: .chore, count: 1)])
        // Each repository's lane is one group, never split by kind.
        let keys = all.groups.map(\.key)
        #expect(Set(keys).count == keys.count)

        // Filtering slices narrows every lane's rows, and each lane stays one group with its kinds.
        let slices = ProjectLanesModel(snapshot: state, query: WorkQuery(filters: WorkFilters(kind: .slice)))
        #expect(slices.groups.map(\.key) == keys, "a kind filter drops and splits no lane")
        let sliceLoop = try group(slices, alpha, "LOOP")
        #expect(sliceLoop.rows.map(\.id) == ["alpha/S-139"] && sliceLoop.kinds == loop.kinds)
        #expect(sliceLoop.next == nil && sliceLoop.waiting == 1, "S-139 waits on B-26")
        #expect(try group(slices, alpha, "CHORES").total == 0)

        // The defects in the same lane: its next item is the issue.
        let defects = ProjectLanesModel(snapshot: state, query: WorkQuery(filters: WorkFilters(kind: .urgentDefect)))
        let defectLoop = try group(defects, alpha, "LOOP")
        #expect(defectLoop.rows.map(\.id) == ["alpha/B-26"] && defectLoop.next?.id == "alpha/B-26")

        // A lane filter keeps only that lane, in each repository that has it.
        let chart = ProjectLanesModel(snapshot: state, query: WorkQuery(filters: WorkFilters(lane: "CHART")))
        #expect(chart.groups.map(\.key) == [LaneKey(repository: beta, lane: "CHART")])
        // A search keeps the groups it matches in, and hides the rest.
        let searched = ProjectLanesModel(snapshot: state, query: WorkQuery(search: "tide"))
        #expect(searched.groups.map(\.key) == [LaneKey(repository: beta, lane: "CHART")])
        #expect(try group(searched, beta, "CHART").rows.map(\.id) == ["beta/S-20"])
    }

    @Test func totalsWaitingAndTheFirstEligibleRowFollowSourceOrder() throws {
        let state = try workspace()
        let all = ProjectLanesModel(snapshot: state)
        // Declared lanes in the source's order, then lanes only rows name, then work with no lane,
        // repository by repository in queue order.
        #expect(all.groups.map(\.key) == [
            LaneKey(repository: alpha, lane: "LOOP"), LaneKey(repository: alpha, lane: "WORKSPACE"),
            LaneKey(repository: alpha, lane: "DOCS"), LaneKey(repository: alpha, lane: "CHORES"),
            LaneKey(repository: alpha, lane: ""), LaneKey(repository: beta, lane: "CHART"),
        ])

        let loop = try group(all, alpha, "LOOP")
        #expect(loop.total == 3 && loop.ready == 2 && loop.waiting == 1 && loop.next?.id == "alpha/B-26")
        let workspaceLane = try group(all, alpha, "WORKSPACE")
        #expect(workspaceLane.total == 2 && workspaceLane.ready == 0 && workspaceLane.waiting == 2)
        #expect(workspaceLane.next == nil)
        #expect(WorkspaceStrings.laneNoNext(workspaceLane, narrowed: false) == WorkspaceStrings.text("workspace.lane.next.none"))
        let chart = try group(all, beta, "CHART")
        #expect(chart.rows.map(\.id) == ["beta/B-26", "beta/S-20", "beta/S-21"] && chart.next?.id == "beta/B-26")
        #expect(chart.ready == 2 && chart.waiting == 1)

        // An empty declared lane is shown, with nothing next.
        let docs = try group(all, alpha, "DOCS")
        #expect(docs.declared && docs.total == 0 && docs.ready == 0 && docs.waiting == 0 && docs.next == nil)
        #expect(WorkspaceStrings.laneNoNext(docs, narrowed: false) == "No work in this lane")
        #expect(WorkspaceStrings.laneNoNext(docs, narrowed: true) == "Nothing in this lane matches the search and filters")

        // Sorting the list never changes a lane's rows or its next item.
        let sorted = ProjectLanesModel(snapshot: state, query: WorkQuery(sort: WorkSort(.title, reversed: true)))
        #expect(sorted.groups == all.groups)

        // The first eligible row is the first in source order that nothing holds back.
        let queue = QueueState(items: [
            item("S-1", lane: "L", waits: ["S-9"]), item("S-2", lane: "L"), item("S-3", lane: "L"),
            item("S-9", lane: "M"),
        ], queueRead: CommandRead(isSet: true, readAt: Date(timeIntervalSince1970: 0)))
        let first = try group(ProjectLanesModel(snapshot: CroisquesseinSnapshot(queue: queue)), alpha, "L")
        #expect(first.next?.id == "S-2" && first.total == 3 && first.ready == 2 && first.waiting == 1)
    }

    // MARK: Owners and coverage

    @Test func missingOwnerUnassignedWorkAndIncompleteCoverageAreExplicit() throws {
        let state = try workspace()
        let all = ProjectLanesModel(snapshot: state)
        #expect(try group(all, alpha, "LOOP").owner == .named("Ana Ruiz"))
        let docs = try group(all, alpha, "DOCS")
        #expect(docs.owner == .unnamed && WorkspaceStrings.laneOwner(docs.owner) == "No owner named")
        let chores = try group(all, alpha, "CHORES")
        #expect(!chores.declared && chores.owner == .notSupplied)
        #expect(WorkspaceStrings.laneOwner(chores.owner) == "Owner not supplied by the source")
        let unassigned = try group(all, alpha, "")
        #expect(unassigned.key.isUnassigned && unassigned.rows.map(\.id) == ["alpha/H-10"])
        #expect(WorkspaceStrings.laneName(unassigned.key) == "No lane")
        #expect(try group(all, beta, "CHART").owner == .notSupplied)

        #expect(all.coverage == [.notDeclared(repository: beta), .undeclared(count: 1), .unassigned(count: 1), .refused(count: 1)])
        let lines = all.coverage.map { WorkspaceStrings.laneCoverage($0, among: [alpha, beta], locale: Locale(identifier: "en")) }
        #expect(lines == [
            "beta declares no lanes: its lanes come from its rows, with no owners",
            "1 lane is not declared by the source", "1 item has no lane", "1 lane entry could not be read",
        ])
        // Each project says only its own gaps; refused entries name no project, so both say them.
        #expect(ProjectLanesModel(snapshot: state, project: alpha).coverage
            == [.undeclared(count: 1), .unassigned(count: 1), .refused(count: 1)])
        #expect(ProjectLanesModel(snapshot: state, project: beta).coverage == [.notDeclared(repository: beta), .refused(count: 1)])

        // A source declaring every lane it uses, with no refusals, has nothing to say.
        var complete = state
        complete.queue.items = state.queue.items.filter { $0.repository == alpha && ["LOOP", "WORKSPACE"].contains($0.lane) }
        complete.queue.refusedLanes = []
        #expect(ProjectLanesModel(snapshot: complete).coverage.isEmpty)

        // A legacy source declares nothing: rows still group by repository and lane, owners unknown.
        var legacy = state
        legacy.queue.lanes = nil
        legacy.queue.refusedLanes = []
        let inferred = ProjectLanesModel(snapshot: legacy)
        #expect(inferred.groups.map(\.key) == [
            LaneKey(repository: alpha, lane: "LOOP"), LaneKey(repository: alpha, lane: "WORKSPACE"),
            LaneKey(repository: alpha, lane: "CHORES"), LaneKey(repository: alpha, lane: ""),
            LaneKey(repository: beta, lane: "CHART"),
        ])
        #expect(inferred.groups.allSatisfy { !$0.declared && $0.owner == .notSupplied })
        #expect(inferred.coverage == [.notDeclared(repository: alpha), .notDeclared(repository: beta), .unassigned(count: 1)])
    }

    // MARK: Drill down and Back

    @Test func drillDownAndBackRetainFilters() throws {
        let state = try workspace()
        let store = MemoryStore()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: store)
        navigation.open(project: nil)
        navigation.updatePlace { $0.tab = .lanes }
        navigation.filter(.kind, "2")
        navigation.sort = WorkSort(.title)
        let before = navigation.place
        let overview = ProjectLanesModel(snapshot: state, project: navigation.project, query: navigation.query)

        // Opening the mixed lane lists its rows under the same filters, in source order.
        let opened = try group(overview, alpha, "LOOP")
        #expect(opened.rows.map(\.id) == ["alpha/S-139"])
        ProjectsView.selection(in: navigation).wrappedValue = "alpha/S-139"

        // Back to lanes: the tab, filters and sort are as they were, and the row stays selected.
        let after = navigation.place
        #expect(after.tab == .lanes && after.filters == before.filters && after.sort == before.sort)
        #expect(after.selection == "alpha/S-139")
        #expect(ProjectLanesModel(snapshot: state, project: navigation.project, query: navigation.query) == overview)

        // The declared empty lane opens too, with nothing next, and the filters still hold.
        let docs = try group(overview, alpha, "DOCS")
        #expect(docs.rows.isEmpty && docs.next == nil)

        // A lane the filters no longer hold shows every lane again rather than an empty page.
        navigation.filter(.lane, "CHART")
        let narrowed = ProjectLanesModel(snapshot: state, project: navigation.project, query: navigation.query)
        #expect(narrowed.group(opened.key) == nil && !narrowed.groups.isEmpty)
        navigation.filter(.lane, nil)

        // Each project keeps its own tab, and the place survives a relaunch.
        navigation.open(project: beta)
        #expect(navigation.place.tab == .queue)
        navigation.open(project: nil)
        #expect(navigation.place.tab == .lanes && navigation.place.filters == ["kind=2"])
        let relaunched = Navigation()
        relaunched.attach(host: "Studio", store: store)
        #expect(relaunched.place.tab == .lanes && relaunched.place.filters == ["kind=2"])
        #expect(ProjectsView.tabs == [.queue, .lanes, .roadmap])
    }

    // MARK: The source

    @Test func theAdapterPassesSuppliedMissingAndMalformedLanes() throws {
        let rows = [row("S-1", lane: "LOOP"), row("S-2", lane: "-"), row("S-3", lane: "LOOP", repository: beta)]

        // Supplied: kept in order, a blank owner names no one, and every row still reads.
        let supplied = try WorkSourceAdapter.parse(queue(rows, lanes: #"""
            [{"repository":"example/alpha","lane":"LOOP","owner":" Ana "},{"repository":"example/alpha","lane":"DOCS","owner":"  "},
             {"repository":"example/beta","lane":"LOOP","later":1}]
            """#)).get()
        #expect(supplied.lanes == [
            DeclaredLane(repository: alpha, lane: "LOOP", owner: "Ana"), DeclaredLane(repository: alpha, lane: "DOCS"),
            DeclaredLane(repository: beta, lane: "LOOP"),
        ])
        #expect(supplied.refusedLanes.isEmpty && supplied.items.count == 3 && supplied.refused.isEmpty)

        // Missing, or null: nothing declared and nothing refused.
        for output in [queue(rows), queue(rows, lanes: "null")] {
            let reading = try WorkSourceAdapter.parse(output).get()
            #expect(reading.lanes == nil && reading.refusedLanes.isEmpty && reading.items.count == 3)
        }

        // Not a list: nothing declared, one refusal, and the queue is untouched.
        let text = try WorkSourceAdapter.parse(queue(rows, lanes: #""LOOP""#)).get()
        #expect(text.lanes == nil && text.items.count == 3 && text.refused.isEmpty)
        #expect(text.refusedLanes.map(\.reason) == ["'lanes' is not a list"])

        // Bad entries are refused with why; the rest are kept.
        let malformed = try WorkSourceAdapter.parse(queue(rows, lanes: #"""
            [{"lane":"X"},{"repository":"r","lane":"  "},null,{"repository":"r","lane":"Y","owner":7},5,
             {"repository":"r","lane":"Y"},{"repository":"r","lane":"Y","owner":"Z"}]
            """#)).get()
        #expect(malformed.lanes == [DeclaredLane(repository: "r", lane: "Y")])
        #expect(malformed.refusedLanes.map(\.index) == [0, 1, 2, 3, 4, 6])
        let reasons = malformed.refusedLanes.map(\.reason)
        #expect(reasons[0] == "'repository' is missing" && malformed.refusedLanes[0].id == "X")
        #expect(reasons[1] == "'lane' is blank" && reasons[2] == "is null, expected a lane")
        #expect(reasons[3].hasPrefix("'owner' is not a") && reasons[4] == "is not an object")
        #expect(reasons[5] == "repeats an earlier lane in r")
        #expect(malformed.items.count == 3)

        // The rows of a legacy source still group, with no lane said plainly.
        let legacy = try WorkSourceAdapter.parse(queue(rows)).get()
        let model = ProjectLanesModel(snapshot: CroisquesseinSnapshot(queue: QueueState(
            items: legacy.items, queueRead: CommandRead(isSet: true, readAt: Date(timeIntervalSince1970: 0)))))
        #expect(model.groups.map(\.key) == [
            LaneKey(repository: alpha, lane: "LOOP"), LaneKey(repository: alpha, lane: ""), LaneKey(repository: beta, lane: "LOOP"),
        ])
    }

    @Test func theWorkSourceKeepsLanesWithTheQueueAndDropsThemWithTheCommand() async throws {
        let declared = queue([row("S-1", lane: "LOOP")], lanes: #"[{"repository":"example/alpha","lane":"LOOP","owner":"Ana"}]"#)
        let responses = Responses([
            .exits(0, lines: [declared]),
            .exits(2, stderr: "queue: cannot read origin/master"),
            .exits(0, lines: [queue([row("S-1", lane: "LOOP")], lanes: #"[{"lane":"LOOP"}]"#)]),
        ])
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: "queue"), runner: FakeProcessRunner { _ in responses.next() },
            clock: ManualClock(), home: FileManager.default.temporaryDirectory)

        let fresh = await source.refresh()
        #expect(fresh.lanes == [DeclaredLane(repository: alpha, lane: "LOOP", owner: "Ana")] && fresh.refusedLanes.isEmpty)
        // The snapshot carries them, and a state file without them reads as none declared.
        let bytes = try JSONEncoder().encode(fresh)
        #expect(try JSONDecoder().decode(QueueState.self, from: bytes) == fresh)
        #expect(try JSONDecoder().decode(QueueState.self, from: Data("{}".utf8)).lanes == nil)

        // A failed read keeps the last good lanes with the rows.
        let stale = await source.itemBoundary()
        #expect(stale.queueRead.status == .stale && stale.lanes == fresh.lanes)
        // A fresh read replaces them, refusals included.
        let replaced = await source.refresh()
        #expect(replaced.lanes == [] && replaced.refusedLanes.map(\.reason) == ["'repository' is missing"])
        // A new command drops them with its rows.
        await source.update(WorkSourceSettings(queueCommand: "other"))
        let dropped = await source.state
        #expect(dropped.lanes == nil && dropped.refusedLanes.isEmpty && dropped.items.isEmpty)
    }

    // MARK: Strings

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func visibleAndAccessibleLabelsCarryEveryLocale(_ locale: String) throws {
        let bundle = try localisation(locale)
        let board = try boardLocalisation(locale)
        let language = Locale(identifier: locale)
        let english = try localisation("en")
        // Formats with no words of their own, and plural keys, whose forms are checked below.
        let unworded: Set<String> = [
            "workspace.lane.kind", "workspace.lane.withOwner", "workspace.lane.summary",
            "workspace.lanes.coverage.undeclared", "workspace.lanes.coverage.unassigned", "workspace.lanes.coverage.refused",
        ]
        for key in WorkspaceStrings.laneKeys {
            let text = WorkspaceStrings.text(key, bundle: bundle)
            #expect(text != key, "\(locale) \(key)")
            if locale != "en", !unworded.contains(key) {
                #expect(text != WorkspaceStrings.text(key, bundle: english), "\(locale) \(key) is translated")
            }
        }

        // Zero, singular and plural counts on each lane and in each coverage gap.
        let counts: [(Int) -> String] = [
            { WorkspaceStrings.items($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.ready($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.waiting($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.laneCoverage(.undeclared(count: $0), bundle: bundle, locale: language) },
            { WorkspaceStrings.laneCoverage(.unassigned(count: $0), bundle: bundle, locale: language) },
            { WorkspaceStrings.laneCoverage(.refused(count: $0), bundle: bundle, locale: language) },
        ]
        for (index, count) in counts.enumerated() {
            let zero = count(0)
            let one = count(1)
            let many = count(3)
            #expect(!zero.isEmpty && !zero.contains("0") && !zero.contains("%"), "\(locale) \(index) zero: \(zero)")
            #expect(one.contains("1") && many.contains("3") && !one.contains("%") && !many.contains("%"), "\(locale) \(index)")
            if locale != "ja", index >= 3 {  // Japanese counts have one form; "2 ready" has one in English too.
                #expect(one.replacingOccurrences(of: "1", with: "") != many.replacingOccurrences(of: "3", with: ""),
                        "\(locale) has a plural form: \(one) / \(many)")
            }
        }

        // Every visible and spoken sentence with its values filled and no format left over.
        let state = try workspace()
        let model = ProjectLanesModel(snapshot: state)
        let loop = try group(model, alpha, "LOOP")
        let docs = try group(model, alpha, "DOCS")
        let none = try group(model, alpha, "")
        let next = try #require(loop.next)
        let sentences = [
            WorkspaceStrings.tab(.queue, bundle: bundle), WorkspaceStrings.tab(.lanes, bundle: bundle),
            WorkspaceStrings.laneName(none.key, bundle: bundle),
            WorkspaceStrings.laneOwner(.named("Ana Ruiz"), bundle: bundle),
            WorkspaceStrings.laneOwner(.unnamed, bundle: bundle), WorkspaceStrings.laneOwner(.notSupplied, bundle: bundle),
            WorkspaceStrings.laneNext(next, bundle: bundle),
            WorkspaceStrings.laneNoNext(docs, narrowed: false, bundle: bundle),
            WorkspaceStrings.laneNoNext(docs, narrowed: true, bundle: bundle),
            WorkspaceStrings.laneNoNext(try group(model, alpha, "WORKSPACE"), narrowed: false, bundle: bundle),
            WorkspaceStrings.laneKind(.init(kind: .slice, count: 2), bundle: bundle, boardBundle: board, locale: language),
            WorkspaceStrings.laneKindFilter(.urgentDefect, bundle: bundle, boardBundle: board),
            WorkspaceStrings.laneOpen(loop.key, bundle: bundle),
            WorkspaceStrings.laneSummary(loop, project: "alpha", bundle: bundle, locale: language),
            WorkspaceStrings.laneSummary(none, bundle: bundle, locale: language),
            WorkspaceStrings.laneCoverage(.notDeclared(repository: beta), bundle: bundle),
        ]
        for sentence in sentences {
            #expect(!sentence.contains("%") && !sentence.isEmpty, "\(locale): \(sentence)")
        }
        #expect(sentences[3].contains("Ana Ruiz") && sentences[6].contains("B-26") && sentences[6].contains(next.title))
        #expect(sentences[10].contains("2") && sentences[10].contains(BoardStrings.className(.slice, bundle: board)))
        #expect(sentences[11].contains(BoardStrings.className(.urgentDefect, bundle: board)) && sentences[12].contains("LOOP"))
        #expect(sentences[13].contains("LOOP") && sentences[13].contains("alpha") && sentences[13].contains("Ana Ruiz")
            && sentences[13].contains("B-26"))
        #expect(sentences[14].contains(sentences[2]) && sentences[15].contains("beta"))
    }

    // MARK: Captures

    @Test func theWorkspaceCapturesDrawEachStateInBothAppearances() throws {
        let state = try workspace()
        let views = ["workspace-135", "workspace-135-project", "workspace-135-legacy", "workspace-135-filtered",
                     "workspace-135-lane", "workspace-135-empty", "workspace-135-queue", "workspace-135-stale"]
        for view in views {
            #expect(ViewCatalog.names.contains(view))
            #expect(!ViewCatalog.mainViews.map(\.name).contains(view))
        }
        var frames: [CaptureBitmap] = []
        for view in views {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(
                    view: view, snapshot: state, appearance: appearance, size: CGSize(width: 1180, height: 1100))))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }

    @Test func theCaptureCommandWritesAWorkspacePairFromTheFixture() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-135-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for appearance in ["light", "dark"] {
            let result = Capture.run(arguments: [
                "--view", "workspace-135-lane", "--state", workspaceState.path, "--appearance", appearance,
                "--out", out.path, "--size", "1180x1100",
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("workspace-135-lane-\(appearance).png").path))
        }
    }
}
