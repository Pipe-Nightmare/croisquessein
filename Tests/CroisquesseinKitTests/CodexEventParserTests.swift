import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

private let utc = TimeZone(identifier: "UTC")!
/// 2026-12-10T12:00:00Z.
private let noon = Date(timeIntervalSince1970: 1_796_904_000)

private func lines(_ stream: String) throws -> [String] {
    let text = try String(contentsOf: Repository.fixture("streams/\(stream).jsonl"), encoding: .utf8)
    return text.components(separatedBy: "\n").filter { !$0.hasPrefix("#") }
}

private func codex(_ lines: [String], exit: SessionExit = SessionExit(status: 0)) -> [SessionEvent] {
    var parser = CodexEventParser(timeZone: utc, now: { noon })
    return lines.flatMap { parser.parse($0) } + parser.finish() + [.exit(exit)]
}

private func claude(_ lines: [String], exit: SessionExit = SessionExit(status: 0)) -> [SessionEvent] {
    var parser = ClaudeStreamParser(timeZone: utc, now: { noon })
    return lines.flatMap { parser.parse($0) } + parser.finish() + [.exit(exit)]
}

/// Each event's kind as the export names it.
private func kinds(_ events: [SessionEvent]) throws -> [String] {
    try events.map { event in
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(event)) as? [String: Any]
        return object?["kind"] as? String ?? "?"
    }
}

private let adapter = CodexAdapter(
    executable: URL(fileURLWithPath: "/nonexistent/codex"), runner: FakeProcessRunner { _ in .exits(0) },
    clock: ManualClock(now: noon), environment: [:], timeZone: utc)

@Suite struct CodexEventParserTests {
    @Test func theCompleteStreamGivesItsMessagesToolCallsSummedTokensAndCompleted() throws {
        let events = codex(try lines("codex-complete"))
        #expect(events.first == .started(session: "0199a213-81c0-7800-8aa1-fixture00001", model: nil))
        let messages = events.compactMap { event -> String? in
            if case .message(let text) = event { return text }
            return nil
        }
        #expect(messages == ["I'll read the README first.", "Adding the greeting.", "Done: README.md now greets the reader."])
        #expect(events.contains(.toolCall(id: "item_2", name: "command", arguments: #"{"command":"bash -lc 'cat README.md'"}"#)))
        #expect(events.contains(.toolCall(id: "item_4", name: "file_change", arguments: #"{"changes":[{"kind":"update","path":"README.md"}]}"#)))
        #expect(events.contains(.toolResult(id: "item_2", isError: false, output: "# Fixture\n")))
        // Uncached input is input_tokens less cached_input_tokens.
        #expect(events.contains(.tokens(TokenCounts(input: 190, output: 113, cacheWrite: 400, cacheRead: 820))))
        #expect(events.contains(.result(isError: false, text: "Done: README.md now greets the reader.")))
        #expect(!events.contains { if case .raw = $0 { true } else { false } })
        #expect(adapter.classifyExit(events, stopRequested: false) == .completed)
    }

    @Test func theLimitStreamGivesLimitReachedWithTheStatedReset() throws {
        let events = codex(try lines("codex-limit"), exit: SessionExit(status: 1))
        let resetsAt = Date(timeIntervalSince1970: 1_796_917_500) // 2026-12-10T15:45:00Z
        // `error` and `turn.failed` carry one message; it is reported once.
        let notices = events.compactMap { event -> LimitNotice? in
            if case .limit(let notice) = event { return notice }
            return nil
        }
        #expect(notices.count == 1)
        #expect(notices.first?.text.hasPrefix("You've hit your usage limit.") == true)
        #expect(notices.first?.resetsAt == resetsAt)
        #expect(adapter.classifyExit(events, stopRequested: false) == .limitReached(resetsAt: resetsAt))
    }

