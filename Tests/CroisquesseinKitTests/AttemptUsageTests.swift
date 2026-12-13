import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

@Suite struct AttemptUsageTests {
    @Test func mixedRunSubtractsChildrenOnceAndKeepsUnknowns() async throws {
        let runs = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: runs) }
        for provider in ["claude", "codex"] {
            let scenario = Repository.fixture("scenarios/\(provider)-attempt-usage.json")
            let export = try await ScenarioRunner().run(scenarioAt: scenario, runsFolder: runs)
            let capture = try #require(export.captures?.first)
            #expect(capture.stored.attemptUsage?.tokens == capture.stored.tokens)
        }
        let folder = runs.appendingPathComponent("run-20261210T120000Z")
        let run = RunFolder(url: folder)
        let before = try RunUsage(folder: folder)
        #expect(before.children.count == 2)
        #expect(before.children.filter(\.complete).count == 1)
        #expect(before.reportedParent == nil)
        let attempts = folder.appendingPathComponent("attempts")
        let receipt = try #require(FileManager.default.contentsOfDirectory(at: attempts, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "json" })
        let original = try Data(contentsOf: receipt)
        try original.write(to: attempts.appendingPathComponent("duplicate.json"))
        let parent = Repository.fixture("usage/parent-including.json")
        let once = try run.usageReport(importing: parent)
        #expect(try run.usageReport(importing: parent) == once)
        #expect(try run.usageReport() == once)
        let report = try RunUsage(folder: folder)
        #expect(report.children.count == 2)
        #expect(report.unallocated == UsageCounts(input: 20, output: 4, cacheWrite: 0, cacheRead: 0))
        #expect(report.reportedParent?.counts.calls == 6)
        #expect(try Data(contentsOf: receipt) == original)
        let corrupt = String(decoding: original, as: UTF8.self).replacingOccurrences(of: #""output" : 113"#, with: #""output" : -1"#)
        try Data(corrupt.utf8).write(to: attempts.appendingPathComponent("duplicate.json"))
        #expect(throws: (any Error).self) { try run.usageReport() }
        #expect(!String(decoding: once, as: UTF8.self).contains("README"))
    }

    @Test func exclusiveUsageIsKeptOnceAndBadImportsCannotChangeAReceipt() async throws {
        let runs = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: runs) }
        let export = try await ScenarioRunner().run(
            scenarioAt: Repository.fixture("scenarios/claude-attempt-usage.json"), runsFolder: runs)
        let record = try #require(export.captures?.first?.stored)
        let session = URL(fileURLWithPath: try #require(record.folder)).appendingPathComponent(RunFolder.sessionFile)
        let folder = runs.appendingPathComponent("run-20261210T120000Z")
        let run = RunFolder(url: folder)
        let file = runs.appendingPathComponent("selected.json")
        let valid = #"{"run":"run-20261210T120000Z","coverage":"exclusive","model":"parent","counts":{"input":7},"prompt":"hidden","credential":"hidden"}"#
        let before = try run.usageReport()
        for invalid in ["-1", "true", "0.4", "null", "9223372036854775808", #""3""#] {
            try Data(valid.replacingOccurrences(of: ":7", with: ":" + invalid).utf8).write(to: file)
            #expect(throws: (any Error).self) { try run.usageReport(importing: file) }
        }
        try Data(valid.replacingOccurrences(of: "run-", with: "other-").utf8).write(to: file)
        #expect(throws: (any Error).self) { try run.usageReport(importing: file) }
        #expect(try run.usageReport() == before)
        try Data(valid.utf8).write(to: file)
        let once = try run.usageReport(importing: file)
        #expect(try RunUsage(folder: folder).unallocated == UsageCounts(input: 7))
        #expect(!String(decoding: once, as: UTF8.self).contains("hidden"))
        #expect(throws: (any Error).self) { try run.usageReport(importing: Repository.fixture("usage/parent-including.json")) }
        #expect(try run.usageReport() == once)
        #expect(try SessionRecord.decoded(Data(contentsOf: session)) == record)
    }
}
