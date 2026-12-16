---
name: implement-architecture-slice
description: Execute one audited child issue produced by architecture-handoff from contract preflight through one PR, review, exact-head validation, merge, journal, and program tracking. Use when the user provides an architecture-handoff child issue or its mirrored OmniFocus task, or asks to implement an audited architecture slice. Standalone or unplanned work belongs to planit; parent and tracking issues require an explicit architecture-handoff run.
---

# Implement Architecture Slice

Execute exactly one audited slice. Treat its committed plan as the design authority and translate that contract into one verified PR without creating another implementation plan.

## 1. Resolve the slice contract

Accept one GitHub child issue or its mirrored OmniFocus task. When given OmniFocus, use `omnifocus-cli` to resolve the child issue URL.

Require the child issue to contain all of the following:

- `<!-- architecture-handoff-slice:v1 -->`.
- `**Dispatch:** \`$implement-architecture-slice\``.
- A 40-character plan commit, plan path, and exact slice heading.
- Current state and blocker links. The child is a pointer surface; the exact plan slice owns the substantive contract.

Read the repository instructions; child and parent current state; the current default-branch slice contract; a bounded diff from its recorded plan commit when the governing contract changed; its referenced invariants and ADR/domain docs; only the unresolved review history named by the slice; and the relevant program dependencies and live GitHub tracker entry linked through the parent. For older parents without that link, verify the assigned tracker or find the unique tracker referencing the program index and parent. If unclear, ask for its URL. Stay inside the slice's declared context budget: do not ingest complete historical plan versions, audit chronology, or mirrored contracts.

Read the shared [review-loop baseline](../_shared/REVIEW-LOOP.md) and [contract-closure baseline](../_shared/CONTRACT-CLOSURE.md) here, not when implementation or review begins. Stop if either shared baseline is unavailable.

Take repository facts and any `Review-loop exception:` entries as the shared review-loop protocol describes.

Verify every blocker is closed with evidence satisfying the dependency, the child is currently eligible on GitHub and the slice still agrees materially with its recorded contract. Check any required committed marker against live evidence. If the plan changed after the recorded commit, inspect the bounded governing diff for that slice and its referenced invariants; continue only when the slice contract is unchanged or the child pointer was explicitly synchronized with the accepted revision.

