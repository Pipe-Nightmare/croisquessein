import CroisquesseinKit
import SwiftUI

/// The plan shown before an attended run can dispatch its first item.
public struct GateSheet: View {
    let gate: RunGate
    let answer: (RunCheckpoint.Answer) -> Void
    let capture: Bool

    public init(gate: RunGate, onAnswer: @escaping (RunCheckpoint.Answer) -> Void) {
        self.init(gate: gate, capture: false, onAnswer: onAnswer)
    }

    private init(gate: RunGate, capture: Bool, onAnswer: @escaping (RunCheckpoint.Answer) -> Void) {
        self.gate = gate
        self.capture = capture
        self.answer = onAnswer
    }

    public var body: some View {
        CheckpointSheet(
            title: GateStrings.text("gate.title"), detail: GateStrings.bound(gate.bound),
            symbol: "list.bullet.clipboard", capture: capture, answer: answer
        ) {
            CheckpointSection(title: GateStrings.text("section.decisions"), rows: gate.decisions.map(GateRow.init))
            CheckpointSection(title: GateStrings.text("section.maintainer"), rows: gate.maintainerRows)
            CheckpointSection(title: GateStrings.text("section.plan"), rows: gate.plan, ordered: true)
        }
    }

    static func capture(_ snapshot: CroisquesseinSnapshot) -> some View {
        ZStack {
            Rectangle().fill(Palette.ground).ignoresSafeArea()
            if case let .gate(gate)? = snapshot.runCheckpoint?.content {
                GateSheet(gate: gate, capture: true, onAnswer: { _ in })
                    .padding(24)
            }
        }
    }
}

struct CheckpointSheet<Content: View>: View {
    let title: String
    let detail: String
    let symbol: String
    let capture: Bool
    var allowsReplan = false
    let answer: (RunCheckpoint.Answer) -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(Palette.account5)
                    .frame(width: 44, height: 44)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).typeStyle(.title).accessibilityAddTraits(.isHeader)
                    Text(detail).typeStyle(.body).foregroundStyle(Palette.textSecondary)
                }
            }
            Divider()
            if capture {
                sections
            } else {
                ScrollView { sections }
                    .frame(maxHeight: 440)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: 10) {
                Button(GateStrings.text("action.stop"), role: .cancel) { answer(.stop) }
                    .buttonStyle(CheckpointButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if allowsReplan {
                    Button(GateStrings.text("action.replan")) { answer(.replan) }
                        .buttonStyle(CheckpointButtonStyle())
                }
                Button(GateStrings.text("action.continue")) { answer(.proceed) }
                    .buttonStyle(CheckpointButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .foregroundStyle(Palette.textPrimary)
        .frame(maxWidth: 580)
        .surface(.surface, padding: 24)
        .overlay {
            RoundedRectangle(cornerRadius: Surfaces.cornerRadius)
                .strokeBorder(Palette.raised, lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// SwiftUI draws the same control in the sheet and in the headless capture.
private struct CheckpointButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .typeStyle(.body)
            .fontWeight(.semibold)
            .foregroundStyle(prominent ? Palette.ground : Palette.textPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(prominent ? Palette.account5 : Palette.raised, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.5)
    }
}

struct CheckpointSection: View {
    let title: String
    let rows: [GateRow]
    var ordered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .typeStyle(.body).fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
            if rows.isEmpty {
                Text(GateStrings.text("section.none"))
                    .typeStyle(.body).foregroundStyle(Palette.textSecondary)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if ordered {
                        Text((index + 1).formatted() + ".")
                            .typeStyle(.detail).foregroundStyle(Palette.textSecondary)
                    }
                    Text(row.id)
                        .typeStyle(.detail).foregroundStyle(Palette.textSecondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.title).typeStyle(.body)
                        if let action = row.nextAction {
                            Text(action).typeStyle(.body).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    Spacer(minLength: 8)
                    if !row.repository.isEmpty {
                        Text(row.repository).typeStyle(.detail).foregroundStyle(Palette.textSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .surface(.raised, padding: 8)
            }
        }
    }
}

extension GateRow {
    fileprivate init(_ decision: OwedDecision) {
        self.init(id: decision.id, title: decision.title, repository: decision.repository)
    }

    static func owed(_ decisions: [OwedDecision]) -> [GateRow] { decisions.map(GateRow.init) }
}

enum GateStrings {
    static func text(_ key: String) -> String {
        Bundle.module.localizedString(forKey: key, value: nil, table: "Gate")
    }

    static func bound(_ bound: RunBound) -> String {
        switch bound {
        case .items(let count):
            String(format: text("gate.bound.items"), count.formatted())
        case .until(let date):
            String(format: text("gate.bound.until"), date.formatted(date: .abbreviated, time: .shortened))
        }
    }
}
