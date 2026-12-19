---
name: loop-review
description: "Run the complete PR review loop without merging: review, disposition, fix, verify and any owed replacement review. Use when the user asks for a full RAS review loop, a review-fix-verify cycle, or to get a PR through review. To also merge, use `loop-review-merge`. For a single step, use `ras-review` or `ras-verify`."
---

# loop-review

Take a PR through its review loop, stopping before certification and merge, where **you** do the fixing and judging and RAS is used **only** to review and verify.

## Workflow

Follow the shared [review-loop protocol](../_shared/REVIEW-LOOP.md), taking repository facts as it describes. Require the accepted contract to satisfy the shared [review briefing](../_shared/REVIEW-LOOP.md#review-briefing), then execute the [bounded review algorithm](../_shared/REVIEW-LOOP.md#bounded-review-algorithm).

When the protocol produces `stop-for-decision`, preserve the branch, record all dispositions and the review and verification history plus the precise invariant-and-owner root, and report the required design decision to the user. A `defer` or `reject` finding does not enter this branch. This review-only skill does not silently widen or redesign the PR.

Apply shared [contract closure](../_shared/CONTRACT-CLOSURE.md) only after [finding disposition](../_shared/REVIEW-LOOP.md#finding-disposition) assigns `fix-now`; apply the shared [approach stops](../_shared/REVIEW-LOOP.md#approach-stops) throughout. Use the shared [difficult-failure diagnostic route](../_shared/REVIEW-LOOP.md#difficult-accepted-failures) when its conditions apply, then resume this workflow at the interrupted phase.

Treat uncommitted changes you did not make as user-owned. Force-push only when the user explicitly asks. Run `git diff --check HEAD` on every correction, including docs-only polish, before committing it.

Stop at the finish of the shared [review procedure](../_shared/REVIEW-LOOP.md#review-procedure). Leave certification, merge, journal, and tracking to the invoking workflow.

Report the final status, PR URL and head, review and verification run IDs, every disposition with a concise rationale, the checks that passed, the checks left for later stages, and any retained worktree or blocker. Include deferred, rejected, failed and unresolved findings.
