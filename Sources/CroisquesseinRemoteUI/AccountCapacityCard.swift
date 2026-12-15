import CroisquesseinRemote
import SwiftUI

/// A remote client's account card: the Studio's figures for one account, read-only. Its hue
/// across the top and beside its name, the paused and cooling banners, each window's figure with
/// its source, bar and reset, and its workers in use. No config status, rules, reserve mark or
/// actions: those stay on the Studio. An account with no figure in any window says so.
package struct RemoteAccountCard: View {
    let card: AccountCapacity
    let now: Date?
    var compact = false

    package init(card: AccountCapacity, now: Date?, compact: Bool = false) {
        self.card = card
        self.now = now
        self.compact = compact
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            AccountNameLine(name: card.name, hue: card.hue)
            AccountCapacityBody(card: card, now: now, compact: compact)
            if card.isUnavailable {
                Label(AccountCapacityStrings.string("accounts.unavailable"), systemImage: "questionmark.circle")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .accountCardFrame(hue: card.hue, cooling: card.cooling != nil)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(card.anchorName)
    }
}

/// What every card draws under its header: the paused and cooling banners, the windows (side by
/// side, or stacked when `compact`) and the workers line. `reserve` puts the Mac's reserve mark on
/// each bar; a remote card passes none.
package struct AccountCapacityBody: View {
    let card: AccountCapacity
    let now: Date?
    var compact = false
    var reserve: (mark: Double, percent: Int)?

    package init(card: AccountCapacity, now: Date?, compact: Bool = false, reserve: (mark: Double, percent: Int)? = nil) {
        self.card = card
        self.now = now
        self.compact = compact
        self.reserve = reserve
    }

    package var body: some View {
        if card.paused {
            PausedBanner()
        }
        if let cooling = card.cooling {
            CoolingBanner(cooling: cooling, now: now)
        }
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                             : AnyLayout(HStackLayout(alignment: .top, spacing: 24))
        layout {
            ForEach(card.windows) { figure in
                WindowFigureView(
                    figure: figure, now: now,
                    role: card.cooling?.window == figure.kind ? StatusRole.cooling.role : card.hue,
                    reserve: reserve)
            }
        }
        WorkersLine(count: card.workersInUse)
    }
}

/// The account's hue as a dot and its name.
package struct AccountNameLine: View {
    let name: String
    let hue: PaletteRole

    package init(name: String, hue: PaletteRole) {
        self.name = name
        self.hue = hue
    }

    package var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(hue)
                .frame(width: 14, height: 14)
            Text(verbatim: name)
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1)
        }
    }
}

/// The cooling role's symbol and word, and when the account returns to work, on `raised`.
struct CoolingBanner: View {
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
            Text(AccountCapacityStrings.returns(cooling, now: now))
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

/// A paused account: the pause symbol in the waiting role, the word, and that running sessions
/// carry on, on `raised`.
struct PausedBanner: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: TypeScale.body + 3, weight: .semibold))
                .foregroundStyle(StatusRole.waiting.role)
            Text(AccountCapacityStrings.string("accounts.paused"))
                .typeStyle(.body)
                .fontWeight(.bold)
                .foregroundStyle(Palette.textPrimary)
            Text(AccountCapacityStrings.string("accounts.paused.note"))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                // A narrow card wraps the note rather than cutting it.
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// One window: its name, the figure in the numeral style with its source word beside it (or
/// "no data"), a bar in `role`, and the reset countdown.
struct WindowFigureView: View {
    let figure: AccountWindowFigure
    let now: Date?
    let role: PaletteRole
    /// Where the reserve's mark sits on the bar, 0 to 1, and its percentage; nil draws no mark.
    let reserve: (mark: Double, percent: Int)?

