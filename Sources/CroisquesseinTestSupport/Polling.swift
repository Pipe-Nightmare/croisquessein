import Foundation

// Waits for what a test's tasks, services or fixtures do, read every `interval`.
//
// No count of polls bounds them, because a loaded machine or a held main actor can spend any fixed
// count before the condition comes (B-35). The test's time limit bounds them instead: when the
// limit cancels the test, the sleep throws `CancellationError` and the wait ends. Use them only in
// a test or suite with a `.timeLimit`, or a condition that never comes hangs the run (B-30).

/// Returns once `condition` holds.
public func pollUntil(
    every interval: Duration = .milliseconds(20),
    isolation: isolated (any Actor)? = #isolation,
    _ condition: () async throws -> Bool
) async throws {
    while try await !condition() {
        try await Task.sleep(for: interval)
    }
}

/// Returns the first value `read` gives.
public func pollFor<Value>(
    every interval: Duration = .milliseconds(20),
    isolation: isolated (any Actor)? = #isolation,
    _ read: () async throws -> Value?
) async throws -> Value {
    while true {
        if let value = try await read() { return value }
        try await Task.sleep(for: interval)
    }
}
