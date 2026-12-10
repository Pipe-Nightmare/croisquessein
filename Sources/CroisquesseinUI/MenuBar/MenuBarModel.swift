import CroisquesseinKit
import Foundation
import Observation

/// The menu bar item's live state: opens the store at launch and keeps `state` in step with it.
/// A store that cannot be opened is kept as a visible status, never hidden. It also holds the
/// user settings Settings edits, and each CLI's status under the current search path.
@MainActor @Observable
public final class MenuBarModel {
    public private(set) var state: AccountsState
    /// Each provider's CLI, `.checking` until `locateCLIs()` has looked.
    public private(set) var clis: [CLIEntry] = CLIEntry.checking
    /// The CLI search path as typed in Settings, colons and all.
    public private(set) var cliSearchPathText: String
    public private(set) var configSettings = ConfigSettings()
    public private(set) var workSourceSettings = WorkSourceSettings()

    @ObservationIgnored private let store: Store?
    @ObservationIgnored private let locator: CLILocator
    @ObservationIgnored private var lastWrite: Task<Void, Never>?
    @ObservationIgnored private var locating: Task<Void, Never>?
    @ObservationIgnored private var locateGeneration = 0

    /// Opens the store in `folder`. Accounts and settings arrive once `reload()` has read them.
    /// `defaultCLISearchPath` applies until a path is stored; tests pass an empty one, so a test
    /// that never sets a path cannot reach a real CLI.
    public init(
        folder: URL, locator: CLILocator = CLILocator(), defaultCLISearchPath: CLISearchPath = .standard
    ) {
        self.locator = locator
        cliSearchPathText = defaultCLISearchPath.text
        do {
            store = try Store(folder: folder)
            state = AccountsState(store: .open)
        } catch let StoreError.newerDatabase(found, supported) {
            store = nil
            state = AccountsState(store: .newerDatabase(found: found, supported: supported))
        } catch {
            store = nil
            state = AccountsState(store: .failed(String(describing: error)))
        }
    }

    /// Opens the store, reads its accounts and settings, then looks for each CLI, for the app's launch.
    public static func launch(folder: URL = Store.folder()) -> MenuBarModel {
        let model = MenuBarModel(folder: folder)
        Task {
            await model.reload()
            await model.locateCLIs()
        }
        return model
    }

    public func reload() async {
        guard let store else { return }
        do {
            state.accounts = try await store.accounts()
            cliSearchPathText = try await store.cliSearchPath().text
            configSettings = try await store.configSettings()
            workSourceSettings = try await store.workSourceSettings()
        } catch {
            state.store = .failed(String(describing: error))
        }
    }

    public func setPaused(_ paused: Bool, for provider: Provider) async {
        guard let store else { return }
        do {
            try await store.setPaused(paused, for: provider)
        } catch {
            state.store = .failed(String(describing: error))
            return
        }
        await reload()
    }

    /// Looks for each CLI in the current search path. A newer call supersedes one in flight.
    public func locateCLIs() async {
        locateGeneration += 1
        let generation = locateGeneration
        let path = CLISearchPath(text: cliSearchPathText)
        let locator = locator
        locating?.cancel()
        let task = Task { @MainActor in
            let found = await locator.locateAll(in: path)
            guard generation == self.locateGeneration, !Task.isCancelled else { return }
            self.clis = found
        }
        locating = task
        await task.value
    }

    /// Takes the search path as typed, at once, then stores it and looks for the CLIs again.
    /// Await the returned task to know both are done.
    @discardableResult
    public func setCLISearchPath(_ text: String) -> Task<Void, Never> {
        cliSearchPathText = text
        let path = CLISearchPath(text: text)
        return write { store in try await store.setCLISearchPath(path) } then: { await self.locateCLIs() }
    }

    /// Takes Settings → Config source at once, then stores it.
    @discardableResult
    public func setConfigSettings(_ settings: ConfigSettings) -> Task<Void, Never> {
        configSettings = settings
        return write { store in try await store.setConfigSettings(settings) } then: {}
    }

    /// Takes Settings → Work source at once, then stores it.
    @discardableResult
    public func setWorkSourceSettings(_ settings: WorkSourceSettings) -> Task<Void, Never> {
        workSourceSettings = settings
        return write { store in try await store.setWorkSourceSettings(settings) } then: {}
    }

    /// Runs `body` against the store after every earlier write, so writes land in the order made.
    private func write(
        _ body: @escaping @Sendable (Store) async throws -> Void, then: @escaping @MainActor () async -> Void
    ) -> Task<Void, Never> {
        let previous = lastWrite
        let store = store
        let task = Task { @MainActor in
            await previous?.value
            if let store {
                do { try await body(store) } catch { self.state.store = .failed(String(describing: error)) }
            }
            await then()
        }
        lastWrite = task
        return task
    }
}
