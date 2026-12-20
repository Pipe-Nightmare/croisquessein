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
private let runB = "run-20261217T070000Z"

private func workspace() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/workspace-150.json")))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// The fixture's attempt `number`'s execution.
private func execution(_ number: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", number) }

private func group(_ model: ActivityModel, _ item: String, in project: String = alpha) throws -> ActivityModel.ItemGroup {
    try #require(model.projects.flatMap(\.items).first { $0.item == item && $0.project == project }, "\(item)")
}

private let utc = TimeZone(identifier: "UTC")!
private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

/// Workspace memory kept in the test.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// A service that never answers a replay, so events offer Replay run as in the window.
private struct Unanswered: ReplayActions {
    func replay(run: String, settings: ReplaySettings) async throws -> ReplayReport { throw CancellationError() }
}

/// Activity for `navigation` in a real AppKit window of `size`, laid out until it settles.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView

    init(_ state: CroisquesseinSnapshot, _ navigation: Navigation, size: CGSize) {
        let view = DecisionLogView(snapshot: state).environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe)
            .environment(\.timeZone, utc)
            .environment(\.replayActions, Unanswered())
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

    func frame(_ name: String) -> CGRect? { probe.frames[name] }

    /// Which of `events` are drawn, top to bottom.
    func drawn(_ events: [ActivityModel.Event]) -> [String] {
        events.map(\.id).filter { probe.frames["activity.\($0)"] != nil }
            .sorted { (probe.frames["activity.\($0)"]?.minY ?? 0) < (probe.frames["activity.\($1)"]?.minY ?? 0) }
    }
}

/// Projects for `navigation` in a real AppKit window of `size`, laid out until it settles (B-37).
@MainActor private final class ProjectsShown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView
    init(_ state: CroisquesseinSnapshot, _ navigation: Navigation, size: CGSize) {
        let view = ProjectsView(snapshot: state).environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe)
            .environment(\.timeZone, utc)
        let host = NSHostingView(rootView: AnyView(view.frame(width: size.width, height: size.height)))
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
    /// Presses ⌘`key` as the menu bar would offer it to the window; whether anything took it.
    func command(_ key: String) -> Bool {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: shell.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
            isARepeat: false, keyCode: 33) else { return false }
        let taken = shell.performKeyEquivalent(with: event)
        settle()
        return taken
    }
}

/// S-179: each item in Activity is one line until its timeline opens. Open, it reads oldest first:
/// who started each attempt, the hand-off that moved it, each end and the final result, each
/// attempt's result linked once, a hand-off never shown as where the item ended. The place is kept
/// per host, so following a result and returning finds the same filtered timeline.
@Suite @MainActor struct Polish179Tests {
    // MARK: Timeline

