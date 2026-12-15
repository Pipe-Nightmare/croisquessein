import Foundation

/// The opaque reference a Board row carries so an enrolled client can ask the Studio to start
/// that one item (S-125). The Studio derives it from the item's repository, ID, work revision and
/// landing route; a client can only send one back, never build or edit one.
public enum RemoteDispatchTarget {
    /// 16 bytes, as 32 lowercase hexadecimal digits.
    public static let length = 32

    /// Whether `text` has a target's shape. Anything else is not a dispatch the Studio reads.
    public static func isWellFormed(_ text: String) -> Bool {
        text.utf8.count == length && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

/// What became of one dispatch, in the receipt and in the Studio's record of it (S-125). A start
/// names the Studio's chosen account and the execution a Sessions read shows; anything else names
/// one safe reason and started nothing. No path, command, credential or raw output.
public struct RemoteDispatchOutcome: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, CaseIterable, Sendable {
        /// The Studio could not read its queue just now, so it committed to nothing.
        case queueUnavailable
        /// No current Board row has this target: the item left the queue, its repository was
        /// replaced, or its revision or landing route changed since the read.
        case targetChanged
        /// The item waits on other work or a decision, or is not next in its version.
        case ineligible
        /// The item is parked.
        case parked
        /// The item already runs, holds its lease, follows its merge queue, or another request
        /// for it is under way.
        case alreadyStarted
        /// The item's landing route is not one the Studio knows.
        case unknownLanding
        /// The item would push directly to a target its repository protects with a merge queue.
        case protectedTarget
        /// No account may take the item now. A wait: the Studio has logged why.
        case noAccount
        /// The repository's remote CI is saturated. A wait: only a local drop can override it.
        case remoteCISaturated
        /// The Studio's own setup cannot start it: no checkout, CLI or prompt for it.
        case notConfigured
        /// A start was claimed and the Studio stopped before it recorded what happened, with no
        /// lease to show the item started.
        case interrupted

        /// A wait rather than a refusal: the same request may succeed later as a new request.
        public var isWait: Bool { self == .noAccount || self == .remoteCISaturated }
    }

    /// The account the Studio chose, for a start.
    public let account: RemoteSessionsState.Account?
    /// The execution identity a Sessions read gives the started session, when the Studio saw it
    /// start. Nil when the start is known only from its lease, as after a restart.
    public let execution: String?
    /// Why nothing started; nil for a start.
    public let reason: Reason?

    package init(account: RemoteSessionsState.Account? = nil, execution: String? = nil, reason: Reason? = nil) {
        self.account = account
        self.execution = execution
        self.reason = reason
    }
}

extension RemoteActionRequest {
    /// A dispatch of `row`'s item under a fresh request ID, or nil when the row carries no target,
    /// as for an item whose work source gives no revision.
    public static func dispatch(_ row: RemoteBoardState.Row, id: UUID = UUID()) -> RemoteActionRequest? {
        guard let target = row.target else { return nil }
        return RemoteActionRequest(id: id, action: .dispatch(target: target))
    }
}
