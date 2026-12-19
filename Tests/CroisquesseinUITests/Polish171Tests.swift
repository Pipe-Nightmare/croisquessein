import AppKit
@testable import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let alpha = "example/alpha"
private let beta = "example/beta"
/// Alpha's B-26: an urgent defect, first in the queue, with no urgent defect prompt set.
private let defect = "alpha/B-26"
/// Alpha's S-139: a slice, whose prompt is set.
private let slice = "alpha/S-139"
private let fixtureBin = Repository.fixture("bin").standardizedFileURL

/// workspace-139.json with the setup read: a slice prompt and no other, both checkouts set, the
/// urgent defect B-26 first in the queue, and the chooser naming Codex, whose usage was read.
private func polish() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-171.json")))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func quote(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
}

/// The same snapshot with an urgent defect prompt set as well.
private func withDefectPrompt(_ state: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
    var state = state
    state.config.setup?.prompts[.urgentDefect] = "Fix {id}: {title}."
    return state
}

/// Claude Code stays paused; Codex cools after a five-hour limit until 11:30, an hour and a half on.
private func codexCooling(_ state: CroisquesseinSnapshot) throws -> CroisquesseinSnapshot {
    var state = state
    let now = try #require(state.now)
    let until = now.addingTimeInterval(5400)
    let index = try #require(state.ledger.accounts.firstIndex { $0.provider == .codex })
    state.ledger.accounts[index].cooldown = Cooldown(window: .fiveHour, since: now.addingTimeInterval(-1800),
                                                     until: until, basis: .stated)
    state.ledger.accounts[index].eligibility = .cooling(until: until)
    state.ledger.accounts[index].nextReset = until
    return state
}

@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// The window's navigation on Projects with `item` selected, as a click on its row leaves it.
@MainActor private func opened(_ item: String) -> Navigation {
    let navigation = Navigation()
    navigation.attach(host: "Studio", store: MemoryStore())
    navigation.show(Navigation.projects)
    ProjectsView.selection(in: navigation).wrappedValue = item
    return navigation
}

/// Board actions that count every review asked for and start nothing.
private final class CountingActions: BoardActions, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var reviews: Int { lock.withLock { count } }
    func dispatch(_ id: String) async -> DropOutcome { .failed("not in this test") }
    func setTier(_ id: String, to tier: Int) async -> String { "" }
    func setParked(_ id: String, _ parked: Bool) async -> String { "" }
    func review(_ id: String, repository: String, account: Provider?) async -> ReviewOutcome {
        lock.withLock { count += 1 }
        return .failed("not in this test")
    }
}

