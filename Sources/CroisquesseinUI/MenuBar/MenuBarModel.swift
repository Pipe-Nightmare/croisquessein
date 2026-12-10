import CroisquesseinKit
import Foundation
import Observation

/// The menu bar item's live state: opens the store at launch and keeps `state` in step with it.
/// A store that cannot be opened is kept as a visible status, never hidden.
@MainActor @Observable
public final class MenuBarModel {
    public private(set) var state: AccountsState
    @ObservationIgnored private let store: Store?

    /// Opens the store in `folder`. Accounts arrive once `reload()` has read them.
    public init(folder: URL) {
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

    /// Opens the store and reads its accounts, for the app's launch.
    public static func launch(folder: URL = Store.folder()) -> MenuBarModel {
        let model = MenuBarModel(folder: folder)
        Task { await model.reload() }
        return model
    }

    public func reload() async {
        guard let store else { return }
        do {
            state.accounts = try await store.accounts()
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
}
