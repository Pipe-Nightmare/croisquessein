import AppKit
import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let alpha = "example/alpha"
private let beta = "example/beta"
/// Alpha's row waiting on alpha's S-139, filed in the WORKSPACE lane.
private let start = "alpha/S-140"
/// Alpha's row waiting on beta's B-26.
private let middle = "alpha/S-139"
/// Beta's B-26: the prerequisite in another project, whose number alpha's own B-26 shares.
private let target = "beta/B-26"

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/workspace-134.json")))
}
/// The same queue after a refresh that no longer lists beta's B-26.
private func refreshed() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-169.json")))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// Workspace memory kept in the test.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// The window's navigation on the Studio, on alpha with S-139 selected, its prerequisite followed.
@MainActor private func followed() -> Navigation {
    let navigation = Navigation()
    navigation.attach(host: "Studio", store: MemoryStore())
    navigation.open(project: alpha)
    ProjectsView.selection(in: navigation).wrappedValue = middle
    navigation.trace(to: target)
    return navigation
}

@MainActor private func trailOf(_ state: CroisquesseinSnapshot, _ navigation: Navigation) -> TraceTrail? {
    TraceTrail(snapshot: state, trail: navigation.trail, target: navigation.item,
               projects: ProjectsListModel(snapshot: state).projects)
}

