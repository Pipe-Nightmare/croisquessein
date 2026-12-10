import CroisquesseinKit
import Foundation

/// A login-item service that registers nothing. It reports the status a test sets, moves to
/// `statusAfterRegister` when registered and to `.notRegistered` when unregistered, and records
/// every call in order.
public final class FakeLoginRegistrar: LoginRegistrar, @unchecked Sendable {
    public enum Call: Equatable, Sendable {
        case register
        case unregister
        case openSystemSettings
        /// Not a registrar call: a test's boot-out closure records it, so the order shows.
        case bootOut
    }

    /// The error a failing registrar throws, with the system's kind of words.
    public struct Failure: Error, Equatable, LocalizedError {
        public var reason: String
        public init(_ reason: String) { self.reason = reason }
        public var errorDescription: String? { reason }
    }

    private let lock = NSLock()
    private var current: LoginItemStatus
    private var made: [Call] = []
    private let statusAfterRegister: LoginItemStatus
    private let registerError: Failure?
    private let unregisterError: Failure?

    public init(
        status: LoginItemStatus = .notRegistered, statusAfterRegister: LoginItemStatus = .enabled,
        registerError: Failure? = nil, unregisterError: Failure? = nil
    ) {
        current = status
        self.statusAfterRegister = statusAfterRegister
        self.registerError = registerError
        self.unregisterError = unregisterError
    }

    public var status: LoginItemStatus {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    /// Every call, oldest first.
    public var calls: [Call] { lock.withLock { made } }

    public func record(_ call: Call) {
        lock.withLock { made.append(call) }
    }

    public func register() throws {
        record(.register)
        if let registerError { throw registerError }
        status = statusAfterRegister
    }

    public func unregister() async throws {
        record(.unregister)
        if let unregisterError { throw unregisterError }
        status = .notRegistered
    }

    public func openSystemSettings() {
        record(.openSystemSettings)
    }
}