    static let barHeight: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AccountCapacityStrings.windowName(figure.kind))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let used = figure.usedPercent {
                    Text(verbatim: AccountCapacityStrings.percent(used))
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
            CapacityBar(fill: figure.fill, role: role, hasData: figure.hasData, reserve: reserve?.mark)
                .frame(height: Self.barHeight)
                .accessibilityLabel(Text(barLabel))
            if figure.hasData {
                Text(AccountCapacityStrings.reset(figure, now: now))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var barLabel: String {
        guard let reserve else { return AccountCapacityStrings.used(figure) }
        return String(format: AccountCapacityStrings.string("accounts.reserveMark"),
                      AccountCapacityStrings.percent(Double(reserve.percent)))
    }
}

/// The figure's source word in an outlined capsule, so it reads as a label of the figure.
private struct SourceTag: View {
    let figure: AccountWindowFigure

    var body: some View {
        Text(AccountCapacityStrings.source(figure))
            .typeStyle(.body)
            .fontWeight(.medium)
            .foregroundStyle(Palette.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .overlay {
                Capsule().strokeBorder(Palette.textSecondary, lineWidth: 1)
            }
            .lineLimit(1)
            // The figure shrinks before its source word is cut: a half-width tablet card has room for both.
            .fixedSize()
    }
}

/// The window's share used, on a `raised` track, with the reserve's mark across it in the
/// primary text role when there is one: new work stops once the fill passes the mark. A window
/// with no data shows the track (and the mark) alone.
private struct CapacityBar: View {
    let fill: Double
    let role: PaletteRole
    let hasData: Bool
    let reserve: Double?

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
                if let reserve {
                    Capsule()
                        .fill(Palette.textPrimary)
                        .frame(width: Self.markWidth, height: proxy.size.height + Self.markOverhang * 2)
                        .offset(x: min(max(proxy.size.width * reserve - Self.markWidth / 2, 0),
                                       proxy.size.width - Self.markWidth))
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
            Text(AccountCapacityStrings.workers(count))
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The card sizes both shells share.
package enum AccountCardStyle {
    package static let bandHeight: CGFloat = 6
    package static let padding: CGFloat = 20
    package static let ringWidth: CGFloat = 2.5
}

extension View {
    /// An account card's frame: its padding, the hue's band across the top on `surface`, and the
    /// cooling ring while it cools.
    package func accountCardFrame(hue: PaletteRole, cooling: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Surfaces.cornerRadius, style: .continuous)
        return self
            .padding(AccountCardStyle.padding)
            .padding(.top, AccountCardStyle.bandHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .top) {
                Rectangle().fill(hue).frame(height: AccountCardStyle.bandHeight)
            }
            .background(Palette.surface)
            .clipShape(shape)
            .overlay {
                if cooling {
                    shape.strokeBorder(StatusRole.cooling.role, lineWidth: AccountCardStyle.ringWidth)
                }
            }
    }
}

/// A remote client's Accounts: the title, then the Studio's cards (side by side, or stacked when
/// `compact`), or the empty state; under them, that pause, rules and canaries are set on the Studio.
package struct RemoteAccountsList: View {
    let model: RemoteAccountsViewModel
    var compact = false

    package init(model: RemoteAccountsViewModel, compact: Bool = false) {
        self.model = model
        self.compact = compact
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(AccountCapacityStrings.string("accounts.title"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
            if model.cards.isEmpty {
                let text = RemoteAccountsViewModel.emptyText()
                VStack(alignment: .leading, spacing: 6) {
                    Text(text.title).typeStyle(.body).fontWeight(.semibold).foregroundStyle(Palette.textPrimary)
                    Text(text.detail).typeStyle(.body).foregroundStyle(Palette.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .surface(.surface)
                .accessibilityElement(children: .combine)
            } else {
                let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: Surfaces.gap))
                                     : AnyLayout(HStackLayout(alignment: .top, spacing: Surfaces.gap))
                layout {
                    ForEach(model.cards) { card in
                        RemoteAccountCard(card: card, now: model.now, compact: compact)
                    }
                }
                Label(AccountCapacityStrings.string("accounts.remote.readOnly"), systemImage: "desktopcomputer")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
    }
}

/// A tablet's Accounts pane: whether the view is fresh or the last one known and when it was read,
/// then the list. Stale keeps the cards and says so.
package struct RemoteAccountsPane: View {
    let accounts: RemoteAccountsState
    let updated: Date
    let stale: Bool
    var compact = false

    package init(accounts: RemoteAccountsState, updated: Date, stale: Bool, compact: Bool = false) {
        self.accounts = accounts
        self.updated = updated
        self.stale = stale
        self.compact = compact
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            RemoteFreshness(stale: stale, updated: updated,
                            staleText: AccountCapacityStrings.string("accounts.remote.stale"))
            RemoteAccountsList(model: RemoteAccountsViewModel(remote: accounts), compact: compact)
        }
    }
}
