import Foundation

/// Reads Claude Code's `--output-format stream-json` output, one line at a time, into
/// `SessionEvent`s.
///
/// The format, as Claude Code's documentation describes it (read on 2026-12-10):
/// [Run Claude Code programmatically](https://code.claude.com/docs/en/headless), "Stream
/// responses", and the message types in the
/// [Agent SDK reference](https://code.claude.com/docs/en/agent-sdk/typescript) (`SDKMessage`).
/// Each line is one JSON object with a `type`:
///
/// - `system` with `subtype: "init"` opens the session (`session_id`, `model`). Other system
///   subtypes (`api_retry`, hook progress, …) are kept as raw events.
/// - `assistant` carries an Anthropic API message in `message`: `id`, `content` blocks (`text`,
///   `tool_use` with `id`, `name` and `input`, `thinking`) and `usage`. One API turn can stream as
///   several lines sharing a `message.id`, so per-message usage is kept by id, last line winning.
///   An optional `error` names a failure, `rate_limit` for a 429 against the account's quota.
/// - `user` carries `tool_result` blocks (`tool_use_id`, `is_error`, `content`: a string or text
///   blocks).
/// - `result` ends a turn: `is_error`, `result` (the final text) or `errors`, `usage` (main loop
///   only) and `modelUsage` (every model, the figure the docs say to prefer for token accounting).
///   Another turn can follow a result, so the last result's figures win.
/// - `rate_limit_event` reports `rate_limit_info.status` (`allowed`, `allowed_warning`,
///   `rejected`) and, optionally, `resetsAt`.
///
/// Anything else, a line that is not a JSON object (such as a line cut short when the process
/// was killed), or a known line that yields nothing, is kept as `.raw` in order.
public struct ClaudeStreamParser: StreamParser {
    public let patterns: LimitPatterns
    /// The time zone a stated reset such as "resets 3:45pm" is read in.
    public let timeZone: TimeZone
    private let now: @Sendable () -> Date
    private var messageUsage: [String: TokenCounts] = [:]
    private var resultTokens: TokenCounts?
    /// Limit texts already reported. A result repeats its turn's last message, so the same
    /// notice is reported once.
    private var noticeTexts: Set<String> = []

    public init(
        patterns: LimitPatterns = ClaudeAdapter.limitPatterns, timeZone: TimeZone = .current,
        now: @escaping @Sendable () -> Date
    ) {
        self.patterns = patterns
        self.timeZone = timeZone
        self.now = now
    }

    /// The events one line of output holds. A blank line holds none.
    public mutating func parse(_ line: String) -> [SessionEvent] {
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              let type = object["type"] as? String
        else { return [.raw(line)] }
        let events: [SessionEvent]
        switch type {
        case "system": events = system(object)
        case "assistant": events = assistant(object)
        case "user": events = user(object)
        case "result": events = result(object)
        case "rate_limit_event": events = rateLimit(object)
        default: events = []
        }
        return events.isEmpty ? [.raw(line)] : events
    }

    /// The events due once the output has ended: the session's token totals, from the last
    /// result when there was one, otherwise summed over every assistant message seen.
    public mutating func finish() -> [SessionEvent] {
        if let resultTokens { return [.tokens(resultTokens)] }
        guard !messageUsage.isEmpty else { return [] }
        return [.tokens(messageUsage.values.reduce(.zero, +))]
    }
    /// The tokens so far, summed as `finish()` sums them: the last result's, or every assistant
    /// message's so far (S-23).
    public var tokensSoFar: TokenCounts { resultTokens ?? messageUsage.values.reduce(.zero, +) }

    // MARK: - Line types

    private func system(_ object: [String: Any]) -> [SessionEvent] {
        guard object["subtype"] as? String == "init",
              let session = object["session_id"] as? String, let model = object["model"] as? String
        else { return [] }
        return [.started(session: session, model: model)]
    }

    private mutating func assistant(_ object: [String: Any]) -> [SessionEvent] {
        guard let message = object["message"] as? [String: Any] else { return [] }
        var events: [SessionEvent] = []
        var limited = false
        for block in message["content"] as? [[String: Any]] ?? [] {
            switch block["type"] as? String {
            case "text":
                guard let text = block["text"] as? String else { continue }
                events.append(.message(text))
                if let notice = notice(in: text) {
                    if noticeTexts.insert(notice.text).inserted { events.append(.limit(notice)) }
                    limited = true
                }
            case "tool_use":
                guard let id = block["id"] as? String, let name = block["name"] as? String else { continue }
                events.append(.toolCall(id: id, name: name, arguments: SessionEvent.compactJSON(block["input"])))
            default:
                continue
            }
        }
        if !limited, let error = object["error"] as? String, patterns.errorCodes.contains(error) {
            events.append(.limit(LimitNotice(text: error)))
        }
        if let usage = message["usage"] as? [String: Any] {
            let id = message["id"] as? String ?? "message \(messageUsage.count + 1)"
            messageUsage[id] = Self.apiUsage(usage)
        }
        return events
    }

