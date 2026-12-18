/// The store's schema, as the ordered list of its migrations. A migration's version is its
/// place in this list, counted from 1, and is the file's `PRAGMA user_version` once applied.
///
/// A hub file: each slice that stores something adds one line at the end, taking the next
/// place as it rebases onto `master`. Never reorder, remove or edit a line that has landed.
public enum Schema {
    public static let migrations: [Migration] = [
        M001Accounts.migration,
        M002Worktrees.migration, // S-19
        M003Canary.migration, // S-13
        M004Usage.migration, // S-26
        M005ConfigRenders.migration, // S-14
        M006Sessions.migration, // S-21
        M007Handoffs.migration, // S-22
        M008Capacity.migration, // S-29
        M009Decisions.migration, // S-34
        M010Outcomes.migration, // S-41
        M011ItemOverrides.migration, // S-37
        M012Parked.migration, // S-23
        M013Runs.migration, // S-42
        M014Held.migration, // S-73
        M015DecisionInputs.migration, // S-75
        M016TierFailures.migration, // S-48
        M017FrictionFlags.migration, // S-60
        M018Sizes.migration, // S-49
        M019ImprovementNotes.migration, // S-61
        M020Inbox.migration, // S-51
        M021Candidates.migration, // S-62
        M022PullRequests.migration, // S-67
        M023FiledImprovements.migration, // S-63
        M024ImprovementChecks.migration, // S-65
        M025RunnerWait.migration, // S-70
        M026RunningSessions.migration, // S-86
        M027Attempts.migration, // S-109
        M028GateAttempts.migration, // S-113
        M029RemoteActions.migration, // S-104
        M030RemoteDispatch.migration, // S-125
        M031CanaryRulesDigest.migration, // B-21
        M032AnsweredQuestions.migration, // S-144
        M033QuestionDiscussions.migration, // S-145
    ]

    /// The version a fully migrated file is at.
    public static var latestVersion: Int { migrations.count }
}
