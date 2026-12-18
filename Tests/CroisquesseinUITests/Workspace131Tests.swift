import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-131.json")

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

/// Workspace memory kept in the test, counting saves.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    var saves = 0

    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) {
        hosts[host] = memory
        saves += 1
    }
}

/// A user defaults suite of the test's own, removed when the test ends.
private struct TempDefaults: ~Copyable {
    let name = "croisquessein-workspace-\(UUID().uuidString)"
    let defaults: UserDefaults

    init() throws { defaults = try #require(UserDefaults(suiteName: name)) }
    deinit { defaults.removePersistentDomain(forName: name) }
}

/// `snapshot` with its queue rows replaced by `ids`' rows, in that order: a refresh.
private func refreshed(_ snapshot: CroisquesseinSnapshot, _ ids: [String]) -> CroisquesseinSnapshot {
    var next = snapshot
    next.queue.items = ids.compactMap { id in snapshot.queue.items.first { $0.id == id } }
    return next
}

/// S-131: projects pin below Projects and each reopens at its own selected row, tab, filters, sort
/// and scroll, by queue key and repository, after a trip elsewhere or a relaunch.
@Suite @MainActor struct Workspace131Tests {
    // MARK: Pins

    @Test func pinningTwoProjectsShowingTheSameNumberReopensOnlyTheChosenOne() throws {
        let state = try workspace()
        // Both projects show B-26; their queue keys differ.
        let all = ProjectsListModel(snapshot: state)
        #expect(all.projects == [alpha, beta])
        let numbered = all.rows.filter { $0.number == "B-26" }
        #expect(numbered.map(\.id) == ["alpha/B-26", "beta/B-26"])
        #expect(numbered.map(\.repository) == [alpha, beta])

        let store = MemoryStore()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: store)
        navigation.open(project: alpha)
        navigation.item = "alpha/B-26"
        navigation.pin(alpha)
        navigation.open(project: beta)
        #expect(navigation.item == nil, "beta opens at its own place, not alpha's row")
        navigation.item = "beta/B-26"
        navigation.pin(beta)
        navigation.pin(beta)
        #expect(navigation.memory.pinned == [alpha, beta])
        #expect(navigation.sidebarTag == Navigation.pinTag(beta))

        // A trip to Accounts, then back through alpha's pin, lands on alpha's B-26.
        navigation.sidebarTag = "accounts"
        #expect(navigation.view == "accounts" && navigation.item == nil)
        navigation.sidebarTag = Navigation.pinTag(alpha)
        #expect(navigation.view == Navigation.projects && navigation.project == alpha)
        #expect(navigation.item == "alpha/B-26" && navigation.sidebarTag == Navigation.pinTag(alpha))
        let alphaRows = ProjectsListModel(snapshot: state, project: alpha)
        #expect(alphaRows.rows.allSatisfy { $0.repository == alpha })
        #expect(alphaRows.rows.map(\.rank) == [1, 3, 6], "each row keeps its rank in the whole queue")

        // And beta's pin lands on beta's.
        navigation.sidebarTag = "accounts"
        navigation.sidebarTag = Navigation.pinTag(beta)
        #expect(navigation.project == beta && navigation.item == "beta/B-26")
        // Projects itself from a pinned project shows all projects at their own place.
        navigation.sidebarTag = Navigation.projects
        #expect(navigation.view == Navigation.projects && navigation.project == nil && navigation.item == nil)
        navigation.sidebarTag = Navigation.pinTag(beta)
        #expect(navigation.item == "beta/B-26")

        // Unpinning moves nothing else: not the open project, not its row, not alpha's place.
        navigation.unpin(alpha)
        #expect(navigation.memory.pinned == [beta])
        #expect(navigation.project == beta && navigation.item == "beta/B-26")
        #expect(navigation.memory.places[alpha]?.selection == "alpha/B-26")
        navigation.unpin(beta)
        #expect(navigation.memory.pinned.isEmpty && navigation.project == beta && navigation.item == "beta/B-26")
        #expect(navigation.sidebarTag == Navigation.projects, "an unpinned project highlights Projects")
        #expect(store.hosts["Studio"] == navigation.memory)
    }

