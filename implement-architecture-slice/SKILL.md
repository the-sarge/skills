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

Read the repository instructions, child and parent state, current default-branch slice contract, its referenced invariants and ADR/domain docs, and the relevant program dependencies and live GitHub tracker entry linked through the parent. Include a bounded diff from the recorded plan commit if the governing contract changed. For older parents without a tracker link, verify the assigned tracker or find the unique tracker referencing the program index and parent. If unclear, ask for its URL.

Read only the relevant unresolved history named by the slice or linked from the child or product PR. On resumption, recover the latest receipt, interrupted phase, source findings and rounds used from those links. Stay inside the slice's declared context budget. Skip complete historical plan versions, audit chronology and mirrored contracts.

Read the shared [review-loop baseline](../_shared/REVIEW-LOOP.md) and [contract-closure baseline](../_shared/CONTRACT-CLOSURE.md) here, not when implementation or review begins. Stop if either shared baseline is unavailable.

Take repository facts and any `Review-loop exception:` entries as the shared review-loop protocol describes.

Verify that the recorded plan commit is reachable from the remote default branch and contains the named slice. Check every blocker is closed with evidence satisfying the dependency, the child is currently eligible on GitHub and any required committed marker agrees with live evidence. If the plan changed after the recorded commit, inspect the bounded governing diff for that slice and its referenced invariants. Continue only when the slice contract is unchanged or the child pointer was explicitly synchronized with the accepted revision.

