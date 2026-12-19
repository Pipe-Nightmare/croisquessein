import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let alpha = "example/alpha"
private let beta = "example/beta"
private let state178 = Repository.fixture("state/polish-178.json")
/// Workspace-137 with S-123's later landing: held on attempt 1, landed on attempt 2.
private func held() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: state178))
}
private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/workspace-137.json")))
}
private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}
/// The fixture's attempt `number`'s execution and selection key.
private func execution(_ number: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", number) }
private func key(_ number: Int) -> String { Navigation.resultKey(execution(number)) }
private let utc = TimeZone(identifier: "UTC")!
private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

/// An attempt at `item` for the suite's own variants of workspace-137.
private func attempt(
    _ number: Int, item: String, repository: String?, attempt: Int, at minute: Int, reported: Outcome?
) -> ItemResult {
    let start = Date(timeIntervalSince1970: 1_797_552_000 + Double(minute) * 60)
    return ItemResult(execution: execution(number), repository: repository, item: item, run: "run-\(number)",
                      attempt: attempt, startedAt: start, endedAt: start.addingTimeInterval(300), exit: "completed",
                      reported: reported, evidence: "\(item)/run-\(number)/session.jsonl")
}

/// Workspace memory kept in the test.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// Projects for `navigation` in a real AppKit window of `size`, laid out until it settles.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView
    init(_ state: CroisquesseinSnapshot, _ navigation: Navigation, size: CGSize) {
        let view = ProjectsView(snapshot: state).environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe)
        let host = NSHostingView(rootView: AnyView(view))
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
    /// The result lines drawn now, top to bottom.
    var lines: [String] {
        probe.drawn.filter { probe.frames["result.\($0)"] != nil && $0.hasPrefix("result:") }
            .sorted { (probe.frames["result.\($0)"]?.minY ?? 0) < (probe.frames["result.\($1)"]?.minY ?? 0) }
    }
    func frame(_ key: String) -> CGRect? { probe.frames["result.\(key)"] }
}

/// S-178: Results shows one row per project item, keyed by its repository and queue key, with its
/// last known title, latest outcome, local end time and attempt count. The row opens the newest
/// attempt; its earlier attempts open under it, each the exact execution a link names, and an
/// attempt the store no longer holds stays unavailable rather than becoming the newest.
@Suite @MainActor struct Polish178Tests {
    // MARK: Groups

    @Test func twoAttemptsAtOneItemGroupApartFromTheSameKeyInAnotherProject() throws {
        var state = try workspace()
        // Beta's queue holds its own S-7; alpha's S-7 has left the queue after two attempts.
        var queued = try #require(state.queue.items.first { $0.id == "beta/B-26" })
        queued.id = "S-7"
        queued.displayID = nil
        queued.title = "Beta's own S-7"
        state.queue.items.append(queued)
        state.results?.results += [
            attempt(101, item: "S-7", repository: alpha, attempt: 1, at: 0, reported: .failed),
            attempt(102, item: "S-7", repository: beta, attempt: 1, at: 5, reported: .queued),
            attempt(103, item: "S-7", repository: alpha, attempt: 2, at: 10, reported: .landed),
            // Recorded without a repository: alpha's history and beta's queue both hold an S-7, so
            // neither title is safe; only beta holds B-26.
            attempt(104, item: "S-7", repository: nil, attempt: 1, at: 15, reported: .held),
            attempt(105, item: "beta/B-26", repository: nil, attempt: 1, at: 20, reported: .built),
        ]
        let model = ProjectResultsModel(snapshot: state)
        #expect(model.rows.count == 19 && model.groups.count == 17)
        #expect(model.groups.reduce(0) { $0 + $1.count } == model.rows.count)
        let s7 = model.groups.filter { $0.item == "S-7" }
        #expect(s7.count == 3 && Set(s7.map(\.id)).count == 3)
        let alphaS7 = try #require(model.group(holding: key(101)))
        #expect(alphaS7.repository == alpha && alphaS7.attempts.map(\.id) == [key(103), key(101)])
        #expect(alphaS7.latest.result.state == .outcome(.landed) && alphaS7.count == 2)
        // Another project's row never lends its title; the fallback names the item.
        #expect(alphaS7.title == nil && alphaS7.number == "S-7")
        let betaS7 = try #require(model.group(holding: key(102)))
        #expect(betaS7.count == 1 && betaS7.title == "Beta's own S-7")
        #expect(model.group(holding: key(104))?.title == nil)
        #expect(model.group(holding: key(105))?.title == "A chart legend overlaps the tide table on narrow windows")
        #expect(model.group(holding: key(105))?.number == "B-26")
        // Groups keep the newest attempt's order, and the detail model takes the same title rule.
        #expect(model.groups.first?.id == model.group(holding: key(105))?.id)
        #expect(ResultDetailModel(snapshot: state, selection: key(101))?.title == nil)
        #expect(ResultDetailModel(snapshot: state, selection: key(102))?.title == "Beta's own S-7")
        // One project narrows to its own S-7; a search keeps whole groups.
        let alphaOnly = ProjectResultsModel(snapshot: state, project: alpha)
        #expect(alphaOnly.groups.filter { $0.item == "S-7" }.map(\.count) == [2])
        let searched = ProjectResultsModel(snapshot: state, project: alpha, search: "s-120")
        #expect(searched.groups.map(\.count) == [2] && searched.groups[0].attempts.map(\.id) == [key(2), key(1)])
        #expect(ProjectResultsModel(snapshot: state, search: "nothing like it").groups.isEmpty)
        // History that cannot be read has no groups.
        var closed = state
        closed.results = nil
        #expect(ProjectResultsModel(snapshot: closed).groups.isEmpty)
    }