If the slice qualifies for the shared [legacy-program rebaseline](../_shared/CONTRACT-CLOSURE.md#keep-contracts-and-tracking-bounded), freeze dispatch and route to `$architecture-handoff`; do not reinterpret the legacy contract inside this execution workflow.

Inspect any open PR or implementation branch named by the issue or plan. Continue it only under the recorded retain/rework disposition. Treat unmentioned existing work as evidence to evaluate, never as an implicit baseline.

This step is complete when one marked child, one accepted slice contract, one intended PR, and a closed blocker set agree.

## 2. Emit the execution preflight

Inspect the current code to confirm the plan's factual assumptions. Emit a short preflight containing:

- The accepted outcome, non-goals, and one-PR boundary.
- The likely files and real seams involved.
- Each material artifact's classification, including the payoff, supported domain, owner, and retirement policy for any verification aid approved as a blocking maintained deliverable.
- The supported input domain, representation owner, universal/canonical-subset/example-level guarantee, and finite terminating evidence.
- The tests to make red first and any sensitive-assertion premises for new or affected existing tests under the shared [TDD handoff](../_shared/IMPLEMENTATION-PRACTICES.md#tdd-handoff), plus the preservation, restart, failure, concurrency, platform, and stress gates admitted by the evidence budget. Group these checks by [validation timing](../_shared/REVIEW-LOOP.md#validation-timing) and explain any early broad suite or stress gate. Preserve explicit timing in the accepted slice.
- The enforcement owner, authority-completeness obligations, transitional-seam budget, traced blast radius (including affected existing tests), and explicitly untraced effects.
- For closure triggered by the shared policy, the invariant, enforcement owner, semantic matrix location, evidence budget, and uncovered cells; otherwise the plan's recorded not-triggered disposition.
- The declared dispatch-context and review-round budgets.
- The branch/worktree choice, existing-work precautions, and stop conditions.

This preflight reports how the accepted slice will be executed; it does not reopen its design. Continue after reporting it. Wait for approval only when the user explicitly requested an approval gate.

Enter the scoped re-audit branch below when current code invalidates an accepted assumption, the issue and plan disagree, ownership or authority must change within the accepted outcome, an untraced effect becomes material, or review produces a `stop-for-decision` finding that can still retain the accepted child and one-PR boundary without a new product or representation choice. A `defer` or `reject` finding does not enter re-audit. Any stop from the shared representation gate requires an operator decision and cannot enter this branch. An adjacent-slice crossing, product decision, representation choice, irreversible external action, or inability to retain one independently green PR is not a scoped repair; preserve useful branch state and ask the user to invoke `$architecture-handoff`.

## Scoped re-audit branch

The original `$implement-architecture-slice` invocation authorizes routine scoped re-audits that retain the accepted child, end-to-end outcome, and one-PR boundary. Do not ask the user to invoke another skill merely to enter this branch.

1. Preserve the implementation branch and stop code edits, RAS cycles, certification, and CI.
2. Reconstruct only the relevant code and unresolved review or verification evidence. Apply the shared [contract-closure reference](../_shared/CONTRACT-CLOSURE.md) only to accepted invariant-and-owner roots involved in the stop and only when both material-risk triggers remain true.
3. Re-run the slice gates: representation ownership, artifact classification, evidence budget, single owner, authority completeness, transitional seams, preservation, blast radius, context fit, and the strongest split/merge cases. Weigh any replacement design with the shared [design-cost reference](../_shared/DESIGN-COST.md); ordinary execution follows the accepted plan and does not reopen settled designs.
4. Continue only when the same child and one-PR outcome pass those gates with a central enforcement design and a finite terminating evidence plan.
   - Update the current normative plan contract in place. Put the coverage matrix and current disposition there; put trigger chronology, review/verification IDs, receipts, and superseded findings in a linked audit artifact or PR discussion.
   - Publish through the repository's authorized path and require the resulting commit to be reachable from the plan's authoritative branch before synchronizing the child issue's exact plan pointer. Do not copy the plan SHA into OmniFocus, parent, or program mirrors.
   - Have the coordinator (or the standalone implementer) refresh parent/tracking issues and track/program OmniFocus notes with current disposition, blockers/frontier, and pointers only. Keep re-audit docs out of the implementation diff unless the accepted plan explicitly co-locates them there.
5. If closure requires another child, adjacent scope, a different PR boundary, changed product intent, an irreversible external action, or an unresolved authority decision, preserve the branch and ask the user to invoke `$architecture-handoff`.
6. Post a concise re-audit receipt to linked audit history or PR discussion and update the child with the current plan-section pointer, exact docs commit, current state, and resume point. Reconcile the implementation branch with the advanced default branch and emit that receipt to the user.
   - For a re-audit triggered by the execution preflight, return to Step 2, re-check the revised contract against current code, emit the revised execution preflight, and then enter Step 3.
   - For a re-audit triggered by review preparation, implement and test the accepted repairs, then resume Step 4 under the shared [preparation pass resumption rules](../_shared/REVIEW-LOOP.md#code-review-preparation-pass) against the revised contract.
   - For a RAS-review-triggered re-audit, resume the triggering review's inner loop: implement and test the central fix, push it, verify the triggering review against that exact head, and only then request a fresh review.

The branch is complete when the declared terminating evidence plan is satisfied and pointer-based tracking surfaces agree on current state. An [approach stop](../_shared/REVIEW-LOOP.md#approach-stops) ends the current fix/verify/review cycle but does not by itself select `$architecture-handoff`. Route it through the decision rules above: use this scoped re-audit when the accepted child, outcome, representation contract, and one-PR boundary remain intact; require `$architecture-handoff` only when closure requires another child, adjacent scope, a different PR boundary, changed product intent or representation, irreversible external action, or an unresolved authority decision. Do not resume code edits or RAS cycles until that routing decision is recorded.

## 3. Implement one PR

Create a fresh branch/worktree from current default-branch HEAD unless the accepted disposition names existing work to retain or rework, or an orchestration assignment explicitly selects a discovered verified base revision during a `red` or `unknown` post-merge CI health hold (start from that selected revision and reconcile onto the recovered default branch before review and merge per [post-merge CI health](../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in)). Keep unrelated work untouched.

Load `tdd` and apply the shared [TDD handoff](../_shared/IMPLEMENTATION-PRACTICES.md#tdd-handoff) at the seams named by the accepted slice; treat those seams as pre-agreed and include what each catches and misses and any sensitive-assertion premises in the execution preflight without reopening the approved design. Make the specified characterization or failing tests red, implement the narrowest contract-satisfying change, and run focused checks regularly within the accepted evidence budget. Independently disposition each substantive failure or review finding before designing a fix. Apply the shared semantic-family, contract-closure, artifact, and non-recursion policies only to `fix-now` findings. Preserve the named single owner, authority boundary, artifact classes, intermediate contract, and non-goals. Report worthwhile deferred improvements instead of absorbing them, and do not create follow-up busywork for rejected or marginal findings.

Complete the focused checks and any other checks due before review. Commit only scoped files, push, and open one product PR that links the parent and plan, records the plan commit and slice heading, and references the child issue per the [PR-body issue-closure rule](../_shared/REVIEW-LOOP.md#structure) (check `mq mode` via [Merge path](../_shared/REVIEW-LOOP.md#merge-path), or default to `Refs #N` when not yet checked). Load `pr` and follow the shared [PR composition](../_shared/IMPLEMENTATION-PRACTICES.md#pr-composition) rules while retaining those required fields.

Keep live readiness, assignments and progress counts on GitHub. Leave the program index and other slices' status alone unless the repository or accepted contract requires a committed transition. A dated snapshot alone creates no such requirement. Flag a conflicting live summary to the coordinator or, when standalone, the program owner for one authorized correction. Before the first review, include every required transition in the product PR, scoped to this slice wherever possible. Coordinate any unavoidable shared edit with its owner. If the repository convention requires the PR number, open the PR first as a draft (`gh pr create --draft`) and then push the status commit before review. Write facts that become true when the PR reaches the default branch; do not predict a merge SHA, journal entry, hosted run, or other unknown receipt. Do not defer required edits to a routine docs-only frontier PR.

If a committed prediction is required, include only successors whose remaining prerequisites would be satisfied at merge. If landing order changes what must be committed, even in separate files, agree on the first candidate with the coordinator or, when standalone, the program owner. Hold only the affected later admissions or direct merges until the earlier landing is verified and the prediction revalidated under Step 4. A shared successor tracked only on GitHub requires no such sequencing.

Effective readiness still requires a verified [closure receipt](../_shared/REVIEW-LOOP.md#closure-receipt) and live blocker checks — a committed frontier prediction that lands before verification is provisional only.

This step is complete when the intended PR implements every acceptance criterion, includes its committed completion/frontier transition where applicable, and changes no neighboring slice contract.

## 4. Review, certify, and merge

Follow the shared [review-loop protocol](../_shared/REVIEW-LOOP.md) for every loop rule. Judge and fix findings yourself; use RAS only as that protocol permits. Apply the scoped re-audit and operator-decision rules to preparation and RAS findings alike. Route a `stop-for-decision` finding to the scoped re-audit branch only when no new user decision is required, and record dispositions and causal roots in linked audit history rather than appending them to the normative plan.

Always run RAS reviews through `ras-review` and RAS verifications through `ras-verify`. This is mandatory: never invoke `ras review`, `ras verify`, or equivalent direct CLI paths during this workflow, even when their syntax is known. Those skills carry run handling, severity-independent finding disposition, and the routing that presents only `stop-for-decision` findings to the operator before any fix; a direct CLI call silently drops all of it. If either required skill is unavailable, stop and report the missing dependency instead of falling back to the CLI.

Use the exact normative plan slice and its referenced invariants as the accepted contract. Build every prompt from that contract and the shared [review briefing](../_shared/REVIEW-LOOP.md#review-briefing), following `ras-review`'s mechanical quoting guidance. Link round history without copying chronology into the plan. Before the first review, confirm the candidate contains every applicable committed completion/frontier transition from Step 3; adding one after review changes the reviewed head and requires the shared exact-head gates again. Before exact-head certification — and again immediately before `gh pr ready` / `mq enqueue` in `queue` mode (or merge in direct mode) — recheck this slice's eligibility and any required prediction against live blocker and merge state. At those same checks apply any declared [post-merge CI health](../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in). Hold this candidate if it is no longer eligible. If a required prediction changed, convert an already-ready PR to draft (`gh pr ready --undo`), correct the product PR, and repeat the gates required for its new head.

Before each inner fix loop, record the dispositions required by the shared baseline against the exact slice contract. Only `fix-now` findings enter implementation; route `stop-for-decision` appropriately, keep `defer` and `reject` findings out of both paths, and apply the shared approach-stop history check to review and verification evidence. Before declaring two findings the same root, record the shared contract-closure comparison: exact invariant, concrete central enforcement seam, both semantic classes, and why the earlier accepted family had to cover the later case. Do not equate roots merely because they share a package, table, transaction helper, lifecycle, or broad authority concern.

Execute the shared [bounded review algorithm](../_shared/REVIEW-LOOP.md#bounded-review-algorithm). Once review is complete with no unresolved stop, push the final candidate, discover the target branch's live mode via [Merge path](../_shared/REVIEW-LOOP.md#merge-path), and complete [exact-head local certification](../_shared/REVIEW-LOOP.md#exact-head-local-certification-and-hosted-ci), including the package suites and stress gates due at this stage. Schedule the repository's ordinary local suite here by default and apply [validation timing](../_shared/REVIEW-LOOP.md#validation-timing) to any earlier result. Then execute the shared [merge path](../_shared/REVIEW-LOOP.md#merge-path) ([Direct mode](../_shared/REVIEW-LOOP.md#direct-mode) or [Queue mode](../_shared/REVIEW-LOOP.md#queue-mode)) through its verified [closure receipt](../_shared/REVIEW-LOOP.md#closure-receipt), keeping the certified head distinct from the landed SHA and applying [When the default branch advances](../_shared/REVIEW-LOOP.md#when-the-default-branch-advances) plus the scoped revalidation above whenever the base advances. Unrelated tracker activity alone requires no head change.

This step is complete only when the exact locally certified head has landed on the default branch with a verified [closure receipt](../_shared/REVIEW-LOOP.md#closure-receipt), its review evidence covering it directly or through a recorded base update. Handle `indeterminate` (exit `20`) per the shared [Queue mode](../_shared/REVIEW-LOOP.md#queue-mode) recovery rules (never auto-resubmitting after an uncertain mutation, stopping on active-watcher conflicts or ambiguity, and withholding closure throughout uncertainty). On `merged-unverified` (exit `13`), report any provisional committed frontier prediction that landed in the product commit, keep the child issue open, and freeze live labels, tracker, journal, OmniFocus, and successor dispatch; on a `hold:` line, stop with child issues and frontiers untouched and report the evidence.

## 5. Close the program loop

**Only after step 4 holds a verified [closure receipt](../_shared/REVIEW-LOOP.md#closure-receipt) on the default branch**, record the completion account with the [`dev-journal`](../dev-journal/SKILL.md) skill without RAS. **NEVER draft or reserve the journal account before the main work has merged.** The account records the merge; the product PR already owns any required committed completion/frontier state, so do not create or plan a routine third PR to advance it. A journal-pending account, as that skill defines it, does not stop the rest of this step. Ensure the child issue is closed (closing it explicitly after verifying the receipt when `Refs #N` was used), then revalidate every pending `defer` against that landed commit per the shared [deferred-finding revalidation](../_shared/REVIEW-LOOP.md#deferred-finding-revalidation) rule — drop the ones this PR already resolved, and cite the landed SHA plus current `file:line` on the rest. Create review follow-up issues only for the survivors, and use `omnifocus-cli` to complete the exact slice task and add those follow-ups, honoring any declared [automated-incident OmniFocus exclusion](../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in).

Verify any required committed transition against the landed result. Make the verified [closure receipt](../_shared/REVIEW-LOOP.md#closure-receipt) discoverable from the child issue or product PR, including the exact-head local certification evidence. Reuse existing links and omit private paths, session IDs and review-tool state.

Under orchestration, hand the receipt and affected successor IDs to the coordinator, who owns the following reconciliation. When working standalone, perform it yourself.

Re-read live blockers, holds, ownership and closure evidence for affected successors. Refresh the tracking issue, program-parent frontier and remaining blockers, preserving concurrent changes. Mark an unclaimed successor agent-ready and remove its OmniFocus blocked prefix only when every dependency is satisfied and applicable holds have cleared. Keep those mutable mirrors to current state, blockers, and pointers; do not copy contracts, audit history, or exact plan-SHA narratives into them. Do not open a separate frontier/status PR merely to repeat the product PR's state transition. If post-merge evidence invalidates the committed transition, treat that as an exceptional correction: report the mismatch, update live mirrors to facts, and use the repository's authorized corrective path rather than representing it as routine slice closure.

Report the PR, certified head, assessed base (when in queue mode), landed commit, [closure receipt](../_shared/REVIEW-LOOP.md#closure-receipt) and hosted run (keeping asynchronous post-merge validation separate from merged status), journal result using the [`dev-journal` reporting instructions](../dev-journal/SKILL.md#report-to-the-user), issue/OmniFocus updates, affected successors handed off or newly ready slices confirmed, follow-ups, and any remaining untraced effects.

Finish the child work when the verified landing, required committed state, child issue, journal result (accepted or reported journal-pending) and applicable child mirrors agree. An orchestrated worker finishes upon handing off that evidence and any pending repairs. The coordinator remains responsible for reconciling the program. A standalone run also requires successor readiness, program frontier and applicable shared mirrors to agree before completion.
