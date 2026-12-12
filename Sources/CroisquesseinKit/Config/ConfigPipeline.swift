import Foundation

/// Reads the commit a render records for the source.
public protocol SourceCommitReader: Sendable {
    /// The source's `HEAD` and whether it has uncommitted changes, or nil when `folder` is not in
    /// a git repository.
    func commit(of folder: URL) async -> SourceCommit?
}

/// The source commit from `git`: `rev-parse HEAD`, and "dirty" when `status --porcelain` lists
/// any change inside the source folder, untracked files included. A status that cannot be read
/// counts as dirty, so a record never claims a fixed version it cannot prove.
public struct GitSourceCommitReader: SourceCommitReader {
    public let git: Git

    public init(git: Git) {
        self.git = git
    }

    public func commit(of folder: URL) async -> SourceCommit? {
        guard let sha = try? await git.commit("HEAD", in: folder) else { return nil }
        let changes: [String]
        do {
            changes = try await git.run(["status", "--porcelain", "--untracked-files=normal", "--", "."], in: folder)
        } catch {
            return SourceCommit(sha: sha, dirty: true)
        }
        return SourceCommit(sha: sha, dirty: changes.contains { !$0.isEmpty })
    }
}

/// What one render did: the time, the source and its commit, the canary value the written files
/// now carry, and each tool's target.
public struct ConfigRender: Equatable, Sendable {
    public var renderedAt: Date
    public var source: String
    public var commit: SourceCommit?
    public var canary: CanaryValue
    /// One per tool.
    public var targets: [Provider: TargetState]
    /// Each target's full report, for a caller that lists paths.
    public var reports: [Provider: RenderReport]
}

