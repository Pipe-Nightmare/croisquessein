import CroisquesseinKit
import Foundation
import SwiftUI

/// Settings → Runs: how a session is stopped (`docs/ADAPTERS.md#clean-stop`): the grace period
/// between the interrupt and the kill, and the command that stops a session's verification. It
/// edits a `StopSettings` value and stores nothing itself; `SettingsView` binds it to the store.
public struct RunSettingsSection: View {
    @Binding private var settings: StopSettings

    public init(settings: Binding<StopSettings>) {
        _settings = settings
    }

    /// Strings in the `RunSettings` table, `Resources/RunSettings.xcstrings`.
    public enum Strings {
        public static let table = "RunSettings"
        public static let titleKey = "runSettings.title"
        public static let graceKey = "runSettings.grace"
        public static let verificationKey = "runSettings.verificationStop"
        public static let verificationPromptKey = "runSettings.verificationStop.prompt"
        public static let footerKey = "runSettings.footer"
        public static let keys = [titleKey, graceKey, verificationKey, verificationPromptKey, footerKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            (bundle ?? .module).localizedString(forKey: key, value: nil, table: table)
        }
    }

    public var body: some View {
        Section {
            TextField(
                Strings.string(Strings.graceKey), value: $settings.gracePeriod,
                format: .number.precision(.fractionLength(0...1)))
            TextField(
                Strings.string(Strings.verificationKey), text: $settings.verificationStopCommand,
                prompt: Text(Strings.string(Strings.verificationPromptKey)))
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }
}

/// Settings → Runs, what is kept when a session exits (`docs/ADAPTERS.md#capture-on-exit`, S-21):
/// the runs folder, how many of the stream's last lines to keep, and the text that marks a
/// command as a test or build. It edits a `CaptureSettings` value and stores nothing itself;
/// `SettingsView` binds it to the store.
public struct RunCaptureSettingsSection: View {
    @Binding private var settings: CaptureSettings

    public init(settings: Binding<CaptureSettings>) {
        _settings = settings
    }

    /// Strings in the `RunSettings` table, `Resources/RunSettings.xcstrings`.
    public enum Strings {
        public static let table = RunSettingsSection.Strings.table
        public static let titleKey = "runSettings.capture.title"
        public static let runsFolderKey = "runSettings.capture.runsFolder"
        public static let runsFolderPromptKey = "runSettings.capture.runsFolder.prompt"
        public static let tailKey = "runSettings.capture.tail"
        public static let testCommandsKey = "runSettings.capture.testCommands"
        public static let testCommandsPromptKey = "runSettings.capture.testCommands.prompt"
        public static let footerKey = "runSettings.capture.footer"
        public static let keys = [
            titleKey, runsFolderKey, runsFolderPromptKey, tailKey, testCommandsKey, testCommandsPromptKey, footerKey,
        ]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            RunSettingsSection.Strings.string(key, bundle: bundle)
        }
    }

    public var body: some View {
        Section {
            TextField(
                Strings.string(Strings.runsFolderKey), text: $settings.runsFolder,
                prompt: Text(Strings.string(Strings.runsFolderPromptKey)))
            TextField(Strings.string(Strings.tailKey), value: $settings.tailLines, format: .number)
            TextField(
                Strings.string(Strings.testCommandsKey), text: $settings.testCommands,
                prompt: Text(Strings.string(Strings.testCommandsPromptKey)), axis: .vertical)
                .lineLimit(1...4)
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }
}

/// Settings → Runs, how an outcome is read (`docs/ADAPTERS.md#outcomes`, S-41): the text that
/// marks each outcome in a worker's receipt, one pattern per line, and the command that prints
/// the repository's merge queue. It edits an `OutcomeSettings` value and stores nothing itself;
/// `SettingsView` binds it to the store.
public struct RunOutcomeSettingsSection: View {
    @Binding private var settings: OutcomeSettings

