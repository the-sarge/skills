---
name: loop-review-merge
description: Drive a PR to merge through a controlled, agent-in-the-loop review cycle. Use when the user asks to review a PR until merged. Runs each PR through a manual `ras review`/`ras verify` loop (the agent does the fixing — never the auto-fixer) before merge.
---

# loop-review-merge

Drive a PR to merge through a review loop where **you** do the fixing and judging and RAS is used **only** to review and verify.

## Workflow

1. Follow the shared [review-loop protocol](../_shared/REVIEW-LOOP.md), taking repository facts as it describes.
2. Require the accepted contract to satisfy the shared [review briefing](../_shared/REVIEW-LOOP.md#review-briefing), then execute the [bounded review algorithm](../_shared/REVIEW-LOOP.md#bounded-review-algorithm).
3. Discover the target branch's live mode via [Merge path](../_shared/MERGE-PATH.md#merge-path) and complete [exact-head local certification](../_shared/MERGE-PATH.md#exact-head-local-certification-and-hosted-ci).
4. Execute the shared [merge path](../_shared/MERGE-PATH.md#merge-path) for the target branch's mode ([Direct mode](../_shared/MERGE-PATH.md#direct-mode) or [Queue mode](../_shared/MERGE-PATH.md#queue-mode)), including [base-advance handling](../_shared/MERGE-PATH.md#when-the-default-branch-advances) and any declared [post-merge CI health](../_shared/MERGE-PATH.md#post-merge-ci-health-opt-in), until you hold a verified [closure receipt](../_shared/MERGE-PATH.md#closure-receipt).
5. With that receipt, complete the shared [post-merge steps](../_shared/REVIEW-LOOP.md#for-each-pr) 7 and 8: the journal account when the merge is on the default branch, then deferred-finding revalidation and OmniFocus.

When the protocol produces `stop-for-decision`, preserve the branch, record all dispositions and the review and verification history plus the precise invariant-and-owner root, and report the required design decision to the user. A `defer` or `reject` finding does not enter this branch. This merge skill does not silently widen or redesign the PR.

Apply shared [contract closure](../_shared/CONTRACT-CLOSURE.md) only after [finding disposition](../_shared/REVIEW-LOOP.md#finding-disposition) assigns `fix-now`; apply the shared [approach stops](../_shared/REVIEW-LOOP.md#approach-stops) throughout. Use the shared [difficult-failure diagnostic route](../_shared/REVIEW-LOOP.md#difficult-accepted-failures) when its conditions apply, then resume this workflow at the interrupted phase.

The skill is complete when the locally certified head has landed on the target branch with a verified [closure receipt](../_shared/MERGE-PATH.md#closure-receipt), its review evidence covering it directly or through a recorded base update, any journal account due under step 7 is accepted or reported journal-pending, every pending `defer` is revalidated, and OmniFocus is updated or its gap reported. Handle `indeterminate` (exit `20`) per the shared [Queue mode](../_shared/MERGE-PATH.md#queue-mode) recovery rules (never auto-resubmitting after an uncertain mutation, stopping on active-watcher conflicts or ambiguity, and withholding merge closure throughout uncertainty). On `merged-unverified` or a `hold:` line, stop and report the evidence without running merge closure.