    private func user(_ object: [String: Any]) -> [SessionEvent] {
        let content = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
        return content.compactMap { block in
            guard block["type"] as? String == "tool_result", let id = block["tool_use_id"] as? String else { return nil }
            return .toolResult(id: id, isError: block["is_error"] as? Bool ?? false, output: Self.resultText(block["content"]))
        }
    }

    /// A `tool_result` block's `content`: a string, or a list of content blocks whose `text`
    /// blocks are joined with newlines. Nil when it holds no text.
    private static func resultText(_ content: Any?) -> String? {
        if let text = content as? String { return text }
        guard let blocks = content as? [[String: Any]] else { return nil }
        let texts = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
        return texts.isEmpty ? nil : texts.joined(separator: "\n")
    }

    private mutating func result(_ object: [String: Any]) -> [SessionEvent] {
        let isError = object["is_error"] as? Bool ?? (object["subtype"] as? String != "success")
        let text = object["result"] as? String ?? (object["errors"] as? [String])?.joined(separator: "\n")
        var events: [SessionEvent] = [.result(isError: isError, text: text)]
        if let text, let notice = notice(in: text), noticeTexts.insert(notice.text).inserted {
            events.append(.limit(notice))
        }
        if let models = object["modelUsage"] as? [String: [String: Any]], !models.isEmpty {
            resultTokens = models.values.map(Self.modelUsage).reduce(.zero, +)
        } else if let usage = object["usage"] as? [String: Any] {
            resultTokens = Self.apiUsage(usage)
        }
        return events
    }

    private func rateLimit(_ object: [String: Any]) -> [SessionEvent] {
        guard let info = object["rate_limit_info"] as? [String: Any], info["status"] as? String == "rejected" else {
            return []
        }
        let code = info["errorCode"] as? String
        // `resetsAt` is a number with no unit in the SDK reference; Claude Code's status line
        // gives the same windows' `resets_at` in Unix epoch seconds
        // (https://code.claude.com/docs/en/statusline). A value too large for seconds is read as
        // milliseconds.
        let reset = (info["resetsAt"] as? Double).map { value in
            Date(timeIntervalSince1970: value > 100_000_000_000 ? value / 1000 : value)
        }
        return [.limit(LimitNotice(text: code.map { "rate limit rejected: \($0)" } ?? "rate limit rejected", resetsAt: reset))]
    }

    // MARK: - Limits and resets

    /// The limit notice `text` holds, with its stated reset read as an absolute time.
    public func notice(in text: String) -> LimitNotice? {
        guard let matched = patterns.match(in: text) else { return nil }
        return LimitNotice(text: matched, resetsAt: Self.resetTime(in: matched, after: now(), timeZone: timeZone))
    }

    /// The first time after `now` that the reset stated in `text` names, read in `timeZone`.
    /// Claude Code states it as a time of day, `resets 3:45pm`, or a weekday and a time,
    /// `resets Mon 12:00am` (https://code.claude.com/docs/en/errors, "You've hit your session
    /// limit"). Nil when `text` states none.
    public static func resetTime(in text: String, after now: Date, timeZone: TimeZone) -> Date? {
        let pattern = #/resets\s+(?:(?<day>Mon|Tue|Wed|Thu|Fri|Sat|Sun)[a-z]*\s+)?(?<hour>\d{1,2})(?::(?<minute>\d{2}))?\s*(?<half>am|pm)/#
            .ignoresCase()
        guard let found = text.firstMatch(of: pattern),
              var hour = Int(found.hour), (1...12).contains(hour)
        else { return nil }
        let minute = found.minute.flatMap { Int($0) } ?? 0
        guard (0...59).contains(minute) else { return nil }
        hour %= 12
        if found.half.lowercased() == "pm" { hour += 12 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var wanted = DateComponents(hour: hour, minute: minute, second: 0)
        if let day = found.day {
            let days = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            wanted.weekday = (days.firstIndex(of: day.lowercased()) ?? 0) + 1
        }
        return calendar.nextDate(after: now, matching: wanted, matchingPolicy: .nextTime)
    }

    // MARK: - Values

    private static func apiUsage(_ usage: [String: Any]) -> TokenCounts {
        TokenCounts(
            input: usage["input_tokens"] as? Int ?? 0, output: usage["output_tokens"] as? Int ?? 0,
            cacheWrite: usage["cache_creation_input_tokens"] as? Int ?? 0,
            cacheRead: usage["cache_read_input_tokens"] as? Int ?? 0
        )
    }

    private static func modelUsage(_ usage: [String: Any]) -> TokenCounts {
        TokenCounts(
            input: usage["inputTokens"] as? Int ?? 0, output: usage["outputTokens"] as? Int ?? 0,
            cacheWrite: usage["cacheCreationInputTokens"] as? Int ?? 0,
            cacheRead: usage["cacheReadInputTokens"] as? Int ?? 0
        )
    }
}
