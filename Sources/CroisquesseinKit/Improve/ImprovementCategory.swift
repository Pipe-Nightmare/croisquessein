import Foundation

/// The seven kinds of friction an improvement note or a measured flag names (SPEC.md, Continuous
/// improvement → Categories). Each says what a note in it names, which measured figures flag it, and
/// what an accepted improvement in it is later checked against (S-65).
public enum ImprovementCategory: String, Codable, Sendable, CaseIterable {
    /// A slow suite, a gate run that changed nothing, a long wait for a build slot. Flagged by
    /// duration and by lease time held or waited.
    case testsAndBuilds = "tests-and-builds"
    /// Re-reading, wide searches, context the brief should have carried. Flagged by tokens and by
    /// tool calls.
    case tokens
    /// Context the worker had to work out, an owned file not listed, a ruling nobody had made.
    case brief
    /// An instruction that was ambiguous, contradictory or cost a detour; a push refused by branch
    /// protection (S-72).
    case rulesAndSkills = "rules-and-skills"
    /// The trap that bit: a fragile module, a missing test seam, a misleading name.
    case codeHealth = "code-health"
    /// A script failure, a flaky test, a permission prompt. Flagged by a failed or crashed exit.
    case tooling
    /// A wrong tier, a size estimate far off, a gap in the hand-off bundle. Flagged by an
    /// escalation and by a hand-off.
    case dispatch
}
