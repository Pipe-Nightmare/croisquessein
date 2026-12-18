@_exported import CroisquesseinRemoteUI
import Foundation

/// Select the scene before creating the menu model: its initializer launches
/// the local service, registers login items and begins polling.
public enum MacMode {
    public static let key = "CroisquesseinRemote"

    /// Whether this launch is a remote client (S-157): the choice stored for the next launch.
    public static func isRemote(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }

    public static func local<T>(remote: Bool, launch: () -> T) -> T? {
        remote ? nil : launch()
    }

    /// The remote client's connection, made only in remote mode (S-157); local mode makes none.
    @MainActor public static func client(remote: Bool) -> RemoteSession? {
        remote ? RemoteSession() : nil
    }
}
