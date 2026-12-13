// `croisquessein-dev service`: load a built app's background agent under its own label and store
// folder, send it one request and write the answer, or boot that agent out (S-77). It opens no
// window and never meets the user's own agent or store. See docs/DEVELOPMENT.md, The dev tool.
import CroisquesseinKit
import Foundation

enum ServiceCommand {
    static let summary = "Send one request to a built app's agent under its own label and store, or boot it out"
    static let usage = """
        usage: croisquessein-dev service --app <Croisquessein.app> --label <label> --store <folder> --request <file> [--home <folder>] [--out <file>]
               croisquessein-dev service --label <label> --boot-out
          --app       the built app whose bundled agent is loaded, such as build/dd/Build/Products/Debug/Croisquessein.app
          --label     the agent's launchd label and Mach service; never the app's own, \(ServiceIdentity.label)
          --store     the agent's store folder; never your own
          --home      an isolated home for the agent, such as a folder with fake CLIs
          --request   a JSON file holding one request, such as {"snapshot":{}}
          --out       where to write the answer as JSON (its folder is created); standard output without it
          --boot-out  remove the agent with this label from launchd
        Loads the agent if launchd does not hold it yet. A snapshot answer is written as a state file that
        `capture --state` reads; a work request writes its answer, other requests write the service's state. Exits 0 on an answer, 1 when the
        agent could not be reached or refused, 64 on a usage error, 65 for a request it cannot decode and 66
        for a request file it cannot read.
        """

    static func run(_ arguments: [String]) -> Int32 {
        var options: [String: String] = [:]
        var bootOut = false
        var remaining = arguments[...]
        while let flag = remaining.popFirst() {
            if flag == "--boot-out" {
                bootOut = true
                continue
            }
            guard ["--app", "--label", "--store", "--home", "--request", "--out"].contains(flag), let value = remaining.popFirst() else {
                return fail("unexpected argument '\(flag)'", status: 64)
            }
            options[flag] = value
        }
        guard let label = options["--label"], !label.isEmpty else { return fail("--label is required", status: 64) }
        guard label != ServiceIdentity.label else {
            return fail("--label is the app's own label; give the agent its own", status: 64)
        }
        if bootOut {
            guard options.keys.allSatisfy({ $0 == "--label" }) else {
                return fail("--boot-out takes only --label", status: 64)
            }
            return wait { () async throws -> Int32 in
                try await AgentLauncher(label: label, appBundle: URL(fileURLWithPath: "/")).bootOut()
                print("booted out \(label)")
                return 0
            }
        }
        guard let app = options["--app"] else { return fail("--app is required", status: 64) }
        guard let store = options["--store"] else { return fail("--store is required", status: 64) }
        guard let request = options["--request"] else { return fail("--request is required", status: 64) }
        let storeFolder = absolute(store)
        guard storeFolder.standardizedFileURL.path != Store.folder().standardizedFileURL.path else {
            return fail("--store is your own store folder; give the agent its own", status: 64)
        }
        let home = options["--home"].map(absolute)
        if let home, home.resolvingSymlinksInPath().path
            == FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path {
            return fail("--home is your own home directory; give the agent its own", status: 64)
        }
        let requestFile = absolute(request)
        let data: Data
        do { data = try Data(contentsOf: requestFile) } catch {
            return fail("cannot read \(requestFile.path): \(error.localizedDescription)", status: 66)
        }
        let decoded: ServiceRequest
        do { decoded = try ServiceWire.decode(ServiceRequest.self, from: data) } catch {
            return fail("\(requestFile.path) is not a request: \(error)", status: 65)
        }
        let launcher = AgentLauncher(label: label, appBundle: absolute(app), storeFolder: storeFolder, home: home)
        let client = ServiceClient(connector: XPCServiceConnector(machServiceName: label, launcher: launcher))
        let out = options["--out"].map(absolute)
        return wait { () async throws -> Int32 in
            let answer: Data
            switch decoded {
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
            default:
                answer = try encoder.encode(try await client.send(decoded))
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
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Runs `body` on a task and waits for it; a thrown error exits 1 naming it.
    private static func wait(_ body: @escaping @Sendable () async throws -> Int32) -> Int32 {
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        Task {
            do { outcome.status = try await body() } catch { outcome.error = "\(error)" }
            done.signal()
        }
        done.wait()
        if let status = outcome.status { return status }
        return fail(outcome.error ?? "the agent gave no answer", status: 1)
    }

    /// The command's result, handed from the task back to the waiting command.
    private final class Outcome: @unchecked Sendable {
        var status: Int32?
        var error: String?
    }

    private static func absolute(_ path: String) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded) }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(expanded).standardizedFileURL
    }

    private static func fail(_ message: String, status: Int32) -> Int32 {
        let tail = status == 64 ? "\n\n\(usage)" : ""
        FileHandle.standardError.write(Data("croisquessein-dev service: \(message)\(tail)\n".utf8))
        return status
    }
}
