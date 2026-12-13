import Foundation

/// Release a batch only after all its CLI processes have started. A release file stays in the
/// scratch worktree until the fixture consumes it, even when the CLI has yet to enter its gate.
enum FixtureWorkerGate {
    private struct Release {
        let session: AgentSession
        let file: URL
    }

    struct TimedOut: Error, CustomStringConvertible {
        let items: [String]
        var description: String { "fixture workers were not admitted: " + items.joined(separator: ", ") }
    }

    struct Unconsumed: Error, CustomStringConvertible {
        let item: String
        var description: String { "fixture worker exited without consuming its release: " + item }
    }

    static func release(_ batches: [Scenario.UnattendedStep.WorkerBatch], in run: UnattendedRun) async throws {
        var released: [Release] = []
        for batch in batches {
            let releases = try await admitted(batch, in: run)
            for release in releases {
                try Data().write(to: release.file, options: .withoutOverwriting)
            }
            if batch.waiting != nil {
                // The blocked worker cannot be admitted until these processes finish. Its
                // admission deadline must not run while the blocking CLIs are still exiting.
                try await verifyConsumption(releases)
            } else {
                released += releases
            }
        }
        try await verifyConsumption(released)
    }

    private static func admitted(
        _ batch: Scenario.UnattendedStep.WorkerBatch, in run: UnattendedRun
    ) async throws -> [Release] {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(8)
        while clock.now < deadline, await run.stop == nil {
            let sessions = await run.activeSessions
            let releases = batch.items.compactMap { id -> Release? in
                guard let session = sessions.first(where: { $0.item == id }), let worktree = session.worktree
                else { return nil }
                return Release(session: session, file: worktree.appendingPathComponent(".fixture-worker-release"))
            }
            if releases.count == batch.items.count {
                guard let waiting = batch.waiting else { return releases }
                if await run.workerWaitReason(item: waiting) != nil { return releases }
            }
            try await clock.sleep(for: .milliseconds(5))
        }
        throw TimedOut(items: batch.items)
    }

    private static func verifyConsumption(_ releases: [Release]) async throws {
        for release in releases {
            _ = await release.session.exited()
            guard !FileManager.default.fileExists(atPath: release.file.path) else {
                throw Unconsumed(item: release.session.item)
            }
        }
    }
}
