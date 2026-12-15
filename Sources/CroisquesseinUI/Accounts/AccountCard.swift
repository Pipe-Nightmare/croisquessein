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

    static let ringWidth = AccountCardStyle.ringWidth

    /// The paused and cooling banners, the windows and the workers line are the part a remote
    /// client's card shares (S-103); the config note, reserve marks, rules and actions are this
    /// Mac's own.
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            AccountHeader(card: card)
            if !card.config.getsWork {
                ConfigNote(config: card.config)
            }
            AccountCapacityBody(card: card.capacity, now: now,
                                reserve: (mark: card.reserveMark, percent: card.rule.reservePercent))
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
