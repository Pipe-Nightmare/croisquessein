import Foundation
import Testing
@testable import CroisquesseinKit

struct FailedApproachesTests {
    private func failure(
        id: UUID = UUID(), action: String = "change greeting", check: String = "./test/run.sh --filter Greeting",
        diagnostic: String = "Greeting: error: missing name", tree: String? = "abc", failed: Bool = true
    ) -> FailedApproach? {
        FailedApproach(
            execution: id, receipt: "Approach: \(action)",
            output: CapturedOutput(command: check, output: diagnostic, isError: failed),
            tree: tree, folder: "/fixture/attempt")
    }

    @Test func onlyDistinctExecutionsWithTheSameEvidenceRepeat() throws {
        let prior = try #require(failure())
        let next = try #require(failure(action: "  change   greeting ", check: "./test/run.sh   --filter Greeting",
                                        diagnostic: "Building\nGreeting: error:   missing name\n"))
        #expect(next.repeats(prior))
        #expect(!prior.repeats(prior))
        #expect(failure(action: "check the source")?.repeats(prior) == false)
        #expect(failure(check: "./test/run.sh --filter Farewell")?.repeats(prior) == false)
        #expect(failure(diagnostic: "Greeting: error: missing body")?.repeats(prior) == false)
        #expect(failure(tree: "def")?.repeats(prior) == false)
    }

    @Test func aMissingApproachUsesTheCheckInsteadOfIncidentalReceiptProse() throws {
        let output = CapturedOutput(command: "test/run.sh", output: "missing name", isError: true)
        let failure = try #require(FailedApproach(
            execution: UUID(), receipt: "Outcome: failed", output: output, tree: "abc", folder: "/fixture"))
        #expect(failure.action == "test/run.sh")
        #expect(failure.diagnostic == "missing name")
    }

    @Test func absentEvidenceAndSuccessfulChecksDoNotCount() {
        #expect(failure(tree: nil) == nil)
        #expect(failure(check: "  ") == nil)
        #expect(failure(diagnostic: "\n") == nil)
        #expect(failure(failed: false) == nil)
        #expect(FailedApproach(execution: UUID(), receipt: nil, output: nil, tree: "abc", folder: nil) == nil)
    }
}
