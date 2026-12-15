// croisquessein-dev: the developer tool. `swift run croisquessein-dev <command>`.
//
// Each subcommand is one entry in `commands`. A slice that adds a command adds its line there
// and keeps the command's code in its own file.
import CroisquesseinKit
import Foundation

struct DevCommand {
    let name: String
    let summary: String
    /// Runs the command with the arguments after its name and returns the exit status.
    let run: ([String]) -> Int32
}

let commands: [DevCommand] = [
    DevCommand(name: "version", summary: "Print the package version") { _ in
        print(AppIdentity.version)
        return 0
    },
    captureCommand,
    usageCommand,
    DevCommand(name: "render", summary: RenderCommand.summary, run: RenderCommand.run),
    DevCommand(name: "run", summary: RunCommand.summary, run: RunCommand.run),
    DevCommand(name: "replay", summary: ReplayCommand.summary, run: ReplayCommand.run),
    DevCommand(name: "service", summary: ServiceCommand.summary, run: ServiceCommand.run),
    DevCommand(name: "agent", summary: AgentCommand.summary, run: AgentCommand.run),
    DevCommand(name: "remote", summary: RemoteCommand.summary, run: RemoteCommand.run),
]

@MainActor func usage() -> String {
    let width = commands.map(\.name.count).max() ?? 0
    let lines = commands.map { "  \($0.name.padding(toLength: width, withPad: " ", startingAt: 0))  \($0.summary)" }
    return (["usage: croisquessein-dev <command> [arguments]", "", "commands:"] + lines).joined(separator: "\n")
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "help", "--help", "-h":
    print(usage())
    exit(0)
case let name?:
    if let command = commands.first(where: { $0.name == name }) {
        exit(command.run(Array(arguments.dropFirst())))
    }
    FileHandle.standardError.write(Data("croisquessein-dev: unknown command '\(name)'\n\n\(usage())\n".utf8))
    exit(64)
case nil:
    FileHandle.standardError.write(Data("\(usage())\n".utf8))
    exit(64)
}
