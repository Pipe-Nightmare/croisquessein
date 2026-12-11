import CroisquesseinKit
import SwiftUI

/// One account: its hue across the top and beside its name, its config status, each window's
/// figure with its source, bar and reset countdown, and its workers in use. A cooling account
/// carries the cooling banner (symbol, word and return time), its cooled window's bar in the
/// cooling role and a ring in it.
struct AccountCard: View {
    let card: AccountCardModel
    let now: Date?

    static let bandHeight: CGFloat = 6
    static let padding: CGFloat = 20
    static let ringWidth: CGFloat = 2.5

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            AccountHeader(card: card)
            if let cooling = card.cooling {
                CoolingBanner(cooling: cooling, now: now)
            }
            if !card.config.getsWork {
                ConfigNote(config: card.config)
            }
            HStack(alignment: .top, spacing: 24) {
                ForEach(card.windows) { figure in
                    WindowFigureView(
                        figure: figure, now: now,
                        role: card.cooling?.window == figure.kind ? StatusRole.cooling.role : card.hue)
                }
            }
            WorkersLine(count: card.workersInUse)
        }
        .padding(Self.padding)
        .padding(.top, Self.bandHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .top) {
            Rectangle().fill(card.hue).frame(height: Self.bandHeight)
        }
        .background(Palette.surface)
        .clipShape(shape)
        .overlay {
            if card.cooling != nil {
                shape.strokeBorder(StatusRole.cooling.role, lineWidth: Self.ringWidth)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(card.anchor.name)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
    }
}

/// The account's hue as a dot, its name, and its config status as symbol, colour and word.
private struct AccountHeader: View {
    let card: AccountCardModel

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(card.hue)
                .frame(width: 14, height: 14)
            Text(verbatim: card.name)
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                Image(systemName: card.config.symbol)
                    .font(.system(size: TypeScale.body + 2, weight: .semibold))
                    .foregroundStyle(card.config.role)
                Text(AccountsStrings.config(card.config))
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// The cooling role's symbol and word, and when the account returns to work, on `raised`.
private struct CoolingBanner: View {
    let cooling: AccountCooling
    let now: Date?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: cooling.status.symbol)
                .font(.system(size: TypeScale.body + 3, weight: .semibold))
                .foregroundStyle(cooling.status.role)
            Text(cooling.status.word)
                .typeStyle(.body)
                .fontWeight(.bold)
                .foregroundStyle(Palette.textPrimary)
            Text(AccountsStrings.returns(cooling, now: now))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Why a tool without a passed canary gets no work, and the failure's reason when there is one.
private struct ConfigNote: View {
    let config: AccountConfigStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(AccountsStrings.string("accounts.config.getsNoWork"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
            if case .unconfigured(let reason?) = config {
                Text(verbatim: reason)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One window: its name, the figure in the numeral style with its source word beside it (or
/// "no data"), a bar in `role`, and the reset countdown.
private struct WindowFigureView: View {
    let figure: AccountWindowFigure
    let now: Date?
    let role: PaletteRole

    static let barHeight: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AccountsStrings.windowName(figure.kind))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let used = figure.usedPercent {
                    Text(verbatim: AccountsStrings.percent(used))
                        .typeStyle(.numeral)
                        .foregroundStyle(Palette.textPrimary)
                        // "100%" beside its source tag must not wrap its sign onto a second line.
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                } else {
                    Text(verbatim: "—")
                        .typeStyle(.numeral)
                        .foregroundStyle(Palette.textSecondary)
                }
                SourceTag(figure: figure)
            }
            Bar(fill: figure.fill, role: role, hasData: figure.hasData)
                .frame(height: Self.barHeight)
            if figure.hasData {
                Text(AccountsStrings.reset(figure, now: now))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The figure's source word in an outlined capsule, so it reads as a label of the figure.
private struct SourceTag: View {
    let figure: AccountWindowFigure

    var body: some View {
        Text(AccountsStrings.source(figure))
            .typeStyle(.body)
            .fontWeight(.medium)
            .foregroundStyle(Palette.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .overlay {
                Capsule().strokeBorder(Palette.textSecondary, lineWidth: 1)
            }
            .lineLimit(1)
    }
}

/// The window's share used, on a `raised` track. A window with no data shows the track alone.
private struct Bar: View {
    let fill: Double
    let role: PaletteRole
    let hasData: Bool

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.raised)
                if hasData {
                    Capsule()
                        .fill(role)
                        .frame(width: max(proxy.size.height, proxy.size.width * fill))
                }
            }
        }
    }
}

/// "1 worker in use", beside a symbol in the running role when any are.
private struct WorkersLine: View {
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "person.2.fill")
                .font(.system(size: TypeScale.body + 1, weight: .semibold))
                .foregroundStyle(count > 0 ? StatusRole.running.role : Palette.textSecondary)
            Text(AccountsStrings.workers(count))
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }
}
