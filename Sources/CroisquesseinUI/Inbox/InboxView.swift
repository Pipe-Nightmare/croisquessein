import CroisquesseinKit
import SwiftUI

/// Human requests from the snapshot. A capture draws the same rows in a stack, since it has no
/// scroll position. Answers arrive in S-52.
public struct InboxView: View {
    private let model: InboxViewModel
    @Environment(\.drawsForCapture) private var drawsForCapture

    public init(snapshot: CroisquesseinSnapshot) {
        model = InboxViewModel(inbox: snapshot.inbox)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(InboxStrings.string("inbox.title"))
                    .typeStyle(.title)
                    .accessibilityAddTraits(.isHeader)
                Text(InboxStrings.count(model.entries.count))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            .padding(22)
            if drawsForCapture {
                rows
            } else {
                ScrollView { rows.textSelection(.enabled) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.ground)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.entries.isEmpty {
                Label(InboxStrings.string("inbox.empty"), systemImage: "tray")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            ForEach(model.entries) { entry in
                InboxRow(entry: entry, needsAttention: model.needsAttention(entry))
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct InboxRow: View {
    let entry: InboxItem
    let needsAttention: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Label(entry.kind.word(), systemImage: entry.kind.symbol)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(entry.kind.role)
                if needsAttention {
                    Label(InboxStrings.blocked(entry.blockedItems), systemImage: StatusRole.attention.symbol)
                        .typeStyle(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(StatusRole.attention.role)
                }
                Spacer(minLength: 0)
                if let at = entry.at {
                    Text(at.formatted(.dateTime.day().month().hour().minute()))
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.subject)
                    .typeStyle(.body)
                    .fontWeight(.semibold)
                    .accessibilityAddTraits(.isHeader)
                if let title = entry.title {
                    Text(title).typeStyle(.body)
                }
                if let repository = entry.repository {
                    Text(repository)
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            Text(entry.reason.isEmpty ? InboxStrings.string("inbox.noReason") : entry.reason)
                .typeStyle(.body)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    output.frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
                    diff.frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 8) {
                    output
                    diff
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        .accessibilityElement(children: .contain)
    }

    private var output: some View {
        evidence("inbox.output", text: entry.lastOutput, missing: "inbox.noOutput")
    }

    private var diff: some View {
        evidence("inbox.diff", text: entry.snapshotDiff, missing: "inbox.noDiff")
    }

    private func evidence(_ label: String, text: String?, missing: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(InboxStrings.string(label))
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
            Text(text ?? InboxStrings.string(missing))
                .typeStyle(.detail)
                .foregroundStyle(text == nil ? Palette.textSecondary : Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
