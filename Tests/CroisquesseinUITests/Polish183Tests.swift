import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI

private let longState = Repository.fixture("state/polish-183.json")
private let d70 = "decision:example/alpha:D-70"
private let d08 = "decision:example/beta:D-08"
private let legacy = "decision:example/beta:D-04"

private func snapshot(_ url: URL = longState) throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: url))
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

/// The page's width inside a window `width` points wide: the sidebar and the page's margins.
private func page(_ width: CGFloat) -> CGFloat { width - MainWindow.sidebarWidth - 44 }

/// The fixture without `ids` among its open questions, as a refresh that dropped them would read.
private func without(_ ids: Set<String>, _ state: CroisquesseinSnapshot) -> CroisquesseinSnapshot {
    var shown = state
    shown.inbox = InboxState(entries: state.inbox.entries.filter { !ids.contains($0.id) },
                             actionStatus: state.inbox.actionStatus, answered: state.inbox.answered)
    return shown
}

/// The fixture with twelve more of beta's questions, so the list scrolls in a short window.
private func crowded(_ state: CroisquesseinSnapshot) throws -> CroisquesseinSnapshot {
    var shown = state
    let base = try #require(state.inbox.entries.first { $0.id == d08 })
    let extra = (10..<22).map { number in
        InboxItem(id: "decision:example/beta:D-\(number)", kind: .deferredDecision, subject: "D-\(number)",
                  repository: "example/beta", at: base.at, reason: "Question \(number) for beta")
    }
    shown.inbox = InboxState(entries: state.inbox.entries + extra, actionStatus: state.inbox.actionStatus,
                             answered: state.inbox.answered)
    return shown
}

/// A borderless window, so the page's frames are the window's, that still takes the keyboard.
private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// Every action the page sends, so a test can prove nothing was.
@MainActor private final class Sent {
    var actions: [(InboxAction, String)] = []
}

