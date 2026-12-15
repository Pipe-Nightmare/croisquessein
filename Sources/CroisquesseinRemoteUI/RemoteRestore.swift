import CroisquesseinRemote
import Foundation

extension RemoteMode {
    /// Restores this client at launch (H-03). A code dropped beside the app is taken first and
    /// enrolls exactly as a pasted one: validated, authenticated, and saved only once the Studio
    /// accepts it, replacing any saved enrollment. Its outcome is written beside the drop so it can be
    /// read back without anyone at the device. With no drop, or a drop that is refused before it
    /// is read, the saved enrollment restores as before.
    package func restore(from drop: CodeDrop?) async {
        guard let drop else { return await connect(code: "") }
        switch drop.take() {
        case .none:
            await connect(code: "")
        case .refused:
            drop.record("refused-file")
            await connect(code: "")
        case .code(let code):
            await connect(code: code)
            drop.record(status.rawValue + (status == .connected ? " " + (host ?? "") : ""))
        }
    }
}
