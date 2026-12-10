import CroisquesseinKit
import SwiftUI

/// Every palette role, status and type style on one page: `capture --view specimen`.
///
/// Swatches carry their role name and the hex they resolve to in the capture's appearance, and
/// each text role shows its WCAG contrast against the ground it sits on, computed from those
/// same values. Laid out in plain stacks, so `ImageRenderer` draws all of it.
public struct Specimen: View {
    /// Each swatch's width: room for the longest role name in the detail style.
    static let swatchWidth: CGFloat = 128

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 4) {
                Text(DesignStrings.string("specimen.title"))
                    .typeStyle(.title)
                    .foregroundStyle(Palette.textPrimary)
                Text(DesignStrings.string("specimen.subtitle"))
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
            }
            HStack(alignment: .top, spacing: Surfaces.gap) {
                SpecimenSection(key: "specimen.accounts", fills: false) { Swatches(roles: Palette.accounts) }
                SpecimenSection(key: "specimen.tiers", fills: false) { Swatches(roles: Palette.tiers) }
            }
            SpecimenSection(key: "specimen.status") {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(StatusRole.allCases) { StatusChip(status: $0) }
                }
            }
            HStack(alignment: .top, spacing: Surfaces.gap) {
                SurfaceLevels()
                SpecimenSection(key: "specimen.type") { TypeSamples() }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.ground)
    }
}

/// A titled card on the first surface level.
private struct SpecimenSection<Content: View>: View {
    let key: String
    /// Whether the card widens to fill its row, or keeps to its content.
    var fills = true
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(DesignStrings.string(key))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
            content
        }
        .frame(maxWidth: fills ? .infinity : nil, alignment: .leading)
        .surface(.surface)
    }
}

/// One role's name and the hex it resolves to here.
private struct RoleCaption: View {
    let role: PaletteRole
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: role.name)
                .typeStyle(.detail)
                .foregroundStyle(Palette.textPrimary)
            Text(verbatim: role.value(in: scheme).description)
                .typeStyle(.detail)
                .foregroundStyle(Palette.textSecondary)
        }
        .lineLimit(1)
    }
}

private struct Swatches: View {
    let roles: [PaletteRole]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(roles) { role in
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(role)
                        .frame(height: 72)
                    RoleCaption(role: role)
                }
                .frame(width: Specimen.swatchWidth)
            }
        }
    }
}

/// A status as views show it: symbol and word, its colour, and its role.
private struct StatusChip: View {
    let status: StatusRole

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: status.symbol)
                    .font(.system(size: TypeScale.body + 3, weight: .semibold))
                    .foregroundStyle(status.role)
                    .frame(width: 20, height: 20)
                Text(status.word)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
            }
            .frame(height: 20)
            Capsule()
                .fill(status.role)
                .frame(height: 6)
            RoleCaption(role: status.role)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The ground and both surface levels, nested as views use them, each with the contrast of
/// every text role drawn on it.
private struct SurfaceLevels: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(DesignStrings.string("specimen.surfaces"))
                .typeStyle(.title)
                .foregroundStyle(Palette.textPrimary)
            HStack(alignment: .top, spacing: 16) {
                LevelLabels(level: .ground)
                HStack(alignment: .top, spacing: 16) {
                    LevelLabels(level: .surface)
                    LevelLabels(level: .raised)
                        .surface(.raised, padding: 14)
                }
                .surface(.surface, padding: 16)
            }
        }
        .padding(.top, Surfaces.padding)
    }
}

private struct LevelLabels: View {
    let level: SurfaceLevel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoleCaption(role: level.role)
            ForEach(Palette.text) { text in
                let ratio = text.value(in: scheme).contrast(with: level.role.value(in: scheme))
                Text(verbatim: "\(text.name) \(String(format: "%.2f", ratio)):1")
                    .typeStyle(.detail)
                    .foregroundStyle(text)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

private struct TypeSamples: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(TypeStyle.allCases) { style in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(verbatim: "\(style.rawValue) · \(Int(style.size)) pt")
                        .typeStyle(.detail)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(width: 110, alignment: .leading)
                    Text(sample(style))
                        .typeStyle(style)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func sample(_ style: TypeStyle) -> String {
        switch style {
        case .numeral: "1:42:07  87%"
        case .title: DesignStrings.string("specimen.sampleTitle")
        case .body: DesignStrings.string("specimen.sampleBody")
        case .detail: "S-04  feat/s-04-palette-type-surfaces  4a3d45d"
        }
    }
}
