import Foundation

/// Reads `codex exec --json` output, one line at a time, into `SessionEvent`s.
///
/// The format, as Codex's own source defines it (`codex-rs/exec/src/exec_events.rs` at
/// https://github.com/openai/codex/blob/d87c8990222a2310c8bd40ab4b0af1976b561331/codex-rs/exec/src/exec_events.rs,
/// read 2026-12-10) and its [non-interactive mode](https://learn.chatgpt.com/docs/non-interactive-mode)
/// page describes it. Each line is one JSON object with a `type`:
///
/// - `thread.started` opens the session (`thread_id`); it names no model.
/// - `turn.started` begins a turn and carries nothing, so it gives no event.
/// - `item.started`, `item.updated` and `item.completed` carry an `item` with an `id` and a
///   `type`: `agent_message` (`text`), `reasoning`, `command_execution` (`command`, `aggregated_output`,
///   `exit_code`, `status`), `file_change` (`changes`, `status`, completed only), `mcp_tool_call` (`server`,
///   `tool`, `arguments`, `error`, `status`), `collab_tool_call` (`tool`, `status`), `web_search`
///   (`query`), `todo_list` and `error` (`message`, not fatal).
/// - `turn.completed` ends a turn with `usage`: the thread's running totals, not the turn's
///   (`usage_from_last_total` in `event_processor_with_jsonl_output.rs`), so the last one wins.
/// - `turn.failed` ends a turn with `error.message`; `error` is a fatal stream error.
///
/// Tool calls are named as Claude Code names its own: `command` for a shell command, `file_change`,
/// `web_search`, a collab tool by its name, and an MCP tool `mcp__<server>__<tool>`. Each gives a
/// tool call when it starts (or, for a file change, when it completes) and a tool result when it
/// completes.
///
/// Anything else, a line that is not a JSON object (such as a line cut short when the process
/// was killed), or a known line that yields nothing (reasoning, a to-do list, an update) is kept
/// as `.raw` in order.
public struct CodexEventParser: StreamParser {
    public let patterns: LimitPatterns
    /// The time zone a stated reset such as "try again at 3:45 PM" is read in.
    public let timeZone: TimeZone
    private let now: @Sendable () -> Date
    private var lastSample: UsageCounts?
    private var lastInput: Int?
    private var uncertain = false
    private var model: String?
    private var mixed = false
    private var startedCalls: Set<String> = []
    private var lastMessage: String?
    /// Limit texts already reported: `error` and `turn.failed` repeat one message.
    private var noticeTexts: Set<String> = []

    public init(
        patterns: LimitPatterns = CodexAdapter.limitPatterns, timeZone: TimeZone = .current,
        now: @escaping @Sendable () -> Date
    ) {
        self.patterns = patterns
        self.timeZone = timeZone
        self.now = now
    }

    public mutating func parse(_ line: String) -> [SessionEvent] {
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              let type = object["type"] as? String
        else { return [.raw(line)] }
        let events: [SessionEvent]
        switch type {
        case "thread.started":
            guard let thread = object["thread_id"] as? String else { return [.raw(line)] }
            model = AttemptUsage.model(object["model"])
            events = [.started(session: thread, model: model)]
        case "turn.started":
            return []
        case "item.started":
            events = started(object["item"] as? [String: Any] ?? [:])
        case "item.completed":
            events = completed(object["item"] as? [String: Any] ?? [:])
        case "turn.completed":
            observe(object)
            events = [.result(isError: false, text: lastMessage)]
        case "turn.failed":
            let message = (object["error"] as? [String: Any])?["message"] as? String
            events = [.result(isError: true, text: message)] + limit(in: message)
        case "error":
            events = limit(in: object["message"] as? String)
        default:
            events = []
        }
        return events.isEmpty ? [.raw(line)] : events
    }

    /// The session's token totals, from the last `turn.completed`.
    public mutating func finish() -> [SessionEvent] {
        guard lastSample != nil || uncertain else { return [] }
        let rows = lastSample.map { [AttemptUsage.Observation(model: mixed ? nil : model, counts: $0)] }
        return AttemptUsage(source: .codexThread, observations: rows ?? [], calls: nil,
                            uncertain: uncertain || mixed).events
    }

    public var tokensSoFar: TokenCounts { lastSample?.tokens ?? .zero }

    /// Compare the inclusive input counter. Its uncached part can legitimately fall.
    private mutating func observe(_ object: [String: Any]) {
        guard let raw = object["usage"] as? [String: Any],
              let sample = UsageCounts.read(raw, source: .codexThread) else {
            uncertain = true
            return
        }
        let observed = AttemptUsage.model(object["model"] ?? raw["model"]) ?? model
        if let previous = lastSample {
            if observed != model { mixed = true }
            let counters = zip(previous.components.dropFirst(), sample.components.dropFirst())
            if counters.contains(where: { old, new in
                guard let old, let new else { return false }
                return new < old
            }) { uncertain = true }
        }
        model = observed
        let input = raw["input_tokens"] as? Int
        if let lastInput, let input, input < lastInput { uncertain = true }
        lastInput = input
        lastSample = sample
    }