    @Test func twoAttemptsWithOneHandoffMakeOneTimelineWithOneLinkPerResultInOrder() throws {
        let model = ActivityModel(snapshot: try workspace())
        #expect(model.projects.flatMap(\.items).filter { $0.item == "alpha/S-121" }.count == 1)
        let handedOff = try group(model, "alpha/S-121")
        // Start actor, the hand-off with its reason, each end, then the final outcome.
        #expect(handedOff.roles == [.start, .end, .handoff, .end, .outcome])
        let events = handedOff.events
        #expect(events[0].account == .claudeCode)
        #expect(events[2].account == .codex
            && events[2].text == "Claude Code reached its limit; handed to Codex from checkpoint 4f2a9c1")
        // One link per stored attempt, and none repeated on its events.
        #expect(handedOff.resultLinks == [
            .result(execution: execution(3), project: alpha), .result(execution: execution(4), project: alpha),
        ])
        for section in handedOff.sections {
            #expect(section.events.allSatisfy { section.link(of: $0) == nil }, "\(section.id)")
        }
        // The hand-off begins attempt 2 and is never the final result; the outcome after it is.
        #expect(handedOff.sections[1].handoff?.id == events[2].id && handedOff.sections[0].handoff == nil)
        #expect(handedOff.continuation(after: handedOff.sections[0])?.number == 2)
        #expect(handedOff.continuation(after: handedOff.sections[1]) == nil)
        #expect(handedOff.final?.id == events[4].id && handedOff.final?.role == .outcome)
        let english = try localisation("en")
        #expect(ActivityTimelineStrings.final(handedOff, bundle: english) == "Final result: Landed")
        // A hand-off as the newest shown event leaves the item without a final result.
        let resumed = try group(ActivityModel(snapshot: try workspace(), filter: DecisionLogFilter(
            run: runB, item: "alpha/S-121", account: .claudeCode)), "alpha/S-121")
        #expect(resumed.roles == [.start, .end] && resumed.final?.role == .end)
        let codex = try group(ActivityModel(snapshot: try workspace(), filter: DecisionLogFilter(account: .codex)),
                              "alpha/S-121")
        #expect(codex.roles == [.handoff, .end] && codex.final?.state == .outcome(.landed))
        var running = try workspace()
        running.results?.results.removeAll { $0.execution == execution(4) }
        running.decisions.decisions.removeAll { $0.item == "alpha/S-121" && $0.kind == .outcome }
        let going = try group(ActivityModel(snapshot: running), "alpha/S-121")
        #expect(going.roles.last == .handoff && going.final == nil)
        #expect(ActivityTimelineStrings.final(going, bundle: english) == "No final result yet")
    }

    @Test func aFailedThenLandedItemReadsInOrderUnderItsTitleFallbackAndLocalTimes() throws {
        let state = try workspace()
        let model = ActivityModel(snapshot: state)
        let closed = try group(model, "alpha/S-120")
        #expect(closed.roles == [.start, .end, .outcome, .note, .note, .note, .start, .end, .outcome])
        // The first attempt's outcome is not the final result; the landing is.
        #expect(closed.final?.id == closed.events.last?.id && closed.final?.id != closed.events[2].id)
        #expect(closed.resultLinks.count == 2 && closed.sections.map { $0.attempt?.number } == [1, nil, 2])
        // The answer between the attempts still opens the recorded answer.
        #expect(closed.sections[1].events.compactMap { closed.sections[1].link(of: $0) }.count == 1)
        // S-178's fallback: left the queue, so its key; still queued, its number and title.
        #expect(closed.title == nil && closed.number == "alpha/S-120")
        #expect(ActivityTimelineStrings.name(closed) == "alpha/S-120")
        let queued = try group(model, "alpha/S-122")
        #expect(queued.number == "S-122" && ActivityTimelineStrings.name(queued) == "S-122 Show each attempt's reason in Activity")
        // Rows read in the reader's zone; the exact time stays in the evidence.
        let dispatch = closed.events[6]
        let london = Locale(identifier: "en_GB")
        #expect(ActivityTimelineStrings.time(dispatch, locale: london, timeZone: tokyo)
            == ResultTime.local(dispatch.at, locale: london, timeZone: tokyo))
        #expect(ActivityTimelineStrings.time(dispatch, locale: london, timeZone: tokyo).contains("16:00"))
        #expect(ActivityTimelineStrings.time(dispatch, locale: london, timeZone: utc).contains("7:00"))
        #expect(ResultTime.text(dispatch.at) == "2026-12-17 07:00:00Z")
        let ended = try #require(closed.events.first { $0.kind == .attempt })
        #expect(ended.details.contains(.init(key: "evidence", value: "S-120/run-20261216T080000Z/session.jsonl")))
    }

    // MARK: Edges

    @Test func missingLinksAreSaidOnceAndSameKeysInTwoProjectsStayApart() throws {
        let state = try workspace()
        let model = ActivityModel(snapshot: state)
        // An attempt with no session evidence says so once, on its header, and links once.
        let crashed = try group(model, "beta/B-26", in: beta)
        let section = try #require(crashed.sections.first { $0.attempt != nil })
        #expect(section.unavailable == .noEvidence)
        #expect(section.events.allSatisfy { section.unavailable(of: $0) == nil && section.link(of: $0) == nil })
        #expect(crashed.resultLinks == [.result(execution: execution(5), project: beta)])
        // An outcome the store holds no attempt for keeps its own reason and opens nothing.
        let held = try group(model, "alpha/S-119")
        let outside = try #require(held.sections.first)
        #expect(outside.attempt == nil && held.resultLinks.isEmpty)
        #expect(outside.unavailable(of: outside.events[0]) == .notRecorded && outside.link(of: outside.events[0]) == nil)
        #expect(held.final?.role == .outcome)
        #expect(ActivityTimelineStrings.final(held, bundle: try localisation("en")) == "Final result: built → held")
        // The store closed: no result links anywhere, each start or outcome saying why.
        var closed = state
        closed.results = nil
        let unopened = ActivityModel(snapshot: closed)
        #expect(unopened.projects.flatMap(\.items).allSatisfy { $0.resultLinks.isEmpty })
        let story = try group(unopened, "alpha/S-120")
        #expect(story.sections.count == 1 && story.sections[0].unavailable(of: story.events[0]) == .history)
        // Beta logs its own alpha/S-122: two groups, only alpha's queue row lends its title.
        var twin = state
        var copy = try #require(twin.decisions.decisions.first { $0.item == "alpha/S-122" })
        copy.repository = beta
        twin.decisions.decisions.append(copy)
        let both = ActivityModel(snapshot: twin)
        let mine = try group(both, "alpha/S-122")
        let theirs = try group(both, "alpha/S-122", in: beta)
        #expect(mine.id != theirs.id && mine.title != nil && theirs.title == nil && theirs.number == "alpha/S-122")
        var place = ActivityPlace()
        place.toggle(item: theirs, in: both)
        #expect(place.isOpen(theirs, in: both) && !place.isOpen(mine, in: both))
    }

    @Test func timelinesOpenForFiltersSelectionsAndChoicesAndKeepTheSelection() throws {
        let state = try workspace()
        let all = ActivityModel(snapshot: state)
        let s121 = try group(all, "alpha/S-121")
        var place = ActivityPlace()
        // Unfiltered, every item is one line.
        #expect(all.projects.flatMap(\.items).allSatisfy { !place.isOpen($0, in: all) })
        // Choosing an attempt from the summary opens its timeline on it, its end's evidence open.
        place.follow(execution(4), in: all)
        #expect(place.isOpen(s121, in: all) && place.selection == execution(4))
        #expect(place.expanded == ["attempt:\(execution(4))"])
        // Closing keeps the selection and evidence; reopening finds them.
        place.toggle(item: s121, in: all)
        #expect(!place.isOpen(s121, in: all) && place.selection == execution(4))
        place.toggle(item: s121, in: all)
        #expect(place.isOpen(s121, in: all) && place.expanded == ["attempt:\(execution(4))"])
        // Any filter opens what it keeps, unless the person closed it; a lone item is open.
        let filtered = ActivityModel(snapshot: state, filter: DecisionLogFilter(run: runB))
        let fresh = ActivityPlace(filter: filtered.filter)
        #expect(filtered.projects.flatMap(\.items).allSatisfy { fresh.isOpen($0, in: filtered) })
        var closedByHand = fresh
        let s120 = try group(filtered, "alpha/S-120")
        closedByHand.toggle(item: s120, in: filtered)
        #expect(!closedByHand.isOpen(s120, in: filtered))
        let lone = ActivityModel(snapshot: state, filter: DecisionLogFilter(item: "alpha/S-120"))
        let only = try group(lone, "alpha/S-120")
        #expect(ActivityPlace().isOpen(only, in: lone))
        // Replay is read-only and returns to its event, whose timeline is open.
        var replaying = ActivityPlace()
        let dispatch = s121.events[0]
        #expect(replaying.openReplay(dispatch) != nil)
        let kept = replaying.kept
        #expect(kept.replay == nil && kept.focus == dispatch.id && kept.expanded.contains(dispatch.id))
        #expect(kept.isOpen(s121, in: all))
        #expect(replaying.replay != nil, "keeping the place leaves the replay shown")
    }

    // MARK: Return

    @Test func followingAResultAndReturningKeepsTheFilteredTimelinePerHostAndLink() throws {
        let state = try workspace()
        let memory = ActivityMemory()
        let navigation = Navigation()
        navigation.attach(host: "Studio", store: MemoryStore())
        navigation.openHistory(item: "alpha/S-120")
        let link = try #require(navigation.item)
        #expect(memory.place(host: navigation.host, link: link) == nil)
        var place = ActivityPlace(filter: Navigation.activityFilter(in: link))
        let model = ActivityModel(snapshot: state, filter: place.filter)
        place.select(execution(1), in: model)
        place.toggle("answer:answered:decision:example/alpha:D-70@1797490200:alpha/S-120")
        memory.keep(place, host: navigation.host, link: navigation.item)
        // Follow the first attempt's result, then come back by the sidebar or keyboard.
        let first = try #require(try group(model, "alpha/S-120").resultLinks.first)
        ActivityModel.open(first, in: navigation)
        #expect(navigation.view == Navigation.projects && navigation.item == Navigation.resultKey(execution(1)))
        navigation.show(Navigation.activity)
        #expect(navigation.view == Navigation.activity && navigation.item == nil)
        #expect(memory.place(host: navigation.host, link: navigation.item) == place)
        // The same history link returns to it too; another link or host starts afresh.
        #expect(memory.place(host: "Studio", link: link) == place)
        #expect(memory.place(host: "Studio", link: Navigation.historyKey("alpha/S-121")) == nil)
        #expect(memory.place(host: "MacBook", link: nil) == nil)
        memory.forget()
        #expect(memory.place(host: "Studio", link: nil) == nil)
    }

    /// B-37: a result followed from Activity offers Back to Activity, beside the list and in place
    /// of it, and Command-[ takes it too; Activity reopens on its link at the place kept for it.
    @Test func aResultFollowedFromActivityGoesBackToActivityAtItsKeptPlace() throws {
        let state = try workspace()
        for (index, size) in [CGSize(width: 520, height: 700), CGSize(width: 1747, height: 1028)].enumerated() {
            let host = "polish-179-back-\(index)"
            let navigation = Navigation()
            navigation.attach(host: host, store: MemoryStore())
            navigation.openHistory(item: "alpha/S-120")
            let link = try #require(navigation.item)
            var place = ActivityPlace(filter: Navigation.activityFilter(in: link))
            let model = ActivityModel(snapshot: state, filter: place.filter)
            place.select(execution(1), in: model)
            ActivityMemory.shared.keep(place, host: host, link: link)
            defer { ActivityMemory.shared.keep(ActivityPlace(), host: host, link: nil) }
            let first = try #require(try group(model, "alpha/S-120").resultLinks.first)
            ActivityModel.open(first, in: navigation)
            #expect(navigation.view == Navigation.projects && navigation.item == Navigation.resultKey(execution(1)))
            #expect(navigation.returnsFromResult?.view == Navigation.activity)
            let shown = ProjectsShown(state, navigation, size: size)
            defer { shown.shell.close() }
            #expect(shown.frame("result.back") != nil, "\(size)")
            #expect(shown.command("["), "\(size)")
            #expect(navigation.view == Navigation.activity && navigation.item == link, "\(size)")
            #expect(ActivityMemory.shared.place(host: host, link: navigation.item) == place, "\(size)")
            #expect(navigation.returnsFromResult == nil)
        }
        #expect(WorkspaceStrings.backFromResult(to: Navigation.activity, bundle: try localisation("en"))
            == "Back to Activity")
    }

    @Test func aResultsWayBackToActivityIsForgottenOnceTheWindowMovesOnAndKeepsBackToMetrics() throws {
        let state = try workspace()
        let navigation = Navigation()
        navigation.attach(host: "polish-179-forget", store: MemoryStore())
        navigation.show(Navigation.activity)
        let model = ActivityModel(snapshot: state)
        let links = try group(model, "alpha/S-121").resultLinks
        // Opened from the sidebar's Activity: Back reopens it with nothing linked.
        ActivityModel.open(links[0], in: navigation)
        #expect(navigation.returnsFromResult == .init(view: Navigation.activity, item: nil,
                                                      result: Navigation.resultKey(execution(3))))
        navigation.returnFromResult()
        #expect(navigation.view == Navigation.activity && navigation.item == nil)
        // Choosing another row, opening a result from elsewhere or another destination forgets it.
        ActivityModel.open(links[0], in: navigation)
        navigation.item = Navigation.resultKey(execution(4))
        #expect(navigation.returnsFromResult == nil)
        navigation.show(Navigation.activity)
        ActivityModel.open(links[0], in: navigation)
        navigation.open(result: execution(4), project: alpha)
        #expect(navigation.returnsFromResult == nil)
        navigation.show(Navigation.activity)
        ActivityModel.open(links[0], in: navigation)
        navigation.show(Navigation.sessions)
        navigation.show(Navigation.projects)
        #expect(navigation.returnsFromResult == nil)
        navigation.returnFromResult()
        #expect(navigation.view == Navigation.projects)
        // Evidence a Metrics figure opened returns with its own Back to Metrics (S-180).
        let filter = DecisionLogFilter(item: "alpha/S-121")
        navigation.openActivity(filter)
        let link = try #require(navigation.item)
        ActivityModel.open(links[0], in: navigation)
        navigation.returnFromResult()
        #expect(navigation.view == Navigation.activity && navigation.item == link)
        #expect(navigation.activityReturn == Navigation.metrics)
    }

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func backToActivityReadsInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let back = WorkspaceStrings.backFromResult(to: Navigation.activity, bundle: bundle)
        #expect(back.contains(ActivityStrings.text("workspace.activity.title", bundle: bundle)), "\(language) \(back)")
        if language != "en" {
            #expect(back != WorkspaceStrings.backFromResult(to: Navigation.activity, bundle: try localisation("en")),
                    "\(language) \(back)")
        }
    }

    @Test func aKeptTimelineDrawsInOrderInTheWindowAtSmallAndLargeSizes() throws {
        let state = try workspace()
        let all = ActivityModel(snapshot: state)
        let s121 = try group(all, "alpha/S-121")
        let s120 = try group(all, "alpha/S-120")
        // 526 points is the page beside the sidebar in the smallest window (B-36).
        let sizes = [CGSize(width: WindowFrame.minimum.width - MainWindow.sidebarWidth - 1, height: 450),
                     CGSize(width: 900, height: 450), CGSize(width: 1920, height: 1080)]
        var starts: [CGFloat] = [], headers: [CGFloat] = []
        for (index, size) in sizes.enumerated() {
            let host = "polish-179-\(index)"
            let navigation = Navigation(view: Navigation.activity)
            navigation.attach(host: host, store: MemoryStore())
            // Fresh: every item one line, its attempts summed up once.
            let before = Shown(state, navigation, size: size)
            #expect(before.drawn(s121.events).isEmpty && before.drawn(s120.events).isEmpty, "\(size)")
            #expect(before.frame("activity.summary.\(s121.id)") != nil)
            before.shell.close()
            // Returning to a kept place: S-121's timeline open, in order, its summary not repeated.
            var place = ActivityPlace()
            place.follow(execution(4), in: all)
            ActivityMemory.shared.keep(place, host: host, link: nil)
            defer { ActivityMemory.shared.keep(ActivityPlace(), host: host, link: nil) }
            let after = Shown(state, navigation, size: size)
            defer { after.shell.close() }
            #expect(after.host.frame.size == size, "\(size) \(after.host.frame)")
            #expect(after.drawn(s121.events) == s121.events.map(\.id), "\(size)")
            #expect(after.frame("activity.summary.\(s121.id)") == nil)
            #expect(after.drawn(s120.events).isEmpty && after.frame("activity.summary.\(s120.id)") != nil)
            let handoff = try #require(after.frame("activity.\(s121.events[2].id)"))
            let final = try #require(after.frame("activity.\(s121.events[4].id)"))
            #expect(handoff.maxY <= final.minY + 0.5)
            // Nothing draws wider than the window.
            for event in s121.events {
                let frame = try #require(after.frame("activity.\(event.id)"))
                #expect(frame.maxX <= size.width + 0.5 && frame.height >= 18, "\(size) \(event.id) \(frame)")
            }
            let card = try #require(after.frame("activity.item.\(s121.id)"))
            #expect(card.maxX <= size.width + 0.5, "\(size) \(card)")
            starts.append(try #require(after.frame("activity.\(s121.events[0].id)")).height)
            let header = try #require(after.frame("activity.header.\(execution(3))"))
            #expect(header.maxX <= card.maxX + 0.5, "\(size) \(header)")
            headers.append(header.height)
        }
        // Narrow, the first event's time sits above it; wider, beside it on one line (B-36).
        #expect(starts[0] > starts[1] + 10 && starts[1] == starts[2], "\(starts)")
        // Attempt 1's hand-off and View result move below it when narrow, rather than squeezing it.
        #expect(headers[0] > headers[2] + 10, "\(headers)")
    }

    @Test func theEmptyStatesSitInTheMiddleOfTheWindow() throws {
        let size = CGSize(width: 1180, height: 800)
        let navigation = Navigation(view: Navigation.activity)
        navigation.attach(host: "polish-179-empty", store: MemoryStore())
        let none = Shown(CroisquesseinSnapshot(), navigation, size: size)
        defer { none.shell.close() }
        let empty = try #require(none.frame("activity.empty"))
        // The page keeps the window's size rather than growing to fit the words.
        #expect(none.host.frame.size == size, "\(none.host.frame)")
        #expect(abs(empty.midX - size.width / 2) < 2, "\(empty)")
        #expect(empty.midY > size.height * 0.3 && empty.midY < size.height * 0.7,
                "\(empty) \(none.host.frame) \(String(describing: none.frame("activity.header")))")
        // Filters that keep nothing: the same place, with Reset.
        var place = ActivityPlace(filter: DecisionLogFilter(project: beta, account: .claudeCode))
        place.select(execution(2), in: ActivityModel(snapshot: try workspace()))
        ActivityMemory.shared.keep(place, host: "polish-179-empty", link: nil)
        defer { ActivityMemory.shared.keep(ActivityPlace(), host: "polish-179-empty", link: nil) }
        let unmatched = Shown(try workspace(), navigation, size: size)
        defer { unmatched.shell.close() }
        let noMatch = try #require(unmatched.frame("activity.empty"))
        #expect(abs(noMatch.midX - size.width / 2) < 2 && noMatch.midY > size.height * 0.3, "\(noMatch)")
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func timelineWordsReadInEveryLocaleWithZeroOneAndPluralCounts(language: String) throws {
        let bundle = try localisation(language)
        let english = try localisation("en")
        let locale = Locale(identifier: language)
        for key in ActivityTimelineStrings.keys {
            let text = ActivityTimelineStrings.text(key, bundle: bundle)
            #expect(text != key && !text.isEmpty, "\(language) \(key)")
            if language != "en" {
                #expect(text != ActivityTimelineStrings.text(key, bundle: english), "\(language) \(key)")
            }
        }
        #expect(PolishFollowupStrings.keys.filter(ActivityTimelineStrings.keys.contains) == ActivityTimelineStrings.keys)
        #expect(ActivityTimelineStrings.continued(2, bundle: bundle, locale: locale).contains("2"))
        #expect(ActivityTimelineStrings.disclosure(open: true, bundle: bundle)
            != ActivityTimelineStrings.disclosure(open: false, bundle: bundle))
        // Spoken summaries name the item, its project, and zero, one or two attempts apart.
        let model = ActivityModel(snapshot: try workspace())
        let none = try group(model, "alpha/S-122")
        let one = try group(model, "beta/B-26", in: beta)
        let two = try group(model, "alpha/S-121")
        let spoken = [none, one, two].map { ActivityTimelineStrings.spoken($0, bundle: bundle, locale: locale) }
        #expect(spoken[0].contains("S-122") && spoken[0].contains(alpha)
            && spoken[0].contains(ActivityTimelineStrings.text("followup.activity.going", bundle: bundle)), "\(spoken)")
        #expect(spoken[1].contains(beta) && spoken[1].contains("1") && spoken[1].contains("5"), "\(spoken)")
        let landed = WorkspaceStrings.resultState(.outcome(.landed), bundle: bundle)
        #expect(spoken[2].contains("2") && spoken[2].contains(landed), "\(spoken)")
        let attempts = [none, one, two].map { WorkspaceStrings.attempts($0.attempts.count, bundle: bundle, locale: locale) }
        #expect(Set(attempts).count == 3 && attempts.allSatisfy { spoken.joined().contains($0) }, "\(attempts)")
    }

    // MARK: Capture

    @Test func theTimelineCaptureDrawsInBothAppearancesApartFromTheWorkspaceStates() throws {
        let state = try workspace()
        #expect(ViewCatalog.names.contains("polish-179"))
        #expect(!ViewCatalog.mainViews.map(\.name).contains("polish-179"))
        // B-37: the result Activity opened, with Back to Activity.
        #expect(ViewCatalog.names.contains("polish-179-result"))
        #expect(!ViewCatalog.mainViews.map(\.name).contains("polish-179-result"))
        var frames: [CaptureBitmap] = []
        for view in ["polish-179", "polish-179-result", "workspace-137-first", "workspace-150", "workspace-150-run"] {
            for appearance in [CaptureAppearance.light, .dark] {
                frames.append(try #require(Capture.render(
                    view: view, snapshot: state, appearance: appearance, size: CGSize(width: 1180, height: 900))))
            }
        }
        for (index, frame) in frames.enumerated() {
            #expect(!frames[(index + 1)...].contains(frame), "frame \(index)")
        }
    }
}
