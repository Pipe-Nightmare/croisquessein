import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

/// S-80: Settings → Checkouts maps each repository the queue names to its main checkout. The service refuses a
/// folder that is no main checkout, with the reason, and stores nothing for it.
@Suite struct CheckoutSettingsTests {
    /// A `TempRepo` whose `origin` names `example/alpha`, so storing it for that repository warns of nothing.
    private func alpha() async throws -> TempRepo {
        let repo = try await TempRepo.make()
        try await repo.git.run(["remote", "set-url", "origin", "https://github.com/example/alpha.git"], in: repo.clone)
        return repo
    }

    /// A service on its own store whose home is the repository's temporary folder, checking with its git.
    private func service(_ store: URL, _ repo: TempRepo, runner: any ProcessRunner = SystemProcessRunner()) -> RunService {
        RunService(folder: store, clock: ManualClock(), home: repo.folder, processRunner: runner, checkoutGit: repo.git)
    }

    private func set(_ service: RunService, _ repository: String, _ folder: String) async -> ServiceResponse {
        await service.handle(.setCheckout(repository: repository, folder: folder))
    }

    private func checkouts(_ service: RunService) async -> [Checkout] {
        await service.state().checkouts
    }

    @Test func aStoredFolderAnswersForItsRepositoryAfterTheStoreReopens() async throws {
        let store = try TemporaryFolder()
        let repo = try await alpha()
        let first = service(store.url, repo)
        guard case .state(let answer) = await set(first, "example/alpha", repo.clone.path) else {
            Issue.record("the folder was refused")
            return
        }
        #expect(answer.checkouts == [Checkout(repository: "example/alpha", folder: repo.clone.path)])
        await first.stop()

        let reopened = service(store.url, repo)
        #expect(await reopened.checkoutFolder(for: "example/alpha")?.path == repo.clone.path)
        #expect(await reopened.checkoutFolder(for: "example/beta") == nil)
        #expect(await checkouts(reopened) == [Checkout(repository: "example/alpha", folder: repo.clone.path)])
        await reopened.stop()
    }

