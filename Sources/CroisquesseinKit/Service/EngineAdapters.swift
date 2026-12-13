import Darwin
import Foundation

/// The CLI adapters for one snapshot of the service's settings. Sessions keep the adapter
/// they started with, and later requests can build a new set.
struct EngineAdapters: Sendable {
    struct Settings: Equatable, Sendable {
        let searchPath: CLISearchPath
        let environment: EnvironmentSettings
        let stop: StopSettings

        init(store: Store) async throws {
            searchPath = try await store.cliSearchPath()
            environment = try await store.environmentSettings()
            stop = try await store.stopSettings()
        }
    }

    var adapters: [Provider: any AgentAdapter] = [:]
    var unavailable: [Provider: String] = [:]

    static func load(
        _ settings: Settings, home: URL, runner: any ProcessRunner, clock: any CroisquesseinClock,
        providers: [Provider] = Provider.allCases,
        variable: @Sendable (String) -> String? = { name in getenv(name).map { String(cString: $0) } }
    ) async -> EngineAdapters {
        let locator = CLILocator(runner: runner, clock: clock, home: home)
        let paths = settings.searchPath.urls(home: home).map(\.path) + CLILocator.systemPath
        let baseEnvironment = ["HOME": home.path, "PATH": paths.joined(separator: ":")]
        let template = settings.stop.verificationStopCommand
        let verification: CommandVerificationAdapter? = template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil : CommandVerificationAdapter(
                template: template, runner: runner, clock: clock, home: home, environment: baseEnvironment)
        var result = EngineAdapters()
        for provider in providers {
            switch await locator.locate(provider, in: settings.searchPath) {
            case .found(let path, let version):
                let policy = EnvironmentPolicy(provider: provider, settings: settings.environment, home: home.path)
                var environment = baseEnvironment
                for name in policy.variables where environment[name] == nil {
                    environment[name] = variable(name)
                }
                let executable = URL(fileURLWithPath: path)
                switch provider {
                case .claudeCode:
                    result.adapters[provider] = ClaudeAdapter(
                        executable: executable, runner: runner, clock: clock, environment: environment,
                        grace: settings.stop.grace, verification: verification, cliVersion: version, policy: policy)
                case .codex:
                    result.adapters[provider] = CodexAdapter(
                        executable: executable, runner: runner, clock: clock, environment: environment,
                        grace: settings.stop.grace, verification: verification, cliVersion: version, policy: policy)
                }
            case .notFound:
                result.unavailable[provider] = "\(provider.executableName) was not found on the CLI search path"
            case .versionUnreadable(let path, let problem):
                result.unavailable[provider] = "\(path) could not report its version: \(detail(of: problem))"
            case .checking:
                break
            }
        }
        return result
    }

    private static func detail(of problem: CLIVersionProblem) -> String {
        switch problem {
        case .couldNotStart(let detail): detail
        case .exited(let status, let detail): detail.isEmpty ? "exit status \(status)" : detail
        case .signalled(let signal): "signal \(signal)"
        case .printedNothing: "no output"
        case .timedOut: "timed out"
        }
    }
}
