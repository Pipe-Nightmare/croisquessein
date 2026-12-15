import CroisquesseinRemote
import SwiftUI

/// The Studio's recent outcomes on both Boards (S-101): each item's landing in the card's own
/// status language, newest first, with the Studio's time. Nothing shows while there are none.
package struct RecentOutcomes: View {
    let outcomes: [RemoteBoardState.Outcome]

    package init(_ outcomes: [RemoteBoardState.Outcome]) {
        self.outcomes = outcomes.newestFirst
    }

    package var body: some View {
        if !outcomes.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(BoardStrings.string("board.recent.title"))
                    .typeStyle(.title)
                    .accessibilityAddTraits(.isHeader)
                // Two hidden paths can share the "…" label, so the place is the identity.
                ForEach(Array(outcomes.enumerated()), id: \.offset) { _, outcome in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: outcome.id)
                            .typeStyle(.body)
                            .fontWeight(.bold)
                            .monospaced()
                            .lineLimit(1)
                        StatusLine(status: outcome.boardStatus)
                        Text(verbatim: outcome.dateText())
                            .typeStyle(.detail)
                            .monospacedDigit()
                            .foregroundStyle(Palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surface(.raised, padding: 12)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(outcome.accessibilityText())
                    .accessibilityIdentifier("outcome-" + outcome.id)
                }
            }
        }
    }
}
