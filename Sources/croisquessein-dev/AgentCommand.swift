// `croisquessein-dev agent`: send one request to the agent the installed app runs, on its own store, the
// same request the window sends (H-02). It is the screen-free way to set up and dispatch on a Mac nobody is
// sitting at: every request meets the checks the window's request meets, and nothing is loaded or booted out.
// See docs/DEVELOPMENT.md, Talking to the installed agent.
import CroisquesseinKit
import Foundation

enum AgentCommand {
    static let summary = "Send one request to the installed app's running agent, as the window does"
    static let usage = """
        usage: croisquessein-dev agent --request <file> [--out <file>]
          --request   a JSON file holding one request, such as {"state":{}} or
                      {"setCheckout":{"repository":"owner/name","folder":"/path/to/checkout"}}
          --out       where to write the answer as JSON (its folder is created); standard output without it
        Connects to the agent the installed app runs, \(ServiceIdentity.label), with its own store, and sends it
        the one request in the file through the same client the window uses, so a checkout is checked, a dispatch
        meets the duplicate, canary and account checks, and a refusal is answered, never bypassed. It never loads,
        starts or boots out an agent and takes no --app, --label, --store or --home. A snapshot answer is a state
        file; a work request writes its answer; other requests write the service's state. Exits 0 on an answer, 1
        when the agent could not be reached or refused the request, 64 on a usage error, 65 for a request it
        cannot decode and 66 for a request file it cannot read.
        """

    static func run(_ arguments: [String]) -> Int32 {
        var options: [String: String] = [:]
        var remaining = arguments[...]
        while let flag = remaining.popFirst() {
            if flag == "--help" || flag == "-h" {
                print(usage)
                return 0
            }
            guard ["--request", "--out"].contains(flag), options[flag] == nil, let value = remaining.popFirst() else {
                return fail("unexpected argument '\(flag)'", status: 64)
            }
            options[flag] = value
        }
        guard let request = options["--request"] else { return fail("--request is required", status: 64) }
        let decoded: ServiceRequest
        switch RequestSender.read(RequestSender.absolute(request)) {
        case .success(let read): decoded = read
        case .failure(let failure): return fail(failure.message, status: failure.status)
        }
        let client = ServiceClient(connector: XPCServiceConnector(machServiceName: ServiceIdentity.label))
        let out = options["--out"].map(RequestSender.absolute)
        return RequestSender.wait({ try await RequestSender.send(decoded, through: client, out: out) }) {
            fail($0, status: $1)
        }
    }

    private static func fail(_ message: String, status: Int32) -> Int32 {
        let tail = status == 64 ? "\n\n\(usage)" : ""
        FileHandle.standardError.write(Data("croisquessein-dev agent: \(message)\(tail)\n".utf8))
        return status
    }
}
