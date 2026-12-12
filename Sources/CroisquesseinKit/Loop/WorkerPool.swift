import Foundation

/// One concurrency setting for the run, shared by every account.
public struct WorkerPoolSettings: Codable, Equatable, Sendable {
    public var allowThirdWorker: Bool

    public init(allowThirdWorker: Bool = false) {
        self.allowThirdWorker = allowThirdWorker
    }

    var limit: Int { allowThirdWorker ? 3 : 2 }
}

extension Store {
    public func workerPoolSettings() throws -> WorkerPoolSettings {
        WorkerPoolSettings(allowThirdWorker: try setting("runs.allowThirdWorker") == "true")
    }

    public func setWorkerPoolSettings(_ settings: WorkerPoolSettings) throws {
        try setSetting(settings.allowThirdWorker ? "true" : "false", for: "runs.allowThirdWorker")
        for observer in workerPoolObservers.values { observer.yield(settings) }
    }

    /// Includes the current settings, so a request made just before subscribing also wakes the run.
    func workerPoolChanges() throws -> AsyncStream<WorkerPoolSettings> {
        let current = try workerPoolSettings()
        let id = UUID()
        let (changes, observer) = AsyncStream.makeStream(of: WorkerPoolSettings.self, bufferingPolicy: .bufferingNewest(1))
        workerPoolObservers[id] = observer
        observer.onTermination = { _ in Task { await self.removeWorkerPoolObserver(id) } }
        observer.yield(current)
        return changes
    }

    private func removeWorkerPoolObserver(_ id: UUID) {
        workerPoolObservers[id] = nil
    }
}

/// In-flight claims and completed workers, owned by the run actor. A worker keeps its slot and
/// claims until its outcome has been read by the run, even if its CLI has already exited.
struct WorkerPool {
    struct Active {
        let dispatch: Dispatched
        let number: Int
    }

    struct Completion {
        let worker: Active
        let result: Result<WorkedItem, any Error>
    }

    private(set) var active: [Active] = []
    private var completed: [Completion] = []

    var isEmpty: Bool { active.isEmpty }
    var count: Int { active.count }

    func contains(_ id: String) -> Bool {
        active.contains { $0.dispatch.item.id == id }
    }

    func waitReason(for row: QueueItem, settings: WorkerPoolSettings) -> String? {
        for worker in active {
            let item = worker.dispatch.item
            if let reason = CollisionTest.reason(row, against: item) {
                return "waiting on \(item.id): \(reason)"
            }
        }
        guard count >= settings.limit else { return nil }
        let names = active.map { $0.dispatch.item.id }.joined(separator: ", ")
        return "waiting on \(names): the \(settings.limit)-worker limit is full"
    }

    mutating func start(_ worker: Active) { active.append(worker) }

    mutating func complete(_ worker: Active, result: Result<WorkedItem, any Error>) {
        completed.append(Completion(worker: worker, result: result))
    }

    mutating func popCompletion() -> Completion? {
        guard !completed.isEmpty else { return nil }
        let completion = completed.removeFirst()
        active.removeAll { $0.number == completion.worker.number }
        return completion
    }
}
