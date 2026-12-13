import Darwin
import Foundation

/// One command to start: the executable, its arguments and its whole environment.
///
/// `environment` is exactly what the child gets. Nothing is inherited from Croisquessein's own
/// process, so a token in the app's environment can never reach a CLI by accident.
public struct ProcessRequest: Equatable, Sendable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]
    /// The child's working folder, or nil for Croisquessein's own.
    public var workingDirectory: URL?
    public var standardInput: Data?
    var tracksSessionIdentity = false

    public init(
        executable: URL, arguments: [String] = [], environment: [String: String] = [:],
        workingDirectory: URL? = nil, standardInput: Data? = nil
    ) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.workingDirectory = workingDirectory
        self.standardInput = standardInput
    }
}

/// How a child ended, with everything it wrote to standard error.
public struct ProcessExit: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// It exited with this status.
        case exited(Int32)
        /// A signal ended it.
        case signalled(Int32)
    }

    public var reason: Reason
    public var stderr: String

    public init(_ reason: Reason, stderr: String = "") {
        self.reason = reason
        self.stderr = stderr
    }

    public var succeeded: Bool { reason == .exited(0) }
}

/// A started child. Standard output arrives line by line in `lines`; `exit()` waits for it to end.
/// The child leads its own process group, so `signal(_:)` reaches it and everything it started.
public struct RunningProcess: Sendable {
    public let processID: Int32
    /// The child's process group. Never Croisquessein's own.
    public let processGroup: Int32
    /// Standard output, one line at a time without its newline. Ends when the child closes it.
    public let lines: AsyncStream<String>
    private(set) var sessionIdentity: SessionProcessIdentity?
    private let waitForExit: @Sendable () async -> ProcessExit
    private let sendSignal: @Sendable (Int32) -> Void

    public init(
        processID: Int32, processGroup: Int32, lines: AsyncStream<String>,
        exit: @escaping @Sendable () async -> ProcessExit, signal: @escaping @Sendable (Int32) -> Void
    ) {
        self.processID = processID
        self.processGroup = processGroup
        self.lines = lines
        self.waitForExit = exit
        self.sendSignal = signal
    }

    fileprivate func recording(_ identity: SessionProcessIdentity?) -> Self {
        var process = self
        process.sessionIdentity = identity
        return process
    }

    /// Waits until the child has ended and both its output streams are closed.
    public func exit() async -> ProcessExit { await waitForExit() }

    /// Sends `signal` to the child's whole process group, until the child has been reaped.
    public func signal(_ signal: Int32) { sendSignal(signal) }
}

/// Everything a finished child printed, and how it ended.
public struct ProcessResult: Equatable, Sendable {
    public var lines: [String]
    public var exit: ProcessExit
}

public enum ProcessRunnerError: Error, Equatable, CustomStringConvertible {
    /// The executable could not be started: `posix_spawn` failed with this error.
    case couldNotStart(path: String, reason: String)

    public var description: String {
        switch self {
        case .couldNotStart(let path, let reason): "could not start \(path): \(reason)"
        }
    }
}

/// The seam every external command goes through (SPEC.md, Integration). Adapters take a runner,
/// so tests hand them a `FakeProcessRunner` or point the system one at the fake CLIs in
/// `Tests/Fixtures/bin`.
public protocol ProcessRunner: Sendable {
    func start(_ request: ProcessRequest) throws -> RunningProcess
}

extension ProcessRunner {
    /// Starts `request`, reads every line and waits for it to end.
    public func run(_ request: ProcessRequest) async throws -> ProcessResult {
        let process = try start(request)
        var lines: [String] = []
        for await line in process.lines { lines.append(line) }
        return ProcessResult(lines: lines, exit: await process.exit())
    }
}

/// Starts real processes with `posix_spawn`, each in a new process group of its own, with only
/// the environment the request names, optional input bytes (otherwise `/dev/null`) and no
/// other inherited file descriptors.
public struct SystemProcessRunner: ProcessRunner {
    public init() {}

