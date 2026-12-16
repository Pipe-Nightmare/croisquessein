import Foundation

/// A scenario: one account's adapter run against a fake CLI and a fixture stream, on a clock the
/// steps move by hand (SLICES.md, "A scenario run"). Paths are relative to the scenario file's
/// folder. Nothing in the format is provider-specific.
///
/// ```json
/// {
///   "account": "claude-code",
///   "item": "S-900",
///   "prompt": "Add a greeting to README.md.",
///   "stream": "../streams/claude-complete.jsonl",
///   "bin": "../bin",
///   "start": "2026-12-10T12:00:00Z",
///   "timeZone": "UTC",
///   "steps": [{ "advance": 30 }, { "run": true }]
/// }
/// ```
///
/// A scenario with `worktree` or `landed` steps runs them against a scratch repository: a bare
/// `origin` whose `master` holds one commit, and a clone of it. It needs no account, prompt,
/// stream or `bin` unless it also has a `run` step.
///
/// A scenario with `canary` steps (S-13) records `canaryValue` as rendered for both tools, then
/// asks each step's account for its canary through the fake CLI in `bin`, replaying the step's
/// stream, against a scratch store on the scenario's clock.
///
/// A `readUsage` step reads each account's usage once through the ledger (S-26), from the
/// scenario's `usage` paths, and the export's `usage` holds the ledger's state after it. With
/// `usage` set, a `run` step that ends at a limit records the limit error in the ledger (S-27).
/// With `rules` set too (S-28), each account's eligibility under them, with the scenario's
/// `paused` accounts and any canary steps' results, is recorded after every step, with each
/// account's next reset and what a ready item no account can take waits for (S-30).
///
/// Every session runs through its adapter's `EnvironmentPolicy` (S-25): `inherited` stands for
/// Croisquessein's own environment, `environment` for Settings → Environment, and the fixture
/// variable `CROISQUESSEIN_FIXTURE` is allowed on top. The session's `arguments` show the paths
/// opened, and a stream's `#env-names` line shows the names the child saw.
///
/// A `start` step (S-18) launches the session and waits for its first message without waiting
/// for its exit; a later `stop` step stops it cleanly with the scenario's `gracePeriod` and
/// `verificationStop` command, advancing the clock through the grace period. With `sibling`, a
/// process outside the session's group runs beside it, and the export says whether it survived.
///
/// An `edit` step (S-20) writes a file in an item's worktree, made by an earlier `worktree` step.
/// From that step on the item's worktree is snapshotted as a running item's is: once an `advance`
/// reaches the snapshot interval (3 minutes) since the last, and at an `exit` step, which stands
/// for the item's CLI exiting. The export's `snapshots` holds each attempt and `snapshotLogs` the
/// `git log` of each item's `refs/croisquessein/snapshots/<item>`.
///
/// A `readRemoteCI` step (S-69) reads the remote CI queue once through `RemoteCI`, running the
/// fake `ci-queue` in `bin` on the fixture file it names. From then on the export's `remoteCI`
/// records the queue after every step, so each reading's source and age show as the clock moves.
///
/// With `capture` set (S-21), each `run` step's session is captured on exit through `ExitCapture`:
/// it runs in its item's worktree when an earlier `worktree` step made one, so the diffstat
/// measures from that worktree's base, and `configCommit` stands for the account's last render.
/// The export's `captures` holds each record as the store returns it and its run folder's files.
///
/// A `handoff` step (S-22) moves the item to the step's account after a captured `run` step: the
/// item's snapshot is checked out in its worktree, the bundle written to the run folder, and the
/// account's fake CLI launched there with it, replaying the step's stream. The export's `handoffs`
/// holds the bundle, the worktree's files after the restore, the branch tip before and after, and
/// the prompt the fake CLI recorded (its `#record-prompt` directive).
///
/// A `run` step's own `stream` replays that stream instead of the scenario's, for that run only.
/// With `capture` and `usage` both set (S-29), and no `worktree` step, captured sessions go to the
/// ledger's store, so their tokens count toward its capacity profiles, and the export's
/// `capacityLog` records each account's windows and capacity profile after every `readUsage` and
/// `run` step.
///
/// A `drop` step (S-34) drops a queue row on an account, as the board's drag does: the fixture
/// `queue` in `bin` prints the step's queue file as the work source, and `Dispatcher` checks the
/// order and the account, takes the lease, makes the item's worktree in the scratch repository,
/// writes the brief from the scenario's `prompts` and launches the account's fake CLI there,
/// replaying the step's stream to its exit. Both accounts have passed their canary, and the
/// scenario's `paused` accounts are paused. The export's `drops` holds each drop's outcome, and
/// `decisions` the run folder's decision log after the last step.
///
/// An `outcomes` step (S-41, `OutcomeScenario.swift`) acts on fixture receipts, each in its own
/// item's worktree in the scratch repository, then follows the merge queue once. The export's
/// `outcomes` holds every step taken with its reason, and `repairs` the repair items made.
///
/// A `dispatch` step (S-37) is Dispatch on a board card: the same bench, but `AccountChooser` picks
/// the account under the scenario's `accountOrder`, and the picked account's fake CLI replays its
/// stream from the step's `streams`. `tier` and `park` steps change a row's tier or park it by
/// hand. The export's `dispatches` holds each Dispatch's outcome, and `bestAccount` the best
/// account now after the last step.
///
/// An `unattended` step (S-42, `UnattendedScenario.swift`) runs `UnattendedRun` over a queue file
/// in the scratch repository to its bound, on the same bench as `dispatch` steps, with scripted
/// usage at each boundary. The export's `unattended` holds each run's items, stop, ledger and files.
///
/// A `resume` step (S-50, `ResumeScenario.swift`), after a captured `run` or `handoff` step, asks
/// the resume policy where and when the item resumes, given the step's account states. A resume
/// then hands the item off as a `handoff` step does; a wait or a park launches nothing. The
/// export's `resumes` holds each decision and what the item kept.
///
/// A `supervise` step (S-23) launches the scenario's session in its item's worktree, made by an
/// earlier `worktree` step, under runaway detection with the scenario's `runaway` settings, the
/// fake `lease-status` in `bin` printing the `runaway.lease` fixture. Once the session's first
/// message is in, the clock moves to each no-progress check in turn, for the step's seconds. A
/// session still running then is stopped cleanly, but not parked. The export's `runaways` holds
/// the checks, the rule that fired, the lease the session held or waited on and the item's parks.
/// S-24's `runaway.history` gives the account completed sessions first, `runaway.limits` its session
/// limits, and the export's `rules` how every rule read.
///
/// A `runAtReset` step waits for the named account’s next reset before starting its fixture run.
/// A `metrics` step (S-55, `MetricsScenario.swift`) stores a month file's records in a fresh store
/// and exports every account's figures at the month's `now` in the export's `metrics`.
public struct Scenario: Codable, Equatable, Sendable {
    /// One step, in order, setting exactly one field: move the clock forward `advance` seconds,
    /// `run` a session to its exit, make the `worktree` of an item, or report an item `landed`
    /// (confirmed on the remote) so its worktree is removed if clean, ask an account for its
    /// `canary`, `readUsage` (S-26), or `start` a session and later `stop` it (S-18).
    public struct Step: Codable, Equatable, Sendable {
        public var advance: Double?
        public var run: Bool?
        public var worktree: String?
        public var landed: String?
        public var canary: CanaryStep?
        public var readUsage: Bool?
        public var start: Bool?
        public var stop: Bool?
        public var edit: EditStep?
        public var exit: String?
        /// The remote CI fixture `ci-queue` prints (S-69), relative to the scenario file.
        public var readRemoteCI: String?
        /// Hands the scenario's item to another account (S-22).
        public var handoff: HandoffStep?
        /// The stream a `run` step replays instead of the scenario's (S-29). Not a step of its own.
        public var stream: String?
        /// Drops a queue row on an account (S-34).
        public var drop: DropStep?
        /// Acts on fixture receipts' outcomes (S-41).
        public var outcomes: OutcomesStep?
        /// Dispatches a queue row, letting Croisquessein choose the account (S-37).
        public var dispatch: DispatchStep?
        /// Changes a queue row's tier by hand (S-37).
        public var tier: TierStep?
        /// Parks or unparks a queue row by hand (S-37).
        public var park: ParkStep?
        /// Decides where and when the stopped item resumes (S-50).
        public var resume: ResumeStep?
        /// Runs the scenario's session under runaway detection for this many seconds (S-23).
        public var supervise: Double?
        /// Runs an unattended run to its bound (S-42).
        public var unattended: UnattendedStep?
        public var runAtReset: RunAtResetStep?
        /// Works out the figures from a month of stored records (S-55).
        public var metrics: MetricsStep?
        /// Stores fixture receipts and exports the saved results (S-61).
        public var improvementNotes: [String]?
        /// A file of accepted improvements and their surrounding sessions (S-65).
        public var improvementEffects: String?
        var inboxAnswer: InboxAnswerScenario?
        var morningSummary: MorningSummaryInput?
        var inboxFiling: FilingScenario?
        /// Combines held tracker commits in a standalone scratch repository (S-74).
        public var heldBatch: HeldBatchScenario.Kind?
        /// Replays captured tool results for push-refusal evidence (S-72).
        public var refusedPush: [RefusedPushScenario.Session]?
        public init(
            advance: Double? = nil, run: Bool? = nil, worktree: String? = nil, landed: String? = nil,
            canary: CanaryStep? = nil, readUsage: Bool? = nil, start: Bool? = nil, stop: Bool? = nil,
            edit: EditStep? = nil, exit: String? = nil, readRemoteCI: String? = nil, handoff: HandoffStep? = nil,
            stream: String? = nil, drop: DropStep? = nil, outcomes: OutcomesStep? = nil, dispatch: DispatchStep? = nil,
            tier: TierStep? = nil, park: ParkStep? = nil, resume: ResumeStep? = nil,
            supervise: Double? = nil, unattended: UnattendedStep? = nil, runAtReset: RunAtResetStep? = nil,
            metrics: MetricsStep? = nil, improvementNotes: [String]? = nil,
            heldBatch: HeldBatchScenario.Kind? = nil, refusedPush: [RefusedPushScenario.Session]? = nil
        ) {
            self.advance = advance
            self.run = run
            self.worktree = worktree
            self.landed = landed
            self.canary = canary
            self.readUsage = readUsage
            self.start = start
            self.stop = stop
            self.edit = edit
            self.exit = exit
            self.readRemoteCI = readRemoteCI
            self.handoff = handoff
            self.supervise = supervise
            self.stream = stream
            self.drop = drop
            self.outcomes = outcomes
            self.dispatch = dispatch
            self.tier = tier
            self.park = park
            self.resume = resume
            self.unattended = unattended
            self.runAtReset = runAtReset
            self.metrics = metrics
            self.improvementNotes = improvementNotes
            self.heldBatch = heldBatch
            self.refusedPush = refusedPush
        }
    }

    public struct RunAtResetStep: Codable, Equatable, Sendable {
        public var account: Provider
        public var run: UnattendedStep
    }

    /// A `dispatch` step (S-37): the queue file, the row dispatched, and the stream each account's
    /// fake CLI replays if it is picked, by provider (`claude-code`, `codex`).
    public struct DispatchStep: Codable, Equatable, Sendable {
        public var queue: String
        public var item: String
        public var streams: [String: String]
        public init(queue: String, item: String, streams: [String: String]) {
            self.queue = queue
            self.item = item
            self.streams = streams
        }
    }

    /// A `tier` step (S-37): the queue file, the row and the tier it is given by hand.
    public struct TierStep: Codable, Equatable, Sendable {
        public var queue: String
        public var item: String
        public var tier: Int
        public init(queue: String, item: String, tier: Int) {
            self.queue = queue
            self.item = item
            self.tier = tier
        }
    }

