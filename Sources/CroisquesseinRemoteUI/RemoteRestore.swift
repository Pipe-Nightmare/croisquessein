import CroisquesseinRemote
import Foundation

extension RemoteMode {
    /// Restores this client at launch (H-03). A code dropped beside the app is taken first and
    /// enrolls exactly as a pasted one: validated, authenticated, and saved only once the Studio
    /// accepts it, replacing any saved enrollment. Its outcome is written beside the drop so it can be
    /// read back without anyone at the device. With no drop, or a drop that is refused before it
    /// is read, the saved enrollment restores as before.
    ///
    /// S-198: when the saved enrollment connects, a dropped code is checked as a host change, as a
    /// code typed into the chooser is. A failure keeps the saved host connected and leaves the chooser
    /// open on its reason, with Retry and Return; only a code its host accepts and the store saves
    /// replaces it. Without a saved host that connects, the code enrolls as before.
    package func restore(from drop: CodeDrop?) async {
        guard let drop else { return await connect(code: "") }
        switch drop.take() {
        case .none:
            await connect(code: "")
        case .refused:
            drop.record("refused-file")
            await connect(code: "")
        case .code(let code):
            await connect(code: "")
            if paired, status == .connected, let kept = host {
                beginHostChange()
                await changeHost(code: code)
                if let failure = hostChange?.failure {
                    drop.record("failed " + failure.rawValue + " kept " + kept)
                    return
                }
            } else {
                await connect(code: code)
            }
            drop.record(status.rawValue + (status == .connected ? " " + (host ?? "") : ""))
        }
    }
}
