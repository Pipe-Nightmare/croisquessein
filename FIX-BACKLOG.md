# Croisquessein — Fix Backlog

Open findings against [app-standards](https://gitlab.com/tools5921030/app-standards).
**Evidence verified:** first portfolio audit on 2026-12-09 against published `0e3285b` and
the primary registry-path checkout (registry key `croisquessein`, a `tool_repos` entry). The audit
passed REPO-01/02/03/04/05/07 with no failing or partial result. REPO-05's checker reads only
`.gitlab-ci.yml`; `.github/workflows/ci.yml` does run `./test/run.sh` (read by hand), but
the first GitHub Actions run was still queued at audit time, so a green CI run is unverified.
`./test/run.sh` passed locally (planning checks, 0 problems). No build or app test ran: there
is no code yet. Durable evidence: `~/BuildDrive/evidence/croisquessein-onboarding-20261209/`.

Applicable rulebooks are `standards/repo.md` and `standards/all.md`. REPO-06 is out of scope:
Croisquessein vends no package that other repos resolve by relative path. `standards/app.md`
describes the App Store utility pipeline; Croisquessein is a tool repo with no App Store record,
Firebase, IAP, marketing site or satellite enrollment, and v1.0.0 excludes any release.

Priority: P1 data loss/required-delivery risk; P2 correctness/reproducibility; P3 hygiene.
Open work only. Fix the named rule against its exact Check, then update portfolio evidence.
Passing/not-applicable rules are omitted. Product construction stays in the roadmap.

## P1 — Submission risk

No open rows.

## P2 — Correctness and reproducibility

No open rows.

## P3 — Hygiene

No open rows.

## Verification required

| Rule | State | What is unverified, and how to verify it |
|---|---|---|
| `ALL-01` | ❓ | Croisquessein is public MIT software, but no privacy or terms URL is published and no build is distributed (ROADMAP: no release in v1.0.0). `ruby audit/check-live.rb all-01` enumerates registry `apps` only, so a `tool_repos` entry is never graded. Before the first distributed build, publish both pages and run that Check, or obtain a ruling that a tool repo is out of scope. |

## No rule yet

| Rule | State | Current evidence and next action |
|---|---|---|
| — | ❓ | Croisquessein is a native macOS app meant for distribution outside the App Store. No APP-NN or REPO-NN covers Developer ID signing, hardened runtime, notarisation or sandbox posture. v1.0.0 excludes release and notarisation, so nothing is owed now; settle the rule before the first distributed build. |
| — | ❓ | REPO-05's Check reads `.gitlab-ci.yml` only. Croisquessein is GitHub-only, so its CI wiring (`.github/workflows/ci.yml` → `./test/run.sh`) is invisible to the audit; a broken workflow would still grade ✅. Candidate amendment to REPO-05's Check. |
