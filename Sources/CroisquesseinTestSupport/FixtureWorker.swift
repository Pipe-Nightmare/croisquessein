import Foundation

/// A fixture CLI wrapper held until its test releases it, and the cleanup that ends one however its
/// test ends (B-30, B-31).
public enum FixtureWorker {
    /// Ends the wrapper on a clean stop's interrupt however it finds the wait loop. Without it,
    /// `/bin/sh` carries on when its `sleep` has just exited (32 of 400 tries in B-30), and a clean
    /// stop on a manual clock then waits for ever on a grace period that never passes. An `exec`
    /// after the loop resets the trap, so the fixture CLI takes the interrupt in its own way.
    public static let interruptTrap = "trap 'trap - INT; kill -INT $$' INT"

    /// Shell lines that hold the wrapper until `releaseFile` exists, reading it every `interval`
    /// seconds. `releaseFile` is a shell word, already quoted or naming a variable.
    public static func hold(until releaseFile: String, every interval: String = "0.025") -> String {
        """
        \(interruptTrap)
        while [ ! -f \(releaseFile) ]; do
            /bin/sleep \(interval)
        done
        """
    }

    /// Runs `body`, then `release`s the held workers and runs `finish`, whether `body` returned,
    /// threw or was cancelled. A cancellation, such as an overrun time limit, releases the workers
    /// at once, so a start or clean stop waiting on one of them returns and the suite goes on to its
    /// next test instead of holding the run.
    public static func run(
        release: @escaping @Sendable () -> Void,
        finally finish: () async -> Void = {},
        isolation: isolated (any Actor)? = #isolation,
        _ body: () async throws -> Void
    ) async throws {
        let outcome: Result<Void, any Error>
        do {
            try await withTaskCancellationHandler(operation: body, onCancel: release, isolation: isolation)
            outcome = .success(())
        } catch {
            outcome = .failure(error)
        }
        release()
        await finish()
        try outcome.get()
    }

    /// Writes the empty file a held wrapper waits for. Safe to call before the wrapper starts.
    public static func release(_ file: URL) {
        try? Data().write(to: file)
    }
}
