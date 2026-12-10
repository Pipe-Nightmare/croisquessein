import Darwin
import Foundation
import os

/// Settings → Runs: how a session is stopped (SPEC.md, Safety → Clean stop).
public struct StopSettings: Codable, Equatable, Sendable {
    /// The `settings` key the value is stored under, as JSON.
    public static let settingKey = "stop.settings"
    /// Seconds from the interrupt to the kill. SPEC.md names no default (its open questions leave
    /// defaults to be tuned), so this is Croisquessein's own choice: long enough for a CLI to end
    /// its turn and write its last event, short enough that a stuck session does not hold a
    /// build lease for long.
    public static let defaultGracePeriod: Double = 10

    public var gracePeriod: Double
    /// The verification-stop command template, `{worktree}` standing for the session's worktree.
    /// Empty means none is set, and the stop skips that step.
    public var verificationStopCommand: String

    public init(gracePeriod: Double = StopSettings.defaultGracePeriod, verificationStopCommand: String = "") {
        self.gracePeriod = gracePeriod
        self.verificationStopCommand = verificationStopCommand
    }

    /// The grace period as a duration, never negative.
    public var grace: Duration { .milliseconds(Int64((max(0, gracePeriod) * 1000).rounded())) }

    private enum CodingKeys: String, CodingKey {
        case gracePeriod, verificationStopCommand
    }

    /// Each field is optional, so a stored value missing one keeps its default.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        gracePeriod = try container.decodeIfPresent(Double.self, forKey: .gracePeriod) ?? Self.defaultGracePeriod
        verificationStopCommand = try container.decodeIfPresent(String.self, forKey: .verificationStopCommand) ?? ""
    }
}

/// What one clean stop did, step by step, with the clock's time at each.
public struct StopReport: Codable, Equatable, Sendable {
    public struct Step: Codable, Equatable, Sendable {
        /// `interrupt`, `exited`, `grace period passed`, `verification stop`, `kill` or
        /// `output still open`.
        public var step: String
        public var at: Date
        public var detail: String?

        public init(step: String, at: Date, detail: String? = nil) {
            self.step = step
            self.at = at
            self.detail = detail
        }
    }

    public var steps: [Step]
    /// The grace period the stop waited, in seconds.
    public var gracePeriod: Double
    /// True when the session was still running after the grace period and its group was killed.
    public var killed: Bool
    public var verification: VerificationStopResult
    /// How the session's process ended, or nil when its output was still open a grace period after
    /// the kill.
    public var exit: SessionExit?
}

/// The clean stop (SPEC.md, Safety → Clean stop): interrupt the session's process group, which is
/// how both CLIs are asked to end a headless turn; wait the grace period for it to end; stop the
/// session's verification, once, whatever happened; and, if it is still running, kill its process
/// group. Every signal goes through `AgentSession.signal`, so it reaches only the session's own
/// group (the negative group id in `SystemProcessRunner`), never a process found by name.
public struct CleanStop: Sendable {
    public let clock: any CroisquesseinClock
    public let grace: Duration
    public let verification: (any VerificationAdapter)?
    /// Where a failed verification stop is logged. By default the unified log.
    public let log: @Sendable (String) -> Void

    public init(
        clock: any CroisquesseinClock, grace: Duration = StopSettings().grace,
        verification: (any VerificationAdapter)? = nil, log: (@Sendable (String) -> Void)? = nil
    ) {
        self.clock = clock
        self.grace = grace
        self.verification = verification
        self.log = log ?? { message in CleanStop.logger.error("\(message, privacy: .public)") }
    }

    private static let logger = Logger(subsystem: "com.pipe-nightmare.croisquessein", category: "clean-stop")

    /// Stops `session`. Returns once its process has ended, or a grace period after the kill.
    public func stop(_ session: AgentSession) async -> StopReport {
        var steps: [StopReport.Step] = []
        let group = session.processGroup
        session.signal(SIGINT)
        steps.append(.init(step: "interrupt", at: clock.now, detail: "SIGINT to process group \(group)"))

        let ended = await waitForExit(of: session, within: grace)
        if ended != nil {
            steps.append(.init(step: "exited", at: clock.now, detail: "within the grace period"))
        } else {
            let seconds = Self.seconds(grace)
            let text = seconds.rounded() == seconds ? String(Int(seconds)) : String(seconds)
            steps.append(.init(step: "grace period passed", at: clock.now, detail: "\(text) seconds"))
        }

        let verification: VerificationStopResult
        if let worktree = session.worktree, let adapter = self.verification {
            verification = await adapter.stopVerification(worktree: worktree)
        } else {
            verification = .notSet
        }
        steps.append(.init(step: "verification stop", at: clock.now, detail: verification.description))
        if case .failed(let reason) = verification {
            log("the verification stop for \(session.item) failed, and the stop carries on: \(reason)")
        }

        var exit = ended
        if exit == nil {
            session.signal(SIGKILL)
            steps.append(.init(step: "kill", at: clock.now, detail: "SIGKILL to process group \(group)"))
            // Bounded too: once its leader has been reaped, a process left in the group can hold the
            // output open, and the runner never signals a reaped group again.
            exit = await waitForExit(of: session, within: grace)
            if exit == nil {
                steps.append(.init(
                    step: "output still open", at: clock.now,
                    detail: "a process the kill could not reach still holds the session's output"))
            }
        }
        return StopReport(
            steps: steps, gracePeriod: Self.seconds(grace), killed: ended == nil, verification: verification,
            exit: exit)
    }

    private static func seconds(_ duration: Duration) -> Double {
        duration.timeInterval
    }

    /// The session's exit if it comes within `grace` on the clock, else nil. The wait for the exit
    /// cannot be cancelled, so it runs on its own and is left to finish once the process ends.
    private func waitForExit(of session: AgentSession, within grace: Duration) async -> SessionExit? {
        let first = FirstResult<SessionExit?>()
        let clock = clock
        let timer = Task {
            do { try await clock.sleep(for: grace) } catch { return }
            first.resolve(nil)
        }
        Task { first.resolve(await session.exited()) }
        let result = await first.value()
        timer.cancel()
        return result
    }
}

/// The first of several racing results; later ones are dropped.
private final class FirstResult<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Value?
    private var isSet = false
    private var waiters: [CheckedContinuation<Value, Never>] = []

    func resolve(_ value: Value) {
        let waiting: [CheckedContinuation<Value, Never>] = lock.withLock {
            guard !isSet else { return [] }
            isSet = true
            result = value
            defer { waiters = [] }
            return waiters
        }
        waiting.forEach { $0.resume(returning: value) }
    }

    func value() async -> Value {
        await withCheckedContinuation { continuation in
            let ready: [Value] = lock.withLock {
                if isSet, let result { return [result] }
                waiters.append(continuation)
                return []
            }
            if let ready = ready.first { continuation.resume(returning: ready) }
        }
    }
}

// MARK: - Store

extension Store {
    /// Settings → Runs, or the defaults until the user sets it.
    public func stopSettings() throws -> StopSettings {
        guard let text = try setting(StopSettings.settingKey) else { return StopSettings() }
        return try JSONDecoder().decode(StopSettings.self, from: Data(text.utf8))
    }

    public func setStopSettings(_ settings: StopSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try setSetting(String(decoding: try encoder.encode(settings), as: UTF8.self), for: StopSettings.settingKey)
    }
}
