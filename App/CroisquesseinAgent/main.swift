// CroisquesseinAgent: the background agent that owns the run service (D-06, S-10).
//
// launchd starts it from the property list beside this file, bundled in the app at
// Contents/Library/LaunchAgents/, and it runs until launchd stops it. It opens the store
// (`-CroisquesseinStoreFolder` moves it) and answers the app on the Mach service named by its
// label (`-CroisquesseinServiceLabel` changes it). Everything else lives in CroisquesseinKit.
import CroisquesseinKit
import Foundation

let label = ServiceIdentity.label()
let service = RunService(folder: Store.folder(), fileEvents: FSEventsFileEvents()) // S-14: watch the config source
Task { await service.start() }
let listener = ServiceXPCListener(machServiceName: label, service: service)
listener.resume()
// No top-level `await` above: the main queue stays free for dispatchMain, which never returns.
dispatchMain()
