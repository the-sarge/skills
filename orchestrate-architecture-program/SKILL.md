---
name: orchestrate-architecture-program
description: Coordinates an audited architecture program through fresh implementation agents, delegated follow-up triage, and approval of in-scope follow-up plans. Use when the user wants a program or parent issue executed with minimal intervention, or wants to resume that orchestration. Single-ticket execution belongs to implement-architecture-slice or planit.
---

# Orchestrate Architecture Program

Own scheduling, delegated decisions, and reconciliation for an existing audited program. Dispatch fresh workers for individual issues and keep advancing eligible work until the authorized scope is complete or only genuine blockers remain.

## Authority and source of truth

A human request to run this workflow for an identified program delegates routine follow-up triage direction and approval of concrete, in-scope `planit` plans to the orchestrator under [FOLLOW-UPS.md](FOLLOW-UPS.md). It authorizes worker delegation and the program's established implementation, review, merge, journal, issue, and mirror workflow. Creating, reviewing, or discussing this skill does not start a program. Preserve any narrower user instruction.

GitHub issues are authoritative for program membership, dependencies, current state, decisions, follow-ups, and execution receipts. Follow their links to the accepted committed plans for substantive slice contracts; preserve those contracts in their existing authoritative location. An issue edit cannot silently replace an accepted contract or grant execution permissions. For existing attempts, follow [resume and recovery](#resume-decisions-and-completion) before treating a mismatch as a fresh dispatch decision. Resolve contradictions before starting new work on that child.

The [queue stop rules](../_shared/REVIEW-LOOP.md#queue-mode) and [closure receipt rules](../_shared/REVIEW-LOOP.md#closure-receipt) override every reporting and scheduling step below. On a lost or ambiguous admission result (`uncertain`), any exit `20` (including `indeterminate`), `merged-unverified` or `hold:`, stop the affected work, keep its evidence in private coordination records and report to the owner. Leave its issues, labels, tracker, mirrors, journal and successor dispatch untouched until those rules permit reconciliation.

OmniFocus is an optional convenience mirror. Its availability, ordering, labels, and completion state never establish GitHub readiness or completion. Apply the mirror policy below throughout delegated skills, including when those skills ordinarily require an OmniFocus step.

## 1. Resolve the program

Accept a GitHub program/parent issue or an OmniFocus task pointing to one. Resolve an OmniFocus input through `omnifocus-cli`, then operate from the linked GitHub issue. If that initial resolution is unavailable, request the GitHub link; independent discovery may continue. Discover repository identity, default branch, instruction files, issue conventions, readiness labels, and the repository facts the shared review-loop protocol names (including any declared post-merge CI health query, verified base ref, and automated-incident OmniFocus exclusion) rather than assuming a host path, branch name, CI job name, or label mapping.

Read the parent/tracker, relevant children and comments, native blocking relationships or their documented fallback, accepted plan pointers, and current implementation frontier. Inspect existing PRs, branches, worker claims, and receipts before starting work. A closed blocker counts as satisfied only when its disposition fulfills the required dependency; a closed-as-rejected issue is not evidence that its code shipped.

Locate `implement-architecture-slice`, `triage`, and `planit` in the installed skill catalog or configured skill roots. `triage` may be supplied by a separate skills package. Resolve each skill's dependencies when its route is needed; a missing route blocks only work requiring it. Read the shared review-loop and contract-closure protocols before making delegated technical approval decisions, taking repository facts as the review-loop protocol describes.

For audited children, use the [fresh dispatch check](../implement-architecture-slice/SKILL.md#fresh-dispatch-check) whenever publishing the frontier, including on initial reconciliation and after a hold lifts. Check each affected child independently. Preserve held work and release conditions separately from technical blockers.

Record a compact coordination section on the existing GitHub parent/tracker: authorized scope and human delegation source, current frontier, active issue-to-worker/branch/PR mapping using portable assignment, branch, PR number, and certified head identifiers (reconciling live PR state via `mq status` in `queue` mode without blocking admission, and keeping local worktree paths, raw runtime identities, and attachment/restoration details in private coordinator records), pending decisions, follow-up dispositions, and mirror repairs. Keep contracts and review history behind links. Update this section in place; use linked receipts for history. Do not create another tracker when one already serves this purpose.

This step is complete when each candidate has one authoritative issue, a resolved contract or triage route, known blockers, and no competing active owner.

## 2. Select and dispatch work

Use these routes, checking the issue's marker before its labels:

| Work | Route |
| --- | --- |
| Frontier child with `architecture-handoff-slice:v1` | `implement-architecture-slice`; one child and one fresh worker context |
| Surviving follow-up requiring classification or a brief | `triage`, using [FOLLOW-UPS.md](FOLLOW-UPS.md) |
| Standalone follow-up ready for an agent | `planit`, with a concrete plan returned for delegated approval before implementation |
| Parent/tracker with no accepted child contracts | Prepare the missing-contract report and recommend `architecture-handoff`; do not treat the parent as one implementation ticket |
| Work requiring a reserved human decision | Record the decision needed and continue independent work |

When several tickets need the same discovery, consider [shared exploration](WORKERS.md#shared-exploration) before or alongside dispatch. Skip it when accepted plans and existing context already suffice; independent ready work can proceed while exploration runs.

Immediately before claiming an audited child, repeat the [fresh dispatch check](../implement-architecture-slice/SKILL.md#fresh-dispatch-check). For any fresh assignment, claim only eligible, unowned work. Persist the claim and re-read the live issue and ownership before dispatch. Revalidate the same conditions with this claim as the expected owner. If eligibility changed or another worker owns it, withhold dispatch and reconcile the affected assignment. Route interrupted work through [resume and recovery](#resume-decisions-and-completion). Use a fresh context for a different issue. Supply the bounded [worker assignment](WORKERS.md), including the original human delegation and the exact skill to read.

Use subagents by default. Separate user-owned chats require an explicit human request and messaging authorization; an orchestrator message alone does not grant a worker permission to message another chat. With no delegation capability, report that limitation and offer sequential execution rather than silently substituting it.

Dispatch independent eligible slices as capacity becomes available. Keep implementation, review, certification and queue admission moving per candidate without waiting for a batch to finish. At assignment compare any Integration notes with live assignments, PRs and the source of any shared allocation. Look for overlap even in older plans without that field. Different files can compete for the same next schema number. A shared file alone creates no dependency. Coordinate only the competing decisions, edits or allocations in actual landing order. Each writer owns a feature branch and worktree under the applicable rules. Keep the initiating checkout read-only and pin revisions for readers.

Keep live readiness, assignments and blockers in the GitHub tracker. Give workers disjoint scope for any required committed progress, preferably in their own slice sections. Adjacent table rows can conflict too. For order-dependent committed predictions, agree which candidate goes first under the [slice rule](../implement-architecture-slice/SKILL.md#3-implement-one-pr). Flag recurring overlap for a single authorized plan change while honoring the current contract.

Serialize journal, tracker and shared status writes within each repository, and in direct mode serialize merge turns. In each mode recheck the live head and base under the execution skill after an advance. In `queue` mode, each eligible worker follows [Queue mode](../_shared/REVIEW-LOOP.md#queue-mode) independently as soon as ready. Queue admission needs no coordinator turn and can proceed while another PR is queued.

When the repository declares a post-merge CI health query, apply [post-merge CI health](../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in) before granting a direct-mode merge turn, while queue-mode workers apply it directly through `mq enqueue`. On `red` or `unknown`, escalate the health output and linked incident to the human for fix or revert direction; in-flight workers may finish implementation and draft review, and dependency-independent new dispatches unaffected by the failure may start from a discovered verified base ref (from repository declaration or documented health query output, passing both ref and resolved revision when available and never inventing a fallback), then reconcile onto the recovered default branch before review and merge under the repository's existing preparation and mode-specific certification rules rather than freezing unrelated work unconditionally.

Use existing runtime capacity and accepted slice/review budgets. Preserve the configured RAS panel. Do not create new time, token, retry, or review budgets merely to orchestrate. Distinguish normal host activity from a failed worker using progress evidence; overall CPU usage alone is insufficient.

## 3. Supervise and reconcile

Stay active while owned workers run. Use the harness's result/wait controls and resume workers with precise remaining work. When only hosted checks or queue observation remain, use the applicable authorized CI watcher policy with at most one active watcher per PR head per [Queue mode](../_shared/REVIEW-LOOP.md#queue-mode); workers and coordinator must never duplicate watchers. Diagnose failures under the execution skill before reruns or retries.

Workers own their slice through review, validation, merge, journal and child issue closure. The coordinator owns shared parent/tracker updates, successor readiness and scheduling. Re-read live evidence before writing, preserve concurrent updates and reconcile only affected successors. Apply the [fresh dispatch check](../implement-architecture-slice/SKILL.md#fresh-dispatch-check) before each promotion. If two slices unblock the same child, verify both closures whichever lands first.

At the worker’s existing pre-certification assessment, check for new or changed conflicts against the live base, allocator and other active work. If two candidates still need the same allocation, agree which integrates first. Hold only the conflicting integration. A priority change, pause or withdrawal request cannot release it while the earlier worker or an outstanding operation could still submit or land. Follow [recovery](#resume-decisions-and-completion) for active, admitted or uncertain submissions. Reverse the order only after confirming the earlier worker has stopped or accepted the hold and no prior operation can still submit or land. After a verified landing, recheck the live allocation and apply the existing base-update and validation rules before releasing the conflict. Keep independent preparation moving. Do not reserve future numbers or introduce a queue admission turn.

For parked work, record the owner, last completed step, submission history, hold and release condition, and link any current re-audit receipt. Revisit it when a blocker clears, a hold lifts or the program resumes. Follow [recovery](#resume-decisions-and-completion) first, then recheck authorization, ownership, head/base, eligibility and remaining holds. A released hold clears only that hold.

Verify each [completion receipt](WORKERS.md#completion-receipt) against GitHub and the relevant repository. Distinguish code merged, journal pending, tracker pending, and fully reconciled. Verify journal closure as the [`dev-journal`](../dev-journal/SKILL.md) skill defines it, and keep a journal-pending account's report in the coordination record. Complete remaining closure work without repeating an already merged implementation. Only then advance successors whose actual dependencies are satisfied; optional mirror repair is handled separately below.

After verified closure, perform [worktree cleanup](WORKERS.md#worktree-cleanup) for released worker worktrees and record what was removed, archived, or retained. Preserve work needed for recovery or remaining consumers.

Revalidate deferred findings against the merged head before filing or scheduling follow-ups. Read [FOLLOW-UPS.md](FOLLOW-UPS.md) for triage, delegated approval, scheduling, and recursive follow-up handling. New findings do not automatically enlarge the program or block its successors.

After each meaningful transition, update the GitHub coordination section and enabled mirrors. Report merged outcomes, material changes to the frontier, and decisions needed. Keep routine waiting quiet and include visible issue/PR numbers in every reference.

## OmniFocus mirror policy

Enable mirroring when the user requests it, supplies an OmniFocus program task, or the program already has an established mirror. With no established destination, keep GitHub work moving and request one only if mirroring is wanted. An explicitly disabled mirror stays disabled.

Use `omnifocus-cli`, read before writing, and match tasks by their GitHub issue links and recorded IDs. Preserve unrelated user notes and task state. Mirror each issue change: current state, blocker warnings, issue/parent/plan pointers, and completion after verified closure. Respect any repository-declared OmniFocus exclusion scoped narrowly to automatically managed CI incident issues; ordinary follow-up issues created from those incidents retain normal mirroring. Contracts, approvals, and readiness remain in GitHub and its accepted plan references.

On unavailable OmniFocus or a failed/partial update, record the affected issue, task ID if known, and pending operation in the GitHub coordination section. Read actual state before retrying after recovery. A mirror failure neither undoes GitHub progress nor prevents independent dispatch or engineering completion. Report outstanding mirror repairs explicitly; never describe failed synchronization as complete. This policy is the orchestration-specific exception to downstream skills' unconditional OmniFocus closure steps.

## Resume, decisions, and completion

Observe possible prior submissions first under the queue recovery rule below, even if the plan or eligibility changed. Preserve the single watcher and the shared stops. Reconstruct the last completed step from GitHub and the worker's evidence, checking ownership, observed branch or PR head and base, journal and mirrors. Use only evidence available at that step. A draft may lack certification and a worker may have paused before opening a PR.

For an interrupted audited child, prefer the original worker. A replacement may resume that same attempt under [slice intake](../implement-architecture-slice/SKILL.md#1-resolve-the-slice-contract) only after confirming the prior worker has stopped and the replacement has exclusive authority. Supply the recorded execution and [scoped re-audit receipt](../implement-architecture-slice/SKILL.md#scoped-re-audit-branch) when applicable. A reaffirmation keeps its pin. For a documented pending revision, let the worker verify publication and finish only missing authorized updates before product work continues. Preserve the interrupted phase and review rounds. Keep unrelated drift, conflicting evidence or uncertain authority stopped.

- **Before first submission**, including after a coordinator-only restart, let the original worker or authorized audited-slice replacement continue at the first unfinished step after the parked-work checks if it independently confirms no submission was attempted. A retained, definitive trusted-base health refusal before GitHub submission proves that only for that invocation. Rule out earlier attempts. Neither exit `15` alone nor `open-unqueued` proves this. Complete all remaining review and certification.
- **Queue recovery** follows [Queue mode](../_shared/REVIEW-LOOP.md#queue-mode) for interrupted operations and explicit replacements. Reconcile any outstanding admitted head with `mq status <pr> --head <certified-sha>` even after rollback to direct mode. Preserve an active watcher. Once the prior worker is confirmed terminated, a replacement may run `mq wait <pr> --head <certified-sha>` only on unambiguous `queued` or `merged` at that head. For `open-unqueued` in recovery, removal, withdrawal or unclear submission history, never auto-resubmit. Report the live state to the owner. Use live mode for new integration decisions.

Resume a journal-pending account under the [`dev-journal`](../dev-journal/SKILL.md) skill's pending rules: the same operation, never a second account. Treat recorded worker IDs as hints until checked. Reuse completed work and accepted approvals only if their exact scope and plan revision still match; an interrupted worker does not by itself justify redispatch. Never start a second watcher for an active PR head.

Escalate only affected work when product intent, representation/authority, adjacent slice scope, an accepted PR boundary, release/publication authority, external evidence, or an explicit owner-only decision is unresolved. Preserve useful branches and receipts. Same-child scoped re-audits remain with `implement-architecture-slice` when that skill authorizes them; a true architecture-handoff stop stays a human decision. Routine triage and in-scope follow-up plan approval follow the delegated path.

When authorized work is exhausted, reconcile the parent with fulfilled acceptance criteria and every child's disposition. Required external qualification or a conditional outcome awaiting evidence remains pending. When the repository declares a post-merge CI health query, keep merged status separate from post-merge verification and claim full post-merge verification complete only when the query returns `green` with evidence covering the program's final merged commit (recording the covered revision in the completion receipt); report `pending` as awaiting validation of that commit, `red` as failed, and `unknown` as indeterminate, including the health output, linked incident if present, and recovery direction. Authorized in-scope follow-ups must be completed or explicitly dispositioned; unrelated improvements do not make the program endless. Reconcile every recorded worker worktree under the cleanup procedure, including on a blocked stop. Report engineering completion separately from retained worktrees, pending cleanup, and remaining mirror repair.

If only blocked work remains, persist exact resume conditions and report the smallest concrete decision or external event needed, with a recommendation. Do not mark incomplete work complete, claim an active watcher after the session ends, or imply automatic restart recovery. No scheduled automation is needed to watch this program.