If the slice qualifies for the shared [legacy-program rebaseline](../_shared/CONTRACT-CLOSURE.md#keep-contracts-and-tracking-bounded), freeze dispatch and route to `$architecture-handoff`; do not reinterpret the legacy contract inside this execution workflow.

Inspect any open PR or implementation branch named by the issue or plan. Continue it only under the recorded retain/rework disposition. Treat unmentioned existing work as evidence to evaluate, never as an implicit baseline.

This step is complete when one marked child, one accepted slice contract, one intended PR, and a closed blocker set agree.

## 2. Emit the execution preflight

Inspect the current code to confirm the plan's factual assumptions. Emit a short preflight containing:

- The accepted outcome, non-goals, and one-PR boundary.
- The smallest real caller and observable result without a successor. Trace current code at `file:line` through access checks and adapters to the owner and back, including required failure or recovery paths. Identify missing links, who supplies them and material role or platform differences.
- Changing facts recomputed from their authoritative source, such as registry membership, permissions, limits and available allocations. Distinguish an incidental snapshot from an explicit requirement.
- Each material artifact's classification, including the payoff, supported domain, owner, and retirement policy for any verification aid approved as a blocking maintained deliverable.
- The supported input domain, representation owner, universal/canonical-subset/example-level guarantee, and finite terminating evidence.
- The tests to make red first and any sensitive-assertion premises for new or affected existing tests under the shared [TDD handoff](../_shared/IMPLEMENTATION-PRACTICES.md#tdd-handoff), plus the preservation, restart, failure, concurrency, platform, and stress gates admitted by the evidence budget. Group these checks by [validation timing](../_shared/REVIEW-LOOP.md#validation-timing) and explain any early broad suite or stress gate. Preserve explicit timing in the accepted slice.
- The enforcement owner, authority-completeness obligations, transitional-seam budget, traced blast radius (including affected existing tests), and explicitly untraced effects.
- For closure triggered by the shared policy, the invariant, enforcement owner, semantic matrix location, evidence budget, and uncovered cells; otherwise the plan's recorded not-triggered disposition.
- The declared context and review budgets and whether the actual work, affected fixtures, likely repairs and verification still fit one fresh context.
- The branch/worktree choice, existing-work precautions, competing edits or allocations in active work, and stop conditions.

Check overlap with live assignments and PRs here and again at the existing pre-certification assessment. Coordinate conflicting decisions, edits or allocations with the coordinator or program owner in actual landing order. Respect holds. A shared file alone neither blocks independent work nor reserves a future schema number.

Continue without an approval pause unless the user requested one or a stop applies. During preflight, implementation and review, route a contradicted assumption, issue/plan disagreement, necessary ownership or authority change, material untraced effect, doubtful context fit or [approach stop](../_shared/REVIEW-LOOP.md#approach-stops) through the decision below. Do not silently absorb new work or change the accepted boundary.

## Scoped re-audit branch

Preserve any implementation branch. Stop product edits, RAS cycles, certification and CI. Record the trigger, dispositions, source evidence and interrupted phase. Keep `defer` and `reject` findings out of re-audit.

**Decide scope first.** A shared representation-gate stop always requires the operator. For a new representation choice, unresolved authority, changed product intent, irreversible external action, changed slice graph, adjacent scope or a different PR boundary, preserve the work and ask the user to invoke `$architecture-handoff`. Otherwise this invocation authorizes a scoped re-audit of the same child, outcome, representation contract and one-PR boundary, including a `stop-for-decision` that needs no new user choice.

**Re-audit before choosing a publication path.** Reconstruct the caller path and relevant unresolved evidence. For a failed approach follow the shared [re-audit procedure](../_shared/CONTRACT-CLOSURE.md#re-audit-a-failed-approach), including the precise-root comparison for repeated findings. Apply contract closure only to accepted roots meeting both risk triggers. Recheck representation, artifacts, ownership, authority completeness, transitional seams, preservation, blast radius, evidence and context fit, and the strongest split and merge alternatives. Weigh replacement designs with the shared [design-cost reference](../_shared/DESIGN-COST.md). If a central fix and finite evidence cannot pass within the authorized scope, keep the stop and return to the operator for a decision or re-slicing.

Compare the result with the exact accepted plan and referenced invariants. Record the route before resuming any product work.

- **Contract reaffirmed.** Cite the pinned clause and show how it already covers the entire repair and its regression evidence. The outcome, boundaries, representation, owners, authority, guarantees, seams, blockers, artifact classes, required evidence, budgets and stop conditions must all hold unchanged. Any required matrix must already cover the family. Another example within an existing class can qualify. Keep the plan and its SHA. No docs PR or plan-pointer refresh is due solely for this receipt.
- **Contract revised.** Correcting a normative assumption, changing an enforcement obligation, filling a missing required matrix cell or adding mandatory evidence requires a plan revision even if the diff is tiny. For an authorized same-child change within the gates above, update the normative plan and any affected matrix in place. Publish and merge through the repository's authorized docs path. Verify that the exact resulting commit is reachable from the current remote default branch and contains the accepted revision before updating the child's plan commit and section and any existing product PR's plan reference. Keep re-audit docs out of the implementation diff unless the accepted plan explicitly co-locates them there. If authorization, publication or verification is missing, stay stopped.

**Record and resume.** Put one concise receipt in linked audit history or the implementation PR discussion. A child issue comment suffices before a PR exists. Include the plan commit and clause, trigger and evidence, decision, affected family and central fix, planned regression or existing result, and resume point with source review and rounds used when applicable. Emit it to the user. Keep that receipt discoverable from the child or product PR and reconcile actual state or pointer changes on the child. The coordinator or standalone implementer synchronizes affected parent, tracker and OmniFocus state, blockers and pointers only. Keep exact plan SHAs out of those mirrors. Resolve any disagreement before resuming. Handle an advanced base under [the shared base-update rules](../_shared/REVIEW-LOOP.md#when-the-default-branch-advances).

- At preflight, recheck current code and emit Step 2 again. During implementation, continue Step 3 against the confirmed contract.
- During preparation, follow the [preparation pass resumption rules](../_shared/REVIEW-LOOP.md#code-review-preparation-pass).
- During RAS review or verification, retain the source review, dispositions and rounds already used. Resume the bounded review algorithm linked in Step 4 at the interrupted phase. Test accepted fixes, verify the source findings at the exact pushed head as required, and request only reviews still owed.

A repeated root across rounds can trigger a stop without expanding the current verification. To continue fixing during verification, show which accepted finding from its source review remains unresolved, including the family that finding had to cover, or identify the accepted in-scope [incremental Test Reliability](../_shared/REVIEW-LOOP.md#incremental-test-reliability) finding. If a required repair has no authorized route under the shared algorithm, keep the stop and report the decision needed. A receipt grants no extra round or verification credit.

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
