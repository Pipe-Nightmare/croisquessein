import CroisquesseinKit
import SwiftUI

// MARK: Review a single local start (S-139)

/// One review to open: the row by its queue key and repository, and the account a drop named.
public struct DispatchReviewRequest: Identifiable, Equatable, Sendable {
    public let item: String
    public let repository: String
    /// The account dropped on; nil lets the dispatcher choose.
    public let account: Provider?

    public init(item: String, repository: String, account: Provider? = nil) {
        self.item = item
        self.repository = repository
        self.account = account
    }

    public var id: String { "\(repository)\u{0}\(item)\u{0}\(account?.rawValue ?? "auto")" }
}

/// What a review shows, in the order it shows it, built from the dispatcher's own preview. Every
/// line is localized here so the strings can be checked without drawing anything.
public struct DispatchReviewModel: Equatable, Sendable {
    /// One account as the review lists it.
    public struct AccountLine: Equatable, Sendable, Identifiable {
        public let provider: Provider
        public let name: String
        /// "Takes this item", or the dispatcher's reason it was passed over.
        public let detail: String
        public let chosen: Bool
        public let excluded: Bool
        public var id: Provider { provider }
    }

    public let preview: DispatchPreview
    public let projects: [String]
    public let locale: Locale
    let bundle: Bundle?

    public init(preview: DispatchPreview, projects: [String] = [], bundle: Bundle? = nil, locale: Locale = .current) {
        self.preview = preview
        self.projects = projects
        self.bundle = bundle
        self.locale = locale
    }

    private func text(_ key: String) -> String { WorkspaceStrings.text(key, bundle: bundle) }

    private func format(_ key: String, _ arguments: any CVarArg...) -> String {
        String(format: text(key), locale: locale, arguments: arguments)
    }

    public var title: String { text("workspace.review.title") }

    /// "S-139 in alpha", naming the whole repository where another project ends the same way.
    public var target: String {
        format("workspace.review.target", preview.target.number,
               ProjectName.short(preview.target.repository, among: projects))
    }

    /// The full repository and queue key, which are what reach the worker.
    public var key: String {
        format("workspace.review.key", preview.target.repository, preview.target.item)
    }

    public var choice: String {
        switch preview.choice {
        case .automatic: text("workspace.review.choice.automatic")
        case .explicit(let provider): format("workspace.review.choice.explicit", provider.displayName)
        }
    }

    /// "Ready to start on Codex", "Waits: …" or "Not ready to start".
    public var readiness: String {
        if preview.ready, let account = preview.account {
            return format("workspace.review.ready", account.displayName)
        }
        if preview.refusals.isEmpty, let wait = preview.wait { return format("workspace.review.waits", wait) }
        return text("workspace.review.notReady")
    }

    public var readinessRole: StatusRole { preview.ready ? .landed : .attention }

    /// Why it would not start, in the dispatcher's own words.
    public var reasons: [String] { preview.refusals }

    /// S-171: one refusal as the review shows it. A missing setting is named as the item names it,
    /// with its remedy and the route to that setting; any other keeps the dispatcher's words.
    public struct ReasonLine: Equatable, Sendable, Identifiable {
        public let text: String
        public let blocker: StartCheck.Blocker?
        public let action: String?
        public let spokenAction: String?
        public var id: String { text }
    }

    /// S-171: every refusal, in the preview's order, each missing setting with its remedy beside it.
    public var reasonLines: [ReasonLine] {
        preview.refusals.map { refusal in
            guard let blocker = preview.blocker(for: refusal) else {
                return ReasonLine(text: refusal, blocker: nil, action: nil, spokenAction: nil)
            }
            let words = PolishProjectsStrings.blocker(.setup(blocker), now: nil, bundle: bundle, locale: locale)
            return ReasonLine(text: words.reason, blocker: .setup(blocker), action: words.action,
                              spokenAction: words.spokenAction)
        }
    }

    /// Out-of-order notes: the order passes the row over, and a start by hand logs the departure.
    public var skipped: [String] { preview.skipped.map { format("workspace.review.skipped", $0) } }

    public var orderNext: String? { preview.orderNext.map { format("workspace.review.orderNext", $0) } }

    public var accounts: [AccountLine] {
        preview.accounts.map { account in
            AccountLine(
                provider: account.provider, name: account.provider.displayName,
                // S-171: the account is only conditional while anything refuses the start.
                detail: account.chosen
                    ? (preview.ready ? text("workspace.review.account.chosen")
                        : PolishProjectsStrings.text("projects.review.account.conditional", bundle: bundle))
                    : account.note ?? text("workspace.review.account.available"),
                chosen: account.chosen, excluded: account.excluded)
        }
    }