    @Test func aRowNamesTitleOutcomeLocalTimeAndCountOrFallsBackToProjectItemOutcomeAndAttempt() throws {
        let state = try held()
        let english = try localisation("en")
        let locale = Locale(identifier: "en_GB")
        let model = ProjectResultsModel(snapshot: state)
        let s123 = try #require(model.group(holding: key(5)))
        #expect(model.groups.first?.id == s123.id && s123.count == 2 && s123.latest.id == key(15))
        let fallback = PolishFollowupStrings.groupRow(s123, project: "alpha", bundle: english, locale: locale,
                                                      timeZone: utc)
        let at = ResultTime.local(s123.latest.result.endedAt, locale: locale, timeZone: utc)
        #expect(at.contains("17 Dec 2026") && at.contains("9:25"), "\(at)")
        #expect(fallback == "alpha/S-123, alpha. Latest: attempt 2, Landed, ended \(at). 2 attempts", "\(fallback)")
        let titled = try #require(model.group(holding: key(7)))
        let spoken = PolishFollowupStrings.groupRow(titled, project: nil, bundle: english, locale: locale, timeZone: tokyo)
        let blockedAt = ResultTime.local(titled.latest.result.endedAt, locale: locale, timeZone: tokyo)
        #expect(blockedAt.contains("18:02"), "\(blockedAt)")
        #expect(spoken == "S-140, Keep a run inside its selected work. Latest: attempt 1, Blocked, ended \(blockedAt). 1 attempt",
                "\(spoken)")
        // Local time follows the reader's zone; the raw UTC time stays in the evidence.
        let landed = s123.latest.result
        #expect(ResultTime.local(landed.endedAt, locale: locale, timeZone: tokyo).contains("18:25"))
        #expect(PolishFollowupStrings.ended(landed, bundle: english, locale: locale, timeZone: utc)
                == "Attempt 2 · ended \(at)")
        #expect(PolishFollowupStrings.started(landed, bundle: english) == "Started 2026-12-17 09:16:00Z")
        #expect(PolishFollowupStrings.execution(landed, bundle: english) == "Execution \(execution(15))")
        #expect(PolishFollowupStrings.totals(items: model.groups.count, attempts: model.rows.count, bundle: english,
                                             locale: locale) == "13 items · 15 attempts")
    }

    // MARK: Exact attempts

    @Test func failedThenLandedExpandsAndTheEarlierAttemptOpensDirectly() throws {
        let state = try workspace()
        let model = ProjectResultsModel(snapshot: state)
        let s120 = try #require(model.group(holding: key(2)))
        #expect(s120.attempts.map(\.result.state) == [.outcome(.landed), .outcome(.failed)])
        // Closed, the item's one row opens the landing; opened, the failure sits under it.
        let closed = model.lines(expanded: [], selection: key(2)).filter { $0.group.id == s120.id }
        #expect(closed.map(\.id) == [key(2)] && closed[0].kind == .item && !closed[0].expanded)
        let opened = model.lines(expanded: [s120.id], selection: nil).filter { $0.group.id == s120.id }
        #expect(opened.map(\.id) == [key(2), key(1)] && opened.map(\.kind) == [.item, .attempt] && opened[0].expanded)
        // A one-attempt item never opens.
        let single = try #require(model.group(holding: key(7)))
        #expect(!model.isExpanded(single, expanded: [single.id], selection: key(7)))
        #expect(model.lines(expanded: [], selection: nil).count == model.groups.count)
        // The earlier attempt opens directly, from the list or a link, its group opened round it.
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.open(result: execution(1), project: alpha)
        #expect(navigation.item == key(1) && navigation.view == Navigation.projects)
        let linked = model.lines(expanded: [], selection: navigation.item)
        #expect(linked.filter { $0.group.id == s120.id }.map(\.id) == [key(2), key(1)])
        let detail = try #require(ResultDetailModel(snapshot: state, selection: navigation.item))
        #expect(detail.result?.execution == execution(1) && detail.state == .outcome(.failed))
        #expect(detail.otherAttempts.map(\.execution) == [execution(2)])
        // Closing the group moves the hidden attempt's selection to the item's row, as an outline does.
        #expect(model.selection(collapsing: s120, from: key(1)) == key(2))
        #expect(model.selection(collapsing: s120, from: key(7)) == key(7))
        // Switching to the landing replaces every action: no stale primary from the failure.
        let landing = try #require(ResultDetailModel(snapshot: state, selection: key(2)))
        #expect(detail.primary == .history && landing.primary == .history)
        #expect(detail.actor == .you && landing.actor == .nobody)
    }

    @Test func aMissingAttemptStaysUnavailableInsteadOfOpeningTheLatest() throws {
        let state = try workspace()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        let gone = "00000000-0000-4000-8000-000000000999"
        navigation.open(result: gone, project: alpha)
        #expect(navigation.item == Navigation.resultKey(gone) && navigation.opened == navigation.item)
        let detail = try #require(ResultDetailModel(snapshot: state, selection: navigation.item))
        #expect(detail.result == nil && detail.item == nil && detail.attempts.isEmpty && detail.primary == nil)
        #expect(detail.actor == nil)
        // The list opens nothing in its place, and Projects shows the gone attempt, labelled.
        let model = ProjectResultsModel(snapshot: state, project: alpha)
        #expect(model.group(holding: navigation.item) == nil)
        #expect(model.lines(expanded: [], selection: navigation.item).allSatisfy { !$0.expanded })
        let list = ProjectsListModel(snapshot: state, project: alpha, query: navigation.query)
        let place = ProjectPlace(selection: navigation.item, results: true)
        let inspection = ProjectsInspection(snapshot: state, list: list, place: place, selection: navigation.item,
                                            opened: navigation.opened)
        #expect(inspection == .result(Navigation.resultKey(gone), linked: true))
    }

    // MARK: Holds

    @Test func aHoldExplainsWhyAndWhoActsNextWithTechnicalEvidenceApart() throws {
        let state = try held()
        let english = try localisation("en")
        let hold = try #require(ResultDetailModel(snapshot: state, selection: key(5)))
        #expect(hold.state == .outcome(.held) && hold.actor == .croisquessein && hold.primary == .results)
        #expect(PolishFollowupStrings.why(try #require(hold.result?.reason), bundle: english)
                == "Why: tracker-only change kept for the v1.4.0 milestone")
        #expect(PolishFollowupStrings.actor(.croisquessein, bundle: english)
                == "Next: Croisquessein, with nothing for you to do yet")
        // The later landing is the same item's, in the same group, and opens on its own.
        #expect(hold.attempts.map(\.execution) == [execution(15), execution(5)])
        let later = try #require(ResultDetailModel(snapshot: state, selection: key(15)))
        #expect(later.state == .outcome(.landed) && later.actor == .nobody && later.item == "alpha/S-123")
        // Who acts next, for every state the design table has.
        let actors = try (3...14).map { number in
            try #require(ResultDetailModel(snapshot: state, selection: key(number))?.actor)
        }
        #expect(actors == [.mergeQueue, .you, .croisquessein, .you, .croisquessein, .you, .you, .croisquessein,
                           .you, .you, .you, .you])
    }

    // MARK: The window

    @Test func aHeldAttemptOpenedByLinkShowsInsideItsGroupUnderTheLaterLandingAtSmallAndLargeSizes() throws {
        let state = try held()
        for size in [CGSize(width: 900, height: 450), CGSize(width: 1920, height: 1080)] {
            let navigation = Navigation()
            navigation.attach(host: "Studio", store: MemoryStore())
            navigation.open(result: execution(5), project: nil)
            let window = Shown(state, navigation, size: size)
            defer { window.shell.close() }
            let lines = window.lines
            #expect(lines.prefix(2) == [key(15), key(5)], "\(size) \(lines)")
            let header = try #require(window.frame(key(15)))
            let child = try #require(window.frame(key(5)))
            #expect(header.maxY <= child.minY + 0.5 && header.width > 0, "\(size) \(header) \(child)")
            // No line draws wider than the window, and every line keeps its own height.
            for line in lines {
                let frame = try #require(window.frame(line))
                #expect(frame.maxX <= size.width + 0.5 && frame.height >= 18, "\(size) \(line) \(frame)")
            }
            // Every other item keeps one line, its earlier attempts closed under it.
            #expect(Set(lines).count == lines.count && !lines.contains(key(1)), "\(lines)")
            // The evidence is behind its disclosure until opened.
            #expect(window.probe.frames["result.evidence"] != nil)
            #expect(window.probe.frames["result.evidence.detail"] == nil)
            // Moving to the landing keeps the group, now closed round its own row.
            navigation.item = key(15)
            window.settle()
            #expect(window.lines.prefix(2) == [key(15), key(9)], "\(size) \(window.lines)")
        }
    }

    // MARK: Words

    @Test func everyLabelIsInFiveLanguagesWithZeroOneAndPluralCounts() throws {
        let table = Repository.url("Sources/CroisquesseinUI/Resources/PolishFollowup.xcstrings")
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: table)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        #expect(Set(strings.keys) == Set(PolishFollowupStrings.keys))
        #expect(try missingValues(in: table).isEmpty)
        let state = try held()
        let model = ProjectResultsModel(snapshot: state)
        let s123 = try #require(model.group(holding: key(5)))
        let titled = try #require(model.group(holding: key(7)))
        let earlier = try #require(s123.earlier.first?.result)
        for locale in ["en", "es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            let language = Locale(identifier: locale == "en" ? "en_GB" : locale)
            for key in PolishFollowupStrings.keys {
                #expect(PolishFollowupStrings.text(key, bundle: bundle) != key, "\(locale) \(key)")
            }
            // Zero, one and several items and attempts read differently, and the counts appear.
            let totals = [(0, 0), (1, 1), (3, 4)].map {
                PolishFollowupStrings.totals(items: $0.0, attempts: $0.1, bundle: bundle, locale: language)
            }
            #expect(Set(totals).count == 3 && !totals[0].contains("0") && totals[2].contains("3") && totals[2].contains("4"),
                    "\(locale) \(totals)")
            let disclosures = [(false, 0), (false, 1), (false, 2), (true, 1), (true, 2)].map {
                PolishFollowupStrings.disclosure(open: $0.0, earlier: $0.1, bundle: bundle, locale: language)
            }
            #expect(Set(disclosures).count == 5 && !disclosures[0].contains("0"), "\(locale) \(disclosures)")
            // Spoken rows and links name the item, its project, the attempt and its outcome.
            let fallback = PolishFollowupStrings.groupRow(s123, project: "alpha", bundle: bundle, locale: language,
                                                          timeZone: utc)
            let landed = WorkspaceStrings.resultState(.outcome(.landed), bundle: bundle)
            #expect(fallback.contains("alpha/S-123") && fallback.contains(", alpha") && fallback.contains(landed)
                    && fallback.contains("2"), "\(locale) \(fallback)")
            let spoken = PolishFollowupStrings.groupRow(titled, project: nil, bundle: bundle, locale: language, timeZone: utc)
            #expect(spoken.contains("S-140") && spoken.contains("Keep a run inside its selected work"), "\(locale) \(spoken)")
            let link = PolishFollowupStrings.attemptLink(earlier, number: "S-123", bundle: bundle, locale: language,
                                                         timeZone: utc)
            #expect(link.contains("S-123") && link.contains("1")
                    && link.contains(WorkspaceStrings.resultState(.outcome(.held), bundle: bundle)), "\(locale) \(link)")
            #expect(PolishFollowupStrings.ended(earlier, bundle: bundle, locale: language, timeZone: tokyo).contains("17:35"),
                    "\(locale)")
            #expect(PolishFollowupStrings.why("x", bundle: bundle, locale: language).contains("x"))
            #expect(Set(ResultActor.allCases.map { PolishFollowupStrings.actor($0, bundle: bundle) }).count == 4)
            #expect(PolishFollowupStrings.text("followup.result.evidence.open", bundle: bundle)
                    != PolishFollowupStrings.text("followup.result.evidence.closed", bundle: bundle))
        }
    }

    // MARK: Captures

    @Test func theHeldLinkCaptureDrawsInBothAppearancesApartFromTheWorkspaceHeldState() throws {
        let state = try held()
        #expect(ViewCatalog.names.contains("polish-178"))
        #expect(!ViewCatalog.mainViews.map(\.name).contains("polish-178"))
        var frames: [CaptureBitmap] = []
        for view in ["polish-178", "workspace-137-held"] {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(
                    view: view, snapshot: state, appearance: appearance, size: CGSize(width: 1180, height: 900))))
            }
        }
        #expect(Set(frames.indices.map { index in frames.indices.filter { frames[$0] == frames[index] }.count }) == [1])
    }
}
