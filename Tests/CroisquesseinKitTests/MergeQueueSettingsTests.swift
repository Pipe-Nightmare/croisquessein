import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct MergeQueueSettingsTests {
    private static let row = MergeQueueSettings.Row(repository: "owner/repo", key: "example", home: "~/queue")

    @Test func storedRowsReopenAndResolveAgainstTheAgentHome() async throws {
        let folder = try TemporaryFolder()
        let writer = try Store(folder: folder.url)
        #expect(try await writer.mergeQueueSettings() == MergeQueueSettings())
        try await writer.setMergeQueueSettings(MergeQueueSettings(rows: [Self.row]))
        await writer.close()

        let reopened = try Store(folder: folder.url)
        let settings = try await reopened.mergeQueueSettings()
        #expect(settings.rows == [Self.row])
        let locations = settings.locations(home: folder.url)
        #expect(locations[Self.row.repository] == QueueStatusLocation(
            key: "example", home: folder.url.appendingPathComponent("queue", isDirectory: true)))
        #expect(locations["owner/another"] == nil)

        try await reopened.setMergeQueueSettings(MergeQueueSettings())
        #expect(try await reopened.mergeQueueSettings().rows.isEmpty)
    }

    @Test(arguments: MergeQueueSettings.Refusal.allCases)
    func legacyListSurvivesAnInvalidReplacement(_ refusal: MergeQueueSettings.Refusal) async throws {
        let folder = try TemporaryFolder()
        let store = try Store(folder: folder.url)
        let prior = MergeQueueSettings(rows: [Self.row])
        try await store.setMergeQueueSettings(prior)
        var candidate = MergeQueueSettings.Row(repository: "owner/another", key: "another", home: "/absolute")
        switch refusal {
        case .repositoryName: candidate.repository = "repo"
        case .emptyKey: candidate.key = " "
        case .relativeHome: candidate.home = "queue/relative"
        case .duplicateRepository: candidate.repository = " owner/repo "
        case .duplicateKey: candidate.key = " example "
        }
        let invalid = MergeQueueSettings(rows: [Self.row, candidate])
        await #expect(throws: refusal) { try await store.setMergeQueueSettings(invalid) }
        #expect(try await store.mergeQueueSettings() == prior)
    }

    @Test func unsafeStatusEntriesStayUnreadableAndReadingDoesNotChangeTheFolder() throws {
        let folder = try TemporaryFolder()
        let file = folder.url.appendingPathComponent(QueueObservation.filename)
        let fixture = Repository.fixture("lockkeeper/valid/idle.json")
        let bytes = try Data(contentsOf: fixture)
        let settings = MergeQueueSettings(rows: [
            .init(repository: Self.row.repository, key: Self.row.key, home: folder.url.path),
        ])
        let now = Date(timeIntervalSince1970: 1100)

        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: fixture)
        #expect(settings.issues(home: folder.url, at: now) == [Self.row.repository: .unreadable])
        #expect(try Data(contentsOf: fixture) == bytes)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(settings.issues(home: folder.url, at: now) == [Self.row.repository: .unreadable])
        try FileManager.default.removeItem(at: file)

        try bytes.write(to: file)
        let before = try FileManager.default.attributesOfItem(atPath: file.path)
        for _ in 0..<10 {
            #expect(settings.issues(home: folder.url, at: now).isEmpty)
        }
        let after = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(before[.modificationDate] as? Date == after[.modificationDate] as? Date)
        #expect(try Data(contentsOf: file) == bytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path) == [QueueObservation.filename])
    }

    @Test func anotherQueuesPublicationCannotLandOrRepairTheItem() async throws {
        let folder = try TemporaryFolder()
        let store = try Store(folder: folder.url.appendingPathComponent("store", isDirectory: true))
        try await store.setMergeQueueSettings(MergeQueueSettings(rows: [
            .init(repository: Self.row.repository, key: "wrong", home: folder.url.path),
        ]))
        let clock = ManualClock(now: Date(timeIntervalSince1970: 1100))
        let branch = WorktreeManager.branch(for: "S-921")
        let file = folder.url.appendingPathComponent(QueueObservation.filename)
        try lockkeeperFixture("after-red") {
            $0["items"] = [["branch": branch, "state": "landed", "status_code": 0, "detail": ""]]
        }.write(to: file)
        let queued = OutcomeAction(
            item: "S-921", outcome: .queued, step: .followingQueue, reason: "waiting", branch: branch,
            repository: Self.row.repository, at: clock.now)
        try await store.recordOutcomes([queued])
        let settings = try await store.mergeQueueSettings()
        let outcomes = Outcomes(
            store: store, git: Git(environment: Git.environment(home: folder.url)), clock: clock,
            settings: OutcomeSettings(), queueLocations: settings.locations(home: folder.url))
        #expect(settings.issues(home: folder.url, at: clock.now) == [Self.row.repository: .wrongKey])
        let action = try #require(try await outcomes.followQueue().first)
        #expect(action.step == .followingQueue)
        #expect(action.reason == "Lockkeeper identity mismatch")
        #expect(action.journey == nil)
        #expect(try await store.repairItems(item: queued.item).isEmpty)
    }
}
