import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

private let utc = TimeZone(identifier: "UTC")!
/// 2026-12-10T12:00:00Z.
private let noon = Date(timeIntervalSince1970: 1_796_904_000)

/// Every event a fixture stream gives, parsed line by line as the adapter reads it, then the
/// session's exit.
private func parse(_ stream: String, exit: SessionExit = SessionExit(status: 0)) throws -> [SessionEvent] {
    let text = try String(contentsOf: Repository.fixture("streams/\(stream).jsonl"), encoding: .utf8)
    return parse(lines: text.components(separatedBy: "\n").filter { !$0.hasPrefix("#") }, exit: exit)
}

private func parse(lines: [String], exit: SessionExit = SessionExit(status: 0)) -> [SessionEvent] {
    var parser = ClaudeStreamParser(timeZone: utc, now: { noon })
    return lines.flatMap { parser.parse($0) } + parser.finish() + [.exit(exit)]
}

private let adapter = ClaudeAdapter(
    executable: URL(fileURLWithPath: "/nonexistent/claude"), runner: FakeProcessRunner { _ in .exits(0) },
    clock: ManualClock(now: noon), environment: [:], timeZone: utc)

@Suite struct ClaudeStreamParserTests {
    @Test func theCompleteStreamGivesItsMessagesToolCallsSummedTokensAndCompleted() throws {
        let events = try parse("claude-complete")
        let messages = events.compactMap { event -> String? in
            if case .message(let text) = event { return text }
            return nil
        }
        #expect(messages == ["I'll read the README first.", "Adding the greeting.", "Done: README.md now greets the reader."])
        let tools = events.compactMap { event -> String? in
            if case .toolCall(_, let name, _) = event { return name }
            return nil
        }
        #expect(tools == ["Read", "Edit"])
        #expect(events.contains(.toolCall(id: "toolu_01", name: "Read", arguments: #"{"file_path":"README.md"}"#)))
        #expect(events.first == .started(session: "fixture-session-1", model: "claude-fixture-1"))
        // modelUsage, summed over both models: 150+40 input, 105+8 output.
        #expect(events.contains(.tokens(TokenCounts(input: 190, output: 113, cacheWrite: 400, cacheRead: 820))))
        #expect(!events.contains { if case .raw = $0 { true } else { false } })
        #expect(adapter.classifyExit(events, stopRequested: false) == .completed)
    }

    @Test func theLimitStreamGivesLimitReachedWithTheStatedResetAsAnAbsoluteTime() throws {
        let events = try parse("claude-limit", exit: SessionExit(status: 1))
        let resetsAt = Date(timeIntervalSince1970: 1_796_917_500) // 2026-12-10T15:45:00Z
        #expect(events.contains(.limit(LimitNotice(text: "You've hit your session limit · resets 3:45pm", resetsAt: resetsAt))))
        // The result repeats the message's notice; it is reported once.
        let notices = events.filter { if case .limit = $0 { true } else { false } }
        #expect(notices.count == 2)
        #expect(adapter.classifyExit(events, stopRequested: false) == .limitReached(resetsAt: resetsAt))
    }

    @Test func aStatedResetIsTheNextSuchTimeAfterNow() {
        let afternoon = ClaudeStreamParser.resetTime(in: "resets 3:45pm", after: noon, timeZone: utc)
        #expect(afternoon == noon.addingTimeInterval(3 * 3600 + 45 * 60))
        let morning = ClaudeStreamParser.resetTime(in: "resets 9am", after: noon, timeZone: utc)
        #expect(morning == noon.addingTimeInterval(21 * 3600)) // tomorrow 09:00
        // 2026-12-10 is a Thursday; the next Monday midnight is the 14th.
        let weekly = ClaudeStreamParser.resetTime(in: "You've hit your weekly limit · resets Mon 12:00am", after: noon, timeZone: utc)
        #expect(weekly == Date(timeIntervalSince1970: 1_797_206_400))
        #expect(ClaudeStreamParser.resetTime(in: "You've hit your session limit", after: noon, timeZone: utc) == nil)
    }

    @Test func aCurlyApostropheStillMatches() {
        var parser = ClaudeStreamParser(timeZone: utc, now: { noon })
        let line = #"{"type":"assistant","message":{"id":"m","content":[{"type":"text","text":"You’ve hit your Opus limit · resets 3:45pm"}]}}"#
        #expect(parser.parse(line).contains { if case .limit = $0 { true } else { false } })
    }

    @Test func theCrashStreamGivesCrashedAndKeepsThePartialLineRaw() throws {
        let events = try parse("claude-crash", exit: SessionExit(signal: 9))
        let partial = #"{"type":"assistant","session_id":"fixture-session-3","parent_tool_use_id":null,"uuid":"u-24","message":{"id":"msg_22","type":"message","role":"assistant","content":[{"type":"te"#
        #expect(events.contains(.raw(partial)))
        #expect(events.contains(.message("Starting on the change.")))
        #expect(adapter.classifyExit(events, stopRequested: false) == .crashed(reason: "ended by signal 9"))
        // The same output ending on its own, with no result, is a crash too.
        let unsignalled = try parse("claude-crash", exit: SessionExit(status: 0))
        #expect(adapter.classifyExit(unsignalled, stopRequested: false) == .crashed(reason: "output stopped mid-line"))
    }