    @Test func aLimitWithNoStatedResetGivesLimitReachedWithNone() {
        let events = codex([
            #"{"type":"thread.started","thread_id":"t"}"#,
            #"{"type":"turn.failed","error":{"message":"You’ve hit your usage limit. Try again later."}}"#,
        ], exit: SessionExit(status: 1))
        #expect(adapter.classifyExit(events, stopRequested: false) == .limitReached(resetsAt: nil))
        let quota = codex([#"{"type":"error","message":"Quota exceeded. Check your plan and billing details."}"#], exit: SessionExit(status: 1))
        #expect(adapter.classifyExit(quota, stopRequested: false) == .limitReached(resetsAt: nil))
    }

    @Test func aResetOnAnotherDayIsReadWithItsDate() {
        let text = "You’ve hit your usage limit. Try again at Dec 11th, 2026 9:05 AM."
        #expect(CodexEventParser.resetTime(in: text, after: noon, timeZone: utc) == noon.addingTimeInterval(21 * 3600 + 5 * 60))
        // Today's form: the next such time after now.
        #expect(CodexEventParser.resetTime(in: "try again at 3:45 PM.", after: noon, timeZone: utc) == noon.addingTimeInterval(13_500))
        #expect(CodexEventParser.resetTime(in: "Try again later.", after: noon, timeZone: utc) == nil)
    }

    @Test func theCrashStreamGivesCrashedAndKeepsThePartialLineRaw() throws {
        let events = codex(try lines("codex-crash"), exit: SessionExit(signal: 9))
        #expect(events.contains(.raw(#"{"type":"item.completed","item":{"id":"item_3","type":"agent_mes"#)))
        #expect(adapter.classifyExit(events, stopRequested: false) == .crashed(reason: "ended by signal 9"))
        let unsignalled = codex(try lines("codex-crash"))
        #expect(adapter.classifyExit(unsignalled, stopRequested: false) == .crashed(reason: "output stopped mid-line"))
    }

    @Test func anUnknownEventTypeIsKeptRawInOrder() {
        let unknown = #"{"type":"thread.compacted","thread_id":"t"}"#
        let reasoning = #"{"type":"item.completed","item":{"id":"r","type":"reasoning","text":"thinking"}}"#
        let events = codex([
            #"{"type":"thread.started","thread_id":"t"}"#,
            #"{"type":"turn.started"}"#,
            unknown,
            #"{"type":"item.completed","item":{"id":"m","type":"agent_message","text":"hello"}}"#,
            reasoning,
            "Reading prompt from stdin...",
        ])
        #expect(Array(events.prefix(5)) == [
            .started(session: "t", model: nil), .raw(unknown), .message("hello"), .raw(reasoning),
            .raw("Reading prompt from stdin..."),
        ])
    }

