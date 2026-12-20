@testable import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinUI

/// S-189: a refresh that invalidates a reviewed row leaves a visible reason and sends nothing.
/// recovery-189.json is workspace-138.json with a slice prompt and both checkouts set, Claude Code
/// unpaused, beta's own S-171 beside alpha's, and alpha's S-171 back as a pull request awaiting review. `before` is the
/// moment the review was read: alpha's S-171 eligible after its failed direct landing.
private let selected = "alpha/S-171"
private let request = DispatchReviewRequest(item: selected, repository: "example/alpha")

private func after() throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/recovery-189.json")))
}

private func followIndex(_ state: CroisquesseinSnapshot) throws -> Int {
    try #require(state.landing?.follows.firstIndex { $0.item == selected })
}

private func before() throws -> CroisquesseinSnapshot {
    var state = try after()
    let index = try followIndex(state)
    state.landing?.follows[index].route = .direct
    state.landing?.follows[index].evidence = .failed
    state.landing?.follows[index].pullRequest = nil
    return state
}

private func preview(_ state: CroisquesseinSnapshot) throws -> DispatchPreview {
    try #require(DispatchReviewModel.capture(state, key: selected)).preview
}

private func reviewed(_ state: CroisquesseinSnapshot) throws -> (ReviewGuard, DispatchPreview) {
    let preview = try preview(state)
    var guarded = ReviewGuard(request: request)
    guarded.reviewed(preview, in: state)
    return (guarded, preview)
}

