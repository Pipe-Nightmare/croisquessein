import CroisquesseinKit
import SwiftUI

struct WorkerPolicySection: View {
    @Binding var settings: WorkerSettings
    var clock: any CroisquesseinClock = SystemClock()
    @State private var provider: Provider = .codex
    @State private var mechanical = true

    private var account: Binding<WorkerSettings.Account> {
        Binding(get: { settings[provider] }, set: { value in
            var next = value
            if next.policy != settings[provider].policy {
                next.policy.revision = settings[provider].policy.revision + 1
            }
            settings[provider] = next
        })
    }

    var body: some View {
        let policy = account.policy
        Section {
            Picker(label("account"), selection: $provider) {
                ForEach(Provider.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            TextField(label("default"), text: policy.capable)
            TextField(label("effort"), text: policy.effort)
            TextField(label("fast"), text: policy.fast)
            TextField(label("fastEffort"), text: policy.fastEffort)
            TextField(label("exclude"), text: list(policy.excluded))
            Toggle(label("promotion"), isOn: Binding(get: { policy.wrappedValue.allowance != nil }, set: { enabled in
                let now = clock.now
                policy.wrappedValue.allowance = enabled
                    ? .init(model: policy.wrappedValue.capable, start: now, end: now + 86400, factor: 2) : nil
            }))
            if let allowance = Binding(policy.allowance) {
                TextField(label("model"), text: allowance.model)
                TextField(label("factor"), value: allowance.factor, format: .number)
                DatePicker(label("start"), selection: allowance.start)
                DatePicker(label("end"), selection: allowance.end)
            }
            DisclosureGroup(label("estimates")) {
                let names = [policy.wrappedValue.capable, policy.wrappedValue.fast]
                ForEach(Set(names).sorted().filter { !$0.isEmpty }, id: \.self) { name in
                    let estimate = Binding<WorkerPolicy.Capability>(
                        get: { account.wrappedValue.preview[name] ?? .init(efforts: [], units: 0) },
                        set: { account.wrappedValue.preview[name] = $0 })
                    TextField(name + " · " + label("units"), value: estimate.units, format: .number)
                    TextField(name + " · " + label("supported"), text: list(estimate.efforts))
                }
            }
            Toggle(label("mechanical"), isOn: $mechanical)
            TimelineView(.periodic(from: clock.now, by: 1)) { _ in
                WorkerPreview(account: account.wrappedValue, mechanical: mechanical, now: clock.now)
            }
        } header: {
            Text(label("title"))
        } footer: {
            Text(label("footer"))
        }
    }

    private func list(_ values: Binding<[String]>) -> Binding<String> {
        Binding(get: { values.wrappedValue.joined(separator: ",") }, set: {
            values.wrappedValue = $0.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        })
    }

    enum Example { case configured, missing, warning, excluded }

    static func capture(_ example: Example) -> some View {
        var account = WorkerSettings.Account()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        account.policy.capable = "Atlas"
        account.policy.fast = "Swiftlet"
        account.policy.effort = "high"
        account.policy.fastEffort = "low"
        account.policy.allowance = .init(model: "Atlas", start: now - 3600, end: now + 3600, factor: 3)
        if example != .missing {
            account.preview = ["Atlas": .init(efforts: ["high"], units: 12),
                               "Swiftlet": .init(efforts: ["low"], units: 6)]
        }
        if example == .warning {
            account.policy.allowance?.end = now - 7200
            account.preview["Swiftlet"]?.efforts = []
        }
        if example == .excluded { account.policy.excluded = ["Atlas"] }
        return VStack(alignment: .leading, spacing: 16) {
            Text(label("title")).font(.title2.bold())
            LabeledContent(label("account"), value: Provider.codex.displayName)
            LabeledContent(label("default"), value: account.policy.capable)
            LabeledContent(label("fast"), value: account.policy.fast)
            LabeledContent(label("promotion"), value: "Atlas ×3")
            if example == .excluded { LabeledContent(label("exclude"), value: "Atlas") }
            Divider()
            Text(label("mechanical")).font(.headline)
            WorkerPreview(account: account, mechanical: true, now: now)
            Text(label("footer")).font(.callout).foregroundStyle(Palette.textSecondary)
        }
        .padding(24)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.ground)
    }
}

enum WorkerStrings {
    static func text(_ key: String, bundle: Bundle = .module) -> String {
        bundle.localizedString(forKey: key, value: nil, table: "WorkerPolicy")
    }

    static func count(_ units: Double, bundle: Bundle = .module, locale: Locale = .current) -> String {
        String(format: text("count", bundle: bundle), locale: locale, units.formatted(.number.locale(locale)))
    }
}

private func label(_ key: String) -> String { WorkerStrings.text(key) }

private struct WorkerPreview: View {
    let account: WorkerSettings.Account
    let mechanical: Bool
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("now", at: now)
            if let allowance = account.policy.allowance {
                if allowance.start < allowance.end && allowance.factor > 1 {
                    row("before", at: max(allowance.start, allowance.end - 1))
                    row("after", at: allowance.end)
                } else {
                    Text(label("invalid"))
                }
            }
        }
    }

    private func row(_ key: String, at date: Date) -> some View {
        let request = WorkerPolicy.Request(tier: mechanical ? .fast : .default,
                                           boundedMechanical: mechanical, capabilities: account.preview)
        let choice = account.policy.resolve(request, at: date)
        return HStack(spacing: 12) {
            Capsule().fill(choice.factor > 1 ? Palette.tier1 : Palette.tier2).frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(label(key)).font(.caption.bold()).foregroundStyle(Palette.textSecondary)
                if let model = choice.model, let units = choice.units {
                    HStack {
                        Text(model).bold()
                        Text(choice.effort ?? label("automatic"))
                        Spacer()
                        Text(WorkerStrings.count(units)).monospacedDigit()
                        if choice.factor > 1 { Text("×" + choice.factor.formatted()).bold() }
                    }
                }
                Text(label(choice.reason.rawValue)).font(.callout)
                if choice.effortFallback { Text(label("fallback")).font(.callout) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
    }
}
