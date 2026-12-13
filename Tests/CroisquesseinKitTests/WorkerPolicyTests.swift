import CroisquesseinKit
import CroisquesseinTestSupport
import Foundation
import Testing

@Suite struct WorkerPolicyTests {
    private let clock = ManualClock()
    private var policy: WorkerPolicy {
        var policy = WorkerPolicy()
        policy.capable = "Atlas"
        policy.fast = "Swiftlet"
        policy.effort = "high"
        policy.fastEffort = "low"
        policy.allowance = .init(model: "Atlas", start: clock.now, end: clock.now + 60, factor: 3)
        return policy
    }

    private var request: WorkerPolicy.Request {
        .init(tier: .fast, boundedMechanical: true, capabilities: [
            "Atlas": .init(efforts: ["high"], units: 12),
            "Swiftlet": .init(efforts: ["low"], units: 6),
        ])
    }

    @Test func promotionOnlyAppliesWithinHalfOpenWindow() {
        let saved = policy
        #expect(saved.resolve(request, at: clock.now - 1).model == "Swiftlet")
        #expect(saved.resolve(request, at: clock.now).factor == 3)
        clock.advance(by: .seconds(59))
        let before = saved.resolve(request, at: clock.now)
        #expect(before.model == "Atlas" && before.effort == "high")
        #expect(before.units == 4 && !before.canSplit)
        clock.advance(by: .seconds(1))
        let after = saved.resolve(request, at: clock.now)
        #expect(after.model == "Swiftlet" && after.effort == "low")
        #expect(after.units == 6 && after.factor == 1 && after.canSplit)
        var normal = request
        normal.tier = .default
        #expect(saved.resolve(normal, at: clock.now).units == 12)
    }

    @Test func reversedOrEmptyDatesAndBadFactorsNeverDiscount() {
        var settings = policy
        for end in [-1.0, 0] {
            settings.allowance?.end = clock.now + end
            #expect(settings.resolve(request, at: clock.now).factor == 1)
        }
        settings = policy
        settings.allowance?.factor = 0
        #expect(settings.resolve(request, at: clock.now).model == "Swiftlet")
    }

    @Test func scopeAndPriceMustBothSupportFast() {
        var task = request
        let later = clock.now + 61
        task.boundedMechanical = false
        #expect(policy.resolve(task, at: later).reason == .unsafe)
        task = request
        task.capabilities["Swiftlet"] = nil
        #expect(!policy.resolve(task, at: later).canSplit)
        var settings = policy
        settings.fast = settings.capable
        #expect(!settings.resolve(request, at: later).canSplit)
        settings.fast = ""
        #expect(settings.resolve(request, at: later).model == "Atlas")
        task.capabilities = [:]
        #expect(settings.resolve(task, at: later).reason == .unavailable)
    }

    @Test func exclusionsPinsAndUnsupportedEffort() {
        var settings = policy
        var task = request
        settings.effort = "unknown"
        task.pin = "Atlas"
        let choice = settings.resolve(task, at: clock.now + 90)
        #expect(choice.reason == .pinned && choice.model == "Atlas" && !choice.canSplit)
        #expect(choice.effort == nil && choice.effortFallback)
        task.pin = "Swiftlet"
        #expect(settings.resolve(task, at: clock.now).model == "Swiftlet")
        task.boundedMechanical = false
        #expect(settings.resolve(task, at: clock.now).model == nil)
        task.boundedMechanical = true
        settings.excluded = ["Swiftlet"]
        #expect(settings.resolve(task, at: clock.now).reason == .incompatiblePin)
        #expect(settings.resolve(request, at: clock.now + 90).model == "Atlas")
        task.pin = "other"
        task.capabilities["other"] = .init(efforts: [], units: 1)
        #expect(settings.resolve(task, at: clock.now).model == nil)
        settings.excluded.append("Atlas")
        #expect(settings.resolve(request, at: clock.now).reason == .excluded)
    }

    @Test func accountSettingsSurviveServiceRestart() async throws {
        let folder = try TemporaryFolder()
        let service = RunService(folder: folder.url, clock: clock, home: folder.url)
        let client = ServiceClient(connector: InProcessServiceConnector(service: service))
        var settings = WorkerSettings()
        settings[.codex].policy = policy
        settings[.codex].preview = request.capabilities
        #expect(try await client.send(.setWorkerSettings(settings)).workerSettings == settings)
        await client.disconnect()
        await service.stop()
        let restarted = RunService(folder: folder.url, clock: clock, home: folder.url)
        let saved = await restarted.state().workerSettings
        #expect(saved?[.codex].policy == policy)
        #expect(saved?[.claudeCode].policy == WorkerPolicy())
        await restarted.stop()
    }
}
