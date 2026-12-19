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
/// Alpha's S-204: only a title, waiting on beta's held S-202 while alpha shows its own S-202.
private let titleOnly = "alpha/S-204"
/// Alpha's S-201: no prose, criteria or files, but a web address for its record.
private let linked = "alpha/S-201"
/// Alpha's S-202: prose only, its criteria and files still to come.
private let partial = "alpha/S-202"
/// Beta's S-202: held, with a title longer than any line.
private let held = "beta/S-202"
/// Alpha's S-203: waiting on a ruling, the longest status there is.
private let ruling = "alpha/S-203"
/// workspace-133.json with S-170's rows added: title-only, linked, partial, held and a ruling.
private func polish() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/polish-170.json")))
}
private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}
@MainActor private final class MemoryStore: WorkspaceMemoryStore {
    var hosts: [String: WorkspaceMemory] = [:]
    func load(host: String) -> WorkspaceMemory { hosts[host] ?? WorkspaceMemory() }
    func save(_ memory: WorkspaceMemory, host: String) { hosts[host] = memory }
}
/// The window's navigation on all projects, with `item` searched for and selected so its row is shown.
@MainActor private func opened(_ item: String, search: String? = nil) -> Navigation {
    let navigation = Navigation()
    navigation.attach(host: "Studio", store: MemoryStore())
    navigation.search = search ?? String(item.split(separator: "/").last ?? "")
    ProjectsView.selection(in: navigation).wrappedValue = item
    return navigation
}
/// Projects in a real AppKit window of `size`, laid out until it settles.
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
/// The width a status needs to draw its symbol and whole word on one line.
@MainActor private func wholeWidth(_ status: BoardStatus) -> CGFloat {
    NSHostingView(rootView: StatusLine(status: status).fixedSize()).fittingSize.width
}
/// The content of a 900 by 450 window beside the sidebar, and of a 1920 by 1080 one.
private let small = CGSize(width: 727, height: 398)
private let large = CGSize(width: 1747, height: 1028)
/// S-170: the full supplied title and status stay readable whatever the source left out. An item
/// with only its title shows one notice with the reason and any source below the next step;
/// partial and complete items keep every section; status and actions wrap before either clips.
@Suite @MainActor struct Polish170Tests {
    // MARK: Title only
    @Test func onlyATitleShowsOneNoticeWithItsReasonAndSourceBelowTheNextStep() throws {
        let state = try polish()
        let english = try localisation("en")
        // Title-only: no prose, criteria or files, whatever the source said about the brief.
        let none = try #require(ItemInspectorModel(snapshot: state, item: titleOnly))
        let link = try #require(ItemInspectorModel(snapshot: state, item: linked))
        let locator = try #require(ItemInspectorModel(snapshot: state, item: "alpha/H-7"))
        let rejected = try #require(ItemInspectorModel(snapshot: state, item: "beta/B-9"))
        let empty = try #require(ItemInspectorModel(snapshot: state, item: "alpha/S-134"))
        #expect([none, link, locator, rejected, empty].allSatisfy { $0.isTitleOnly })
        #expect(none.brief == .none && none.source == nil)
        #expect(link.brief == .emptyAtSource && link.source == "https://example.com/alpha/briefs/S-201")
        let address = try #require(link.source)
        #expect(ItemInspectorModel.webAddress(address)?.host == "example.com")
        #expect(ItemInspectorModel.webAddress("ISSUES.md#h-7") == nil && ItemInspectorModel.webAddress("https:") == nil)
        #expect(PolishProjectsStrings.titleOnlyReason(none.brief, bundle: english)
                == "The source supplied no brief, completion criteria, files or source for this item.")
        #expect(PolishProjectsStrings.titleOnlyReason(link.brief, bundle: english)
                == "The source has no brief text, completion criteria or files for this item.")
        #expect(PolishProjectsStrings.titleOnlyReason(locator.brief, bundle: english).hasPrefix("The source names where"))
        #expect(PolishProjectsStrings.titleOnlyReason(rejected.brief, bundle: english)
                == WorkspaceStrings.text("workspace.inspector.detail.mismatchedDetail", bundle: english))
        // Partial and complete content stay as written, section by section.
        let part = try #require(ItemInspectorModel(snapshot: state, item: partial))
        let full = try #require(ItemInspectorModel(snapshot: state, item: "alpha/S-133"))
        let criteriaOnly = try #require(ItemInspectorModel(snapshot: state, item: held))
        #expect(!part.isTitleOnly && part.criteria.isEmpty && part.files.isEmpty)
        #expect(part.brief == .prose("Only the prose has been written so far. The criteria and the files it may change follow in a later revision."))
        #expect(!full.isTitleOnly && !criteriaOnly.isTitleOnly)
        // The title is the source's own, never shortened or written in.
        for model in [none, link, part, criteriaOnly] {
            let row = try #require(state.queue.items.first { $0.id == model.id })
            #expect(model.title == row.title && !model.title.hasSuffix("…"))
        }
        // Drawn at both sizes: the next step, then the notice; no notice for partial content.
        for size in [small, large] {
            let window = Shown(state, opened(titleOnly), size: size)
            defer { window.close() }
            let next = try #require(window.frame("inspector.next"), "\(window.names)")
            let notice = try #require(window.frame("inspector.titleOnly"), "\(window.names)")
            let title = try #require(window.frame("inspector.title"))
            #expect(title.maxY <= next.minY && next.maxY <= notice.minY, "\(title) \(next) \(notice)")
            #expect(window.frame("inspector.titleOnly.source") == nil)
            let source = Shown(state, opened(linked), size: size)
            defer { source.close() }
            let face = try #require(source.frame("inspector.titleOnly.source"), "\(source.names)")
            let box = try #require(source.frame("inspector.titleOnly"))
            #expect(face.width > 0 && box.contains(face))
            let content = Shown(state, opened(partial), size: size)
            defer { content.close() }
            #expect(content.frame("inspector.title") != nil && content.frame("inspector.titleOnly") == nil,
                    "\(content.names)")
        }
    }
    // MARK: 900 by 450
    @Test func aNarrowWindowWrapsBeforeAStatusOrTargetClips() throws {
        let state = try polish()
        let english = try localisation("en")
        // Next names beta first, as one unit, where alpha also has an S-202.
        let trace = try #require(ItemTraceModel(snapshot: state, item: titleOnly))
        #expect(trace.sharedNumbers.contains("S-202") && !trace.sharedNumbers.contains("S-204"))
        let step = try #require(trace.nextStep)
        guard case .waitFor(let target) = step else { Issue.record("\(step)"); return }
        #expect(target.id == held && target.status == .held)
        let projects = ProjectsListModel(snapshot: state).projects
        #expect(WorkspaceStrings.nextStep(step, among: projects, shared: trace.sharedNumbers, bundle: english)
                == "Wait for beta\u{00A0}S-202: Held")
        #expect(WorkspaceStrings.nextTarget(target, among: projects, shared: trace.sharedNumbers, bundle: english)
                == "beta\u{00A0}S-202")
        // A number no other project shows keeps its usual words.
        #expect(WorkspaceStrings.nextStep(step, among: projects, bundle: english)
                == "Wait for S-202 in beta: Held")
        // Drawn at 900 by 450: every status whole and inside its row or inspector, Next's target whole.
        for (item, status) in [(ruling, BoardStatus.waitingOnDecision), (held, .held), (titleOnly, .waitingOnItem)] {
            let window = Shown(state, opened(item), size: small)
            defer { window.close() }
            let inspector = try #require(window.frame("inspector"), "\(window.names)")
            let shown = try #require(window.frame("inspector.status"), "\(window.names)")
            let number = try #require(window.frame("inspector.number"))
            #expect(shown.width >= wholeWidth(status) - 0.5 && inspector.contains(shown), "\(item) \(shown) \(inspector)")
            #expect(shown.minX >= number.maxX || shown.minY >= number.maxY, "\(item) \(shown) \(number)")
            let row = try #require(window.frame("row.\(item)"), "\(window.names)")
            let rowStatus = try #require(window.frame("row.\(item).status"), "\(window.names)")
            #expect(rowStatus.width >= wholeWidth(status) - 0.5 && row.contains(rowStatus), "\(item) \(rowStatus) \(row)")
            if item == titleOnly {
                let follow = try #require(window.frame("inspector.next.follow"), "\(window.names)")
                let next = try #require(window.frame("inspector.next"))
                #expect(next.contains(follow), "\(follow) \(next)")
            }
        }
    }
    // MARK: 1920 wide
    @Test func aWideWindowWrapsALongTitleWithinAReadingWidth() throws {
        let state = try polish()
        let model = try #require(ItemInspectorModel(snapshot: state, item: held))
        #expect(model.title.count > 200)
        let window = Shown(state, opened(held), size: large)
        defer { window.close() }
        let title = try #require(window.frame("inspector.title"), "\(window.names)")
        let inspector = try #require(window.frame("inspector"))
        let status = try #require(window.frame("inspector.status"))
        // Several lines, inside the inspector and no wider than a comfortable line.
        #expect(title.height > 50 && title.width <= ItemInspector.readingWidth + 0.5 && inspector.contains(title),
                "\(title) \(inspector)")
        #expect(status.width >= wholeWidth(.held) - 0.5)
        // The list beside it still shows its two lines and its whole status.
        let row = try #require(window.frame("row.\(held)"))
        let rowStatus = try #require(window.frame("row.\(held).status"))
        #expect(row.contains(rowStatus) && rowStatus.width >= wholeWidth(.held) - 0.5)
    }
    // MARK: Words
    @Test func everyNewLabelIsInFiveLanguagesWithZeroOneAndManyCounts() throws {
        let state = try polish()
        let trace = try #require(ItemTraceModel(snapshot: state, item: titleOnly))
        guard case .waitFor(let target)? = trace.nextStep else { Issue.record("no next step"); return }
        let projects = ProjectsListModel(snapshot: state).projects
        for locale in ["en", "es", "de", "fr", "ja"] {
            let bundle = try localisation(locale)
            let words = Locale(identifier: locale)
            for key in PolishProjectsStrings.briefKeys {
                #expect(PolishProjectsStrings.text(key, bundle: bundle) != key, "\(locale) \(key)")
            }
            let reasons = [ItemInspectorModel.Brief.none, .emptyAtSource, .locatorOnly("ISSUES.md#h-7"),
                           .rejected(.malformedDetail)].map { PolishProjectsStrings.titleOnlyReason($0, bundle: bundle) }
            #expect(Set(reasons).count == 4 && !reasons.joined().contains("projects.")
                    && !reasons.joined().contains("workspace."), "\(locale) \(reasons)")
            let target = PolishProjectsStrings.nextTarget(target, among: projects, bundle: bundle)
            #expect(target == "beta\u{00A0}S-202", "\(locale) \(target)")
            let step = try #require(trace.nextStep)
            let spoken = WorkspaceStrings.nextStep(step, among: projects,
                                                   shared: trace.sharedNumbers, bundle: bundle)
            #expect(spoken.contains("beta\u{00A0}S-202") && !spoken.contains("%"), "\(locale) \(spoken)")
            // The counts the sections the notice replaces would show: zero, one and many.
            for count in [WorkspaceStrings.criteria, WorkspaceStrings.files] {
                let forms = [0, 1, 3].map { count($0, bundle, words) }
                #expect(Set(forms).count == 3 && forms[2].contains("3") && !forms.joined().contains("%"),
                        "\(locale) \(forms)")
            }
        }
        let english = try localisation("en")
        #expect(PolishProjectsStrings.text("projects.titleOnly", bundle: english) == "Only the title was supplied")
    }
    // MARK: Capture
    @Test func thePolishCaptureDrawsTheNoticeBelowNextStep() throws {
        let entry = try #require(ViewCatalog.entry(named: "polish-170"))
        for size in [small, large] {
            let window = Shown(try polish(), nil, size: size, capture: true, view: AnyView(entry.makeView(try polish())))
            defer { window.close() }
            let next = try #require(window.frame("inspector.next"), "\(window.names)")
            let notice = try #require(window.frame("inspector.titleOnly"), "\(window.names)")
            #expect(next.maxY <= notice.minY)
        }
    }
}
