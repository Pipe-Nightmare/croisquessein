import CroisquesseinRemote
import SwiftUI

/// A remote client's account card: the Studio's figures for one account. Its hue across the top
/// and beside its name, the paused and cooling banners, each window's figure with its source, bar
/// and reset, and its workers in use. No config status, rules, reserve mark or canary: those stay
/// on the Studio. With a `control`, it can pause or resume new work there (S-104). An account
/// with no figure in any window says so.
package struct RemoteAccountCard: View {
    let card: AccountCapacity
    let now: Date?
    var compact = false
    var control: AccountControl?

    package init(card: AccountCapacity, now: Date?, compact: Bool = false, control: AccountControl? = nil) {
        self.card = card
        self.now = now
        self.compact = compact
        self.control = control
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 18) {
                AccountNameLine(name: card.name, hue: card.hue)
                AccountCapacityBody(card: card, now: now, compact: compact)
                if card.isUnavailable {
                    Label(AccountCapacityStrings.string("accounts.unavailable"), systemImage: "questionmark.circle")
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .accessibilityElement(children: .combine)
            if let control {
                PauseControl(card: card, control: control)
            }
        }
        .accountCardFrame(hue: card.hue, cooling: card.cooling != nil)
        .probedFrame(card.anchorName)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(card.anchorName)
    }
}

/// A remote card's pause control (S-104): whether it may act now, the open outcome, and what a
/// tap asks for (the pause state wanted).
package struct AccountControl {
    /// False while the view is stale or not yet read: link loss keeps the card, not its control.
    package let enabled: Bool
    package let outcome: AccountAction.Outcome?
    package let act: @MainActor (Bool) -> Void

    package init(enabled: Bool, outcome: AccountAction.Outcome?, act: @escaping @MainActor (Bool) -> Void) {
        self.enabled = enabled
        self.outcome = outcome
        self.act = act
    }

    /// A tap sends: enabled, with no answer awaited.
    package var canTap: Bool { enabled && outcome != .pending }

    /// The note under the button, in the `AccountCapacity` table: waiting, refused, no answer, or
    /// that the link is down. Nil with nothing to say.
    package var noteKey: String? {
        switch outcome {
        case .pending: "accounts.remote.pending"
        case .refused: "accounts.remote.refused"
        case .unknown: "accounts.remote.unknown"
        case nil: enabled ? nil : "accounts.remote.offline"
        }
    }
}

/// "Pause new work" or "Resume new work", outlined in the account's hue, and under it what became
/// of the last tap.
struct PauseControl: View {
    let card: AccountCapacity
    let control: AccountControl

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { control.act(!card.paused) } label: {
                Label(AccountCapacityStrings.pauseAction(paused: card.paused),
                      systemImage: card.paused ? "play.circle.fill" : "pause.circle.fill")
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Palette.raised, in: Capsule())
                    .overlay { Capsule().strokeBorder(card.hue, lineWidth: 2) }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!control.canTap)
            .opacity(control.canTap ? 1 : 0.45)
            .accessibilityLabel(Text(AccountCapacityStrings.pauseActionLabel(paused: card.paused, account: card.name)))
            .accessibilityIdentifier(card.anchorName + ".pause")
            .probedFrame(card.anchorName + ".pause")
            if let key = control.noteKey {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if control.outcome == .pending {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: symbol)
                            .font(.system(size: TypeScale.body + 1, weight: .semibold))
                            .foregroundStyle(control.outcome == nil ? Palette.textSecondary : StatusRole.attention.role)
                    }
                    Text(AccountCapacityStrings.string(key))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var symbol: String {
        switch control.outcome {
        case .refused: "xmark.octagon.fill"
        case .unknown: "questionmark.circle.fill"
        default: "wifi.slash"
        }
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
                    reserve: reserve, probeName: "\(card.anchorName).reset.\(figure.kind.rawValue)")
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
            // S-159: when it returns is read whole, wrapping in a narrow card rather than cut.
            Text(AccountCapacityStrings.returns(cooling, now: now))
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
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
    /// The name the reset reports its frame under to a test's layout probe (B-08).
    var probeName = "account.reset"
    @Environment(\.accountCardLocalisation) private var localisation

    static let barHeight: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(AccountCapacityStrings.windowName(figure.kind, bundle: localisation?.bundle))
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
                // S-159, B-08: a reset label is never cut; a narrow window, a two-unit countdown or a
                // long translation wraps it.
                Text(AccountCapacityStrings.reset(figure, now: now, bundle: localisation?.bundle,
                                                  locale: localisation?.locale ?? .current))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .probedFrame(probeName)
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
    @Environment(\.accountCardLocalisation) private var localisation

    var body: some View {
        Text(AccountCapacityStrings.source(figure, bundle: localisation?.bundle))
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

/// One locale's strings and formats for an account card's windows (B-08), so a test draws each
/// locale in one process. Nil, as in the apps, uses the app's own.
package struct AccountCardLocalisation {
    package let bundle: Bundle
    package let locale: Locale

    package init(bundle: Bundle, locale: Locale) {
        self.bundle = bundle
        self.locale = locale
    }
}

private struct AccountCardLocalisationKey: EnvironmentKey {
    static let defaultValue: AccountCardLocalisation? = nil
}

extension EnvironmentValues {
    package var accountCardLocalisation: AccountCardLocalisation? {
        get { self[AccountCardLocalisationKey.self] }
        set { self[AccountCardLocalisationKey.self] = newValue }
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
/// `compact`), or the empty state; under them, that rules and canaries are set on the Studio.
/// `control` gives each card its pause control (S-104); a capture passes none.
package struct RemoteAccountsList: View {
    let model: RemoteAccountsViewModel
    var compact = false
    var control: (@MainActor (AccountCapacity) -> AccountControl)?

    package init(model: RemoteAccountsViewModel, compact: Bool = false,
                 control: (@MainActor (AccountCapacity) -> AccountControl)? = nil) {
        self.model = model
        self.compact = compact
        self.control = control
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
                        RemoteAccountCard(card: card, now: model.now, compact: compact, control: control?(card))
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
    var control: (@MainActor (AccountCapacity) -> AccountControl)?

    package init(accounts: RemoteAccountsState, updated: Date, stale: Bool, compact: Bool = false,
                 control: (@MainActor (AccountCapacity) -> AccountControl)? = nil) {
        self.accounts = accounts
        self.updated = updated
        self.stale = stale
        self.compact = compact
        self.control = control
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            RemoteFreshness(stale: stale, updated: updated,
                            staleText: AccountCapacityStrings.string("accounts.remote.stale"))
            RemoteAccountsList(model: RemoteAccountsViewModel(remote: accounts), compact: compact, control: control)
        }
    }
}
