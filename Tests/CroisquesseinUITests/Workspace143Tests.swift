import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit
@testable import CroisquesseinUI

private let questionState = Repository.fixture("state/workspace-143.json")
private let alpha = "example/alpha"
private let beta = "example/beta"
private let d70 = "decision:example/alpha:D-70"

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func fixture() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: questionState))
}

/// The decisions command's output, read by the real adapter: D-70 with three options in the
/// source's order, the middle one recommended, and a repeat of it the adapter refuses; D-71 with
/// options and no recommendation; D-04 as a legacy row; and four rows whose question is partly
/// unusable.
private let decisionsOutput = """
{
  "format": 1,
  "decisions": [
    {
      "id": "D-70", "title": "Choose how long receipts are kept", "repository": "example/alpha",
      "citedBy": ["S-1", "S-2"],
      "context": "  The store grows by 40 MB a week.  ",
      "options": [
        { "id": "keep-90", "title": "Keep 90 days", "detail": "A quarter of audits." },
        { "id": "keep-30", "title": "Keep 30 days", "detail": "  " },
        { "id": "keep-all", "title": "Keep everything" }
      ],
      "recommended": "keep-30",
      "rationale": "Reviews read receipts under three weeks old."
    },
    { "id": "D-70", "title": "Listed again", "repository": "example/alpha", "citedBy": ["S-2", "S-3"] },
    {
      "id": "D-71", "title": "Which account reviews first", "repository": "example/alpha", "citedBy": ["S-4"],
      "options": [{ "id": "codex", "title": "Codex first" }, { "id": "claude", "title": "Claude Code first" }],
      "rationale": "No recommendation, so no rationale.", "recommended": null
    },
    { "id": "D-04", "title": "Which licence does beta take?", "repository": "example/beta", "citedBy": ["B-26"] },
    {
      "id": "D-08", "title": "Malformed options", "repository": "example/beta",
      "options": { "id": "s3", "title": "Object storage" }, "recommended": "s3"
    },
    {
      "id": "D-09", "title": "Duplicate option ids", "repository": "example/beta",
      "options": [{ "id": "a", "title": "One" }, { "id": "a", "title": "Two" }]
    },
    {
      "id": "D-10", "title": "Unknown recommendation", "repository": "example/beta",
      "options": [{ "id": "a", "title": "One" }], "recommended": "z", "rationale": "Points nowhere."
    },
    {
      "id": "D-11", "title": "Context of the wrong type", "repository": "example/beta",
      "context": 7, "options": [{ "id": "a", "title": "One" }, { "id": "b", "title": " " }]
    },
    { "title": "No id at all", "repository": "example/beta" }
  ]
}
"""

/// The isolated harness of WORKSPACE.md for questions: a real store and the Inbox over it, fed a
/// queue whose decisions came through the real decisions adapter.
private struct QuestionBench {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-143-\(UUID())")
    let store: Store
    let clock = ScenarioClock(now: Date(timeIntervalSince1970: 1_800_000_000))
    let actions: InboxActions
    let queue: QueueState

    init() throws {
        store = try Store(folder: folder)
        let inbox = Inbox(store: store, git: Git(runner: FakeProcessRunner { _ in .init() }, environment: [:]))
        let shell = WorkSourceCommand(runner: FakeProcessRunner { _ in .init() }, clock: clock, home: folder)
        actions = InboxActions(inbox: inbox, tool: DecisionToolAdapter(command: shell), clock: clock)
        let reading = try DecisionsAdapter.parse(decisionsOutput).get()
        queue = QueueState(decisions: reading.decisions, refusedDecisions: reading.refused,
                           decisionsRead: CommandRead(isSet: true, readAt: clock.now))
    }

    func close() { try? FileManager.default.removeItem(at: folder) }

    func snapshot() async throws -> CroisquesseinSnapshot {
        var snapshot = CroisquesseinSnapshot(inbox: try await actions.state(queue: queue))
        snapshot.queue = queue
        return snapshot
    }
}

@MainActor @Suite struct Workspace143Tests {
    // MARK: One record in both lists

