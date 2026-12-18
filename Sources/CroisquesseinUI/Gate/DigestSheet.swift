import CroisquesseinKit
import SwiftUI

/// The review asking what the attended run should do after a milestone.
public struct DigestSheet: View {
    let digest: MilestoneDigest
    let answer: (RunCheckpoint.Answer) -> Void
    let capture: Bool
    var review: GateReview?
    var answered = false

    public init(digest: MilestoneDigest, onAnswer: @escaping (RunCheckpoint.Answer) -> Void) {
        self.init(digest: digest, capture: false, onAnswer: onAnswer)
    }

    /// The same milestone drawn in Sessions (S-148), its acceptance rows linking to their results.
    init(review: GateReview, digest: MilestoneDigest, answered: Bool, onAnswer: @escaping (RunCheckpoint.Answer) -> Void) {
        self.init(digest: digest, capture: true, onAnswer: onAnswer)
        self.review = review
        self.answered = answered
    }

    private init(digest: MilestoneDigest, capture: Bool, onAnswer: @escaping (RunCheckpoint.Answer) -> Void) {
        self.digest = digest
        self.capture = capture
        self.answer = onAnswer
    }

    public var body: some View {
        CheckpointSheet(
            title: GateStrings.text("digest.title"),
            detail: [
                String(format: GateStrings.text("digest.taken"), digest.taken.formatted()),
                GateReviewStrings.since(digest.sinceGate), GateReviewStrings.awaiting(digest.awaitingAcceptance.count),
            ].joined(separator: " · "),
            symbol: "flag.checkered", capture: capture, allowsReplan: true, review: review, answered: answered,
            answer: answer
        ) {
            if let version = digest.emptiedVersion {
                Label(String(format: GateStrings.text("digest.version"), version), systemImage: "checkmark.circle")
                    .typeStyle(.body)
            }
            if let stop = digest.imminentStop {
                Label(stop.reason, systemImage: "stop.circle").typeStyle(.body)
            }
            CheckpointSection(title: GateStrings.text("section.decisions"), rows: GateRow.owed(digest.decisions))
            CheckpointSection(
                title: GateStrings.text("section.acceptance"), rows: digest.awaitingAcceptance, opensResults: review != nil)
            if let candidates = digest.improvementCandidates, !candidates.isEmpty {
                CheckpointSection(title: GateStrings.text("section.candidates"), rows: candidates.map { candidate in
                    GateRow(
                        id: candidate.fingerprint.category.rawValue, title: candidate.fingerprint.target, repository: "",
                        nextAction: String(
                            format: GateStrings.text("digest.candidate.sightings"), candidate.sightingCount))
                })
            }
        }
    }

    static func capture(_ snapshot: CroisquesseinSnapshot) -> some View {
        ZStack {
            Rectangle().fill(Palette.ground).ignoresSafeArea()
            if case let .digest(digest)? = snapshot.runCheckpoint?.content {
                DigestSheet(digest: digest, capture: true, onAnswer: { _ in })
                    .padding(24)
            }
        }
    }
}