/// `DecisionsView` live, in a real AppKit window whose content is `width` × `height`, with clicks
/// and key presses. Not a capture: it scrolls, keeps focus and keeps drafts as the window does.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let navigation: Navigation
    let sent = Sent()
    let shell: NSWindow
    let host: NSHostingView<AnyView>

    init(_ state: CroisquesseinSnapshot, navigation: Navigation = Navigation(view: Navigation.questions),
         width: CGFloat = 700, height: CGFloat = 1400) {
        self.navigation = navigation
        host = NSHostingView(rootView: AnyView(EmptyView()))
        shell = KeyWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: height),
                          styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        show(state)
        shell.setContentSize(CGSize(width: width, height: height))
        shell.makeKeyAndOrderFront(nil)
        settle()
    }

    deinit { MainActor.assumeIsolated { shell.close() } }

    /// Draws `state` in the same view, as a refresh does: the page's own state stays.
    func show(_ state: CroisquesseinSnapshot) {
        let sent = sent
        let handler: InboxActionHandler = { action, id in
            sent.actions.append((action, id))
            return nil
        }
        host.rootView = AnyView(
            DecisionsView(snapshot: state)
                .environment(\.navigation, navigation)
                .environment(\.layoutProbe, probe)
                .environment(\.inboxActionHandler, handler))
        settle()
    }

    func resize(width: CGFloat) {
        shell.setContentSize(CGSize(width: width, height: shell.contentLayoutRect.height))
        settle()
    }

    var contentSize: CGSize { shell.contentLayoutRect.size }

    func settle() {
        for _ in 0..<8 {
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

/// S-183: a long question reads at compact widths. Too narrow for the list and a readable detail
/// together, the question takes the page alone with its recommendation, consequences, discussion and
/// answer, and Back returns to its row with the keyboard on it and its unsent words kept. Resizing
/// changes the layout only. A question that has gone cannot be answered, and with none open the page
/// says so once, centred, beside the latest confirmed answers.
@Suite @MainActor struct Polish183Tests {
    // MARK: Layout

    @Test func compactWidthsShowTheQuestionAloneAndWideOnesBesideTheList() {
        for width in [700, 900] as [CGFloat] {
            #expect(DecisionsViewModel.layout(width: page(width), shown: d70, listedAt: nil) == .detail, "\(width)")
            // Back leaves the list on it; choosing again, or another question, opens the detail.
            #expect(DecisionsViewModel.layout(width: page(width), shown: d70, listedAt: .some(d70)) == .list)
            #expect(DecisionsViewModel.layout(width: page(width), shown: d08, listedAt: .some(d70)) == .detail)
            #expect(DecisionsViewModel.layout(width: page(width), shown: nil, listedAt: nil) == .list)
        }
        let wide = DecisionsViewModel.layout(width: page(1280), shown: d70, listedAt: .some(d70))
        #expect(wide == .split(list: 300, detail: page(1280) - 316))
        if case .split(_, let detail) = wide { #expect(detail >= DecisionsViewModel.readingWidth) }
        // Just below the reading width the detail goes alone.
        let edge = DecisionsViewModel.listWidth + DecisionsViewModel.gutter + DecisionsViewModel.readingWidth
        #expect(DecisionsViewModel.layout(width: edge - 1, shown: d70, listedAt: nil) == .detail)
        #expect(DecisionsViewModel.layout(width: edge, shown: d70, listedAt: nil) != .detail)
    }

    @Test(arguments: [700, 900] as [CGFloat])
    func aLongRecommendationReadsWholeBesideItsConsequencesAndControls(width: CGFloat) throws {
        let shown = Shown(try snapshot(), navigation: Navigation(view: Navigation.questions, item: d70),
                          width: page(width))
        #expect(shown.frame("decisions.list") == nil)
        let detail = try #require(shown.frame("decisions.detail"))
        #expect(detail.maxX <= page(width) + 0.5)
        let recommended = try #require(shown.frame("question.recommended.\(d70)"))
        let blocked = try #require(shown.frame("question.blocked.\(d70)"))
        let answer = try #require(shown.frame("decisions.answer.\(d70)"))
        let choose = try #require(shown.frame("inbox.choose.\(d70).keep-30"))
        // Recommendation, then what it blocks, then the answer, each inside the page.
        #expect(recommended.maxY <= blocked.minY && blocked.maxY <= answer.minY)
        for part in [recommended, blocked, answer, choose] { #expect(part.maxX <= detail.maxX + 0.5) }
        // The long option wraps inside its button: taller than a line, never wider than the page.
        #expect(choose.height > 40 && choose.width <= detail.width)
        // Back and the answer link sit above the question, one click away.
        let back = try #require(shown.frame("decisions.back"))
        let jump = try #require(shown.frame("decisions.jump.answer"))
        #expect(back.maxY <= recommended.minY && jump.maxY <= recommended.minY)
        // Nothing asked the window to grow.
        #expect(shown.contentSize.width == page(width))
    }

    @Test func aQuestionWithoutOptionsKeepsItsDiscussionApartFromItsAnswer() throws {
        let shown = Shown(try snapshot(), navigation: Navigation(view: Navigation.questions, item: legacy),
                          width: page(700))
        let discussion = try #require(shown.frame("decisions.discussion.\(legacy)"))
        let answer = try #require(shown.frame("decisions.answer.\(legacy)"))
        #expect(discussion.maxY <= answer.minY)
        #expect(shown.frame("decisions.jump.discussion") != nil && shown.frame("decisions.jump.answer") != nil)
        // A question with options has no discussion to go to.
        let options = Shown(try snapshot(), navigation: Navigation(view: Navigation.questions, item: d70),
                            width: page(700))
        #expect(options.frame("decisions.jump.discussion") == nil)
        // Wide, the links stay but Back is not needed.
        let wide = Shown(try snapshot(), navigation: Navigation(view: Navigation.questions, item: legacy),
                         width: page(1280))
        #expect(wide.frame("decisions.back") == nil && wide.frame("decisions.list") != nil)
        #expect(wide.frame("decisions.jump.discussion") != nil)
    }

    // MARK: Back

    @Test func backReturnsToTheRowWithTheKeyboardOnItAndKeepsTheDraft() throws {
        let navigation = Navigation(view: Navigation.questions, item: d70)
        let shown = Shown(try snapshot(), navigation: navigation, width: page(700))
        // Choosing an option opens it in the editor; nothing is sent.
        #expect(shown.click("inbox.choose.\(d70).keep-30"))
        #expect(shown.frame("inbox.editor.\(d70)") != nil)
        #expect(shown.command("["))
        #expect(shown.frame("decisions.detail") == nil)
        let row = try #require(shown.frame("decisions.row.\(d70)"))
        let list = try #require(shown.frame("decisions.list"))
        #expect(list.contains(CGPoint(x: row.midX, y: row.midY)))
        #expect(shown.frame("decisions.focus.\(d70)") != nil)
        #expect(navigation.item == d70)
        // The same row opens again, with its draft as it was.
        #expect(shown.click("decisions.row.\(d70)"))
        #expect(shown.frame("decisions.detail") != nil)
        #expect(shown.frame("inbox.editor.\(d70)") != nil)
        #expect(shown.sent.actions.isEmpty)
        // Another question has its own, empty, draft.
        #expect(shown.click("decisions.back"))
        #expect(shown.click("decisions.row.\(d08)"))
        #expect(shown.frame("inbox.editor.\(d08)") == nil)
    }

    @Test func backScrollsALongListToTheRowItLeft() throws {
        let state = try crowded(try snapshot())
        let last = "decision:example/beta:D-21"
        let shown = Shown(state, navigation: Navigation(view: Navigation.questions, item: last),
                          width: page(700), height: 420)
        #expect(shown.click("decisions.back"))
        let list = try #require(shown.frame("decisions.list"))
        let row = try #require(shown.frame("decisions.row.\(last)"))
        // The last of sixteen rows, in view inside a short list.
        #expect(list.minY <= row.minY && row.maxY <= list.maxY + 1)
        #expect(shown.frame("decisions.focus.\(last)") != nil)
    }

    @Test func theArrowsMoveBetweenQuestionsInListOrder() throws {
        let model = DecisionsViewModel(snapshot: try snapshot())
        #expect(model.listed == [d70, "decision:example/alpha:D-71", legacy, d08])
        #expect(model.neighbour(of: d70, by: 1) == "decision:example/alpha:D-71")
        #expect(model.neighbour(of: legacy, by: -1) == "decision:example/alpha:D-71")
        #expect(model.neighbour(of: d70, by: -1) == nil && model.neighbour(of: d08, by: 1) == nil)
        #expect(model.neighbour(of: nil, by: 1) == d70 && model.neighbour(of: nil, by: -1) == d08)
    }

    // MARK: Resizing

    @Test func resizingChangesOnlyTheLayoutAndKeepsTheDraft() throws {
        let navigation = Navigation(view: Navigation.questions, item: d70)
        let shown = Shown(try snapshot(), navigation: navigation, width: page(1280), height: 900)
        #expect(shown.frame("decisions.list") != nil)
        #expect(shown.click("inbox.choose.\(d70).keep-30"))
        for width in [page(900), page(700), page(1280), page(700)] {
            shown.resize(width: width)
            #expect(shown.contentSize.width == width, "\(width)")
            #expect(shown.frame("inbox.editor.\(d70)") != nil, "\(width)")
            #expect((shown.frame("decisions.list") != nil) == (width == page(1280)), "\(width)")
        }
        #expect(shown.sent.actions.isEmpty)
        #expect(navigation.item == d70)
    }

    // MARK: Removed questions

    @Test func aRemovedQuestionIsNamedAndCannotBeAnswered() throws {
        let state = try snapshot()
        let navigation = Navigation(view: Navigation.questions, item: d70)
        let shown = Shown(state, navigation: navigation, width: page(700))
        #expect(shown.click("inbox.choose.\(d70).keep-30"))
        // The source stops listing it while it is open with a ruling ready.
        shown.show(without([d70], state))
        #expect(shown.frame("decisions.removed") != nil)
        #expect(shown.frame("inbox.editor.\(d70)") == nil && shown.frame("decisions.answer.\(d70)") == nil)
        #expect(shown.frame("decisions.jump.answer") == nil && shown.frame("decisions.back") != nil)
        #expect(shown.frame("decisions.removed.answer") == nil)
        #expect(shown.sent.actions.isEmpty)
        // It never gives way to another question, even the one last opened.
        navigation.open(question: legacy)
        navigation.show(Navigation.questions, item: d70)
        let model = DecisionsViewModel(snapshot: without([d70], state))
        #expect(model.selected(item: navigation.item, request: navigation.request) == nil)
        let removed = try #require(model.removed(item: d70))
        #expect(removed.decision == "D-70" && removed.project == "example/alpha" && removed.answer == nil)
        #expect(DecisionsCompactStrings.removed(removed, bundle: try localisation("en"))
            == "D-70 in example/alpha is no longer open")
        #expect(model.removed(item: legacy) == nil && model.removed(item: nil) == nil)
        #expect(model.shown(item: d70, request: legacy) == d70)
    }

    @Test func aQuestionAnsweredElsewhereOpensItsAnswer() throws {
        var state = without([d70], try snapshot())
        let template = try #require(state.inbox.answered.first)
        let entry = try #require(try snapshot().inbox.entries.first { $0.id == d70 })
        let answer = AnsweredQuestion(entry: entry, question: template.question, ruling: "Keep 90 days",
                                      answeredAt: template.answeredAt.addingTimeInterval(7200),
                                      confirmedAt: template.confirmedAt.addingTimeInterval(7200))
        state.inbox = InboxState(entries: state.inbox.entries, answered: [answer] + state.inbox.answered)
        let navigation = Navigation(view: Navigation.questions, item: d70)
        let shown = Shown(state, navigation: navigation, width: page(1280))
        #expect(shown.frame("decisions.removed") != nil && shown.frame("decisions.list") != nil)
        #expect(shown.click("decisions.removed.answer"))
        #expect(navigation.item == answer.id)
        #expect(DecisionsViewModel(snapshot: state).showsAnswered(item: navigation.item))
        // Answered records stay as they were.
        #expect(DecisionsViewModel(snapshot: state).answered.count == 3)
    }

    // MARK: Idle

    @Test func noOpenQuestionsSaysSoOnceCentredBesideTheLatestAnswers() throws {
        let state = try snapshot()
        let idle = without(Set(state.inbox.entries.map(\.id)), state)
        let model = DecisionsViewModel(snapshot: idle)
        #expect(model.isIdle && model.recent.count == 2)
        let navigation = Navigation(view: Navigation.questions)
        let shown = Shown(idle, navigation: navigation, width: page(900), height: 800)
        let idlePage = try #require(shown.frame("decisions.idle"))
        let title = try #require(shown.frame("decisions.idle.title"))
        #expect(abs(title.midX - idlePage.midX) < 1)
        // Said once: no open count beside the page's title.
        #expect(shown.frame("decisions.count") == nil)
        #expect(model.recent.allSatisfy { shown.frame("decisions.recent.\($0.id)") != nil })
        let first = try #require(model.recent.first)
        #expect(shown.click("decisions.recent.\(first.id)"))
        #expect(navigation.item == first.id)
        // Show all answered opens the Answered list.
        let again = Shown(idle, width: page(700), height: 800)
        #expect(again.click("decisions.answered.all"))
        #expect(again.frame("decisions.idle") == nil && again.frame("decisions.count") != nil)
    }

    @Test func noOpenQuestionsAndNoAnswersSaysSoHonestly() throws {
        var state = try snapshot()
        state.inbox = InboxState()
        let model = DecisionsViewModel(snapshot: state)
        #expect(model.isIdle && model.recent.isEmpty)
        let shown = Shown(state, width: page(700), height: 600)
        #expect(shown.frame("decisions.idle") != nil && shown.frame("decisions.answered.all") == nil)
        // Five answers list only the latest three.
        var many = try snapshot()
        let base = try #require(many.inbox.answered.first)
        many.inbox = InboxState(answered: (0..<5).map { index in
            AnsweredQuestion(entry: base.entry, question: base.question, ruling: "Ruling \(index)",
                             answeredAt: base.answeredAt.addingTimeInterval(Double(-index) * 60),
                             confirmedAt: base.confirmedAt.addingTimeInterval(Double(-index) * 60))
        })
        #expect(DecisionsViewModel(snapshot: many).recent.map(\.ruling) == ["Ruling 0", "Ruling 1", "Ruling 2"])
    }

    // MARK: Words

    @Test func theCatalogueHoldsExactlyTheLanesKeys() throws {
        let table = Repository.url("Sources/CroisquesseinUI/Resources/PolishFollowup.xcstrings")
        let catalogue = try JSONSerialization.jsonObject(with: Data(contentsOf: table)) as? [String: Any]
        let strings = try #require(catalogue?["strings"] as? [String: Any])
        #expect(DecisionsCompactStrings.keys.allSatisfy { strings[$0] != nil })
        #expect(Set(PolishFollowupStrings.keys).isSuperset(of: DecisionsCompactStrings.keys))
    }

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func compactDecisionsReadInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let locale = Locale(identifier: language)
        let plain = DecisionsCompactStrings.keys.filter { !DecisionsCompactStrings.counted.contains($0) }
            .map { DecisionsCompactStrings.text($0, bundle: bundle) }
        #expect(plain.allSatisfy { !$0.isEmpty && !$0.hasPrefix("followup.") })
        #expect(Set(plain).count == plain.count)
        let counted = [0, 1, 2].map { DecisionsCompactStrings.recent($0, bundle: bundle, locale: locale) }
        #expect(counted.allSatisfy { !$0.isEmpty && !$0.hasPrefix("followup.") && !$0.contains("%") })
        #expect(!counted[0].contains("0") && counted[2].contains("2") && Set(counted).count == 3)
        let removed = RemovedQuestion(id: d70, answer: nil)
        let title = DecisionsCompactStrings.removed(removed, bundle: bundle)
        #expect(title.contains("D-70") && title.contains("example/alpha") && !title.contains("%"))
        // Back's visible and spoken labels differ, and the spoken one says where it goes.
        #expect(DecisionsCompactStrings.text("followup.decisions.back", bundle: bundle)
            != DecisionsCompactStrings.text("followup.decisions.back.spoken", bundle: bundle))
    }
}
