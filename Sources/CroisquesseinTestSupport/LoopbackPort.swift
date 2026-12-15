import Darwin

/// A loopback TCP port no socket holds, for a fixture Studio to listen on (B-17).
///
/// A random pick from 49152–65535 is a pick from the range macOS hands out for every outgoing
/// connection, so on a busy test run it can be a port some socket already holds. The Studio's
/// listener then fails with "Address already in use" and never becomes ready. Here the kernel
/// chooses: it binds port 0 on 127.0.0.1, which only ever yields a port nothing holds, reads the
/// port back and releases it for the listener to take.
public enum LoopbackPort {
    public static func free() -> UInt16 {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        precondition(socket >= 0, "socket failed: \(errno)")
        defer { close(socket) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socket, $0, length) == 0 && getsockname(socket, $0, &length) == 0
            }
        }
        precondition(bound, "could not bind a loopback port: \(errno)")
        return UInt16(bigEndian: address.sin_port)
    }
}
