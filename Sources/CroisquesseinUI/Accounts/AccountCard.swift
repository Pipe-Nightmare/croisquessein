import CroisquesseinKit
import SwiftUI

/// One account: its hue across the top and beside its name, its config status, each window's
/// figure with its source, bar and reset countdown, and its workers in use. A cooling account
/// carries the cooling banner (symbol, word and return time), its cooled window's bar in the
/// cooling role and a ring in it. A paused account says so, and that its running sessions carry
/// on. Each bar carries the reserve's mark, and the rules (reserve, maximum length and turns,
/// child agents) are listed, an unset limit reading "not set". Pause or Resume, Set rules and Run
/// canary close the card (S-57); Run canary is disabled inside S-13's 30-minute limit and says when
/// the next one is allowed.
struct AccountCard: View {
    let card: AccountCardModel
    let now: Date?
    /// Whether the buttons can be pressed: the window has the engine's actions, or a capture draws them.
    var actionsEnabled = false
    var onPause: () -> Void = {}
    var onSetRules: () -> Void = {}
    var onRunCanary: () -> Void = {}

    static let bandHeight: CGFloat = 6
    static let padding: CGFloat = 20
    static let ringWidth: CGFloat = 2.5

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            AccountHeader(card: card)
            if card.paused {
                PausedBanner()
            }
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
                        role: card.cooling?.window == figure.kind ? StatusRole.cooling.role : card.hue,
                        reserve: card.reserveMark, reservePercent: card.rule.reservePercent)
                }
            }
            WorkersLine(count: card.workersInUse)
            RulesList(card: card)
            ActionsRow(
                card: card, now: now, enabled: actionsEnabled, onPause: onPause, onSetRules: onSetRules,
                onRunCanary: onRunCanary)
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
    /// Where the reserve's mark sits on the bar, 0 to 1.
    let reserve: Double
    let reservePercent: Int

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
            Bar(fill: figure.fill, role: role, hasData: figure.hasData, reserve: reserve)
                .frame(height: Self.barHeight)
                .accessibilityLabel(Text(String(
                    format: AccountsStrings.string("accounts.reserveMark"),
                    AccountsStrings.percent(Double(reservePercent)))))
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

/// The window's share used, on a `raised` track, with the reserve's mark across it in the
/// primary text role: new work stops once the fill passes the mark. A window with no data shows
/// the track and the mark alone.
private struct Bar: View {
    let fill: Double
    let role: PaletteRole
    let hasData: Bool
    let reserve: Double

    static let markWidth: CGFloat = 2.5
    static let markOverhang: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.raised)
                if hasData {
                    Capsule()
                        .fill(role)
                        .frame(width: max(proxy.size.height, proxy.size.width * fill))
                }
                Capsule()
                    .fill(Palette.textPrimary)
                    .frame(width: Self.markWidth, height: proxy.size.height + Self.markOverhang * 2)
                    .offset(x: min(max(proxy.size.width * reserve - Self.markWidth / 2, 0), proxy.size.width - Self.markWidth))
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

/// A paused account: the pause symbol in the waiting role, the word, and that running sessions
/// carry on, on `raised`.
private struct PausedBanner: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: TypeScale.body + 3, weight: .semibold))
                .foregroundStyle(StatusRole.waiting.role)
            Text(AccountsStrings.string("accounts.paused"))
                .typeStyle(.body)
                .fontWeight(.bold)
                .foregroundStyle(Palette.textPrimary)
            Text(AccountsStrings.string("accounts.paused.note"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The rules the card's sheet sets, a name and a value each; an unset limit reads "not set".
private struct RulesList: View {
    let card: AccountCardModel

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
            line("accounts.rules.reserve", AccountsStrings.percent(Double(card.rule.reservePercent)), set: true)
            line("accounts.rules.maxLength", AccountsStrings.maxLength(card.limits), set: card.limits.maxMinutes != nil)
            line("accounts.rules.maxTurns", AccountsStrings.maxTurns(card.limits), set: card.limits.maxTurns != nil)
            line("accounts.rules.childAgents", AccountsStrings.childAgents(card.limits),
                 set: card.limits.maxChildAgents != nil)
        }
    }

    private func line(_ key: String, _ value: String, set: Bool) -> some View {
        GridRow {
            Text(AccountsStrings.string(key))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
            Text(verbatim: value)
                .typeStyle(.body)
                .fontWeight(set ? .semibold : .regular)
                .foregroundStyle(set ? Palette.textPrimary : Palette.textSecondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Pause or Resume, Set rules and Run canary, and under them, while Run canary is disabled, when
/// the next canary is allowed.
private struct ActionsRow: View {
    let card: AccountCardModel
    let now: Date?
    let enabled: Bool
    let onPause: () -> Void
    let onSetRules: () -> Void
    let onRunCanary: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Side by side where they fit; a locale with longer words stacks them.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(alignment: .leading, spacing: 6) { buttons }
            }
            .buttonStyle(AccountButtonStyle())
            .disabled(!enabled)
            .help(enabled ? "" : AccountsStrings.string("accounts.action.unavailable"))
            if let next = AccountsStrings.nextCanary(card.canary, now: now) {
                Text(verbatim: next)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button(action: onPause) {
            Label(AccountsStrings.pauseTitle(card), systemImage: card.paused ? "play.fill" : "pause.fill")
        }
        Button(action: onSetRules) {
            Label(AccountsStrings.string("accounts.action.setRules"), systemImage: "slider.horizontal.3")
        }
        Button(action: onRunCanary) {
            Label(AccountsStrings.string("accounts.action.runCanary"), systemImage: "checkmark.seal")
        }
        .disabled(!card.canary.isEnabled)
    }
}
