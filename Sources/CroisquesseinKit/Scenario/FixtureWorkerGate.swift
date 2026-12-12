import Darwin
import Foundation

/// The scenario driver joins already launched fixture processes at their FIFO barrier. A release
/// that names two workers requires both CLI processes to be live before either can continue.
enum FixtureWorkerGate {
    struct TimedOut: Error, CustomStringConvertible {
        let items: [String]
        var description: String { "fixture workers did not reach their gate: " + items.joined(separator: ", ") }
    }

    static func release(_ batches: [Scenario.UnattendedStep.WorkerBatch], in run: UnattendedRun) async throws {
        for batch in batches {
            let gates = try await ready(batch, in: run)
            for gate in gates {
                try gate.write(contentsOf: Data("\n".utf8))
                try gate.close()
            }
        }
    }

    static func ready(_ batch: Scenario.UnattendedStep.WorkerBatch, in run: UnattendedRun) async throws -> [FileHandle] {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(8)
        while clock.now < deadline {
            let sessions = await run.activeSessions
            let gates = batch.items.compactMap { id in openGate(sessions.first { $0.item == id }) }
            if gates.count == batch.items.count {
                guard let waiting = batch.waiting else { return gates }
                if await run.workerWaitReason(item: waiting) != nil { return gates }
            }
            try await clock.sleep(for: .milliseconds(5))
        }
        throw TimedOut(items: batch.items)
    }

    private static func openGate(_ session: AgentSession?) -> FileHandle? {
        guard let path = session?.worktree?.appendingPathComponent(".fixture-worker-gate").path else { return nil }
        var information = stat()
        guard lstat(path, &information) == 0, (information.st_mode & S_IFMT) == S_IFIFO else { return nil }
        let descriptor = open(path, O_WRONLY | O_NONBLOCK | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }
}
