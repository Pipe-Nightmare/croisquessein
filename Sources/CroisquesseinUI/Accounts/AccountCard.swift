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
///
/// S-152: under its name the card says who the account is (a verified label, or the provider with
/// its identity unknown), then whether it can take the next item and every reason it cannot, with
/// the next reset. Under the windows it says how the usage was read and that a missing reading is
/// not zero, then each window's capacity profile. Weekly pacing joins the rules, and a setup check
/// that has not passed links to Configuration.
///
/// S-177: the readiness panel leads with one headline, whether the account takes new work or the
/// first reason it does not, and that reason's remedy beside it; every other reason stays below.
struct AccountCard: View {
    let card: AccountCardModel
    let now: Date?
    /// Whether the buttons can be pressed: the window has the engine's actions, or a capture draws them.
    var actionsEnabled = false
    var onPause: () -> Void = {}
    var onSetRules: () -> Void = {}
    var onRunCanary: () -> Void = {}
    /// S-152: opens the tool's setup check in Configuration.
    var onOpenSetup: () -> Void = {}

    static let ringWidth = AccountCardStyle.ringWidth

    /// The paused and cooling banners, the windows and the workers line are the part a remote
    /// client's card shares (S-103); the config note, reserve marks, rules and actions are this
    /// Mac's own.
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                AccountHeader(card: card)
                IdentityLine(card: card)
            }
            ReadinessPanel(card: card, now: now)
            if !card.config.getsWork {
                ConfigNote(config: card.config, enabled: actionsEnabled, onOpenSetup: onOpenSetup)
            }
            AccountCapacityBody(card: card.capacity, now: now,
                                reserve: (mark: card.reserveMark, percent: card.rule.reservePercent))
            UsageNote(card: card, now: now)
            ProfileList(card: card)
            RulesList(card: card)
            ActionsRow(
                card: card, now: now, enabled: actionsEnabled, onPause: onPause, onSetRules: onSetRules,
                onRunCanary: onRunCanary)
        }
        .accountCardFrame(hue: card.hue, cooling: card.cooling != nil)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(card.anchor.name)
    }
}

/// The account's hue as a dot, its name, and its config status as symbol, colour and word.
private struct AccountHeader: View {
    let card: AccountCardModel

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            AccountNameLine(name: card.name, hue: card.hue)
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

/// Why a tool without a passed canary gets no work, the failure's reason when there is one, and
/// (S-152) the link to its setup check in Configuration.
private struct ConfigNote: View {
    let config: AccountConfigStatus
    let enabled: Bool
    let onOpenSetup: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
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
            Button(action: onOpenSetup) {
                Label(WorkspaceStrings.text("workspace.account.setup"), systemImage: "wrench.and.screwdriver")
            }
            .buttonStyle(AccountButtonStyle())
            .disabled(!enabled)
            .accessibilityLabel(Text(verbatim: WorkspaceStrings.text("workspace.account.setup.label")))
        }
    }
}

/// S-152: the verified label the adapter supplied, or the provider with its identity unknown.
private struct IdentityLine: View {
    let card: AccountCardModel

    var body: some View {
        Label {
            Text(verbatim: WorkspaceStrings.identity(card))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: card.identity == nil ? "person.crop.circle.badge.questionmark" : "person.crop.circle.badge.checkmark")
        }
        .typeStyle(.body)
        .foregroundStyle(Palette.textSecondary)
        .accessibilityElement(children: .combine)
    }
}

/// S-152: whether the account can take the next item, as symbol, colour and words, every reason
/// it cannot in full, and the next reset, on `raised`.
///
/// S-177: one headline leads: whether the account takes new work, or the reason the chooser
/// weighs first, with that reason's remedy beside it. The reason in full follows, then every
/// other reason under "Also holding it back", then the next reset. An account with no usage read
/// says so in its headline, and a closed ledger reads as unknown, never as available.
private struct ReadinessPanel: View {
    let card: AccountCardModel
    let now: Date?
    var body: some View {
        let availability = card.availability
        let status = availability.status
        // Everything after the symbol shares one text column, so the reasons line up under the headline.
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: status.symbol)
                .foregroundStyle(status.role)
                .typeStyle(.body)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: AccountAvailabilityStrings.headline(availability))
                        .typeStyle(.body)
                        .fontWeight(.bold)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let remedy = AccountAvailabilityStrings.remedy(availability, now: now) {
                        Label {
                            Text(verbatim: remedy)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "arrow.turn.down.right")
                                .foregroundStyle(Palette.textSecondary)
                        }
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textPrimary)
                        .accessibilityIdentifier("\(card.anchor.name).remedy")
                    }
                }
                if let lead = availability.lead {
                    reason(lead)
                }
                if !availability.others.isEmpty {
                    Text(verbatim: AccountAvailabilityStrings.also())
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(Palette.textSecondary)
                        .padding(.top, 2)
                    ForEach(Array(availability.others.enumerated()), id: \.offset) { _, other in
                        reason(other)
                    }
                }
                Text(verbatim: WorkspaceStrings.nextReset(card, now: now))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: AccountAvailabilityStrings.spoken(card, now: now)))
        .accessibilityIdentifier("\(card.anchor.name).readiness")
    }
    private func reason(_ reason: AccountReadinessReason) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: "•")
                .foregroundStyle(Palette.textSecondary)
            Text(verbatim: WorkspaceStrings.reason(reason, workers: card.workersInUse))
                .foregroundStyle(Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .typeStyle(.body)
    }
}
/// S-152: how the usage was read, the source's own words when there are any, and, beside a window
/// with no data, that a missing reading is not zero.
private struct UsageNote: View {
    let card: AccountCardModel
    let now: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                switch card.usage {
                case .failed, .unavailable:
                    Image(systemName: StatusRole.attention.symbol)
                        .foregroundStyle(StatusRole.attention.role)
                default:
                    EmptyView()
                }
                Text(verbatim: WorkspaceStrings.usage(card.usage, now: now))
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .typeStyle(.body)
            if let detail = WorkspaceStrings.usageDetail(card.usage) {
                Text(verbatim: detail)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if card.explainsMissing {
                Text(verbatim: WorkspaceStrings.missing())
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// S-152: each window's capacity and what it rests on, and the tokens spent in it.
private struct ProfileList: View {
    let card: AccountCardModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: WorkspaceStrings.text("workspace.account.profile"))
                .typeStyle(.body)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
            ForEach(card.profile) { line in
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: WorkspaceStrings.profile(line))
                        .typeStyle(.body)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: WorkspaceStrings.spent(line))
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The rules the card's sheet sets, a name and a value each; an unset limit reads "not set".
private struct RulesList: View {
    let card: AccountCardModel

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
            line("accounts.rules.reserve", AccountsStrings.percent(Double(card.rule.reservePercent)), set: true)
            GridRow { // S-152: weekly pacing beside the reserve it works with
                Text(verbatim: WorkspaceStrings.text("workspace.account.rules.pacing"))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                Text(verbatim: WorkspaceStrings.toggle(card.rule.weeklyPacing))
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textPrimary)
            }
            .accessibilityElement(children: .combine)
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