    /// "No collisions with running work", "Collides with 1 running item", "… 2 running items".
    public var collisionCount: String { format("workspace.review.collisions", preview.collisions.count) }
    public var collisions: [String] { preview.collisions }

    /// "No workers running", "1 worker running", "2 workers running".
    public var running: String { format("workspace.review.running", preview.running) }
    /// "A run allows 1 worker at once", "A run allows 2 workers at once".
    public var limit: String { format("workspace.review.limit", preview.workerLimit) }
    /// "Stops after 1 item".
    public var stopRule: String { format("workspace.review.stop", DispatchPreview.itemLimit) }
    public var firstItem: String { format("workspace.review.first", preview.firstItem) }

    public var detailsTitle: String { text("workspace.review.details") }

    /// The disclosed worker details: model, effort, cost, fallback and the overrides allowed.
    public var details: [String] {
        var lines: [String] = []
        if let worker = preview.worker {
            if worker.cliDefault {
                lines.append(text("workspace.review.cliDefault"))
            } else if let model = worker.model {
                lines.append(format("workspace.review.model", model))
                lines.append(worker.effort.map { format("workspace.review.effort", $0) }
                    ?? text("workspace.review.effort.default"))
                if let units = worker.units {
                    lines.append(format("workspace.review.units", units.formatted(.number.locale(locale))))
                }
                if worker.factor > 1 {
                    lines.append(format("workspace.review.allowance", worker.factor.formatted(.number.locale(locale))))
                }
                if let price = worker.price {
                    lines.append(format("workspace.review.price",
                                        price.perToken.formatted(.number.locale(locale)), price.currency))
                } else {
                    lines.append(text("workspace.review.price.none"))
                }
                if let route = worker.route { lines.append(format("workspace.review.route", route)) }
            }
            lines.append(text(worker.effortFallback ? "workspace.review.fallback" : "workspace.review.fallback.none"))
        } else {
            lines.append(text("workspace.review.worker.none"))
        }
        lines.append(format("workspace.review.tier", preview.tier))
        if let tier = preview.tierOverride {
            lines.append(format("workspace.review.override.tier", tier))
        } else {
            lines.append(text("workspace.review.override.none"))
        }
        if let reason = preview.remoteCIOverride { lines.append(format("workspace.review.override.remoteCI", reason)) }
        return lines
    }

    /// Start is offered only when nothing refuses it.
    public var canStart: Bool { preview.ready }

    /// A saturated runner the named account may be confirmed past, as a drop always allowed.
    public var offersRemoteCIOverride: Bool {
        preview.remoteCIOverride != nil && preview.choice.account != nil
            && preview.refusals.count == 1
    }

    public var accessibilityLabel: String { format("workspace.review.accessibility", preview.target.number) }

    /// What a confirmation answered, as the review shows it beneath its buttons.
    public func outcome(_ outcome: DropOutcome) -> (headline: String, lines: [String], role: StatusRole) {
        switch outcome {
        case .started(let decision):
            (text("workspace.review.started"), [decision], .landed)
        case .waiting(let decision):
            (text("workspace.review.notStarted"), [decision], .attention)
        case .refused(let reasons):
            (text("workspace.review.notStarted"), reasons, .failed)
        case .remoteCIOverrideRequired(let reason), .failed(let reason):
            (text("workspace.review.notStarted"), [reason], .failed)
        }
    }
}

extension WorkspaceStrings {
    /// S-139's keys in the `Workspace` table.
    public static let reviewKeys = [
        "workspace.review.title", "workspace.review.target", "workspace.review.key",
        "workspace.review.choice.automatic", "workspace.review.choice.explicit", "workspace.review.ready",
        "workspace.review.waits", "workspace.review.notReady", "workspace.review.skipped", "workspace.review.orderNext",
        "workspace.review.accounts", "workspace.review.account.chosen", "workspace.review.account.available",
        "workspace.review.reasons", "workspace.review.collisions", "workspace.review.running", "workspace.review.limit",
        "workspace.review.stop", "workspace.review.first", "workspace.review.details", "workspace.review.cliDefault",
        "workspace.review.model", "workspace.review.effort", "workspace.review.effort.default", "workspace.review.units",
        "workspace.review.allowance", "workspace.review.price", "workspace.review.price.none", "workspace.review.route",
        "workspace.review.fallback", "workspace.review.fallback.none", "workspace.review.worker.none",
        "workspace.review.tier", "workspace.review.override.tier", "workspace.review.override.none",
        "workspace.review.override.remoteCI", "workspace.review.overrideRemoteCI", "workspace.review.cancel",
        "workspace.review.start", "workspace.review.started", "workspace.review.notStarted",
        "workspace.review.loading", "workspace.review.unavailable", "workspace.review.accessibility",
        "workspace.review.close",
    ]
}

