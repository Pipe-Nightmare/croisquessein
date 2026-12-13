import Darwin
import Foundation

/// A process group leader's identity from the kernel. The process start time's full precision
/// matters because macOS can reuse a pid. The path is the actual image (an interpreter for scripts).
struct SessionProcessIdentity: Codable, Equatable, Sendable {
    let group: Int32
    let startedSeconds: UInt64
    let startedMicroseconds: UInt64
    let executable: String

    static func read(group: Int32) -> Self? {
        guard group > 1, let before = info(group) else { return nil }
        var path = [UInt8](repeating: 0, count: 4096)
        let capacity = UInt32(path.count)
        guard proc_pidpath(group, &path, capacity) > 0, let after = info(group),
              before.pbi_start_tvsec == after.pbi_start_tvsec,
              before.pbi_start_tvusec == after.pbi_start_tvusec else { return nil }
        return Self(
            group: group, startedSeconds: after.pbi_start_tvsec, startedMicroseconds: after.pbi_start_tvusec,
            executable: String(decoding: path.prefix { $0 != 0 }, as: UTF8.self))
    }

    private static func info(_ group: Int32) -> proc_bsdinfo? {
        var entry = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(group, PROC_PIDTBSDINFO, 0, &entry, size) == size,
              entry.pbi_pid == UInt32(group), entry.pbi_pgid == UInt32(group),
              entry.pbi_status != SZOMB else { return nil }
        return entry
    }

    /// While the launching agent still owns the child, an exec can change its image without
    /// changing the group or start time. Recovery itself never refreshes a stored identity.
    func refreshedWhileOwned() -> Self? {
        guard let current = Self.read(group: group), startedSeconds == current.startedSeconds,
              startedMicroseconds == current.startedMicroseconds, executable != current.executable else { return nil }
        return current
    }

    /// Uses one signal after revalidating all fields. Once the leader has gone, recovery cannot
    /// prove the group still belongs to this session and won't send a later escalation.
    func stopIfMatching() throws -> Bool {
        guard group != getpgrp(), Self.read(group: group) == self else { return false }
        if kill(-group, SIGKILL) == 0 { return true }
        let code = errno
        if code == ESRCH { return false }
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