    // MARK: Returning in place

    @Test func theProjectsPlaceSurvivesSwitchingViewsAndRelaunching() throws {
        let temp = try TempDefaults()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: DefaultsWorkspaceMemoryStore(defaults: temp.defaults))
        navigation.open(project: beta)
        navigation.updatePlace {
            $0.tab = .lanes
            $0.filters = ["slices"]
            $0.sort = "title"
            $0.scrollAnchor = "beta/S-14"
        }
        navigation.item = "beta/S-15"
        let place = ProjectPlace(tab: .lanes, filters: ["slices"], sort: "title", selection: "beta/S-15",
                                 scrollAnchor: "beta/S-14")
        #expect(navigation.place == place)

        // Switching views and back.
        navigation.destination = "accounts"
        #expect(navigation.item == nil && navigation.place == place)
        navigation.destination = Navigation.projects
        #expect(navigation.project == beta && navigation.item == "beta/S-15" && navigation.place == place)

        // A relaunch: a new window on the same host reopens Projects on beta at that row.
        let relaunched = Navigation()
        relaunched.attach(host: "Studio", store: DefaultsWorkspaceMemoryStore(defaults: temp.defaults))
        #expect(relaunched.view == Navigation.projects && relaunched.project == beta)
        #expect(relaunched.item == "beta/S-15" && relaunched.place == place)

        // Memory is per host: another host remembers nothing of this one.
        let elsewhere = Navigation()
        elsewhere.attach(host: "MacBook", store: DefaultsWorkspaceMemoryStore(defaults: temp.defaults))
        #expect(elsewhere.view == nil && elsewhere.project == nil && elsewhere.memory == WorkspaceMemory())
        // Changing host drops the old host's place.
        relaunched.attach(host: "MacBook", store: DefaultsWorkspaceMemoryStore(defaults: temp.defaults))
        #expect(relaunched.memory == WorkspaceMemory() && relaunched.place == ProjectPlace())

        // A window a notification already pointed somewhere stays there.
        let notified = Navigation(view: "inbox", item: "D-9")
        notified.attach(host: "Studio", store: DefaultsWorkspaceMemoryStore(defaults: temp.defaults))
        #expect(notified.view == "inbox" && notified.item == "D-9" && notified.project == beta)

