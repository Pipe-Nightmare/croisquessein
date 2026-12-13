import CroisquesseinKit
import CroisquesseinRemote
import Foundation
import Observation

/// Select the scene before creating the menu model: its initializer launches
/// the local service, registers login items and begins polling.
public enum MacMode {
    public static let key = "CroisquesseinRemote"
    public static func local<T>(remote: Bool, launch: () -> T) -> T? {
        remote ? nil : launch()
    }
}

enum RemoteText: String, CaseIterable {
    case fresh, stale, empty, sourceFailed, sourceStale, changeHost
    case title, host, name, address, port, enable, disable, enroll, revoke, code, copy, copied, close
    case remoteNext, localNext, remote, local, connect, update, status, idle, connecting, connected
    case refused, incompatible, unavailable, untrusted, storage, invalidAddress, enabled, disabled, pending, reload
    func text(_ bundle: Bundle = .module) -> String {
        bundle.localizedString(forKey: "remote." + rawValue, value: nil, table: "Remote")
    }
}

@MainActor @Observable
final class RemoteMode {
    private let storage: any CredentialStorage
    private let client: any StudioConnecting
    private(set) var status: RemoteText
    private(set) var host: String?
    private(set) var updated: Date?
    private let clock: any CroisquesseinClock
    private let reader: any StudioBoardReading
    private var enrollment: Enrollment?
    private(set) var board: RemoteBoardState?
    var pollID: UUID? { enrollment?.client }
    private var generation = 0

    init(storage: any CredentialStorage = KeychainStorage(account: "mac"),
         client: any StudioConnecting = StudioClient(), status: RemoteText = .idle,
         host: String? = nil, updated: Date? = nil,
         reader: any StudioBoardReading = StudioClient(), clock: any CroisquesseinClock = SystemClock()) {
        self.reader = reader
        self.clock = clock
        self.storage = storage
        self.client = client
        self.status = status
        self.host = host
        self.updated = updated
    }

    func disconnect() {
        generation += 1
        enrollment = nil
        board = nil
        host = nil
        updated = nil
        status = .idle
    }

    func watch(onRead: () -> Void = {}) async {
        while !Task.isCancelled, enrollment != nil {
            await refresh()
            onRead()
            do { try await clock.sleep(for: MainWindowModel.interval) } catch { return }
        }
    }

    func refresh() async {
        guard let enrollment else { return }
        generation += 1
        let request = generation
        do {
            let value = try await reader.board(enrollment)
            guard generation == request, !Task.isCancelled else { return }
            board = value
            host = value.host.name
            updated = clock.now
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

    func connect(code: String) async {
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
            updated = clock.now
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
