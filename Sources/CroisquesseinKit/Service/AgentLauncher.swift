import Darwin
import Foundation

/// Loads the background agent into the user's launchd domain from the property list bundled in
/// the app (`Contents/Library/LaunchAgents/`), so launchd owns the agent and it outlives the app.
/// The job lasts until logout or `launchctl bootout`, and launchd relaunches it if it exits
/// abnormally (`KeepAlive`). Once the agent is registered as a login item (S-59,
/// `LoginItemController`) launchd already holds it and this launcher leaves it alone.
///
/// launchd needs an absolute program path, so the bundled list (written for `SMAppService`, with
/// a `BundleProgram` relative to the app) is resolved against where the app is now and written to
/// `scratchFolder` before `launchctl bootstrap` reads it.
public struct AgentLauncher: Sendable {
    public static let homeOverrideKey = "CroisquesseinDevHome"
    public static let launchctl = URL(fileURLWithPath: "/bin/launchctl")

    public var label: String
    public var appBundle: URL
    /// Passed to the agent as `-CroisquesseinStoreFolder` when the app was given one.
    public var storeFolder: URL?
    /// Home for a separately labelled development agent.
    public var home: URL?
    public var runner: any ProcessRunner
    public var userID: uid_t
    public var scratchFolder: URL

    public init(
        label: String = ServiceIdentity.label, appBundle: URL, storeFolder: URL? = nil, home: URL? = nil,
        runner: any ProcessRunner = SystemProcessRunner(), userID: uid_t = getuid(),
        scratchFolder: URL = FileManager.default.temporaryDirectory
    ) {
        self.label = label
        self.appBundle = appBundle
        self.storeFolder = storeFolder
        self.home = home
        self.runner = runner
        self.userID = userID
        self.scratchFolder = scratchFolder
    }

    /// `gui/<uid>`: the logged-in user's domain.
    public var domain: String { "gui/\(userID)" }

    public var bundledPropertyList: URL {
        appBundle.appendingPathComponent("Contents/Library/LaunchAgents/\(ServiceIdentity.propertyListName)")
    }

    public var agentExecutable: URL {
        appBundle.appendingPathComponent("Contents/MacOS/\(ServiceIdentity.executableName)")
    }

    public var resolvedPropertyListURL: URL {
        scratchFolder.appendingPathComponent("\(label).plist")
    }

    /// Whether launchd has a job with this label in the user's domain.
    public func isLoaded() async throws -> Bool {
        try await launchctl(["print", "\(domain)/\(label)"]).exit.succeeded
    }

    /// Loads the agent unless it is loaded already.
    public func ensureLoaded() async throws {
        if try await isLoaded() { return }
        let file = resolvedPropertyListURL
        do {
            try FileManager.default.createDirectory(at: scratchFolder, withIntermediateDirectories: true)
            try resolvedPropertyList().write(to: file, options: .atomic)
        } catch {
            throw ServiceConnectionError.launchFailed("could not write \(file.path): \(error)")
        }
        let result = try await launchctl(["bootstrap", domain, file.path])
        // Another copy of the app may have loaded it in the meantime.
        if !result.exit.succeeded, try await !isLoaded() {
            let reason = result.exit.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ServiceConnectionError.launchFailed("launchctl bootstrap \(domain) failed: \(reason)")
        }
    }

    /// Removes this label's job from the user's domain if it is loaded. S-59 does this before it
    /// registers the same label with the system's login-item service, which cannot take a label
    /// launchd already holds (D-16).
    public func bootOut() async throws {
        guard try await isLoaded() else { return }
        let result = try await launchctl(["bootout", "\(domain)/\(label)"])
        if !result.exit.succeeded, try await isLoaded() {
            let reason = result.exit.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw LoginRegistrationError.bootOutFailed("launchctl bootout \(domain)/\(label) failed: \(reason)")
        }
    }

    /// The bundled property list with this label, the agent's absolute path and its arguments.
    public func resolvedPropertyList() throws -> Data {
        let data: Data
        do { data = try Data(contentsOf: bundledPropertyList) } catch {
            throw ServiceConnectionError.launchFailed("no launchd property list at \(bundledPropertyList.path)")
        }
        guard var list = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw ServiceConnectionError.launchFailed("\(bundledPropertyList.path) is not a dictionary")
        }
        var arguments = [agentExecutable.path, "-\(ServiceIdentity.labelOverrideKey)", label]
        if let storeFolder { arguments += ["-\(Store.folderOverrideKey)", storeFolder.path] }
        if let home, label != ServiceIdentity.label { arguments += ["-\(Self.homeOverrideKey)", home.path] }
        list.removeValue(forKey: "BundleProgram")
        list["Label"] = label
        list["ProgramArguments"] = arguments
        list["MachServices"] = [label: true]
        list["RunAtLoad"] = true
        return try PropertyListSerialization.data(fromPropertyList: list, format: .xml, options: 0)
    }

    private func launchctl(_ arguments: [String]) async throws -> ProcessResult {
        do {
            return try await runner.run(ProcessRequest(executable: Self.launchctl, arguments: arguments))
        } catch {
            throw ServiceConnectionError.launchFailed("launchctl could not start: \(error)")
        }
    }
}