    @Test func toolCallsAreNamedAndFailuresMarked() {
        let events = codex([
            #"{"type":"item.started","item":{"id":"a","type":"mcp_tool_call","server":"docs","tool":"search","arguments":{"q":"x"},"status":"in_progress"}}"#,
            #"{"type":"item.completed","item":{"id":"a","type":"mcp_tool_call","server":"docs","tool":"search","arguments":{"q":"x"},"error":{"message":"down"},"status":"failed"}}"#,
            #"{"type":"item.completed","item":{"id":"b","type":"command_execution","command":"false","aggregated_output":"","exit_code":1,"status":"failed"}}"#,
            #"{"type":"item.started","item":{"id":"c","type":"web_search","call_id":"c","query":"swift testing"}}"#,
        ])
        #expect(Array(events.prefix(6)) == [
            .toolCall(id: "a", name: "mcp__docs__search", arguments: #"{"q":"x"}"#), .toolResult(id: "a", isError: true),
            .toolCall(id: "b", name: "command", arguments: #"{"command":"false"}"#), .toolResult(id: "b", isError: true, output: ""),
            .toolCall(id: "c", name: "web_search", arguments: #"{"query":"swift testing"}"#), .exit(SessionExit(status: 0)),
        ])
    }

    @Test func aFailedTurnOrNonZeroExitWithNoLimitTextGivesFailed() {
        let failedTurn = codex([#"{"type":"turn.failed","error":{"message":"stream disconnected before completion"}}"#], exit: SessionExit(status: 1))
        #expect(adapter.classifyExit(failedTurn, stopRequested: false) == .failed(reason: "stream disconnected before completion"))
        let bare = codex([#"{"type":"thread.started","thread_id":"t"}"#], exit: SessionExit(status: 1, stderr: "Error: Not inside a trusted directory"))
        #expect(adapter.classifyExit(bare, stopRequested: false) == .failed(reason: "exit status 1: Error: Not inside a trusted directory"))
    }

    @Test func bothAdaptersGiveTheSameKindsAndTotalsForEquivalentFixtures() throws {
        let fromCodex = codex(try lines("codex-complete"))
        let fromClaude = claude(try lines("claude-complete"))
        #expect(try kinds(fromCodex) == kinds(fromClaude))
        let totals = { (events: [SessionEvent]) in
            events.compactMap { event -> TokenCounts? in
                if case .tokens(let counts) = event { return counts }
                return nil
            }
        }
        #expect(totals(fromCodex) == totals(fromClaude))
        #expect(adapter.classifyExit(fromCodex, stopRequested: false) == .completed)
    }
}

extension CodexEventParserTests {
    @Test func finalCumulativeTurnSeparatesSubsetsAndFlagsResets() {
        var parser = CodexEventParser(now: { noon })
        _ = parser.parse(#"{"type":"thread.started","thread_id":"t","model":"m"}"#)
        let first = #"{"type":"turn.completed","usage":{"input_tokens":9,"cached_input_tokens":1,"output_tokens":4}}"#
        _ = parser.parse(first)
        _ = parser.parse(#"{"type":"turn.completed","usage":{"input_tokens":10,"cached_input_tokens":5,"output_tokens":7,"reasoning_output_tokens":3}}"#)
        guard case .usage(let usage) = parser.finish().first else { Issue.record("missing observation"); return }
        #expect(usage.observations.first?.model == "m")
        #expect(usage.observations.first?.counts == UsageCounts(input: 5, output: 7, cacheRead: 5, reasoning: 3))
        #expect(!usage.uncertain)
        #expect(parser.tokensSoFar.total == 17)
        _ = parser.parse(first)
        guard case .usage(let reset) = parser.finish().first else { Issue.record("missing reset"); return }
        #expect(reset.uncertain)
        #expect(parser.tokensSoFar.total == 13)
    }

    @Test func noModelAndMalformedSamplesKeepTheLastValidObservationIncomplete() throws {
        var parser = CodexEventParser(now: { noon })
        for line in try lines("codex-complete") { _ = parser.parse(line) }
        _ = parser.parse(#"{"type":"turn.completed","usage":{"input_tokens":1,"cached_input_tokens":3}}"#)
        _ = parser.parse(#"{"type":"turn.completed","usage":{"output_tokens":true}}"#)
        guard case .usage(let usage) = parser.finish().first else { Issue.record("missing observation"); return }
        #expect(usage.observations.first?.model == nil)
        #expect(!usage.complete && usage.uncertain)
        #expect(usage.tokens?.total == 1523)
        #expect(usage.calls == nil)
    }

    @Test func missingCacheSplitAndChangingModelDoNotInventAttribution() {
        var parser = CodexEventParser(now: { noon })
        _ = parser.parse(#"{"type":"turn.completed","model":"a","usage":{"input_tokens":5}}"#)
        _ = parser.parse(#"{"type":"turn.completed","model":"b","usage":{"input_tokens":6}}"#)
        guard case .usage(let usage) = parser.finish().first else { Issue.record("missing observation"); return }
        #expect(usage.uncertain)
        #expect(usage.observations.first?.model == nil)
        #expect(usage.observations.first?.counts == UsageCounts(inclusiveInput: 6))
        #expect(usage.tokens?.total == 6)
    }
}
