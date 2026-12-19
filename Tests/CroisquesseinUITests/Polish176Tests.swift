import AppKit
import CroisquesseinKit
import CroisquesseinRemoteUI
import CroisquesseinTestSupport
import Foundation
import SwiftUI
import Testing
@testable import CroisquesseinUI
/// workspace-155's stored model and effort settings: Codex Atlas/high with its own fast model
/// Swiftlet/low; Claude Code Opus with its own fast model Sonnet, both efforts left to the CLI.
private func stored(_ fixture: String = "workspace-155") throws -> WorkerSettings {
    let state = try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/\(fixture).json")))
    return try #require(state.config.setup?.execution.worker)
}
private func snapshot(_ fixture: String) throws -> CroisquesseinSnapshot {
    try CroisquesseinSnapshot.decode(from: Data(contentsOf: Repository.fixture("state/\(fixture).json")))
}
private func localisation(_ locale: String) throws -> Bundle {
    try #require(Bundle.module.path(forResource: locale, ofType: "lproj").flatMap(Bundle.init(path:)))
}
/// A store that answers each save in turn and keeps what it was given.
@MainActor private final class Saves {
    var answers: [String?]
    private(set) var written: [WorkerSettings] = []
    init(_ answers: [String?] = []) { self.answers = answers }
    func store(_ settings: WorkerSettings) async -> String? {
        written.append(settings)
        return answers.isEmpty ? nil : answers.removeFirst()
    }
}
/// The service in process over a temporary home, WORKSPACE.md's isolated harness; every process it
/// would start is answered by a refusing fake runner. Configuration edits through a menu model.
@MainActor private struct Bench {
    let folder: URL
    let service: RunService
    let client: ServiceClient
    static func make() async -> Bench {
        let bench = Bench()
        await bench.service.start()
        return bench
    }
    private init() {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-176-\(UUID().uuidString)", isDirectory: true)
        service = RunService(
            folder: folder.appendingPathComponent("store"), clock: ManualClock(), home: folder.appendingPathComponent("home"),
            processRunner: FakeProcessRunner { _ in .exits(64) })
        client = ServiceClient(connector: InProcessServiceConnector(service: service))
    }
    func open() async -> MenuBarModel {
        let model = MenuBarModel(client: client, defaultCLISearchPath: CLISearchPath(folders: []))
        await model.reload()
        return model
    }
    func close() async {
        await service.stop()
        try? FileManager.default.removeItem(at: folder)
    }
}
/// The menu model, except that model and effort writes are counted and can be refused.
@MainActor private final class CountingEditor: RunSettingsEditor {
    let base: MenuBarModel
    var refusals: [String?] = []
    private(set) var workerWrites = 0
    private(set) var workerSettingsRefusal: String?
    init(_ base: MenuBarModel) { self.base = base }
    var workerSettings: WorkerSettings { base.workerSettings }
    func setWorkerSettings(_ settings: WorkerSettings) -> Task<Void, Never> {
        workerWrites += 1
        workerSettingsRefusal = refusals.isEmpty ? nil : refusals.removeFirst()
        guard workerSettingsRefusal == nil else { return Task {} }
        return base.setWorkerSettings(settings)
    }
    var stopSettings: StopSettings { base.stopSettings }
    var workerPoolSettings: WorkerPoolSettings { base.workerPoolSettings }
    var environmentSettings: EnvironmentSettings { base.environmentSettings }
    var captureSettings: CaptureSettings { base.captureSettings }
    var resumeSettings: ResumeSettings { base.resumeSettings }
    var runawaySettings: RunawaySettings { base.runawaySettings }
    var runawayRefusals: [RunawaySettingsRefusal] { base.runawayRefusals }
    var outcomeSettings: OutcomeSettings { base.outcomeSettings }
    var mergeQueues: MergeQueueState { base.mergeQueues }
    var mergeQueueRefusal: String? { base.mergeQueueRefusal }
    var heldSettings: HeldSettings { base.heldSettings }
    var remoteCISettings: RemoteCISettings { base.remoteCISettings }
    var improvementSettings: ImprovementSettings { base.improvementSettings }
    var checkouts: [Checkout] { base.checkouts }
    func setStopSettings(_ settings: StopSettings) -> Task<Void, Never> { base.setStopSettings(settings) }
    func setWorkerPoolSettings(_ settings: WorkerPoolSettings) -> Task<Void, Never> { base.setWorkerPoolSettings(settings) }
    func setEnvironmentSettings(_ settings: EnvironmentSettings) -> Task<Void, Never> {
        base.setEnvironmentSettings(settings)
    }
    func setCaptureSettings(_ settings: CaptureSettings) -> Task<Void, Never> { base.setCaptureSettings(settings) }
    func setResumeSettings(_ settings: ResumeSettings) -> Task<Void, Never> { base.setResumeSettings(settings) }
    func setRunawaySettings(_ settings: RunawaySettings) -> Task<Void, Never> { base.setRunawaySettings(settings) }
    func setOutcomeSettings(_ settings: OutcomeSettings) -> Task<Void, Never> { base.setOutcomeSettings(settings) }
    func setMergeQueueSettings(_ settings: MergeQueueSettings) -> Task<Void, Never> { base.setMergeQueueSettings(settings) }
    func setHeldSettings(_ settings: HeldSettings) -> Task<Void, Never> { base.setHeldSettings(settings) }
    func setRemoteCISettings(_ settings: RemoteCISettings) -> Task<Void, Never> { base.setRemoteCISettings(settings) }
    func setImprovementSettings(_ settings: ImprovementSettings) -> Task<Void, Never> {
        base.setImprovementSettings(settings)
    }
}
/// `view` in a real AppKit window of `size`, laid out until it settles, reporting to `probe`.
@MainActor private final class Shown {
    let probe = LayoutProbe()
    let shell: NSWindow
    let host: NSView
    init(_ view: some View, size: CGSize) {
        let host = NSHostingView(rootView: AnyView(view.environment(\.layoutProbe, probe)))
        shell = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                         backing: .buffered, defer: false)
        shell.isReleasedWhenClosed = false
        shell.contentView = host
        self.host = host
        for _ in 0..<6 {
            shell.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            shell.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
    func frame(_ name: String) -> CGRect? { probe.frames[name] }
    func close() { shell.close() }
}
private let sources: [WorkerEffective.Source] = [.set, .inherited, .cli, .missing]
/// S-176: Configuration's model and effort editor compares each provider's default and fast
/// settings, previews old and new effective values before a save, and stores a reviewed draft once.
@Suite @MainActor struct Polish176Tests {
    // MARK: Comparison
    @Test func eachProviderShowsDefaultAndFastWithWhereEachValueComesFrom() throws {
        let saved = try stored()
        let value = { (provider: Provider, field: WorkerField) in WorkerOverrides.effective(saved[provider], field) }
        #expect(value(.codex, .model) == WorkerEffective(value: "Atlas", source: .set))
        #expect(value(.codex, .effort) == WorkerEffective(value: "high", source: .set))
        #expect(value(.codex, .fastModel) == WorkerEffective(value: "Swiftlet", source: .set))
        #expect(value(.codex, .fastEffort) == WorkerEffective(value: "low", source: .set))
        #expect(value(.claudeCode, .effort) == WorkerEffective(value: "", source: .cli))
        #expect(value(.claudeCode, .fastEffort) == WorkerEffective(value: "", source: .cli))
        // polish-176: Claude Code has no fast model, so fast work inherits Opus and its effort;
        // Codex has no default model at all.
        let variant = try stored("polish-176")
        #expect(WorkerOverrides.effective(variant[.claudeCode], .fastModel) == WorkerEffective(value: "Opus", source: .inherited))
        #expect(WorkerOverrides.effective(variant[.claudeCode], .fastEffort) == WorkerEffective(value: "", source: .inherited))
        #expect(WorkerOverrides.effective(variant[.codex], .model) == WorkerEffective(value: "", source: .missing))
        // A fast model equal to the default is typed here but saves nothing: fast effort is the default's.
        var same = saved[.codex]
        same.policy.fast = "Atlas"
        #expect(WorkerOverrides.effective(same, .fastModel).source == .set)
        #expect(WorkerOverrides.effective(same, .fastEffort) == WorkerEffective(value: "high", source: .inherited))
        // Inherited values are marked by words, not colour: each source reads differently, and a missing value says so.
        let english = try localisation("en")
        let words = sources.map { WorkerOverrides.source(WorkerEffective(value: "x", source: $0), bundle: english) }
        #expect(words == ["Set here", "Inherited from default", "Inherited from CLI", nil])
        #expect(WorkerOverrides.display(WorkerEffective(value: "", source: .cli), .effort, bundle: english) == "Automatic")
        #expect(WorkerOverrides.display(WorkerEffective(value: "", source: .missing), .model, bundle: english) == "Not set")
        #expect(WorkerOverrides.display(WorkerEffective(value: "", source: .missing), .promotion, bundle: english) == "Off")
    }
    @Test func theComparisonFollowsTheSamePrecedenceALaunchDoes() throws {
        // With estimates where the fast model is cheaper, a bounded mechanical task runs the model
        // and effort the comparison calls fast; ordinary work runs the default row.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for fixture in ["workspace-155", "polish-176"] {
            for provider in Provider.allCases {
                var account = try stored(fixture)[provider]
                guard !account.policy.capable.isEmpty else { continue }
                account.preview = [account.policy.capable: .init(efforts: ["high", "low"], units: 10)]
                if !account.policy.fast.isEmpty, account.policy.fast != account.policy.capable {
                    account.preview[account.policy.fast] = .init(efforts: ["high", "low"], units: 4)
                }
                let fast = account.policy.resolve(
                    .init(tier: .fast, boundedMechanical: true, capabilities: account.preview), at: now)
                let normal = account.policy.resolve(.init(tier: .default, capabilities: account.preview), at: now)
                #expect(fast.model == WorkerOverrides.effective(account, .fastModel).value, "\(fixture) \(provider)")
                #expect((fast.effort ?? "") == WorkerOverrides.effective(account, .fastEffort).value, "\(fixture) \(provider)")
                #expect(normal.model == WorkerOverrides.effective(account, .model).value)
                #expect((normal.effort ?? "") == WorkerOverrides.effective(account, .effort).value)
            }
        }
    }
    // MARK: Previews
    @Test func aOneFieldEditPreviewsTheOldAndNewEffectiveValueForThatProviderOnly() throws {
        let saved = try stored()
        let draft = WorkerPolicyDraft()
        #expect(draft.changes(saved).isEmpty && draft.current(saved) == saved)
        var edited = saved
        edited[.codex].policy.fast = "Sparrow"
        draft.update(edited, saved: saved)
        #expect(draft.changes(saved) == [WorkerChange(
            provider: .codex, field: .fastModel, old: WorkerEffective(value: "Swiftlet", source: .set),
            new: WorkerEffective(value: "Sparrow", source: .set))])
        let english = try localisation("en")
        let change = try #require(draft.changes(saved).first)
        #expect(WorkerOverrides.name(change.provider, change.field, bundle: english) == "Codex · Fast model")
        #expect(WorkerOverrides.spoken(change, bundle: english) == "Codex, Fast model: Swiftlet becomes Sparrow, Set here")
        // Typing back the stored value leaves nothing to review.
        draft.update(saved, saved: saved)
        #expect(draft.edited == nil && draft.changes(saved).isEmpty)
    }
    @Test func clearingAnOverridePreviewsInheritanceWithoutAlteringTheOtherProvider() async throws {
        let saved = try stored()
        let draft = WorkerPolicyDraft()
        var edited = saved
        edited[.codex].policy.fast = ""
        draft.update(edited, saved: saved)
        // Codex's fast work now inherits Atlas and high; its stored fast effort no longer applies.
        #expect(draft.changes(saved) == [
            WorkerChange(provider: .codex, field: .fastModel, old: WorkerEffective(value: "Swiftlet", source: .set),
                         new: WorkerEffective(value: "Atlas", source: .inherited)),
            WorkerChange(provider: .codex, field: .fastEffort, old: WorkerEffective(value: "low", source: .set),
                         new: WorkerEffective(value: "high", source: .inherited)),
        ])
        #expect(draft.changes(saved).allSatisfy { $0.provider == .codex })
        let saves = Saves()
        #expect(await draft.save(saved, store: saves.store))
        let written = try #require(saves.written.first)
        #expect(written[.claudeCode] == saved[.claudeCode])
        #expect(written[.codex].policy.fast.isEmpty && written[.codex].policy.fastEffort == "low")
        #expect(written[.codex].policy.revision == saved[.codex].policy.revision + 1)
        // The read-only values name what the empty fast field inherits.
        var config = try snapshot("workspace-155").config
        config.setup?.execution.worker = written
        let english = try localisation("en")
        let fields = ConfigSetupModel(config: config).runGroups(.execution, bundle: english, locale: Locale(identifier: "en"))
            .flatMap(\.fields)
        let fast = try #require(fields.first { $0.id == "workerPolicy.codex.fast" })
        let fastEffort = try #require(fields.first { $0.id == "workerPolicy.codex.fastEffort" })
        #expect(fast.value.isEmpty && fast.prompt == "From default: Atlas")
        #expect(fastEffort.value.isEmpty && fastEffort.prompt == "From default: high")
        let claude = try #require(fields.first { $0.id == "workerPolicy.claude-code.fastEffort" })
        #expect(claude.value.isEmpty && claude.prompt == "CLI default")
    }
    @Test func storedListsEstimatesAndAllowancesAreReviewedToo() throws {
        let saved = try stored()
        var edited = saved
        edited[.claudeCode].policy.excluded = ["Haiku"]
        edited[.claudeCode].preview = ["Opus": .init(efforts: [], units: 9)]
        edited[.claudeCode].policy.allowance = .init(
            model: "Opus", start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 3600), factor: 2)
        let changes = WorkerOverrides.changes(from: saved, to: edited)
        #expect(changes.map(\.id) == ["claude-code.exclude", "claude-code.promotion", "claude-code.estimates"])
        #expect(changes.map(\.new.value).first == "Haiku" && changes.last?.new.value == "Opus 9")
        #expect(changes.allSatisfy { $0.old.source == .missing && $0.new.source == .set })
    }
    // MARK: Saving
    @Test func invalidInputKeepsTheDraftAndWritesNothing() async throws {
        let saved = try stored("polish-176")
        let draft = WorkerPolicyDraft()
        var edited = saved
        edited[.codex].policy.fast = "Sparrow"
        draft.update(edited, saved: saved)
        #expect(draft.issues(saved) == [.noDefault(.codex)])
        #expect(WorkerOverrides.message(.noDefault(.codex), bundle: try localisation("en"))
            == "Codex needs a default model before saving.")
        let saves = Saves()
        #expect(await draft.save(saved, store: saves.store) == false)
        #expect(saves.written.isEmpty && draft.current(saved) == edited)
        // A provider the draft leaves alone is never held against it.
        var other = saved
        other[.claudeCode].policy.fast = "Sonnet"
        draft.update(other, saved: saved)
        #expect(draft.issues(saved).isEmpty)
        #expect(await draft.save(saved, store: saves.store))
        #expect(saves.written.count == 1)
    }
    @Test func aRefusedSaveKeepsTheDraftAndARetryStoresIt() async throws {
        let saved = try stored()
        let draft = WorkerPolicyDraft()
        var edited = saved
        edited[.codex].policy.fast = "Sparrow"
        draft.update(edited, saved: saved)
        let saves = Saves(["the store is read-only"])
        #expect(await draft.save(saved, store: saves.store) == false)
        #expect(draft.refusal == "the store is read-only" && draft.current(saved) == edited)
        #expect(draft.changes(saved).count == 1 && !draft.saving)
        #expect(WorkerOverrides.refused("the store is read-only", bundle: try localisation("en"))
            == "Not saved: the store is read-only. Your changes are kept.")
        #expect(await draft.save(saved, store: saves.store))
        #expect(draft.edited == nil && draft.refusal == nil && saves.written.count == 2)
        // Nothing left to save: no further write.
        #expect(await draft.save(saved, store: saves.store) == false && saves.written.count == 2)
    }
    @Test func cancelDiscardsTheDraftWithoutWriting() async throws {
        let bench = await Bench.make()
        defer { Task { await bench.close() } }
        let editor = CountingEditor(await bench.open())
        let draft = WorkerPolicyDraft()
        var edited = editor.workerSettings
        edited[.codex].policy.fast = "Sparrow"
        draft.update(edited, saved: editor.workerSettings)
        draft.cancel()
        #expect(draft.edited == nil && draft.changes(editor.workerSettings).isEmpty)
        #expect(await draft.save(editor.workerSettings, store: RunSectionEditor.storeWorkers(editor)) == false)
        #expect(editor.workerWrites == 0)
        let reopened = await bench.open()
        #expect(reopened.workerSettings[.codex].policy.fast.isEmpty)
    }
    @Test func aSuccessfulSaveWritesOnceAndTheSummaryReadsTheStoredValue() async throws {
        let bench = await Bench.make()
        defer { Task { await bench.close() } }
        let model = await bench.open()
        _ = await model.setWorkerSettings(try stored()).value
        let editor = CountingEditor(model)
        let saved = editor.workerSettings
        let draft = WorkerPolicyDraft()
        var edited = saved
        edited[.codex].policy.fast = "Sparrow"
        draft.update(edited, saved: saved)
        // A refusal through the editor keeps the draft; the retry stores it once.
        editor.refusals = ["busy"]
        let store = RunSectionEditor.storeWorkers(editor)
        #expect(await draft.save(saved, store: store) == false && draft.refusal == "busy")
        #expect(await draft.save(editor.workerSettings, store: store))
        #expect(editor.workerWrites == 2 && draft.edited == nil)
        // The comparison now reads the stored settings: Sparrow, no longer edited.
        let now = editor.workerSettings
        #expect(WorkerOverrides.effective(now[.codex], .fastModel) == WorkerEffective(value: "Sparrow", source: .set))
        #expect(WorkerOverrides.changes(from: now, to: draft.current(now)).isEmpty)
        #expect(now[.codex].policy.revision == saved[.codex].policy.revision + 1)
        #expect(now[.claudeCode] == saved[.claudeCode])
        let reopened = await bench.open()
        #expect(reopened.workerSettings == now)
        // The menu model itself never reports a refusal.
        #expect(model.workerSettingsRefusal == nil)
    }
    // MARK: Views
    @Test func theLiveSectionShowsTheComparisonAndTheReviewOnlyWhileADraftIsOpen() async throws {
        let bench = await Bench.make()
        defer { Task { await bench.close() } }
        let model = await bench.open()
        _ = await model.setWorkerSettings(try stored()).value
        let form = Form { RunSectionEditor(section: .workerPolicy, editor: model) }.formStyle(.columns)
        let shown = Shown(form.frame(width: 900, height: 1400), size: CGSize(width: 900, height: 1400))
        defer { shown.close() }
        #expect(shown.frame("workers.compare") != nil && shown.frame("workers.review") == nil)
        for provider in Provider.allCases {
            for field in WorkerField.effective {
                #expect(shown.frame("workers.cell.\(provider.rawValue).\(field.rawValue)") != nil)
            }
        }
    }
    @Test(arguments: requiredLocales)
    func theComparisonAndReviewFitANarrowColumnInEveryLocale(_ language: String) throws {
        let bundle = try localisation(language)
        let saved = try stored()
        var edited = saved
        edited[.codex].policy.fast = "Sparrow"
        edited[.claudeCode].policy.fast = ""
        let changes = WorkerOverrides.changes(from: saved, to: edited)
        let width: CGFloat = 520
        let view = VStack(alignment: .leading, spacing: 12) {
            WorkerComparison(saved: saved, current: edited, bundle: bundle)
            WorkerReview(changes: changes, issues: [.noDefault(.codex)], refusal: "busy", saving: false, bundle: bundle,
                         cancel: {}, save: {})
        }
        .padding(16)
        .frame(width: width, alignment: .topLeading)
        let shown = Shown(view, size: CGSize(width: width, height: 900))
        defer { shown.close() }
        let compare = try #require(shown.frame("workers.compare"))
        let review = try #require(shown.frame("workers.review"))
        #expect(compare.maxX <= width - 16 + 0.5 && review.maxX <= width - 16 + 0.5, "\(compare) \(review)")
        // Columns stay aligned: each provider's default and fast cells share their column's left edge,
        // and the model column ends before the effort column starts.
        for provider in Provider.allCases {
            let cells = WorkerField.effective.map { shown.frame("workers.cell.\(provider.rawValue).\($0.rawValue)") }
            let model = try #require(cells[0]), effort = try #require(cells[1])
            let fastModel = try #require(cells[2]), fastEffort = try #require(cells[3])
            #expect(model.minX == fastModel.minX && effort.minX == fastEffort.minX)
            #expect(model.maxX <= effort.minX && fastModel.maxX <= fastEffort.minX)
            #expect(fastModel.minY >= model.maxY)
        }
    }
    @Test func theCaptureDrawsTheReviewOverTheFixtureAndTheIssueOverItsVariant() throws {
        var images = Set<Data>()
        for fixture in ["workspace-155", "polish-176"] {
            for appearance in [CaptureAppearance.light, .dark] {
                let image = try #require(Capture.render(view: "polish-176", snapshot: try snapshot(fixture),
                                                        appearance: appearance, size: CGSize(width: 900, height: 900)))
                images.insert(Data(image.pixels))
            }
        }
        #expect(images.count == 4)
        let entry = try #require(ViewCatalog.entry(named: "polish-176"))
        let shown = Shown(entry.makeView(try snapshot("workspace-155")), size: CGSize(width: 900, height: 900))
        defer { shown.close() }
        #expect(shown.frame("workers.review") != nil && shown.frame("workers.compare") != nil)
    }
    // MARK: Strings
    @Test(arguments: requiredLocales)
    func everyLabelAndCountIsTranslated(_ language: String) throws {
        let bundle = try localisation(language)
        let locale = Locale(identifier: language)
        for key in WorkerOverrides.keys + ["setup.workers.changes"] {
            #expect(WorkerOverrides.text(key, bundle: bundle) != key, "\(language) \(key)")
        }
        let counts = [0, 1, 3].map { WorkerOverrides.count($0, bundle: bundle, locale: locale) }
        #expect(Set(counts).count == 3, "\(counts)")
        #expect(!counts[0].contains("0") && counts[1].contains("1") && counts[2].contains("3"))
        let change = WorkerChange(provider: .claudeCode, field: .fastModel, old: WorkerEffective(value: "Sonnet", source: .set),
                                  new: WorkerEffective(value: "Opus", source: .inherited))
        let spoken = WorkerOverrides.spoken(change, bundle: bundle)
        let cell = WorkerOverrides.spoken(.codex, tier: "T", column: "C", value: "Atlas", source: "S", edited: true,
                                          bundle: bundle)
        for text in [spoken, cell, WorkerOverrides.message(.noDefault(.codex), bundle: bundle),
                     WorkerOverrides.refused("busy", bundle: bundle), WorkerOverrides.revision(2, bundle: bundle, locale: locale)] {
            #expect(!text.contains("%"), "\(language) \(text)")
        }
        #expect(spoken.contains("Claude Code") && spoken.contains("Sonnet") && spoken.contains("Opus"))
        #expect(spoken.contains(WorkerOverrides.text("setup.workers.source.inherited", bundle: bundle)))
        #expect(cell.contains("Codex") && cell.contains("Atlas") && cell.contains(WorkerOverrides.text("setup.workers.edited", bundle: bundle)))
    }
}
