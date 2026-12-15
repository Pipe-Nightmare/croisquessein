import SwiftUI

extension BoardCard: CardContent {
    package var tierLabel: String { BoardStrings.tier(tier) }
    package var placementLabel: String? { placement.map { BoardStrings.placement($0) } }
    package var goesFirst: Bool { placement == .first }
    package var journeyLine: String? { journey?.line() }
    package var failures: [String] { journey?.failingTests ?? [] }
}
