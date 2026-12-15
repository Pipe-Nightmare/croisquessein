import CroisquesseinRemote
import Foundation
import Observation

package enum RemoteText: String, CaseIterable {
    case details, dependents
    case fresh, stale, empty, sourceFailed, sourceStale, changeHost, view
    case title, host, name, address, port, enable, disable, enroll, revoke, code, copy, copied, close
    case remoteNext, localNext, remote, local, connect, update, status, idle, connecting, connected
    case refused, incompatible, unavailable, untrusted, storage, invalidAddress, enabled, disabled, pending, reload
    package func text(_ bundle: Bundle? = nil) -> String {
        (bundle ?? .module).localizedString(forKey: "remote." + rawValue, value: nil, table: "Remote")
    }
}

@MainActor @Observable
package final class RemoteMode {
    private let storage: any CredentialStorage
    private let client: any StudioConnecting
    package private(set) var status: RemoteText
    package private(set) var host: String?
    package private(set) var updated: Date?
    private let now: () -> Date
    private let pause: () async throws -> Void
    private let reader: any StudioBoardReading
    private var enrollment: Enrollment?
    package private(set) var board: RemoteBoardState?
    /// Read beside the Board when the reader also reads sessions, as `StudioClient` does.
    package private(set) var sessions: RemoteSessionsState?
    /// Read beside the Board when the reader also reads accounts, as `StudioClient` does.
    package private(set) var accounts: RemoteAccountsState?
    package var pollID: UUID? { enrollment?.client }
    private var generation = 0

    package init(storage: any CredentialStorage = KeychainStorage(account: "mac"),
                 client: any StudioConnecting = StudioClient(), status: RemoteText = .idle,
                 host: String? = nil, updated: Date? = nil,
                 reader: any StudioBoardReading = StudioClient(), now: @escaping () -> Date = Date.init,
                 pause: @escaping () async throws -> Void = { try await Task.sleep(for: .seconds(2)) }) {
        self.reader = reader
        self.now = now
        self.pause = pause
        self.storage = storage
        self.client = client
        self.status = status
        self.host = host
        self.updated = updated
    }

    package func disconnect() {
        generation += 1
        enrollment = nil
        board = nil
        sessions = nil
        accounts = nil
        host = nil
        updated = nil
        status = .idle
    }

    package func watch(onRead: () -> Void = {}) async {
        while !Task.isCancelled, enrollment != nil {
            await refresh()
            onRead()
            do { try await pause() } catch { return }
        }
    }

    package func refresh() async {
        guard let enrollment else { return }
        generation += 1
        let request = generation
        do {
            let value = try await reader.board(enrollment)
            let active = try await (reader as? any StudioSessionsReading)?.sessions(enrollment)
            let capacity = try await (reader as? any StudioAccountsReading)?.accounts(enrollment)
            guard generation == request, !Task.isCancelled else { return }
            board = value
            sessions = active
            accounts = capacity
            host = value.host.name
            updated = now()
            status = .connected
        } catch {
            guard generation == request, !Task.isCancelled else { return }
            if error as? RemoteFailure == .unavailable {
                status = board == nil ? .unavailable : .stale
            } else {
                disconnect()
                failed(error)
            }
        }
    }

    package func connect(code: String) async {
        disconnect()
        let request = generation
        status = .connecting
        do {
            let enrollment: Enrollment
            if code.isEmpty {
                guard let saved = try storage.read() else { status = .idle; return }
                enrollment = try JSONDecoder().decode(Enrollment.self, from: saved)
            } else {
                enrollment = try Enrollment(code: code)
            }
            let identity = try await client.connect(enrollment)
            guard generation == request else { return }
            if !code.isEmpty { try storage.write(JSONEncoder().encode(enrollment)) }
            host = identity.name
            self.enrollment = enrollment
            updated = now()
            status = .connected
        } catch {
            guard generation == request else { return }
            failed(error)
        }
    }

    private func failed(_ error: Error) {
        switch error as? RemoteFailure {
        case .refused: status = .refused
        case .incompatible: status = .incompatible
        case .untrusted: status = .untrusted
        case .storage: status = .storage
        case .invalidAddress: status = .invalidAddress
        default: status = .unavailable
        }
    }
}
