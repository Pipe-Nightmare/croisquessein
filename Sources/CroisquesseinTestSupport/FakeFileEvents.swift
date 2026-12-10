import CroisquesseinKit
import Foundation

/// File events a test emits by hand, in place of FSEvents. `emit` hands the paths to every
/// running watch and returns once each has handled them, so a test knows the change was seen
/// before it moves the clock.
public final class FakeFileEvents: FileEvents, @unchecked Sendable {
    private struct Watcher {
        let id: UUID
        let folder: URL
        let onChange: @Sendable ([String]) async -> Void
    }

    private let lock = NSLock()
    private var watchers: [Watcher] = []
    private var started: [URL] = []

    public init() {}

    /// Every folder a watch was started on, in order.
    public var watchedFolders: [URL] { lock.withLock { started } }

    /// How many watches are running.
    public var activeWatches: Int { lock.withLock { watchers.count } }

    public func watch(_ folder: URL, onChange: @escaping @Sendable ([String]) async -> Void) throws -> any FileWatch {
        let id = UUID()
        lock.withLock {
            watchers.append(Watcher(id: id, folder: folder, onChange: onChange))
            started.append(folder)
        }
        return Watch { [weak self] in
            guard let self else { return }
            lock.withLock { watchers.removeAll { $0.id == id } }
        }
    }

    /// Reports `paths` as changed to every running watch, in the order they started.
    public func emit(_ paths: [String]) async {
        let current = lock.withLock { watchers }
        for watcher in current { await watcher.onChange(paths) }
    }

    /// Reports `file`, relative to `folder`, as changed.
    public func emit(_ file: String, in folder: URL) async {
        await emit([folder.appendingPathComponent(file).path])
    }

    private struct Watch: FileWatch {
        let onStop: @Sendable () -> Void
        func stop() { onStop() }
    }
}