    /// A `park` step (S-37): the queue file, the row, and whether it is parked or unparked.
    public struct ParkStep: Codable, Equatable, Sendable {
        public var queue: String
        public var item: String
        public var parked: Bool
        public init(queue: String, item: String, parked: Bool) {
            self.queue = queue
            self.item = item
            self.parked = parked
        }
    }

    /// A `drop` step (S-34): the queue file the fixture `queue` command prints, the row dropped,
    /// the account it is dropped on and the stream that account's fake CLI replays.
    public struct DropStep: Codable, Equatable, Sendable {
        public var queue: String
        public var item: String
        public var account: Provider
        public var stream: String
        public init(queue: String, item: String, account: Provider, stream: String) {
            self.queue = queue
            self.item = item
            self.account = account
            self.stream = stream
        }
    }

    /// Runaway detection for `supervise` steps (S-23): Settings → Runaway detection's thresholds,
    /// SPEC.md's by default, and the lease fixture the fake `lease-status` prints. S-24 adds the
    /// burn-rate multiple, the scenario account's session limits and its completed sessions so far.
    public struct RunawayScenario: Codable, Equatable, Sendable {
        /// The lease JSON fixture, relative to the scenario file. Absent: no lease command is set.
        public var lease: String?
        public var noProgressMinutes: Double?
        public var repeatLimit: Int?
        public var burnMultiple: Double?
        /// The scenario account's session limits. Absent: none set.
        public var limits: SessionLimits?
        /// Completed sessions the account ran before the scenario, stored before the first
        /// `supervise` step so the burn rule has a normal rate. Absent: none, so it is learning.
        public var history: [HistorySession]?
        public init(
            lease: String? = nil, noProgressMinutes: Double? = nil, repeatLimit: Int? = nil,
            burnMultiple: Double? = nil, limits: SessionLimits? = nil, history: [HistorySession]? = nil
        ) {
            self.lease = lease
            self.noProgressMinutes = noProgressMinutes
            self.repeatLimit = repeatLimit
            self.burnMultiple = burnMultiple
            self.limits = limits
            self.history = history
        }
    }

    /// One completed session from before the scenario (S-24): its tokens and minutes.
    /// A completed session that spent `tokens` evenly over `minutes`, checked once a minute, so its
    /// working rate (B-25) is `tokens / minutes`.
    public struct HistorySession: Codable, Equatable, Sendable {
        public var tokens: Int
        public var minutes: Double
        public init(tokens: Int, minutes: Double) {
            self.tokens = tokens
            self.minutes = minutes
        }

        /// Its token total at each whole minute from `start`.
        func tokenChecks(from start: Date) -> [TokenCheck] {
            let whole = Int(minutes.rounded(.down))
            guard whole > 0 else { return [] }
            return (1...whole).map { minute in
                TokenCheck(at: start.addingTimeInterval(Double(minute) * 60), tokens: Int(Double(tokens) * Double(minute) / minutes))
            }
        }
    }

    /// A `handoff` step (S-22): the account the item moves to and the stream its fake CLI replays.
    public struct HandoffStep: Codable, Equatable, Sendable {
        public var account: Provider
        public var stream: String
        public init(account: Provider, stream: String) {
            self.account = account
            self.stream = stream
        }
    }

    /// An `edit` step (S-20): writes `contents` to `file`, a path inside the item's worktree.
    public struct EditStep: Codable, Equatable, Sendable {
        public var item: String
        public var file: String
        public var contents: String
        public init(item: String, file: String, contents: String) {
            self.item = item
            self.file = file
            self.contents = contents
        }
    }

    /// A `canary` step: the account asked and the fixture stream its fake CLI replays as the
    /// answer.
    public struct CanaryStep: Codable, Equatable, Sendable {
        public var account: Provider
        public var stream: String
        public init(account: Provider, stream: String) {
            self.account = account
            self.stream = stream
        }
    }

    public var account: Provider?
    /// The item a `run` step works. Not needed by other steps.
    public var item: String?
    public var prompt: String?
    /// The fixture stream the fake CLI replays.
    public var stream: String?
    /// The fake CLIs' folder. The CLI is always taken from here, never from a search path.
    public var bin: String?
    /// The clock's starting time, ISO 8601.
    public var start: Date
    /// The time zone stated resets are read in. Default UTC, so exports are the same anywhere.
    public var timeZone: String?
    /// The canary value both tools' generated files are taken to carry, for `canary` steps.
    public var canaryValue: String?
    /// Where a `readUsage` step reads each account's usage, relative to the scenario file.
    public var usage: UsageSettings?
    /// Settings → Account rules (S-28). Set, with `usage`: eligibility is exported at every step.
    public var rules: AccountRules?
    /// The accounts paused for the whole scenario (S-28).
    public var paused: [Provider]?
    /// The clean stop's grace period in seconds, for `stop` steps. Default `StopSettings`'.
    public var gracePeriod: Double?
    /// The verification-stop command template for `stop` steps, run with `bin` first on `PATH`
    /// and the scenario's home as `HOME`. Absent: none is set.
    public var verificationStop: String?
    /// Whether a `stop` step starts a sibling process outside the session's group first.
    public var sibling: Bool?
    /// Settings → Environment for the scenario's sessions (S-25); `~` in a path is the scenario's
    /// home. Absent: no additions.
    public var environment: EnvironmentSettings?
    /// Variables standing for Croisquessein's own environment, beside the `PATH`, `HOME` and
    /// `CROISQUESSEIN_FIXTURE` every scenario sets, for the session's policy to filter (S-25).
    public var inherited: [String: String]?
    /// Settings → Runs' capture settings (S-21). Set: each `run` step's session is captured on
    /// exit, in its item's worktree when an earlier `worktree` step made one, and the export's
    /// `captures` holds the stored record and the run folder's files. The runs folder is the
    /// runner's, never this field's.
    public var capture: CaptureSettings?
    /// The config source commit the account's last render recorded, for a captured session to
    /// read (S-14's render rows). Absent: no render.
    public var configCommit: String?
    /// Settings → Prompts for `drop` steps (S-34). Absent: no template, so every drop is refused.
    public var prompts: PromptSettings?
    public var remoteCISettings: RemoteCISettings?
    /// Settings → Account order for `dispatch` steps (S-37). Absent: `AccountOrder.standard`.
    public var accountOrder: AccountOrder?
    /// Each account's allowed tiers for `dispatch` and `unattended` steps (S-48). Absent: every tier.
    public var accountTiers: AccountTiers?
    public var workerSettings: WorkerSettings?
    /// Runaway detection for `supervise` steps (S-23). Absent: SPEC.md's thresholds, no lease command.
    public var runaway: RunawayScenario?
    public var steps: [Step]
}

/// What a scenario run exports: every step with the clock's time, and each session's launch,
/// events, summary and exit class.
public struct ScenarioExport: Codable, Equatable, Sendable {
    public struct StepRecord: Codable, Equatable, Sendable {
        public var step: String
        public var clock: Date
    }

    public struct SessionRecord: Codable, Equatable, Sendable {
        public var item: String
        public var executable: String
        public var arguments: [String]
        public var workingDirectory: String
        public var startedAt: Date
        public var endedAt: Date
        public var events: [SessionEvent]
        /// Every message's text, in order.
        public var messages: [String]
        /// Every tool call's name, in order.
        public var toolCalls: [String]
        public var tokens: TokenCounts
        public var exit: ExitClass
    }

    /// A `worktree` or `landed` step's result. Paths are relative to the scratch folder.
    public struct WorktreeStepRecord: Codable, Equatable, Sendable {
        public var step: String
        public var item: String
        public var path: String?
        public var branch: String
        public var baseCommit: String?
        /// Whether the worktree folder exists and the branch exists after the step.
        public var worktreeExists: Bool
        public var branchExists: Bool
        /// A `landed` step's outcome: `removed`, `not landed`, `dirty: <files>` or `unknown`.
        public var removal: String?
    }

    /// A `stop` step's result (S-18).
    public struct StopRecord: Codable, Equatable, Sendable {
        public var item: String
        public var report: StopReport
        /// The session's exit class, read with `stopRequested: true`.
        public var exit: ExitClass
        /// Each line the fixture `verify-stop` recorded in the scenario's home, one per run.
        public var verificationRuns: [String]
        /// Whether the sibling process was still running after the stop; absent without one.
        public var siblingAlive: Bool?
    }

    /// One snapshot attempt (S-20), after an `advance` or at an `exit` step.
    public struct SnapshotStepRecord: Codable, Equatable, Sendable {
        public var step: String
        public var item: String
        public var reason: SnapshotReason
        /// The snapshot's commit; nil when the worktree was unchanged and none was added.
        public var commit: String?
        public var parent: String?
        /// The files the snapshot holds, sorted; empty when none was added.
        public var files: [String]
    }

    /// A `canary` step's result (S-13).
    public struct CanaryStepRecord: Codable, Equatable, Sendable {
        public var step: String
        public var account: Provider
        /// False when the canary reused a result from inside the last 30 minutes.
        public var launched: Bool
        public var arguments: [String]
        public var answer: String?
        public var passed: Bool
        public var reason: String?
    }

    public var scenario: String
    public var account: Provider?
    /// The temporary worktree the sessions ran in. Removed after the run.
    public var worktree: String
    public var steps: [StepRecord]
    public var sessions: [SessionRecord]
    /// Absent when the scenario has no worktree steps.
    public var worktrees: [WorktreeStepRecord]?
    /// Absent when the scenario has no canary steps.
    public var canaries: [CanaryStepRecord]?
    /// Each `stop` step's clean stop. Absent when the scenario has none.
    public var stops: [StopRecord]?
    /// Each tool's canary after the last step, and whether it may be given work. Absent when the
    /// scenario has no canary steps.
    public var config: ConfigState?
    public var eligibility: [String: String]?
    /// The ledger after the last `readUsage` step. Absent when the scenario has none.
    public var usage: LedgerState?
    /// Every snapshot attempt (S-20). Absent when the scenario has no `edit` or `exit` steps.
    public var snapshots: [SnapshotStepRecord]? = nil
    /// `git log --format="%H %s"` of each snapshotted item's ref after the last step, newest first.
    public var snapshotLogs: [String: [String]]? = nil
    /// The remote CI queue after each step from the first `readRemoteCI` on (S-69). Absent when
    /// the scenario has none.
    public var remoteCI: [RemoteCIStepRecord]? = nil
    /// Each account's eligibility after every step (S-28). Absent without `usage` and `rules`.
    public var eligibilityLog: [EligibilityStepRecord]? = nil
    /// Each captured session (S-21). Absent without the scenario's `capture`.
    public var captures: [CaptureStepRecord]? = nil
    /// Each `handoff` step (S-22). Absent when the scenario has none.
    public var handoffs: [HandoffStepRecord]? = nil
    /// Each account's windows and capacity profile after every `readUsage` and `run` step (S-29).
    /// Absent until an account has a capacity profile to show.
    public var capacityLog: [CapacityStepRecord]? = nil
    public var inboxAnswers: [InboxAnswerScenarioExport]? = nil
    public var inboxFilings: [FilingScenarioExport]? = nil

    /// The ledger's windows and capacity profiles after one step (S-29).
    public struct CapacityStepRecord: Codable, Equatable, Sendable {
        public struct Account: Codable, Equatable, Sendable {
            /// Each window as a view shows it, with its source.
            public var windows: [UsageWindowReading]
            /// Each window's tokens, items completed by tier, capacity with its evidence, and estimate.
            public var capacity: [CapacityWindow]
        }
        public var step: String
        public var clock: Date
        /// By account.
        public var accounts: [String: Account]
    }
    /// Every step taken on an `outcomes` step's receipts (S-41). Absent when the scenario has none.
    public var outcomes: [OutcomeStepRecord]? = nil
    /// The repair items the merge queue's rejections made (S-41). Absent without an `outcomes` step.
    public var repairs: [RepairItem]? = nil
    /// Each `resume` step's decision (S-50). Absent when the scenario has none.
    public var resumes: [ResumeStepRecord]? = nil

