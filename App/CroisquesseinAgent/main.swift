// CroisquesseinAgent: the background agent that owns the run service (D-06, S-10).
//
// launchd starts it from the property list beside this file, bundled in the app at
// Contents/Library/LaunchAgents/, and it runs until launchd stops it. It opens the store
// (`-CroisquesseinStoreFolder` moves it) and answers the app on the Mach service named by its
// label (`-CroisquesseinServiceLabel` changes it). Everything else lives in CroisquesseinKit.
import CroisquesseinKit
import Darwin
import Foundation

#if DEBUG
// B-15: a one-shot keychain probe, run before anything opens the store or the listener.
if let code = KeychainProbe.runIfRequested() { exit(code) }
#endif
let label = ServiceIdentity.label()
let home: URL
if label != ServiceIdentity.label,
   let path = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[AgentLauncher.homeOverrideKey]
       as? String, !path.isEmpty {
    home = URL(fileURLWithPath: path, isDirectory: true)
} else {
    home = FileManager.default.homeDirectoryForCurrentUser
}
let service = RunService(folder: Store.folder(), fileEvents: FSEventsFileEvents(), home: home)
// launchd sends SIGTERM for an intentional bootout. Let the session owners capture and
// release their work before exiting successfully. An abrupt exit uses startup recovery.
let remote = RemoteListener(service: service, fixture: label != ServiceIdentity.label)
signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termination.setEventHandler {
    termination.cancel()
    Task {
        await remote.shutdown()
        await service.stop()
        exit(EXIT_SUCCESS)
    }
}
termination.resume()
Task {
    await service.start()
    try? await remote.start()
}
let listener = ServiceXPCListener(machServiceName: label, service: service, remote: remote)
listener.resume()
// No top-level `await` above: the main queue stays free for dispatchMain, which never returns.
dispatchMain()
