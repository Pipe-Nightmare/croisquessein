import AppKit
import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let alpha = "example/alpha"
/// polish-181.json's runaway stop of alpha's S-23, whose saved result is attempt 123.
private let stop = "item:alpha/S-23"

private func state(_ name: String) throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/\(name).json")))
}

/// workspace-150.json's queue with `inbox`'s requests and results, so Projects draws a result's
/// inspector beside a list (polish-181.json and recovery-196.json hold no queue).
private func window(_ inbox: CroisquesseinSnapshot) throws -> CroisquesseinSnapshot {
    var window = try state("workspace-150")
    window.inbox = inbox.inbox
    window.results = inbox.results
    return window
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// The fixtures' attempt `number`'s execution.
private func execution(_ number: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", number) }

/// Workspace memory kept in the test.
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}

/// `view` for `navigation` in a real AppKit window of `size`, laid out until it settles.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView

    init(_ view: some View, _ navigation: Navigation, size: CGSize) {
        let root = view.frame(width: size.width, height: size.height)
            .environment(\.navigation, navigation)
            .environment(\.layoutProbe, probe)
            .environment(\.timeZone, TimeZone(identifier: "UTC")!)
        let host = NSHostingView(rootView: AnyView(root))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        shell.setContentSize(size)
        self.host = host
        // A window that is not ordered in takes no clicks; it need not be key or in an active app.
        shell.orderFront(nil)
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

    func close() { shell.close() }
}

/// S-196: Back from a result returns to where it was opened from, by the button and by Command-[:
/// Metrics' evidence in Activity at the followed link, in view, then the figure; an Inbox request,
/// or a notice when that request has gone, never a neighbour; and a result opened directly keeps
/// no way back to an unrelated request.
@Suite(.timeLimit(.minutes(2))) @MainActor struct Recovery196Tests {
    // MARK: Metrics → Activity → result

    @Test func metricsEvidenceFollowedToAResultReturnsToTheLinkThenTheFigure() throws {
        let traced = try state("polish-180")
        let trace = try #require(MetricsViewModel(snapshot: traced, place: MetricsPlace(days: 7)).traces[.claudeCode])
        for (index, size) in [CGSize(width: 700, height: 360), CGSize(width: 760, height: 360)].enumerated() {
            let host = "recovery-196-metrics-\(index)"
            defer { ActivityMemory.shared.keep(ActivityPlace(), host: host, link: nil) }
            let navigation = Navigation(view: Navigation.metrics)
            navigation.attach(host: host, store: MemoryStore())
            MetricsViewModel.open(trace.evidence, at: trace.place, in: navigation)
            let link = try #require(navigation.item)
            let filter = Navigation.activityFilter(in: link)
            let model = ActivityModel(snapshot: traced, filter: filter)
            let attempt = try #require(model.projects.flatMap(\.items).first { $0.item == "alpha/S-121" }?.attempts.first)
            let anchor = ActivityPlace.anchor(attempt: attempt.execution)

            // The result is followed from its own View result in the window.
            let activity = Shown(DecisionLogView(snapshot: traced), navigation, size: CGSize(width: size.width, height: 2400))
            #expect(activity.click("activity.link.\(anchor)"), "\(size)")
            activity.close()
            #expect(navigation.view == Navigation.projects && navigation.item == Navigation.resultKey(attempt.execution))
            #expect(navigation.returnsFromResult?.view == Navigation.activity, "\(size)")
            let kept = try #require(ActivityMemory.shared.place(host: host, link: link), "\(size)")
            #expect(kept.followed == anchor && kept.filter == filter, "\(size)")

            // Command-[ in the result returns to the same filtered evidence, still with Back to Metrics.
            let projects = Shown(ProjectsView(snapshot: traced), navigation, size: CGSize(width: 1400, height: 900))
            #expect(projects.frame("result.back") != nil, "\(size)")
            #expect(projects.command("["), "\(size)")
            projects.close()
            #expect(navigation.view == Navigation.activity && navigation.item == link, "\(size)")
            #expect(navigation.activityReturn == Navigation.metrics, "\(size)")
            #expect(ActivityMemory.shared.place(host: host, link: navigation.item) == kept, "\(size)")

            // Reopened, the followed link's timeline is open and the link is scrolled into the window,
            // whose sidebar-less page still fits, every card inside its width.
            let back = Shown(DecisionLogView(snapshot: traced), navigation, size: size)
            defer { back.close() }
            let followed = try #require(back.frame("activity.link.\(anchor)"), "\(size)")
            #expect(followed.minY >= 0 && followed.maxY <= size.height, "\(size) \(followed)")
            for group in model.projects.flatMap(\.items) {
                let card = try #require(back.frame("activity.item.\(group.id)"), "\(size) \(group.item)")
                #expect(card.maxX <= size.width + 0.5, "\(size) \(card)")
            }
            // Then Command-[ returns to the contributing figure.
            #expect(back.command("["), "\(size)")
            #expect(navigation.view == Navigation.metrics && navigation.metricsPlace == trace.place, "\(size)")
        }
    }

    @Test func aFollowedLinkKeepsItsTimelineOpenUntilThePersonClosesIt() throws {
        let traced = try state("polish-180")
        let model = ActivityModel(snapshot: traced)
        let group = try #require(model.projects.flatMap(\.items).first { $0.item == "alpha/S-121" })
        let attempt = try #require(group.attempts.first)
        var place = ActivityPlace()
        let closedByDefault = !place.isOpen(group, in: model)
        place.follow(link: ActivityPlace.anchor(attempt: attempt.execution))
        #expect(place.isOpen(group, in: model))
        if closedByDefault {
            place.toggle(item: group, in: model)
            #expect(!place.isOpen(group, in: model))
        }
        // An event's anchor is the id its row scrolls to; an anchor names only its own item.
        let event = try #require(group.events.first)
        #expect(ActivityPlace.anchor(event: event.id) == "activity.\(event.id)")
        #expect(ActivityPlace.holds(group, anchor: ActivityPlace.anchor(event: event.id)))
        #expect(!ActivityPlace.holds(group, anchor: ActivityPlace.anchor(attempt: "elsewhere")))
        // Kept while away, as the rest of the place is.
        #expect(place.kept.followed == place.followed)
    }

    // MARK: Inbox → saved result

    @Test func aSavedResultReturnsToItsRequestWithFocusOnItsButton() throws {
        let inbox = try state("polish-181")
        // Selected, so the Inbox scrolls its row into the window to be clicked.
        let navigation = Navigation(view: Navigation.inbox, item: stop)
        let list = Shown(InboxView(snapshot: inbox), navigation, size: CGSize(width: 900, height: 700))
        #expect(list.click("inbox.openResult.\(stop)"))
        list.close()
        #expect(navigation.view == Navigation.projects && navigation.item == Navigation.resultKey(execution(123)))
        #expect(navigation.returnsFromResult?.request == stop && navigation.returnsFromResult?.surface == false)

        let projects = Shown(ProjectsView(snapshot: try window(inbox)), navigation, size: CGSize(width: 1400, height: 900))
        #expect(projects.frame("result.back") != nil)
        #expect(projects.command("["))
        projects.close()
        #expect(navigation.view == Navigation.inbox && navigation.item == nil && navigation.request == stop)
        let back = try #require(navigation.inboxReturn)
        #expect(back == Navigation.InboxReturn(request: stop, execution: execution(123), project: alpha, surface: false))
        // Focus goes to the button that opened the result; the request is ringed, no notice.
        let returned = try #require(InboxViewModel(snapshot: inbox).returned(back))
        #expect(returned == .present(back) && returned.focus == stop)
        let shown = Shown(InboxView(snapshot: inbox), navigation, size: CGSize(width: 900, height: 700))
        defer { shown.close() }
        #expect(shown.frame("inbox.ring.\(stop)") != nil && shown.frame("inbox.returned") == nil)
        // A result the request's own Open showed focuses that Open instead.
        let surfaced = Navigation.InboxReturn(request: stop, execution: execution(123), project: alpha, surface: true)
        #expect(InboxViewModel(snapshot: inbox).returned(surfaced)?.focus == InboxRow.openFocusID(stop))
        // Leaving the Inbox forgets it.
        navigation.show(Navigation.overview)
        #expect(navigation.inboxReturn == nil)
    }

    @Test func aRequestThatLeftWhileItsResultWasOpenIsSaidWithoutSelectingANeighbour() throws {
        let before = try state("polish-181")
        let after = try state("recovery-196")
        #expect(InboxViewModel(snapshot: after).entries.allSatisfy { $0.id != stop })
        let navigation = Navigation(view: Navigation.inbox)
        navigation.open(savedResult: execution(123), request: stop, project: alpha)
        let projects = Shown(ProjectsView(snapshot: try window(after)), navigation, size: CGSize(width: 1400, height: 900))
        #expect(projects.command("["))
        projects.close()
        let back = try #require(navigation.inboxReturn)
        #expect(InboxViewModel(snapshot: after).returned(back) == .gone(back))
        #expect(InboxViewModel(snapshot: after).returned(back)?.focus == InboxReturnNotice.focusID)
        #expect(InboxViewModel(snapshot: before).returned(nil) == nil)

        let shown = Shown(InboxView(snapshot: after), navigation, size: CGSize(width: 900, height: 700))
        #expect(shown.frame("inbox.returned") != nil && shown.frame("inbox.returned.open") != nil)
        // Nothing is ringed or selected in the request's place.
        for entry in InboxViewModel(snapshot: after).entries {
            #expect(shown.frame("inbox.ring.\(entry.id)") == nil, "\(entry.id)")
        }
        #expect(navigation.item == nil)
        // The notice offers the result again, which returns here the same way.
        #expect(shown.click("inbox.returned.open"))
        shown.close()
        #expect(navigation.view == Navigation.projects && navigation.returnsFromResult?.request == stop)
        navigation.returnFromResult()
        #expect(navigation.inboxReturn == back)
        // Dismissed, the notice goes and the Inbox stays as it is.
        let again = Shown(InboxView(snapshot: after), navigation, size: CGSize(width: 900, height: 700))
        defer { again.close() }
        #expect(again.click("inbox.returned.dismiss"))
        #expect(navigation.inboxReturn == nil && navigation.view == Navigation.inbox)
        #expect(again.frame("inbox.returned") == nil)
    }

    @Test func theGoneNoticeDrawsAsACaptureInBothAppearances() throws {
        #expect(ViewCatalog.names.contains("recovery-196"))
        #expect(!ViewCatalog.mainViews.map(\.name).contains("recovery-196"))
        let after = try state("recovery-196")
        for appearance in [CaptureAppearance.light, .dark] {
            #expect(Capture.render(view: "recovery-196", snapshot: after, appearance: appearance,
                                   size: CGSize(width: 1280, height: 800)) != nil, "\(appearance)")
        }
        let navigation = Navigation.recovery196()
        #expect(navigation.view == Navigation.inbox && navigation.inboxReturn?.request == stop)
    }

    // MARK: Direct openings

    @Test func aResultOpenedDirectlyKeepsNoWayBackToAnUnrelatedRequest() throws {
        let inbox = try state("polish-181")
        let navigation = Navigation(view: Navigation.inbox)
        navigation.open(savedResult: execution(123), request: stop, project: alpha)
        navigation.returnFromResult()
        #expect(navigation.request == stop)
        // With the Inbox showing, a result opened by anything but one of its requests is direct.
        navigation.open(result: execution(241), project: alpha)
        #expect(navigation.returnsFromResult == nil)
        navigation.returnFromResult()
        #expect(navigation.view == Navigation.projects)
        // A notification's result is direct too, from the Inbox or from Metrics' evidence.
        navigation.show(Navigation.inbox)
        let closed = NotificationMessage.Destination(
            view: Navigation.inbox, item: "item:alpha/S-99",
            target: .init(surface: InboxTarget.Surface.result.rawValue, project: alpha, subject: "alpha/S-41",
                          attempt: execution(241)))
        navigation.open(notification: closed, in: inbox)
        #expect(navigation.item == Navigation.resultKey(execution(241)) && navigation.returnsFromResult == nil)
        navigation.openActivity(DecisionLogFilter(item: "alpha/S-41"))
        navigation.open(notification: closed, in: inbox)
        #expect(navigation.returnsFromResult == nil && navigation.heldActivity == nil)
        // A request's own Open records its request and that Open opened it.
        navigation.show(Navigation.inbox)
        navigation.open(InboxTarget(surface: .result, request: "item:alpha/S-41", project: alpha,
                                    subject: "alpha/S-41", attempt: execution(241)))
        #expect(navigation.returnsFromResult?.request == "item:alpha/S-41" && navigation.returnsFromResult?.surface == true)
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func theGoneNoticeReadsInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let english = try localisation("en")
        for key in InboxReturnStrings.keys {
            let text = InboxReturnStrings.text(key, bundle: bundle)
            #expect(!text.isEmpty && text != key, "\(language) \(key)")
            if language != "en" {
                #expect(text != InboxReturnStrings.text(key, bundle: english), "\(language) \(key)")
            }
        }
        let named = InboxReturnStrings.gone("alpha/S-23", bundle: bundle)
        #expect(named.contains("alpha/S-23") && !named.contains("%"), "\(language) \(named)")
        #expect(InboxReturnStrings.gone(nil, bundle: bundle) == InboxReturnStrings.text("recovery.inbox.gone.unnamed", bundle: bundle))
        #expect(InboxReturnStrings.gone("", bundle: bundle) == InboxReturnStrings.gone(nil, bundle: bundle))
    }
}