    /// Each `drop` step (S-34). Absent when the scenario has none.
    public var drops: [DropStepRecord]? = nil
    /// The run folder's decision log after the last step (S-34). Absent without `drop`,
    /// `dispatch`, `tier` or `park` steps.
    public var decisions: [Decision]? = nil
    /// Each `dispatch` step (S-37). Absent when the scenario has none.
    public var dispatches: [DispatchStepRecord]? = nil
    /// The best account now after the last step (S-37): Dispatch's pick for the queue's next
    /// eligible row that is not parked. Absent with no `dispatch` step, or when it is none.
    public var bestAccount: Provider? = nil
    /// Each `unattended` step's run (S-42). Absent when the scenario has none.
    public var unattended: [UnattendedStepRecord]? = nil
    public var runControlEvents: [RunControlEvent]? = nil

    /// A `dispatch` step's result (S-37).
    public struct DispatchStepRecord: Codable, Equatable, Sendable {
        public var step: String
        public var item: String
        /// `started`, `refused` or `waiting`.
        public var outcome: String
        /// The account picked; nil when none was.
        public var account: Provider?
        /// Every reason a refused Dispatch started nothing; empty otherwise.
        public var refusals: [String]
        /// The logged decision's line, for a start or a wait.
        public var decision: String?
    }

    /// A `drop` step's result (S-34).
    public struct DropStepRecord: Codable, Equatable, Sendable {
        public var step: String
        public var item: String
        public var account: Provider
        /// `started` or `refused`.
        public var outcome: String
        /// Every reason a refused drop started nothing; empty when it started.
        public var refusals: [String]
        /// The item's worktree, relative to the scratch folder, and its branch and base.
        public var worktree: String?
        public var branch: String?
        public var baseCommit: String?
        /// The brief's file, relative to the runs folder, and its text.
        public var briefFile: String?
        public var brief: String?
        /// What the account's fake CLI recorded: `cwd: <folder>`, then its prompt.
        public var prompt: String?
        /// The logged decision's line, such as `S-14 → Codex, chosen by hand`.
        public var decision: String?
        /// The departure from the order the work source logged, when the row was not its next.
        public var departure: String?
        /// The item's live lease after the step, or nil when it holds none.
        public var lease: ItemLease?
    }
    /// Each `supervise` step (S-23). Absent when the scenario has none.
    public var runaways: [RunawayStepRecord]? = nil
    /// Each `metrics` step's figures (S-55). Absent when the scenario has none.
    public var metrics: [MetricsStepRecord]? = nil
    public var improvementNotes: [ImprovementNotesScenario.Receipt]? = nil
    public var improvementEffects: [ImprovementEffect]? = nil
    public var morningSummaries: [MorningSummaryRecord]? = nil
    public var heldBatches: [HeldBatchScenario.Result]? = nil
    public var refusedPush: [RefusedPushScenario.Result]? = nil

    /// A `supervise` step's result (S-23).
    public struct RunawayStepRecord: Codable, Equatable, Sendable {
        public var step: String
        public var item: String
        /// Every no-progress check, in order.
        public var checks: [RunawayCheck]
        /// The rule that stopped the session, or nil when none did.
        public var stopped: RunawayStop?
        /// True when the session was still running at the step's end, and was stopped then.
        public var stillRunning: Bool
        /// The clean stop's steps, when it was stopped.
        public var stopSteps: [String]?
        public var exit: ExitClass
        /// The lease the session held or waited on, as its record keeps it.
        public var lease: LeaseRecord?
        /// The item's parks in the store after the step; empty when it was not parked.
        public var parked: [ParkedItem]
        /// The order over a queue holding the item and one other row after the step: a parked item
        /// is skipped, never offered again.
        public var order: OrderDecision
        /// Every rule as it read for the scenario's account (S-24).
        public var rules: [RunawayRuleStatus]? = nil
    }

    /// A `handoff` step's result (S-22).
    public struct HandoffStepRecord: Codable, Equatable, Sendable {
        public var step: String
        /// The bundle file, relative to the runs folder.
        public var bundleFile: String
        public var bundle: HandoffBundle
        /// The item's hand-off count after the step.
        public var count: Int
        /// The worktree's files git does not ignore, once the snapshot was checked out, sorted.
        public var worktreeFiles: [String]
        public var branchTipBefore: String?
        public var branchTipAfter: String?
        /// What the next account's fake CLI recorded: `cwd: <folder>`, then its prompt.
        public var prompt: String?
    }

    /// A `run` step's capture on exit (S-21): the record as the store holds it, and its run
    /// folder's files.
    public struct CaptureStepRecord: Codable, Equatable, Sendable {
        public var step: String
        /// The session's folder, relative to the runs folder.
        public var folder: String
        /// The record read back from the store.
        public var stored: CroisquesseinKit.SessionRecord
        /// Each file in the session's folder, by name, as written.
        public var files: [String: String]
    }

    /// Every account's eligibility after one step, judged at that step's clock.
    public struct EligibilityStepRecord: Codable, Equatable, Sendable {
        public var step: String
        public var clock: Date
        /// `eligible`, or every reason, by account.
        public var accounts: [String: String]
        /// Each account's next reset, ISO 8601, or `no known reset` (S-30).
        public var nextResets: [String: String]
        /// What a ready item that any account could take waits for: `eligible on <accounts>`,
        /// `held until <time> for <account>` or `held: no known reset` (S-30).
        public var itemWait: String
    }

    /// The remote CI queue after one step, read at that step's clock.
    public struct RemoteCIStepRecord: Codable, Equatable, Sendable {
        public var step: String
        public var clock: Date
        /// `notSet`, `notRead`, `fresh`, `stale` or `failed`.
        public var status: CommandRead.Status
        /// Seconds since the kept reading was read; nil with none.
        public var ageSeconds: Double?
        public var failure: String?
        public var runnerKinds: [RunnerKindReading]
    }
}

public enum ScenarioError: Error, Equatable, CustomStringConvertible {
    case unreadable(path: String, reason: String)
    case badStep(index: Int)
    /// A `canary` step needs the scenario's `canaryValue` and `bin`.
    case missingForCanary(String)
    /// A `stop` step needs a session started by an earlier `start` step.
    case nothingToStop(index: Int)
    case missingCLI(path: String)
    /// A `run` step needs the scenario's account, prompt, stream and `bin`.
    case missingForRun(String)
    /// An `edit` or `exit` step names an item with no worktree yet, or a file outside it.
    case badEdit(index: Int)
    /// A `readRemoteCI` step needs the scenario's `bin`.
    case missingForRemoteCI(String)
    /// A `handoff` step needs a captured `run` step for the scenario's item before it.
    case nothingToHandOff(index: Int)
    /// A `drop`, `dispatch`, `tier` or `park` step names a row its queue file does not hold.
    case badDrop(index: Int)
    /// A `supervise` step needs an earlier `worktree` step for the scenario's item.
    case nothingToSupervise(index: Int)
    case noScheduledStart(Provider)

    public var description: String {
        switch self {
        case .unreadable(let path, let reason): "cannot read scenario \(path): \(reason)"
        case .badStep(let index):
            "step \(index + 1) sets none, or more than one, of advance, run, worktree, landed, canary, readUsage, "
                + "start, stop, edit, exit, readRemoteCI, handoff, drop, dispatch, tier, park, resume, supervise, "
                + "unattended, runAtReset, metrics, improvementNotes, inboxAnswer, heldBatch, morningSummary, "
                + "refusedPush, inboxFiling and improvementEffects"
        case .nothingToStop(let index): "step \(index + 1) stops a session, but no start step began one"
        case .missingCLI(let path): "no fake CLI at \(path)"
        case .missingForRun(let field): "a run step needs the scenario's \(field)"
        case .missingForCanary(let field): "a canary step needs the scenario's \(field)"
        case .badEdit(let index): "step \(index + 1) needs an earlier worktree step for its item, and a file inside it"
        case .missingForRemoteCI(let field): "a readRemoteCI step needs the scenario's \(field)"
        case .nothingToHandOff(let index): "step \(index + 1) hands off an item, but no captured run step ran it"
        case .badDrop(let index): "step \(index + 1) drops an item its queue file does not hold"
        case .noScheduledStart(let provider): "the scheduled run did not start at \(provider.displayName)'s reset"
        case .nothingToSupervise(let index): "step \(index + 1) supervises an item, but no worktree step made its worktree"
        }
    }
}

/// Runs a scenario with the real adapter through `runner` (by default `SystemProcessRunner`, so
/// the fake CLI really runs), in a fresh temporary worktree, on a `ScenarioClock`.
public struct ScenarioRunner: Sendable {
    public let runner: any ProcessRunner

    public init(runner: any ProcessRunner = SystemProcessRunner()) {
        self.runner = runner
    }

