import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

private struct TempFolder: ~Copyable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-observation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// Modify a copy of the published fixture, leaving the upstream bytes intact.
func lockkeeperFixture(
    _ name: String, editing update: (inout [String: Any]) -> Void = { _ in }
) throws -> Data {
    let data = try Data(contentsOf: Repository.fixture("lockkeeper/valid/\(name).json"))
    var value = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    update(&value)
    return try JSONSerialization.data(withJSONObject: value)
}

@Suite struct QueueObservationTests {
    private let now = Date(timeIntervalSince1970: 1100)

    @Test(arguments: ["idle", "gating", "after-red"])
    func theLandedFixturesDecode(_ name: String) throws {
        let folder = try TempFolder()
        let status = folder.url.appendingPathComponent(QueueObservation.filename)
        try FileManager.default.copyItem(at: Repository.fixture("lockkeeper/valid/\(name).json"), to: status)
        let observation = try QueueObservation.read(.init(key: "example", home: folder.url), at: now)
        if name == "gating" {
            let first = try #require(observation.items.first)
            #expect(first.branch == "slice/first")
            #expect(observation.journey(for: first) == QueueJourney(
                state: .gating, position: 1, behind: nil, batch: "batch-1", tier: "full", stage: "run", elapsedSeconds: 10))
            let second = try #require(observation.items.last)
            #expect(second.branch == "slice/second")
            #expect(observation.journey(for: second) == QueueJourney(
                state: .held, position: 2, behind: "slice/first", batch: nil, tier: nil, stage: nil, elapsedSeconds: nil))
        }
    }

    @Test func itRefusesMissingAndNonregularStatusPaths() throws {
        let folder = try TempFolder()
        let status = folder.url.appendingPathComponent(QueueObservation.filename)
        let location = QueueStatusLocation(key: "example", home: folder.url)
        #expect(throws: QueueObservation.ReadError.missing) { try QueueObservation.read(location, at: now) }
        try FileManager.default.createSymbolicLink(at: status, withDestinationURL: Repository.fixture("lockkeeper/valid/idle.json"))
        #expect(throws: QueueObservation.ReadError.unreadable) { try QueueObservation.read(location, at: now) }
        try FileManager.default.removeItem(at: status)
        try FileManager.default.createDirectory(at: status, withIntermediateDirectories: false)
        #expect(throws: QueueObservation.ReadError.unreadable) { try QueueObservation.read(location, at: now) }
    }

    @Test func itRefusesUnsupportedUnboundedAndBrokenPublications() throws {
        let folder = try TempFolder()
        let status = folder.url.appendingPathComponent(QueueObservation.filename)
        let location = QueueStatusLocation(key: "example", home: folder.url)
        try Data(#"{"schema":"queue-owner-observation/v1"}"#.utf8).write(to: status)
        #expect(throws: QueueObservation.ReadError.schema) { try QueueObservation.read(location, at: now) }
        try Data(repeating: 32, count: QueueObservation.maximumBytes + 1).write(to: status)
        #expect(throws: QueueObservation.ReadError.oversized) { try QueueObservation.read(location, at: now) }
        try Data("{".utf8).write(to: status)
        #expect(throws: QueueObservation.ReadError.undecodable) { try QueueObservation.read(location, at: now) }
        try Data(#"{"schema":"lockkeeper-observation/v2","items":[]}"#.utf8).write(to: status)
        #expect(throws: QueueObservation.ReadError.undecodable) { try QueueObservation.read(location, at: now) }
    }

    @Test func itChecksIdentityAndBothTimeBoundaries() throws {
        let folder = try TempFolder()
        let status = folder.url.appendingPathComponent(QueueObservation.filename)
        let location = QueueStatusLocation(key: "example", home: folder.url)
        try lockkeeperFixture("idle") { $0["new_field"] = true }.write(to: status)
        #expect(throws: QueueObservation.ReadError.wrongKey) {
            try QueueObservation.read(.init(key: "another", home: folder.url), at: now)
        }
        #expect(throws: QueueObservation.ReadError.future) {
            try QueueObservation.read(location, at: now.addingTimeInterval(-1))
        }
        _ = try QueueObservation.read(location, at: now.addingTimeInterval(119))
        #expect(throws: QueueObservation.ReadError.expired) {
            try QueueObservation.read(location, at: now.addingTimeInterval(120))
        }
    }
}
