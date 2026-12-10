import Foundation

/// Claude Code's usage, from the `rate_limits` in its status line JSON (SPEC.md, Version 1).
///
/// Claude Code hands that JSON only to a status line command, on standard input
/// (https://code.claude.com/docs/en/statusline, "Available data", read 2026-12-10). So the route
/// is a status line command that saves it to a file, and this source reads the file
/// (`docs/ADAPTERS.md`, Usage sources). The fields read:
///
/// - `rate_limits.five_hour` and `rate_limits.seven_day`, each `used_percentage` (0 to 100) and
///   `resets_at` (Unix seconds).
/// - `rate_limits` is absent before a session's first API response and for accounts without a
///   subscription, any window can be absent, and Claude Code drops a window once it has reset.
///   One release (v2.1.96) was reported to drop `rate_limits` entirely
///   (https://github.com/anthropics/claude-code/issues/45133).
///
/// The file carries no time of its own, so a snapshot's time is when Croisquessein first read
/// those bytes: reading the same bytes again gives the same snapshot. The source reads only this
/// file; it never runs the CLI and never touches its login.
public actor ClaudeUsageSource: UsageSource {
    public nonisolated let provider: Provider = .claudeCode
    /// The file the status line command writes.
    public nonisolated let file: URL
    private let clock: any CroisquesseinClock
    private var last: (data: Data, snapshot: UsageSnapshot)?

    public init(file: URL, clock: any CroisquesseinClock) {
        self.file = file
        self.clock = clock
    }

    public func read() -> UsageRead {
        guard FileManager.default.fileExists(atPath: file.path) else {
            return .nothing("no status file at \(file.path) yet")
        }
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch {
            return .failed("cannot read \(file.path): \(error.localizedDescription)")
        }
        if let last, last.data == data { return .snapshot(last.snapshot) }
        let status: StatusFile
        do {
            status = try JSONDecoder().decode(StatusFile.self, from: data)
        } catch {
            return .failed("\(file.path) is not Claude Code's status JSON: \(UsageDecoding.reason(error))")
        }
        guard let limits = status.rate_limits else {
            return .nothing("the status file holds no rate_limits yet")
        }
        let windows = [
            limits.five_hour.map { UsageWindow(kind: .fiveHour, usedPercent: $0.used_percentage, resetsAt: $0.reset) },
            limits.seven_day.map { UsageWindow(kind: .weekly, usedPercent: $0.used_percentage, resetsAt: $0.reset) },
        ].compactMap { $0 }
        guard !windows.isEmpty else {
            return .nothing("the status file's rate_limits holds no five-hour or seven-day window")
        }
        let snapshot = UsageSnapshot(provider: provider, source: .reported, observedAt: clock.now, windows: windows)
        last = (data, snapshot)
        return .snapshot(snapshot)
    }

    /// The part of the status line JSON this source reads. Every other field is ignored.
    private struct StatusFile: Decodable {
        var rate_limits: RateLimits?
    }

    private struct RateLimits: Decodable {
        var five_hour: Window?
        var seven_day: Window?
    }

    private struct Window: Decodable {
        var used_percentage: Double
        var resets_at: Double?

        var reset: Date? { resets_at.map { Date(timeIntervalSince1970: $0) } }
    }
}

/// One line for a decoding failure, naming the field it failed on.
enum UsageDecoding {
    static func reason(_ error: any Error) -> String {
        guard let error = error as? DecodingError else { return String(describing: error) }
        func path(_ keys: [any CodingKey]) -> String {
            keys.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        }
        switch error {
        case let .keyNotFound(key, context):
            return "'\(path(context.codingPath + [key]))' is missing"
        case let .typeMismatch(type, context):
            return "'\(path(context.codingPath))' is not a \(type)"
        case let .valueNotFound(type, context):
            return "'\(path(context.codingPath))' is null, expected a \(type)"
        case let .dataCorrupted(context):
            let underlying = (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
            return underlying ?? context.debugDescription
        @unknown default:
            return String(describing: error)
        }
    }
}