        // Unreadable memory reads as nothing remembered.
        temp.defaults.set(Data("not json".utf8), forKey: DefaultsWorkspaceMemoryStore.key)
        #expect(DefaultsWorkspaceMemoryStore(defaults: temp.defaults).load(host: "Studio") == WorkspaceMemory())
    }

    @Test func anIsolatedStoreKeepsItsPlaceBesideItNotInTheAppsDefaults() throws {
        let temp = try TempDefaults()
        #expect(FileWorkspaceMemoryStore.forApp(defaults: temp.defaults) is DefaultsWorkspaceMemoryStore)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-131-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        temp.defaults.set(folder.path, forKey: Store.folderOverrideKey)
        let store = try #require(FileWorkspaceMemoryStore.forApp(defaults: temp.defaults) as? FileWorkspaceMemoryStore)
        #expect(store.url == folder.appendingPathComponent("workspace-memory.json"))
        #expect(store.load(host: "Studio") == WorkspaceMemory())

        let memory = WorkspaceMemory(view: Navigation.projects, project: alpha, pinned: [alpha])
        store.save(memory, host: "Studio")
        #expect(FileWorkspaceMemoryStore(url: store.url).load(host: "Studio") == memory)
        #expect(temp.defaults.data(forKey: DefaultsWorkspaceMemoryStore.key) == nil)
    }

    @Test func theScrollAnchorIsARowKeyThatSurvivesARefresh() throws {
        let state = try workspace()
        let place = ProjectPlace(selection: "beta/S-15", scrollAnchor: "beta/S-14")
        let model = ProjectsListModel(snapshot: state, project: beta)
        #expect(model.scrollTarget(for: place) == "beta/S-14")
        // The top row on screen is the first in queue order, whatever order rows appeared in.
        #expect(model.topRow(among: ["beta/S-16", "beta/S-14", "beta/S-15"]) == "beta/S-14")
        #expect(model.topRow(among: ["alpha/B-26"]) == nil, "another project's row is never this one's anchor")

        // A refresh that moves the anchor row keeps it as the target, by key.
        let moved = refreshed(state, ["beta/S-14", "beta/B-26", "beta/S-12", "beta/S-13", "beta/S-15", "beta/S-16"])
        #expect(ProjectsListModel(snapshot: moved, project: beta).scrollTarget(for: place) == "beta/S-14")
        // Once it leaves the queue the selected row is the target; with both gone, none.
        let gone = refreshed(state, ["beta/B-26", "beta/S-15", "beta/S-16"])
        #expect(ProjectsListModel(snapshot: gone, project: beta).scrollTarget(for: place) == "beta/S-15")
        let neither = refreshed(state, ["beta/B-26", "beta/S-16"])
        #expect(ProjectsListModel(snapshot: neither, project: beta).scrollTarget(for: place) == nil)
        #expect(model.scrollTarget(for: ProjectPlace()) == nil)
    }

    // MARK: Pins fold, projects go

    @Test func collapsedPinsLeaveEveryDestinationReachable() throws {
        let navigation = Navigation(memory: WorkspaceMemory(pinned: [alpha, beta]))
        let store = MemoryStore()
        store.hosts["Studio"] = navigation.memory
        navigation.attach(host: "Studio", store: store)
        let destinations = ViewCatalog.mainViews.map(\.name).sorted()

        func lines() -> [[String]] {
            ViewCatalog.sidebarSections.map { section in
                SidebarItem.items(for: section, memory: navigation.memory).map(\.id)
            }
        }
        func reachable() -> [String] {
            ViewCatalog.sidebarSections.flatMap { section in
                SidebarItem.items(for: section, memory: navigation.memory).compactMap { item in
                    if case .destination(let entry) = item { entry.name } else { nil }
                }
            }.sorted()
        }

        #expect(lines().first == [Navigation.overview, Navigation.projects, "pins", "pin:example/alpha", "pin:example/beta", Navigation.sessions])
        #expect(reachable() == destinations)

        navigation.pinsCollapsed = true
        #expect(lines().first == [Navigation.overview, Navigation.projects, "pins", Navigation.sessions])
        #expect(reachable() == destinations)
        #expect(store.hosts["Studio"]?.pinsCollapsed == true, "folding is remembered")
        // An open pinned project whose shortcut is folded away highlights Projects.
        navigation.open(project: alpha)
        #expect(navigation.sidebarTag == Navigation.projects)
        // The header selects nothing; a shortcut selects its project.
        let items = SidebarItem.items(for: try #require(ViewCatalog.sidebarSections.first), memory: navigation.memory)
        #expect(items.map(\.tag) == [Navigation.overview, Navigation.projects, nil, Navigation.sessions])

        // With nothing pinned there is no header.
        let bare = ViewCatalog.sidebarSections.map { SidebarItem.items(for: $0, memory: WorkspaceMemory()).map(\.id) }
        #expect(bare == ViewCatalog.sidebarSections.map { $0.entries.map(\.name) })
    }

    @Test func removingAProjectSelectsNoUnrelatedRow() throws {
        let state = try workspace()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.open(project: beta)
        navigation.item = "beta/S-15"
        navigation.pin(beta)

        // The queue stops naming beta: its list empties and nothing else becomes selected.
        let withoutBeta = refreshed(state, ["alpha/B-26", "alpha/S-131", "alpha/S-132"])
        let model = ProjectsListModel(snapshot: withoutBeta, project: beta)
        #expect(model.rows.isEmpty && model.total == 0 && model.projects == [alpha])
        #expect(navigation.item == "beta/S-15" && model.scrollTarget(for: navigation.place) == nil)
        navigation.unpin(beta)
        #expect(navigation.project == beta && navigation.item == "beta/S-15")

        // A jump to a row in another project opens that project; beta keeps its own row.
        navigation.show(Navigation.board, item: "alpha/S-131")
        #expect(navigation.view == Navigation.projects && navigation.item == "alpha/S-131")
        let owner = try #require(ProjectsListModel.project(of: "alpha/S-131", in: state))
        #expect(owner == alpha && ProjectsListModel.project(of: "nowhere", in: state) == nil)
        navigation.reveal("alpha/S-131", in: owner)
        #expect(navigation.project == alpha && navigation.item == "alpha/S-131")
        #expect(navigation.memory.places[beta]?.selection == "beta/S-15")
        // In all projects a jump leaves the list on all projects.
        navigation.open(project: nil)
        navigation.reveal("beta/B-26", in: beta)
        #expect(navigation.project == nil && navigation.item == "beta/B-26")
    }

    @Test func aProjectsShortNameNeverHidesWhichRepositoryItIs() {
        #expect(ProjectName.short(alpha, among: [alpha, beta]) == "alpha")
        #expect(ProjectName.short(alpha, among: [alpha, "other/alpha"]) == alpha)
        #expect(ProjectName.short("solo") == "solo")
        #expect(ProjectName.short("owner/") == "owner")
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

        // Zero, singular and plural pinned counts.
        let zero = WorkspaceStrings.pinned(0, bundle: bundle, locale: language)
        let one = WorkspaceStrings.pinned(1, bundle: bundle, locale: language)
        let many = WorkspaceStrings.pinned(3, bundle: bundle, locale: language)
        #expect(!zero.isEmpty && !zero.contains("0") && !zero.contains("%"), "\(locale) zero: \(zero)")
        #expect(one.contains("1") && many.contains("3") && !one.contains("%") && !many.contains("%"), "\(locale)")
        if locale != "ja" {
            #expect(one.replacingOccurrences(of: "1", with: "") != many.replacingOccurrences(of: "3", with: ""),
                    "\(locale) has a plural form")
        }

        // A row in all projects names its number and its project; a shortcut names its project.
        let row = try #require(ProjectsListModel(snapshot: try workspace()).rows.first { $0.id == "beta/B-26" })
        let spoken = WorkspaceStrings.row(row, project: "beta", bundle: bundle, boardBundle: board, locale: language)
        for part in ["2", row.title, "B-26", "beta", "CHART", row.status.word(bundle: board)] {
            #expect(spoken.contains(part), "\(locale) row: \(spoken)")
        }
        #expect(!spoken.contains("beta/B-26") && !spoken.contains("%"), "\(locale) row: \(spoken)")
        let open = WorkspaceStrings.openPin("alpha", bundle: bundle)
        #expect(open.contains("alpha") && !open.contains("%") && open.count > "alpha".count + 3, "\(locale): \(open)")
    }

    // MARK: Captures

    @Test func theWorkspaceCapturesDrawEachStateInBothAppearances() throws {
        let state = try workspace()
        let views = ["workspace-131", "workspace-131-all", "workspace-131-collapsed", "workspace-131-accounts",
                     "workspace-131-unpinned"]
        for view in views {
            #expect(ViewCatalog.names.contains(view))
            #expect(!ViewCatalog.mainViews.map(\.name).contains(view))
        }
        let size = CGSize(width: 1180, height: 640)
        var frames: [CaptureBitmap] = []
        for view in views {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(view: view, snapshot: state, appearance: appearance, size: size)))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
        // The remembered row is drawn selected: focusing another row differs.
        let other = Capture.render(view: "workspace-131", snapshot: state, appearance: .light, size: size, focus: "beta/S-14")
        #expect(other != frames[0])
    }

    @Test func theCaptureCommandWritesAWorkspacePairFromTheFixture() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-131-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for appearance in ["light", "dark"] {
            let result = Capture.run(arguments: [
                "--view", "workspace-131", "--state", workspaceState.path, "--appearance", appearance,
                "--out", out.path, "--size", "900x560",
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("workspace-131-\(appearance).png").path))
        }
    }
}
