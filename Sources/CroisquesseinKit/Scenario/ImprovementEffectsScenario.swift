import Foundation

/// Replays each example in a separate fixture store so its baseline and after sessions are independent.
enum ImprovementEffectsScenario {
    struct Example: Decodable {
        var id: String
        var category: ImprovementCategory
        var target: String
        var before: [Item]
        var after: [Item]
    }

    struct Item: Decodable {
        var tokens: Int
        var failed: Bool?
    }

    static func run(file: URL, scratch: URL, clock: any CroisquesseinClock) async throws -> [ImprovementEffect] {
        let examples = try JSONDecoder().decode([Example].self, from: Data(contentsOf: file))
        var checks: [ImprovementEffect] = []
        for (index, example) in examples.enumerated() {
            let store = try Store(folder: scratch.appendingPathComponent(String(index), isDirectory: true))
            let acceptedAt = clock.now - 3_600
            let landedAt = acceptedAt + 60
            for (index, item) in example.before.enumerated() {
                try await record(item, id: "before-\(index)", at: acceptedAt - 1_800, in: store)
            }
            let fingerprint = try fingerprint(for: example)
            let candidate = ImprovementCandidate(fingerprint: fingerprint, raisedAt: acceptedAt, sightings: [])
            try await store.insertEffectFixture(candidate, filedAs: example.id, at: acceptedAt)
            _ = try await EffectCheck(store: store, clock: ScenarioClock(now: landedAt)).markLanded(fingerprint.key)
            for (index, item) in example.after.enumerated() {
                try await record(item, id: "after-\(index)", at: landedAt + 1_800, in: store)
            }
            checks += try await EffectCheck(store: store, clock: clock).state().checks
            await store.close()
        }
        return checks
    }

    private static func fingerprint(for example: Example) throws -> ImprovementFingerprint {
        guard let fingerprint = ImprovementFingerprint(category: example.category, target: example.target, worktree: "")
        else { throw ScenarioError.unreadable(path: example.id, reason: "an improvement fixture needs a target") }
        return fingerprint
    }

    private static func record(_ item: Item, id: String, at date: Date, in store: Store) async throws {
        let failed = item.failed == true
        try await store.recordSession(SessionRecord(
            item: id, account: .codex, startedAt: date - 60, endedAt: date,
            exit: failed ? .failed(reason: "fixture failure") : .completed, worktree: "",
            tokens: TokenCounts(input: item.tokens)))
        if !failed {
            try await store.recordOutcomes([OutcomeAction(item: id, outcome: .landed, step: .closed,
                                                         reason: "fixture landing", at: date)])
        }
    }
}

extension Store {
    func insertEffectFixture(_ candidate: ImprovementCandidate, filedAs rowID: String, at date: Date) throws {
        try open().query("INSERT INTO improvement_candidates (fingerprint) VALUES (?)", [.text(candidate.fingerprint.key)])
        try finishFilingCandidate(candidate, request: FilingRequest(candidate), rowID: rowID, at: date)
    }
}
