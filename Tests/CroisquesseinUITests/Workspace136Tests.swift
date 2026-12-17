import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-136.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private let alpha = "example/alpha"
private let beta = "example/beta"

/// The group for `version` of `repository` in `model`; "" for unversioned work.
private func group(_ model: ProjectRoadmapModel, _ repository: String, _ version: String) throws -> ReleaseGroup {
    try #require(model.group(ReleaseKey(repository: repository, version: version)), "\(repository) \(version)")
}

/// A queue command's output: `rows`, then the `releases` field's JSON text when given.
private func queue(_ rows: [String], releases: String? = nil) -> String {
    let field = releases.map { #","releases":\#($0)"# } ?? ""
    return #"{"format":1,"currentVersion":"v1.4.0","items":[\#(rows.joined(separator: ","))]\#(field)}"#
}

/// One row of a queue command's output.
private func row(_ id: String, version: String = "v1.4.0", repository: String = "example/alpha", kind: Int = 2) -> String {
    #"{"id":"\#(id)","title":"\#(id)","repository":"\#(repository)","class":\#(kind),"version":"\#(version)","lane":"L","landing":"origin/master","skill":"do-slice"}"#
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

/// S-136: Projects' Roadmap tab groups each repository's current, upcoming and parked releases and
/// its unversioned work. A release's progress comes from the source's release records, never from
/// the open queue, so a release with no ready work still shows its landed and parked slices; a
/// slice two features share counts once, a feature row never counts as a slice, an older or
/// partial source says what history it cannot show, and stale counts put nothing forward.
@Suite @MainActor struct Workspace136Tests {
    // MARK: Groups

    @Test func currentUpcomingParkedAndUnversionedGroupsOpenToMatchingWorkWithTheNextCandidateOrAReason() throws {
        let state = try workspace()
        let all = ProjectRoadmapModel(snapshot: state)
        // Each repository in queue order: current, upcoming, parked, then work with no version.
        #expect(all.groups.map(\.key) == [
            ReleaseKey(repository: alpha, version: "v1.4.0"), ReleaseKey(repository: alpha, version: "v1.5.0"),
            ReleaseKey(repository: alpha, version: "v2.0.0"), ReleaseKey(repository: alpha, version: ""),
            ReleaseKey(repository: beta, version: "v2.1.0"),
        ])
        #expect(all.groups.map(\.kind) == [.current, .upcoming, .parked, .unversioned, .upcoming])

        // Each opens to its own rows in source order, with the first eligible one next, or why none.
        let current = try group(all, alpha, "v1.4.0")
        #expect(current.rows.map(\.id) == ["alpha/S-139", "alpha/S-140", "alpha/F-39"])
        #expect(current.next == nil && current.noNext(narrowed: false) == .notReady)
        let upcoming = try group(all, alpha, "v1.5.0")
        #expect(upcoming.rows.map(\.id) == ["alpha/S-150", "alpha/S-151"] && upcoming.next?.id == "alpha/S-150")
        #expect(upcoming.ready == 1 && upcoming.waiting == 1 && upcoming.noNext(narrowed: false) == nil)
        let parked = try group(all, alpha, "v2.0.0")
        #expect(parked.rows.isEmpty && parked.noNext(narrowed: false) == .parked && parked.noNext(narrowed: true) == .parked)
        let unversioned = try group(all, alpha, "")
        #expect(unversioned.key.isUnversioned && unversioned.rows.map(\.id) == ["alpha/H-10"])
        #expect(unversioned.next?.id == "alpha/H-10" && unversioned.history == .none && unversioned.progress == nil)
        #expect(WorkspaceStrings.releaseName(unversioned.key) == "No version")
        #expect(try group(all, beta, "v2.1.0").next?.id == "beta/B-26")

        // A release absent from the queue entirely, and one with no record, keep their reasons.
        let empty = ReleaseGroup(key: ReleaseKey(repository: alpha, version: "v9"), kind: .upcoming, history: .unavailable,
                                 progress: nil, features: [], slices: [], rows: [], stale: false)
        #expect(empty.noNext(narrowed: false) == .empty && empty.noNext(narrowed: true) == .filtered)
        #expect(WorkspaceStrings.releaseNoNext(.notReady) == "Nothing here is ready: every item waits")
        #expect(WorkspaceStrings.releaseNoNext(.parked) == "Parked: nothing from it is in the queue")

        // The version filter keeps only that release; a search keeps the groups it matches in.
        let only = ProjectRoadmapModel(snapshot: state, query: WorkQuery(filters: WorkFilters(version: "v1.5.0")))
        #expect(only.groups.map(\.key) == [ReleaseKey(repository: alpha, version: "v1.5.0")])
        let unversionedOnly = ProjectRoadmapModel(snapshot: state, query: WorkQuery(filters: WorkFilters(version: "-")))
        #expect(unversionedOnly.groups.map(\.key) == [ReleaseKey(repository: alpha, version: "")])
        let searched = ProjectRoadmapModel(snapshot: state, query: WorkQuery(search: "tide"))
        #expect(searched.groups.map(\.key) == [ReleaseKey(repository: beta, version: "v2.1.0")])
        // A kind filter narrows every release's rows and drops none, and never touches progress.
        let slices = ProjectRoadmapModel(snapshot: state, query: WorkQuery(filters: WorkFilters(kind: .slice)))
        #expect(slices.groups.map(\.key) == all.groups.map(\.key))
        #expect(try group(slices, alpha, "v1.4.0").rows.map(\.id) == ["alpha/S-139", "alpha/S-140"])
        #expect(try group(slices, alpha, "v1.4.0").progress == current.progress)
        #expect(try group(slices, alpha, "").noNext(narrowed: true) == .filtered)
        // Sorting the list changes no group.
        #expect(ProjectRoadmapModel(snapshot: state, query: WorkQuery(sort: WorkSort(.title, reversed: true))).groups == all.groups)

        // One project shows only its own releases.
        #expect(ProjectRoadmapModel(snapshot: state, project: beta).groups.map(\.key) == [ReleaseKey(repository: beta, version: "v2.1.0")])
    }

    @Test func aReleaseWithNoReadyWorkStillShowsItsCompletedAndParkedSlices() throws {
        let state = try workspace()
        let current = try group(ProjectRoadmapModel(snapshot: state), alpha, "v1.4.0")
        #expect(current.ready == 0 && current.queued == 3)
        #expect(current.progress == ReleaseGroup.Progress(total: 7, landed: 4, parked: 1))
        #expect(current.progress?.open == 2 && current.history == .complete)
        #expect(current.slices.filter { $0.state == .landed }.map(\.shownID) == ["S-130", "S-131", "S-132", "S-135"])
        #expect(current.slices.filter { $0.state == .parked }.map(\.shownID) == ["S-137"])

        // The progress is read apart from queue depth: emptying or growing the queue moves nothing.
        var emptied = state
        emptied.queue.items.removeAll { $0.version == "v1.4.0" }
        let gone = try group(ProjectRoadmapModel(snapshot: emptied), alpha, "v1.4.0")
        #expect(gone.rows.isEmpty && gone.progress == current.progress && gone.slices == current.slices)
        #expect(gone.noNext(narrowed: false) == .empty)
        var grown = state
        grown.queue.items += (1...3).map {
            QueueItem(id: "alpha/S-90\($0)", title: "Extra", repository: alpha, itemClass: .slice, version: "v1.4.0",
                      lane: "L", tier: .tier(2), landing: "origin/master", skill: "do-slice")
        }
        let more = try group(ProjectRoadmapModel(snapshot: grown), alpha, "v1.4.0")
        #expect(more.queued == 6 && more.ready == 3 && more.progress == current.progress)

        // A release with only parked work shows every slice parked and nothing in the queue.
        let parked = try group(ProjectRoadmapModel(snapshot: state), alpha, "v2.0.0")
        #expect(parked.progress == ReleaseGroup.Progress(total: 2, landed: 0, parked: 2) && parked.queued == 0)
        #expect(WorkspaceStrings.releaseProgress(try #require(parked.progress), locale: Locale(identifier: "en"))
            == "2 slices, None landed, 2 parked, None open")
        #expect(WorkspaceStrings.releaseSummary(current, locale: Locale(identifier: "en")) == [
            "v1.4.0, Current release", "7 slices, 4 landed, 1 parked, 2 open",
            "3 in the queue, None ready, 3 waiting", "Nothing here is ready: every item waits",
        ].joined(separator: ". "))
    }

    // MARK: Counting

    @Test func aSharedSliceCountsOnceAndParentRowsNeverInflateProgress() throws {
        let state = try workspace()
        let current = try group(ProjectRoadmapModel(snapshot: state), alpha, "v1.4.0")
        // S-132 builds both features: each counts it, the release counts it once.
        #expect(current.features == [
            ReleaseGroup.Feature(id: "F-38", title: "Projects workspace", total: 3, landed: 3),
            ReleaseGroup.Feature(id: "F-39", title: "Declared lanes and release progress", total: 4, landed: 2),
        ])
        #expect(current.features.map(\.landed).reduce(0, +) == 5 && current.progress?.landed == 4)
        #expect(WorkspaceStrings.releaseFeature(current.features[1], locale: Locale(identifier: "en")) == "4 slices, 2 landed")
        // The feature's own row is open work in the queue, never a slice.
        let featureRow = try #require(current.rows.first { $0.id == "alpha/F-39" })
        #expect(featureRow.kind == QueueItem.ItemClass.feature)
        #expect(current.progress?.total == 7)

        // A slice listed twice counts once and makes the history partial; so does a feature naming
        // a slice the release does not list. Both keep the rest of the record.
        let record = try JSONDecoder().decode(ReleaseRecord.self, from: Data(#"""
            {"repository":"r","version":"v1","history":"complete",
             "features":[{"id":"F-1","slices":["S-1","S-1","S-9"]},{"id":"F-2","slices":["S-1","S-2"]},{"title":"no id"}],
             "slices":[{"id":"S-1","state":"landed"},{"id":"S-1","state":"open"},{"id":"S-2","state":"landed"},
                       {"id":"S-3","state":"gone"},{"id":" ","state":"open"},null]}
            """#.utf8))
        #expect(record.slices.map(\.id) == ["S-1", "S-2"] && record.slices[0].state == .landed)
        #expect(record.features.map(\.slices) == [["S-1"], ["S-1", "S-2"]])
        #expect(record.dropped == 6 && record.history == .complete && record.vouchedHistory == .partial)
        var shared = state
        shared.queue.releases = [record]
        shared.queue.items = []
        let model = ProjectRoadmapModel(snapshot: shared)
        let release = try group(model, "r", "v1")
        #expect(release.progress == ReleaseGroup.Progress(total: 2, landed: 2, parked: 0) && release.history == .partial)
        #expect(release.features.map(\.landed) == [1, 2])
        // A clean, complete record is vouched for, and round-trips through a state file.
        let clean = ReleaseRecord(repository: "r", version: "v1", state: .current, history: .complete,
                                  features: [FeatureRecord(id: "F-1", slices: ["S-1"])],
                                  slices: [SliceRecord(id: "S-1", displayID: "S-1", title: "One", state: .landed)])
        #expect(clean.vouchedHistory == .complete)
        #expect(try JSONDecoder().decode(ReleaseRecord.self, from: JSONEncoder().encode(clean)) == clean)
        #expect(try JSONDecoder().decode(ReleaseRecord.self, from: JSONEncoder().encode(record)) == record)
    }

    // MARK: Coverage

    @Test func olderOrPartialSourcesLabelHistoryUnavailable() throws {
        let state = try workspace()
        let all = ProjectRoadmapModel(snapshot: state)
        // A release the source records without vouching for it, or with an entry it could not use.
        let upcoming = try group(all, alpha, "v1.5.0")
        #expect(upcoming.history == .partial && upcoming.progress == ReleaseGroup.Progress(total: 2, landed: 0, parked: 0))
        #expect(WorkspaceStrings.releaseHistory(.partial) == "History partial: the source may leave slices out")
        // A repository whose source records no releases: its versions come from rows, with no history.
        let legacy = try group(all, beta, "v2.1.0")
        #expect(legacy.history == .unavailable && legacy.progress == nil && legacy.features.isEmpty)
        #expect(WorkspaceStrings.releaseHistory(.unavailable) == "History unavailable: the source sends no record of this release")
        #expect(WorkspaceStrings.releaseHistory(.complete) == nil && WorkspaceStrings.releaseHistory(.none) == nil)
        #expect(all.coverage == [.notSupplied(repository: beta), .refused(count: 1)])
        let lines = all.coverage.map { WorkspaceStrings.roadmapCoverage($0, among: [alpha, beta], locale: Locale(identifier: "en")) }
        #expect(lines == [
            "beta sends no release records: its releases come from its rows, with no history",
            "1 release entry could not be read",
        ])
        #expect(ProjectRoadmapModel(snapshot: state, project: alpha).coverage == [.refused(count: 1)])

        // A version rows name that a recording repository has no record of.
        var unrecorded = state
        unrecorded.queue.items.append(QueueItem(
            id: "alpha/S-170", title: "Later", repository: alpha, itemClass: .slice, version: "v1.6.0", lane: "L",
            tier: .tier(2), landing: "origin/master", skill: "do-slice"))
        let withUnrecorded = ProjectRoadmapModel(snapshot: unrecorded)
        #expect(try group(withUnrecorded, alpha, "v1.6.0").history == .unavailable)
        #expect(withUnrecorded.coverage == [.notSupplied(repository: beta), .unrecorded(count: 1), .refused(count: 1)])

        // An older source sends no releases at all: every version comes from rows, none with history.
        var older = state
        older.queue.releases = nil
        older.queue.refusedReleases = []
        let inferred = ProjectRoadmapModel(snapshot: older)
        #expect(inferred.groups.map(\.key) == [
            ReleaseKey(repository: alpha, version: "v1.4.0"), ReleaseKey(repository: alpha, version: "v1.5.0"),
            ReleaseKey(repository: alpha, version: ""), ReleaseKey(repository: beta, version: "v2.1.0"),
        ])
        #expect(inferred.groups.map(\.history) == [.unavailable, .unavailable, .none, .unavailable])
        #expect(inferred.groups.allSatisfy { $0.progress == nil })
        // Without a record, the queue's current version is the current release.
        #expect(inferred.groups.map(\.kind) == [.current, .upcoming, .unversioned, .upcoming])
        #expect(inferred.coverage == [.notSupplied(repository: alpha), .notSupplied(repository: beta)])
    }

    @Test func staleTotalsCannotAuthorizeAction() throws {
        let stale = CroisquesseinSnapshot.staleQueue(try workspace())
        let model = ProjectRoadmapModel(snapshot: stale)
        #expect(model.groups.allSatisfy { $0.stale })
        // S-150 is eligible, but counts from a failed read put nothing forward.
        let upcoming = try group(model, alpha, "v1.5.0")
        #expect(upcoming.ready == 1 && upcoming.next == nil && upcoming.noNext(narrowed: false) == .stale)
        #expect(model.groups.allSatisfy { $0.next == nil && $0.noNext(narrowed: false) == .stale })
        // The last good record still shows, marked as such.
        #expect(try group(model, alpha, "v1.4.0").progress == ReleaseGroup.Progress(total: 7, landed: 4, parked: 1))
        let spoken = WorkspaceStrings.releaseSummary(upcoming, locale: Locale(identifier: "en"))
        #expect(spoken.contains("Last read failed: these counts are from the last good read"))
        #expect(spoken.contains("No next item from out-of-date counts") && !spoken.contains("Next:"))
        // A fresh read offers the candidate again.
        #expect(try group(ProjectRoadmapModel(snapshot: try workspace()), alpha, "v1.5.0").next?.id == "alpha/S-150")
    }

    // MARK: The source

    @Test func theAdapterPassesSuppliedMissingAndMalformedReleases() throws {
        let rows = [row("S-1"), row("S-2", version: "-"), row("S-3", repository: beta)]

        // Supplied: kept in order with their slices and features; every row still reads.
        let supplied = try WorkSourceAdapter.parse(queue(rows, releases: #"""
            [{"repository":"example/alpha","version":" v1.4.0 ","state":"current","history":"complete",
              "slices":[{"id":"S-1","displayID":" ","title":"One","state":"open"},{"id":"S-0","state":"landed"}],
              "features":[{"id":"F-1","title":"  ","slices":["S-0","S-1"]}],"later":1},
             {"repository":"example/alpha","version":"v2","history":"sometime"}]
            """#)).get()
        #expect(supplied.releases == [
            ReleaseRecord(repository: alpha, version: "v1.4.0", state: .current, history: .complete,
                          features: [FeatureRecord(id: "F-1", slices: ["S-0", "S-1"])],
                          slices: [SliceRecord(id: "S-1", title: "One", state: .open), SliceRecord(id: "S-0", state: .landed)]),
            ReleaseRecord(repository: alpha, version: "v2"),
        ])
        #expect(supplied.refusedReleases.isEmpty && supplied.items.count == 3 && supplied.refused.isEmpty)

        // Missing, or null: nothing recorded and nothing refused.
        for output in [queue(rows), queue(rows, releases: "null")] {
            let reading = try WorkSourceAdapter.parse(output).get()
            #expect(reading.releases == nil && reading.refusedReleases.isEmpty && reading.items.count == 3)
        }

        // Not a list: nothing recorded, one refusal, and the queue is untouched.
        let text = try WorkSourceAdapter.parse(queue(rows, releases: #"{"version":"v1"}"#)).get()
        #expect(text.releases == nil && text.items.count == 3 && text.refused.isEmpty)
        #expect(text.refusedReleases.map(\.reason) == ["'releases' is not a list"])

        // Bad entries are refused with why; the rest are kept.
        let malformed = try WorkSourceAdapter.parse(queue(rows, releases: #"""
            [{"version":"v1"},{"repository":"r","version":" "},null,{"repository":"r","version":"v2","state":"shipped"},5,
             {"repository":"r","version":"v3","slices":"S-1"},{"repository":"r","version":"v4"},{"repository":"r","version":"v4"}]
            """#)).get()
        #expect(malformed.releases == [ReleaseRecord(repository: "r", version: "v4")])
        #expect(malformed.refusedReleases.map(\.index) == [0, 1, 2, 3, 4, 5, 7])
        let reasons = malformed.refusedReleases.map(\.reason)
        #expect(reasons[0] == "'repository' is missing" && malformed.refusedReleases[0].id == "v1")
        #expect(reasons[1] == "'version' is blank" && reasons[2] == "is null, expected a release")
        #expect(reasons[3].hasPrefix("'state'") && reasons[4] == "is not an object")
        #expect(reasons[5].hasPrefix("'slices' is not a") && reasons[6] == "repeats an earlier release in r")
        #expect(malformed.items.count == 3)

        // A legacy source's rows still group by version, with no history.
        let legacy = try WorkSourceAdapter.parse(queue(rows)).get()
        let model = ProjectRoadmapModel(snapshot: CroisquesseinSnapshot(queue: QueueState(
            items: legacy.items, queueRead: CommandRead(isSet: true, readAt: Date(timeIntervalSince1970: 0)),
            currentVersion: legacy.currentVersion)))
        #expect(model.groups.map(\.key) == [
            ReleaseKey(repository: alpha, version: "v1.4.0"), ReleaseKey(repository: alpha, version: ""),
            ReleaseKey(repository: beta, version: "v1.4.0"),
        ])
        #expect(model.groups.map(\.history) == [.unavailable, .none, .unavailable])
    }

    @Test func theWorkSourceKeepsReleasesWithTheQueueAndDropsThemWithTheCommand() async throws {
        let recorded = queue([row("S-1")], releases: #"[{"repository":"example/alpha","version":"v1.4.0","slices":[{"id":"S-0","state":"landed"}]}]"#)
        let responses = Responses([
            .exits(0, lines: [recorded]),
            .exits(2, stderr: "queue: cannot read origin/master"),
            .exits(0, lines: [queue([row("S-1")], releases: #"[{"version":"v1.4.0"}]"#)]),
        ])
        let source = WorkSource(
            settings: WorkSourceSettings(queueCommand: "queue"), runner: FakeProcessRunner { _ in responses.next() },
            clock: ManualClock(), home: FileManager.default.temporaryDirectory)

        let fresh = await source.refresh()
        #expect(fresh.releases == [ReleaseRecord(repository: alpha, version: "v1.4.0", slices: [SliceRecord(id: "S-0", state: .landed)])])
        #expect(fresh.refusedReleases.isEmpty)
        // The snapshot carries them, and a state file without them reads as none recorded.
        let bytes = try JSONEncoder().encode(fresh)
        #expect(try JSONDecoder().decode(QueueState.self, from: bytes) == fresh)
        #expect(try JSONDecoder().decode(QueueState.self, from: Data("{}".utf8)).releases == nil)

        // A failed read keeps the last good releases with the rows.
        let stale = await source.itemBoundary()
        #expect(stale.queueRead.status == .stale && stale.releases == fresh.releases)
        // A fresh read replaces them, refusals included.
        let replaced = await source.refresh()
        #expect(replaced.releases == [] && replaced.refusedReleases.map(\.reason) == ["'repository' is missing"])
        // A new command drops them with its rows.
        await source.update(WorkSourceSettings(queueCommand: "other"))
        let dropped = await source.state
        #expect(dropped.releases == nil && dropped.refusedReleases.isEmpty && dropped.items.isEmpty)
    }

    // MARK: The tab

    @Test func theRoadmapTabIsRememberedPerProject() throws {
        let store = MemoryStore()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: store)
        navigation.open(project: alpha)
        navigation.updatePlace { $0.tab = .roadmap }
        navigation.filter(.kind, "2")
        #expect(ProjectsView.tabs == [.queue, .lanes, .roadmap])
        #expect(WorkspaceStrings.tab(.roadmap) == "Roadmap")

        // Another project keeps its own tab; the roadmap survives a relaunch with its filters.
        navigation.open(project: beta)
        #expect(navigation.place.tab == .queue)
        navigation.open(project: alpha)
        #expect(navigation.place.tab == .roadmap && navigation.place.filters == ["kind=2"])
        let relaunched = Navigation()
        relaunched.attach(host: "Studio", store: store)
        relaunched.open(project: alpha)
        #expect(relaunched.place.tab == .roadmap && relaunched.place.filters == ["kind=2"])
    }

    // MARK: Strings

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func visibleAndAccessibleLabelsCarryEveryLocale(_ locale: String) throws {
        let bundle = try localisation(locale)
        let language = Locale(identifier: locale)
        let english = try localisation("en")
        // Formats with no words of their own, and plural keys, whose forms are checked below.
        let unworded: Set<String> = [
            "workspace.release.withKind", "workspace.release.feature", "workspace.release.slice.summary",
            "workspace.release.progress", "workspace.release.queueLine", "workspace.release.summary",
            "workspace.release.count.slices", "workspace.release.count.landed", "workspace.release.count.parked",
            "workspace.release.count.open", "workspace.release.count.queued", "workspace.roadmap.coverage.unrecorded",
            "workspace.roadmap.coverage.refused",
        ]
        for key in WorkspaceStrings.releaseKeys {
            let text = WorkspaceStrings.text(key, bundle: bundle)
            #expect(text != key, "\(locale) \(key)")
            // German says "Roadmap" too.
            if locale != "en", !unworded.contains(key), key != "workspace.tab.roadmap" || locale != "de" {
                #expect(text != WorkspaceStrings.text(key, bundle: english), "\(locale) \(key) is translated")
            }
        }

        // Zero, singular and plural counts.
        let counts: [(Int) -> String] = [
            { WorkspaceStrings.releaseSlices($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.releaseLanded($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.releaseParked($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.releaseOpenCount($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.queued($0, bundle: bundle, locale: language) },
            { WorkspaceStrings.roadmapCoverage(.unrecorded(count: $0), bundle: bundle, locale: language) },
            { WorkspaceStrings.roadmapCoverage(.refused(count: $0), bundle: bundle, locale: language) },
        ]
        // Which counts change form between one and many in each language ("1 landed", "3 landed").
        let inflected: Set<Int> = switch locale {
        case "ja": []
        case "en": [0, 5, 6]
        case "de": [0, 5, 6]
        default: [0, 1, 2, 3, 5, 6]
        }
        for (index, count) in counts.enumerated() {
            let zero = count(0)
            let one = count(1)
            let many = count(3)
            #expect(!zero.isEmpty && !zero.contains("0") && !zero.contains("%"), "\(locale) \(index) zero: \(zero)")
            #expect(one.contains("1") && many.contains("3") && !one.contains("%") && !many.contains("%"), "\(locale) \(index)")
            if inflected.contains(index) {
                #expect(one.replacingOccurrences(of: "1", with: "") != many.replacingOccurrences(of: "3", with: ""),
                        "\(locale) has a plural form: \(one) / \(many)")
            }
        }

        // Every visible and spoken sentence with its values filled and no format left over.
        let state = try workspace()
        let model = ProjectRoadmapModel(snapshot: state)
        let current = try group(model, alpha, "v1.4.0")
        let parked = try group(model, alpha, "v2.0.0")
        let none = try group(model, alpha, "")
        let slice = try #require(current.slices.first)
        let staleGroup = try group(ProjectRoadmapModel(snapshot: .staleQueue(state)), alpha, "v1.5.0")
        var sentences = [
            WorkspaceStrings.tab(.roadmap, bundle: bundle), WorkspaceStrings.releaseName(none.key, bundle: bundle),
            WorkspaceStrings.releaseKind(.current, bundle: bundle), WorkspaceStrings.releaseKind(.upcoming, bundle: bundle),
            WorkspaceStrings.releaseKind(.parked, bundle: bundle),
            WorkspaceStrings.releaseFeature(current.features[0], bundle: bundle, locale: language),
            WorkspaceStrings.releaseOpen(current.key, bundle: bundle),
            WorkspaceStrings.sliceSummary(slice, bundle: bundle),
            WorkspaceStrings.releaseProgress(try #require(current.progress), bundle: bundle, locale: language),
            WorkspaceStrings.releaseSummary(current, project: "alpha", bundle: bundle, locale: language),
            WorkspaceStrings.releaseSummary(parked, bundle: bundle, locale: language),
            WorkspaceStrings.releaseSummary(none, bundle: bundle, locale: language),
            WorkspaceStrings.releaseSummary(staleGroup, bundle: bundle, locale: language),
            WorkspaceStrings.roadmapCoverage(.notSupplied(repository: beta), bundle: bundle),
        ]
        sentences += [ReleaseGroup.NoNext.stale, .empty, .parked, .filtered, .notReady].map {
            WorkspaceStrings.releaseNoNext($0, bundle: bundle)
        }
        sentences += [SliceRecord.State.landed, .open, .parked].map { WorkspaceStrings.sliceState($0, bundle: bundle) }
        sentences += [ReleaseGroup.History.partial, .unavailable].compactMap { WorkspaceStrings.releaseHistory($0, bundle: bundle) }
        for sentence in sentences {
            #expect(!sentence.contains("%") && !sentence.isEmpty, "\(locale): \(sentence)")
        }
        #expect(sentences[5].contains("3") && sentences[6].contains("v1.4.0") && sentences[7].contains("S-130"))
        #expect(sentences[8].contains("7") && sentences[8].contains("4"))
        #expect(sentences[9].contains("v1.4.0") && sentences[9].contains("alpha") && sentences[9].contains(sentences[2])
            && sentences[9].contains(WorkspaceStrings.releaseNoNext(.notReady, bundle: bundle)))
        #expect(sentences[10].contains(WorkspaceStrings.releaseNoNext(.parked, bundle: bundle)))
        #expect(sentences[11].contains(sentences[1]) && sentences[11].contains("H-10"))
        #expect(sentences[12].contains(WorkspaceStrings.text("workspace.release.stale", bundle: bundle)))
        #expect(sentences[13].contains("beta"))
    }

    // MARK: Captures

    @Test func theWorkspaceCapturesDrawEachStateInBothAppearances() throws {
        let state = try workspace()
        let views = ["workspace-136", "workspace-136-project", "workspace-136-current", "workspace-136-parked",
                     "workspace-136-legacy", "workspace-136-filtered", "workspace-136-stale"]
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
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-136-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for appearance in ["light", "dark"] {
            let result = Capture.run(arguments: [
                "--view", "workspace-136-current", "--state", workspaceState.path, "--appearance", appearance,
                "--out", out.path, "--size", "1180x1100",
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("workspace-136-current-\(appearance).png").path))
        }
    }
}