    /// Runs the scenario at `file`. A scenario with `capture` writes its run folder under
    /// `runsFolder`, which outlives the run; nil keeps it in the scratch folder, removed after.
    public func run(
        scenarioAt file: URL, runsFolder: URL? = nil, morningSummaryNotifier: (any Notifier)? = nil,
        renderMorningSummary: (@Sendable (MorningSummary, TimeZone) -> String)? = nil
    ) async throws -> ScenarioExport {
        let scenario: Scenario
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            scenario = try decoder.decode(Scenario.self, from: Data(contentsOf: file))
        } catch {
            throw ScenarioError.unreadable(path: file.path, reason: "\(error)")
        }
        let folder = file.deletingLastPathComponent()
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("croisquessein-scenario-\(UUID().uuidString)", isDirectory: true)
        let worktree = scratch.appendingPathComponent("worktree", isDirectory: true)
        let home = scratch.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let clock = ScenarioClock(now: scenario.start)
        let timeZone = TimeZone(identifier: scenario.timeZone ?? "UTC") ?? TimeZone(identifier: "UTC")!
        let morningSummary = MorningSummaryScenario(clock: clock, timeZone: timeZone, forwardingTo: morningSummaryNotifier)
        var session: (adapter: any AgentAdapter, executable: URL)?
        var repository: ScratchRepository?
        var steps: [ScenarioExport.StepRecord] = []
        var sessions: [ScenarioExport.SessionRecord] = []
        var worktrees: [ScenarioExport.WorktreeStepRecord] = []
        var canaries: [ScenarioExport.CanaryStepRecord] = []
        var canaryStore: Store?
        var ledger: Ledger?
        var usage: LedgerState?
        var stops: [ScenarioExport.StopRecord] = []
        var started: StartedSession?
        var snapshots: [ScenarioExport.SnapshotStepRecord] = []
        var snapshotDue: [String: Date] = [:]
        var remoteCI: RemoteCI?
        var remoteCIRecords: [ScenarioExport.RemoteCIStepRecord] = []
        var eligibilityLog: [ScenarioExport.EligibilityStepRecord] = []
        var captures: [ScenarioExport.CaptureStepRecord] = []
        var captureStore: Store?
        var handoffs: [ScenarioExport.HandoffStepRecord] = []
        var resumes: [ScenarioExport.ResumeStepRecord] = []
        var outcomes: [ScenarioExport.OutcomeStepRecord]?
        var repairs: [RepairItem]?
        var capacityLog: [ScenarioExport.CapacityStepRecord] = []
        var inboxAnswers: [InboxAnswerScenarioExport] = []
        var inboxFilings: [FilingScenarioExport] = []
        // The ledger's store, which captured sessions share when there is no scratch repository (S-29).
        var usageStore: Store?
        func ledgerStore() throws -> Store {
            if let usageStore { return usageStore }
            let store = try Store(folder: scratch.appendingPathComponent("usage-store", isDirectory: true))
            usageStore = store
            return store
        }
        var drops: [ScenarioExport.DropStepRecord] = []
        var dropBench: (ledger: Ledger, source: WorkSource)?
        var dispatches: [ScenarioExport.DispatchStepRecord] = []
        var dispatcherUsed: Dispatcher?
        var runaways: [ScenarioExport.RunawayStepRecord] = []
        var unattended: [ScenarioExport.UnattendedStepRecord] = []
        var runControlEvents: [RunControlEvent] = []
        var metrics: [ScenarioExport.MetricsStepRecord] = []
        var improvementNotes: [ImprovementNotesScenario.Receipt]?
        var improvementEffects: [ImprovementEffect] = []
        var heldBatches: [HeldBatchScenario.Result] = []
        var refusedPush: [RefusedPushScenario.Result] = []
        let runsRoot = runsFolder ?? scratch.appendingPathComponent("runs", isDirectory: true)
        for (index, step) in scenario.steps.enumerated() {
            let set = [
                step.advance != nil, step.run != nil, step.worktree != nil, step.landed != nil, step.canary != nil,
                step.readUsage != nil, step.start != nil, step.stop != nil, step.edit != nil, step.exit != nil,
                step.readRemoteCI != nil, step.handoff != nil, step.drop != nil, step.outcomes != nil,
                step.dispatch != nil, step.tier != nil, step.park != nil,
                step.resume != nil, step.supervise != nil, step.unattended != nil, step.runAtReset != nil,
                step.metrics != nil, step.improvementNotes != nil, step.inboxAnswer != nil, step.heldBatch != nil,
                step.morningSummary != nil, step.refusedPush != nil, step.inboxFiling != nil, step.improvementEffects != nil,
            ]
            guard set.filter({ $0 }).count == 1 else { throw ScenarioError.badStep(index: index) }
            // A `resume` step decides first; a resume then runs as a `handoff` step (S-50).
            var resumed: Scenario.HandoffStep?
            if let resume = step.resume {
                let label = "resume"
                steps.append(.init(step: label, clock: clock.now))
                guard let item = scenario.item, let captureStore,
                      let previous = captures.last(where: { $0.stored.item == item })?.stored
                else { throw ScenarioError.nothingToHandOff(index: index) }
                let decided = try await ResumeScenario.decide(
                    resume, item: item, stopped: previous, store: captureStore,
                    git: repository?.git ?? Git(environment: Git.environment(home: home)), clock: clock, folder: folder,
                    label: label)
                resumes.append(decided.record)
                resumed = decided.handoff
            }
            if let seconds = step.advance {
                clock.advance(by: seconds)
                steps.append(.init(step: "advance \(Self.format(seconds))s", clock: clock.now))
            } else if step.start == true {
                steps.append(.init(step: "start", clock: clock.now))
                guard let item = scenario.item else { throw ScenarioError.missingForRun("item") }
                if session == nil {
                    session = try adapter(for: scenario, folder: folder, home: home, clock: clock, timeZone: timeZone)
                }
                guard let (adapter, executable) = session else { continue }
                let request = SessionRequest(item: item, prompt: scenario.prompt ?? "", worktree: worktree)
                let launched = try adapter.launch(request)
                let watcher = SessionWatcher(launched)
                await watcher.firstMessage()
                started = StartedSession(
                    session: launched, request: request, adapter: adapter, executable: executable, watcher: watcher,
                    startedAt: clock.now)
            } else if step.stop == true {
                steps.append(.init(step: "stop", clock: clock.now))
                guard let running = started else { throw ScenarioError.nothingToStop(index: index) }
                started = nil
                stops.append(await stop(running, scenario: scenario, home: home, clock: clock))
                sessions.append(Self.record(
                    request: running.request, executable: running.executable, adapter: running.adapter,
                    events: await running.watcher.allEvents(), startedAt: running.startedAt, endedAt: clock.now,
                    stopRequested: true))
            } else if step.run == true {
                steps.append(.init(step: "run", clock: clock.now))
                guard let item = scenario.item else { throw ScenarioError.missingForRun("item") }
                if session == nil {
                    session = try adapter(for: scenario, folder: folder, home: home, clock: clock, timeZone: timeZone)
                }
                guard var (adapter, executable) = session else { continue }
                if let stream = step.stream {
                    var other = scenario
                    other.stream = stream
                    (adapter, executable) = try self.adapter(
                        for: other, folder: folder, home: home, clock: clock, timeZone: timeZone)
                }
                // With `capture`, the session runs in its item's worktree when one was made (S-21).
                let live = scenario.capture != nil ? try await repository?.liveWorktree(item) : nil
                let folder = live.map { URL(fileURLWithPath: $0.path, isDirectory: true) } ?? worktree
                let request = SessionRequest(item: item, prompt: scenario.prompt ?? "", worktree: folder)
                let startedAt = clock.now
                let launched = try adapter.launch(request)
                let events = await launched.allEvents()
                sessions.append(Self.record(
                    request: request, executable: executable, adapter: adapter, events: events,
                    startedAt: startedAt, endedAt: clock.now))
                if let settings = scenario.capture, let exit = sessions.last?.exit {
                    if captureStore == nil {
                        let store = try repository?.manager.store
                            ?? (scenario.usage != nil
                                ? ledgerStore()
                                : Store(folder: scratch.appendingPathComponent("capture-store", isDirectory: true)))
                        if let sha = scenario.configCommit {
                            try await store.recordTargetRender(
                                TargetState(
                                    renderedAt: scenario.start, written: true, commit: SourceCommit(sha: sha, dirty: false),
                                    readsInPlace: false),
                                source: "scenario", for: adapter.provider)
                        }
                        captureStore = store
                    }
                    guard let captureStore else { continue }
                    let capture = ExitCapture(
                        git: repository?.git ?? Git(environment: Git.environment(home: home)), store: captureStore,
                        clock: clock, settings: settings, runFolder: RunFolder(root: runsRoot, startedAt: scenario.start))
                    let record = try await capture.capture(
                        item: item, account: adapter.provider, worktree: folder, baseCommit: live?.baseCommit,
                        events: events, lines: launched.transcript?.lines ?? [], exit: exit, startedAt: startedAt)
                    captures.append(try await Self.captureRecord(
                        record, step: "run", store: captureStore, runsRoot: runsRoot))
                }
                if scenario.usage != nil, let exit = sessions.last?.exit,
                   let limit = LimitError(provider: adapter.provider, at: clock.now, exit: exit, events: events) {
                    if ledger == nil {
                        ledger = try await Self.usageLedger(
                            scenario, store: ledgerStore(), folder: file.deletingLastPathComponent(), home: home,
                            clock: clock)
                    }
                    await ledger?.recordLimit(limit)
                    usage = await ledger?.state
                }
            } else if let item = step.worktree ?? step.landed {
                let label = step.worktree != nil ? "worktree \(item)" : "landed \(item)"
                steps.append(.init(step: label, clock: clock.now))
                if repository == nil {
                    repository = try await ScratchRepository.make(in: scratch, clock: clock)
                }
                guard let repository else { continue }
                worktrees.append(try await repository.step(label, item: item, landed: step.landed != nil, scratch: scratch))
            } else if step.readUsage == true {
                steps.append(.init(step: "read usage", clock: clock.now))
                if ledger == nil {
                    ledger = try await Self.usageLedger(
                        scenario, store: ledgerStore(), folder: folder, home: home, clock: clock)
                }
                usage = await ledger?.refresh()
            } else if let canary = step.canary {
                let label = "canary \(canary.account.rawValue)"
                steps.append(.init(step: label, clock: clock.now))
                if canaryStore == nil {
                    canaryStore = try await Self.canaryStore(for: scenario, in: scratch, clock: clock)
                }
                guard let canaryStore else { continue }
                canaries.append(try await canaryStep(
                    canary, label: label, scenario: scenario, folder: folder, home: home, store: canaryStore,
                    clock: clock, timeZone: timeZone, scratch: scratch))
            } else if let edit = step.edit {
                steps.append(.init(step: "edit \(edit.item) \(edit.file)", clock: clock.now))
                guard let folder = try await repository?.worktreeFolder(edit.item),
                      let file = Self.inside(folder, edit.file)
                else { throw ScenarioError.badEdit(index: index) }
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(edit.contents.utf8).write(to: file)
                if snapshotDue[edit.item] == nil {
                    snapshotDue[edit.item] = clock.now.addingTimeInterval(Self.snapshotInterval.timeInterval)
                }
            } else if let item = step.exit {
                let label = "exit \(item)"
                steps.append(.init(step: label, clock: clock.now))
                guard let repository, let snapshot = try await repository.snapshot(item, reason: .exit, step: label)
                else { throw ScenarioError.badEdit(index: index) }
                snapshots.append(snapshot)
                snapshotDue[item] = clock.now.addingTimeInterval(Self.snapshotInterval.timeInterval)
            } else if let fixture = step.readRemoteCI {
                steps.append(.init(step: "read remote CI \(fixture)", clock: clock.now))
                guard let bin = scenario.bin else { throw ScenarioError.missingForRemoteCI("bin") }
                let command = [folder.appendingPathComponent(bin).appendingPathComponent("ci-queue"),
                               folder.appendingPathComponent(fixture)]
                    .map { "'" + $0.standardizedFileURL.path.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
                    .joined(separator: " ")
                if remoteCI == nil {
                    remoteCI = RemoteCI(settings: RemoteCISettings(), runner: runner, clock: clock, home: home)
                }
                var settings = scenario.remoteCISettings ?? RemoteCISettings()
                settings.command = command
                await remoteCI?.update(settings)
                await remoteCI?.refresh()
            } else if let handoff = step.handoff ?? resumed {
                let label = "handoff \(handoff.account.rawValue)"
                steps.append(.init(step: label, clock: clock.now))
                guard let item = scenario.item, let settings = scenario.capture, let captureStore,
                      let previous = captures.last(where: { $0.stored.item == item })?.stored
                else { throw ScenarioError.nothingToHandOff(index: index) }
                var next = scenario
                next.account = handoff.account
                next.stream = handoff.stream
                let (adapter, executable) = try self.adapter(
                    for: next, folder: folder, home: home, clock: clock, timeZone: timeZone)
                let git = repository?.git ?? Git(environment: Git.environment(home: home))
                let runFolder = RunFolder(root: runsRoot, startedAt: scenario.start)
                let worktree = URL(fileURLWithPath: previous.worktree, isDirectory: true)
                let tipBefore = try await git.commit("HEAD", in: worktree)
                let prepared = try await Resume(git: git, store: captureStore, clock: clock, runFolder: runFolder)
                    .prepare(previous, brief: scenario.prompt ?? "", to: handoff.account)
                let files = (try? await git.run(
                    ["ls-files", "--cached", "--others", "--exclude-standard"], in: worktree).sorted()) ?? []
                let startedAt = clock.now
                let launched = try adapter.launch(prepared.request)
                let events = await launched.allEvents()
                sessions.append(Self.record(
                    request: prepared.request, executable: executable, adapter: adapter, events: events,
                    startedAt: startedAt, endedAt: clock.now))
                let record = try await ExitCapture(
                    git: git, store: captureStore, clock: clock, settings: settings, runFolder: runFolder
                ).capture(
                    item: item, account: handoff.account, worktree: worktree, baseCommit: previous.baseCommit,
                    events: events, lines: launched.transcript?.lines ?? [],
                    exit: adapter.classifyExit(events, stopRequested: false), startedAt: startedAt)
                captures.append(try await Self.captureRecord(record, step: label, store: captureStore, runsRoot: runsRoot))
                let root = runsRoot.standardizedFileURL.path + "/"
                let bundlePath = prepared.bundleFile.standardizedFileURL.path
                handoffs.append(.init(
                    step: label,
                    bundleFile: bundlePath.hasPrefix(root) ? String(bundlePath.dropFirst(root.count)) : bundlePath,
                    bundle: prepared.bundle, count: try await captureStore.handoffCount(item: item),
                    worktreeFiles: files, branchTipBefore: tipBefore,
                    branchTipAfter: try await git.commit("HEAD", in: worktree),
                    prompt: try? String(
                        contentsOf: home.appendingPathComponent("\(handoff.account.executableName)-prompt.txt"),
                        encoding: .utf8)))
            } else if let seconds = step.supervise {
                let label = "supervise \(Self.format(seconds))s"
                steps.append(.init(step: label, clock: clock.now))
                guard let item = scenario.item else { throw ScenarioError.missingForRun("item") }
                if session == nil {
                    session = try adapter(for: scenario, folder: folder, home: home, clock: clock, timeZone: timeZone)
                }
                guard let (adapter, executable) = session else { continue }
                guard let repository, let live = try await repository.liveWorktree(item) else {
                    throw ScenarioError.nothingToSupervise(index: index)
                }
                if captureStore == nil {
                    captureStore = try await Self.captureStore(
                        scenario, repository: repository, scratch: scratch, provider: adapter.provider)
                }
                guard let captureStore else { continue }
                let record = try await supervise(
                    item: item, for: seconds, label: label, scenario: scenario, adapter: adapter, executable: executable,
                    worktree: live, repository: repository, store: captureStore, folder: folder, home: home,
                    clock: clock, runsRoot: runsRoot)
                sessions.append(record.session)
                if scenario.capture != nil { captures.append(record.capture) }
                runaways.append(record.runaway)
            } else if let drop = step.drop {
                let label = "drop \(drop.item) on \(drop.account.rawValue)"
                steps.append(.init(step: label, clock: clock.now))
                if repository == nil {
                    repository = try await ScratchRepository.make(in: scratch, clock: clock)
                }
                guard let repository else { continue }
                if dropBench == nil {
                    dropBench = try await Self.dropBench(scenario, store: repository.manager.store, runner: runner,
                                                         clock: clock, home: home)
                }
                guard let (ledger, source) = dropBench else { continue }
                let command = [folder.appendingPathComponent(scenario.bin ?? "").appendingPathComponent("queue"),
                               folder.appendingPathComponent(drop.queue)]
                    .map { "'" + $0.standardizedFileURL.path.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
                    .joined(separator: " ")
                await source.update(WorkSourceSettings(queueCommand: command))
                guard let item = await source.refresh().items.first(where: { $0.id == drop.item }) else {
                    throw ScenarioError.badDrop(index: index)
                }
                var next = scenario
                next.account = drop.account
                next.stream = drop.stream
                next.prompt = scenario.prompt ?? ""
                let (adapter, executable) = try self.adapter(
                    for: next, folder: folder, home: home, clock: clock, timeZone: timeZone)
                let clone = repository.clone
                let readRemoteCI: (@Sendable () async -> RemoteCIState)? = remoteCI.map { monitor in
                    { @Sendable in await monitor.state }
                }
                if let settings = scenario.remoteCISettings {
                    try await repository.manager.store.setRemoteCISettings(settings)
                }
                let dispatcher = Dispatcher(
                    store: repository.manager.store, ledger: ledger, workSource: source, worktrees: repository.manager,
                    adapters: [adapter], checkout: { _ in clone },
                    runFolder: RunFolder(root: runsRoot, startedAt: scenario.start), clock: clock,
                    remoteCIState: readRemoteCI)
                let startedAt = clock.now
                let result = try await dispatcher.dispatch(item: item, account: drop.account, reason: .byHand)
                var record = ScenarioExport.DropStepRecord(
                    step: label, item: item.id, account: drop.account, outcome: "refused",
                    refusals: result.refusals.map(\.description))
                if let started = result.dispatched {
                    let events = await started.session.allEvents()
                    sessions.append(Self.record(
                        request: started.request, executable: executable, adapter: adapter, events: events,
                        startedAt: startedAt, endedAt: clock.now))
                    let root = runsRoot.standardizedFileURL.path + "/"
                    let briefPath = started.briefFile.standardizedFileURL.path
                    record.outcome = "started"
                    record.worktree = started.worktree.path.replacingOccurrences(of: scratch.path + "/", with: "")
                    record.branch = started.worktree.branch
                    record.baseCommit = started.worktree.baseCommit
                    record.briefFile = briefPath.hasPrefix(root) ? String(briefPath.dropFirst(root.count)) : briefPath
                    record.brief = started.brief
                    record.prompt = try? String(
                        contentsOf: home.appendingPathComponent("\(drop.account.executableName)-prompt.txt"),
                        encoding: .utf8)
                    record.decision = started.decision.line
                    record.departure = started.departure?.description
                }
                record.lease = try await repository.manager.store.liveLease(item: item.id, repository: item.repository)
                drops.append(record)
            } else if step.resume != nil {
                // A wait or a park: decided above, nothing launched.
            } else if let run = step.unattended ?? step.runAtReset?.run {
                let label = "\((run.mode ?? .unattended).rawValue) \(run.bound)"
                if repository == nil {
                    repository = try await ScratchRepository.make(in: scratch, clock: clock)
                }
                guard let repository else { continue }
                if dropBench == nil {
                    dropBench = try await Self.dropBench(scenario, store: repository.manager.store, runner: runner,
                                                         clock: clock, home: home)
                }
                guard let (_, source) = dropBench else { continue }
                func command(_ executable: String, fixture: String) -> String {
                    [folder.appendingPathComponent(scenario.bin ?? "").appendingPathComponent(executable),
                     folder.appendingPathComponent(fixture)]
                        .map { "'" + $0.standardizedFileURL.path.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
                        .joined(separator: " ")
                }
                await source.update(WorkSourceSettings(
                    queueCommand: command("queue", fixture: run.queue),
                    decisionsCommand: run.decisions.map { command("decisions", fixture: $0) } ?? ""))
                if let settings = scenario.workerSettings {
                    try await repository.manager.store.setWorkerSettings(settings)
                }
                var adapters: [any AgentAdapter] = []
                for (name, stream) in run.streams.sorted(by: { $0.key < $1.key }) {
                    guard let provider = Provider(rawValue: name) else { continue }
                    var next = scenario
                    next.account = provider
                    next.stream = stream
                    next.prompt = scenario.prompt ?? ""
                    let (adapter, _) = try self.adapter(
                        for: next, folder: folder, home: home, clock: clock, timeZone: timeZone)
                    adapters.append(TimedAdapter(base: adapter, clock: clock, seconds: run.sessionSeconds ?? 0))
                }
                let ledger = try await Ledger(
                    store: repository.manager.store,
                    sources: UnattendedScenario.usageSources(run.usage, clock: clock, start: scenario.start), probes: [],
                    clock: clock)
                if let account = step.runAtReset?.account {
                    let scheduler = RunScheduler(store: repository.manager.store, clock: clock)
                    let ledgerState = await ledger.refresh()
                    guard let reset = RunReset.choices(in: ledgerState, at: clock.now).first(where: {
                        $0.provider == account
                    }) else { throw ScenarioError.noScheduledStart(account) }

                    let request = RunRequest(mode: run.mode ?? .unattended, bound: run.bound)
                    let saved = try await scheduler.schedule(request, at: reset)
                    steps.append(.init(step: "schedule \(account.displayName) reset", clock: clock.now))
                    async let start = scheduler.waitForStart(saved)
                    await clock.waitForSleepers()
                    clock.advance(by: max(0, saved.reset.at.timeIntervalSince(clock.now) - 1))
                    guard try await scheduler.pending() == saved else { throw ScenarioError.noScheduledStart(account) }
                    steps.append(.init(step: "waiting for reset", clock: clock.now))
                    clock.advance(by: saved.reset.at.timeIntervalSince(clock.now))
                    guard let event = try await start, event.kind == .started, event.at == reset.at else {
                        throw ScenarioError.noScheduledStart(account)
                    }
                    runControlEvents = try await scheduler.history()
                }
                steps.append(.init(step: label, clock: clock.now))
                let runStart = unattended.isEmpty && step.runAtReset == nil ? scenario.start : clock.now
                let clone = repository.clone
                let readRemoteCI: (@Sendable () async -> RemoteCIState)? = remoteCI.map { monitor in
                    { @Sendable in await monitor.state }
                }
                if let settings = scenario.remoteCISettings {
                    try await repository.manager.store.setRemoteCISettings(settings)
                }
                let dispatcher = Dispatcher(
                    store: repository.manager.store, ledger: ledger, workSource: source, worktrees: repository.manager,
                    adapters: adapters, checkout: { _ in clone },
                    runFolder: RunFolder(root: runsRoot, startedAt: runStart), clock: clock,
                    allowsTier: Tiers.rule(scenario.accountTiers ?? .standard), remoteCIState: readRemoteCI)
                dispatcherUsed = dispatcher
                unattended.append(try await UnattendedScenario.run(
                    run, label: label, dispatcher: dispatcher, git: repository.git, clock: clock, runner: runner,
                    home: home))
            } else if let records = step.morningSummary {
                steps.append(.init(step: "morning summary", clock: clock.now))
                await morningSummary.schedule.postIfDue(at: NotificationSettings.defaultMorningSummaryMinute, input: records)
            } else if let month = step.metrics {
                let label = "metrics \(month.month)"
                steps.append(.init(step: label, clock: clock.now))
                metrics.append(try await MetricsScenario.run(month, folder: folder, scratch: scratch, label: label))
            } else if let effects = step.improvementEffects {
                steps.append(.init(step: "improvement effects", clock: clock.now))
                improvementEffects += try await ImprovementEffectsScenario.run(
                    file: folder.appendingPathComponent(effects), scratch: scratch.appendingPathComponent("effects-\(index)"),
                    clock: clock)
            } else if let answer = step.inboxAnswer {
                guard let bin = scenario.bin else {
                    throw ScenarioError.unreadable(path: file.path, reason: "an inboxAnswer step needs the fixture bin")
                }
                inboxAnswers.append(try await answer.run(
                    bin: folder.appendingPathComponent(bin).standardizedFileURL,
                    scratch: scratch.appendingPathComponent("inbox-\(index)"), clock: clock, runner: runner))
                steps.append(.init(step: "inbox answer", clock: clock.now))
            } else if let filing = step.inboxFiling {
                guard let bin = scenario.bin else {
                    throw ScenarioError.unreadable(path: file.path, reason: "an inboxFiling step needs the fixture bin")
                }
                inboxFilings.append(try await filing.run(
                    bin: folder.appendingPathComponent(bin).standardizedFileURL,
                    scratch: scratch.appendingPathComponent("filing-\(index)"), clock: clock, runner: runner))
                steps.append(.init(step: "inbox filing", clock: clock.now))
            } else if let kind = step.heldBatch {
                steps.append(.init(step: "held batch \(kind.rawValue)", clock: clock.now))
                let folder = scratch.appendingPathComponent("held-batch-\(index)", isDirectory: true)
                heldBatches.append(try await HeldBatchScenario.run(kind, in: folder, clock: clock))
            } else if let sessions = step.refusedPush {
                steps.append(.init(step: "refused push", clock: clock.now))
                refusedPush.append(try await RefusedPushScenario.run(
                    sessions, folder: folder, scratch: scratch.appendingPathComponent("refused-push-\(index)"),
                    clock: clock))
            } else if let fixtures = step.improvementNotes {
                steps.append(.init(step: "improvement notes", clock: clock.now))
                let stored = try await ImprovementNotesScenario.run(fixtures, folder: folder, scratch: scratch, now: clock.now)
                improvementNotes = (improvementNotes ?? []) + stored
            } else if let outcomesStep = step.outcomes {
                steps.append(.init(step: "outcomes", clock: clock.now))
                if repository == nil {
                    repository = try await ScratchRepository.make(in: scratch, clock: clock)
                }
                guard let repository else { continue }
                let result = try await OutcomeScenario.run(
                    outcomesStep, folder: folder, repository: repository, clock: clock)
                outcomes = (outcomes ?? []) + result.records
                repairs = result.repairs
            } else if let target = step.dispatch.map({ ($0.queue, $0.item, "dispatch \($0.item)") })
                ?? step.tier.map({ ($0.queue, $0.item, "tier \($0.item) to \($0.tier)") })
                ?? step.park.map({ ($0.queue, $0.item, "\($0.parked ? "park" : "unpark") \($0.item)") }) {
                let (queueFile, id, label) = target
                steps.append(.init(step: label, clock: clock.now))
                if repository == nil {
                    repository = try await ScratchRepository.make(in: scratch, clock: clock)
                }
                guard let repository else { continue }
                if dropBench == nil {
                    dropBench = try await Self.dropBench(scenario, store: repository.manager.store, runner: runner,
                                                         clock: clock, home: home)
                }
                guard let (ledger, source) = dropBench else { continue }
                let command = [folder.appendingPathComponent(scenario.bin ?? "").appendingPathComponent("queue"),
                               folder.appendingPathComponent(queueFile)]
                    .map { "'" + $0.standardizedFileURL.path.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }
                    .joined(separator: " ")
                await source.update(WorkSourceSettings(queueCommand: command))
                guard let item = await source.refresh().items.first(where: { $0.id == id }) else {
                    throw ScenarioError.badDrop(index: index)
                }
                var adapters: [(adapter: any AgentAdapter, executable: URL)] = []
                for (name, stream) in (step.dispatch?.streams ?? [:]).sorted(by: { $0.key < $1.key }) {
                    guard let provider = Provider(rawValue: name) else { continue }
                    var next = scenario
                    next.account = provider
                    next.stream = stream
                    next.prompt = scenario.prompt ?? ""
                    adapters.append(try self.adapter(
                        for: next, folder: folder, home: home, clock: clock, timeZone: timeZone))
                }
                let clone = repository.clone
                let readRemoteCI: (@Sendable () async -> RemoteCIState)? = remoteCI.map { monitor in
                    { @Sendable in await monitor.state }
                }
                if let settings = scenario.remoteCISettings {
                    try await repository.manager.store.setRemoteCISettings(settings)
                }
                let dispatcher = Dispatcher(
                    store: repository.manager.store, ledger: ledger, workSource: source, worktrees: repository.manager,
                    adapters: adapters.map(\.adapter), checkout: { _ in clone },
                    runFolder: RunFolder(root: runsRoot, startedAt: scenario.start), clock: clock,
                    allowsTier: Tiers.rule(scenario.accountTiers ?? .standard), remoteCIState: readRemoteCI)
                dispatcherUsed = dispatcher
                if let tier = step.tier {
                    try await dispatcher.setTier(item, to: tier.tier)
                } else if let park = step.park {
                    try await dispatcher.setParked(item, park.parked)
                } else {
                    let startedAt = clock.now
                    let result = try await dispatcher.dispatch(item: item)
                    var record = ScenarioExport.DispatchStepRecord(
                        step: label, item: item.id, outcome: "refused", refusals: result.refusals.map(\.description))
                    if let started = result.dispatched {
                        let executable = adapters.first { $0.adapter.provider == started.account }?.executable
                            ?? URL(fileURLWithPath: started.account.executableName)
                        let adapter = adapters.first { $0.adapter.provider == started.account }?.adapter
                        let events = await started.session.allEvents()
                        if let adapter {
                            sessions.append(Self.record(
                                request: started.request, executable: executable, adapter: adapter, events: events,
                                startedAt: startedAt, endedAt: clock.now))
                        }
                        record.outcome = "started"
                        record.account = started.account
                        record.decision = started.decision.line
                    } else if let waiting = result.waiting {
                        record.outcome = "waiting"
                        record.decision = waiting.decision.line
                    }
                    dispatches.append(record)
                }
            } else {
                throw ScenarioError.badStep(index: index)
            }
            // A watcher asleep for the interval wakes once however far the clock moved, then sleeps again.
            if step.advance != nil, let repository {
                for (item, due) in snapshotDue.sorted(by: { $0.key < $1.key }) where due <= clock.now {
                    if let snapshot = try await repository.snapshot(item, reason: .interval, step: steps.last?.step ?? "") {
                        snapshots.append(snapshot)
                    }
                    snapshotDue[item] = clock.now.addingTimeInterval(Self.snapshotInterval.timeInterval)
                }
            }
            if let remoteCI {
                let state = await remoteCI.state
                remoteCIRecords.append(.init(
                    step: steps.last?.step ?? "", clock: clock.now, status: state.read.status,
                    ageSeconds: state.age(at: clock.now), failure: state.read.failure?.description,
                    runnerKinds: state.runnerKinds(at: clock.now)))
            }
            if scenario.usage != nil, scenario.rules != nil {
                if ledger == nil {
                    ledger = try await Self.usageLedger(
                        scenario, store: ledgerStore(), folder: folder, home: home, clock: clock)
                }
                guard let ledger else { continue }
                var accounts: [String: String] = [:]
                var nextResets: [String: String] = [:]
                var judged: [(provider: Provider, eligibility: Eligibility, usage: AccountUsage)] = []
                for provider in Provider.allCases {
                    let canary = try await canaryStore?.canaryRecord(provider).eligibility ?? .eligible
                    let eligibility = Eligibility.decide(
                        paused: scenario.paused?.contains(provider) ?? false, canary: canary,
                        usage: await ledger.eligibility(for: provider))
                    let account = await ledger.state.account(provider) ?? AccountUsage(provider: provider)
                    accounts[provider.rawValue] = eligibility.description
                    nextResets[provider.rawValue] = account.nextReset.map(ISO8601Text.text) ?? "no known reset"
                    judged.append((provider, eligibility, account))
                }
                eligibilityLog.append(.init(
                    step: steps.last?.step ?? "", clock: clock.now, accounts: accounts, nextResets: nextResets,
                    itemWait: ResetSchedule.wait(judged, at: clock.now).description))
                usage = await ledger.state
            }
            if step.readUsage == true || step.run == true, let ledger {
                let state = await ledger.state
                if state.accounts.contains(where: { !$0.capacity.isEmpty }) {
                    var accounts: [String: ScenarioExport.CapacityStepRecord.Account] = [:]
                    for account in state.accounts {
                        accounts[account.provider.rawValue] = .init(windows: account.windows, capacity: account.capacity)
                    }
                    capacityLog.append(.init(step: steps.last?.step ?? "", clock: clock.now, accounts: accounts))
                }
            }
        }
        var snapshotLogs: [String: [String]] = [:]
        for item in snapshotDue.keys {
            snapshotLogs[item] = try await repository?.snapshotLog(item)
        }
        var config: ConfigState?
        var eligibility: [String: String]?
        if let canaryStore {
            config = try await canaryStore.configState()
            var refusals: [String: String] = [:]
            for provider in Provider.allCases {
                refusals[provider.rawValue] = try await canaryStore.canaryRecord(provider).eligibility.description
            }
            eligibility = refusals
        }
        let morningSummaries = await morningSummary.recorder.posts.map { post in
            var record = post
            record.text = renderMorningSummary?(post.contents, timeZone)
            return record
        }
        return ScenarioExport(
            scenario: file.deletingPathExtension().lastPathComponent, account: scenario.account,
            worktree: worktree.path, steps: steps, sessions: sessions, worktrees: worktrees.isEmpty ? nil : worktrees,
            canaries: canaries.isEmpty ? nil : canaries, stops: stops.isEmpty ? nil : stops, config: config,
            eligibility: eligibility, usage: usage,
            snapshots: snapshots.isEmpty ? nil : snapshots, snapshotLogs: snapshotLogs.isEmpty ? nil : snapshotLogs,
            remoteCI: remoteCIRecords.isEmpty ? nil : remoteCIRecords,
            eligibilityLog: eligibilityLog.isEmpty ? nil : eligibilityLog,
            captures: scenario.capture == nil ? nil : captures, handoffs: handoffs.isEmpty ? nil : handoffs,
            capacityLog: capacityLog.isEmpty ? nil : capacityLog,
            inboxAnswers: inboxAnswers.isEmpty ? nil : inboxAnswers,
            inboxFilings: inboxFilings.isEmpty ? nil : inboxFilings, outcomes: outcomes, repairs: repairs,
            resumes: resumes.isEmpty ? nil : resumes,
            drops: drops.isEmpty ? nil : drops,
            decisions: drops.isEmpty && dispatcherUsed == nil
                ? nil : try Self.decisions(in: dispatcherUsed?.runFolder ?? RunFolder(root: runsRoot, startedAt: scenario.start)),
            dispatches: dispatches.isEmpty ? nil : dispatches,
            bestAccount: dispatches.isEmpty ? nil : try await Self.bestAccount(dispatcherUsed),
            unattended: unattended.isEmpty ? nil : unattended,
            runControlEvents: runControlEvents.isEmpty ? nil : runControlEvents,
            runaways: runaways.isEmpty ? nil : runaways, metrics: metrics.isEmpty ? nil : metrics,
            improvementNotes: improvementNotes, improvementEffects: improvementEffects.isEmpty ? nil : improvementEffects,
            morningSummaries: morningSummaries.isEmpty ? nil : morningSummaries,
            heldBatches: heldBatches.isEmpty ? nil : heldBatches, refusedPush: refusedPush.isEmpty ? nil : refusedPush)
    }

    /// The best account now (S-37) through `dispatcher`, for its work source's eligible rows in order.
    private static func bestAccount(_ dispatcher: Dispatcher?) async throws -> Provider? {
        guard let dispatcher, let source = dispatcher.workSource else { return nil }
        let queue = await source.state
        let order = queue.order ?? Order.decide(queue.items, currentVersion: queue.currentVersion)
        let items = order.eligible.compactMap { id in queue.items.first { $0.id == id } }
        return try await dispatcher.bestAccount(next: items)
    }

    /// The ledger and work source `drop` steps dispatch through (S-34), over the scratch
    /// repository's store: both accounts have passed their canary at the scenario's start, the
    /// scenario's `paused` accounts are paused, and its `prompts` are Settings → Prompts.
    private static func dropBench(
        _ scenario: Scenario, store: Store, runner: any ProcessRunner, clock: ScenarioClock, home: URL
    ) async throws -> (Ledger, WorkSource) {
        let value = CanaryValue("cq-scenario")
        for provider in Provider.allCases {
            try await store.recordCanaryRender(value, for: provider, at: scenario.start)
            try await store.recordCanaryResult(
                CanaryResult(ranAt: scenario.start, asked: value.value, answer: value.value, passed: true, reason: nil),
                for: provider)
            try await store.setPaused(scenario.paused?.contains(provider) ?? false, for: provider)
        }
        try await store.setPromptSettings(scenario.prompts ?? PromptSettings())
        try await store.setAccountOrder(scenario.accountOrder ?? .standard)
        let ledger = try await Ledger(store: store, sources: [], clock: clock)
        return (ledger, WorkSource(settings: WorkSourceSettings(), runner: runner, clock: clock, home: home))
    }

    /// The decisions a run folder's log holds, or none when it has no log.
    private static func decisions(in runFolder: RunFolder) throws -> [Decision] {
        guard FileManager.default.fileExists(atPath: runFolder.url.appendingPathComponent(DecisionLog.fileName).path)
        else { return [] }
        return try DecisionLog.read(runFolder: runFolder.url)
    }

    /// The store captures go to: the scratch repository's, when there is one, holding the
    /// scenario's `configCommit` as the account's last render.
    private static func captureStore(
        _ scenario: Scenario, repository: ScratchRepository?, scratch: URL, provider: Provider
    ) async throws -> Store {
        let store = try repository?.manager.store
            ?? Store(folder: scratch.appendingPathComponent("capture-store", isDirectory: true))
        if let sha = scenario.configCommit {
            try await store.recordTargetRender(
                TargetState(
                    renderedAt: scenario.start, written: true, commit: SourceCommit(sha: sha, dirty: false),
                    readsInPlace: false),
                source: "scenario", for: provider)
        }
        return store
    }

    /// A `supervise` step (S-23): launches the session in `worktree` under runaway detection and,
    /// once its first message is in, moves the clock to each check in turn until `seconds` have
    /// passed or the session has ended. A session still running then is stopped, not parked.
    private func supervise(
        item: String, for seconds: Double, label: String, scenario: Scenario, adapter: any AgentAdapter,
        executable: URL, worktree live: WorktreeRecord, repository: ScratchRepository, store: Store, folder: URL,
        home: URL, clock: ScenarioClock, runsRoot: URL
    ) async throws -> (
        session: ScenarioExport.SessionRecord, capture: ScenarioExport.CaptureStepRecord,
        runaway: ScenarioExport.RunawayStepRecord
    ) {
        let worktree = URL(fileURLWithPath: live.path, isDirectory: true)
        var settings = RunawaySettings()
        if let runaway = scenario.runaway {
            settings.noProgressMinutes = runaway.noProgressMinutes ?? settings.noProgressMinutes
            settings.repeatLimit = runaway.repeatLimit ?? settings.repeatLimit
            settings.burnMultiple = runaway.burnMultiple ?? settings.burnMultiple
            if let limits = runaway.limits { settings.setLimits(limits, for: adapter.provider) }
            if try await store.sessions(of: adapter.provider, endedAfter: .distantPast).isEmpty {
                for (index, past) in (runaway.history ?? []).enumerated() {
                    let ended = scenario.start.addingTimeInterval(-3600 * Double(index + 1))
                    let started = ended.addingTimeInterval(-past.minutes * 60)
                    _ = try await store.recordSession(SessionRecord(
                        item: "history-\(index + 1)", account: adapter.provider,
                        startedAt: started, endedAt: ended, exit: .completed,
                        worktree: worktree.path, tokens: TokenCounts(input: past.tokens),
                        tokenChecks: past.tokenChecks(from: started)))
                }
            }
            if let lease = runaway.lease, let bin = scenario.bin {
                settings.leaseStatusCommand = [
                    folder.appendingPathComponent(bin).appendingPathComponent("lease-status"),
                    folder.appendingPathComponent(lease),
                ].map { CommandVerificationAdapter.quoted($0.standardizedFileURL.path) }.joined(separator: " ")
                    + " --repo " + CommandVerificationAdapter.worktreePlaceholder
            }
        }
        let monitor = RunawayMonitor(
            capture: ExitCapture(
                git: repository.git, store: store, clock: clock, settings: scenario.capture ?? CaptureSettings(),
                runFolder: RunFolder(root: runsRoot, startedAt: scenario.start)),
            settings: settings, lease: settings.leaseAdapter(runner: runner, clock: clock, home: home), log: { _ in })
        let request = SessionRequest(item: item, prompt: scenario.prompt ?? "", worktree: worktree)
        let startedAt = clock.now
        let supervision = monitor.supervise(
            try adapter.launch(request), adapter: adapter, worktree: worktree, baseCommit: live.baseCommit,
            startedAt: startedAt)
        let end = startedAt.addingTimeInterval(seconds)
        var sawMessage = false
        var pending: Date?
        var fired = false
        var ended = false
        for await progress in supervision.progress {
            switch progress {
            case .message: sawMessage = true
            case .waiting(let until): pending = until
            case .check: break
            case .fired: fired = true
            case .ended: ended = true
            }
            if ended { break }
            // Every event before the first message has been through the rules, so the clock moves
            // only once the session has said what it is doing, and never after a rule has fired.
            if fired || !sawMessage { continue }
            if let until = pending {
                if until > end { break }
                pending = nil
                clock.advance(by: until.timeIntervalSince(clock.now))
            }
        }
        let stillRunning = !ended && !fired
        if stillRunning { await supervision.stop() }
        let outcome = try await supervision.outcome()
        let order = Order.decide(
            [item, "S-999"].map {
                QueueItem(
                    id: $0, title: $0, repository: "scenario", itemClass: .chore, version: "", lane: "",
                    landing: "origin/master")
            },
            currentVersion: nil, parked: try await store.parkedReasons())
        return (
            Self.record(
                request: request, executable: executable, adapter: adapter, events: outcome.events,
                startedAt: startedAt, endedAt: outcome.record.endedAt, stopRequested: outcome.stopReport != nil),
            try await Self.captureRecord(outcome.record, step: label, store: store, runsRoot: runsRoot),
            ScenarioExport.RunawayStepRecord(
                step: label, item: item, checks: outcome.checks, stopped: outcome.stop, stillRunning: stillRunning,
                stopSteps: outcome.stopReport?.steps.map(\.step), exit: outcome.record.exit, lease: outcome.record.lease,
                parked: try await store.parkedItems(item: item), order: order, rules: outcome.rules))
    }

    /// A session a `start` step launched, waiting for its `stop` step.
    private struct StartedSession {
        let session: AgentSession
        let request: SessionRequest
        let adapter: any AgentAdapter
        let executable: URL
        let watcher: SessionWatcher
        let startedAt: Date
    }

    /// Stops `running` cleanly, moving the clock through the grace period once the stop waits on
    /// it, with a sibling process beside it when the scenario asks for one.
    private func stop(
        _ running: StartedSession, scenario: Scenario, home: URL, clock: ScenarioClock
    ) async -> ScenarioExport.StopRecord {
        var sibling: RunningProcess?
        if scenario.sibling == true {
            sibling = try? runner.start(ProcessRequest(
                executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["600"], environment: [:]))
        }
        let grace = StopSettings(gracePeriod: scenario.gracePeriod ?? StopSettings.defaultGracePeriod).grace
        let adapter = running.adapter
        let session = running.session
        let report: StopReport = await withTaskGroup(of: StopReport?.self) { group in
            group.addTask { await adapter.stop(session) }
            group.addTask {
                await clock.waitForSleepers(1)
                if !Task.isCancelled { clock.advance(by: grace.timeInterval) }
                return nil
            }
            var report: StopReport?
            for await result in group {
                if let result {
                    report = result
                    group.cancelAll()
                }
            }
            return report!
        }
        var siblingAlive: Bool?
        if let sibling {
            siblingAlive = kill(sibling.processID, 0) == 0
            sibling.signal(SIGKILL)
            _ = await sibling.exit()
        }
        let log = home.appendingPathComponent("verify-stop.log")
        let runs = ((try? String(contentsOf: log, encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
        let events = await running.watcher.allEvents()
        return ScenarioExport.StopRecord(
            item: running.request.item, report: report,
            exit: adapter.classifyExit(events, stopRequested: true), verificationRuns: runs, siblingAlive: siblingAlive)
    }

    /// The snapshot interval scenarios run with: Settings → Worktrees' default.
    static let snapshotInterval = WorktreeSettings().snapshotInterval

    /// `path` inside `folder`, or nil when it would leave it.
    private static func inside(_ folder: URL, _ path: String) -> URL? {
        let file = folder.appendingPathComponent(path).standardizedFileURL
        return file.path.hasPrefix(folder.standardizedFileURL.path + "/") ? file : nil
    }

    /// A scratch store with the scenario's canary value rendered for both tools.
    private static func canaryStore(for scenario: Scenario, in scratch: URL, clock: ScenarioClock) async throws -> Store {
        guard let value = scenario.canaryValue else { throw ScenarioError.missingForCanary("canaryValue") }
        let store = try Store(folder: scratch.appendingPathComponent("canary-store", isDirectory: true))
        let checker = CanaryChecker(store: store, clock: clock, adapters: [])
        try await checker.rendered(CanaryValue(value), for: Provider.allCases)
        return store
    }

    /// Asks one account for its canary through the fake CLI, replaying the step's stream.
    private func canaryStep(
        _ step: Scenario.CanaryStep, label: String, scenario: Scenario, folder: URL, home: URL, store: Store,
        clock: ScenarioClock, timeZone: TimeZone, scratch: URL
    ) async throws -> ScenarioExport.CanaryStepRecord {
        guard let binPath = scenario.bin else { throw ScenarioError.missingForCanary("bin") }
        let bin = folder.appendingPathComponent(binPath, isDirectory: true).standardizedFileURL
        let executable = bin.appendingPathComponent(step.account.executableName)
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw ScenarioError.missingCLI(path: executable.path)
        }
        let environment = [
            "PATH": "\(bin.path):/usr/bin:/bin",
            "HOME": home.path,
            "CROISQUESSEIN_FIXTURE": folder.appendingPathComponent(step.stream).standardizedFileURL.path,
        ]
        let policy = EnvironmentPolicy(provider: step.account).allowing(["CROISQUESSEIN_FIXTURE"])
        let adapter: any AgentAdapter = switch step.account {
        case .claudeCode:
            ClaudeAdapter(
                executable: executable, runner: runner, clock: clock, environment: environment, timeZone: timeZone,
                policy: policy)
        case .codex:
            CodexAdapter(
                executable: executable, runner: runner, clock: clock, environment: environment, timeZone: timeZone,
                policy: policy)
        }
        let checker = CanaryChecker(store: store, clock: clock, adapters: [adapter], scratch: scratch)
        let launched: Bool
        let result: CanaryResult?
        switch try await checker.check(step.account) {
        case .ran(let ran): (launched, result) = (true, ran)
        case .reused(let stored): (launched, result) = (false, stored)
        case .notRendered: (launched, result) = (false, nil)
        }
        return ScenarioExport.CanaryStepRecord(
            step: label, account: step.account, launched: launched, arguments: adapter.canaryArguments(),
            answer: result?.answer, passed: result?.passed ?? false, reason: result?.reason)
    }

    /// The scenario's adapter, on the fake CLI in its `bin` folder.
    private func adapter(
        for scenario: Scenario, folder: URL, home: URL, clock: ScenarioClock, timeZone: TimeZone
    ) throws -> (any AgentAdapter, URL) {
        guard let account = scenario.account else { throw ScenarioError.missingForRun("account") }
        guard let binPath = scenario.bin else { throw ScenarioError.missingForRun("bin") }
        guard let streamPath = scenario.stream else { throw ScenarioError.missingForRun("stream") }
        guard scenario.prompt != nil else { throw ScenarioError.missingForRun("prompt") }
        let bin = folder.appendingPathComponent(binPath, isDirectory: true).standardizedFileURL
        let stream = folder.appendingPathComponent(streamPath).standardizedFileURL
        let executable = bin.appendingPathComponent(account.executableName)
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw ScenarioError.missingCLI(path: executable.path)
        }
        let environment = (scenario.inherited ?? [:]).merging([
            "PATH": "\(bin.path):/usr/bin:/bin",
            "HOME": home.path,
            "CROISQUESSEIN_FIXTURE": stream.path,
        ]) { _, fixed in fixed }
        let policy = EnvironmentPolicy(
            provider: account, settings: scenario.environment ?? EnvironmentSettings(), home: home.path
        ).allowing(["CROISQUESSEIN_FIXTURE"])
        let grace = StopSettings(gracePeriod: scenario.gracePeriod ?? StopSettings.defaultGracePeriod).grace
        let verification = scenario.verificationStop.map {
            CommandVerificationAdapter(
                template: $0, runner: runner, clock: clock, home: home,
                environment: ["PATH": "\(bin.path):/usr/bin:/bin", "HOME": home.path])
        }
        switch account {
        case .claudeCode:
            return (ClaudeAdapter(
                executable: executable, runner: runner, clock: clock, environment: environment, timeZone: timeZone,
                grace: grace, verification: verification, policy: policy), executable)
        case .codex:
            return (CodexAdapter(
                executable: executable, runner: runner, clock: clock, environment: environment, timeZone: timeZone,
                grace: grace, verification: verification, policy: policy), executable)
        }
    }

    /// The ledger `readUsage` steps and limit errors go to, over a scratch store holding the
    /// scenario's `rules` (S-28), reading the scenario's `usage` paths from its folder.
    private static func usageLedger(
        _ scenario: Scenario, store: Store, folder: URL, home: URL, clock: ScenarioClock
    ) async throws -> Ledger {
        if let rules = scenario.rules { try await store.setAccountRules(rules) }
        return try await Ledger(
            store: store,
            sources: (scenario.usage ?? UsageSettings(claudeStatusFile: "", codexSessions: ""))
                .sources(home: home, base: folder, clock: clock),
            clock: clock)
    }

    /// A capture's export: the record read back from the store, and its session folder's files.
    private static func captureRecord(
        _ record: CroisquesseinKit.SessionRecord, step: String, store: Store, runsRoot: URL
    ) async throws -> ScenarioExport.CaptureStepRecord {
        let stored = try await store.sessions(item: record.item).last { $0.folder == record.folder } ?? record
        let folder = URL(fileURLWithPath: record.folder ?? runsRoot.path, isDirectory: true)
        var files: [String: String] = [:]
        for name in RunFolder.sessionFiles {
            files[name] = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
        }
        let root = runsRoot.standardizedFileURL.path + "/"
        let path = folder.standardizedFileURL.path
        return ScenarioExport.CaptureStepRecord(
            step: step, folder: path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path, stored: stored,
            files: files)
    }

    /// The export as written to disk: pretty, sorted keys, ISO 8601 times.
    public static func encode(_ export: ScenarioExport) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(export)
    }

    private static func record(
        request: SessionRequest, executable: URL, adapter: any AgentAdapter, events: [SessionEvent],
        startedAt: Date, endedAt: Date, stopRequested: Bool = false
    ) -> ScenarioExport.SessionRecord {
        var messages: [String] = []
        var toolCalls: [String] = []
        var tokens = TokenCounts.zero
        for event in events {
            switch event {
            case .message(let text): messages.append(text)
            case .toolCall(_, let name, _): toolCalls.append(name)
            case .tokens(let counts): tokens = tokens + counts
            default: break
            }
        }
        return ScenarioExport.SessionRecord(
            item: request.item, executable: executable.path, arguments: adapter.arguments(for: request),
            workingDirectory: request.worktree.path, startedAt: startedAt, endedAt: endedAt, events: events,
            messages: messages, toolCalls: toolCalls, tokens: tokens,
            exit: adapter.classifyExit(events, stopRequested: stopRequested))
    }

    private static func format(_ seconds: Double) -> String {
        seconds.rounded() == seconds ? String(Int(seconds)) : String(seconds)
    }
}

/// The repository a scenario's worktree steps run against: a bare `origin` whose `master` holds
/// one commit, a clone of it, a worktree root and a store, all in the scenario's scratch folder.
/// Git runs with a home of its own, so the user's git config never reaches it.
struct ScratchRepository {
    let git: Git
    let clone: URL
    let manager: WorktreeManager
    let snapshotter: Snapshotter

    static func make(in scratch: URL, clock: ScenarioClock) async throws -> ScratchRepository {
        let home = scratch.appendingPathComponent("git-home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let git = Git(environment: [
            "PATH": "/usr/bin:/bin", "HOME": home.path, "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_AUTHOR_NAME": "Croisquessein Scenario", "GIT_AUTHOR_EMAIL": "scenario@croisquessein.invalid",
            "GIT_COMMITTER_NAME": "Croisquessein Scenario", "GIT_COMMITTER_EMAIL": "scenario@croisquessein.invalid",
            "GIT_AUTHOR_DATE": "2026-12-10T12:00:00Z", "GIT_COMMITTER_DATE": "2026-12-10T12:00:00Z",
        ])
        let origin = scratch.appendingPathComponent("origin.git", isDirectory: true)
        let clone = scratch.appendingPathComponent("repository", isDirectory: true)
        try await git.run(["init", "--quiet", "--bare", "--initial-branch=master", origin.path], in: scratch)
        try await git.run(["clone", "--quiet", origin.path, clone.path], in: scratch)
        try Data("# Scenario\n".utf8).write(to: clone.appendingPathComponent("README.md"))
        try await git.run(["add", "README.md"], in: clone)
        try await git.run(["commit", "--quiet", "--no-verify", "--no-gpg-sign", "-m", "Start"], in: clone)
        try await git.run(["push", "--quiet", "origin", "HEAD:master"], in: clone)
        let store = try Store(folder: scratch.appendingPathComponent("store", isDirectory: true))
        let root = scratch.appendingPathComponent("worktrees", isDirectory: true)
        return ScratchRepository(
            git: git, clone: clone, manager: WorktreeManager(git: git, store: store, root: root, clock: clock),
            snapshotter: Snapshotter(git: git, clock: clock))
    }

    func step(_ label: String, item: String, landed: Bool, scratch: URL) async throws -> ScenarioExport.WorktreeStepRecord {
        let branch = WorktreeManager.branch(for: item)
        var removal: String?
        var path: String?
        var baseCommit: String?
        if landed {
            let record = try await manager.store.liveWorktree(item: item, repository: clone.path)
            path = record?.path
            switch try await manager.removeIfLanded(item, in: clone, landed: true) {
            case .removed: removal = "removed"
            case .notLanded: removal = "not landed"
            case .notAbandoned: removal = "not abandoned"
            case .dirty(let files): removal = "dirty: " + files.joined(separator: ", ")
            case .unknown: removal = "unknown"
            }
        } else {
            let record = try await manager.worktree(for: item, in: clone)
            path = record.path
            baseCommit = record.baseCommit
        }
        let relative = path.map { $0.replacingOccurrences(of: scratch.path + "/", with: "") }
        return ScenarioExport.WorktreeStepRecord(
            step: label, item: item, path: relative, branch: branch, baseCommit: baseCommit,
            worktreeExists: path.map { FileManager.default.fileExists(atPath: $0) } ?? false,
            branchExists: try await git.commit("refs/heads/\(branch)", in: clone) != nil,
            removal: removal)
    }
}

extension ScratchRepository {
    /// The item's live worktree folder, or nil before its `worktree` step.
    func worktreeFolder(_ item: String) async throws -> URL? {
        guard let record = try await manager.store.liveWorktree(item: item, repository: clone.path) else { return nil }
        return URL(fileURLWithPath: record.path, isDirectory: true)
    }