    // MARK: - Items

    private mutating func started(_ item: [String: Any]) -> [SessionEvent] {
        guard let id = item["id"] as? String, let call = Self.call(item) else { return [] }
        startedCalls.insert(id)
        return [.toolCall(id: id, name: call.name, arguments: call.arguments)]
    }

    private mutating func completed(_ item: [String: Any]) -> [SessionEvent] {
        guard let id = item["id"] as? String else { return [] }
        let type = item["type"] as? String
        if type == "agent_message", let text = item["text"] as? String {
            lastMessage = text
            return [.message(text)] + limit(in: text)
        }
        if type == "error" {
            return limit(in: item["message"] as? String)
        }
        guard let call = Self.call(item) else { return [] }
        var events: [SessionEvent] = []
        if startedCalls.insert(id).inserted {
            events.append(.toolCall(id: id, name: call.name, arguments: call.arguments))
        }
        let status = item["status"] as? String
        let exitCode = item["exit_code"] as? Int
        let failed = (status != nil && status != "completed") || (exitCode ?? 0) != 0 || item["error"] is [String: Any]
        // A command's output is its `aggregated_output`; other items report none as text.
        events.append(.toolResult(id: id, isError: failed, output: item["aggregated_output"] as? String))
        return events
    }

    /// The tool call an item stands for, or nil for an item that is not one.
    private static func call(_ item: [String: Any]) -> (name: String, arguments: String)? {
        switch item["type"] as? String {
        case "command_execution":
            return ("command", SessionEvent.compactJSON(["command": item["command"] as? String ?? ""]))
        case "file_change":
            return ("file_change", SessionEvent.compactJSON(["changes": item["changes"] ?? []]))
        case "mcp_tool_call":
            let server = item["server"] as? String ?? "?"
            let tool = item["tool"] as? String ?? "?"
            return ("mcp__\(server)__\(tool)", SessionEvent.compactJSON(item["arguments"]))
        case "collab_tool_call":
            var arguments: [String: Any] = [:]
            if let prompt = item["prompt"] as? String { arguments["prompt"] = prompt }
            return (item["tool"] as? String ?? "collab", SessionEvent.compactJSON(arguments))
        case "web_search":
            return ("web_search", SessionEvent.compactJSON(["query": item["query"] as? String ?? ""]))
        default:
            return nil
        }
    }

    // MARK: - Limits and resets

    private mutating func limit(in text: String?) -> [SessionEvent] {
        guard let text, let notice = notice(in: text), noticeTexts.insert(notice.text).inserted else { return [] }
        return [.limit(notice)]
    }

    /// The limit notice `text` holds, with its stated reset read as an absolute time.
    public func notice(in text: String) -> LimitNotice? {
        guard let matched = patterns.match(in: text) else { return nil }
        return LimitNotice(text: matched, resetsAt: Self.resetTime(in: matched, after: now(), timeZone: timeZone))
    }

    /// The reset `text` states, read in `timeZone`. Codex writes `try again at 3:45 PM` when the
    /// reset falls today and `try again at Dec 11th, 2026 3:45 PM` otherwise, both in local time
    /// (`format_retry_timestamp` in `codex-rs/protocol/src/error.rs` at the commit above), and
    /// `try again later` when it knows none: nil.
    public static func resetTime(in text: String, after now: Date, timeZone: TimeZone) -> Date? {
        let pattern = #/try again at\s+(?:(?<month>Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+(?<day>\d{1,2})(?:st|nd|rd|th)?,\s+(?<year>\d{4})\s+)?(?<hour>\d{1,2}):(?<minute>\d{2})\s*(?<half>AM|PM)/#
            .ignoresCase()
        guard let found = text.firstMatch(of: pattern),
              var hour = Int(found.hour), (1...12).contains(hour),
              let minute = Int(found.minute), (0...59).contains(minute)
        else { return nil }
        hour %= 12
        if found.half.uppercased() == "PM" { hour += 12 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if let month = found.month, let day = found.day.flatMap({ Int($0) }), let year = found.year.flatMap({ Int($0) }) {
            let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
            guard let index = months.firstIndex(of: month.lowercased()) else { return nil }
            return calendar.date(from: DateComponents(year: year, month: index + 1, day: day, hour: hour, minute: minute))
        }
        let wanted = DateComponents(hour: hour, minute: minute, second: 0)
        return calendar.nextDate(after: now, matching: wanted, matchingPolicy: .nextTime)
    }
}
