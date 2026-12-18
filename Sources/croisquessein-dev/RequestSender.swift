// The request plumbing `service` and `agent` share: decode one `ServiceRequest` from a file, send it through a
// `ServiceClient` exactly as the window would, and write the answer.
import CroisquesseinKit
import Foundation

enum RequestSender {
    /// Why a request file could not be used, with the command's exit status for it.
    struct Failure: Error {
        let message: String
        let status: Int32
    }

    /// The request in `file`: 66 when it cannot be read, 65 when it is not a `ServiceRequest`.
    static func read(_ file: URL) -> Result<ServiceRequest, Failure> {
        let data: Data
        do { data = try Data(contentsOf: file) } catch {
            return .failure(Failure(message: "cannot read \(file.path): \(error.localizedDescription)", status: 66))
        }
        do { return .success(try ServiceWire.decode(ServiceRequest.self, from: data)) } catch {
            return .failure(Failure(message: "\(file.path) is not a request: \(error)", status: 65))
        }
    }

    /// Sends `request` through `client` and writes the answer to `out`, or standard output without it.
    static func send(_ request: ServiceRequest, through client: ServiceClient, out: URL?) async throws -> Int32 {
        let answer: Data
        switch request {
        case .snapshot:
            answer = try encoder.encode(try await client.snapshot())
        case .work(let action, let requestID):
            answer = try encoder.encode(try await client.work(action, requestID: requestID))
        case .inboxAction(let action, let entryID, let requestID):
            let status = try await client.inboxAction(action, entryID: entryID, requestID: requestID)
            answer = try encoder.encode(InboxActionAnswer(status: status))
        case .markImprovementLanded(let fingerprint, let requestID):
            let marked = try await client.markImprovementLanded(fingerprint: fingerprint, requestID: requestID)
            answer = try encoder.encode(["marked": marked])
        case .notifications:
            answer = try encoder.encode(try await client.notifications())
        case .markNotificationsPosted(let ids):
            answer = try encoder.encode(try await client.markNotificationsPosted(ids))
        case .replay(let run, let settings):
            answer = try Replay.encode(try await client.replay(run: run, settings: settings))
        default:
            answer = try encoder.encode(try await client.send(request))
        }
        await client.disconnect()
        guard let out else {
            FileHandle.standardOutput.write(answer + Data("\n".utf8))
            return 0
        }
        try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try answer.write(to: out, options: .atomic)
        print("wrote \(out.path)")
        return 0
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Runs `body` on a task and waits for it; a thrown error is handed to `fail` with status 1.
    static func wait(
        _ body: @escaping @Sendable () async throws -> Int32, fail: (String, Int32) -> Int32
    ) -> Int32 {
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        Task {
            do { outcome.status = try await body() } catch { outcome.error = "\(error)" }
            done.signal()
        }
        done.wait()
        if let status = outcome.status { return status }
        return fail(outcome.error ?? "the agent gave no answer", 1)
    }

    /// The command's result, handed from the task back to the waiting command.
    private final class Outcome: @unchecked Sendable {
        var status: Int32?
        var error: String?
    }

    /// `path` with `~` expanded, made absolute against the current folder.
    static func absolute(_ path: String) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded) }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(expanded).standardizedFileURL
    }
}
