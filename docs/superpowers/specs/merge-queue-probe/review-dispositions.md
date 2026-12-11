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
| Sequential-admission and delayed-Added replays for the attempt link | handle not printed until linked; ambiguity `20/escalate` | 5 |
| Policy and not-mergeable refusal payloads (unobserved) | synthetic fixtures labelled as such; unmatched responses reconciled read-only | 5 |
| Positive `GITHUB_TOKEN` reads of merge methods and strict flag | fail closed; positive read required in qualification before activation | 2, 12 |
| Close-cascade classification (one sample), failure-ahead rebuild, live pre-merge re-run, same-base readmission after rule loss, runner-queued lane, dequeue-then-jump | `20/escalate` | 12 |

Approach note: attempt identity drew two distinct counterexamples (timestamp skew, then the cursor race). Disposition: the report records observations and fail-closed constraints; the exact mechanism is settled in PR 1 (Tasks 4–5) under its own tests and review, not in this report.
