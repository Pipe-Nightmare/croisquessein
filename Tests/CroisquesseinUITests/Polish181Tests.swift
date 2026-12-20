import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI
private let recoveryState = Repository.fixture("state/polish-181.json")
private let inboxState = Repository.fixture("state/workspace-142.json")
private let alpha = "example/alpha"
private let stop = "item:alpha/S-23"
private func polish() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: recoveryState))
}
private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}
/// The fixture's attempt `number`'s execution.
private func execution(_ number: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", number) }
/// A runaway stop of alpha's S-23 with `reason`, and nothing else.
private func stopped(_ reason: String, attempt: String? = nil, branch: String? = nil) -> InboxItem {
    InboxItem(id: stop, kind: .runawayStop, subject: "alpha/S-23", repository: alpha, reason: reason,
              attempt: attempt, branch: branch)
}
/// The actions a row sent, in order.
@MainActor private final class Sent {
    var actions: [InboxAction] = []
}
/// `view` for `navigation` in a real AppKit window of `size`, laid out until it settles.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView
    init(_ view: some View, _ navigation: Navigation, size: CGSize, capture: InboxCapture = InboxCapture(),
         sent: Sent? = nil) {
        var handler: InboxActionHandler?
        if let sent {
            handler = { @MainActor @Sendable action, _ in
                sent.actions.append(action)
                return nil
            }
        }
        let root = view.environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe)
            .environment(\.captureInbox, capture)
            .environment(\.inboxActionHandler, handler)
            .environment(\.timeZone, TimeZone(identifier: "UTC")!)
        let host = NSHostingView(rootView: AnyView(root))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        shell.setContentSize(size)
        self.host = host
        // A window that is not ordered in takes no clicks; it need not be key or in an active app.
        if sent != nil { shell.orderFront(nil) }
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
    func frame(_ name: String) -> CGRect? { probe.shown.contains(name) ? probe.frames[name] : nil }
    /// Clicks the middle of the part probed as `name`; false when it is not drawn.
    func click(_ name: String) -> Bool {
        guard let frame = frame(name) else { return false }
        let point = NSPoint(x: frame.midX, y: host.bounds.height - frame.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: shell.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { return false }
            shell.sendEvent(event)
        }
        settle()
        return true
    }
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
/// S-181: a stopped request in the Inbox says why it stopped, what it saved and how to recover. A
/// usage stop shows its rounded multiple and the limit it was judged by, as saved; its result opens
/// directly and its session stays reachable. Requeue says what it does, and Drop waits in a menu for
/// a confirmation that states its consequence. Long output and diffs start collapsed.
// Its waits poll until the condition holds, bounded by this limit rather than a count of polls
// that a loaded machine spends first (B-35). The limit only stops a condition that never comes.
@Suite(.timeLimit(.minutes(5))) @MainActor struct Polish181Tests {
    // MARK: Compact requests

    @Test func nineRequestsShowTheirImpactAgeAndCollapseLongEvidence() throws {
        let state = try polish()
        let model = InboxViewModel(snapshot: state)
        #expect(model.count == 9)
        // The three biggest blockers come first, each saying what it blocks.
        #expect(model.entries.prefix(3).map(\.id) == ["decision:example/alpha:D-70", stop, "item:alpha/S-41"])
        #expect(model.entries.prefix(3).map(\.blockedItems) == [3, 1, 1])
        // Every dated request has an age, counted from the snapshot's moment, never the clock.
        for entry in model.entries {
            let at = try #require(entry.at)
            #expect(model.age(entry) == state.now!.timeIntervalSince(at), "\(entry.id)")
        }
        #expect(model.age(try #require(model.entries.first)) == 50 * 60)
        #expect(InboxViewModel(inbox: state.inbox).age(model.entries[0]) == nil)
        // Long output and diffs start collapsed and say how much they hide; short ones stay open.
        let collapsed = model.entries.filter(model.collapsesEvidence).map(\.id)
        #expect(collapsed == [stop, "item:alpha/S-41", "item:beta/S-61"])
        #expect(model.evidenceLines(model.entries[1]) == 10)
        // The same requests with short evidence collapse nothing.
        let short = InboxViewModel(snapshot: try CroisquesseinSnapshot.decode(from: Data(contentsOf: inboxState)))
        #expect(short.entries.filter(short.collapsesEvidence).isEmpty)
        // One very long line collapses; a failed check's diff is not evidence it shows.
        #expect(InboxViewModel.isLong(String(repeating: "a", count: InboxViewModel.evidenceCharacterLimit + 1)))
        #expect(!InboxViewModel.isLong("one\ntwo\nthree"))
        let canary = InboxItem(id: "canary:codex", kind: .failedCanary, subject: "Codex", reason: "r",
                               lastOutput: "short", snapshotDiff: "1\n2\n3\n4")
        #expect(!model.collapsesEvidence(canary) && model.evidenceLines(canary) == 1)
        // Only stops explain a recovery.
        #expect(model.entries.filter { model.recovery($0) != nil }.map(\.id)
            == [stop, "item:beta/S-50", "item:beta/S-61"])
    }

    // MARK: Usage stop

    @Test func aUsageStopShowsItsSavedMultipleLimitWhatWasSavedAndAResultLink() throws {
        let state = try polish()
        let model = InboxViewModel(snapshot: state)
        let entry = try #require(model.entries.first { $0.id == stop })
        let recovery = try #require(model.recovery(entry))
        #expect(recovery.rule == "burn rate")
        #expect(recovery.comparison == StopRecovery.Comparison(multiple: 6.4, limit: 3))
        #expect(!recovery.comparisonMissing)
        #expect(recovery.detail?.hasPrefix("818080 tokens a minute") == true)
        // The saved result is the attempt that ended before the stop, with what it kept.
        #expect(recovery.result?.execution == execution(123))
        #expect(recovery.branch == "slice/23-session-watchdog")
        #expect(recovery.keptDiff && recovery.keptEvidence)
        // The comparison is read as saved: a stop judged against another limit keeps that limit.
        let older = StopRecovery(entry: stopped(
            "burn rate · 900000 tokens a minute after the start-up minute, 10.24 times the account's normal "
                + "working rate 87900, more than the 5 times allowed"), saved: .none)
        #expect(older.comparison == StopRecovery.Comparison(multiple: 10.24, limit: 5))
        #expect(BurnRateRule.defaultMultiple == 3)
        #expect(InboxRecoveryStrings.comparison(try #require(older.comparison), locale: Locale(identifier: "en"))
            == "10.2× the normal working rate · limit 5×")
    }

    @Test func theSavedResultOpensDirectlyTheSessionStaysReachableAndTheInboxKeepsItsPlace() throws {
        let state = try polish()
        let model = InboxViewModel(snapshot: state)
        let entry = try #require(model.entries.first { $0.id == stop })
        let result = try #require(model.recovery(entry)?.result)
        let navigation = Navigation(view: Navigation.inbox)
        navigation.toggleEvidence(stop)
        navigation.toggleEvidence("item:alpha/S-41")
        navigation.toggleEvidence("item:alpha/S-41")
        #expect(navigation.inboxExpanded == [stop])
        navigation.open(savedResult: result.execution, request: entry.id, project: result.repository)
        #expect(navigation.view == Navigation.projects)
        #expect(navigation.item == Navigation.resultKey(execution(123)))
        #expect(navigation.project == alpha && navigation.showsResults)
        // Back in the Inbox it returns to the same request, its evidence still open.
        navigation.show(Navigation.inbox)
        #expect(navigation.item == nil && navigation.request == stop)
        #expect(navigation.inboxExpanded == [stop])
        // The stopped attempt's session is still one link away, on the same attempt.
        navigation.open(model.target(entry))
        #expect(navigation.view == Navigation.sessions && navigation.item == Navigation.resultKey(execution(123)))
        #expect(navigation.request == stop)
    }

    /// B-40: the saved result offers Back to Inbox, beside the list and in place of it, and
    /// Command-[ takes it too; the Inbox reopens on the request, ringed, its evidence still open.
    @Test func theSavedResultGoesBackToTheInboxOnItsRequest() throws {
        let state = try polish()
        // The recovery state holds no queue, so Projects draws the result over S-179's queue.
        var window = try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/workspace-150.json")))
        window.inbox = state.inbox
        window.results = state.results
        let model = InboxViewModel(snapshot: state)
        let entry = try #require(model.entries.first { $0.id == stop })
        let result = try #require(model.recovery(entry)?.result)
        for size in [CGSize(width: 520, height: 700), CGSize(width: 1747, height: 1028)] {
            let navigation = Navigation(view: Navigation.inbox)
            navigation.toggleEvidence(stop)
            navigation.open(savedResult: result.execution, request: entry.id, project: result.repository)
            #expect(navigation.view == Navigation.projects && navigation.item == Navigation.resultKey(execution(123)))
            #expect(navigation.returnsFromResult?.view == Navigation.inbox, "\(size)")
            let shown = Shown(ProjectsView(snapshot: window).frame(width: size.width, height: size.height), navigation, size: size)
            defer { shown.shell.close() }
            #expect(shown.frame("result.back") != nil, "\(size)")
            #expect(shown.command("["), "\(size)")
            #expect(navigation.view == Navigation.inbox && navigation.item == nil, "\(size)")
            #expect(navigation.request == stop && navigation.inboxExpanded == [stop], "\(size)")
            #expect(navigation.returnsFromResult == nil, "\(size)")
        }
        // Choosing another row forgets the way back; the Inbox still keeps the request.
        let navigation = Navigation(view: Navigation.inbox)
        navigation.open(savedResult: result.execution, request: entry.id, project: result.repository)
        navigation.item = Navigation.resultKey(execution(124))
        #expect(navigation.returnsFromResult == nil && navigation.request == stop)
        #expect(WorkspaceStrings.backFromResult(to: Navigation.inbox, bundle: try localisation("en")) == "Back to Inbox")
        #expect(ViewCatalog.names.contains("polish-181-result"))
        #expect(!ViewCatalog.mainViews.map(\.name).contains("polish-181-result"))
    }

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func backToInboxReadsInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let back = WorkspaceStrings.backFromResult(to: Navigation.inbox, bundle: bundle)
        #expect(back.contains(InboxStrings.string("inbox.title", bundle: bundle)), "\(language) \(back)")
        #expect(back != Navigation.inbox && !back.contains("%"), "\(language) \(back)")
    }

    // MARK: Missing pieces

    @Test func aMissingBaselineOrResultIsSaidRatherThanGuessed() throws {
        let state = try polish()
        let model = InboxViewModel(snapshot: state)
        // A burn-rate stop whose record holds no comparison says so; another rule needs none.
        let bare = StopRecovery(entry: stopped("burn rate · stopped"), saved: .none)
        #expect(bare.comparison == nil && bare.comparisonMissing)
        let noDetail = StopRecovery(entry: stopped("burn rate"), saved: .none)
        #expect(noDetail.rule == "burn rate" && noDetail.detail == nil && noDetail.comparisonMissing)
        let repetition = StopRecovery(entry: stopped("repetition · The same tool call ran five times."), saved: .none)
        #expect(repetition.comparison == nil && !repetition.comparisonMissing)
        #expect(repetition.rule == "repetition" && repetition.detail == "The same tool call ran five times.")
        // A stop naming an attempt the store no longer holds, and one naming none.
        let handoff = try #require(model.entries.first { $0.id == "item:beta/S-50" })
        #expect(model.recovery(handoff)?.saved == .missing(execution(450)))
        #expect(model.recovery(handoff)?.execution == execution(450) && model.recovery(handoff)?.result == nil)
        let tier = try #require(model.entries.first { $0.id == "item:beta/S-61" })
        #expect(model.recovery(tier)?.saved == StopRecovery.Saved.none)
        #expect(model.recovery(tier)?.execution == nil)
        #expect(model.recovery(tier)?.rule == "failed twice at tier 3" && model.recovery(tier)?.detail == "No higher tier")
        // Without a result nothing claims evidence; the request's own branch still counts.
        let branched = StopRecovery(entry: stopped("repetition", branch: "slice/23"), saved: .missing("x"))
        #expect(branched.branch == "slice/23" && !branched.keptEvidence && !branched.keptDiff)
        // With no stored history at all, the attempt the stop names is still named.
        let alone = InboxViewModel(inbox: InboxState(entries: [stopped("repetition", attempt: "exec-9")]))
        #expect(alone.recovery(alone.entries[0])?.saved == .missing("exec-9"))
        #expect(alone.recovery(InboxItem(id: "digest:r:1", kind: .gateDigest, subject: "r", reason: "r")) == nil)
    }

    // MARK: Window

    @Test func cancellingDropSendsNothingAndTheStopsActionsStayReachable() throws {
        let state = try polish()
        let navigation = Navigation(view: Navigation.inbox)
        let sent = Sent()
        let shown = Shown(InboxView(snapshot: state), navigation, size: CGSize(width: 1280, height: 2600),
                          capture: InboxCapture(dropping: "item:beta/S-61"), sent: sent)
        defer { shown.shell.close() }
        // beta/S-61 opened asking to confirm Drop, which states its consequence first.
        #expect(shown.frame("inbox.drop.item:beta/S-61") != nil && shown.frame("inbox.stop.item:beta/S-61") == nil)
        #expect(shown.click("inbox.drop.cancel.item:beta/S-61"))
        #expect(shown.frame("inbox.drop.item:beta/S-61") == nil)
        #expect(shown.frame("inbox.requeue.item:beta/S-61") != nil)
        #expect(sent.actions.isEmpty)
        // The saved result opens directly, keeping the request for the Inbox to return to.
        #expect(shown.click("inbox.openResult.\(stop)"))
        #expect(navigation.view == Navigation.projects && navigation.item == Navigation.resultKey(execution(123)))
        #expect(navigation.request == stop && sent.actions.isEmpty)
    }

    @Test func requeueAndConfirmedDropEachSendOneAction() async throws {
        let sent = Sent()
        let shown = Shown(InboxView(snapshot: try polish()), Navigation(view: Navigation.inbox),
                          size: CGSize(width: 1280, height: 2600), capture: InboxCapture(dropping: stop), sent: sent)
        defer { shown.shell.close() }
        #expect(shown.click("inbox.drop.confirm.\(stop)"))
        // The row sends from its own task, which runs once the test yields.
        try await pollUntil { !sent.actions.isEmpty }
        #expect(sent.actions == [.drop])
        #expect(shown.frame("inbox.drop.\(stop)") == nil)
        #expect(shown.click("inbox.requeue.item:beta/S-50"))
        // The row sends from its own task, which runs once the test yields.
        try await pollUntil { sent.actions.count >= 2 }
        #expect(sent.actions == [.drop, .requeue])
    }

    @Test func rowsFitSmallAndLargeWindowsAndTheEmptyInboxIsCentred() throws {
        let state = try polish()
        for size in [CGSize(width: 760, height: 3600), CGSize(width: 1920, height: 3000)] {
            let navigation = Navigation(view: Navigation.inbox)
            let shown = Shown(InboxView(snapshot: state), navigation, size: size, sent: Sent())
            defer { shown.shell.close() }
            #expect(shown.host.frame.size == size, "\(size) \(shown.host.frame)")
            var last = -CGFloat.infinity
            for entry in InboxViewModel(snapshot: state).entries {
                let row = try #require(shown.frame("inbox.row.\(entry.id)"), "\(size) \(entry.id)")
                #expect(row.minX >= 0 && row.maxX <= size.width + 0.5, "\(size) \(entry.id) \(row)")
                #expect(row.minY >= last - 0.5, "\(size) \(entry.id) overlaps the row above")
                last = row.maxY
            }
            for id in [stop, "item:beta/S-50", "item:beta/S-61"] {
                let row = try #require(shown.frame("inbox.row.\(id)"))
                let actions = try #require(shown.frame("inbox.stop.\(id)"), "\(size) \(id)")
                #expect(row.contains(actions.insetBy(dx: 0.5, dy: 0.5)), "\(size) \(id) \(actions) in \(row)")
            }
            // The collapsed evidence opens in place and stays open across leaving the Inbox.
            #expect(shown.frame("inbox.evidence.\(stop)") != nil)
            let closed = try #require(shown.frame("inbox.row.\(stop)")).height
            navigation.toggleEvidence(stop)
            shown.settle()
            #expect(try #require(shown.frame("inbox.row.\(stop)")).height > closed + 20)
        }
        let empty = Shown(InboxView(snapshot: .empty), Navigation(view: Navigation.inbox),
                          size: CGSize(width: 900, height: 600))
        defer { empty.shell.close() }
        let line = try #require(empty.frame("inbox.empty"))
        let bounds = empty.host.bounds
        #expect(abs(line.midX - bounds.midX) < 2, "\(line) in \(bounds)")
        // Below the header, in the middle of what is left.
        #expect(line.midY > bounds.height * 0.45 && line.midY < bounds.height * 0.65, "\(line) in \(bounds)")
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyRecoveryLabelReadsInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let english = try localisation("en")
        let locale = Locale(identifier: language)
        #expect(PolishFollowupStrings.keys.filter(InboxRecoveryStrings.keys.contains) == InboxRecoveryStrings.keys)
        // Words that are the same in some languages: a joiner, a branch, a confirmation button.
        let shared: Set = ["followup.inbox.age", "followup.inbox.saved.branch"]
        for key in InboxRecoveryStrings.keys {
            let text = InboxRecoveryStrings.text(key, bundle: bundle)
            #expect(!text.isEmpty && text != key, "\(language) \(key)")
            if language != "en" && !shared.contains(key) {
                let counted = InboxRecoveryStrings.counted.contains(key)
                let shown = counted ? String(format: text, locale: locale, 2) : text
                let source = counted ? String(format: InboxRecoveryStrings.text(key, bundle: english), locale: locale, 2)
                    : InboxRecoveryStrings.text(key, bundle: english)
                #expect(shown != source, "\(language) \(key)")
            }
        }
        // Zero, one and many hidden lines read differently, the number shown where there is one.
        let lines = [0, 1, 2].map { InboxRecoveryStrings.showEvidence($0, bundle: bundle, locale: locale) }
        #expect(Set(lines).count == 3 && !lines[0].contains("0") && lines[1].contains("1") && lines[2].contains("2"),
                "\(language) \(lines)")
        if language != "ja" {
            #expect(lines[1].replacingOccurrences(of: "1", with: "2") != lines[2], "\(language) \(lines)")
        }
        // Visible and spoken words name the item, the multiple and the limit.
        let comparison = StopRecovery.Comparison(multiple: 6.4, limit: 3)
        let decimal = 6.4.formatted(.number.locale(locale))
        for text in [InboxRecoveryStrings.comparison(comparison, bundle: bundle, locale: locale),
                     InboxRecoveryStrings.comparisonSpoken(comparison, bundle: bundle, locale: locale)] {
            #expect(text.contains(decimal) && text.contains("3") && !text.contains("%"), "\(language) \(text)")
        }
        for text in [InboxRecoveryStrings.requeue("alpha/S-23", bundle: bundle, locale: locale),
                     InboxRecoveryStrings.drop("alpha/S-23", bundle: bundle, locale: locale),
                     InboxRecoveryStrings.dropTitle("alpha/S-23", bundle: bundle, locale: locale),
                     InboxRecoveryStrings.branch("slice/23", bundle: bundle, locale: locale)] {
            #expect(text.contains("alpha/S-23") || text.contains("slice/23"), "\(language) \(text)")
            #expect(!text.contains("%"), "\(language) \(text)")
        }
        let result = try #require(try polish().results?.result(execution: execution(123)))
        let spoken = InboxRecoveryStrings.openResultSpoken(result, bundle: bundle, locale: locale)
        #expect(spoken.contains("alpha/S-23") && spoken.contains("1") && !spoken.contains("%"), "\(language) \(spoken)")
        let saved = InboxRecoveryStrings.savedResult(result, bundle: bundle, locale: locale, timeZone: .gmt)
        #expect(saved.contains("2026") && !saved.contains("%"), "\(language) \(saved)")
        // The age reads in the language, after the time, and the time alone without a moment.
        let at = try Date("2026-12-17T09:05:00Z", strategy: .iso8601)
        let raised = InboxRecoveryStrings.raised(at, age: 55 * 60, bundle: bundle, locale: locale, timeZone: .gmt)
        let bare = InboxRecoveryStrings.raised(at, age: nil, bundle: bundle, locale: locale, timeZone: .gmt)
        #expect(raised.hasPrefix(bare) && raised.count > bare.count && raised.contains("55"), "\(language) \(raised)")
    }

    // MARK: Captures

    @Test func theRecoveryStateDraws() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("polish-181-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        for (view, state) in [("polish-181", recoveryState), ("workspace-142", recoveryState),
                              ("workspace-142-empty", inboxState)] {
            let result = Capture.run(arguments: [
                "--view", view, "--state", state.path, "--appearance", "dark", "--out", folder.path, "--size", "760x900",
            ])
            #expect(result.status == 0, "\(view): \(result.error)")
        }
    }
}