/// Push on change (SPEC.md, "Push on change"): watch the source, wait until it settles, render
/// every target, rotate the canary for the tools whose target was written so each one's canary
/// is due before its next item, and record the source commit with the render.
///
/// The settle time restarts with every relevant change, so two edits 20 seconds apart give one
/// render a settle time after the second. A change during a render gives one more render a
/// settle time after that change. One target failing does not stop the other: the failing tool
/// is recorded unconfigured with its reason and keeps its previous canary value.
public actor ConfigPipeline {
    public nonisolated let settings: ConfigSettings
    private let home: URL
    private let store: Store
    private let clock: any CroisquesseinClock
    private let events: (any FileEvents)?
    private let commits: any SourceCommitReader
    private let didSettleRender: (@Sendable () async -> Void)?
    private let newCanary: @Sendable () -> CanaryValue
    private var watch: (any FileWatch)?
    private var lastChange: Date?
    private var timer: Task<Void, Never>?
    private var sleepingUntil: Date?
    private var rendering = false
    private var renderWaiters: [CheckedContinuation<Void, Never>] = []
    private var settledWaiters: [CheckedContinuation<Void, Never>] = []

    /// Every render this pipeline has made, oldest first.
    public private(set) var renders: [ConfigRender] = []
    /// Why the last render could not be stored, or nil when it was.
    public private(set) var lastError: String?

    /// `home` is what the targets' `~/` means; `commits` reads the source commit; `newCanary`
    /// draws each render's canary value.
    public init(
        settings: ConfigSettings, home: URL, store: Store, clock: any CroisquesseinClock, events: (any FileEvents)?,
        commits: any SourceCommitReader, didSettleRender: (@Sendable () async -> Void)? = nil,
        newCanary: @escaping @Sendable () -> CanaryValue = { CanaryValue.random() }
    ) {
        self.settings = settings
        self.home = home
        self.store = store
        self.clock = clock
        self.events = events
        self.commits = commits
        self.didSettleRender = didSettleRender
        self.newCanary = newCanary
    }

    /// How long the source must stay unchanged before a render.
    public nonisolated var settleTime: TimeInterval { max(0, settings.settleSeconds) }

    /// Starts watching the source. Does nothing when no source is set or it is already watching.
    public func start() throws {
        guard watch == nil, let events, let source = settings.source() else { return }
        let claude = settings.claudeTarget(home: home)
        let codex = settings.codexTarget(home: home)
        let watcher = SourceWatcher(
            events: events, folder: source.folder, ignoring: [claude.canaryFile, codex.rulesFile, codex.skillsFolder])
        watch = try watcher.start { [weak self] in await self?.changed() }
    }

    /// Stops watching and drops any render still waiting to settle.
    public func stop() {
        watch?.stop()
        watch = nil
        timer?.cancel()
        timer = nil
        lastChange = nil
        sleepingUntil = nil
        notifyIfSettled()
    }

    /// A relevant change to the source, now: the settle time starts again from here.
    public func changed() {
        lastChange = clock.now
        if timer == nil {
            timer = Task { await self.settle() }
        }
    }

    /// Returns once the pipeline is waiting: idle, or asleep until a settle deadline still ahead
    /// of the clock. A test or scenario moves the clock only after this, so it never races a
    /// render.
    public func settled() async {
        if isSettled { return }
        await withCheckedContinuation { settledWaiters.append($0) }
    }

    private var isSettled: Bool {
        guard !rendering else { return false }
        guard timer != nil else { return true }
        return sleepingUntil.map { $0 > clock.now } ?? false
    }

    private func notifyIfSettled() {
        guard isSettled else { return }
        let waiters = settledWaiters
        settledWaiters = []
        waiters.forEach { $0.resume() }
    }

    private func settle() async {
        while let last = lastChange {
            let deadline = last.addingTimeInterval(settleTime)
            if clock.now < deadline {
                sleepingUntil = deadline
                notifyIfSettled()
                do {
                    try await clock.sleep(until: deadline)
                } catch {
                    sleepingUntil = nil
                    return
                }
                sleepingUntil = nil
                continue
            }
            lastChange = nil
            if await render() != nil, lastError == nil, !Task.isCancelled {
                await didSettleRender?()
            }
        }
        timer = nil
        notifyIfSettled()
    }

    /// Renders every target now, rotates the canary for the tools whose target was written, and
    /// records the render. Nil when no source is set. S-15's Re-render calls this directly.
    @discardableResult
    public func render() async -> ConfigRender? {
        guard let source = settings.source() else { return nil }
        // The watcher and manual requests share the same target files and canary records.
        if rendering {
            await withCheckedContinuation { renderWaiters.append($0) }
        } else {
            rendering = true
        }
        defer {
            if renderWaiters.isEmpty {
                rendering = false
                notifyIfSettled()
            } else {
                renderWaiters.removeFirst().resume()
            }
        }
        let renderedAt = clock.now
        let commit = await commits.commit(of: source.folder)
        let canary = newCanary()
        let header = commit?.description
        let reports: [Provider: RenderReport] = [
            .claudeCode: await ClaudeRenderTarget(settings: settings, home: home)
                .render(source: source, canary: canary, commit: header),
            .codex: CodexRenderTarget(settings: settings, home: home)
                .render(source: source, canary: canary, commit: header),
        ]
        var targets: [Provider: TargetState] = [:]
        for provider in Provider.allCases {
            guard let report = reports[provider] else { continue }
            targets[provider] = TargetState(
                renderedAt: renderedAt, written: report.configured, reason: Self.reason(report), commit: commit,
                readsInPlace: provider == .claudeCode)
        }
        let result = ConfigRender(
            renderedAt: renderedAt, source: source.folder.path, commit: commit, canary: canary, targets: targets,
            reports: reports)
        do {
            for provider in Provider.allCases {
                guard let target = targets[provider] else { continue }
                try await store.recordTargetRender(target, source: source.folder.path, for: provider)
                if target.written { try await store.recordCanaryRender(canary, for: provider, at: renderedAt) }
            }
            lastError = nil
        } catch {
            lastError = String(describing: error)
        }
        renders.append(result)
        return result
    }

    /// Why a tool's target was not written: the first path refused or failed, or the import the
    /// source's `CLAUDE.md` lacks. Nil when it was written.
    static func reason(_ report: RenderReport) -> String? {
        guard !report.configured else { return nil }
        for entry in report.entries {
            switch entry.action {
            case .refused(let refusal): return "not rendered: \(entry.path.path) is \(refusal)"
            case .failed(let message): return "not rendered: \(message)"
            case .written, .linked, .unlinked: continue
            }
        }
        for note in report.notes {
            if case .importMissing(let rulesFile, let line) = note {
                return "\(rulesFile.path) does not import the canary file; add \(line)"
            }
        }
        return "not rendered"
    }
}
