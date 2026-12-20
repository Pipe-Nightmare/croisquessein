import CroisquesseinTestSupport
import Darwin
import Foundation
import Testing
@testable import CroisquesseinKit

/// Counts held wrappers that have ended.
private actor Ended {
    private(set) var count = 0
    func add() { count += 1 }
}

/// B-31: the wrapper that holds a fixture CLI ends on a clean stop's interrupt every time, and a
/// cancelled test releases its held workers instead of holding the run.
@Suite struct FixtureWorkerTests {
    private func start(_ script: String) throws -> RunningProcess {
        try SystemProcessRunner().start(ProcessRequest(
            executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script],
            environment: ["PATH": "/usr/bin:/bin"]))
    }

    @Test(.timeLimit(.minutes(1)))
    func aHeldWrapperEndsOnTheInterruptHoweverItFindsItsWaitLoop() async throws {
        // Interrupts spread over the wait loops' sleeps. Without the trap about one in twenty
        // carries on, at whatever point of its loop the interrupt finds it.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("b31-\(UUID().uuidString)")
        let never = folder.appendingPathComponent("never").path
        let count = 40
        let script = FixtureWorker.hold(until: "'\(never)'", every: "0.005")
        let workers = try (0..<count).map { _ in try start(script) }
        defer { workers.forEach { $0.signal(SIGKILL) } }
        let ended = Ended()
        for worker in workers { Task { _ = await worker.exit(); await ended.add() } }
        try await Task.sleep(for: .milliseconds(300))
        // The interrupts go out 0.7 ms apart from a thread of their own, so a busy test pool cannot
        // stretch the loops' lifetime, and the forks they make, past a fraction of a second.
        await withCheckedContinuation { (sent: CheckedContinuation<Void, Never>) in
            Thread.detachNewThread {
                for worker in workers {
                    worker.signal(SIGINT)
                    usleep(700)
                }
                sent.resume()
            }
        }
        // An ended wrapper is counted within milliseconds on a quiet machine; under a full parallel
        // run it can take seconds, while one that carried on never ends at all.
        let deadline = ContinuousClock.now + .seconds(30)
        while await ended.count < count, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let survivors = count - (await ended.count)
        #expect(survivors == 0, "\(survivors) of \(count) held wrappers carried on after the interrupt")
    }

    @Test(.timeLimit(.minutes(1)))
    func aCancelledRunReleasesItsHeldWorkerAndReturns() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("b31-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let release = folder.appendingPathComponent("release-worker")
        let worker = try start(FixtureWorker.hold(until: "'\(release.path)'"))
        defer { worker.signal(SIGKILL) }
        let finished = Ended()
        // The body waits on the held worker, as a start or clean stop does, and only its release
        // can end that wait.
        let test = Task {
            try await FixtureWorker.run(release: { FixtureWorker.release(release) }, finally: { await finished.add() }) {
                _ = await worker.exit()
            }
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(await finished.count == 0)
        test.cancel()
        let deadline = ContinuousClock.now + .seconds(10)
        while await finished.count == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await finished.count == 1, "the cancelled run never returned")
        #expect(await worker.exit().reason == .exited(0))
    }
}