    /// Snapshots the item's worktree, or nil when it has none.
    func snapshot(_ item: String, reason: SnapshotReason, step: String) async throws -> ScenarioExport.SnapshotStepRecord? {
        guard let folder = try await worktreeFolder(item) else { return nil }
        switch try await snapshotter.snapshot(item, worktree: folder, reason: reason) {
        case .unchanged:
            return .init(step: step, item: item, reason: reason, commit: nil, parent: nil, files: [])
        case .taken(let commit, let parent):
            let files = try await git.run(["ls-tree", "-r", "--name-only", commit], in: clone).sorted()
            return .init(step: step, item: item, reason: reason, commit: commit, parent: parent, files: files)
        }
    }

    /// The item's live worktree record, or nil before its `worktree` step.
    func liveWorktree(_ item: String) async throws -> WorktreeRecord? {
        try await manager.store.liveWorktree(item: item, repository: clone.path)
    }

    /// `git log` of the item's snapshot ref, newest first; empty before its first snapshot.
    func snapshotLog(_ item: String) async throws -> [String] {
        guard try await snapshotter.latest(item, in: clone) != nil else { return [] }
        return try await git.run(["log", "--format=%H %s", Snapshotter.ref(for: item)], in: clone)
    }
}

/// The clock a scenario runs on: it moves only when a step advances it, like the test suite's
/// `ManualClock`, which lives in the test-support target the dev tool does not link. A cancelled
/// sleeper throws `CancellationError` at once.
public final class ScenarioClock: CroisquesseinClock, @unchecked Sendable {
    private struct Sleeper {
        let id: UUID
        let deadline: Date
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct Waiter {
        let id: UUID
        let count: Int
        let continuation: CheckedContinuation<Void, Never>
    }

