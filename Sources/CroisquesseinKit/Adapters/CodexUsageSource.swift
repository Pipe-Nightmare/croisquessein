import Foundation

/// Codex's usage, from the `payload.rate_limits` samples in its session logs (SPEC.md, Version 1).
/// Codex's interactive `/status` needs a message sent first, so the logs are read instead.
///
/// Codex writes each session as JSON Lines under `~/.codex/sessions/<year>/<month>/<day>/`. A
/// `token_count` event's `payload.rate_limits` holds `primary` and `secondary` windows, each
/// `used_percent`, `window_minutes` and `resets_at` (Unix seconds); earlier releases wrote
/// `resets_in_seconds` instead (Codex's `RateLimitSnapshot` and `RateLimitWindow` in
/// `codex-rs/protocol/src/protocol.rs`, read 2026-12-10). A window is named by its length: 300
/// minutes is the five-hour window, 10080 the weekly one, and with no length the primary is the
/// five-hour and the secondary the weekly. Some plans report only the weekly window, as the
/// primary.
///
/// Every `.jsonl` file under the folder is read, at any depth, and the sample with the newest
/// `timestamp` wins, whichever file holds it. A line that is not JSON (a live session's last
/// line can be cut short), has no `rate_limits` or has `rate_limits: null` is passed over. The
/// source reads only the logs; it never runs the CLI and never touches its login.
public struct CodexUsageSource: UsageSource {
    public let provider: Provider = .codex
    /// Codex's sessions folder.
    public let sessions: URL

    public init(sessions: URL) {
        self.sessions = sessions
    }

    public func read() async -> UsageRead {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: sessions.path, isDirectory: &isFolder) else {
            return .nothing("no Codex session logs at \(sessions.path) yet")
        }
        guard isFolder.boolValue else { return .failed("\(sessions.path) is not a folder") }
        var problems: [String] = []
        let found = FileManager.default.enumerator(
            at: sessions, includingPropertiesForKeys: [.isRegularFileKey],
            errorHandler: { url, error in
                problems.append("cannot read \(url.path): \(error.localizedDescription)")
                return true
            })
        var files: [URL] = []
        while let url = found?.nextObject() as? URL {
            guard url.pathExtension == "jsonl",
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            files.append(url)
        }
        var newest: UsageSnapshot?
        for file in files.sorted(by: { $0.path < $1.path }) {
            let text: String
            do {
                text = try String(contentsOf: file, encoding: .utf8)
            } catch {
                problems.append("cannot read \(file.path): \(error.localizedDescription)")
                continue
            }
            for line in text.split(whereSeparator: \.isNewline) where line.contains("\"rate_limits\"") {
                guard let sample = Self.sample(String(line)) else { continue }
                if newest.map({ sample.observedAt > $0.observedAt }) ?? true { newest = sample }
            }
        }
        if let newest { return .snapshot(newest) }
        if let problem = problems.first { return .failed(problem) }
        return .nothing("no rate_limits sample in the Codex session logs yet")
    }

    /// The snapshot one log line holds, or nil when it holds none.
    static func sample(_ line: String) -> UsageSnapshot? {
        guard let entry = try? JSONDecoder().decode(LogLine.self, from: Data(line.utf8)),
              let limits = entry.payload?.rate_limits,
              let observedAt = entry.timestamp.flatMap(Self.date) else { return nil }
        var windows: [UsageWindow] = []
        for (position, window) in [(UsageWindowKind.fiveHour, limits.primary), (.weekly, limits.secondary)] {
            guard let window else { continue }
            let kind: UsageWindowKind
            switch window.window_minutes {
            case nil: kind = position
            case 300: kind = .fiveHour
            case 10_080: kind = .weekly
            default: continue
            }
            guard !windows.contains(where: { $0.kind == kind }) else { continue }
            let reset = window.resets_at.map { Date(timeIntervalSince1970: $0) }
                ?? window.resets_in_seconds.map { observedAt.addingTimeInterval($0) }
            windows.append(UsageWindow(kind: kind, usedPercent: window.used_percent, resetsAt: reset))
        }
        guard !windows.isEmpty else { return nil }
        return UsageSnapshot(provider: .codex, source: .reported, observedAt: observedAt, windows: windows)
    }

    /// An RFC 3339 time, with or without fractional seconds, as Codex writes `timestamp`.
    private static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    /// The part of a session log line this source reads. Every other field is ignored.
    private struct LogLine: Decodable {
        var timestamp: String?
        var payload: Payload?
    }

    private struct Payload: Decodable {
        var rate_limits: RateLimits?
    }

    private struct RateLimits: Decodable {
        var primary: Window?
        var secondary: Window?
    }

    private struct Window: Decodable {
        var used_percent: Double
        var window_minutes: Int?
        var resets_at: Double?
        var resets_in_seconds: Double?
    }
}
