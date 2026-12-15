// `croisquessein-dev remote`: Settings → Remote access without the window (H-03). Each subcommand sends one
// `StudioAdmin` to the agent the installed app runs, as the Settings sheet does. A new client's code is written
// only to a new file with mode 0600, never printed; deliver that file to the client, which takes it once.
// See docs/DEVELOPMENT.md, Enrolling a client with nobody at it.
import CroisquesseinKit
import CroisquesseinRemote
import Foundation

enum RemoteCommand {
    static let summary = "Turn on remote access and enroll or revoke clients on the installed agent"
    static let usage = """
        usage: croisquessein-dev remote status
               croisquessein-dev remote enable <ip>:<port> <name>
               croisquessein-dev remote disable
               croisquessein-dev remote enroll --out <file>
               croisquessein-dev remote revoke <client>
          status    print the address, name, enrolled clients and whether the listener is ready
          enable    listen at a literal private IPv4 address and port, under the name clients show
          disable   stop listening; enrolled clients stay enrolled
          enroll    add one client and write its private code to <file>, a new file created with mode 0600;
                    the code is never printed. Copy the file to the client as \(CodeDrop.folderName)/\(CodeDrop.fileName)
                    in its Application Support folder, then relaunch it: it enrolls once and deletes the file
          revoke    remove a client by its identifier, as status lists it
        Sends one request to the agent the installed app runs, \(ServiceIdentity.label), the same request the
        Settings sheet sends. It never loads or starts an agent. Prints the agent's answer as JSON without any
        code. Exits 0 on an answer, 1 when the agent could not be reached or refused, 64 on a usage error and 73
        when the code file cannot be created.
        """

    static func run(_ arguments: [String]) -> Int32 {
        if arguments.contains("--help") || arguments.contains("-h") {
            print(usage)
            return 0
        }
        let action: StudioAdmin
        var out: URL?
        switch (arguments.first, arguments.count) {
        case ("status", 1): action = .status
        case ("disable", 1): action = .disable
        case ("enable", 3):
            guard let address = address(arguments[1]) else {
                return fail("'\(arguments[1])' is not a private IPv4 <ip>:<port>", status: 64)
            }
            let name = arguments[2]
            guard !name.isEmpty, name.utf8.count <= 96 else { return fail("the name takes 1 to 96 bytes", status: 64) }
            action = .enable(address, name)
        case ("enroll", 3) where arguments[1] == "--out":
            action = .enroll
            out = RequestSender.absolute(arguments[2])
        case ("enroll", _):
            return fail("enroll writes the new code only to a file: give --out <file>", status: 64)
        case ("revoke", 2):
            guard let client = UUID(uuidString: arguments[1]) else {
                return fail("'\(arguments[1])' is not a client identifier", status: 64)
            }
            action = .revoke(client)
        case (let name?, _) where ["status", "disable", "enable", "revoke"].contains(name):
            return fail("wrong arguments for '\(name)'", status: 64)
        case (let name?, _):
            return fail("unknown subcommand '\(name)'", status: 64)
        case (nil, _):
            return fail("a subcommand is required", status: 64)
        }
        // Refuse a file that exists before anything is sent, so no client is added without a home for its code.
        if let out, FileManager.default.fileExists(atPath: out.path) || !folderExists(out) {
            return fail(RemoteAdministration.Failure.cannotCreate(out.path).description, status: 73)
        }
        let submit = RemoteAdministration.agent()
        let file = out
        return RequestSender.wait({
            let report = try await RemoteAdministration.run(action, out: file, submit: submit)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            FileHandle.standardOutput.write(try encoder.encode(report) + Data("\n".utf8))
            if let file { print("wrote the code for \(report.enrolled?.uuidString ?? "?") to \(file.path)") }
            return 0
        }) { message, status in
            fail(message, status: message.hasPrefix("cannot create") ? 73 : status)
        }
    }

    /// `<ip>:<port>` as a literal private address the listener accepts.
    private static func address(_ text: String) -> StudioAddress? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let port = UInt16(parts[1]) else { return nil }
        let address = StudioAddress(ip: String(parts[0]), port: port)
        return (try? address.endpoint()) == nil ? nil : address
    }

    private static func folderExists(_ file: URL) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path, isDirectory: &folder)
            && folder.boolValue
    }

    private static func fail(_ message: String, status: Int32) -> Int32 {
        let tail = status == 64 ? "\n\n\(usage)" : ""
        FileHandle.standardError.write(Data("croisquessein-dev remote: \(message)\(tail)\n".utf8))
        return status
    }
}