    private let lock = NSLock()
    private var current: Date
    private var sleepers: [Sleeper] = []
    private var waiters: [Waiter] = []

    public init(now: Date) {
        current = now
    }

    public var now: Date { lock.withLock { current } }

    /// Suspends until a step advances the clock to `deadline`, or the task is cancelled.
    public func sleep(until deadline: Date) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let resumeNow: Bool = lock.withLock {
                    if deadline <= current || Task.isCancelled { return true }
                    sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    return false
                }
                if resumeNow {
                    if Task.isCancelled { continuation.resume(throwing: CancellationError()) } else { continuation.resume() }
                } else {
                    wakeWaiters()
                }
            }
        } onCancel: {
            let cancelled: Sleeper? = lock.withLock {
                guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                return sleepers.remove(at: index)
            }
            cancelled?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves the clock forward by `seconds` and wakes every sleeper now due.
    public func advance(by seconds: TimeInterval) {
        let due: [Sleeper] = lock.withLock {
            current = current.addingTimeInterval(max(0, seconds))
            let due = sleepers.filter { $0.deadline <= current }
            sleepers.removeAll { $0.deadline <= current }
            return due
        }
        due.forEach { $0.continuation.resume() }
    }

    /// Waits until at least `count` tasks sleep on this clock, or the task is cancelled.
    public func waitForSleepers(_ count: Int = 1) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let ready: Bool = lock.withLock {
                    if sleepers.count >= count || Task.isCancelled { return true }
                    waiters.append(Waiter(id: id, count: count, continuation: continuation))
                    return false
                }
                if ready { continuation.resume() }
            }
        } onCancel: {
            let cancelled: Waiter? = lock.withLock {
                guard let index = waiters.firstIndex(where: { $0.id == id }) else { return nil }
                return waiters.remove(at: index)
            }
            cancelled?.continuation.resume()
        }
    }

    private func wakeWaiters() {
        let ready: [Waiter] = lock.withLock {
            let ready = waiters.filter { $0.count <= sleepers.count }
            waiters.removeAll { $0.count <= sleepers.count }
            return ready
        }
        ready.forEach { $0.continuation.resume() }
    }
}

