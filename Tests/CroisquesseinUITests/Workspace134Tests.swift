import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let workspaceState = Repository.fixture("state/workspace-134.json")

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: workspaceState))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func boardLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// The trace of `id` in the fixture, or in `state`.
private func trace(_ id: String, in state: CroisquesseinSnapshot? = nil, writes: Bool = true) throws -> ItemTraceModel {
    try #require(ItemTraceModel(snapshot: state ?? workspace(), item: id, writesEnabled: writes))
}

/// A queue row keyed `id` in `repository`, waiting on `waits`.
private func row(_ id: String, repository: String = "example/alpha", waits: [String] = [], decisions: [String] = []) -> QueueItem {
    QueueItem(id: id, title: id, repository: repository, itemClass: .slice, version: "v1.4.0", lane: "L",
              tier: .tier(2), waitsOnItems: waits, waitsOnDecisions: decisions, landing: "origin/master", skill: "do-slice")
}

/// Workspace memory kept in the test.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]

    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// Every change sent to the service, in order.
private actor RecordingActions: BoardActions {
    enum Sent: Equatable { case dispatch(String), tier(String, Int), parked(String, Bool) }
    private(set) var sent: [Sent] = []

    func dispatch(_ id: String) async -> DropOutcome {
        sent.append(.dispatch(id))
        return .refused(reasons: ["not in this test"])
    }

    func setTier(_ id: String, to tier: Int) async -> String {
        sent.append(.tier(id, tier))
        return "\(id) tier \(tier)"
    }

    func setParked(_ id: String, _ parked: Bool) async -> String {
        sent.append(.parked(id, parked))
        return "\(id) \(parked ? "parked" : "unparked")"
    }
}

/// S-134: from a blocked row, follow what it waits on and what it unblocks across filters and
/// projects, and return with Back to the same selected row; an owed ruling opens its request; a
/// ready row that no account can start says why and links to Accounts; only valid park, unpark
/// and numeric tier changes reach the selected row's own repository.
@Suite @MainActor struct Workspace134Tests {
    // MARK: Trace and Back

    @Test func openingAPrerequisiteOutsideTheFilterReturnsViaBackToTheSameSelectedRow() throws {
        let state = try workspace()
        let store = MemoryStore()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: store)
        navigation.open(project: "example/alpha")
        navigation.filter(.lane, "WORKSPACE")
        navigation.sort = WorkSort(.title)
        ProjectsView.selection(in: navigation).wrappedValue = "alpha/S-140"
        let place = navigation.place
        #expect(place.selection == "alpha/S-140" && place.filters == ["lane=WORKSPACE"])

