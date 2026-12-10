import CroisquesseinKit
import Foundation

/// A process runner that starts nothing. Each request gets the script `respond` returns for it;
/// every request and every signal is recorded for the test to read.
public final class FakeProcessRunner: ProcessRunner, @unchecked Sendable {
    /// What one fake child does: print `lines`, then end as `ending` says.
    public struct Script: Sendable {
        public enum Ending: Sendable {
            /// It ends on its own like this.
            case exits(ProcessExit)
            /// It keeps running until it is signalled, as a hung CLI would.
            case hangs
            /// Starting it fails, as `posix_spawn` would for a missing file.
            case cannotStart
        }

        public var lines: [String]
        public var ending: Ending

        public init(lines: [String] = [], ending: Ending = .exits(ProcessExit(.exited(0)))) {
            self.lines = lines
            self.ending = ending
        }

        /// Prints `lines` and exits with `status`, with `stderr` on standard error.
        public static func exits(_ status: Int32, lines: [String] = [], stderr: String = "") -> Script {
            Script(lines: lines, ending: .exits(ProcessExit(.exited(status), stderr: stderr)))
        }
    }

    private let lock = NSLock()
    private let respond: @Sendable (ProcessRequest) -> Script
    private var started: [ProcessRequest] = []
    private var sent: [(group: Int32, signal: Int32)] = []
    private var nextID: Int32 = 90_000

    public init(_ respond: @escaping @Sendable (ProcessRequest) -> Script) {
        self.respond = respond
    }

    /// Every request, in the order it was started.
    public var requests: [ProcessRequest] { lock.withLock { started } }

    /// Every signal sent, with the process group it was sent to.
    public var signals: [(group: Int32, signal: Int32)] { lock.withLock { sent } }

    public func start(_ request: ProcessRequest) throws -> RunningProcess {
        let script = respond(request)
        let id: Int32 = lock.withLock {
            started.append(request)
            nextID += 1
            return nextID
        }
        let (lines, continuation) = AsyncStream.makeStream(of: String.self)
        script.lines.forEach { continuation.yield($0) }
        let exit = ProcessExitPromise()
        switch script.ending {
        case .exits(let ending):
            continuation.finish()
            exit.resolve(ending)
        case .hangs:
            break
        case .cannotStart:
            throw ProcessRunnerError.couldNotStart(path: request.executable.path, reason: "No such file or directory")
        }
        return RunningProcess(
            processID: id, processGroup: id, lines: lines,
            exit: { await exit.value() },
            signal: { signal in
                self.record(signal, to: id)
                guard exit.current == nil else { return }
                continuation.finish()
                exit.resolve(ProcessExit(.signalled(signal)))
            })
    }

    private func record(_ signal: Int32, to group: Int32) {
        lock.withLock { sent.append((group, signal)) }
    }
}
