import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Improvements: friction detection, recurrence and the worker receipt format. The section edits an
/// `ImprovementSettings` value; `SettingsView` binds it to the store.
public struct ImprovementSettingsSection: View {
    @Binding private var settings: ImprovementSettings
    @Environment(\.drawsForCapture) private var drawsForCapture

    public init(settings: Binding<ImprovementSettings>) {
        _settings = settings
    }

    /// Strings in the `ImprovementSettings` table, `Resources/ImprovementSettings.xcstrings`.
    public enum Strings {
        public static let table = "ImprovementSettings"
        public static let titleKey = "improvementSettings.title"
        public static let factorKey = "improvementSettings.factor"
        public static let footerKey = "improvementSettings.footer"
        public static let sightingsKey = "improvementSettings.sightings"
        public static let windowKey = "improvementSettings.windowDays"
        public static let consecutiveKey = "improvementSettings.consecutiveItems"
        public static let pushPatternsKey = "improvementSettings.pushPatterns"
        public static let instructionFilesKey = "improvementSettings.instructionFiles"
        public static let filingCommandKey = "improvementSettings.filingCommand"
        public static let turnsPerMilestoneKey = "improvementSettings.turnsPerMilestone"
        public static let muteDaysKey = "improvementSettings.muteDays"
        public static let effectItemsKey = "improvementSettings.effectItems"
        public static let effectMarginKey = "improvementSettings.effectMargin"
        public static let instructionKey = "improvementSettings.instruction"
        public static let limitKey = "improvementSettings.noteLimit"
        public static let headingKey = "improvementSettings.heading"
        public static let categoryKey = "improvementSettings.category"
        public static let observationKey = "improvementSettings.observation"
        public static let evidenceKey = "improvementSettings.evidence"
        public static let proposalKey = "improvementSettings.proposal"
        public static let targetKey = "improvementSettings.target"
        public static let placeholderHelpKey = "improvementSettings.placeholderHelp"
        public static let keys = [
            titleKey, factorKey, footerKey, sightingsKey, windowKey, consecutiveKey, filingCommandKey, muteDaysKey,
            turnsPerMilestoneKey,
            instructionKey, limitKey, pushPatternsKey, instructionFilesKey, headingKey, categoryKey, observationKey,
            evidenceKey, proposalKey, targetKey, placeholderHelpKey, effectItemsKey, effectMarginKey,
        ]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }
    }

    /// The factor as the stepper shows it, such as `2×` or `2.5×`.
    static func factorText(_ factor: Double) -> String {
        factor.formatted(.number.precision(.fractionLength(0...1))) + "×"
    }

    @ViewBuilder private var recurrenceControls: some View {
        Stepper(value: $settings.noteSightings, in: 1...Int.max) {
            LabeledContent(Strings.string(Strings.sightingsKey), value: settings.noteSightings.formatted())
        }
        Stepper(value: $settings.sightingWindowDays, in: 1...Int.max) {
            LabeledContent(Strings.string(Strings.windowKey), value: settings.sightingWindowDays.formatted())
        }
        Stepper(value: $settings.consecutiveFlagItems, in: 1...Int.max) {
            LabeledContent(Strings.string(Strings.consecutiveKey), value: settings.consecutiveFlagItems.formatted())
        }
    }

    public var body: some View {
        if drawsForCapture {
            VStack(alignment: .leading, spacing: 14) {
                Text(Strings.string(Strings.titleKey)).typeStyle(.body).fontWeight(.semibold)
                refusedPushControls
            }
            .padding(16)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Surfaces.raisedCornerRadius))
        } else {
            settingsSection
        }
    }

    private var settingsSection: some View {
        Section {
            Stepper(value: $settings.flagFactor, in: ImprovementSettings.flagFactorRange, step: 0.5) {
                LabeledContent(Strings.string(Strings.factorKey), value: Self.factorText(settings.flagFactor))
            }
            Text(Strings.string(Strings.footerKey))
                .font(.caption)
                .foregroundStyle(.secondary)
            recurrenceControls
            TextField(Strings.string(Strings.filingCommandKey), text: $settings.filingCommand)
            Stepper(value: $settings.turnsPerMilestone, in: ImprovementSettings.milestoneTurnRange) {
                LabeledContent(Strings.string(Strings.turnsPerMilestoneKey), value: settings.turnsPerMilestone.formatted())
            }
            Stepper(value: $settings.muteDays, in: 1...Int.max) {
                LabeledContent(Strings.string(Strings.muteDaysKey), value: settings.muteDays.formatted())
            }
            effectControls
            VStack(alignment: .leading, spacing: 6) {
                Text(Strings.string(Strings.instructionKey))
                    .accessibilityHidden(true)
                TextField(
                    Strings.string(Strings.instructionKey), text: $settings.receiptNotes.instruction, axis: .vertical
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .lineLimit(3...7)
                Text(Strings.string(Strings.placeholderHelpKey))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Stepper(value: $settings.receiptNotes.limit, in: 0...Int.max) {
                LabeledContent(
                    Strings.string(Strings.limitKey), value: settings.receiptNotes.limit.formatted())
            }
            TextField(Strings.string(Strings.headingKey), text: $settings.receiptNotes.heading)
            TextField(Strings.string(Strings.categoryKey), text: $settings.receiptNotes.category)
            TextField(Strings.string(Strings.observationKey), text: $settings.receiptNotes.observation)
            TextField(Strings.string(Strings.evidenceKey), text: $settings.receiptNotes.evidence)
            TextField(Strings.string(Strings.proposalKey), text: $settings.receiptNotes.proposal)
            TextField(Strings.string(Strings.targetKey), text: $settings.receiptNotes.target)
            refusedPushControls
        } header: {
            Text(Strings.string(Strings.titleKey))
        }
    }

    @ViewBuilder private var effectControls: some View {
        Stepper(value: $settings.effectItems, in: 1...Int.max) {
            LabeledContent(Strings.string(Strings.effectItemsKey), value: settings.effectItems.formatted())
        }
        Stepper(value: $settings.effectMarginPercent, in: 0...100) {
            LabeledContent(
                Strings.string(Strings.effectMarginKey),
                value: (Double(settings.effectMarginPercent) / 100).formatted(.percent))
        }
    }

    private var refusedPushControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            multilineField(Strings.pushPatternsKey, text: $settings.refusedPush.patterns)
            multilineField(Strings.instructionFilesKey, text: $settings.refusedPush.instructionFiles)
        }
    }

    private func multilineField(_ key: String, text: Binding<String>) -> some View {
        let label = Strings.string(key)
        return VStack(alignment: .leading, spacing: 6) {
            Text(label).accessibilityHidden(true)
            if drawsForCapture {
                Text(verbatim: text.wrappedValue)
                    .font(.body.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 6))
            } else {
                TextField(label, text: text, axis: .vertical)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .lineLimit(3...7)
            }
        }
    }

    static var refusedPushCapture: some View {
        Self(settings: .constant(ImprovementSettings()))
            .foregroundStyle(Palette.textPrimary)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.ground)
    }
}