/// Projects in a real AppKit window of `size`, laid out until it settles; `redraw` lays it out again.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView
    init(_ view: some View, size: CGSize, capture: Bool = false, actions: (any BoardActions)? = nil) {
        let host = NSHostingView(rootView: AnyView(view.environment(\.layoutProbe, probe)
            .environment(\.boardActions, actions)
            .environment(\.drawsForCapture, capture).frame(width: size.width, height: size.height)))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        self.host = host
        redraw()
    }
    func redraw() {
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

/// The content of a 900 by 450 window beside the sidebar, and of a 1920 by 1080 one.
private let small = CGSize(width: 727, height: 398)
private let large = CGSize(width: 1747, height: 1028)

/// The service in process over a queue file, both fake CLIs and one checkout serving both
/// projects, with a slice prompt and no urgent defect prompt: WORKSPACE.md's isolated harness.
private struct StartBench {
    let repo: TempRepo
    let store: Store
    let service: RunService
    let client: ServiceClient
    var runs: URL { repo.folder.appendingPathComponent("store/Runs") }

    static func make() async throws -> StartBench {
        let repo = try await TempRepo.make()
        let home = repo.folder.appendingPathComponent("home")
        let bin = repo.folder.appendingPathComponent("bin")
        let folder = repo.folder.appendingPathComponent("store")
        let store = try Store(folder: folder)
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1_800_000_000))
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for provider in Provider.allCases {
            let executable = provider.executableName
            let wrapper = bin.appendingPathComponent(executable)
            try Data("#!/bin/sh\nexec \(quote(fixtureBin.appendingPathComponent(executable).path)) \"$@\"\n".utf8)
                .write(to: wrapper)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
            let value = CanaryValue("cq-fixture")
            try await store.recordCanaryRender(value, for: provider, at: clock.now - 600)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: clock.now - 300, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
        }
        func row(_ id: String, _ number: String, itemClass: Int, repository: String = alpha) -> [String: Any] {
            ["id": id, "displayID": number, "title": "Row \(number)", "repository": repository, "class": itemClass,
             "version": "v1.4.0", "lane": "WORKSPACE", "tier": 2, "landing": "origin/master",
             "brief": "docs/\(number).md", "skill": "do-slice"]
        }
        let queueFile = repo.folder.appendingPathComponent("queue.json")
        let queue: [String: Any] = ["format": 1, "currentVersion": "v1.4.0", "items": [
            row("alpha.B-26", "B-26", itemClass: 1), row("alpha.S-139", "S-139", itemClass: 2),
        ]]
        try JSONSerialization.data(withJSONObject: queue, options: [.sortedKeys]).write(to: queueFile)
        let service = RunService(folder: folder, clock: clock, home: home, checkoutGit: repo.git)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        let command = quote(fixtureBin.appendingPathComponent("queue").path) + " " + quote(queueFile.path)
        _ = try await client.send(.setCLISearchPath(CLISearchPath(folders: [bin.path])))
        _ = try await client.send(.setWorktreeSettings(WorktreeSettings(root: repo.worktreeRoot.path)))
        _ = try await client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: command)))
        _ = try await client.send(.setCheckout(repository: alpha, folder: repo.clone.path))
        _ = try await client.send(.setPromptSettings(PromptSettings(templates: [.slice: "Work on {id}: {title}."])))
        await service.start()
        await service.liveState().settled()
        return StartBench(repo: repo, store: store, service: service, client: client)
    }

    func review(_ item: String) async throws -> DispatchPreview {
        let answer = try await client.work(.review(item: item, repository: alpha, account: nil))
        guard case .reviewed(let preview) = answer else {
            Issue.record("Expected a review of \(item), got \(answer)")
            throw CancellationError()
        }
        return preview
    }

    func confirm(_ preview: DispatchPreview) async throws -> WorkAnswer {
        try await client.work(.confirm(item: preview.target.item, repository: preview.target.repository,
                                       account: preview.choice.account, review: preview.review))
    }

    /// The snapshot the window reads, with its setup.
    func snapshot() async throws -> CroisquesseinSnapshot { try await client.snapshot() }

    /// Nothing a start leaves behind: no lease, decision, worktree or run folder.
    func expectNothingClaimed(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        #expect(try await store.decisions().isEmpty, sourceLocation: sourceLocation)
        #expect(try await store.worktrees().isEmpty, sourceLocation: sourceLocation)
        #expect(try await store.liveLeases().isEmpty, sourceLocation: sourceLocation)
        #expect(!FileManager.default.fileExists(atPath: runs.path), sourceLocation: sourceLocation)
    }
}

/// S-171: a ready item names what stops its start before any review, with the remedy beside it
/// that opens the exact setting and returns to the item. Eligibility stays apart from capacity,
/// which is only claimed once known; a blocked review keeps Start off and its account conditional,
/// and the confirmation checks the start again. All of it from the snapshot, with no review per row.
@Suite(.serialized) @MainActor struct Polish171Tests {
    // MARK: Done when

