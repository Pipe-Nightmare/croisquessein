import CroisquesseinKit
import Foundation

@MainActor let usageCommand = DevCommand(name: "usage", summary: "Export a run’s observed usage, optionally importing parent counts") {
    arguments in
    guard let folder = arguments.first,
          arguments.count == 1 || (arguments.count == 3 && arguments[1] == "--parent") else {
        FileHandle.standardError.write(Data("usage: croisquessein-dev usage <run-folder> [--parent <file>]\n".utf8))
        return 64
    }
    let run = RunFolder(url: URL(fileURLWithPath: folder, isDirectory: true))
    let parent = arguments.count == 3 ? URL(fileURLWithPath: arguments[2]) : nil
    do {
        print(String(decoding: try run.usageReport(importing: parent), as: UTF8.self))
        return 0
    } catch {
        FileHandle.standardError.write(Data("Cannot reconcile usage. Check the run, observations and parent coverage.\n".utf8))
        return 1
    }
}
