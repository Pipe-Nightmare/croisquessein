# LOOP

Pending and landed lists below record the state at the layout change. Consult the live slice and issue records for current status.

## Assignment

| Lane | Pending | Landed | Responsibility | Skills a contributor needs |
|---|---|---|---|---|
| LOOP | B-02, S-48, S-82, S-43, S-44, S-46, S-94, S-95, S-97 | S-26, S-31, S-40, S-41, S-50, S-42 | Outcomes, the unattended run, tiers (S-48 right after S-42 on the critical path), stop conditions, gate and digests, two workers, resume policy; one worker type for the run loop and hand dispatch (S-82); following a queued item through Lockkeeper's status file, its Settings, and sending a rejection back to a worker (S-94, S-95, S-97) | Swift; careful state handling; testing with a manual clock |

## Handoffs

Take verification evidence and recovery after the launch guard. Own the stage plan, continuation and repeated-failure handling. Hand stage outcomes to METRICS. See the [lane order](../../LANES.md).