    @Test func aMissingPromptLeadsFromTheItemToThatExactFieldAndBack() throws {
        let state = try polish()
        let english = try localisation("en")
        let trace = try #require(ItemTraceModel(snapshot: state, item: defect))
        let start = try #require(trace.start)
        #expect(start.blockers == [.setup(.noPrompt(.urgentDefect))])
        #expect(start.unknowns.isEmpty && start.isBlocked)
        let blocker = try #require(start.blockers.first)
        let words = PolishProjectsStrings.blocker(blocker, now: state.now, bundle: english)
        #expect(words.reason == "Needs an urgent defect prompt")
        #expect(words.action == "Set up prompt" && words.remedy == nil)
        #expect(words.spokenAction == "Set up prompt: Needs an urgent defect prompt")
        // The remedy opens that class's own field, which Configuration lists under its id.
        #expect(blocker.route == .prompt(.urgentDefect))
        let fields = ConfigSetupModel(config: state.config).projectGroups(bundle: english).flatMap(\.fields)
        #expect(fields.contains { $0.id == blocker.route.item })

        // Followed from the item and back: Projects reopens on the same item.
        let navigation = opened(defect)
        #expect(navigation.view == Navigation.projects && navigation.item == defect)
        navigation.follow(blocker.route, link: "start.remedy")
        #expect(navigation.view == Navigation.configuration && navigation.item == "prompt.urgentDefect")
        #expect(navigation.routeReturn?.caller.view == Navigation.projects)
        #expect(navigation.routeReturn?.caller.item == defect)
        #expect(navigation.returnFromRoute()?.view == Navigation.projects)
        #expect(navigation.view == Navigation.projects && navigation.item == defect)
        #expect(navigation.routeReturn == nil)

        // A valid template removes that reason, and nothing else stands in for it.
        let fixed = try #require(ItemTraceModel(snapshot: withDefectPrompt(state), item: defect)?.start)
        #expect(fixed.blockers.isEmpty && fixed.unknowns.isEmpty && !fixed.isBlocked)
        // The slice, whose prompt is set, was never blocked.
        #expect(ItemTraceModel(snapshot: state, item: slice)?.start?.blockers.isEmpty == true)
        // A checkout that is not set is the other missing setting, routed to its own field.
        var noCheckout = state
        noCheckout.config.setup?.checkouts = [Checkout(repository: beta, folder: "~/Projects/beta")]
        let checkout = try #require(ItemTraceModel(snapshot: noCheckout, item: slice)?.start?.blockers.first)
        #expect(checkout == .setup(.noCheckout(repository: alpha)) && checkout.route == .checkout(alpha))
        #expect(PolishProjectsStrings.blocker(checkout, now: nil, bundle: english).reason
                == "Needs a checkout of example/alpha")

