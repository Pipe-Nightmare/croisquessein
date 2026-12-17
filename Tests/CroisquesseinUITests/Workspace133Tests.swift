import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-133.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func boardLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// The fixture's source revisions.
private let current = "4f1c0a9e2b7d3c5a6e8f9012ab34cd56ef7890ab"
private let older = "9a8b7c6d5e4f30211203f4e5d6c7b8a9f0e1d2c3"

/// The inspector for `id` in the fixture.
private func inspector(_ id: String, in state: CroisquesseinSnapshot? = nil) throws -> ItemInspectorModel {
    try #require(ItemInspectorModel(snapshot: state ?? workspace(), item: id))
}

/// One format-1 queue holding `rows`, each a JSON object's text.
private func queue(_ rows: [String]) -> String {
    #"{"format":1,"currentVersion":"v1.4.0","items":["# + rows.joined(separator: ",") + "]}"
}

/// A row keyed `id` at `revision` (none when nil), with `extra` fields.
private func row(_ id: String, revision: String? = current, _ extra: String = "") -> String {
    let revisionField = revision.map { #","sourceRevision":"\#($0)""# } ?? ""
    return #"{"id":"\#(id)","title":"\#(id)","repository":"example/alpha","class":2,"version":"v1.4.0","lane":"L","# +
        #""landing":"origin/master","skill":"do-slice"\#(revisionField)\#(extra)}"#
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

/// S-133: one selection opens the whole item the source supplied beside the list: its uncut
/// title, status and routing, the brief's prose, the completion criteria, the files and the source.
/// Missing, malformed and mismatched detail never become invented text, and a failed read keeps
/// its age and turns the item's work action off.
@Suite @MainActor struct Workspace133Tests {
    // MARK: Read

    @Test func oneSelectionRevealsTheLongIssuesWholeBriefCriteriaFilesAndSourceUncut() throws {
        let state = try workspace()
        let fixtureTitle = try #require(state.queue.items.first { $0.id == "alpha/B-41" }?.title)
        let model = try inspector("alpha/B-41", in: state)

        // The title is the source's, whole: longer than any row shows on two lines.
        #expect(model.title == fixtureTitle && model.title.count > 150)
        #expect(model.title.hasSuffix("instead of the last good commit"))
        #expect(model.number == "B-41" && model.id == "alpha/B-41" && model.repository == "example/alpha")
        #expect(model.status == .eligible)

        // Status and routing metadata, as supplied.
        #expect((model.lane, model.version, model.kind) == ("LOOP", "v1.4.0", .urgentDefect))
        #expect(model.tier == .tier(3) && model.size == .medium && model.placement == nil)
        #expect(model.suggestedWorker == .default && model.tierSource == .explicit && model.complexityHint == .standard)
        #expect(model.routingWarnings.isEmpty && model.revision == current)
        #expect(model.skill == "fix-issue" && model.landing == "origin/master")

        // The brief's prose with both paragraphs, both criteria in order, every file and the source.
        guard case .prose(let prose) = model.brief else {
            Issue.record("expected prose, got \(model.brief)")
            return
        }
        #expect(prose.hasPrefix("When a worker's session ends during `git rebase`"))
        #expect(prose.contains("\n\nRecover the worktree") && prose.hasSuffix("beside the attempt."))
        #expect(model.criteria == [
            "A second dispatch after an interrupted rebase starts from the last reported commit",
            "The abandoned tree is kept as evidence and named in the attempt's history",
        ])
        #expect(model.files == [
            "Sources/Loop/Dispatcher.swift", "Sources/Loop/Recovery/HalfRebase.swift", "Tests/LoopTests/RecoveryTests.swift",
        ])
        #expect(model.source == "https://example.invalid/alpha/issues/41", "the detail's source wins over the locator")
        #expect(model.waits.isEmpty)
        #expect(model.read == .fresh(age: 120) && !model.isStale && model.canWork && !model.sourceIsEmpty)

        // Every metadata line is in words, in order, the label beside its value.
        let english = try localisation("en")
        let lines = WorkspaceStrings.metadata(model, bundle: english, boardBundle: try boardLocalisation("en"))
        #expect(lines.map(\.label) == [
            "Project", "Lane", "Release", "Kind", "Tier", "Size", "Suggested worker", "Tier source", "Complexity",
            "Skill", "Lands on",
        ])
        #expect(lines.map(\.value) == [
            "example/alpha", "LOOP", "v1.4.0", BoardStrings.className(.urgentDefect, bundle: try boardLocalisation("en")),
            "Tier 3", "Medium", "Default", "Set by the source", "Standard", "fix-issue", "origin/master",
        ])

        // A slice's routing reads the same way: a fast worker, the class's default tier, low complexity.
        let slice = try inspector("alpha/S-133", in: state)
        #expect(slice.suggestedWorker == .fast && slice.tierSource == .classDefault && slice.complexityHint == .low)
        #expect(slice.criteria == ["One selection reveals the complete supplied brief and completion criteria"])
        #expect(slice.source == "docs/slices/v1.4.0/S-133.md")
        let sliceLines = WorkspaceStrings.metadata(slice, bundle: english)
        #expect(sliceLines.contains(.init(label: "Suggested worker", value: "Fast", isRouting: true)))
        #expect(sliceLines.contains(.init(label: "Tier source", value: "Class default", isRouting: true)))
        #expect(lines.filter(\.isRouting).map(\.label) == ["Suggested worker", "Tier source", "Complexity", "Skill", "Lands on"])
        #expect(!sliceLines.map(\.label).contains("Size"), "a field the source left out is not listed")
    }

    @Test func aClickThenAnArrowKeyOpensEachSelectedRowAndNothingElse() throws {
        let state = try workspace()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.show(Navigation.projects)
        let selection = ProjectsView.selection(in: navigation)
        #expect(ItemInspectorModel(snapshot: state, item: selection.wrappedValue) == nil, "nothing selected")

        // A click sets the list's selection; the next arrow key moves it to the row below.
        selection.wrappedValue = "alpha/B-41"
        #expect(try inspector(try #require(navigation.item), in: state).number == "B-41")
        let rows = ProjectsListModel(snapshot: state).shown.map(\.id)
        let below = try #require(rows.firstIndex(of: "alpha/B-41")).advanced(by: 1)
        selection.wrappedValue = rows[below]
        let next = try inspector(try #require(navigation.item), in: state)
        #expect(next.id == "beta/B-9" && next.number == "B-9")
        #expect(navigation.place.selection == "beta/B-9", "the selected row is remembered")

        // A key the queue no longer holds opens nothing rather than another row.
        #expect(ItemInspectorModel(snapshot: state, item: "alpha/B-999") == nil)
    }

    @Test func theListAndInspectorSplitNear138To1AndGiveWayBelow270Points() throws {
        let wide = try #require(ProjectsView.inspectorSplit(for: 965))
        #expect(wide.list + ProjectsView.inspectorGutter + wide.detail == 965)
        #expect(abs(wide.list / wide.detail - 1.38) < 0.01, "\(wide)")
        #expect(ProjectsView.inspectorGutter == 17)
        let tight = try #require(ProjectsView.inspectorSplit(for: 660))
        #expect(tight.detail >= 270)
        #expect(ProjectsView.inspectorSplit(for: 640) == nil, "too narrow: the detail replaces the list")
        #expect(ProjectsView.inspectorSplit(for: 0) == nil)
    }

    // MARK: Missing, malformed and mismatched detail

    @Test func aLegacyRowShowsItsSourceLinkAndSaysWhatIsAbsent() throws {
        let state = try workspace()
        let legacy = try inspector("alpha/H-7", in: state)
        #expect(legacy.brief == .locatorOnly("ISSUES.md#h-7"), "a brief locator alone supplies no prose")
        #expect(legacy.source == "ISSUES.md#h-7" && legacy.criteria.isEmpty && legacy.revision == nil)
        #expect(legacy.title == "Rotate the agent's own logs weekly" && legacy.canWork)

        let skillOnly = try inspector("beta/H-3", in: state)
        #expect(skillOnly.brief == .none && skillOnly.source == nil && skillOnly.files.isEmpty)
        #expect(skillOnly.tier == .untiered && skillOnly.suggestedWorker == nil)
        let lines = WorkspaceStrings.metadata(skillOnly, bundle: try localisation("en"))
        #expect(!lines.map(\.label).contains("Suggested worker") && !lines.map(\.label).contains("Complexity"))
    }

    @Test func malformedOrMismatchedDetailIsDroppedWithoutInventingText() throws {
        let state = try workspace()
        let mismatched = try inspector("beta/B-9", in: state)
        #expect(mismatched.brief == .rejected(.mismatchedDetail))
        #expect(mismatched.criteria.isEmpty, "the older revision's criterion is not shown")
        #expect(mismatched.source == "docs/issues/B-9.md", "the row's own locator still leads to the source")
        let malformed = try inspector("beta/S-21", in: state)
        #expect(malformed.brief == .rejected(.malformedDetail) && malformed.criteria.isEmpty)
        #expect(malformed.source == "SLICES.md#s-21")
        for model in [mismatched, malformed] {
            #expect(model.status == .eligible && model.canWork, "the row itself is kept and usable")
        }
        // Rows with dropped detail are still in the queue, refused by nothing.
        #expect(state.queue.items.count == 7 && state.queue.refusedItems.isEmpty)
    }

    @Test func theAdapterPassesSuppliedMissingAndMalformedDetail() throws {
        let detail = #","detail":{"revision":"\#(current)","brief":"  Prose.  ","doneWhen":["One"," Two "],"source":"x.md","later":1}"#
        let output = queue([
            row("supplied", detail),
            row("locator", #","brief":"SLICES.md#s-1""#),
            row("null", #","detail":null"#),
            row("text", #","detail":"see the brief""#),
            row("string-criteria", #","detail":{"revision":"\#(current)","doneWhen":"One"}"#),
            row("blank-criterion", #","detail":{"revision":"\#(current)","doneWhen":["One","  "]}"#),
            row("short-revision", #","detail":{"revision":"4f1c0a9","brief":"x"}"#),
            row("no-revision", #","detail":{"brief":"x"}"#),
            row("numeric-brief", #","detail":{"revision":"\#(current)","brief":7}"#),
            row("older", #","detail":{"revision":"\#(older)","brief":"Old prose"}"#),
            row("unbound", revision: nil, #","detail":{"revision":"\#(current)","brief":"Unbound prose"}"#),
            row("empty", #","detail":{"revision":"\#(current)","brief":"   "}"#),
        ])
        let reading = try WorkSourceAdapter.parse(output).get()
        #expect(reading.refused.isEmpty, "detail never refuses a row: \(reading.refused)")
        let items = Dictionary(uniqueKeysWithValues: reading.items.map { ($0.id, $0) })
        #expect(items.count == 12)

        let supplied = try #require(items["supplied"])
        #expect(supplied.detail == QueueItem.Detail(revision: current, brief: "Prose.", doneWhen: ["One", "Two"], source: "x.md"))
        #expect(supplied.detailWarning == nil && supplied.routingWarnings.isEmpty)
        for id in ["locator", "null"] {
            #expect(items[id]?.detail == nil && items[id]?.detailWarning == nil, "\(id)")
        }
        for id in ["text", "string-criteria", "blank-criterion", "short-revision", "no-revision", "numeric-brief"] {
            #expect(items[id]?.detail == nil && items[id]?.detailWarning == .malformedDetail, "\(id)")
        }
        for id in ["older", "unbound"] {
            #expect(items[id]?.detail == nil && items[id]?.detailWarning == .mismatchedDetail, "\(id)")
        }
        let empty = try #require(items["empty"]?.detail)
        #expect(empty.isEmpty && empty.brief == nil && empty.doneWhen.isEmpty)

        // The snapshot carries detail and why it was dropped; a row without either adds no field,
        // so older readers see the format they know.
        let bytes = try JSONEncoder().encode(reading.items)
        #expect(try JSONDecoder().decode([QueueItem].self, from: bytes) == reading.items)
        let locator = String(decoding: try JSONEncoder().encode(items["locator"]), as: UTF8.self)
        #expect(!locator.contains("detail"))
        let older = String(decoding: try JSONEncoder().encode(items["older"]), as: UTF8.self)
        #expect(older.contains(#""detailWarning":"mismatchedDetail""#) && !older.contains("Old prose"))

        // Built in code, a detail for another revision is dropped the same way.
        let built = QueueItem(id: "S-1", title: "t", repository: "r", itemClass: .slice, version: "v", lane: "l",
                              landing: "origin/master", skill: "do-slice", sourceRevision: current,
                              detail: .init(revision: older, brief: "Old"))
        #expect(built.detail == nil && built.detailWarning == .mismatchedDetail)
        let bound = QueueItem(id: "S-1", title: "t", repository: "r", itemClass: .slice, version: "v", lane: "l",
                              landing: "origin/master", skill: "do-slice", sourceRevision: current,
                              detail: .init(revision: current, brief: "Now"))
        #expect(bound.detail?.brief == "Now" && bound.detailWarning == nil)
    }

    // MARK: Failed and empty reads

    @Test func aFailedReadKeepsTheItemWithItsAgeAndTurnsWorkOff() async throws {
        let good = queue([
            row("S-1", #","detail":{"revision":"\#(current)","brief":"Read me","doneWhen":["Done"]}"#),
            row("S-2", #","detail":{"revision":"\#(current)"}"#),
        ])
        let responses = Responses([
            .exits(0, lines: [good]),
            .exits(2, stderr: "queue: cannot read origin/master"),
        ])
        let clock = ManualClock()
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: "queue"), runner: FakeProcessRunner { _ in responses.next() },
            clock: clock, home: FileManager.default.temporaryDirectory)

        let fresh = await source.refresh()
        let freshState = CroisquesseinSnapshot(queue: fresh, now: clock.now)
        let readable = try inspector("S-1", in: freshState)
        #expect(readable.read == .fresh(age: 0) && readable.canWork && readable.brief == .prose("Read me"))
        // An empty source answered: no prose and no criteria, and it is not stale.
        let empty = try inspector("S-2", in: freshState)
        #expect(empty.sourceIsEmpty && !empty.isStale && empty.brief == .emptyAtSource && empty.canWork)

        clock.advance(by: .seconds(300))
        let stale = await source.itemBoundary()
        #expect(stale.queueRead.status == .stale && stale.items == fresh.items)
        let staleState = CroisquesseinSnapshot(queue: stale, now: clock.now)
        let kept = try inspector("S-1", in: staleState)
        #expect(kept.read == .stale(age: 300, failure: "exited 2: queue: cannot read origin/master"))
        #expect(kept.isStale && !kept.canWork, "the action is off after a failed read")
        #expect(kept.brief == .prose("Read me") && kept.criteria == ["Done"], "the last good detail is kept")
        let staleEmpty = try inspector("S-2", in: staleState)
        #expect(staleEmpty.isStale && !staleEmpty.sourceIsEmpty, "a stale source is not an empty one")

        // The fixture's issue, after the same failure.
        let fixture = try inspector("alpha/B-41", in: .staleQueue(try workspace()))
        #expect(fixture.read == .stale(age: 300, failure: "exited 2: queue: cannot read origin/master: fatal: unable to access the remote"))
        #expect(!fixture.canWork && fixture.criteria.count == 2)
        // A row that is not ready never offers work, fresh or not.
        #expect(!(try inspector("alpha/S-134")).canWork)
    }

    @Test func anEmptyQueueIsNotAStaleOne() async throws {
        let responses = Responses([.exits(0, lines: [queue([])])])
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: "queue"), runner: FakeProcessRunner { _ in responses.next() },
            clock: ManualClock(), home: FileManager.default.temporaryDirectory)
        let empty = ProjectsListModel(snapshot: CroisquesseinSnapshot(queue: await source.refresh()))
        #expect(empty.emptyState == .emptyQueue && empty.staleMark == nil)
        let stale = ProjectsListModel(snapshot: .staleQueue(try workspace()))
        #expect(stale.emptyState == nil && stale.staleMark?.age == 300 && stale.total == 7)
    }

    // MARK: Strings

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func visibleAndAccessibleLabelsCarryEveryLocale(_ locale: String) throws {
        let bundle = try localisation(locale)
        let board = try boardLocalisation(locale)
        let language = Locale(identifier: locale)
        for key in WorkspaceStrings.inspectorKeys {
            #expect(WorkspaceStrings.text(key, bundle: bundle) != key, "\(locale) \(key)")
        }

        // Zero, singular and plural criteria and files.
        for count in [WorkspaceStrings.criteria, WorkspaceStrings.files] {
            let zero = count(0, bundle, language)
            let one = count(1, bundle, language)
            let many = count(3, bundle, language)
            #expect(!zero.isEmpty && !zero.contains("0") && !zero.contains("%"), "\(locale) zero: \(zero)")
            #expect(one.contains("1") && many.contains("3") && !one.contains("%") && !many.contains("%"), "\(locale)")
            if locale != "ja" {  // Japanese counts have one form.
                #expect(one.replacingOccurrences(of: "1", with: "") != many.replacingOccurrences(of: "3", with: ""),
                        "\(locale) has a plural form: \(one) / \(many)")
            }
        }

        // The spoken name, the read's age, a stale read and the revision.
        let spoken = WorkspaceStrings.inspector("B-41", bundle: bundle)
        #expect(spoken.contains("B-41") && !spoken.contains("%"), "\(locale): \(spoken)")
        let read = WorkspaceStrings.read(age: 120, bundle: bundle, locale: language)
        #expect(read.contains("2") && !read.contains("%"), "\(locale): \(read)")
        #expect(WorkspaceStrings.read(age: 10, bundle: bundle, locale: language)
                == WorkspaceStrings.text("workspace.inspector.read.now", bundle: bundle))
        let stale = WorkspaceStrings.staleRead(age: 300, bundle: bundle, locale: language)
        #expect(stale.contains("5") && !stale.contains("%") && stale != read, "\(locale): \(stale)")
        let revision = WorkspaceStrings.revision(current, bundle: bundle)
        #expect(revision.contains("4f1c0a9e2b7d") && !revision.contains(current) && !revision.contains("%"))

        // Every metadata label and worded value is translated; supplied text stays as given.
        let model = try inspector("alpha/B-41")
        let lines = WorkspaceStrings.metadata(model, bundle: bundle, boardBundle: board, locale: language)
        #expect(lines.count == 11)
        #expect(lines.allSatisfy { !$0.label.hasPrefix("workspace.") && !$0.value.hasPrefix("workspace.") }, "\(lines)")
        #expect(lines.contains { $0.value == BoardStrings.className(.urgentDefect, bundle: board) })
        #expect(lines.contains { $0.value == BoardStrings.tier(.tier(3), bundle: board, locale: language) })
        #expect(lines.contains { $0.value == "LOOP" } && lines.contains { $0.value == "example/alpha" })
        let warned = try #require(ItemInspectorModel(snapshot: CroisquesseinSnapshot(queue: QueueState(items: [
            try JSONDecoder().decode(QueueItem.self, from: Data(row("W", #","workerTier":"fast","complexityHint":"standard""#).utf8)),
        ])), item: "W"))
        let worker = try #require(WorkspaceStrings.metadata(warned, bundle: bundle).first {
            $0.label == WorkspaceStrings.text("workspace.inspector.worker", bundle: bundle)
        })
        let defaultWord = WorkspaceStrings.text("workspace.inspector.worker.default", bundle: bundle)
        #expect(worker.value.contains(defaultWord) && worker.value != defaultWord && !worker.value.contains("%"),
                "\(locale): \(worker.value)")
    }

    // MARK: Captures

    @Test func theWorkspaceCapturesDrawEachStateInBothAppearances() throws {
        let state = try workspace()
        let views = ["workspace-133", "workspace-133-legacy", "workspace-133-skill", "workspace-133-mismatched",
                     "workspace-133-malformed", "workspace-133-empty", "workspace-133-stale", "workspace-133-none"]
        for view in views {
            #expect(ViewCatalog.names.contains(view))
            #expect(!ViewCatalog.mainViews.map(\.name).contains(view))
        }
        var frames: [CaptureBitmap] = []
        for view in views {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(
                    view: view, snapshot: state, appearance: appearance, size: CGSize(width: 1180, height: 640))))
            }
        }
        // The narrow layout: the detail replaces the list, with a way back.
        for appearance in [CaptureAppearance.light, .dark] {
            frames.append(try #require(Capture.render(
                view: "workspace-133", snapshot: state, appearance: appearance, size: CGSize(width: 760, height: 640))))
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }

    @Test func theCaptureCommandWritesAWorkspacePairFromTheFixture() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-133-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for appearance in ["light", "dark"] {
            let result = Capture.run(arguments: [
                "--view", "workspace-133", "--state", workspaceState.path, "--appearance", appearance,
                "--out", out.path, "--size", "900x560",
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("workspace-133-\(appearance).png").path))
        }
    }
}
