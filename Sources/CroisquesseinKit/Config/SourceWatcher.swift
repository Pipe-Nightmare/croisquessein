import CoreServices
import Darwin
import Foundation

/// Where file-change reports come from (SPEC.md, "Push on change", step 1). The app uses
/// `FSEventsFileEvents`; tests use `FakeFileEvents`, which reports only what the test emits, so
/// no test waits on the file system's own latency.
public protocol FileEvents: Sendable {
    /// Starts reporting changes under `folder`: each batch of changed paths is handed to
    /// `onChange`, one batch at a time, in order. Reporting stops when the returned watch stops.
    func watch(_ folder: URL, onChange: @escaping @Sendable ([String]) async -> Void) throws -> any FileWatch
}

/// One running watch. `stop()` ends it; a stopped watch reports nothing more.
public protocol FileWatch: Sendable {
    func stop()
}

public enum FileEventsError: Error, Equatable, CustomStringConvertible {
    case cannotWatch(String)

    public var description: String {
        switch self {
        case .cannotWatch(let path): "cannot watch \(path) for changes"
        }
    }
}

/// The real file events: an FSEvents stream over the folder, reporting each changed file.
public struct FSEventsFileEvents: FileEvents {
    /// How long FSEvents gathers changes before it reports them. The settle time does the real
    /// waiting; this only batches a burst of writes.
    public let latency: TimeInterval

    public init(latency: TimeInterval = 0.5) {
        self.latency = latency
    }

    public func watch(_ folder: URL, onChange: @escaping @Sendable ([String]) async -> Void) throws -> any FileWatch {
        let watch = FSEventsWatch(onChange: onChange)
        try watch.start(folder: folder, latency: latency)
        return watch
    }
}

/// An FSEvents stream and the task that hands its batches on in order.
private final class FSEventsWatch: FileWatch, @unchecked Sendable {
    private let lock = NSLock()
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "croisquessein.source-watcher")
    private let batches: AsyncStream<[String]>
    private let continuation: AsyncStream<[String]>.Continuation
    private let consumer: Task<Void, Never>

    init(onChange: @escaping @Sendable ([String]) async -> Void) {
        let (batches, continuation) = AsyncStream<[String]>.makeStream()
        self.batches = batches
        self.continuation = continuation
        consumer = Task {
            for await batch in batches { await onChange(batch) }
        }
    }

    func start(folder: URL, latency: TimeInterval) throws {
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
            copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info else { return }
            let watch = Unmanaged<FSEventsWatch>.fromOpaque(info).takeUnretainedValue()
            let changed = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            if !changed.isEmpty { watch.continuation.yield(changed) }
        }
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault, callback, &context, [folder.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags)
        else { throw FileEventsError.cannotWatch(folder.path) }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            throw FileEventsError.cannotWatch(folder.path)
        }
        lock.withLock { stream = created }
    }

    func stop() {
        let running: FSEventStreamRef? = lock.withLock {
            defer { stream = nil }
            return stream
        }
        if let running {
            FSEventStreamStop(running)
            FSEventStreamInvalidate(running)
            FSEventStreamRelease(running)
        }
        continuation.finish()
        consumer.cancel()
    }

    deinit {
        stop()
    }
}