    @Test func oneQuestionShowsInInboxAndDecisionsByProjectWithoutRoutingChoices() throws {
        let snapshot = try fixture()
        let inbox = InboxViewModel(snapshot: snapshot)
        let decisions = DecisionsViewModel(snapshot: snapshot)

        // Only the human questions, each once though the source lists D-70 twice, by project.
        #expect(decisions.questions.map(\.id) == [
            d70, "decision:example/alpha:D-71", "decision:example/beta:D-04", "decision:example/beta:D-08",
        ])
        #expect(decisions.count == 4)
        #expect(decisions.projects.map(\.project) == [alpha, beta])
        #expect(decisions.projects.map { $0.questions.map(\.entry.subject) } == [["D-70", "D-71"], ["D-04", "D-08"]])
        // The built result and the runaway stop stay in the Inbox; the decision log's routing
        // choices, the dispatch among them, appear in neither list.
        #expect(inbox.count == 6)
        #expect(decisions.questions.allSatisfy { $0.entry.kind == .deferredDecision })
        #expect(!snapshot.decisions.decisions.isEmpty)
        let routed = Set(snapshot.decisions.decisions.map(\.item))
        #expect(decisions.questions.allSatisfy { !routed.contains($0.entry.subject) && !routed.contains($0.id) })
        #expect(inbox.entries.compactMap(inbox.question).map(\.id) == decisions.questions.map(\.id))

        // The Inbox row and the Decisions page read one record: the same options, in the same
        // order, the same recommendation and the same blocked items.
        let fromInbox = try #require(inbox.entries.first { $0.id == d70 }.flatMap(inbox.question))
        let fromDecisions = try #require(decisions.question(d70))
        #expect(fromInbox.entry == fromDecisions.entry && fromInbox.decision == fromDecisions.decision)
        #expect(fromDecisions.options.map(\.id) == ["keep-90", "keep-30", "keep-all"])
        #expect(fromDecisions.recommendation?.title == "Keep 30 days")
        #expect(fromDecisions.alternatives.map(\.id) == ["keep-90", "keep-all"])
        #expect(fromDecisions.rationale?.hasPrefix("Every milestone review") == true)
        #expect(fromDecisions.context?.contains("40 MB a week") == true)
        // Both listings' cited items, once each, as the Inbox counts them.
        #expect(fromDecisions.blockedItems == ["alpha/S-141", "alpha/S-143", "alpha/S-144"])
        #expect(fromDecisions.blockedCount == fromDecisions.entry.blockedItems)
        #expect(inbox.question(try #require(inbox.entries.first { $0.kind == .built })) == nil)
    }

    @Test func openingAQuestionFromEitherListLandsOnTheSameRecord() throws {
        let decisions = DecisionsViewModel(snapshot: try fixture())

        // From the Inbox: Decisions opens on it, and the Inbox returns to it.
        let navigation = Navigation(view: Navigation.inbox)
        navigation.open(question: d70)
        #expect(navigation.view == Navigation.questions && navigation.item == d70 && navigation.request == d70)
        let opened = decisions.selected(item: navigation.item, request: navigation.request)
        navigation.show(Navigation.inbox)
        #expect(navigation.item == nil && navigation.request == d70)

        // From Decisions' own list, after another destination: the same record, and Decisions
        // reopens on the question last opened rather than the top of the list.
        navigation.show(Navigation.projects)
        navigation.show(Navigation.questions)
        #expect(navigation.item == nil)
        #expect(decisions.selected(item: navigation.item, request: navigation.request)?.id == d70)
        let legacy = "decision:example/beta:D-04"
        navigation.open(question: legacy)
        #expect(decisions.selected(item: navigation.item, request: navigation.request)?.id == legacy)
        navigation.open(question: d70)
        let again = decisions.selected(item: navigation.item, request: navigation.request)
        #expect(again?.decision == opened?.decision && again?.decision != nil)
        #expect(again?.options == opened?.options && again?.blockedItems == opened?.blockedItems)

        // Nothing opened yet, or a question that is no longer owed: nothing is chosen for you.
        #expect(decisions.selected(item: nil, request: nil) == nil)
        #expect(decisions.selected(item: "decision:example/alpha:D-1", request: "item:alpha/S-41") == nil)

        // The Inbox's own target for a question is unchanged: it stays answerable in place.
        let entry = try #require(decisions.question(d70)).entry
        #expect(entry.target.surface == .question && entry.target.surface.isInbox)

        // The Decisions destination sits under Attention, between the Inbox and the log.
        let attention = try #require(ViewCatalog.sidebarSections.first { $0.group == .attention })
        #expect(attention.entries.map(\.name) == [Navigation.inbox, Navigation.questions, "decisions"])
        #expect(ViewCatalog.entry(named: Navigation.questions)?.badge == nil)
    }

    // MARK: Decoding

    @Test func optionOrderAndTheRecommendationSurviveTheAdapterAndAMissingOneStaysUnset() throws {
        let reading = try DecisionsAdapter.parse(decisionsOutput).get()
        // Only the repeated D-70 and the row with no id are refused; every partly unusable
        // question keeps its decision.
        #expect(reading.refused.map(\.index) == [1, 8])
        let byID = Dictionary(reading.decisions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        #expect(reading.decisions.map(\.id) == ["D-70", "D-71", "D-04", "D-08", "D-09", "D-10", "D-11"])

        let d70 = try #require(byID["D-70"])
        #expect(d70.options.map(\.id) == ["keep-90", "keep-30", "keep-all"])
        #expect(d70.options.map(\.title) == ["Keep 90 days", "Keep 30 days", "Keep everything"])
        #expect(d70.options.map(\.detail) == ["A quarter of audits.", nil, nil])
        #expect(d70.recommended == "keep-30" && d70.recommendation?.title == "Keep 30 days")
        #expect(d70.rationale == "Reviews read receipts under three weeks old.")
        #expect(d70.context == "The store grows by 40 MB a week.")
        #expect(d70.questionWarning == nil)

        // Options without a recommendation: none is marked, and a rationale has nothing to explain.
        let d71 = try #require(byID["D-71"])
        #expect(d71.options.map(\.id) == ["codex", "claude"])
        #expect(d71.recommended == nil && d71.recommendation == nil && d71.rationale == nil)
        #expect(d71.alternatives.map(\.id) == ["codex", "claude"])
        #expect(d71.questionWarning == nil)

        // A legacy row is a free-text question, with nothing made up.
        let d04 = try #require(byID["D-04"])
        #expect(d04 == OwedDecision(id: "D-04", title: "Which licence does beta take?", repository: beta, citedBy: ["B-26"]))
        #expect(d04.options.isEmpty && d04.context == nil && d04.questionWarning == nil)

        // Malformed parts are dropped with why: no options at all rather than some.
        #expect(byID["D-08"]?.options == [] && byID["D-08"]?.recommended == nil)
        #expect(byID["D-08"]?.questionWarning == .malformedOptions)
        #expect(byID["D-09"]?.options == [] && byID["D-09"]?.questionWarning == .malformedOptions)
        #expect(byID["D-10"]?.options.map(\.id) == ["a"] && byID["D-10"]?.recommended == nil)
        #expect(byID["D-10"]?.rationale == nil && byID["D-10"]?.questionWarning == .unknownRecommendation)
        #expect(byID["D-11"]?.context == nil && byID["D-11"]?.options == [])
        #expect(byID["D-11"]?.questionWarning == .malformedOptions)

        // A snapshot carries all of it, order, recommendation and warnings, through a round trip,
        // and a legacy decision encodes without any question field.
        var snapshot = CroisquesseinSnapshot.empty
        snapshot.queue.decisions = reading.decisions
        let decoded = try CroisquesseinSnapshot.decode(from: JSONEncoder().encode(snapshot))
        #expect(decoded.queue.decisions == reading.decisions)
        let legacy = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(d04)) as? [String: Any])
        #expect(Set(legacy.keys) == ["id", "title", "repository", "citedBy"])

        // Made in code, a recommendation must name a listed option.
        let made = OwedDecision(id: "D-1", title: "t", repository: alpha, options: [.init(id: "a", title: "A")],
                                recommended: "b", rationale: "why")
        #expect(made.recommended == nil && made.rationale == nil)
    }

    // MARK: Answering in free text

    @Test func freeTextRemainsWithNoOptionsTheBlockedItemsLinkAndBlankIsRejected() async throws {
        let bench = try QuestionBench()
        defer { bench.close() }
        let snapshot = try await bench.snapshot()
        let inbox = InboxViewModel(snapshot: snapshot)
        let decisions = DecisionsViewModel(snapshot: snapshot)
        #expect(decisions.projects.map(\.project) == [alpha, beta])

        // The real Inbox's request and the adapter's record agree on the items D-70 blocks.
        let d70 = try #require(decisions.question(d70))
        #expect(d70.entry.blockedItems == 2 && d70.blockedItems == ["S-1", "S-2"])
        #expect(d70.recommendation?.id == "keep-30" && !d70.isFreeText)

        // A legacy question is answered in writing, and so is one with options.
        let legacy = try #require(decisions.question("decision:example/beta:D-04"))
        #expect(legacy.isFreeText && legacy.options.isEmpty && legacy.recommendation == nil)
        #expect(legacy.blockedItems == ["B-26"])
        #expect(inbox.actions(legacy.entry) == [.answer])
        #expect(inbox.actions(d70.entry) == [.answer])
        #expect(decisions.question("decision:example/beta:D-08")?.warning == .malformedOptions)

        // A blocked item opens its row in its project.
        let navigation = Navigation()
        navigation.reveal(d70.blockedItems[0], in: d70.project)
        #expect(navigation.view == Navigation.projects && navigation.item == "S-1")

        // Blank is never sent: the page's check and the action both refuse it.
        #expect(!QuestionModel.accepts("") && !QuestionModel.accepts(" \n\t"))
        #expect(QuestionModel.accepts("Keep 30 days"))
        for blank in ["", "  \n"] {
            await #expect(throws: InboxActionError.missingRuling) {
                try await bench.actions.perform(.answer(blank), entryID: legacy.id, queue: bench.queue,
                                                settings: WorkSourceSettings())
            }
        }
        #expect(try await bench.actions.state(queue: bench.queue).actionStatus[legacy.id] == nil)

        // A question the source stopped listing keeps its request and its count, in free text.
        let orphan = QuestionModel(entry: legacy.entry, decision: nil)
        #expect(orphan.isFreeText && orphan.blockedItems.isEmpty && orphan.blockedCount == 1)
        #expect(orphan.project == beta)
    }

    // MARK: Words

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func visibleAndSpokenLabelsReadInEveryLocale(language: String) throws {
        let bundle = try localisation(language)
        let locale = Locale(identifier: language)
        func checkCounts(_ words: (Int) -> String) {
            let counts = [0, 1, 2].map(words)
            #expect(counts.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") })
            #expect(!counts[0].contains("0"))
            #expect(counts[1].contains("1") && counts[2].contains("2"))
            #expect(Set(counts).count == 3)
            if language != "ja" {
                #expect(counts[1].replacingOccurrences(of: "1", with: "2") != counts[2])
            }
        }
        checkCounts { QuestionStrings.open($0, bundle: bundle, locale: locale) }
        checkCounts { QuestionStrings.blocked($0, bundle: bundle, locale: locale) }
        checkCounts { QuestionStrings.options($0, bundle: bundle, locale: locale) }

        let keys = [
            "workspace.decisions.title", "workspace.decisions.empty", "workspace.decisions.choose",
            "workspace.question.context", "workspace.question.recommended", "workspace.question.alternatives",
            "workspace.question.options", "workspace.question.noRecommendation", "workspace.question.freeText",
            "workspace.question.showInDecisions",
        ]
        let words = keys.map { QuestionStrings.text($0, bundle: bundle) }
        #expect(words.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") })
        #expect(Set(words).count == words.count)
        let warnings = [OwedDecision.QuestionWarning.malformedOptions, .unknownRecommendation, .malformedText]
            .map { QuestionStrings.warning($0, bundle: bundle) }
        #expect(warnings.allSatisfy { !$0.isEmpty && !$0.hasPrefix("workspace.") } && Set(warnings).count == 3)

        // The spoken labels carry the option, its rationale and the item they name.
        let option = OwedDecision.Option(id: "keep-30", title: "Keep 30 days")
        let spoken = QuestionStrings.recommendedSpoken(option, rationale: "Reviews read recent receipts.", bundle: bundle)
        #expect(spoken.contains("Keep 30 days") && spoken.contains("Reviews read recent receipts."))
        #expect(spoken != QuestionStrings.recommendedSpoken(option, rationale: nil, bundle: bundle))
        #expect(!spoken.contains("%@"))
        let link = QuestionStrings.openItem("alpha/S-141", bundle: bundle)
        #expect(link.contains("alpha/S-141") && link != "alpha/S-141")
        #expect(QuestionStrings.rationale("x", bundle: bundle).contains("x"))
    }

    // MARK: Captures

    @Test func everyDesignedStateDraws() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("workspace-143-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        for view in [
            "workspace-143", "workspace-143-inbox", "workspace-143-unrecommended", "workspace-143-legacy",
            "workspace-143-malformed", "workspace-143-none", "workspace-143-empty", Navigation.questions,
        ] {
            let result = Capture.run(arguments: [
                "--view", view, "--state", questionState.path, "--appearance", "dark", "--out", folder.path,
                "--size", "1180x1000",
            ])
            #expect(result.status == 0, "\(view): \(result.error)")
            #expect(result.written == folder.appendingPathComponent("\(view)-dark.png"))
        }
    }
}