/// Projects for `navigation` in a real AppKit window of `size`, laid out until it settles.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView

    init(_ state: CroisquesseinSnapshot, _ navigation: Navigation?, size: CGSize, capture: Bool = false,
         view: AnyView? = nil) {
        let root = view ?? AnyView(ProjectsView(snapshot: state).environment(\.navigation, navigation))
        let host = NSHostingView(rootView: AnyView(root.environment(\.layoutProbe, probe)
            .environment(\.drawsForCapture, capture).frame(width: size.width, height: size.height)))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        self.host = host
        settle()
    }

    func settle() {
        for _ in 0..<6 {
            shell.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            shell.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    func frame(_ name: String) -> CGRect? { probe.frames[name] }

    func close() { shell.close() }
}

/// The content of a 900 by 450 window beside the sidebar, and of a 1920 by 1080 one.
private let small = CGSize(width: 727, height: 398)
private let large = CGSize(width: 1747, height: 1028)

/// S-169: a followed prerequisite names its project before either review action, the trail shows
/// where it started and how to get back, and Back, Return to queue and a visit to Accounts each
/// return to exactly the place they name.
@Suite @MainActor struct Polish169Tests {
    // MARK: Target and origin

    @Test func aSharedNumberLeadsWithTheTargetsProjectAndEachReviewNamesItsOwn() throws {
        let state = try workspace()
        let navigation = followed()
        let english = try localisation("en")
        // Beta's B-26 is open, never alpha's, and the trail starts at alpha's S-139.
        #expect(navigation.item == target && navigation.project == alpha && navigation.place.selection == middle)
        let trail = try #require(trailOf(state, navigation))
        #expect(trail.target == .init(key: target, number: "B-26", repository: beta, project: "beta"))
        #expect(trail.origin == .init(key: middle, number: "S-139", repository: alpha, project: "alpha"))
        #expect(trail.back == trail.origin && trail.steps == 1 && !trail.missing && trail.crossesProjects)
        #expect(PolishProjectsStrings.work(trail, bundle: english) == "Work B-26 in beta")
        #expect(PolishProjectsStrings.from(trail, bundle: english) == "Followed from S-139 in alpha")
        #expect(PolishProjectsStrings.back(trail, bundle: english) == "Back to S-139 in alpha")
        #expect(PolishProjectsStrings.returnLabel(trail, bundle: english) == "Return to S-139 in alpha in the queue")
        #expect(PolishProjectsStrings.inspector(trail, bundle: english)
                == "Details for B-26 in beta, followed from S-139 in alpha")
        #expect(TraceTrailBar.line(trail, bundle: english) == "Followed from S-139 in alpha")
        // The header's project review names alpha while the trace is open, and only then.
        let projects = ProjectsListModel(snapshot: state).projects
        let scope = ProjectsView.runScope(project: alpha, filters: WorkFilters())
        #expect(ProjectsView.workTitle(scope, project: alpha, projects: projects, tracing: true, bundle: english)
                == "Work alpha")
        #expect(ProjectsView.workTitle(scope, project: alpha, projects: projects, tracing: false, bundle: english)
                == "Work project")
        #expect(ProjectsView.workTitle(nil, project: nil, projects: projects, tracing: true, bundle: english)
                == "Work project")
        let lane = ProjectsView.runScope(project: alpha, filters: WorkFilters(lane: "LOOP"))
        #expect(ProjectsView.workTitle(lane, project: alpha, projects: projects, tracing: true, bundle: english)
                == "Work lane")
        // Drawn: beta's name leads the item's line, before its number and its review, below both returns.
        for size in [CGSize(width: 1280, height: 800), large] {
            let window = Shown(state, navigation, size: size)
            defer { window.close() }
            let project = try #require(window.frame("inspector.project"), "\(window.probe.frames.keys.sorted())")
            let number = try #require(window.frame("inspector.number"))
            let work = try #require(window.frame("inspector.work"))
            let back = try #require(window.frame("inspector.traceBack"))
            let toQueue = try #require(window.frame("trail.return"))
            let from = try #require(window.frame("trail.from"))
            #expect(project.maxX <= number.minX && project.maxX <= work.minX && abs(project.midY - work.midY) < 4,
                    "\(project) \(number) \(work)")
            #expect(back.maxY <= from.minY && from.maxY <= project.minY && abs(back.midY - toQueue.midY) < 2)
            #expect(window.frame("header.work") != nil)
        }
    }

    @Test func aNarrowInspectorMovesTheReviewBelowAndKeepsOneReturn() throws {
        let state = try workspace()
        let navigation = followed()
        // 900 by 450 still holds the list beside the inspector: Return to queue sits beside Back.
        let split = Shown(state, navigation, size: small)
        defer { split.close() }
        let project = try #require(split.frame("inspector.project"), "\(split.probe.frames.keys.sorted())")
        let work = try #require(split.frame("inspector.work"))
        let inspector = try #require(split.frame("inspector.title"))
        #expect(project.minY <= work.minY && work.maxX <= inspector.maxX + 1, "\(project) \(work) \(inspector)")
        #expect(split.frame("trail.return") != nil && split.frame("list") != nil)
        // Too narrow for the list: its own Back to alpha returns to the list, so no second Return.
        let narrow = Shown(state, navigation, size: CGSize(width: 560, height: 700))
        defer { narrow.close() }
        #expect(narrow.frame("inspector.back") != nil && narrow.frame("trail.return") == nil,
                "\(narrow.probe.frames.keys.sorted())")
        #expect(narrow.frame("inspector.project") != nil && narrow.frame("inspector.traceBack") != nil)
    }

    // MARK: Back and Return to queue

    @Test func oneBackPopsOneStepAndReturnToQueueRestoresRowFiltersAndScroll() throws {
        let state = try workspace()
        let english = try localisation("en")
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.open(project: alpha)
        navigation.filter(.lane, "WORKSPACE")
        navigation.search = "landing"
        ProjectsView.selection(in: navigation).wrappedValue = start
        navigation.updatePlace { $0.scrollAnchor = start }
        // Two steps: S-140's prerequisite S-139, then S-139's prerequisite, beta's B-26.
        navigation.trace(to: middle)
        navigation.trace(to: target)
        var trail = try #require(trailOf(state, navigation))
        #expect(trail.steps == 2 && trail.origin.key == start && trail.back.key == middle)
        #expect(TraceTrailBar.line(trail, bundle: english) == "Followed from S-140 in alpha · 2 steps back to the queue")
        #expect(PolishProjectsStrings.back(trail, bundle: english) == "Back to S-139 in alpha")
        // One Back: one step, to S-139, still traced from S-140.
        navigation.back()
        #expect(navigation.item == middle && navigation.trail.count == 1)
        trail = try #require(trailOf(state, navigation))
        #expect(trail.back.key == start && trail.origin.key == start && trail.target.key == middle)
        // The list moves while S-139 is open: another filter, search and scroll anchor.
        navigation.trace(to: target)
        navigation.filter(.lane, nil)
        navigation.search = ""
        navigation.updatePlace { $0.scrollAnchor = "alpha/H-8" }
        #expect(navigation.isTracing && navigation.place.filters.isEmpty)
        // Return to queue: the first row, filters, search and scroll anchor, each as they were.
        navigation.returnToList()
        #expect(!navigation.isTracing && navigation.item == start && navigation.project == alpha)
        let place = navigation.place
        #expect(place.selection == start && place.filters == ["lane=WORKSPACE"] && place.search == "landing"
                && place.scrollAnchor == start, "\(place)")
        // With nothing traced both do nothing.
        navigation.back()
        navigation.returnToList()
        #expect(navigation.item == start && navigation.place == place)
        // Back alone keeps a filter the user changed while tracing.
        navigation.trace(to: middle)
        navigation.filter(.lane, nil)
        navigation.back()
        #expect(navigation.item == start && navigation.place.filters.isEmpty)
    }

    // MARK: Accounts and back

    @Test func accountsAndBackRestoresTheFollowedItemAndItsTrail() throws {
        let state = try workspace()
        let navigation = followed()
        let before = navigation.trail
        // The prerequisite's account link opens Accounts; the sidebar's Projects comes back.
        AccountLink.account(.codex).open(in: navigation)
        #expect(navigation.view == "accounts" && !navigation.isTracing)
        #expect(navigation.heldTrace == .init(project: alpha, trail: before, target: target))
        navigation.destination = Navigation.projects
        #expect(navigation.view == Navigation.projects && navigation.item == target && navigation.trail == before)
        #expect(navigation.place.selection == middle && navigation.heldTrace == nil)
        #expect(trailOf(state, navigation)?.target.repository == beta)
        // Through two destinations and a setting route and Back: still the same trace.
        navigation.show("accounts")
        navigation.show(Navigation.inbox)
        navigation.follow(SettingRoute.accountLimits)
        _ = navigation.returnFromRoute()
        #expect(navigation.view == Navigation.inbox)
        navigation.destination = Navigation.projects
        #expect(navigation.item == target && navigation.trail == before)
        navigation.back()
        #expect(navigation.item == middle && !navigation.isTracing)
        // Leaving for a project, a row or a link instead forgets it.
        navigation.trace(to: target)
        navigation.show("accounts")
        navigation.open(project: beta)
        #expect(navigation.heldTrace == nil && !navigation.isTracing && navigation.item != target)
        navigation.open(project: alpha)
        #expect(navigation.item == middle && !navigation.isTracing)
        navigation.trace(to: target)
        navigation.show("accounts")
        navigation.show(Navigation.projects, item: "alpha/H-8")
        #expect(navigation.item == "alpha/H-8" && !navigation.isTracing && navigation.heldTrace == nil)
        // A held trace belongs to its project: another project open in the meantime drops it.
        navigation.open(project: alpha)
        ProjectsView.selection(in: navigation).wrappedValue = middle
        navigation.trace(to: target)
        navigation.show("accounts")
        navigation.attach(host: "Laptop", store: MemoryStore())
        #expect(navigation.heldTrace == nil)
    }

    @Test func aTargetTheRefreshDropsStaysNamedAndOffersNoReview() throws {
        let navigation = followed()
        // Away in Accounts while the refresh drops beta's B-26, then back.
        navigation.show("accounts")
        navigation.destination = Navigation.projects
        let state = try refreshed()
        #expect(navigation.item == target)
        let trail = try #require(trailOf(state, navigation))
        // The trail still names the key it followed: never alpha's B-26, which keeps the number.
        #expect(trail.missing && trail.target.key == target && trail.target.repository == nil)
        #expect(state.queue.items.contains { $0.id == "alpha/B-26" })
        #expect(ItemInspectorModel(snapshot: state, item: navigation.item) == nil)
        let english = try localisation("en")
        #expect(PolishProjectsStrings.missing(trail, bundle: english) == "beta/B-26 is no longer in the queue")
        #expect(PolishProjectsStrings.back(trail, bundle: english) == "Back to S-139 in alpha")
        // Drawn: the missing note and both ways back, with no review of anything in its place.
        let window = Shown(state, navigation, size: CGSize(width: 1280, height: 800))
        defer { window.close() }
        #expect(window.frame("trail.missing") != nil && window.frame("trail.return") != nil, "\(window.probe.frames.keys.sorted())")
        #expect(window.frame("inspector.work") == nil && window.frame("inspector.project") == nil)
        // Back leaves it for the row it was followed from.
        navigation.back()
        #expect(navigation.item == middle)
        // With beta's B-26 back in the queue the same trace opens it again.
        navigation.trace(to: target)
        #expect(trailOf(try workspace(), navigation)?.missing == false)
        // A stop the queue does not hold, or none, is still named.
        let none = TraceTrail(snapshot: state, trail: [.init(project: nil, item: nil)], target: nil, projects: [])
        #expect(none?.missing == true && none.map { PolishProjectsStrings.stop($0.origin, bundle: english) } == "Projects")
        #expect(TraceTrail(snapshot: state, trail: [], target: target, projects: []) == nil)
    }

    // MARK: Words

    @Test func everyNewLabelIsInFiveLanguagesWithZeroOneAndManySteps() throws {
        let state = try workspace()
        let navigation = followed()
        let trail = try #require(trailOf(state, navigation))
        for locale in ["en", "es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            let words = Locale(identifier: locale)
            for key in PolishProjectsStrings.trailKeys {
                #expect(PolishProjectsStrings.text(key, bundle: bundle) != key, "\(locale) \(key)")
            }
            for text in [PolishProjectsStrings.work(trail, bundle: bundle), PolishProjectsStrings.from(trail, bundle: bundle),
                         PolishProjectsStrings.inspector(trail, bundle: bundle)] {
                #expect(text.contains("B-26") || text.contains("S-139"), "\(locale) \(text)")
                #expect(!text.contains("%") && !text.contains("projects."), "\(locale) \(text)")
            }
            #expect(PolishProjectsStrings.work(trail, bundle: bundle).contains("beta"), "\(locale)")
            #expect(PolishProjectsStrings.inspector(trail, bundle: bundle).contains("alpha"), "\(locale)")
            #expect(PolishProjectsStrings.back(trail, bundle: bundle).contains("alpha"), "\(locale)")
            #expect(PolishProjectsStrings.returnLabel(trail, bundle: bundle).contains("S-139"), "\(locale)")
            #expect(PolishProjectsStrings.workProject("alpha", bundle: bundle).contains("alpha"), "\(locale)")
            #expect(PolishProjectsStrings.missing(trail, bundle: bundle).contains("B-26"), "\(locale)")
            let counts = [0, 1, 3].map { PolishProjectsStrings.steps($0, bundle: bundle, locale: words) }
            #expect(Set(counts).count == 3 && counts[2].contains("3") && !counts.joined().contains("%"),
                    "\(locale) \(counts)")
        }
        let english = try localisation("en")
        #expect([0, 1, 2].map { PolishProjectsStrings.steps($0, bundle: english) }
                == ["No steps back to the queue", "1 step back to the queue", "2 steps back to the queue"])
    }

    // MARK: Capture

    @Test func thePolishCaptureDrawsTheTrailAndTheMissingTarget() throws {
        let entry = try #require(ViewCatalog.entry(named: "polish-169"))
        let followed = Shown(try workspace(), nil, size: CGSize(width: 1280, height: 800), capture: true,
                             view: AnyView(entry.makeView(try workspace())))
        defer { followed.close() }
        #expect(followed.frame("inspector.project") != nil && followed.frame("trail.return") != nil
                && followed.frame("trail.from") != nil, "\(followed.probe.frames.keys.sorted())")
        let gone = Shown(try refreshed(), nil, size: CGSize(width: 1280, height: 800), capture: true,
                         view: AnyView(entry.makeView(try refreshed())))
        defer { gone.close() }
        #expect(gone.frame("trail.missing") != nil && gone.frame("inspector.work") == nil,
                "\(gone.probe.frames.keys.sorted())")
    }
}
