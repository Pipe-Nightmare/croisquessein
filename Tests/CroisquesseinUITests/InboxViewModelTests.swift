import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

@MainActor @Suite struct InboxViewModelTests {
    @Test func theInboxAndMenuUseTheSameSnapshotAndDrawTheirEvidence() throws {
        let state = Repository.fixture("state/inbox-all.json")
        let snapshot = try CroisquesseinSnapshot.decode(from: Data(contentsOf: state))
        let model = InboxViewModel(inbox: snapshot.inbox)
        let menu = MenuBarGlance(snapshot: snapshot)
        #expect(menu.inboxCount == model.entries.count)
        #expect(menu.state == .needsAttention)
        #expect(MenuBarIconState(snapshot: snapshot) == .needsAttention)
        #expect(MenuBarGlance(snapshot: .empty).inboxCount == 0)
        #expect(MenuBarGlance(snapshot: .empty).state == .idle)
        #expect(model.entries.filter(model.needsAttention).map(\.subject) == ["D-18"])
        #expect(ViewCatalog.mainViews.contains { $0.name == "inbox" })

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("inbox-render-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        for (view, size) in [("inbox", "1024x870"), ("menubar", "420x440")] {
            let result = Capture.run(arguments: [
                "--view", view, "--state", state.path, "--appearance", "dark", "--out", folder.path, "--size", size,
            ])
            #expect(result.status == 0, "\(result.error)")
            #expect(result.written == folder.appendingPathComponent("\(view)-dark.png"))
        }
        let empty = Capture.run(arguments: [
            "--view", "inbox", "--state", Repository.fixture("state/empty.json").path,
            "--appearance", "light", "--out", folder.path, "--size", "430x250",
        ])
        #expect(empty.status == 0, "\(empty.error)")
    }

    @Test func candidateShowsItsEvidenceWithoutAnAttentionRole() throws {
        let fixture = Repository.fixture("state/inbox-candidate.json")
        let snapshot = try CroisquesseinSnapshot.decode(from: Data(contentsOf: fixture))
        let model = InboxViewModel(inbox: snapshot.inbox)
        let entry = try #require(model.entries.first)
        #expect(entry.kind.symbol == "lightbulb")
        #expect(entry.kind.word() != "inbox.kind.improvementCandidate")
        #expect(entry.sightingCount == 3)
        #expect(entry.lastOutput?.contains("S-912") == true)
        #expect(!model.needsAttention(entry))
    }

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func everyKindHasADistinctSymbolAndLocalisedWordsAndCounts(language: String) throws {
        let bundle = try #require(Bundle.module.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
        let locale = Locale(identifier: language)
        let kinds = InboxItem.Kind.allCases
        #expect(Set(kinds.map(\.symbol)).count == kinds.count)
        let words = kinds.map { $0.word(bundle: bundle) }
        #expect(Set(words).count == kinds.count)
        #expect(words.allSatisfy { !$0.isEmpty && !$0.hasPrefix("inbox.") })
        let sightings = [1, 3].map { InboxStrings.sightings($0, bundle: bundle, locale: locale) }
        #expect(zip(sightings, [1, 3]).allSatisfy { $0.contains(String($1)) })
        if language != "ja" {
            #expect(sightings[0].replacingOccurrences(of: "1", with: "3") != sightings[1])
        }
        let count = [0, 1, 2].map { InboxStrings.count($0, bundle: bundle, locale: locale) }
        let blocked = [1, 2].map { InboxStrings.blocked($0, bundle: bundle, locale: locale) }
        #expect(zip(count, 0...2).allSatisfy { $0.contains(String($1)) })
        #expect(zip(blocked, 1...2).allSatisfy { $0.contains(String($1)) })
        if language != "ja" {
            #expect(count[1].replacingOccurrences(of: "1", with: "2") != count[2])
            #expect(blocked[0].replacingOccurrences(of: "1", with: "2") != blocked[1])
        }
    }
}