    public func start(_ request: ProcessRequest) throws -> RunningProcess {
        let path = request.executable.path
        let input = try request.standardInput.map { _ in try Self.inputPipe(path) }
        var writerHandedOff = false
        defer {
            if let input {
                close(input[0])
                if !writerHandedOff { close(input[1]) }
            }
        }

        let out = try Self.pipe(path)
        let err: [Int32]
        do { err = try Self.pipe(path) } catch {
            out.forEach { close($0) }
            throw error
        }
        defer {
            // The child holds its own copies of the write ends.
            close(out[1])
            close(err[1])
        }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        if let input {
            posix_spawn_file_actions_adddup2(&actions, input[0], 0)
        } else {
            posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        }
        posix_spawn_file_actions_adddup2(&actions, out[1], 1)
        posix_spawn_file_actions_adddup2(&actions, err[1], 2)
        if let folder = request.workingDirectory {
            posix_spawn_file_actions_addchdir_np(&actions, folder.path)
        }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Group 0: the child leads a new group whose id is its own pid. CLOEXEC_DEFAULT (Apple's)
        // passes on only the descriptors named above.
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT
        posix_spawnattr_setflags(&attributes, Int16(flags))
        posix_spawnattr_setpgroup(&attributes, 0)
        var defaults = sigset_t()
        sigfillset(&defaults)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var mask = sigset_t()
        sigemptyset(&mask)
        posix_spawnattr_setsigmask(&attributes, &mask)

        let argv = ([path] + request.arguments).map { strdup($0) } + [nil]
        let envp = request.environment.sorted { $0.key < $1.key }.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        var pid: pid_t = 0
        let code = posix_spawn(&pid, path, &actions, &attributes, argv, envp)
        guard code == 0 else {
            close(out[0])
            close(err[0])
            throw ProcessRunnerError.couldNotStart(path: path, reason: String(cString: strerror(code)))
        }

        if let bytes = request.standardInput, let input {
            let fd = input[1]
            writerHandedOff = true
            // A command can write output before consuming input. Drain both output streams
            // while feeding the request, and tolerate a child that closes stdin early.
            Thread.detachNewThread { Self.writeInput(bytes, to: fd) }
        }

        let child = pid
        // Read before starting the waiter so even a very short-lived child cannot be reaped
        // and have its pid reused before we take its identity.
        let identity = request.tracksSessionIdentity ? SessionProcessIdentity.read(group: child) : nil
        let state = ChildState(pid: child)
        let (lines, continuation) = AsyncStream.makeStream(of: String.self)
        let stderr = OutputBuffer()
        let readers = DispatchGroup()
        readers.enter()
        readers.enter()
        let stdoutFD = out[0]
        let stderrFD = err[0]
        Thread.detachNewThread {
            Self.readLines(from: stdoutFD) { continuation.yield($0) }
            continuation.finish()
            readers.leave()
        }
        Thread.detachNewThread {
            Self.readLines(from: stderrFD) { stderr.append($0) }
            readers.leave()
        }
        Thread.detachNewThread {
            let reason = Self.reap(child)
            state.markReaped()
            readers.wait()
            state.exit.resolve(ProcessExit(reason, stderr: stderr.text))
        }
        return RunningProcess(
            processID: child, processGroup: child, lines: lines,
            exit: { await state.exit.value() },
            signal: { state.signal($0) }).recording(identity)
    }

    private static func pipe(_ path: String) throws -> [Int32] {
        var fds: [Int32] = [0, 0]
        guard Darwin.pipe(&fds) == 0 else {
            throw ProcessRunnerError.couldNotStart(path: path, reason: String(cString: strerror(errno)))
        }
        // Keep the parent's ends out of any other child started at the same moment.
        fds.forEach { _ = fcntl($0, F_SETFD, FD_CLOEXEC) }
        return fds
    }

    private static func inputPipe(_ path: String) throws -> [Int32] {
        let fds = try pipe(path)
        guard fcntl(fds[1], F_SETNOSIGPIPE, 1) != -1 else {
            let reason = String(cString: strerror(errno))
            fds.forEach { close($0) }
            throw ProcessRunnerError.couldNotStart(path: path, reason: reason)
        }
        return fds
    }

    private static func writeInput(_ data: Data, to fd: Int32) {
        defer { close(fd) }
        data.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let count = write(fd, start + offset, bytes.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return }
                offset += count
            }
        }
    }

    /// Reads `fd` to its end, handing over each line without its newline, then closes it.
    private static func readLines(from fd: Int32, _ emit: (String) -> Void) {
        defer { close(fd) }
        var pending = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            pending.append(contentsOf: buffer[0..<count])
            while let newline = pending.firstIndex(of: 0x0A) {
                emit(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
                pending.removeSubrange(pending.startIndex...newline)
            }
        }
        if !pending.isEmpty { emit(String(decoding: pending, as: UTF8.self)) }
    }

    private static func reap(_ pid: pid_t) -> ProcessExit.Reason {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 {
            guard errno == EINTR else { return .exited(-1) }
        }
        let signal = status & 0x7F
        return signal == 0 ? .exited((status >> 8) & 0xFF) : .signalled(signal)
    }
}

/// A child's lifetime: whether it has been reaped (after which its id may be reused, so it is
/// never signalled again) and its exit, once known.
private final class ChildState: @unchecked Sendable {
    let pid: pid_t
    let exit = ProcessExitPromise()
    private let lock = NSLock()
    private var reaped = false

    init(pid: pid_t) { self.pid = pid }

    func markReaped() {
        lock.withLock { reaped = true }
    }

    func signal(_ signal: Int32) {
        lock.withLock {
            guard !reaped else { return }
            _ = kill(-pid, signal)
        }
    }
}

/// Standard error, collected line by line.
private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) {
        lock.withLock { lines.append(line) }
    }

    var text: String { lock.withLock { lines.joined(separator: "\n") } }
}

/// A process exit that is set once and awaited by any number of callers.
public final class ProcessExitPromise: @unchecked Sendable {
    private let lock = NSLock()
    private var result: ProcessExit?
    private var waiters: [CheckedContinuation<ProcessExit, Never>] = []

    public init() {}

    /// Sets the exit and wakes every waiter. Later calls are ignored.
    public func resolve(_ exit: ProcessExit) {
        let waiting: [CheckedContinuation<ProcessExit, Never>] = lock.withLock {
            guard result == nil else { return [] }
            result = exit
            defer { waiters = [] }
            return waiters
        }
        waiting.forEach { $0.resume(returning: exit) }
    }

    /// The exit, waiting for it if it is not set yet.
    public func value() async -> ProcessExit {
        await withCheckedContinuation { continuation in
            let ready: ProcessExit? = lock.withLock {
                if let result { return result }
                waiters.append(continuation)
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }

    /// The exit if it is already set.
    public var current: ProcessExit? { lock.withLock { result } }
}