/// The review itself: the exact row, readiness, account choice, what could collide, the worker
/// limit and stopping rule, then the worker's details behind a disclosure, and Cancel beside Start.
/// Start sends one confirmation and is then off, whatever comes back.
struct DispatchReviewView: View {
    let model: DispatchReviewModel
    /// Nil in a capture: the buttons are drawn and do nothing.
    var confirm: ((_ overridingRemoteCI: Bool) async -> DropOutcome)?
    var cancel: (() -> Void)?
    /// S-171: closes the review and opens a refusal's setting, with Back to the item; nil in a capture.
    var follow: ((SettingRoute) -> Void)?
    /// A capture's fixed answer, or nil.
    var shownOutcome: DropOutcome?
    var expanded = false
    @State private var showsDetails: Bool?
    @State private var sending = false
    @State private var outcome: DropOutcome?
    @Environment(\.drawsForCapture) private var drawsForCapture

    private var answer: DropOutcome? { outcome ?? shownOutcome }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.title)
                .font(.system(size: TypeScale.body + 4, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: model.target)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textPrimary)
                Text(verbatim: model.preview.target.title)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: model.key)
                    .typeStyle(.detail)
                    .foregroundStyle(Palette.textSecondary)
            }
            Label(model.choice, systemImage: model.preview.choice.account == nil ? "wand.and.stars" : "hand.point.right")
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
            readiness
            section("workspace.review.accounts") {
                ForEach(model.accounts) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: line.chosen ? "checkmark.circle.fill" : line.excluded ? "nosign" : "circle")
                            .foregroundStyle(line.chosen ? StatusRole.landed.role
                                             : line.excluded ? StatusRole.attention.role : Palette.textSecondary)
                            .accessibilityHidden(true)
                        Text(verbatim: line.name)
                            .fontWeight(.semibold)
                            .foregroundStyle(Palette.textPrimary)
                        Text(verbatim: line.detail)
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .typeStyle(.body)
                    .accessibilityElement(children: .combine)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Label(model.collisionCount, systemImage: model.collisions.isEmpty ? "checkmark.shield" : StatusRole.attention.symbol)
                    .foregroundStyle(model.collisions.isEmpty ? Palette.textSecondary : Palette.textPrimary)
                ForEach(model.collisions, id: \.self) { line in
                    Text(verbatim: line)
                        .foregroundStyle(Palette.textSecondary)
                        .padding(.leading, 24)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Label {
                    Text(verbatim: "\(model.running) · \(model.limit)")
                } icon: {
                    Image(systemName: "person.2")
                }
                .foregroundStyle(Palette.textSecondary)
                Label(model.stopRule, systemImage: "stop.circle")
                    .foregroundStyle(Palette.textSecondary)
                Label(model.firstItem, systemImage: "1.circle")
                    .foregroundStyle(Palette.textSecondary)
                if let next = model.orderNext {
                    Label(next, systemImage: "list.number")
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .typeStyle(.body)
            details
            buttons
            if let answer {
                let shown = model.outcome(answer)
                VStack(alignment: .leading, spacing: 4) {
                    Label(shown.headline, systemImage: shown.role.symbol)
                        .fontWeight(.semibold)
                        .foregroundStyle(shown.role.role)
                    ForEach(shown.lines, id: \.self) { line in
                        Text(verbatim: line)
                            .foregroundStyle(Palette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .typeStyle(.body)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(18)
        .frame(width: 440, alignment: .topLeading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.accessibilityLabel)
    }

    @ViewBuilder private var readiness: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(model.readiness, systemImage: model.readinessRole.symbol)
                .fontWeight(.semibold)
                .foregroundStyle(model.readinessRole.role)
            ForEach(model.reasonLines) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label {
                        Text(verbatim: line.text).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "xmark.circle")
                    }
                    .foregroundStyle(Palette.textPrimary)
                    if let blocker = line.blocker, let action = line.action {
                        Spacer(minLength: 6)
                        TraceActionButton(action, symbol: blocker.symbol) { follow?(blocker.route) }
                            .accessibilityLabel(line.spokenAction ?? action)
                            .disabled(follow == nil && !drawsForCapture)
                            .probedFrame("review.remedy.\(blocker.id)")
                    }
                }
                .padding(.leading, 4)
            }
            ForEach(model.skipped, id: \.self) { line in
                Text(verbatim: line)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .typeStyle(.body)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var details: some View {
        let open = showsDetails ?? expanded
        VStack(alignment: .leading, spacing: 4) {
            Button {
                showsDetails = !open
            } label: {
                Label(model.detailsTitle, systemImage: open ? "chevron.down" : "chevron.right")
                    .fontWeight(.semibold)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityValue(open ? Text(verbatim: "1") : Text(verbatim: "0"))
            if open {
                ForEach(model.details, id: \.self) { line in
                    Text(verbatim: line)
                        .foregroundStyle(Palette.textSecondary)
                        .padding(.leading, 22)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .typeStyle(.body)
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)
            Button(WorkspaceStrings.text(answer == nil ? "workspace.review.cancel" : "workspace.review.close")) {
                cancel?()
            }
            .buttonStyle(ReviewQuietStyle())
            .keyboardShortcut(.cancelAction)
            if model.offersRemoteCIOverride {
                Button(WorkspaceStrings.text("workspace.review.overrideRemoteCI")) { send(overridingRemoteCI: true) }
                    .buttonStyle(ReviewQuietStyle())
                    .disabled(sending || answer != nil)
            }
            Button {
                send(overridingRemoteCI: false)
            } label: {
                Label(WorkspaceStrings.text("workspace.review.start"), systemImage: "play.fill")
            }
            .buttonStyle(ResultActionStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canStart || sending || answer != nil || (confirm == nil && !drawsForCapture))
        }
    }

    private func send(overridingRemoteCI: Bool) {
        guard let confirm, !sending, outcome == nil else { return }
        sending = true
        Task { @MainActor in
            outcome = await confirm(overridingRemoteCI)
            sending = false
        }
    }

    private func section(_ key: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(WorkspaceStrings.text(key))
                .typeStyle(.detail)
                .fontWeight(.semibold)
                .foregroundStyle(Palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

/// Cancel and Close, drawn without an AppKit backing view so captures show them.
private struct ReviewQuietStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(Palette.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

/// Reads the review from the window's actions, then shows it. Cancelling closes it: a review holds
/// no claim, so there is nothing to undo.
struct DispatchReviewLoader: View {
    let request: DispatchReviewRequest
    let actions: (any BoardActions)?
    let projects: [String]
    let close: () -> Void
    /// S-171: a refusal's remedy, which closes the review first.
    var follow: ((SettingRoute) -> Void)?
    @State private var answer: ReviewOutcome?

    var body: some View {
        Group {
            switch answer {
            case .reviewed(let preview):
                DispatchReviewView(
                    model: DispatchReviewModel(preview: preview, projects: projects),
                    confirm: actions.map { actions in { overriding in await actions.confirm(preview, overridingRemoteCI: overriding) } },
                    cancel: close, follow: follow)
            case .refused(let reasons):
                unavailable(reasons)
            case .failed(let reason):
                unavailable([reason])
            case nil:
                Label(WorkspaceStrings.text("workspace.review.loading"), systemImage: "hourglass")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(18)
                    .frame(width: 440, alignment: .leading)
            }
        }
        .task(id: request.id) {
            guard let actions else {
                answer = .failed(BoardActionStrings.noReview)
                return
            }
            answer = await actions.review(request.item, repository: request.repository, account: request.account)
        }
    }

    private func unavailable(_ reasons: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(WorkspaceStrings.text("workspace.review.unavailable"), systemImage: StatusRole.attention.symbol)
                .fontWeight(.semibold)
                .foregroundStyle(StatusRole.attention.role)
            ForEach(reasons, id: \.self) { Text(verbatim: $0).foregroundStyle(Palette.textPrimary) }
            HStack {
                Spacer()
                Button(WorkspaceStrings.text("workspace.review.close"), action: close)
                    .buttonStyle(ReviewQuietStyle())
                    .keyboardShortcut(.cancelAction)
            }
        }
        .typeStyle(.body)
        .padding(18)
        .frame(width: 440, alignment: .leading)
    }
}

extension View {
    /// Presents the review `request` names, from the item's Work this item, its menu or a drop.
    func dispatchReview(_ request: Binding<DispatchReviewRequest?>, projects: [String] = []) -> some View {
        modifier(DispatchReviewPresenter(request: request, projects: projects))
    }
}

private struct DispatchReviewPresenter: ViewModifier {
    @Binding var request: DispatchReviewRequest?
    let projects: [String]
    @Environment(\.boardActions) private var actions
    @Environment(\.navigation) private var navigation

    func body(content: Content) -> some View {
        content.sheet(item: $request) { current in
            DispatchReviewLoader(request: current, actions: actions, projects: projects, close: { request = nil },
                                 follow: navigation.map { navigation in
                                     { route in
                                         // A review holds no claim: closing it first leaves nothing behind.
                                         request = nil
                                         navigation.follow(route, link: "review.remedy")
                                     }
                                 })
                .background(Palette.surface)
        }
    }
}
