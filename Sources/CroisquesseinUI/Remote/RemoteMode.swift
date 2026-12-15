@_exported import CroisquesseinRemoteUI

/// Select the scene before creating the menu model: its initializer launches
/// the local service, registers login items and begins polling.
public enum MacMode {
    public static let key = "CroisquesseinRemote"
    public static func local<T>(remote: Bool, launch: () -> T) -> T? {
        remote ? nil : launch()
    }
}
