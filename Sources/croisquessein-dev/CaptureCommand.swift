// `croisquessein-dev capture`: the command line for `Capture` in CroisquesseinUI, which holds the
// parsing and rendering so the UI tests can drive it without launching this tool.
import CroisquesseinUI
import Foundation

@MainActor let captureCommand = DevCommand(
    name: "capture",
    summary: "Render a view headless to a PNG: --view <name> --state <json> --appearance light|dark --out <dir>"
) { arguments in
    let result = MainActor.assumeIsolated { Capture.run(arguments: arguments) }
    FileHandle.standardOutput.write(Data(result.output.utf8))
    FileHandle.standardError.write(Data(result.error.utf8))
    return result.status
}