    public init(settings: Binding<OutcomeSettings>) {
        _settings = settings
    }

    /// Strings in the `RunSettings` table, `Resources/RunSettings.xcstrings`.
    public enum Strings {
        public static let table = RunSettingsSection.Strings.table
        public static let titleKey = "runSettings.outcomes.title"
        public static let mergeQueueKey = "runSettings.outcomes.mergeQueue"
        public static let mergeQueuePromptKey = "runSettings.outcomes.mergeQueue.prompt"
        public static let footerKey = "runSettings.outcomes.footer"

        /// The label of `outcome`'s patterns field: `runSettings.outcomes.landed`.
        public static func patternKey(_ outcome: Outcome) -> String { "runSettings.outcomes.\(outcome.rawValue)" }

        public static let keys = [titleKey] + Outcome.allCases.map(patternKey) + [mergeQueueKey, mergeQueuePromptKey, footerKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            RunSettingsSection.Strings.string(key, bundle: bundle)
        }
    }

    public var body: some View {
        Section {
            ForEach(Outcome.allCases, id: \.self) { outcome in
                TextField(
                    Strings.string(Strings.patternKey(outcome)),
                    text: $settings[dynamicMember: OutcomeSettings.keyPath(outcome)],
                    prompt: Text(OutcomeSettings.defaultPatterns(outcome)), axis: .vertical)
                    .lineLimit(1...3)
            }
            TextField(
                Strings.string(Strings.mergeQueueKey), text: $settings.mergeQueueCommand,
                prompt: Text(Strings.string(Strings.mergeQueuePromptKey)))
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }
}

/// Settings → Runs, when a stopped item resumes (`docs/ADAPTERS.md#resume-policy`, S-50): how long
/// an item nothing depends on waits for its own account, and how many hand-offs an item may take
/// before it is parked. It edits a `ResumeSettings` value and stores nothing itself;
/// `SettingsView` binds it to the store.
public struct RunResumeSettingsSection: View {
    @Binding private var settings: ResumeSettings

    public init(settings: Binding<ResumeSettings>) {
        _settings = settings
    }

    /// Strings in the `RunSettings` table, `Resources/RunSettings.xcstrings`.
    public enum Strings {
        public static let table = RunSettingsSection.Strings.table
        public static let titleKey = "runSettings.resume.title"
        public static let waitLimitKey = "runSettings.resume.waitLimit"
        public static let handoffLimitKey = "runSettings.resume.handoffLimit"
        public static let footerKey = "runSettings.resume.footer"
        public static let keys = [titleKey, waitLimitKey, handoffLimitKey, footerKey]

        /// The string for `key`, looked up in this package's bundle (or `bundle`), never the app's.
        public static func string(_ key: String, bundle: Bundle? = nil) -> String {
            RunSettingsSection.Strings.string(key, bundle: bundle)
        }
    }

    public var body: some View {
        Section {
            TextField(Strings.string(Strings.waitLimitKey), value: $settings.waitLimitMinutes, format: .number)
            TextField(Strings.string(Strings.handoffLimitKey), value: $settings.handoffLimit, format: .number)
        } header: {
            Text(Strings.string(Strings.titleKey))
        } footer: {
            Text(Strings.string(Strings.footerKey))
        }
    }
}

/// Settings → Runs: an explicit third-worker request shared across accounts (S-46).
public struct RunWorkerSettingsSection: View {
    @Binding private var settings: WorkerPoolSettings

    public init(settings: Binding<WorkerPoolSettings>) {
        _settings = settings
    }

    public var body: some View {
        Section {
            Toggle(RunSettingsSection.Strings.string("runSettings.workers.third"), isOn: $settings.allowThirdWorker)
        } header: {
            Text(RunSettingsSection.Strings.string("runSettings.workers.title"))
        } footer: {
            Text(RunSettingsSection.Strings.string("runSettings.workers.footer"))
        }
    }
}