    @Test func aMissingFolderAFileAndAFolderThatIsNoCheckoutAreRefusedAndNotStored() async throws {
        let store = try TemporaryFolder()
        let repo = try await alpha()
        let service = service(store.url, repo)
        let missing = repo.folder.appendingPathComponent("nowhere").path
        let file = repo.clone.appendingPathComponent("README.md").path
        let plain = repo.folder.appendingPathComponent("home").path
        #expect(await set(service, "example/alpha", missing) == .refused("\(missing) does not exist"))
        #expect(await set(service, "example/alpha", file) == .refused("\(file) is a file, not a folder"))
        #expect(await set(service, "example/alpha", plain) == .refused("\(plain) is not a git checkout"))
        #expect(await set(service, "example/alpha", "repository")
            == .refused("repository is not a full path; start it with / or ~/"))
        #expect(await checkouts(service) == [])
        await service.stop()
    }

    @Test func aFolderInsideACheckoutIsRefusedNamingItsTop() async throws {
        let store = try TemporaryFolder()
        let repo = try await alpha()
        try repo.write("Sources/main.swift", "", in: repo.clone)
        let service = service(store.url, repo)
        let inside = repo.clone.appendingPathComponent("Sources").path
        guard case .refused(let reason) = await set(service, "example/alpha", inside) else {
            Issue.record("a folder inside a checkout was stored")
            return
        }
        #expect(reason.hasPrefix("\(inside) is inside the checkout at "))
        #expect(reason.hasSuffix("/repository; give its top folder"))
        #expect(await checkouts(service) == [])
        await service.stop()
    }

    @Test func aLinkedWorktreeIsRefusedNamingItsMainCheckout() async throws {
        let store = try TemporaryFolder()
        let repo = try await alpha()
        let worktree = repo.worktreeRoot.appendingPathComponent("alpha-S-1", isDirectory: true)
        try await repo.git.run(["worktree", "add", "--quiet", "-b", "linked", worktree.path], in: repo.clone)
        let service = service(store.url, repo)
        guard case .refused(let reason) = await set(service, "example/alpha", worktree.path) else {
            Issue.record("a linked worktree was stored")
            return
        }
        #expect(reason.hasPrefix("\(worktree.path) is a linked worktree of "))
        #expect(reason.hasSuffix("/repository; give the main checkout"))
        #expect(await checkouts(service) == [])
        await service.stop()
    }

    @Test func aCheckoutWhoseOriginNamesAnotherRepositoryIsStoredWithAWarning() async throws {
        let store = try TemporaryFolder()
        let repo = try await alpha()
        try await repo.git.run(["remote", "set-url", "origin", "git@github.com:example/beta.git"], in: repo.clone)
        let service = service(store.url, repo)
        _ = await set(service, "example/alpha", repo.clone.path)
        #expect(await checkouts(service) == [Checkout(
            repository: "example/alpha", folder: repo.clone.path, warning: "origin names example/beta, not example/alpha")])

        try await repo.git.run(["remote", "set-url", "origin", "https://github.com/Example/Alpha.git"], in: repo.clone)
        _ = await set(service, "example/alpha", repo.clone.path)
        #expect(await checkouts(service) == [Checkout(repository: "example/alpha", folder: repo.clone.path)])
        await service.stop()
    }

    @Test func aPathStartingWithTildeResolvesAgainstTheGivenHome() async throws {
        let store = try TemporaryFolder()
        let repo = try await alpha()
        let service = service(store.url, repo)
        _ = await set(service, "example/alpha", "~/repository")
        #expect(await checkouts(service) == [Checkout(repository: "example/alpha", folder: "~/repository")])
        #expect(await service.checkoutFolder(for: "example/alpha")?.path == repo.clone.path)
        #expect(CheckoutSettings.resolve("~/a/b", home: URL(fileURLWithPath: "/Users/x")).path == "/Users/x/a/b")
        #expect(CheckoutSettings.resolve("/a/b", home: URL(fileURLWithPath: "/Users/x")).path == "/a/b")
        await service.stop()
    }

    @Test func anEmptyFolderRemovesTheRowAndLeavesTheOthers() async throws {
        let store = try TemporaryFolder()
        let repo = try await alpha()
        let service = service(store.url, repo)
        _ = await set(service, "example/alpha", repo.clone.path)
        _ = await set(service, "example/beta", repo.clone.path)
        _ = await set(service, "example/alpha", "  ")
        #expect(await checkouts(service).first?.warning == "origin names example/alpha, not example/beta")
        #expect(await checkouts(service).map(\.repository) == ["example/beta"])
        #expect(await service.checkoutFolder(for: "example/alpha") == nil)
        await service.stop()
    }

    @Test func aRepositoryInTheQueueWithNoFolderIsListedAsMissing() async throws {
        let store = try TemporaryFolder()
        let repo = try await alpha()
        let rows = ["S-1": "example/alpha", "S-2": "example/beta", "S-3": "example/beta"].sorted { $0.key < $1.key }.map {
            #"{"id":"\#($0.key)","title":"Item","repository":"\#($0.value)","class":2,"version":"v1.0.0","#
                + #""lane":"LOOP","tier":1,"landing":"origin/master","brief":"SLICES.md","skill":"do-slice"}"#
        }
        let runner = FakeProcessRunner { _ in .exits(0, lines: [#"{"format":1,"items":["# + rows.joined(separator: ",") + "]}"]) }
        let service = service(store.url, repo, runner: runner)
        await service.start()
        _ = await service.handle(.setWorkSourceSettings(WorkSourceSettings(queueCommand: "queue")))
        await service.liveState().settled()
        _ = await set(service, "example/alpha", repo.clone.path)
        #expect(await checkouts(service) == [
            Checkout(repository: "example/alpha", folder: repo.clone.path),
            Checkout(repository: "example/beta", folder: ""),
        ])
        #expect(await service.checkoutFolder(for: "example/beta") == nil)
        await service.stop()
    }

    @Test func aRemotesRepositoryIsItsLastTwoPathPartsWithoutGit() {
        #expect(CheckoutValidator.repositoryName("git@github.com:owner/name.git") == "owner/name")
        #expect(CheckoutValidator.repositoryName("https://github.com/owner/name") == "owner/name")
        #expect(CheckoutValidator.repositoryName("ssh://git@host:22/group/sub/name.git/") == "sub/name")
        #expect(CheckoutValidator.repositoryName("name") == nil)
    }

    @Test func theSettingsStoreUnderTheWorkSourceKey() async throws {
        let store = try TemporaryFolder()
        let opened = try Store(folder: store.url)
        try await opened.setCheckoutSettings(CheckoutSettings(checkouts: [Checkout(repository: "o/n", folder: "~/n")]))
        #expect(try await opened.setting(CheckoutSettings.settingKey) == #"{"checkouts":[{"folder":"~/n","repository":"o/n"}]}"#)
        await opened.close()
    }
}