/// Reads a started session's events in the background, so a `start` step can wait for its first
/// message and a `stop` step can read them all once it has ended.
private final class SessionWatcher: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [SessionEvent] = []
    private var sawMessage = false
    private var messageWaiters: [CheckedContinuation<Void, Never>] = []
    private var reader: Task<Void, Never>?

    init(_ session: AgentSession) {
        let task = Task { [self] in
            for await event in session.events { take(event) }
            take(nil)
        }
        lock.withLock { reader = task }
    }

    /// Waits for the session's first message, or for its events to end.
    func firstMessage() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let ready: Bool = lock.withLock {
                if sawMessage { return true }
                messageWaiters.append(continuation)
                return false
            }
            if ready { continuation.resume() }
        }
    }

    /// Every event, once the session's events have ended.
    func allEvents() async -> [SessionEvent] {
        let task = lock.withLock { reader }
        await task?.value
        return lock.withLock { events }
    }

    /// Records `event`; nil marks the end, which also releases anyone waiting for a message.
    private func take(_ event: SessionEvent?) {
        let release: [CheckedContinuation<Void, Never>] = lock.withLock {
            if let event { events.append(event) }
            var isMessage = event == nil
            if case .message = event { isMessage = true }
            guard isMessage, !sawMessage else { return [] }
            sawMessage = true
            defer { messageWaiters = [] }
            return messageWaiters
        }
        release.forEach { $0.resume() }
    }
}