/// Watches the config source and reports a change only when a file a render reads changed: the
/// shared rules file, Codex's override, Claude Code's `CLAUDE.md` and the files it imports, the
/// skills folder, and git's `HEAD` and refs, since a render records the source commit (B-09).
/// Anything else in the source is not read by a render. In `~/.claude` that is the session
/// transcripts, history, memory notes and snapshots that change every few seconds while any
/// session runs; counting them restarted the settle time on each write, so no render happened
/// until a quiet minute. Finder's `.DS_Store` and the files Croisquessein itself writes, should a
/// target sit inside the source, never count.
public struct SourceWatcher: Sendable {
    public let events: any FileEvents
    public let source: ConfigSource
    /// What an import's `~/` means: the home Claude Code reads its rules from.
    public let home: URL
    /// Real paths of the files and folders the render writes; a change there is Croisquessein's own.
    public let ignoring: [String]
    public var folder: URL { source.folder }
    public init(events: any FileEvents, source: ConfigSource, home: URL, ignoring: [URL] = []) {
        self.events = events
        self.source = source
        self.home = home
        self.ignoring = ignoring.map { FilePaths.real($0.path) }
    }
    /// Starts watching; `onChange` runs once per batch holding at least one relevant path. The
    /// imported files are read again for each batch, so a new import counts from the next one.
    public func start(_ onChange: @escaping @Sendable () async -> Void) throws -> any FileWatch {
        let watcher = self
        return try events.watch(folder) { paths in
            let read = watcher.readFiles()
            if paths.contains(where: { watcher.isRelevant($0, reading: read) }) { await onChange() }
        }
    }
    /// True when a change to `path` should re-render.
    public func isRelevant(_ path: String) -> Bool {
        isRelevant(path, reading: readFiles())
    }
    private func isRelevant(_ path: String, reading read: Set<String>) -> Bool {
        let root = FilePaths.real(folder.path)
        let real = FilePaths.real(path)
        guard real == root || real.hasPrefix(root + "/") else { return false }
        if ignoring.contains(where: { real == $0 || real.hasPrefix($0 + "/") }) { return false }
        if real == root { return true }
        let relative = String(real.dropFirst(root.count + 1))
        if relative.split(separator: "/").last == ".DS_Store" { return false }
        if relative == ".git" || relative.hasPrefix(".git/") {
            return relative == ".git/HEAD" || relative == ".git/packed-refs" || relative.hasPrefix(".git/refs/")
        }
        let skills = FilePaths.real(source.skillsURL.path)
        if real == skills || real.hasPrefix(skills + "/") { return true }
        return read.contains(real)
    }
    /// Real paths of every rules file a render reads: the shared rules, Codex's override, Claude
    /// Code's `CLAUDE.md` and what it imports, followed as deep as `RulesDigest` follows them. A
    /// missing import counts by its path, so creating it renders.
    func readFiles() -> Set<String> {
        var files: Set<String> = [
            FilePaths.real(folder.appendingPathComponent(source.sharedRulesFile).path),
            FilePaths.real(source.claudeRulesURL.path),
        ]
        if let override = source.codexOverrideFile {
            files.insert(FilePaths.real(folder.appendingPathComponent(override).path))
        }
        guard let rules = try? source.claudeRules() else { return files }
        var level: [(text: String, file: URL)] = [(rules, source.claudeRulesURL)]
        for _ in 0..<RulesDigest.importDepth where !level.isEmpty {
            var next: [(text: String, file: URL)] = []
            for (text, file) in level {
                for path in ClaudeImports.paths(in: text) {
                    let url = ClaudeImports.resolve(path, folder: file.deletingLastPathComponent(), home: home)
                    guard files.insert(FilePaths.real(url.path)).inserted,
                          let data = FileManager.default.contents(atPath: url.path)
                    else { continue }
                    next.append((String(decoding: data, as: UTF8.self), url))
                }
            }
            level = next
        }
        return files
    }
}
/// Real paths for comparing what FSEvents reports with what settings name.
enum FilePaths {
    /// `path` with links resolved by `realpath(3)` in its nearest existing folder, so a deleted
    /// file still gets its real location. Foundation's own resolution strips `/private`, which
    /// FSEvents keeps, so it is not used here.
    static func real(_ path: String) -> String {
        var missing: [String] = []
        var current = (path as NSString).standardizingPath
        while !current.isEmpty {
            if let resolved = realpath(current, nil) {
                defer { free(resolved) }
                return ([String(cString: resolved)] + missing.reversed()).joined(separator: "/")
                    .replacingOccurrences(of: "//", with: "/")
            }
            if current == "/" { break }
            missing.append((current as NSString).lastPathComponent)
            current = (current as NSString).deletingLastPathComponent
        }
        return path
    }
}
