import CroisquesseinTestSupport
import Darwin
import Foundation
import Testing
@testable import CroisquesseinKit

/// A stream file for the fake CLIs, in a fresh temporary folder.
private func stream(_ lines: [String]) throws -> URL {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("croisquessein-process-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("stream.jsonl")
    try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file)
    return file
}

/// The fake `claude` replaying `fixture`, with only the variables a bash script needs.
private func fakeClaude(_ fixture: URL, extra: [String: String] = [:]) -> ProcessRequest {
    ProcessRequest(
        executable: Repository.fixture("bin/claude"),
        environment: ["PATH": "/usr/bin:/bin", "CROISQUESSEIN_FIXTURE": fixture.path].merging(extra) { $1 })
}

@Suite struct ProcessRunnerTests {
    let runner = SystemProcessRunner()

    @Test func theFakeClaudeYieldsEachLineOfItsFixtureThenExitsZero() async throws {
        let lines = [#"{"type":"system"}"#, #"{"type":"assistant"}"#, #"{"type":"result"}"#]
        let result = try await runner.run(fakeClaude(try stream(lines)))
        #expect(result.lines == lines)
        #expect(result.exit == ProcessExit(.exited(0)))
    }

    @Test func eachChildLeadsItsOwnProcessGroup() async throws {
        let process = try runner.start(fakeClaude(try stream(["one"])))
        #expect(process.processGroup == process.processID)
        #expect(process.processGroup != getpgrp())
        _ = await process.exit()

        // Asked from inside, the child agrees: its group is its own pid, not the test's group.
        let report = try await runner.run(ProcessRequest(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "echo $$; /bin/ps -o pgid= -p $$"]))
        let numbers = report.lines.compactMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
        #expect(numbers.count == 2)
        #expect(numbers.first == numbers.last)
        #expect(numbers.last != getpgrp())
    }

    @Test func aNonZeroExitAndItsStandardErrorAreCaptured() async throws {
        let result = try await runner.run(fakeClaude(try stream([
            #"{"type":"system"}"#, "#stderr rate limited", "#stderr try later", "#exit 3", "never printed",
        ])))
        #expect(result.lines == [#"{"type":"system"}"#])
        #expect(result.exit == ProcessExit(.exited(3), stderr: "rate limited\ntry later"))
        #expect(!result.exit.succeeded)
    }

    @Test func theChildEnvironmentIsExactlyWhatWasPassed() async throws {
        #expect(ProcessInfo.processInfo.environment["HOME"] != nil)
        let result = try await runner.run(ProcessRequest(
            executable: URL(fileURLWithPath: "/usr/bin/env"),
            environment: ["CROISQUESSEIN_ONLY": "1", "LANG": "C"]))
        #expect(result.lines == ["CROISQUESSEIN_ONLY=1", "LANG=C"])

        let none = try await runner.run(ProcessRequest(executable: URL(fileURLWithPath: "/usr/bin/env")))
        #expect(none.lines.isEmpty)

        let fake = try await runner.run(fakeClaude(try stream(["#env HOME CROISQUESSEIN_ONLY"]), extra: ["CROISQUESSEIN_ONLY": "yes"]))
        #expect(fake.lines == ["HOME unset", "CROISQUESSEIN_ONLY=yes"])
    }

    @Test func aMissingExecutableFailsToStartNamingIt() throws {
        let missing = URL(fileURLWithPath: "/nonexistent/croisquessein/claude")
        #expect(throws: ProcessRunnerError.couldNotStart(path: missing.path, reason: "No such file or directory")) {
            try runner.start(ProcessRequest(executable: missing))
        }
    }

    @Test func aSignalReachesTheChildsGroup() async throws {
        let process = try runner.start(ProcessRequest(
            executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"]))
        process.signal(SIGTERM)
        #expect(await process.exit() == ProcessExit(.signalled(SIGTERM)))
        process.signal(SIGTERM) // reaped: never sent again, so a reused pid is safe
    }

    @Test func theChildRunsInTheRequestedFolder() async throws {
        let folder = try stream([]).deletingLastPathComponent()
        let real = try #require(realpath(folder.path, nil).map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        })
        let result = try await runner.run(ProcessRequest(
            executable: URL(fileURLWithPath: "/bin/pwd"), arguments: ["-P"], workingDirectory: folder))
        #expect(result.lines == [real])
    }

    @Test func theFakeRunnerRecordsRequestsAndEndsAHungChildWhenSignalled() async throws {
        let fake = FakeProcessRunner { _ in .init(lines: ["started"], ending: .hangs) }
        let request = ProcessRequest(executable: URL(fileURLWithPath: "/bin/claude"), arguments: ["-p"])
        let process = try fake.start(request)
        process.signal(SIGINT)
        var lines: [String] = []
        for await line in process.lines { lines.append(line) }
        #expect(lines == ["started"])
        #expect(await process.exit() == ProcessExit(.signalled(SIGINT)))
        #expect(fake.requests == [request])
        #expect(fake.signals.map(\.signal) == [SIGINT])
    }
}
