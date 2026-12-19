import AppKit
@testable import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let alpha = "example/alpha"
private let beta = "example/beta"

/// workspace-136.json where no project declares lanes, with alpha's S-152 held in the merge queue in
/// the HISTORY lane and v1.5.0, whose record is partial, and beta's unversioned S-21 in CHART with a
/// landing only reported: two open rows that are neither ready nor waiting. beta sends no release
/// records, and alpha's H-10 has no lane and no version.
private func polish() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-184.json")))
}

/// workspace-135.json, whose source declares alpha's lanes and none of beta's.
private func declared() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/workspace-135.json")))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func boardLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func lanes(_ state: CroisquesseinSnapshot, project: String? = nil, query: WorkQuery = WorkQuery()) -> ProjectLanesModel {
    ProjectLanesModel(snapshot: state, project: project, query: query)
}

private func roadmap(_ state: CroisquesseinSnapshot, project: String? = nil, query: WorkQuery = WorkQuery()) -> ProjectRoadmapModel {
    ProjectRoadmapModel(snapshot: state, project: project, query: query)
}

/// A view in a real AppKit window of `size`, laid out until it settles.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView
    init(_ view: some View, size: CGSize) {
        let host = NSHostingView(rootView: AnyView(view.environment(\.layoutProbe, probe)
            .environment(\.drawsForCapture, true).frame(width: size.width, height: size.height)))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        self.host = host
        for _ in 0..<6 {
            shell.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            shell.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
    func frame(_ name: String) -> CGRect? { probe.frames[name] }
    var names: String { probe.frames.keys.sorted().joined(separator: " ") }
    func close() { shell.close() }
}

/// The content of a 1280 by 800 window beside the sidebar, and of a 1920 by 1080 one.
private let small = CGSize(width: 1107, height: 748)
private let large = CGSize(width: 1747, height: 1028)

/// S-184: every open item is counted by its actual state in the selected lane or release, the
/// counts add up to the group's open total and each opens exactly its rows; history is counted out
/// of a labelled denominator apart from the queue, and what is unknown says so.
@MainActor @Suite struct Polish184Tests {
    // MARK: Lanes without declarations

    @Test func withoutDeclaredLanesTheWorkWithNoLaneIsUngroupedAndTheGapIsExplainedOnce() throws {
        let model = lanes(try polish())
        #expect(model.undeclaredRepositories == [alpha, beta])
        #expect(model.groups.allSatisfy { model.explainedOnce($0) })
        let ungrouped = try #require(model.groups.first { $0.key.isUnassigned })
        let english = try localisation("en")
        #expect(PolishProjectsStrings.laneName(ungrouped.key, bundle: english) == "Ungrouped work")
        #expect(PolishProjectsStrings.laneName(LaneKey(repository: alpha, lane: "HISTORY"), bundle: english) == "HISTORY")
        // One sentence names both projects; neither card repeats that its owner is unknown.
        let line = PolishProjectsStrings.undeclared(["alpha", "beta"], bundle: english, locale: Locale(identifier: "en"))
        #expect(line == "alpha and beta declare no lanes. Their groups come from each item’s lane, so no owner is known.")
        let chart = try #require(model.groups.first { $0.key.lane == "CHART" })
        let spoken = PolishProjectsStrings.laneSummary(chart, explained: true, bundle: english, boardBundle: try boardLocalisation("en"))
        #expect(!spoken.contains(WorkspaceStrings.laneOwner(.notSupplied, bundle: english)), "\(spoken)")
        #expect(PolishProjectsStrings.laneSummary(chart, bundle: english).contains(
            WorkspaceStrings.laneOwner(.notSupplied, bundle: english)))
    }

    @Test func aProjectThatDeclaresLanesKeepsItsOwnersWhileTheOtherIsExplained() throws {
        let model = lanes(try declared())
        #expect(model.undeclaredRepositories == [beta])
        for group in model.groups {
            #expect(model.explainedOnce(group) == (group.key.repository == beta), "\(group.key)")
        }
        // The single explanation leaves the other gaps in the callout as they were.
        #expect(model.coverage.contains(.unassigned(count: 1)))
    }

    // MARK: Counts by actual state

    @Test func everyCountAddsUpToTheOpenTotalAndOpensExactlyItsRows() throws {
        let state = try polish()
        let groups = lanes(state).groups.map(\.totals) + roadmap(state).groups.map(\.totals)
        for totals in groups {
            #expect(totals.entries.map(\.value).reduce(0, +) == totals.total)
            #expect(Set(totals.entries.flatMap(\.rows).map(\.id)) == Set(totals.rows.map(\.id)))
            #expect(Array(totals.entries.prefix(2).map(\.count)) == [.ready, .waiting])
            for entry in totals.entries {
                #expect(totals.rows(entry.count) == entry.rows)
                #expect(entry.rows.allSatisfy { entry.count.holds($0.status) })
            }
            #expect(totals.rows(nil) == totals.rows)
        }
        let history = try #require(lanes(state).groups.first { $0.key.lane == "HISTORY" }).totals
        #expect(history.entries.map(\.count) == [.ready, .waiting, .state(.held)])
        #expect(history.rows(.state(.held)).map(\.id) == ["alpha/S-152"])
        #expect(history.residual.map(\.value) == [1])
        let chart = try #require(lanes(state).groups.first { $0.key.lane == "CHART" }).totals
        #expect(chart.rows(.state(.landingUnconfirmed)).map(\.id) == ["beta/S-21"])
        #expect(chart.rows(.ready).map(\.id) == ["beta/B-26", "beta/S-20"])
    }

    @Test func zeroCountsStayOnShowAndOpenNoRows() throws {
        let workspace = try #require(lanes(try polish()).groups.first { $0.key.lane == "WORKSPACE" }).totals
        #expect(workspace.rows(.ready).isEmpty)
        #expect(workspace.entries.first { $0.count == .ready }?.value == 0)
        // A state no row is in is not drawn, so the chips never list a count of a state that is absent.
        #expect(!workspace.entries.contains { $0.count == .state(.running) })
        #expect(workspace.rows(.state(.running)).isEmpty)
        #expect(OpenTotals(rows: []).entries.map(\.value) == [0, 0])
    }

    @Test func aTabsTotalsAreTheRowsTheQueueShowsWithTheSameFilters() throws {
        let state = try polish()
        for query in [WorkQuery(), WorkQuery(place: ProjectPlace(filters: ["kind=2"]))] {
            let shown = Set(ProjectsListModel(snapshot: state, query: query).shown.map(\.id))
            #expect(Set(lanes(state, query: query).totals.rows.map(\.id)) == shown)
            #expect(Set(roadmap(state, query: query).totals.rows.map(\.id)) == shown)
            #expect(lanes(state, query: query).totals.total == shown.count)
        }
        #expect(lanes(state).totals.total == 10)
    }

    // MARK: Releases

    @Test func versionedAndUnversionedWorkStaySeparateWithLabelledDenominators() throws {
        let model = roadmap(try polish())
        func group(_ repository: String, _ version: String) throws -> ReleaseGroup {
            try #require(model.group(ReleaseKey(repository: repository, version: version)))
        }
        #expect(try group(alpha, "v1.4.0").denominator == .recorded(7))
        #expect(try group(alpha, "v1.5.0").denominator == .atLeast(3))
        #expect(try group(beta, "v2.1.0").denominator == .unknown)
        #expect(try group(alpha, "").denominator == .noRelease)
        #expect(try group(beta, "").rows.map(\.id) == ["beta/S-21"])
        #expect(try group(alpha, "").rows.map(\.id) == ["alpha/H-10"])
        // No row is in two groups, and every unversioned row has no version.
        let ids = model.groups.flatMap(\.rows).map(\.id)
        #expect(Set(ids).count == ids.count)
        for group in model.groups {
            #expect(group.rows.allSatisfy { ReleaseKey.version(of: $0.version) == group.key.version })
        }
        let english = try localisation("en")
        let words = Locale(identifier: "en")
        #expect(PolishProjectsStrings.denominator(try group(alpha, "v1.4.0"), bundle: english, locale: words)
                == "7 recorded slices, 4 landed")
        #expect(PolishProjectsStrings.denominator(try group(alpha, "v1.5.0"), bundle: english, locale: words)
                == "At least 3 recorded slices, 0 landed")
        #expect(PolishProjectsStrings.denominator(try group(beta, "v2.1.0"), bundle: english).hasPrefix("Recorded slices unknown"))
        #expect(PolishProjectsStrings.denominator(try group(alpha, ""), bundle: english).hasPrefix("In no release"))
    }

    @Test func historyCountsOpenExactlyTheirSlicesApartFromTheQueue() throws {
        let current = try #require(roadmap(try polish()).group(ReleaseKey(repository: alpha, version: "v1.4.0")))
        let progress = try #require(current.progress)
        #expect(current.slices(.landed).count == progress.landed)
        #expect(current.slices(.parked).map(\.id) == ["alpha/S-137"])
        #expect(current.slices(.open).count == progress.open)
        #expect(current.slices(nil).count == progress.total)
        // The history's 7 slices are not the queue's 3 open rows.
        #expect(current.totals.total == 3 && progress.total == 7)
    }

    @Test func aStaleReadSaysItsCountsAreTheLastKnown() throws {
        let stale = roadmap(CroisquesseinSnapshot.staleQueue(try polish()))
        #expect(stale.groups.allSatisfy { $0.stale })
        let english = try localisation("en")
        let group = try #require(stale.groups.first)
        let board = try boardLocalisation("en")
        #expect(PolishProjectsStrings.releaseSummary(group, bundle: english, boardBundle: board)
            .contains(PolishProjectsStrings.text("projects.totals.lastKnown", bundle: english)))
    }

    // MARK: Summary until an item is chosen

    @Test func anOpenedGroupShowsItsSummaryUntilAnItemIsChosen() throws {
        let state = try polish()
        let list = ProjectsListModel(snapshot: state)
        let lane = LaneKey(repository: alpha, lane: "HISTORY")
        func inspection(_ selection: String?, count: OpenCount? = nil) -> ProjectsInspection {
            ProjectsInspection(snapshot: state, list: list, place: ProjectPlace(tab: .lanes, selection: selection),
                               selection: selection, lane: lane, count: count)
        }
        // A member chosen before the lane opened still yields to the summary until a choice is made.
        #expect(inspection("alpha/S-150").shown == "alpha/S-150")
        #expect(ProjectsView.showsSummary(tab: .lanes, results: false, tracing: false, summarising: true,
                                          inspection: inspection("alpha/S-150")))
        #expect(!ProjectsView.showsSummary(tab: .lanes, results: false, tracing: false, summarising: false,
                                           inspection: inspection("alpha/S-150")))
        // An unrelated selection the tab does not draw keeps the summary, naming it.
        let unrelated = inspection("beta/B-26")
        #expect(ProjectsView.hiddenByTab(unrelated)?.key == "beta/B-26")
        #expect(ProjectsView.showsSummary(tab: .lanes, results: false, tracing: false, summarising: false, inspection: unrelated))
        #expect(ProjectsView.showsSummary(tab: .roadmap, results: false, tracing: false, summarising: false,
                                          inspection: .prompt(.roadmap)))
        // An opened count lists only its rows: a member outside it is not shown.
        #expect(inspection("alpha/S-150", count: .state(.held)).shown == nil)
        #expect(inspection("alpha/S-152", count: .state(.held)).shown == "alpha/S-152")
        // Never on the queue, over Results or along a followed trace.
        for (tab, results, tracing) in [(ProjectTab.queue, false, false), (.lanes, true, false), (.lanes, false, true)] {
            #expect(!ProjectsView.showsSummary(tab: tab, results: results, tracing: tracing, summarising: true,
                                               inspection: .prompt(.lanes)))
        }
    }

    // MARK: Words

    @Test func everyLabelIsInFiveLanguagesWithZeroOneAndManyCounts() throws {
        let table = Repository.url("Sources/CroisquesseinUI/Resources/PolishProjects.xcstrings")
        #expect(try missingValues(in: table).isEmpty)
        let state = try polish()
        let history = try #require(lanes(state).groups.first { $0.key.lane == "HISTORY" })
        let releases = roadmap(state)
        for locale in ["en", "es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            let board = try boardLocalisation(locale)
            let words = Locale(identifier: locale)
            for key in PolishProjectsStrings.totalsKeys {
                #expect(PolishProjectsStrings.text(key, bundle: bundle) != key, "\(locale) \(key)")
            }
            let held = PolishProjectsStrings.word(.state(.held), bundle: bundle, boardBundle: board)
            #expect(!held.hasPrefix("board.") && !held.isEmpty, "\(locale) \(held)")
            let counted: [[String]] = [
                [0, 1, 3].map { PolishProjectsStrings.openTotal($0, bundle: bundle, locale: words) },
                [0, 1, 3].map { PolishProjectsStrings.countSpoken(.ready, value: $0, in: "HISTORY", bundle: bundle,
                                                                   boardBundle: board, locale: words) },
                [0, 1, 3].map { PolishProjectsStrings.countSpoken(nil, value: $0, in: "HISTORY", bundle: bundle, locale: words) },
                [0, 1, 3].map { PolishProjectsStrings.slicesSpoken(.landed, value: $0, in: "v1.4.0", bundle: bundle, locale: words) },
                [0, 1, 3].map { PolishProjectsStrings.slicesSpoken(nil, value: $0, in: "v1.4.0", bundle: bundle, locale: words) },
                [0, 1, 3].map { PolishProjectsStrings.groupSpoken("HISTORY", total: $0, bundle: bundle, locale: words) },
                [0, 1, 3].map { PolishProjectsStrings.queueSpoken($0, bundle: bundle, locale: words) },
                [0, 1, 3].map { PolishProjectsStrings.openIn(3, groups: $0, bundle: bundle, locale: words) },
            ]
            for forms in counted {
                #expect(Set(forms).count == 3 && forms[2].contains("3") && !forms.joined().contains("%"), "\(locale) \(forms)")
            }
            for group in releases.groups {
                let line = PolishProjectsStrings.denominator(group, bundle: bundle, locale: words)
                #expect(!line.contains("%") && !line.isEmpty, "\(locale) \(line)")
            }
            let spoken = PolishProjectsStrings.laneSummary(history, explained: true, bundle: bundle, boardBundle: board,
                                                           locale: words)
            #expect(spoken.contains("HISTORY") && spoken.contains(held) && !spoken.contains("%"), "\(locale) \(spoken)")
            let release = try #require(releases.group(ReleaseKey(repository: alpha, version: "v1.5.0")))
            let summary = PolishProjectsStrings.releaseSummary(release, bundle: bundle, boardBundle: board, locale: words)
            #expect(summary.contains("v1.5.0") && summary.contains(held) && !summary.contains("%"), "\(locale) \(summary)")
            for count in [1, 2] {
                let line = PolishProjectsStrings.undeclared(Array(["alpha", "beta"].prefix(count)), bundle: bundle, locale: words)
                #expect(line.contains("alpha") && line.contains("beta") == (count == 2) && !line.contains("%"), "\(locale)")
            }
            #expect(!PolishProjectsStrings.countEmpty(.state(.held), bundle: bundle, boardBundle: board).contains("%"))
            #expect(!PolishProjectsStrings.slicesEmpty(.parked, bundle: bundle).contains("%"))
        }
    }

    // MARK: Capture

    @Test func everyDesignedStateDrawsItsSummaryAndChipsWithinTheWindowAtBothSizes() throws {
        let state = try polish()
        for name in ["polish-184", "polish-184-lane", "polish-184-roadmap", "polish-184-release"] {
            let entry = try #require(ViewCatalog.entry(named: name))
            for size in [small, large] {
                let window = Shown(entry.makeView(state), size: size)
                defer { window.close() }
                let summary = try #require(window.frame("summary"), "\(name) \(window.names)")
                let title = try #require(window.frame("summary.title"), "\(name)")
                #expect(summary.minX >= 0 && summary.maxX <= size.width + 0.5, "\(name) \(summary)")
                #expect(title.minX >= summary.minX && title.maxX <= summary.maxX, "\(name)")
                let chips = try #require(window.frame("totals.chips"), "\(name) \(window.names)")
                #expect(chips.maxX <= size.width + 0.5 && chips.width > 0, "\(name) \(chips)")
                #expect((window.frame("lanes.setUp") != nil) == (name == "polish-184"), "\(name)")
                #expect((window.frame("summary.groups") != nil) == (name == "polish-184" || name == "polish-184-roadmap"))
                #expect((window.frame("release.denominator") != nil) == (name != "polish-184" && name != "polish-184-lane"))
            }
        }
    }

    @Test func anExistingLaneCaptureStillOpensItsSelectedItem() throws {
        let entry = try #require(ViewCatalog.entry(named: "workspace-135-lane"))
        let window = Shown(entry.makeView(try declared()), size: large)
        defer { window.close() }
        #expect(window.frame("summary") == nil, "\(window.names)")
    }
}

