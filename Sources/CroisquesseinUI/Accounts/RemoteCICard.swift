import CroisquesseinKit
import SwiftUI

/// Remote CI beside the accounts: each runner kind's queued and running jobs and oldest wait, a
/// saturated kind marked with the waiting role's symbol and the word, and the reading's source and
/// age, or "no data". It has no hue, no anchor and no actions, so it is never taken for an account.
struct RemoteCICard: View {
    let card: RemoteCICardModel
    let now: Date?

    static let width: CGFloat = 300

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "server.rack")
                        .font(.system(size: TypeScale.body + 3, weight: .semibold))
                        .foregroundStyle(Palette.textSecondary)
                    Text(AccountsStrings.string("accounts.remoteCI.title"))
                        .typeStyle(.title)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    RemoteCISourceTag(card: card)
                }
                StatusLineText(card: card, now: now)
            }
            ForEach(card.kinds) { kind in
                RunnerKindRow(kind: kind)
            }
        }
        .padding(AccountCardStyle.padding)
        .frame(width: Self.width, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("remote-ci")
    }
}

/// "reported", "stale" or "no data" in an outlined capsule, as a window's source on an account card.
private struct RemoteCISourceTag: View {
    let card: RemoteCICardModel

    var body: some View {
        Text(AccountsStrings.remoteCISource(card))
            .typeStyle(.body)
            .fontWeight(.medium)
            .foregroundStyle(Palette.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .overlay { Capsule().strokeBorder(Palette.textSecondary, lineWidth: 1) }
            .lineLimit(1)
    }
}

/// How old the reading is; a stale one leads with the attention symbol and gives the failure.
private struct StatusLineText: View {
    let card: RemoteCICardModel
    let now: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if case .stale = card.freshness {
                    Image(systemName: StatusRole.attention.symbol)
                        .font(.system(size: TypeScale.body, weight: .semibold))
                        .foregroundStyle(StatusRole.attention.role)
                }
                Text(AccountsStrings.remoteCIStatus(card, now: now))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            switch card.freshness {
            case .stale(_, let failure) where !failure.isEmpty, .noData(.failed(let failure)) where !failure.isEmpty:
                Text(verbatim: failure)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            default:
                EmptyView()
            }
        }
    }
}

/// One runner kind on `raised`: its name, saturation mark, queued and running jobs, oldest wait.
private struct RunnerKindRow: View {
    let kind: RemoteCIKindModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: kind.name)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let saturation = kind.saturation {
                    Image(systemName: saturation.symbol)
                        .font(.system(size: TypeScale.body + 1, weight: .semibold))
                        .foregroundStyle(saturation.role)
                    Text(AccountsStrings.saturated(saturation))
                        .typeStyle(.body)
                        .fontWeight(.bold)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                }
            }
            Text(AccountsStrings.jobsQueued(kind.queued))
                .typeStyle(.title)
                .monospacedDigit()
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
            Text(AccountsStrings.jobsRunning(kind.running))
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
            Text(AccountsStrings.oldestWait(kind))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .overlay {
            if let saturation = kind.saturation {
                RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous)
                    .strokeBorder(saturation.role, lineWidth: 2)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