        // The prerequisite sits in another lane: the filtered list does not show it.
        let list = ProjectsListModel(snapshot: state, project: navigation.project, query: navigation.query)
        #expect(list.shown.map(\.id) == ["alpha/S-141", "alpha/S-140"])
        let blocked = try trace("alpha/S-140", in: state)
        guard case .item(let prerequisite) = try #require(blocked.waits.first) else {
            Issue.record("expected a prerequisite, got \(blocked.waits)")
            return
        }
        #expect(prerequisite.id == "alpha/S-139" && !list.shown.contains { $0.id == prerequisite.id })

        // Following it opens its detail alone: the project, filters, sort and remembered row stay.
        navigation.trace(to: prerequisite.id)
        #expect(navigation.item == "alpha/S-139" && navigation.isTracing)
        #expect(try #require(ItemInspectorModel(snapshot: state, item: navigation.item)).lane == "LOOP")
        #expect(navigation.place == place && navigation.project == "example/alpha")
        #expect(store.hosts["Studio"]?.places["example/alpha"] == place, "a trace is never remembered as the place")

        // On to its own prerequisite, in another project: the open project still does not move.
        navigation.trace(to: "beta/B-26")
        #expect(navigation.item == "beta/B-26" && navigation.project == "example/alpha" && navigation.trail.count == 2)
        navigation.trace(to: "beta/B-26")
        #expect(navigation.trail.count == 2, "following the item already open adds no step")

        // Back retraces each step, then lands on exactly the row the trace left.
        navigation.back()
        #expect(navigation.item == "alpha/S-139" && navigation.isTracing)
        navigation.back()
        #expect(navigation.item == "alpha/S-140" && !navigation.isTracing)
        #expect(navigation.place == place && navigation.query.sort == WorkSort(.title))
        let after = ProjectsListModel(snapshot: state, project: navigation.project, query: navigation.query)
        #expect(after.shown == list.shown && after.pageIndex(of: navigation.item, size: 8) == 0)
        navigation.back()
        #expect(navigation.item == "alpha/S-140", "Back with nothing to return to does nothing")
    }

    @Test func choosingARowAProjectOrADestinationEndsTheTrace() throws {
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.show(Navigation.projects)
        ProjectsView.selection(in: navigation).wrappedValue = "alpha/S-140"
        navigation.trace(to: "alpha/S-139")
        // A click on another row selects it and leaves nothing to go back to.
        ProjectsView.selection(in: navigation).wrappedValue = "beta/S-20"
        #expect(!navigation.isTracing && navigation.place.selection == "beta/S-20")

        navigation.trace(to: "beta/S-21")
        navigation.open(project: "example/beta")
        #expect(!navigation.isTracing)

        ProjectsView.selection(in: navigation).wrappedValue = "beta/S-22"
        navigation.trace(to: "beta/S-21")
        navigation.show("accounts")
        #expect(!navigation.isTracing && navigation.view == "accounts")
        navigation.show(Navigation.projects)
        // S-169: Projects returns to the followed item with its trail, and its own row stays remembered.
        #expect(navigation.item == "beta/S-21" && navigation.isTracing && navigation.place.selection == "beta/S-22")
        navigation.back()
        #expect(navigation.item == "beta/S-22", "Back returns to Projects' own row, not the followed one")

        // Outside Projects nothing is followed.
        navigation.show("inbox")
        navigation.trace(to: "beta/S-21")
        #expect(!navigation.isTracing && navigation.item == nil)
    }

    @Test func waitsAndReverseUnlocksAreFollowedAcrossFilters() throws {
        let state = try workspace()
        let middle = try trace("alpha/S-139", in: state)
        #expect(middle.status == .waitingOnItem)
        #expect(middle.waits == [.item(TraceLink(
            id: "beta/B-26", number: "B-26", title: "The harbour chart drops soundings past the reef line",
            repository: "example/beta", status: .eligible))])
        #expect(middle.unblocks.map(\.id) == ["alpha/S-140"])
        #expect(middle.unblocks.first?.status == .waitingOnItem)

        // The ready end of the chain unblocks the middle, and only it: alpha's own B-26 is another row.
        let ready = try trace("beta/B-26", in: state)
        #expect(ready.waits.isEmpty && ready.nextStep == nil && ready.unblocks.map(\.id) == ["alpha/S-139"])
        #expect(try trace("alpha/B-26", in: state).unblocks.isEmpty)

        // The next step follows the chain to the row that can be worked, two hops away.
        let top = try trace("alpha/S-140", in: state)
        #expect(top.nextStep == .work(try #require(middle.waits.first.flatMap {
            if case .item(let link) = $0 { link } else { nil }
        })))
        #expect(middle.nextStep == top.nextStep)

        // Named with its project, since two projects show B-26.
        let english = try localisation("en")
        let projects = ProjectsListModel(snapshot: state).projects
        let step = try #require(top.nextStep)
        #expect(WorkspaceStrings.nextStep(step, among: projects, bundle: english) == "Work B-26 in beta first: it is ready")
        guard case .work(let link) = step else { return }
        let spoken = WorkspaceStrings.traceOpen(link, among: projects, bundle: english, boardBundle: try boardLocalisation("en"))
        #expect(spoken.hasPrefix("Open B-26 in beta, ") && !spoken.contains("%"), "\(spoken)")

        // A busy row at the end of the chain is waited for, not worked.
        var running = state
        running.journeys = ["beta/B-26": .notFollowed]
        let waiting = try trace("alpha/S-140", in: running)
        guard case .waitFor(let busy) = waiting.nextStep else {
            Issue.record("expected a wait, got \(String(describing: waiting.nextStep))")
            return
        }
        #expect(busy.id == "beta/B-26" && busy.status != .eligible)
    }

    @Test func cyclesAndMissingPrerequisitesEndSafely() throws {
        let state = try workspace()
        #expect(try trace("beta/S-20", in: state).nextStep == .cycle(["S-20", "S-21"]))
        #expect(try trace("beta/S-21", in: state).nextStep == .cycle(["S-21", "S-20"]))
        let english = try localisation("en")
        #expect(WorkspaceStrings.nextStep(.cycle(["S-20", "S-21"]), bundle: english)
                == "These items wait on each other: S-20 → S-21 → S-20")

        let missing = try trace("beta/S-22", in: state)
        #expect(missing.waits == [.missing("beta/S-404")] && missing.nextStep == .missing("beta/S-404"))
        #expect(WorkspaceStrings.wait(.missing("beta/S-404"), bundle: english) == "beta/S-404 is not in the queue")

        // A longer loop entered from outside it, a row waiting on itself, and a landed prerequisite.
        let queue = QueueState(items: [
            row("A", waits: ["B"]), row("B", waits: ["C"]), row("C", waits: ["D"]), row("D", waits: ["B"]),
            row("Self", waits: ["Self"]),
            row("Done"), row("After", waits: ["Done", "Gone"]),
        ], landings: [ItemLanding(item: "Done", state: .confirmed)])
        let built = CroisquesseinSnapshot(queue: queue)
        #expect(try trace("A", in: built).nextStep == .cycle(["B", "C", "D"]))
        let selfWait = try trace("Self", in: built)
        #expect(selfWait.waits.isEmpty && selfWait.nextStep == nil, "a row is never its own prerequisite")
        #expect(try trace("After", in: built).nextStep == .missing("Gone"), "a landed prerequisite holds nothing back")
        #expect(ItemTraceModel(snapshot: built, item: "Nowhere") == nil && ItemTraceModel(snapshot: built, item: nil) == nil)
    }

    // MARK: Rulings and accounts

    @Test func anOwedRulingOpensItsRequest() throws {
        let state = try workspace()
        let waiting = try trace("alpha/S-141", in: state)
        #expect(waiting.status == .waitingOnDecision)
        #expect(waiting.waits == [.ruling("D-12", request: "decision:example/alpha:D-12"), .ruling("D-13", request: nil)])
        #expect(waiting.nextStep == .answer(decision: "D-12", request: "decision:example/alpha:D-12"))
        let english = try localisation("en")
        #expect(WorkspaceStrings.wait(waiting.waits[0], bundle: english) == "Ruling D-12 is owed")
        #expect(WorkspaceStrings.wait(waiting.waits[1], bundle: english) == "D-13 has no open request")

        // A ruling owed in another repository is not this row's request.
        var elsewhere = state
        elsewhere.queue.decisions = [OwedDecision(id: "D-12", title: "t", repository: "example/beta")]
        #expect(WorkspaceStrings.nextStep(try #require(waiting.nextStep), bundle: english) == "Answer D-12 to free this item")
        let unasked = try #require(try trace("alpha/S-141", in: elsewhere).nextStep)
        #expect(unasked == .answer(decision: "D-12", request: nil))
        // B-42: with no request to open, the step says there is nothing to answer yet.
        #expect(WorkspaceStrings.nextStep(unasked, bundle: english) == "D-12 has no question to answer yet")

        // Opening it shows the Inbox entry; Projects keeps its row for the return.
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.show(Navigation.projects)
        ProjectsView.selection(in: navigation).wrappedValue = "alpha/S-141"
        navigation.open(request: "decision:example/alpha:D-12")
        #expect(navigation.view == "inbox" && navigation.item == "decision:example/alpha:D-12")
        navigation.show(Navigation.projects)
        #expect(navigation.item == "alpha/S-141")
    }

    @Test func aReadyItemWithNoAccountExplainsWhyAndLinksToAccounts() throws {
        let state = try workspace()
        let ready = try trace("beta/B-26", in: state)
        // Queue eligibility stays as the queue has it: ready, with work on offer.
        let inspector = try #require(ItemInspectorModel(snapshot: state, item: "beta/B-26"))
        #expect(ready.status == .eligible && inspector.canWork)
        #expect(ready.noAccount == [
            .init(provider: .claudeCode, reason: .paused),
            .init(provider: .codex, reason: .cooling(remaining: 7200)),
        ])
        let english = try localisation("en")
        let lines = try #require(ready.noAccount).map { WorkspaceStrings.accountBlock($0, bundle: english, locale: Locale(identifier: "en")) }
        #expect(lines == ["Claude Code is paused", "Codex is cooling for 2 hours"])
        #expect(WorkspaceStrings.text("workspace.accounts.open", bundle: english) == "Open Accounts")

        // A waiting row says what it waits for, never the accounts.
        #expect(try trace("alpha/S-140", in: state).noAccount == nil)

        // One account free: nothing to explain.
        var resumed = state
        resumed.accounts.accounts = [Account(provider: .claudeCode), Account(provider: .codex)]
        #expect(try trace("beta/B-26", in: resumed).noAccount == nil)

        // A failed setup check is a reason too; without a "now" the cooldown's length is unknown.
        var unset = state
        unset.now = nil
        unset.config.tools = unset.config.tools.map { tool in
            var tool = tool
            if tool.provider == .claudeCode { tool.status = .unconfigured }
            return tool
        }
        unset.accounts.accounts = [Account(provider: .claudeCode), Account(provider: .codex)]
        let blocks = try #require(try trace("beta/B-26", in: unset).noAccount)
        #expect(blocks == [.init(provider: .claudeCode, reason: .unconfigured), .init(provider: .codex, reason: .cooling(remaining: nil))])
        #expect(blocks.map { WorkspaceStrings.accountBlock($0, bundle: english) }
                == ["Claude Code needs a passing setup check", "Codex is cooling after a limit"])

        // The link opens Accounts, and Projects returns to the row.
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.show(Navigation.projects)
        ProjectsView.selection(in: navigation).wrappedValue = "beta/B-26"
        navigation.show("accounts")
        #expect(navigation.view == "accounts" && navigation.item == nil)
        navigation.show(Navigation.projects)
        #expect(navigation.item == "beta/B-26")
    }

    // MARK: Actions

    @Test func onlyValidParkUnparkAndNumericTierChangesReachTheSelectedRepository() async throws {
        let state = try workspace()
        let service = RecordingActions()

        // Parked by hand: only Unpark, and the other tiers.
        let parked = try trace("alpha/H-8", in: state).actions
        #expect(parked.parked && parked.available == [.unpark, .tier(2), .tier(3)])
        #expect(await parked.perform(.park, with: service) == nil)
        #expect(await parked.perform(.tier(1), with: service) == nil, "its own tier is no change")
        #expect(await parked.perform(.unpark, with: service) == "alpha/H-8 unparked")

        // Parked, then unparked: the latest wins, so Park is on offer.
        let unparked = try trace("alpha/B-26", in: state).actions
        #expect(!unparked.parked && unparked.available == [.park, .tier(2), .tier(3)])
        #expect(await unparked.perform(.unpark, with: service) == nil)

        // beta's B-26 shares the number: its changes name beta's row alone.
        let beta = try trace("beta/B-26", in: state).actions
        #expect(beta.repository == "example/beta" && beta.tier == 2)
        for tier in [0, 2, 4, -1] {
            #expect(await beta.perform(.tier(tier), with: service) == nil, "tier \(tier)")
        }
        #expect(await beta.perform(.tier(3), with: service) == "beta/B-26 tier 3")
        #expect(await beta.perform(.park, with: service) == "beta/B-26 parked")

        // Off after a failed read or without a service: nothing is offered and nothing is sent.
        let off = try trace("beta/B-26", in: state, writes: false).actions
        #expect(off.available.isEmpty && !off.enabled)
        #expect(await off.perform(.park, with: service) == nil)

        #expect(await service.sent == [.parked("alpha/H-8", false), .tier("beta/B-26", 3), .parked("beta/B-26", true)])

        // An untiered row may take every numeric tier.
        var untiered = row("U")
        untiered.tier = .untiered
        let any = ItemActionsModel(item: untiered, decisions: DecisionsState(), enabled: true)
        #expect(any.tiers == [1, 2, 3] && any.tier == nil)
    }

    @Test func dropAndContextShortcutsKeepVisibleEquivalents() throws {
        let state = try workspace()
        for id in state.queue.items.map(\.id) {
            let item = try #require(state.queue.items.first { $0.id == id })
            // The row's context menu is built from the same changes the inspector shows.
            let menu = ItemActionsModel(item: item, decisions: state.decisions, enabled: true)
            #expect(try trace(id, in: state).actions == menu, "\(id)")
            // A drag carries the queue key, which resolves to this repository's row.
            let dropped = try #require(ItemDrag.item(from: [ItemDrag.payload(id)], in: state.queue.items))
            #expect(dropped.id == id && dropped.repository == item.repository)
        }
        // Work this item, the drop's equivalent, stays the inspector's one primary action for a ready row.
        #expect(try #require(ItemInspectorModel(snapshot: state, item: "alpha/B-26")).canWork)
    }

    // MARK: Strings

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func visibleAndAccessibleLabelsCarryEveryLocale(_ locale: String) throws {
        let bundle = try localisation(locale)
        let board = try boardLocalisation(locale)
        let language = Locale(identifier: locale)
        let english = try localisation("en")
        for key in WorkspaceStrings.traceKeys {
            let text = WorkspaceStrings.text(key, bundle: bundle)
            #expect(text != key, "\(locale) \(key)")
            // Counts are checked through their forms below; French says "Actions" too.
            if locale != "en", !key.contains(".count."), key != "workspace.actions" {
                #expect(text != WorkspaceStrings.text(key, bundle: english), "\(locale) \(key) is translated")
            }
        }

        // Zero, singular and plural counts of waits and unlocks.
        for count in [WorkspaceStrings.waitCount, WorkspaceStrings.unblockCount] {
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

        // Every sentence with its values filled and no format left over.
        let state = try workspace()
        let projects = ProjectsListModel(snapshot: state).projects
        let link = TraceLink(id: "beta/B-26", number: "B-26", title: "t", repository: "example/beta", status: .eligible)
        var sentences = [
            WorkspaceStrings.traceOpen(link, among: projects, bundle: bundle, boardBundle: board),
            WorkspaceStrings.traceBack("S-140", bundle: bundle),
            WorkspaceStrings.wait(.missing("beta/S-404"), bundle: bundle),
            WorkspaceStrings.wait(.ruling("D-12", request: "r"), bundle: bundle),
            WorkspaceStrings.wait(.ruling("D-13", request: nil), bundle: bundle),
            WorkspaceStrings.action(.tier(3), bundle: bundle, locale: language),
        ]
        for step in [ItemTraceModel.NextStep.answer(decision: "D-12", request: nil), .work(link), .waitFor(link),
                     .missing("beta/S-404"), .cycle(["S-20", "S-21"])] {
            sentences.append(WorkspaceStrings.nextStep(step, among: projects, bundle: bundle, boardBundle: board))
        }
        for reason in [ItemTraceModel.AccountReason.paused, .cooling(remaining: 7200), .cooling(remaining: nil), .unconfigured] {
            sentences.append(WorkspaceStrings.accountBlock(.init(provider: .codex, reason: reason), bundle: bundle, locale: language))
        }
        for sentence in sentences {
            #expect(!sentence.contains("%") && !sentence.isEmpty, "\(locale): \(sentence)")
        }
        #expect(sentences[0].contains("B-26") && sentences[0].contains(BoardStatus.eligible.word(bundle: board)))
        #expect(sentences[1].contains("S-140") && sentences[2].contains("beta/S-404") && sentences[5].contains("3"))
        #expect(sentences.filter { $0.contains("Codex") }.count == 4)
        #expect(sentences.contains { $0.contains("S-20 → S-21 → S-20") })
        // B-42: an owed ruling and one with no request read differently in every language.
        let owed = WorkspaceStrings.nextStep(.answer(decision: "D-12", request: "r"), bundle: bundle)
        let unasked = WorkspaceStrings.nextStep(.answer(decision: "D-12", request: nil), bundle: bundle)
        #expect(owed != unasked && unasked.contains("D-12") && !unasked.contains("%"), "\(locale): \(unasked)")
    }

    // MARK: Captures

    @Test func theWorkspaceCapturesDrawEachStateInBothAppearances() throws {
        let state = try workspace()
        let views = ["workspace-134", "workspace-134-traced", "workspace-134-ruling", "workspace-134-ready",
                     "workspace-134-parked", "workspace-134-cycle", "workspace-134-missing"]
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
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-134-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        for appearance in ["light", "dark"] {
            let result = Capture.run(arguments: [
                "--view", "workspace-134-traced", "--state", workspaceState.path, "--appearance", appearance,
                "--out", out.path, "--size", "1180x1100",
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("workspace-134-traced-\(appearance).png").path))
        }
    }
}
