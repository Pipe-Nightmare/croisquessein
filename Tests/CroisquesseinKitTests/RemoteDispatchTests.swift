import CroisquesseinRemote
import CroisquesseinTestSupport
import Foundation
import Testing
@testable import CroisquesseinKit

/// S-125: an enrolled client starts one existing Board item on the Studio by its opaque target.
@Suite struct RemoteDispatchTests {
    static let revision = String(repeating: "a1", count: 20)
    static let changed = String(repeating: "b2", count: 20)

    // MARK: Start, follow, repeat

    @Test(.timeLimit(.minutes(2)))
    func oneEnrolledRequestReturnsTheChosenAccountAndTheExecutionTheOtherClientFollows() async throws {
        let studio = try await Studio.make()
        defer { try? studio.bench.releaseWorker() }
        let mac = try await studio.enroll(), iPad = try await studio.enroll()
        let board = try await studio.client.board(mac)
        // Only a row with a revision carries a target; none of them carries a path or command.
        #expect(board.rows.map(\.id) == ["S-901", "S-902", "S-903", "S-906"])
        #expect(board.rows.map { $0.target != nil } == [true, true, true, false])
        #expect(board.rows.compactMap(\.target).allSatisfy(RemoteDispatchTarget.isWellFormed))
        let last = try #require(board.rows.last)
        #expect(RemoteActionRequest.dispatch(last) == nil)

        let s902 = try #require(board.rows.first { $0.id == "S-902" })
        let request = try #require(RemoteActionRequest.dispatch(s902))
        let receipt = try await studio.client.perform(request, mac)
        #expect(receipt.result == .applied && receipt.request == request.id)
        let started = try #require(receipt.dispatch)
        let account = try #require(started.account)
        let execution = try #require(started.execution)
        #expect(started.reason == nil)
        #expect(try await studio.bench.store.liveLease(item: "S-902", repository: EngineBench.repository)?.account.rawValue
            == account.rawValue)
        // The other client sees the same execution in its Sessions read.
        let row = try await studio.session(execution, reader: iPad)
        #expect(row.item == "S-902" && row.provider == account && row.status == .running)
        // S-126: the requester's own Sessions read carries the host's record of the request, so a lost
        // reply can be confirmed from it; no other client's read does.
        #expect(try await studio.client.sessions(mac).dispatches
            == [.init(request: request.id, result: .applied, dispatch: started)])
        #expect(try await studio.client.sessions(iPad).dispatches.isEmpty)

        // The reply and the audit carry no credential, path or raw output.
        let reply = String(decoding: try JSONEncoder().encode(receipt), as: UTF8.self)
        let records = try await studio.bench.store.remoteActionRecords()
        let line = AccountLog.remote(request.action, client: mac.client, request: request.id, result: .applied)
        #expect(line == "Board item \(request.action.target.prefix(8)) dispatched from remote client "
            + "\(mac.client.uuidString.prefix(8)) (request \(request.id.uuidString.prefix(8))): applied")
        for text in [reply, String(reflecting: records), line] {
            #expect(!text.contains(mac.secret.base64EncodedString()))
            #expect(!text.contains(studio.bench.repo.folder.path))
            #expect(!text.contains("Outcome:"))
        }
        #expect(!reply.contains("/") && !line.contains("/"))
        #expect(records.map(\.item) == ["S-902"] && records.map(\.dispatch) == [started])
        try studio.bench.releaseWorker()
        await studio.stop()
    }

    @Test(.timeLimit(.minutes(2)))
    func aRepeatAfterALostReplyOrARestartAnswersFromTheRecordAndStartsNothingMore() async throws {
        var studio = try await Studio.make()
        defer { try? studio.bench.releaseWorker() }
        let mac = try await studio.enroll()
        let request = RemoteActionRequest(action: .dispatch(target: try await studio.target("S-902", mac)))
        // Two deliveries of one request at once: one starts it, the other reads it as under way.
        let service = studio.bench.service, client = mac.client
        async let once = service.remoteDispatch(request, client: client)
        async let twice = service.remoteDispatch(request, client: client)
        let both = await [once, twice]
        #expect(both.allSatisfy { $0.result == .applied || $0.result == .pending })
        let started = try #require(both.first { $0.result == .applied })
        let first = try await studio.client.perform(request, mac)
        #expect(first.result == .applied && first.dispatch == started.dispatch)
        // The reply was lost: the same request on a new connection, then after a listener restart.
        #expect(try await studio.client.perform(request, mac) == first)
        try await studio.restartListener()
        #expect(try await studio.client.perform(request, mac) == first)
        // The same request ID for another target conflicts and starts nothing.
        let reused = RemoteActionRequest(id: request.id, action: .dispatch(target: try await studio.target("S-901", mac)))
        let conflict = try await studio.client.perform(reused, mac)
        #expect(conflict.result == .conflict && conflict.dispatch == nil)
        #expect(try await studio.bench.store.leaseCount(item: "S-901", repository: EngineBench.repository) == 0)

        // The whole service restarts: the record still answers, and nothing starts again.
        try studio.bench.releaseWorker()
        await studio.stop()
        // A stopping service claims nothing and starts nothing.
        let late = RemoteActionRequest(action: request.action)
        #expect(await studio.bench.service.remoteDispatch(late, client: mac.client).result == .unavailable)
        let restarted = RunService(
            folder: studio.bench.repo.folder.appendingPathComponent("store"), clock: studio.bench.clock,
            home: studio.bench.repo.folder.appendingPathComponent("home"), checkoutGit: studio.bench.repo.git)
        let replay = await restarted.remoteDispatch(request, client: mac.client)
        #expect(replay.result == .applied && replay.dispatch == first.dispatch)
        #expect(try await studio.bench.store.leaseCount(item: "S-902", repository: EngineBench.repository) == 1)
        #expect(try await studio.bench.store.remoteActionRecords().map(\.result) == [.applied])
        await restarted.stop()
    }

    @Test(.timeLimit(.minutes(2)))
    func anInterruptedStartIsSettledFromItsLeaseBeforeAnotherAttemptAndNeverStartedAgain() async throws {
        let studio = try await Studio.make()
        defer { try? studio.bench.releaseWorker() }
        let mac = try await studio.enroll(), iPad = try await studio.enroll()
        let store = studio.bench.store
        let now = studio.bench.clock.now
        // Claimed, then the Studio stopped before the target resolved: nothing can have started.
        let early = RemoteActionRequest(action: .dispatch(target: try await studio.target("S-901", mac)))
        #expect(try await store.claimRemoteAction(client: mac.client, request: early, at: now) == nil)
        // Claimed and bound, the item started, and the receipt was never written.
        let late = RemoteActionRequest(action: .dispatch(target: try await studio.target("S-902", mac)))
        #expect(try await store.claimRemoteAction(client: mac.client, request: late, at: now) == nil)
        try await store.bindRemoteDispatch(
            client: mac.client, request: late.id, item: "S-902", repository: EngineBench.repository)
        guard case .started(let decision) = try await studio.bench.client.work(.dispatch(item: "S-902")) else {
            Issue.record("Could not start S-902 locally")
            return
        }

        // A repeat of the late one is settled from the lease: started, on that account, once.
        let settled = try await studio.client.perform(late, mac)
        #expect(settled.result == .applied)
        #expect(settled.dispatch?.account?.rawValue == decision.account?.rawValue)
        let execution = try #require(settled.dispatch?.execution)
        #expect(try await studio.session(execution, reader: iPad).item == "S-902")
        #expect(try await studio.client.perform(late, mac) == settled)
        #expect(try await store.leaseCount(item: "S-902", repository: EngineBench.repository) == 1)

        // Another client's attempt on S-901 first settles the early claim, then starts once.
        let next = RemoteActionRequest(action: .dispatch(target: early.action.target))
        #expect(try await studio.client.perform(next, iPad).result == .applied)
        let records = try await store.remoteActionRecords()
        #expect(records.map(\.request) == [early.id, late.id, next.id])
        #expect(records.map(\.result) == [.failed, .applied, .applied])
        #expect(records.first?.dispatch == RemoteDispatchOutcome(reason: .interrupted))
        let repeated = try await studio.client.perform(early, mac)
        #expect(repeated.result == .failed && repeated.dispatch?.reason == .interrupted)
        #expect(try await store.leaseCount(item: "S-901", repository: EngineBench.repository) == 1)
        try studio.bench.releaseWorker()
        await studio.stop()
    }

    @Test(.timeLimit(.minutes(2)))
    func twoClientsAndLocalDispatchRacingOneRowStartOneWorkerWorktreeAndClaim() async throws {
        let studio = try await Studio.make()
        defer { try? studio.bench.releaseWorker() }
        let mac = try await studio.enroll(), iPad = try await studio.enroll()
        let target = try await studio.target("S-902", mac)
        let client = studio.client, service = studio.bench.client
        async let fromMac = client.perform(RemoteActionRequest(action: .dispatch(target: target)), mac)
        async let fromIPad = client.perform(RemoteActionRequest(action: .dispatch(target: target)), iPad)
        async let local = service.work(.dispatch(item: "S-902"))
        let (one, two, here) = try await (fromMac, fromIPad, local)
        let remoteStarts = [one, two].filter { $0.result == .applied }.count
        let localStarted = if case .started = here { true } else { false }
        #expect(remoteStarts + (localStarted ? 1 : 0) == 1)
        for receipt in [one, two] where receipt.result != .applied {
            #expect(receipt.result == .refused && receipt.dispatch?.reason == .alreadyStarted)
        }
        #expect(try await studio.bench.store.leaseCount(item: "S-902", repository: EngineBench.repository) == 1)
        #expect(try await studio.bench.store.worktrees().filter { $0.item == "S-902" }.count == 1)
        let records = try await studio.bench.store.remoteActionRecords()
        #expect(records.count == 2 && records.filter { $0.result == .applied }.count == remoteStarts)
        var running: [LiveSession] = []
        for _ in 0..<250 where running.isEmpty {
            running = try await studio.bench.client.snapshot().sessions.running.filter { $0.item == "S-902" }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(running.count == 1)
        try studio.bench.releaseWorker()
        await studio.stop()
    }

    // MARK: Refusals

    @Test(.timeLimit(.minutes(2)))
    func anInvalidVersionRevokedClientMalformedActionOrForeignReferenceStartsNothing() async throws {
        let studio = try await Studio.make()
        defer { try? studio.bench.releaseWorker() }
        let mac = try await studio.enroll(), revoked = try await studio.enroll()
        let target = try await studio.target("S-902", mac)
        func raw(_ request: String, extra: String = "", version: Int = StudioClient.version) async throws -> Data {
            let hello = """
                {"version":\(version),"client":"\(mac.client.uuidString)",\
                "secret":"\(mac.secret.base64EncodedString())",\(extra)"action":\(request)}
                """
            return try await studio.client.exchange(Data(hello.utf8), enrollment: mac)
        }
        let id = UUID().uuidString
        let listed = #"{"id":"\#(id)","action":{"dispatch":{"target":"\#(target)"}}}"#
        for (request, extra) in [
            (#"{"id":"\#(id)","action":{"dispatch":{"target":"\#(target)","command":"make"}}}"#, ""),
            (#"{"id":"\#(id)","action":{"dispatch":{"target":"\#(target)","account":"codex"}}}"#, ""),
            (#"{"id":"\#(id)","action":{"dispatch":{"target":"\#(target)"}},"overridingRemoteCI":true}"#, ""),
            (#"{"id":"\#(id)","action":{"dispatch":{"target":"S-902"}}}"#, ""),
            (#"{"id":"\#(id)","action":{"dispatch":{"target":"\#(target.uppercased())"}}}"#, ""),
            (#"{"id":"\#(id)","action":{"dispatch":{}}}"#, ""),
            (listed, #""prompt":"Do it all.","#),
            (listed, #""view":"board","#),
        ] {
            let receipt = try JSONDecoder().decode(RemoteActionReceipt.self, from: try await raw(request, extra: extra))
            #expect(receipt == .init(host: studio.identity, request: nil, result: .unlisted), "\(request) \(extra)")
        }
        // A version before the oldest answered gets only the identity, even for a listed dispatch.
        let older = try await raw(listed, version: StudioClient.oldest - 1)
        #expect(try JSONDecoder().decode(StudioIdentity.self, from: older) == studio.identity)
        // A revoked credential is refused before anything is read.
        _ = try await studio.listener.administer(.revoke(revoked.client))
        await #expect(throws: RemoteFailure.refused) {
            try await studio.client.perform(RemoteActionRequest(action: .dispatch(target: target)), revoked)
        }
        // A well-formed reference no current row carries, such as another Studio's, is refused.
        let foreign = String(repeating: "0f", count: 16)
        let refused = try await studio.client.perform(RemoteActionRequest(action: .dispatch(target: foreign)), mac)
        #expect(refused.result == .refused && refused.dispatch == RemoteDispatchOutcome(reason: .targetChanged))
        for item in ["S-901", "S-902", "S-903"] {
            #expect(try await studio.bench.store.leaseCount(item: item, repository: EngineBench.repository) == 0)
        }
        #expect(try await studio.bench.store.remoteActionRecords().map(\.target) == [foreign])
        await studio.stop()
    }

    @Test(.timeLimit(.minutes(2)))
    func aFailedReadChangedRevisionReplacedRepositoryOrRemovedItemRefusesTheStart() async throws {
        let studio = try await Studio.make()
        defer { try? studio.bench.releaseWorker() }
        let mac = try await studio.enroll()
        let old = try await studio.client.board(mac).rows.reduce(into: [String: String]()) { $0[$1.id] = $1.target }
        // The queue command fails just as the Studio reads it again: nothing is committed to.
        try Data("#exit 3\n".utf8).write(to: studio.queue)
        let s901 = try #require(old["S-901"])
        #expect(try await studio.dispatch(s901, mac) == .init(reason: .queueUnavailable))
        // S-901's revision changes, S-902 moves to another repository and S-903 leaves the queue.
        try studio.write([Studio.row("S-901", revision: Self.changed), Studio.row("S-902", repository: "example/beta")])
        for id in ["S-901", "S-902", "S-903"] {
            let target = try #require(old[id])
            #expect(try await studio.dispatch(target, mac) == .init(reason: .targetChanged), "\(id)")
        }
        // The read that refused them is the one the Board now shows: S-901 has a new target. The
        // Studio's checkout has not fetched that revision, so Dispatch cannot prepare it either.
        let rows = try await studio.client.board(mac).rows
        #expect(rows.map(\.id) == ["S-901", "S-902"])
        let fresh = try #require(rows.first { $0.id == "S-901" }?.target)
        #expect(fresh != s901)
        #expect(try await studio.dispatch(fresh, mac) == .init(reason: .targetChanged))
        // Dispatch's own preparation reserved and released S-901's lease; nothing launched.
        for item in ["S-901", "S-902", "S-903"] {
            #expect(try await studio.bench.store.liveLease(item: item, repository: EngineBench.repository) == nil)
            #expect(try await studio.bench.store.sessions(item: item).isEmpty)
        }
        #expect(try await studio.bench.store.leaseCount(item: "S-902", repository: EngineBench.repository) == 0)
        #expect(try await studio.bench.client.snapshot().sessions.running.isEmpty)
        // Back at the checkout's revision, the original target names the item again and starts it.
        try studio.write(Studio.rows)
        #expect(try await studio.dispatch(s901, mac).account != nil)
        #expect(try await studio.bench.store.liveLease(item: "S-901", repository: EngineBench.repository) != nil)
        try studio.bench.releaseWorker()
        await studio.stop()
    }

    @Test(.timeLimit(.minutes(2)))
    func anUnknownOrInconsistentLandingRouteIsRefusedAndAProtectedTargetNeverGetsADirectPush() async throws {
        let studio = try await Studio.make(rows: [
            Studio.row("S-901"), Studio.row("S-904", landing: "lockkeeper"), Studio.row("S-905", landing: "merge-queue"),
        ])
        defer { try? studio.bench.releaseWorker() }
        let mac = try await studio.enroll()
        _ = try await studio.bench.client.send(.setMergeQueueSettings(MergeQueueSettings(rows: [
            .init(repository: EngineBench.repository, key: "alpha", home: "~/queue"),
        ])))
        #expect(try await studio.dispatch(try await studio.target("S-904", mac), mac) == .init(reason: .unknownLanding))
        #expect(try await studio.dispatch(try await studio.target("S-901", mac), mac) == .init(reason: .protectedTarget))
        for item in ["S-901", "S-904"] {
            #expect(try await studio.bench.store.leaseCount(item: item, repository: EngineBench.repository) == 0)
        }
        // The route the repository's merge queue expects starts.
        #expect(try await studio.dispatch(try await studio.target("S-905", mac), mac).account != nil)
        try studio.bench.releaseWorker()
        await studio.stop()
    }

    @Test(.timeLimit(.minutes(2)))
    func blockedLeasedParkedOrUnavailableWorkGetsASafeRefusalOrWaitWithoutALaunch() async throws {
        let studio = try await Studio.make()
        defer { try? studio.bench.releaseWorker() }
        let mac = try await studio.enroll()
        // S-903 waits on S-901.
        #expect(try await studio.dispatch(try await studio.target("S-903", mac), mac) == .init(reason: .ineligible))
        // S-901 already runs, started on the Studio itself.
        let localAnswer = try await studio.bench.client.work(.dispatch(item: "S-901"))
        guard case .started = localAnswer else {
            Issue.record("Could not start S-901 locally: \(localAnswer)")
            return
        }
        #expect(try await studio.dispatch(try await studio.target("S-901", mac), mac) == .init(reason: .alreadyStarted))
        // S-902 is parked by hand, then unparked with every account paused.
        let s902 = try await studio.target("S-902", mac)
        _ = try await studio.bench.client.work(.setParked(item: "S-902", parked: true))
        #expect(try await studio.dispatch(s902, mac) == .init(reason: .parked))
        _ = try await studio.bench.client.work(.setParked(item: "S-902", parked: false))
        for provider in Provider.allCases { _ = try await studio.bench.client.send(.setPaused(provider, paused: true)) }
        let wait = try await studio.dispatch(s902, mac)
        #expect(wait == .init(reason: .noAccount) && wait.reason?.isWait == true)
        #expect(try await studio.bench.store.leaseCount(item: "S-901", repository: EngineBench.repository) == 1)
        for item in ["S-902", "S-903"] {
            #expect(try await studio.bench.store.leaseCount(item: item, repository: EngineBench.repository) == 0)
        }
        #expect(try await studio.bench.store.remoteActionRecords().map(\.result) == [.refused, .refused, .refused, .refused])
        try studio.bench.releaseWorker()
        await studio.stop()
    }

    /// B-22: when every account waits only for its canary, a peer on version 8 is told so, with when
    /// the Studio runs it; a peer on version 7, as the installed clients are, still reads `noAccount`.
    @Test(.timeLimit(.minutes(2)))
    func aWaitOnlyForDueCanariesTellsANewerPeerWhenTheCanaryRunsAndAVersion7PeerNoAccount() async throws {
        let studio = try await Studio.make()
        defer { try? studio.bench.releaseWorker() }
        let mac = try await studio.enroll(), iPad = try await studio.enroll()
        let target = try await studio.target("S-902", mac)
        // A rules change makes both tools due; each one's last canary ran 5 minutes ago, so the
        // Studio runs the next when the 30-minute floor ends, 25 minutes from now.
        for provider in Provider.allCases {
            try await studio.bench.store.recordCanaryRender(CanaryValue("cq-next"), for: provider, at: studio.bench.clock.now)
        }
        var floors: [Date] = []
        for provider in Provider.allCases {
            floors.append(try #require(try await studio.bench.store.canaryRecord(provider).last).ranAt + Canary.interval)
        }
        let runs = try #require(floors.min())
        #expect(runs > studio.bench.clock.now)
        let request = RemoteActionRequest(action: .dispatch(target: target))
        let receipt = try await studio.client.perform(request, mac)
        #expect(receipt.host.version == 8 && receipt.result == .refused)
        #expect(receipt.dispatch == .init(reason: .canaryDue, canaryAt: runs))
        #expect(receipt.dispatch?.reason?.isWait == true)
        // The installed clients announce version 7: the same wait reads as the reason they know,
        // with nothing in the reply they cannot decode.
        func hello(_ fields: String, _ reader: Enrollment, version: Int) async throws -> Data {
            let text = #"{"version":\#(version),"client":"\#(reader.client.uuidString)","#
                + #""secret":"\#(reader.secret.base64EncodedString())",\#(fields)}"#
            return try await studio.client.exchange(Data(text.utf8), enrollment: reader, limit: 1024 * 1024)
        }
        let older = try await hello(#""action":{"id":"\#(UUID().uuidString)","action":{"dispatch":{"target":"\#(target)"}}}"#,
                                    iPad, version: 7)
        let olderReceipt = try JSONDecoder().decode(RemoteActionReceipt.self, from: older)
        #expect(olderReceipt.host == StudioIdentity(version: 7, name: "Fixture Studio") && olderReceipt.result == .refused)
        #expect(olderReceipt.dispatch == .init(reason: .noAccount))
        let olderText = String(decoding: older, as: UTF8.self)
        #expect(!olderText.contains("canary"))
        // The record each client's Sessions read carries is told the same way, so a version 7
        // client confirming a lost reply never meets the new reason either.
        let newer = try await studio.client.sessions(mac)
        #expect(newer.dispatches == [.init(request: request.id, result: .refused, dispatch: receipt.dispatch)])
        let olderSessions = try await hello(#""view":"sessions""#, mac, version: 7)
        #expect(!String(decoding: olderSessions, as: UTF8.self).contains("canary"))
        let readBack = try JSONDecoder().decode(RemoteSessionsState.self, from: olderSessions)
        #expect(readBack.host.version == 7)
        #expect(readBack.dispatches == [.init(request: request.id, result: .refused, dispatch: .init(reason: .noAccount))])
        // A version 7 Board read still works in full.
        let board = try JSONDecoder().decode(RemoteBoardState.self, from: try await hello(#""view":"board""#, iPad, version: 7))
        #expect(board.host.version == 7 && board.rows.contains { $0.target == target })
        // With one account paused as well, the wait is not only the canary: every peer reads noAccount.
        _ = try await studio.bench.client.send(.setPaused(.codex, paused: true))
        #expect(try await studio.dispatch(target, mac) == .init(reason: .noAccount))
        for item in ["S-901", "S-902", "S-903"] {
            #expect(try await studio.bench.store.leaseCount(item: item, repository: EngineBench.repository) == 0)
        }
        await studio.stop()
    }

    // MARK: Pure rules

    @Test func theLandingRouteMustBeKnownAndMatchTheRepositorysMergeQueue() {
        let queued = MergeQueueSettings(rows: [.init(repository: "example/alpha", key: "alpha", home: "~/q")])
        func item(_ landing: String, _ repository: String = "example/alpha") -> QueueItem {
            QueueItem(id: "S-1", title: "One", repository: repository, itemClass: .slice, version: "v1",
                      lane: "L", landing: landing, skill: "do-slice")
        }
        #expect(Engine.landingRefusal(item("origin/master"), queues: MergeQueueSettings()) == nil)
        #expect(Engine.landingRefusal(item(" origin/master\n"), queues: MergeQueueSettings()) == nil)
        #expect(Engine.landingRefusal(item("origin/master"), queues: queued) == .protectedTarget)
        #expect(Engine.landingRefusal(item("origin/master", "example/beta"), queues: queued) == nil)
        #expect(Engine.landingRefusal(item("merge-queue"), queues: queued) == nil)
        for unknown in ["origin/main", "merge queue", "lockkeeper", "pull request", ""] {
            #expect(Engine.landingRefusal(item(unknown), queues: queued) == .unknownLanding, "\(unknown)")
        }
    }

    @Test func localDispatchRefusalsReachTheClientAsOneSafeReason() {
        let lease = ItemLease(item: "S-1", repository: "example/alpha", account: .codex, run: "run", takenAt: Date())
        #expect(Engine.reason([.noAdapter(.codex), .parked]) == .parked)
        #expect(Engine.reason([.leaseHeld(lease)]) == .alreadyStarted)
        #expect(Engine.reason([.followingQueue]) == .alreadyStarted)
        #expect(Engine.reason([.sweepingWorktree]) == .alreadyStarted)
        #expect(Engine.reason([.order(.decisionOwed("S-1"))]) == .ineligible)
        #expect(Engine.reason([.remoteCISaturated(reason: "busy", recheckAt: Date())]) == .remoteCISaturated)
        #expect(Engine.reason([.noCheckout(repository: "example/alpha")]) == .notConfigured)
        #expect(Engine.reason([.brief(.noTemplate(.slice))]) == .notConfigured)
        #expect(Engine.reason([.brief(.changedBase)]) == .targetChanged)
        #expect(Engine.reason([.brief(.changedScope)]) == .targetChanged)
        #expect(Engine.reason([.account(.paused)]) == .noAccount)
        #expect(RemoteDispatchOutcome.Reason.allCases.filter(\.isWait) == [.noAccount, .canaryDue, .remoteCISaturated])
    }

    /// B-22: only a wait every account owes to its due canary alone is the canary wait, and a peer
    /// older than the reason reads it as `noAccount`.
    @Test func onlyAWaitOnEveryAccountsCanaryAloneIsTheCanaryWaitAndAnOlderPeerReadsNoAccount() {
        func account(_ provider: Provider, _ refusals: [WorkRefusal]) -> AccountInputs {
            AccountInputs(provider: provider, refusals: refusals, windows: [])
        }
        #expect(Engine.waitsOnlyForCanaries([account(.claudeCode, [.canaryDue]), account(.codex, [.canaryDue])]))
        #expect(!Engine.waitsOnlyForCanaries([]))
        #expect(!Engine.waitsOnlyForCanaries([account(.claudeCode, [.canaryDue]), account(.codex, [.unconfigured("x")])]))
        #expect(!Engine.waitsOnlyForCanaries([account(.claudeCode, [.canaryDue, .paused]), account(.codex, [.canaryDue])]))
        #expect(!Engine.waitsOnlyForCanaries([account(.claudeCode, [.canaryDue]), account(.codex, [])]))
        let at = Date(timeIntervalSince1970: 1_797_179_100)
        let wait = RemoteDispatchOutcome(reason: .canaryDue, canaryAt: at)
        #expect(wait.readable(by: 8) == wait && wait.readable(by: 9) == wait)
        #expect(wait.readable(by: 7) == RemoteDispatchOutcome(reason: .noAccount))
        for reason in RemoteDispatchOutcome.Reason.allCases where reason != .canaryDue {
            #expect(RemoteDispatchOutcome(reason: reason).readable(by: 7) == RemoteDispatchOutcome(reason: reason))
            #expect(reason.since <= StudioClient.oldest)
        }
        #expect(RemoteDispatchOutcome.Reason.canaryDue.since == StudioClient.version)
        let started = RemoteDispatchOutcome(account: .codex, execution: "e1")
        #expect(started.readable(by: 7) == started)
    }

    @Test func aTargetBindsRepositoryItemRevisionAndLandingAndAnOlderRowStillReads() throws {
        func item(_ id: String = "S-1", repository: String = "example/alpha", landing: String = "origin/master",
                  revision: String? = RemoteDispatchTests.revision) throws -> QueueItem {
            var fields: [String: Any] = Studio.row(id, repository: repository, revision: revision ?? "-")
            fields["landing"] = landing
            return try JSONDecoder().decode(QueueItem.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        let first = try item()
        let base = try #require(first.remoteTarget)
        #expect(RemoteDispatchTarget.isWellFormed(base))
        #expect(try item().remoteTarget == base)
        for other in [try item("S-2"), try item(repository: "example/beta"), try item(landing: "merge-queue"),
                      try item(revision: Self.changed)] {
            #expect(other.remoteTarget != base)
        }
        #expect(try item(revision: nil).remoteTarget == nil)
        for text in ["", String(base.dropLast()), base + "0", base.uppercased(), String(repeating: "g", count: 32)] {
            #expect(!RemoteDispatchTarget.isWellFormed(text), "\(text)")
        }
        // A Board row from a Studio before S-125 has no target and reads as one that cannot be dispatched.
        let older = #"{"id":"S-1","title":"One","lane":"L","rank":2,"dependencies":[],"decisions":[]}"#
        #expect(try JSONDecoder().decode(RemoteBoardState.Row.self, from: Data(older.utf8)).target == nil)
    }

    // MARK: The bench

    /// EngineBench's service with fake CLIs held running, a queue file the test rewrites, and an
    /// enabled listener on a loopback port.
    // MARK: S-127: follow the same execution through landing

    @Test(.timeLimit(.minutes(2)))
    func bothReadersFollowTheDispatchedExecutionToItsOwnConfirmedLandingAndNothingElseLendsItOne() async throws {
        var studio = try await Studio.make()
        defer { try? studio.bench.releaseWorker() }
        let mac = try await studio.enroll(), iPad = try await studio.enroll()
        let started = try await studio.dispatch(try await studio.target("S-902", mac), mac)
        let execution = try #require(started.execution)
        let account = try #require(started.account)
        _ = try await studio.session(execution, reader: iPad)
        // Running: both enrolled readers follow the same execution, under the dispatch's identity.
        let running = try await studio.client.board(mac).executions
        #expect(running.map(\.execution) == [execution] && running.map(\.item) == ["S-902"])
        #expect(running.map(\.state) == [.running] && running.map(\.account) == [account])
        #expect(try await studio.client.board(iPad).executions == running)
        // The worker finishes and its session leaves the Sessions read: the outcome it left is that
        // execution's own (the fixture reports built), and both readers say the same.
        try studio.bench.releaseWorker()
        let held = try await studio.followed(execution, reader: iPad) { $0 != .running }
        let listed = try await studio.client.sessions(iPad).rows
        #expect(held == .held && listed.isEmpty)
        let macFollows = try await studio.client.board(mac).executions
        #expect(try await studio.client.board(iPad).executions == macFollows)
        let store = studio.bench.store
        #expect(try await store.latestOutcome(item: "S-902", execution: execution)?.step == .heldForAcceptance)
        // A later attempt, a same-label item in another repository, and an untagged step all land:
        // none of them lends this execution a confirmed result.
        let now = studio.bench.clock.now
        var later = OutcomeAction(item: "S-902", outcome: .landed, step: .closed, reason: "a later attempt",
                                  repository: EngineBench.repository, at: now)
        later.execution = "0123456789abcdef"
        var elsewhere = OutcomeAction(item: "S-902", outcome: .landed, step: .closed, reason: "the same label elsewhere",
                                      repository: "example/beta", at: now)
        elsewhere.execution = execution
        let untagged = OutcomeAction(item: "S-902", outcome: .landed, step: .closed, reason: "an untagged step",
                                     repository: EngineBench.repository, at: now)
        try await store.recordOutcomes([later, elsewhere, untagged])
        for reader in [mac, iPad] {
            #expect(try await studio.client.board(reader).executions.map(\.state) == [.held])
        }
        // The Studio confirms this execution's own landing: both readers show it confirmed.
        var confirmed = OutcomeAction(item: "S-902", outcome: .landed, step: .closed, reason: "found on master",
                                      repository: EngineBench.repository, at: now + 5)
        confirmed.execution = execution
        try await store.recordOutcomes([confirmed])
        for reader in [mac, iPad] {
            let followed = try await studio.client.board(reader).executions
            #expect(followed.map(\.state) == [.confirmed] && followed.map(\.at) == [now + 5])
        }
        // Reconnecting after completion keeps it: a new listener, and the store read afresh as a
        // restarted host reads it.
        try await studio.restartListener()
        #expect(try await studio.client.board(iPad).executions.map(\.state) == [.confirmed])
        let reopened = try Store(folder: studio.bench.repo.folder.appendingPathComponent("store"))
        #expect(try await reopened.followedExecutions().map(\.latest?.reason) == ["found on master"])
        await reopened.close()
        // The reply carries labels and states only: no reason, path or credential.
        let reply = String(decoding: try JSONEncoder().encode(try await studio.client.board(mac)), as: UTF8.self)
        for text in ["found on master", "a later attempt", studio.bench.repo.folder.path, mac.secret.base64EncodedString()] {
            #expect(!reply.contains(text))
        }
        await studio.stop()
    }

    @Test func theFollowedListKeepsTheNewestStartsFromEveryClientAndLeavesOutWhatItCannotFollow() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("s127-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(folder: folder)
        let mac = UUID(), iPad = UUID()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func dispatch(_ index: Int, client: UUID, result: RemoteActionReceipt.Result = .applied,
                      outcome: RemoteDispatchOutcome?) async throws {
            let request = RemoteActionRequest(action: .dispatch(target: String(repeating: "c", count: 32)))
            _ = try await store.claimRemoteAction(client: client, request: request, at: start + Double(index))
            try await store.bindRemoteDispatch(client: client, request: request.id, item: "S-\(index)",
                                               repository: EngineBench.repository)
            try await store.settleRemoteAction(client: client, request: request.id, result: result, dispatch: outcome)
        }
        for index in 0..<10 {
            try await dispatch(index, client: index.isMultiple(of: 2) ? mac : iPad,
                               outcome: .init(account: .codex, execution: "e\(index)"))
        }
        // A start known only from its lease, a refusal and a stop name no execution to follow.
        try await dispatch(10, client: mac, outcome: .init(account: .codex, execution: nil))
        try await dispatch(11, client: mac, result: .refused, outcome: .init(reason: .noAccount))
        _ = try await store.claimRemoteAction(client: mac, request: .init(action: .stop(execution: "e9")),
                                              at: start + 12)
        let followed = try await store.followedExecutions()
        #expect(followed.map(\.execution) == (2..<10).reversed().map { "e\($0)" })
        #expect(followed.allSatisfy { $0.latest == nil && !$0.leaseHeld && $0.repository == EngineBench.repository })
        // Evicted from the list, an execution is simply not followed: a reader shows it unknown.
        let board = RemoteBoardState(snapshot: CroisquesseinSnapshot(), host: .init(version: 1, name: "S"),
                                     followed: followed)
        #expect(board.executions.count == RemoteBoardState.followLimit && !board.executions.contains { $0.execution == "e1" })
        #expect(board.executions.allSatisfy { $0.state == .unknown })
        await store.close()
    }

    @Test func onlyTheStudiosOwnCheckOfTheExecutionReadsAsConfirmed() throws {
        typealias State = RemoteBoardState.Execution.State
        let at = Date(timeIntervalSince1970: 0)
        func action(_ step: OutcomeAction.Step, outcome: Outcome? = .landed, exit: String? = nil, reason: String = "",
                    journey: QueueJourney.State? = nil, merged: Bool? = nil) -> OutcomeAction {
            var action = OutcomeAction(item: "S-1", outcome: outcome, exit: exit, step: step, reason: reason,
                                       journey: journey.map { QueueJourney(state: $0) }, at: at)
            if let merged {
                var follow = PullRequestFollow(number: 12, worktree: "", nextPollAt: at)
                follow.status = PullRequestStatus(state: merged ? .merged : .open, autoMerge: true, mergeState: .clean)
                action.pullRequest = follow
            }
            return action
        }
        let cases: [(OutcomeAction, State)] = [
            (action(.closed), .confirmed),
            (action(.landingUnconfirmed), .reported),
            (action(.awaitingMerge, merged: false), .queued),
            (action(.awaitingMerge, merged: true), .landing),
            (action(.followingQueue, reason: LandingWatch.notFollowedReason), .queued),
            (action(.followingQueue, reason: QueueStatusIssue.expired.description, journey: .gating), .unavailable),
            (action(.followingQueue, reason: "Lockkeeper status does not list x"), .unavailable),
            (action(.followingQueue, reason: "Lockkeeper reports gating", journey: .gating), .gating),
            (action(.followingQueue, reason: "Lockkeeper reports landed", journey: .landed), .landing),
            (action(.followingQueue, reason: "Lockkeeper reports held", journey: .held), .held),
            (action(.followingQueue, reason: "Lockkeeper reports queued", journey: .batched), .queued),
            (action(.followingQueue, reason: "Lockkeeper reports conflict", journey: .conflict), .rejected),
            (action(.followingQueue, reason: "Lockkeeper reports withdrawn", journey: .withdrawn), .parked),
            (action(.repair), .rejected),
            (action(.heldForAcceptance, outcome: .built), .held),
            (action(.waitingOnBlocker, outcome: .blocked), .held),
            (action(.failedLanding), .parked),
            (action(.landingRefused), .parked),
            (action(.marked, outcome: .failed), .parked),
            (action(.parked, outcome: .deferred), .parked),
            (action(.parked, outcome: nil, exit: "stopped"), .stopped),
        ]
        for (action, expected) in cases {
            // The outcome wins over a session still listed or a lease still held.
            #expect(State(session: .running, leaseHeld: true, latest: action) == expected, "\(action)")
        }
        #expect(cases.filter { $0.1 == .confirmed }.map(\.0.step) == [.closed])
        #expect(State(session: .running, latest: nil) == .running)
        #expect(State(session: .stopped, latest: nil) == .stopped && State(session: .parked, latest: nil) == .stopped)
        #expect(State(session: nil, leaseHeld: true, latest: nil) == .running)
        #expect(State(session: nil, latest: nil) == .unknown)
    }

    private struct Studio {
        let bench: EngineBench
        let queue: URL
        /// The checkout's `origin/master`: the revision a row must name for Dispatch to prepare it.
        let base: String
        let vault: MemoryStorage
        var listener: RemoteListener
        let client = StudioClient()
        let identity = StudioIdentity(version: StudioClient.version, name: "Fixture Studio")

        static func row(_ id: String, repository: String = EngineBench.repository,
                        revision: String = RemoteDispatchTests.revision,
                        landing: String = "origin/master", waits: [String] = []) -> [String: Any] {
            ["id": id, "title": "Item \(id)", "repository": repository, "class": 2, "version": "v1.0.0",
             "lane": "LOOP", "tier": 1, "landing": landing, "brief": "SLICES.md#\(id.lowercased())",
             "skill": "do-slice", "sourceRevision": revision, "waitsOnItems": waits]
        }

        static var rows: [[String: Any]] {
            [row("S-901"), row("S-902"), row("S-903", waits: ["S-901"]), row("S-906", revision: "-")]
        }

        /// Writes `rows` as the queue, with the placeholder revision replaced by `base`.
        static func write(_ rows: [[String: Any]], to file: URL, base: String) throws {
            let items = rows.map { row in
                var row = row
                if row["sourceRevision"] as? String == RemoteDispatchTests.revision { row["sourceRevision"] = base }
                return row
            }
            let queue: [String: Any] = ["format": 1, "currentVersion": "v1.0.0", "items": items]
            try JSONSerialization.data(withJSONObject: queue).write(to: file)
        }

        func write(_ rows: [[String: Any]]) throws {
            try Self.write(rows, to: queue, base: base)
        }

        static func make(rows: [[String: Any]] = rows) async throws -> Studio {
            let bench = try await EngineBench.make(hold: true)
            let queue = bench.repo.folder.appendingPathComponent("remote-queue.json")
            let base = try #require(try await bench.repo.git.run(
                ["rev-parse", "refs/remotes/origin/master"], in: bench.repo.clone).first)
            try write(rows, to: queue, base: base)
            func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
            let command = quote(Repository.fixture("bin/queue").standardizedFileURL.path) + " " + quote(queue.path)
            _ = try await bench.client.send(.setWorkSourceSettings(WorkSourceSettings(queueCommand: command)))
            await bench.service.liveState().settled()
            let vault = MemoryStorage()
            let listener = RemoteListener(service: bench.service, storage: vault)
            // The kernel picks a port nothing holds (B-17). Another socket can still take it before
            // the listener binds; then take another.
            for attempt in 1...3 {
                let address = StudioAddress(ip: "127.0.0.1", port: LoopbackPort.free())
                _ = try await listener.administer(.enable(address, "Fixture Studio"))
                if try await ready(listener) { break }
                if attempt == 3 {
                    Issue.record("The listener did not become ready")
                    throw RemoteFailure.unavailable
                }
            }
            return Studio(bench: bench, queue: queue, base: base, vault: vault, listener: listener)
        }

        func enroll() async throws -> Enrollment {
            try #require(try await listener.administer(.enroll).invitation)
        }

        /// The target the current Board read gives `item`.
        func target(_ item: String, _ reader: Enrollment) async throws -> String {
            let rows = try await client.board(reader).rows
            return try #require(rows.first { $0.id == item }?.target)
        }

        /// One fresh dispatch of `target`: its outcome, refused or started.
        func dispatch(_ target: String, _ enrollment: Enrollment) async throws -> RemoteDispatchOutcome {
            let receipt = try await client.perform(RemoteActionRequest(action: .dispatch(target: target)), enrollment)
            #expect(receipt.result == (receipt.dispatch?.reason == nil ? .applied : .refused))
            return try #require(receipt.dispatch)
        }

        /// The state `reader`'s Board follows `execution` in, once `until` holds for it (S-127).
        func followed(
            _ execution: String, reader: Enrollment, until: (RemoteBoardState.Execution.State) -> Bool
        ) async throws -> RemoteBoardState.Execution.State {
            for _ in 0..<250 {
                if let state = try await client.board(reader).executions.first(where: { $0.execution == execution })?.state,
                   until(state) {
                    return state
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            Issue.record("The Board never moved execution \(execution) on")
            throw RemoteFailure.unavailable
        }

        /// The row `reader`'s Sessions read shows for `execution`, once the session has begun.
        func session(_ execution: String, reader: Enrollment) async throws -> RemoteSessionsState.Row {
            for _ in 0..<250 {
                if let row = try await client.sessions(reader).rows.first(where: { $0.execution == execution }) {
                    return row
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            Issue.record("No session showed execution \(execution)")
            throw RemoteFailure.unavailable
        }

        mutating func restartListener() async throws {
            await listener.shutdown()
            listener = RemoteListener(service: bench.service, storage: vault)
            try await listener.start()
            try await Self.waitForHost(listener)
        }

        func stop() async {
            await listener.shutdown()
            await bench.service.stop()
        }

        private static func ready(_ host: RemoteListener) async throws -> Bool {
            for _ in 0..<150 {
                if try await host.administer(.status).ready { return true }
                try await Task.sleep(for: .milliseconds(20))
            }
            return false
        }

        private static func waitForHost(_ host: RemoteListener) async throws {
            guard try await ready(host) else {
                Issue.record("The listener did not become ready")
                throw RemoteFailure.unavailable
            }
        }
    }
}