    @Test func anUnknownEventTypeIsKeptRawInOrder() {
        let unknown = #"{"type":"tool_progress","tool_use_id":"toolu_01","tool_name":"Read","elapsed_time_seconds":30}"#
        let notJSON = "Waiting for background work to finish"
        let events = parse(lines: [
            #"{"type":"system","subtype":"init","session_id":"s","model":"m"}"#,
            unknown,
            #"{"type":"assistant","message":{"id":"m1","content":[{"type":"text","text":"hello"}]}}"#,
            notJSON,
            #"{"type":"system","subtype":"api_retry","attempt":1}"#,
        ])
        #expect(Array(events.prefix(5)) == [
            .started(session: "s", model: "m"), .raw(unknown), .message("hello"), .raw(notJSON),
            .raw(#"{"type":"system","subtype":"api_retry","attempt":1}"#),
        ])
    }

    @Test func aNonZeroExitWithNoLimitTextGivesFailed() {
        let events = parse(
            lines: [#"{"type":"system","subtype":"init","session_id":"s","model":"m"}"#],
            exit: SessionExit(status: 1, stderr: "Error: Invalid API key"))
        #expect(adapter.classifyExit(events, stopRequested: false) == .failed(reason: "exit status 1: Error: Invalid API key"))
        let errorResult = parse(lines: [#"{"type":"result","subtype":"error_max_turns","is_error":true,"errors":["Reached maximum number of turns"]}"#],
                                exit: SessionExit(status: 1))
        #expect(adapter.classifyExit(errorResult, stopRequested: false) == .failed(reason: "Reached maximum number of turns"))
    }

    @Test func aLimitOnStandardErrorIsLimitReached() {
        let events = parse(lines: [], exit: SessionExit(status: 1, stderr: "You've hit your weekly limit · resets Mon 12:00am"))
        #expect(adapter.classifyExit(events, stopRequested: false) == .limitReached(resetsAt: Date(timeIntervalSince1970: 1_797_206_400)))
    }

    @Test func aStopCroisquesseinAskedForIsKilled() throws {
        let events = try parse("claude-crash", exit: SessionExit(signal: 2))
        #expect(adapter.classifyExit(events, stopRequested: true) == .killed)
        let finished = try parse("claude-complete")
        #expect(adapter.classifyExit(finished, stopRequested: true) == .completed)
    }

    @Test func withoutAResultTokensAreSummedOverMessagesLastLineWinning() {
        let events = parse(lines: [
            #"{"type":"assistant","message":{"id":"a","content":[{"type":"text","text":"x"}],"usage":{"input_tokens":5,"output_tokens":1}}}"#,
            #"{"type":"assistant","message":{"id":"a","content":[],"usage":{"input_tokens":5,"output_tokens":7}}}"#,
            #"{"type":"assistant","message":{"id":"b","content":[{"type":"text","text":"y"}],"usage":{"input_tokens":2,"output_tokens":3}}}"#,
        ])
        #expect(events.contains(.tokens(TokenCounts(input: 7, output: 10))))
    }

    @Test func eventsRoundTripThroughTheirExportEncoding() throws {
        let events = try parse("claude-limit", exit: SessionExit(status: 1, stderr: "x"))
        let encoder = JSONEncoder()
        let data = try encoder.encode(events)
        #expect(try JSONDecoder().decode([SessionEvent].self, from: data) == events)
        let exit = ExitClass.limitReached(resetsAt: noon)
        #expect(try JSONDecoder().decode(ExitClass.self, from: encoder.encode(exit)) == exit)
    }
}

extension ClaudeStreamParserTests {
    @Test func modelAggregatesReplaceRepeatedBlocksAndKeepOneObservedCall() throws {
        var parser = ClaudeStreamParser(now: { noon })
        let line = #"{"type":"assistant","message":{"id":"m","model":"big","usage":{"input_tokens":4,"output_tokens":3}}}"#
        _ = parser.parse(line)
        _ = parser.parse(line)
        #expect(parser.tokensSoFar.total == 7)
        _ = parser.parse(#"{"type":"result","modelUsage":{"big":{"inputTokens":4,"outputTokens":3},"small":{"inputTokens":1,"outputTokens":2}}}"#)
        guard case .usage(let usage) = parser.finish().first else { Issue.record("missing observations"); return }
        #expect(usage.source == .claudeModels)
        #expect(usage.calls == 1)
        #expect(usage.observations.map(\.model) == ["big", "small"])
        #expect(usage.observations.map(\.counts.calls) == [1, nil])
        #expect(parser.tokensSoFar.total == 10)
        #expect(!usage.complete)
    }

    @Test func unidentifiedMessagesNeverFabricateCallsOrOverrideAReportedTotal() {
        var parser = ClaudeStreamParser(now: { noon })
        _ = parser.parse(#"{"type":"assistant","message":{"usage":{"input_tokens":3}}}"#)
        _ = parser.parse(#"{"type":"result","usage":{"input_tokens":3,"output_tokens":2}}"#)
        guard case .usage(let usage) = parser.finish().first else { Issue.record("missing observation"); return }
        #expect(usage.calls == nil)
        #expect(usage.source == .claudeResult)
        #expect(usage.uncertain)
        #expect(usage.tokens?.total == 5)
    }
}