private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func boardLocalisation(_ locale: String) throws -> Bundle {
    try #require(BoardStrings.resources.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}

private func words(_ guarded: ReviewGuard, _ preview: DispatchPreview, in state: CroisquesseinSnapshot) throws
    -> DispatchReviewModel
{
    DispatchReviewModel(preview: preview, bundle: try localisation("en"), locale: Locale(identifier: "en"),
                        notice: guarded.notice(in: state), boardBundle: try boardLocalisation("en"))
}

/// Every review and confirmation the window asks for, by queue key.
private final class RecordingActions: BoardActions, @unchecked Sendable {
    private let lock = NSLock()
    private var sent: [String] = []
    private var started: [String] = []
    var confirmed: [String] { lock.withLock { sent } }
    var dispatched: [String] { lock.withLock { started } }
    func dispatch(_ id: String) async -> DropOutcome {
        lock.withLock { started.append(id) }
        return .failed("fixture")
    }
    func setTier(_ id: String, to tier: Int) async -> String { "" }
    func setParked(_ id: String, _ parked: Bool) async -> String { "" }
    func confirm(_ review: DispatchPreview, overridingRemoteCI: Bool) async -> DropOutcome {
        lock.withLock { sent.append(review.target.item) }
        return .failed("fixture")
    }
}

@Suite struct Recovery189Tests {
    @Test func theReviewedRowCanStartBeforeAnyRefresh() throws {
        let state = try before()
        let (guarded, preview) = try reviewed(state)
        #expect(preview.ready && preview.target.item == selected && preview.target.number == "S-171")
        #expect(guarded.canConfirm && guarded.shown == nil && guarded.notice(in: state) == nil)
        #expect(request.alike(in: state, number: preview.target.number) == 1)
        #expect(try words(guarded, preview, in: state).canStart)
    }

    @Test func replacingOneOfTwoLikeNumberedRowsSendsNothingToEither() async throws {
        let state = try before()
        var (guarded, preview) = try reviewed(state)
        // The source now holds a different row under alpha's key; beta's S-171 is unchanged.
        var replaced = state
        let index = try #require(replaced.queue.items.firstIndex { $0.id == selected })
        let old = replaced.queue.items[index]
        replaced.queue.items[index] = QueueItem(
            id: old.id, title: "Retry a landing after the remote moved", repository: old.repository,
            itemClass: old.itemClass, version: old.version, lane: old.lane, tier: old.tier, landing: old.landing,
            brief: old.brief, skill: old.skill, displayID: old.displayID)
        guarded.observe(replaced)
        #expect(guarded.expired == .replaced && !guarded.canConfirm && !guarded.canReviewAgain)
        let actions = RecordingActions()
        #expect(await guarded.confirm(preview, overridingRemoteCI: false, with: actions) == nil)
        #expect(await guarded.confirm(preview, overridingRemoteCI: true, with: actions) == nil)
        #expect(actions.confirmed.isEmpty && actions.dispatched.isEmpty)
        let model = try words(guarded, preview, in: replaced)
        #expect(!model.canStart && !model.offersRemoteCIOverride)
        #expect(model.readiness == WorkspaceStrings.text("workspace.review.notReady", bundle: try localisation("en")))
        #expect(model.readinessRole == .attention)
        let lines = try #require(model.expiryLines)
        #expect(lines.headline == "This review has expired")
        #expect(lines.reason == "S-171 in example/alpha changed after you reviewed it")
        #expect(lines.sent == "Nothing was sent, to this row or the 1 other row with its number.")
        #expect(lines.reviewAgain == nil)

        // Alpha's row leaves the queue: beta's row with the same number never stands in for it.
        var gone = state
        gone.queue.items.removeAll { $0.id == selected }
        #expect(request.expiry(of: guarded.basis, in: gone) == .gone)
        let fresh = try reviewed(state).0
        var left = fresh
        left.observe(gone)
        #expect(left.expired == .gone)
        #expect(try words(left, preview, in: gone).expiryLines?.reason == "S-171 is no longer in the queue for example/alpha")
        #expect(await left.confirm(preview, overridingRemoteCI: false, with: actions) == nil)
        #expect(actions.confirmed.isEmpty && actions.dispatched.isEmpty)
    }

    @Test func eachLandingStepExpiresTheReviewKeepsItsLandingAndStartsNothing() async throws {
        let base = try before()
        let index = try followIndex(base)
        var pullRequest = try after()
        var held = base
        held.landing?.follows[index].route = .held
        held.landing?.follows[index].evidence = .awaiting
        held.landing?.follows[index].combined = "alpha-combined-3"
        var queued = base
        queued.journeys?[selected] = .followed(journey: QueueJourney(state: .queued))
        var heldInQueue = base
        heldInQueue.journeys?[selected] = .followed(journey: QueueJourney(state: .held))
        let steps: [(CroisquesseinSnapshot, BoardStatus)] = [
            (pullRequest, .landingPending), (held, .landingPending), (queued, .queued), (heldInQueue, .held),
        ]
        let actions = RecordingActions()
        var (guarded, preview) = try reviewed(base)
        for (state, status) in steps {
            guarded.observe(state)
            #expect(guarded.shown == .status(status), "\(status)")
            #expect(!guarded.canConfirm && !guarded.canReviewAgain, "\(status)")
            #expect(await guarded.confirm(preview, overridingRemoteCI: false, with: actions) == nil)
            // The item keeps its landing and its status, and the inspector offers no second start.
            let inspector = try #require(ItemInspectorModel(snapshot: state, item: selected))
            #expect(inspector.status == status && !inspector.canWork && inspector.landing == "origin/master")
            #expect(state.landing?.follow(item: selected, repository: "example/alpha") != nil)
        }
        #expect(actions.confirmed.isEmpty && actions.dispatched.isEmpty)
        // The pull request the review gave way to is still the one the landing follows.
        let follow = try #require(pullRequest.landing?.follow(item: selected, repository: "example/alpha"))
        #expect(follow.route == .pullRequest && follow.pullRequest?.number == 214)
        let model = try words(try reviewed(base).0.observing(pullRequest), preview, in: pullRequest)
        #expect(model.expiryLines?.reason == "S-171 is now Landing pending")
        #expect(!model.canStart)
    }

    @Test func aRowThatNowWaitsExpiresInTheOrdersOwnOrder() throws {
        let state = try before()
        let (guarded, _) = try reviewed(state)
        var waits = state
        let index = try #require(waits.queue.items.firstIndex { $0.id == selected })
        let old = waits.queue.items[index]
        func waiting(items: [String], decisions: [String]) -> CroisquesseinSnapshot {
            var next = waits
            next.queue.items[index] = QueueItem(
                id: old.id, title: old.title, repository: old.repository, itemClass: old.itemClass,
                version: old.version, lane: old.lane, tier: old.tier, waitsOnItems: items, waitsOnDecisions: decisions,
                landing: old.landing, brief: old.brief, skill: old.skill, displayID: old.displayID)
            return next
        }
        waits = waiting(items: ["alpha/S-170"], decisions: ["D-90"])
        // D-17: a decision holds the row before an item does.
        #expect(request.expiry(of: guarded.basis, in: waits) == .status(.waitingOnDecision))
        #expect(request.expiry(of: guarded.basis, in: waiting(items: ["alpha/S-170"], decisions: [])) == .status(.waitingOnItem))
        // While the review loads, a wait is the dispatcher's own to refuse; only a start elsewhere expires it.
        #expect(request.expiry(of: nil, in: waits) == nil)
        #expect(request.expiry(of: nil, in: try after()) == .status(.landingPending))
    }

    @Test func aLostTemplateOrSourceExplainsAndOnlyAFreshConfirmationSendsOnce() async throws {
        let state = try before()
        let actions = RecordingActions()
        var (guarded, preview) = try reviewed(state)
        // The slice prompt is removed (B-24): the review names the lost setting and its remedy.
        var untemplated = state
        untemplated.config.setup?.prompts[.slice] = ""
        guarded.observe(untemplated)
        #expect(guarded.expired == .setup([.noPrompt(.slice)]) && !guarded.canReviewAgain)
        let lines = try #require(try words(guarded, preview, in: untemplated).expiryLines)
        #expect(lines.reason == "A setting this start needs was removed after you reviewed it")
        let setting = try #require(lines.settings.first)
        #expect(lines.settings.count == 1 && setting.blocker == .setup(.noPrompt(.slice)))
        #expect(setting.blocker?.route == StartCheck.Blocker.setup(.noPrompt(.slice)).route && setting.action != nil)
        #expect(lines.reviewAgain == nil)
        // Restoring it leaves the review expired: Review again, and Start still sends nothing.
        guarded.observe(state)
        #expect(guarded.canReviewAgain && !guarded.canConfirm && guarded.shown == .setup([.noPrompt(.slice)]))
        let restored = try #require(try words(guarded, preview, in: state).expiryLines)
        #expect(restored.reviewAgain == "Review again")
        #expect(restored.spokenReviewAgain == "Review again. Start needs a new confirmation")
        #expect(await guarded.confirm(preview, overridingRemoteCI: false, with: actions) == nil)
        #expect(actions.confirmed.isEmpty)

        // The work source fails to read, then the row drops out; each says why.
        var unread = state
        unread.queue.queueRead.failure = CommandFailure(at: try #require(state.now), problem: .timedOut)
        var lost = try reviewed(state).0
        lost.observe(unread)
        #expect(lost.expired == .sourceUnread)
        #expect(try words(lost, preview, in: unread).expiryLines?.reason
            == "The work source could not be read, so this row cannot be checked")
        lost.observe(state)
        #expect(lost.canReviewAgain && !lost.canConfirm)

        // Review again forgets the old review: nothing sends until a fresh one is read and confirmed.
        guarded.reviewAgain()
        #expect(guarded.generation == 1 && guarded.basis == nil)
        #expect(await guarded.confirm(preview, overridingRemoteCI: false, with: actions) == nil)
        guarded.reviewed(try DispatchReviewModel.capture(state, key: selected).map(\.preview).unwrap(), in: state)
        #expect(guarded.canConfirm && guarded.notice(in: state) == nil)
        #expect(await guarded.confirm(preview, overridingRemoteCI: false, with: actions) == .failed("fixture"))
        #expect(actions.confirmed == [selected] && actions.dispatched.isEmpty)
    }

    @Test func theCaptureShowsTheExpiredReviewOfThePendingRow() throws {
        let state = try after()
        let model = try #require(DispatchReviewModel.capture(state, key: selected))
        #expect(model.preview.target.repository == "example/alpha" && model.preview.target.number == "S-171")
        let expiry = try #require(request.expiry(of: nil, in: state))
        #expect(expiry == .status(.landingPending))
        let shown = DispatchReviewModel(
            preview: model.preview, bundle: try localisation("en"), locale: Locale(identifier: "en"),
            notice: ReviewNotice(expiry: expiry, alike: request.alike(in: state, number: "S-171")),
            boardBundle: try boardLocalisation("en"))
        #expect(!shown.canStart)
        #expect(shown.expiryLines?.spoken == [
            "This review has expired", "S-171 is now Landing pending",
            "Nothing was sent, to this row or the 1 other row with its number.",
        ].joined(separator: ". "))
    }

    @Test(arguments: ["en", "es", "de", "fr", "ja"])
    func theExpiredReviewSaysZeroOneAndManyInEveryLocale(locale: String) throws {
        let bundle = try localisation(locale)
        let format = RecoveryStrings.text("recovery.review.expired.sent", bundle: bundle)
        let counts = [0, 1, 2].map { String(format: format, locale: Locale(identifier: locale), $0) }
        #expect(Set(counts).count == 3, "\(locale): \(counts)")
        #expect(!counts[0].contains("0") && counts[1].contains("1") && counts[2].contains("2"), "\(locale): \(counts)")
        for key in RecoveryStrings.expiryKeys {
            #expect(RecoveryStrings.text(key, bundle: bundle) != key, "\(locale): \(key)")
        }
        let board = try boardLocalisation(locale)
        let word = BoardStatus.landingPending.word(bundle: board)
        #expect(word != BoardStatus.landingPending.wordKey)
        for key in ["recovery.review.expired.gone", "recovery.review.expired.replaced"] {
            let line = String(format: RecoveryStrings.text(key, bundle: bundle), "S-171", "example/alpha")
            #expect(line.contains("S-171") && line.contains("example/alpha"), "\(locale): \(key)")
        }
        let status = String(format: RecoveryStrings.text("recovery.review.expired.status", bundle: bundle), "S-171", word)
        #expect(status.contains("S-171") && status.contains(word), "\(locale): \(status)")
    }

    @Test func theCatalogHasEveryLocaleAndCountForm() throws {
        let catalog = Repository.url("Sources/CroisquesseinUI/Resources/Recovery.xcstrings")
        #expect(try missingValues(in: catalog).isEmpty)
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        for key in RecoveryStrings.expiryKeys { #expect(strings[key] != nil, "\(key)") }
    }
}

private extension ReviewGuard {
    func observing(_ state: CroisquesseinSnapshot) -> ReviewGuard {
        var next = self
        next.observe(state)
        return next
    }
}

private extension Optional {
    func unwrap() throws -> Wrapped { try #require(self) }
}
