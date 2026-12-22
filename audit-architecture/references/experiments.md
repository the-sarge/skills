# 6. Test competing explanations

## Before running

Apply [Experiment before debating](../../_shared/DESIGN-COST.md#experiment-before-debating). Distinguish reproducing a symptom from testing the explanation or demonstrating a feasible design.

Challenge the choice of cases before designing a run or relying on a previous one. [Derive distinctions separately from the contract and from code paths](discovery.md#trace-a-consequential-decision). Which legal history could satisfy every modeled invariant yet violate a guarantee? Target the smallest missing comparison that could change the decision, or narrow the claim. Reusing one model or fixture provides no independent check on its coverage.

Reuse valid results. If all credible outcomes lead to the same choice, explain why and skip the run.

Write the first two entries of this short record before changing anything. Complete it in the response even for failed or inconclusive runs.

- **Decision and predictions.** Name the baseline, candidates, competing explanations, predicted observable outcomes and disqualifiers for each. What result changes the decision? Which guarantees must hold throughout?
- **Method.** Name the smallest representative workload, observable interface, independent expected result, failure schedule, authorized environment, controls and stopping condition.
- **Replay.** Give exact source and variant identity, relevant differences, tool versions, setup, inputs, commands or executable steps, observations and cleanup. Include enough to reconstruct disposable variants without relying on a temporary path.
- **Verdict.** Compare predictions with actual results, including failures and contamination. Distinguish behavior under injection, a reachable production path, observed natural occurrence and measured frequency. State limits, remaining alternatives, revised conclusions and next decision.

## Isolation

Only execute in `experiment` mode for the requested question. Confirm the actual baseline and permitted effects first. Follow target worktree, branch, testing and isolation rules. Use a dedicated disposable worktree or permitted export, or an isolated scratch model. Keep the original checkout, production data, live services, credentials, shared configuration and other workers untouched. Contain caches, subprocesses, outputs and fault injection. If isolation or authority is uncertain, return the proposed method and specific gap without running it.

Pin each variant to the baseline. Account for exclusions such as uncommitted work. Preserve existing tests and expectations. Keep instrumentation disposable and check whether it changes timing or behavior. Capture replay evidence before removing only resources you created under the target's cleanup rules. Report retained artifacts and verify the original state afterward.

## Choose evidence that can distinguish the predictions

For a claim about a specific boundary, show the condition occurred, the deciding consumer received the varied input and an independent observation confirms the effect. Check for earlier guards that bypass the candidate and identical diagnostics hiding different resource outcomes. Separate attempt, commitment, later observation and successful presentation where they can diverge.

For disputed causality, pair histories that differ at the decisive step. Compare the baseline, a change admitting a previously excluded case and a later correction only as needed to distinguish a pre-existing defect, new exposure and an introduced regression.

- For state spaces use an executable model or disposable `prototype`. State bounds and assumptions. A counterexample needs a reachable product counterpart. A finite pass establishes only the explored cases.
- For consequential implementation behavior use real collaborators and meaningful interfaces where practical. Consult the [testing standard](../../_shared/TESTING-STANDARD.md) and [local testing contract rule](../../_shared/REVIEW-LOOP.md#testing-contracts). Use a known-bad control to check detection where useful, and a permitted case to expose overblocking.
- For ordering, pause at actual effects and vary the sequence deterministically. Combine independently tested conditions if their interaction decides correctness. Check both sides of a commit and distinguish rollback from lost confirmation. Use [durability-bugs](../../durability-bugs/SKILL.md) for restart diagnosis. Distinguish suspension, process death, network interruption, OS failure and physical storage failure. Claim only the failure model exercised.
- For migration, exercise mixed versions and real round trips. For performance, use [redesign-pipeline measurement guidance](../../redesign-pipeline/SKILL.md#3-establish-trustworthy-measurements) with comparable workloads and useful completion, including contention and variability. Check resource exhaustion and repeated interruption where progress matters.

Separate a viable principle from evidence for a specific implementation. Say whether an open qualification could change the design choice or only limits claims about the implementation. Reassess the baseline too. Keep negative results, invalidate only dependent conclusions and identify any product choice the experiment cannot settle.
