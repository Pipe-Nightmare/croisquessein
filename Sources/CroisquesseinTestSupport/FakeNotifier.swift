import CroisquesseinKit

public actor FakeNotifier: Notifier {
    public private(set) var permissionRequests = 0
    public private(set) var posted: [NotificationMessage] = []
    private var postWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
    private let grantsPermission: Bool
    private var postFailures: Int

    public init(grantsPermission: Bool = true, postFailures: Int = 0) {
        self.grantsPermission = grantsPermission
        self.postFailures = postFailures
    }

    public func requestPermission() async throws -> Bool {
        permissionRequests += 1
        return grantsPermission
    }

    public func post(_ message: NotificationMessage) async throws {
        if postFailures > 0 {
            postFailures -= 1
            throw PostFailure()
        }
        posted.append(message)
        let ready = postWaiters.filter { $0.0 <= posted.count }
        postWaiters.removeAll { $0.0 <= posted.count }
        for (_, waiter) in ready { waiter.resume() }
    }

    public func waitForPosts(_ count: Int) async {
        if posted.count >= count { return }
        await withCheckedContinuation { postWaiters.append((count, $0)) }
    }

    private struct PostFailure: Error {}
}
