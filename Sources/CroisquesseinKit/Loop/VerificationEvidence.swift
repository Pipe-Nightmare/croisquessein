import CryptoKit
import Foundation

/// The repository supplies the command identity and the exact proof it requires.
/// The policy permitting reuse is evaluated by the caller on every request.
struct GateKey: Codable, Equatable, Sendable {
    var repository, tree, command, plan, destination, toolchain, configuration: String
    var stages: [String]
    var suites: [String]

    var configured: Bool {
        !stages.isEmpty && ([repository, tree, command, plan, destination, toolchain, configuration]
            + stages + suites).allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

/// The adapter receives this identity before launch. Even a crash between the launch
/// and its first status publication leaves an address that can only be observed.
struct GateTicket: Codable, Equatable, Sendable {
    let id: UUID
    let key: GateKey
    let folder: URL

    var status: URL { folder.appendingPathComponent("\(id).json") }
    var log: URL { folder.appendingPathComponent("\(id).log") }

    func read() -> GateReport? {
        guard let data = try? Data(contentsOf: status),
              let report = try? JSONDecoder().decode(GateReport.self, from: data),
              report.ticket == id, report.key == key else { return nil }
        return report
    }

    func logDigest() -> Data? {
        guard let file = try? FileHandle(forReadingFrom: log) else { return nil }
        defer { try? file.close() }
        var hash = SHA256()
        do {
            guard let first = try file.read(upToCount: 65536), !first.isEmpty else { return nil }
            hash.update(data: first)
            while let part = try file.read(upToCount: 65536), !part.isEmpty { hash.update(data: part) }
            return Data(hash.finalize())
        } catch { return nil }
    }
}

struct GateReport: Codable, Equatable, Sendable {
    let ticket: UUID
    let key: GateKey
    var state: State
    var exit: Int?
    var stages: [String: Bool] = [:]
    var tests: [String: Int] = [:]
    var firstDiagnostic: String?

    enum State: String, Codable { case running, finished, timedOut }

    var verdict: GateVerdict {
        if state == .running { return .pending }
        guard state == .finished, let exit else { return .inconclusive }
        if exit != 0 || stages.values.contains(false) { return .failed(firstDiagnostic) }
        guard key.stages.allSatisfy({ stages[$0] == true }),
              key.suites.allSatisfy({ tests[$0, default: 0] > 0 }) else { return .inconclusive }
        return .passed
    }
}

enum GateVerdict: Equatable, Sendable {
    case pending, inconclusive, failed(String?), passed
}

struct GateEvidence: Codable, Equatable, Sendable {
    let ticket: GateTicket
    var report: GateReport?
    var digest: Data?

    func verdict(permitsPass: Bool) -> GateVerdict {
        guard let report else { return .inconclusive }
        if report.state == .running { return .pending }
        guard let digest, ticket.logDigest() == digest else { return .inconclusive }
        if report.verdict == .passed && !permitsPass { return .inconclusive }
        return report.verdict
    }
}

struct DirectGate: Sendable {
    let key: GateKey
    let folder: URL
    let permitsReuse: Bool
    let launch: @Sendable (GateTicket) async throws -> Void
}