        // Drawn at both sizes: the blocker and its remedy above the details, review secondary.
        for size in [small, large] {
            let window = Shown(ProjectsView(snapshot: state).environment(\.navigation, opened(defect)), size: size)
            defer { window.close() }
            let callout = try #require(window.frame("inspector.start"), "\(window.names)")
            let remedy = try #require(window.frame("inspector.start.prompt.urgentDefect.remedy"), "\(window.names)")
            let title = try #require(window.frame("inspector.title"))
            #expect(callout.contains(remedy) && title.maxY <= callout.minY, "\(title) \(callout) \(remedy)")
            #expect(remedy.width > 0 && remedy.height >= 20)
            let valid = Shown(ProjectsView(snapshot: withDefectPrompt(state)).environment(\.navigation, opened(defect)),
                              size: size)
            defer { valid.close() }
            #expect(valid.frame("inspector.start") == nil && valid.frame("inspector.work") != nil, "\(valid.names)")
        }
    }

    @Test func theReviewNamesTheSamePromptAndAValidTemplateMakesItReady() async throws {
        let bench = try await StartBench.make()
        let english = try localisation("en")
        // The window's own snapshot carries the setup the item reads.
        let window = try await bench.snapshot()
        let item = try #require(window.queue.items.first { $0.id == "alpha.B-26" })
        #expect(StartBlocker.setup(for: item, in: window.config.setup) == [.noPrompt(.urgentDefect)])

        let blocked = try await bench.review("alpha.B-26")
        #expect(blocked.blockers == [.noPrompt(.urgentDefect)])
        #expect(blocked.refusals == [StartBlocker.noPrompt(.urgentDefect).refusal])
        let model = DispatchReviewModel(preview: blocked, projects: [alpha], bundle: english)
        #expect(model.reasonLines.map(\.text) == ["Needs an urgent defect prompt"])
        #expect(model.reasonLines.first?.action == "Set up prompt")
        #expect(model.reasonLines.first?.blocker?.route == .prompt(.urgentDefect))

        _ = try await bench.client.send(.setPromptSettings(PromptSettings(
            templates: [.slice: "Work on {id}: {title}.", .urgentDefect: "Fix {id}: {title}."])))
        let ready = try await bench.review("alpha.B-26")
        #expect(ready.ready && ready.refusals.isEmpty && ready.blockers.isEmpty)
        let fixed = try #require(try await bench.snapshot().queue.items.first { $0.id == "alpha.B-26" })
        #expect(StartBlocker.setup(for: fixed, in: try await bench.snapshot().config.setup) == [])
        try await bench.expectNothingClaimed()
        await bench.service.stop()
    }

    // MARK: Eligible and startable

    @Test func eligibleAndStartableStayApartAndUnknownCapacityShowsOnlyEligibleAndNext() throws {
        let state = try polish()
        let english = try localisation("en")
        let model = OverviewModel(snapshot: state, status: nil)
        // Four rows are eligible; two of them are urgent defects with no prompt.
        #expect(model.ready == 4)
        #expect(model.capacity == .verified(startable: 2, account: .codex))
        #expect(model.next?.id == defect)
        #expect(PolishProjectsStrings.eligible(model.ready, bundle: english) == "4 eligible in the queue")
        #expect(PolishProjectsStrings.startable(2, on: .codex, bundle: english) == "2 can start on Codex now")
        #expect(PolishProjectsStrings.next("B-26 in alpha", bundle: english) == "Next in queue: B-26 in alpha")
        #expect(OverviewModel(snapshot: withDefectPrompt(state), status: nil).capacity
                == .verified(startable: 4, account: .codex))

        // Capacity unknown: no setup, no chooser's account, or no usage read. Eligible and Next stay.
        var noSetup = state
        noSetup.config.setup = nil
        var noBest = state
        noBest.ledger.bestAccount = nil
        var unread = state
        unread.ledger.accounts.removeAll { $0.provider == .codex }
        for unknown in [noSetup, noBest, unread] {
            let overview = OverviewModel(snapshot: unknown, status: nil)
            #expect(overview.capacity == .unknown)
            #expect(overview.ready == 4 && overview.next?.id == defect)
        }
        // The item says unknown, never startable or blocked, for what the snapshot does not know.
        #expect(ItemTraceModel(snapshot: noSetup, item: defect)?.start?.unknowns == [.setup])
        #expect(ItemTraceModel(snapshot: noSetup, item: defect)?.start?.isBlocked == false)
        #expect(ItemTraceModel(snapshot: unread, item: slice)?.start?.unknowns == [.capacity])
    }

    @Test func failedSetupPauseAndTimedWaitNameTheRemedyOrResetFirst() throws {
        let english = try localisation("en")
        let utc = try #require(TimeZone(identifier: "UTC"))
        // Claude Code paused; Codex's setup check failed.
        var failed = try polish()
        let tool = try #require(failed.config.tools.firstIndex { $0.provider == .codex })
        failed.config.tools[tool].status = .unconfigured
        let overview = OverviewModel(snapshot: failed, status: nil)
        guard case .blocked(let blockers) = overview.capacity else {
            Issue.record("Expected every account blocked, got \(overview.capacity)")
            return
        }
        #expect(blockers.map(\.id) == ["account.claude-code", "account.codex"])
        let paused = PolishProjectsStrings.blocker(blockers[0], now: failed.now, bundle: english)
        #expect(paused.reason == "Claude Code is paused" && paused.remedy == "Press Resume to give it new work")
        #expect(paused.action == "Open Claude Code")
        #expect(blockers[0].route == SettingRoute(view: "accounts", item: "account.claude-code"))
        let setup = PolishProjectsStrings.blocker(blockers[1], now: failed.now, bundle: english)
        #expect(setup.remedy == "Open setup check and run it" && setup.action == "Check Codex setup")
        #expect(blockers[1].route == .configuration("codex"))
        // The item names the same reasons and remedies, after nothing else (its prompt is set).
        #expect(ItemTraceModel(snapshot: failed, item: slice)?.start?.blockers == blockers)

        // A timed wait: the reset, then how long, beside the reason.
        let cooling = try codexCooling(try polish())
        guard case .blocked(let timed) = OverviewModel(snapshot: cooling, status: nil).capacity else {
            Issue.record("Expected a timed wait")
            return
        }
        let wait = PolishProjectsStrings.blocker(timed[1], now: cooling.now, bundle: english, timeZone: utc)
        #expect(wait.reason.hasPrefix("Codex is cooling for"), "\(wait.reason)")
        #expect(wait.remedy?.hasPrefix("Back at 11:00") == true, "\(wait.remedy ?? "nil")")

        // Following one opens that account with Back to Overview.
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.show(Navigation.overview)
        OverviewModel.open(.follow(blockers[0].route), in: navigation)
        #expect(navigation.view == "accounts" && navigation.item == "account.claude-code")
        navigation.returnFromRoute()
        #expect(navigation.view == Navigation.overview)
    }

    // MARK: Review

    @Test func whenBlockedTheReviewIsSecondaryAssignmentConditionalAndStartOff() async throws {
        let state = try polish()
        let english = try localisation("en")
        let inspector = try #require(ItemInspectorModel(snapshot: state, item: defect))
        let blocked = ItemInspector(model: inspector, trace: ItemTraceModel(snapshot: state, item: defect))
        #expect(blocked.reviewIsSecondary)
        let clear = ItemInspector(model: inspector, trace: ItemTraceModel(snapshot: withDefectPrompt(state), item: defect))
        #expect(!clear.reviewIsSecondary)

        let bench = try await StartBench.make()
        let review = try await bench.review("alpha.B-26")
        let model = DispatchReviewModel(preview: review, projects: [alpha], bundle: english)
        #expect(!model.canStart && review.account == .codex)
        #expect(model.readiness == "Not ready to start")
        let chosen = try #require(model.accounts.first { $0.chosen })
        #expect(chosen.detail == "Would take it once nothing refuses the start")
        // Drawn, the refusal's remedy sits beside it and Start stays off.
        var followed: [SettingRoute] = []
        let sheet = Shown(DispatchReviewView(model: model, follow: { followed.append($0) }),
                          size: CGSize(width: 440, height: 700))
        defer { sheet.close() }
        let remedy = try #require(sheet.frame("review.remedy.prompt.urgentDefect"), "\(sheet.names)")
        #expect(remedy.width > 0 && remedy.maxX <= 440)
        #expect(followed.isEmpty)
        // A ready review keeps its plain words.
        let ready = DispatchReviewModel(preview: try await bench.review("alpha.S-139"), projects: [alpha], bundle: english)
        #expect(ready.canStart && ready.accounts.first { $0.chosen }?.detail == "Takes this item")

        // Confirm checks the start again: the prompt removed after a ready review starts nothing.
        let reviewed = try await bench.review("alpha.S-139")
        _ = try await bench.client.send(.setPromptSettings(PromptSettings(templates: [:])))
        #expect(try await bench.confirm(reviewed) == .refused([StartRefusal.changedSinceReview.description]))
        // A blocked review confirmed anyway starts nothing either.
        let anyway = try await bench.confirm(review)
        if case .started = anyway { Issue.record("A blocked review started: \(anyway)") }
        try await bench.expectNothingClaimed()
        await bench.service.stop()
    }

    @Test func twoRowsAcrossRedrawsAskForNoReview() throws {
        let state = try polish()
        let actions = CountingActions()
        let navigation = opened(defect)
        let window = Shown(ProjectsView(snapshot: state).environment(\.navigation, navigation), size: large,
                           actions: actions)
        defer { window.close() }
        for item in [slice, defect, slice, defect] {
            ProjectsView.selection(in: navigation).wrappedValue = item
            window.redraw()
            #expect(window.frame("inspector.work") != nil, "\(window.names)")
        }
        // Both rows' blockers came from the snapshot: no review was read for either.
        #expect(window.frame("inspector.start") != nil)
        #expect(actions.reviews == 0)
    }

    // MARK: Words

    @Test func everyLabelIsInFiveLanguagesWithZeroOneAndManyCounts() throws {
        let table = Repository.url("Sources/CroisquesseinUI/Resources/PolishProjects.xcstrings")
        #expect(try missingValues(in: table).isEmpty)
        let state = try polish()
        let failed = try codexCooling(state)
        guard case .blocked(let accounts) = OverviewModel(snapshot: failed, status: nil).capacity else {
            Issue.record("Expected every account blocked")
            return
        }
        let blockers: [StartCheck.Blocker] = QueueItem.ItemClass.allCases.map { .setup(.noPrompt($0)) }
            + [.setup(.noCheckout(repository: alpha))] + accounts
        for locale in ["en", "es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            let words = Locale(identifier: locale)
            for key in PolishProjectsStrings.startKeys {
                #expect(PolishProjectsStrings.text(key, bundle: bundle) != key, "\(locale) \(key)")
            }
            let shown = blockers.map { PolishProjectsStrings.blocker($0, now: failed.now, bundle: bundle, locale: words) }
            #expect(Set(shown.map(\.reason)).count == blockers.count, "\(locale) \(shown.map(\.reason))")
            for line in shown {
                let all = [line.reason, line.action, line.spokenAction] + (line.remedy.map { [$0] } ?? [])
                #expect(!all.joined().contains("%") && !all.joined().contains("projects."), "\(locale) \(all)")
                #expect(line.spokenAction.contains(line.action) && line.spokenAction.contains(line.reason))
            }
            #expect(shown[QueueItem.ItemClass.allCases.count].reason.contains(alpha))
            #expect(shown.last?.action.contains("Codex") == true)
            for unknown in [StartCheck.Unknown.setup, .capacity] {
                #expect(!PolishProjectsStrings.unknown(unknown, bundle: bundle).isEmpty)
            }
            let eligible = [0, 1, 3].map { PolishProjectsStrings.eligible($0, bundle: bundle, locale: words) }
            #expect(Set(eligible).count == 3 && eligible[2].contains("3") && !eligible.joined().contains("%"),
                    "\(locale) \(eligible)")
            #expect(!eligible[0].contains("0"), "\(locale) \(eligible[0])")
            let startable = [0, 1, 3].map { PolishProjectsStrings.startable($0, on: .codex, bundle: bundle, locale: words) }
            #expect(Set(startable).count == 3 && startable.allSatisfy { $0.contains("Codex") }
                    && startable[2].contains("3") && !startable.joined().contains("%"), "\(locale) \(startable)")
            let next = PolishProjectsStrings.next("B-26", bundle: bundle)
            #expect(next.contains("B-26") && !next.contains("%"), "\(locale) \(next)")
            let conditional = PolishProjectsStrings.text("projects.review.account.conditional", bundle: bundle)
            #expect(conditional != WorkspaceStrings.text("workspace.review.account.chosen", bundle: bundle))
        }
    }

    // MARK: Capture

    @Test func thePolishCaptureDrawsTheBlockerAboveTheDetails() throws {
        let entry = try #require(ViewCatalog.entry(named: "polish-171"))
        for size in [small, large] {
            let window = Shown(entry.makeView(try polish()), size: size, capture: true)
            defer { window.close() }
            let callout = try #require(window.frame("inspector.start"), "\(window.names)")
            let title = try #require(window.frame("inspector.title"))
            #expect(title.maxY <= callout.minY)
            #expect(window.frame("inspector.start.prompt.urgentDefect.remedy") != nil)
        }
    }
}
