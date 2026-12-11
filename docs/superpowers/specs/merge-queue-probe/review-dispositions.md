# Probe report review dispositions

Review loop for `docs/superpowers/specs/2026-12-10-merge-queue-probe.md` (PR #73), per `_shared/REVIEW-LOOP.md`.

## Round 1: consideration `20261211T053318-039d29d9a6f39ece2b84e1bb` (16 items)

All 16 fix-now, addressed in 00bf82f: traces added (`snapshots.jsonl`, `lane-logs.txt`, `script-output.txt`); every Results row carries a source and status; decisions rewritten (attribution by event pairing, no timestamp identity; no lost-response adoption; actor-aware outcome table; run ownership by group commit; timeout result separated from policy, 30-minute stall rule dropped; promotion as withdraw plus successor; full evidence predicate; credential matrix by consumer); design-change record added. "Do not act on" items respected.

## Round 1 verification (43 still open, 5 new)

Fixed in aa0a5fd: factual labels (W13 target, Q11 squash title, Q13 inputs, Q1/Q16 failure-ahead status, Q6 W7 precondition, Q9 and Q17 unobserved cases, push refusal qualified as one sample, trailing whitespace); timeline-cursor race (link via the persisted response and the live entry, last Added while live, exactly-one rule otherwise); orphan classification (matched, orphan, unresolved); settling point for a missing removal event (30 minutes of successful reads); close classification made attempt-local; ready cycle requires a ready event after the head became current (Task 5 Step 3); credited attempt only when forced, carried-forward jobs by job ID; DC2 (lost-response predicate) and DC4's Task 2 consumer added; rollback text noted as plan-carried; unreadable `GITHUB_TOKEN` fields reported to Josh before Task 3.

Deferred with a fail-closed default (`20`, no mutation) to the plan task that owns the mechanism and its tests:

| Item | Default until settled | Task |
| --- | --- | --- |
| Positive binding of a PR run to its PR number and event-time base SHA | evidence needing the historical base returns `20` | 4 |
| Attempt-identity algorithm for ended attempts (replays of sequential admissions and late-published events) | without a group commit `mq` recorded on the live entry, `20/escalate` (superseded by round 2) | 5 |
| Policy and not-mergeable refusal payloads (unobserved) | synthetic fixtures labelled as such; unmatched responses reconciled read-only | 5 |
| Positive `GITHUB_TOKEN` reads of merge methods and strict flag | fail closed; positive read required in qualification before activation | 2, 12 |
| Close-cascade classification (one sample), failure-ahead rebuild, live pre-merge re-run, same-base readmission after rule loss, runner-queued lane, dequeue-then-jump | `20/escalate` | 12 |

Approach note: attempt identity drew two distinct counterexamples (timestamp skew, then the cursor race). Disposition: the report records observations and fail-closed constraints; the exact mechanism is settled in PR 1 (Tasks 4–5) under its own tests and review, not in this report.

## Round 2: replacement consideration `20261211T060554-d2d2e0648c8a9d0be1102026` (38 clusters, all adjudicated; synthesis failed on prompt size, so clusters and adjudications were read from `ras report`)

All fix-now, in the commit after 26ff29a:

| Clusters | Disposition |
| --- | --- |
| C-005, C-020, C-026, C-027, C-036 (live-entry link binds to a previous admission when the new Added is published late) | Third counterexample on attempt identity: approach stop resolved by removing the linking mechanism. Decision 1 now states only the proof (a group commit `mq` read on the live entry, matched to `beforeCommit` or the merge commit) and `20/escalate` otherwise; the algorithm is Task 5's. DC1 (handle field) withdrawn. |
| C-001, C-009, C-024, C-029 (ref-keyed concurrency can cancel a live successor) | `merge_group` concurrency keyed on the group commit (decision 7, DC3). |
| C-022, C-023, C-031 (pre-merge completion does not prove the credited attempt) | Credit only single-attempt runs; any pre-merge re-run gives `13` (decision 10). |
| C-006, C-025, C-028, C-035 (`--readmit` after rule loss contradicts Task 5) | Rule-loss re-admission is Josh's native admission only (decision 4). |
| C-018, C-030 (promotion before rehearsal; unknown vs absent successor) | Promotion is Josh's native path until Task 12 rehearses an `mq` path; lost responses there follow decision 2 (decision 5). |
| C-012, C-032 (jump's displaced run no longer cancelled promptly) | Recorded in decision 6 and DC2. |
| C-008, C-013, C-016, C-017, C-021, C-034 (ready-cycle rule stricter than design, evidence wording, placeholder binding) | Decision 9 says the post-ready run only sequences admission (placeholders are never merge evidence; the queue run is the gate); DC6 added. |
| C-003, C-004, C-010, C-014, C-037, C-038 (credential claims exceed the recorded projections; scripts do not read the variable) | Q8 and decision 12 narrowed to recorded fields; only the predicate reads `vars`; positive reads required in Task 12 and Task 8 Step 4. |
| C-002 (timeout-minutes does not bound a runner-queued lane) | Decision 8 and DC4 reworded. |
| C-007, C-015, C-033 (PR 30 closed before its re-run) | Q17 corrected. |
| C-011 (Task 5 lost-response outcomes) | Alignment noted in decision 2 for PR 1. |
| C-019 (notes-only facts marked as traced) | Q4, Q5 and Q8 source labels corrected. |

The bounded loop ends here: these fixes were self-checked against the cluster evidence, not re-verified by RAS (the run has no synthesis to verify against). PR 1's review loop exercises every decision in code and tests.
