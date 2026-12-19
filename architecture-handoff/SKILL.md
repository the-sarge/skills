---
name: architecture-handoff
description: 'Package grilled architecture-review candidates as dispatchable programs: self-contained implementation-plan docs, evidence-gated context-sized tracer-bullet slices with blocking edges, parent/child GitHub issues, and a mirrored OmniFocus task tree. Use ONLY when the user explicitly invokes /architecture-handoff; do not trigger from natural-language phrases like "hand off" or from post-review context.'
---

# Architecture Handoff

Package a grilled architecture review so implementing agents never re-derive the design or decompose a multi-PR track themselves. Plan docs are the normative source of truth; each audited slice maps one-to-one to a child issue, intended PR, and pointer-based OmniFocus task. Anything that lives only in conversation or a temporary report is a failure.

**Input**: an OmniFocus parent task link (`omnifocus:///task/...`). Ask if not given.

**Precondition**: candidates have been grilled. If any have not, self-grill first: walk each design tree, explore the codebase, answer every technical question, and make the best evidence-backed decisions. Ask the user only when product intent, authority for an irreversible action, or mutually exclusive outcomes cannot be discovered from the code and accepted design. Never start implementation or launch an implementation agent at any step of this skill — including Step 6. This skill's output is a package and a report; dispatch is the operator's decision.

**Order matters**: draft current design docs, terminating evidence plans, and slice graph → agent audits slice decisions → finalize docs → publish and merge docs → resolve the exact default-branch plan commit → issues → OmniFocus → report. Issues must reference docs already merged to the default branch. Do not publish or commit a dispatch plan before the slice audit passes, and do not synchronize dispatch pointers or report a slice ready while its accepted contract exists only on an unmerged branch.

**Scoped runs**: when the user names revised or additional tracks, update only those tracks plus the existing program overview, tracking issue, and OmniFocus parent. Do not recreate the program.

**Existing work is not a baseline by default**: when a track has an open PR, implementation branch, failed review, or partial merge, fetch the issue and PR bodies/comments, inspect the diff and the history relevant to unresolved roots, and evaluate that work against the same slice gates. For repeated or approach-level findings, read and apply the shared [contract-closure reference](../_shared/CONTRACT-CLOSURE.md) to the precise invariant-and-owner root; do not extend the latest checklist. Before treating findings as one repeated root, record the required side-by-side comparison of their exact invariant, concrete central enforcement seam, semantic classes, and why the earlier accepted family had to cover the later case. A shared module, table, helper, lifecycle, or broad authority topic is not enough. Never grandfather unmerged work as an "established baseline." If it violates a gate, choose and document rework, split, replacement, or closure; do not let later slices depend on it.

## Step 1 — Capture the grilled design

Draft one implementation-plan doc per track in `docs/adr/` using [TEMPLATES.md](TEMPLATES.md). Each plan must contain:

- Grilled decisions with reasoning and verified facts anchored to `file:line`. When an uncertain behavior could change the design or a dependency, [test the assumption](../_shared/DESIGN-COST.md#experiment-before-debating).
- Reversed/rejected directions explicitly marked "do not do this," each with its reason and a revisit trigger or `none: rejected on merit`, per the shared [design-cost reference](../_shared/DESIGN-COST.md).
- Non-goals and settled ADRs/guardrails not to re-litigate.
- Track dependencies, behavioral-preservation gates, approach-level stop conditions, artifact classifications, representation contracts, evidence budgets, and any contract-closure matrix required by the risk triggers below.
- The slice graph from Step 2; do not finalize or commit it before the agent audit passes.
- The disposition of existing work: retain, re-slice, replace, or close, with evidence.
- A context budget for each slice: the exact current slice contract, referenced invariants, relevant unresolved history, settled evidence required for briefing or repeated-root comparison, and bounded governing diff an implementer must receive.

Keep each plan normative and current: outcome, boundaries, invariants, acceptance evidence, blockers, and stop conditions only. Put review chronology, run IDs, historical candidate SHAs, verification receipts, and superseded findings in linked audit artifacts or PR discussion. Also draft or update the pointer-based program-overview doc. Before resolving new domain terms or recording ADRs, load and apply the installed `domain-modeling` skill; its glossary and ADR criteria govern those records, while this workflow retains its slice audit and publication order. When an ownership or interface decision remains unresolved, load `codebase-design` as a design reference alongside the shared design-cost policy. Keep settled decisions closed unless the existing gates establish a reason to revisit them.

Every plan's Operating Discipline section states that the shared [review-loop](../_shared/REVIEW-LOOP.md) and [contract-closure](../_shared/CONTRACT-CLOSURE.md) protocols govern, and names any `Review-loop exception:` entries in the repository's `AGENTS.md`. Repository documents hold facts, never loop rules. Verify, by reference to the shared protocols or in the plan, that the plan covers representation and artifact gates, finite evidence and review budgets, semantic-family closure, review-and-verification-aware approach stops, exact-head local certification, the review loop's merge path for the repository's mode, journal, pointer-based tracking, and diagnosis before reruns.

## Step 2 — Design and audit tracer-bullet slices

Decompose each track before publishing it. A slice is one intended PR and one fresh implementation-agent context. Prefer prefactoring that makes the vertical change easy, then the vertical change.

Audit existing or in-progress slices first, including unresolved findings and regressions. When design decisions change the work, re-cut the affected boundaries and edges on the evidence. Treat the old slice count as incidental. Give each original accepted scenario one explicit destination in the graph. Name the slice responsible for demonstrating it, including any cross-slice comparison, or cite the landed result that already satisfies it. Other slices may supply supporting checks.

**Trace before sizing.** Which real caller can demonstrate the behavior by the end of this slice? Follow one request through access checks, adapters and state to the decision owner and back to the observable result. Anchor existing links at `file:line`. Identify missing reads, writes, fields or recovery paths and the slice that supplies each. Check materially different roles and supported platforms where the path diverges. For changing registries or allocations, verify the authoritative source and distinguish the required capabilities and limits from incidental counts or next available numbers.

**Cross-layer durability bugs.** Consider preservation, durable representation, recovery behavior and reporting separately. [Plan an independent slice](../durability-bugs/SKILL.md#plan-independent-prs) for each that needs a fix. If a slice combines them, use the split comparison below to show which guarantee would break if they shipped separately.

Every slice must satisfy all of these rules:

- **Vertical and complete** — Deliver one narrow behavior through its real interfaces and tests. Keep each mutation with its required terminal result, reversal or recovery, including lost replies and restart where promised. Do not ship an unused schema or model ahead of its operations.
- **Independently green** — If the next slice never ships, what still works and how can the caller demonstrate it? For a behavior-preserving prefactor, show the existing caller still works and which decision or risk the change isolates.
- **Context-sized** — Starting with the bounded reading in Step 1, account for missing implementation, affected consumers and fixtures, distinct failure modes, tests, likely review repairs and verification in one fresh context. Challenge that estimate with a comparable landed slice when available. Compare elapsed time, compactions before opening the PR, revisions due to missing contract facts, repeated verification and integration conflicts. Record holds separately. Use available observations to refine later cuts without imposing thresholds. Otherwise justify fit from the traced work. Split again if doubtful.
- **Explicitly ordered** — For each blocker, name the behavior or invariant that fails without it. Shared files, registries, migrations, views and API versions alone justify coordination, never a dependency. Identify competing edits or allocations separately so independent work can proceed and allocations follow actual landing order. A slice with no remaining dependencies still needs the live eligibility check in Step 4.
- **TDD-shaped**: name the test seams with what each catches and misses, and the failing or characterization tests written first, including restart, failure, or concurrency tests where the behavior crosses those seams, and keep their count inside the declared evidence budget.
- **Smallest blast radius**: trace effects beyond the immediate goal across shared/global state, concurrency and ordering, public interfaces and schemas, failure modes, performance, security, and dependencies. Flag every effect not fully traced. Weigh alternatives with the shared design-cost reference: obligations before contract changes before footprint.

Apply these architecture-specific gates:

- **Single-owner invariant**: after the slice, each durable fact and lifecycle transition has one mutation owner. A compatibility adapter may translate, but it must not become a second state machine. Decisions stay in the module that owns the state they change, and in its execution context when that state is confined to one; signals between execution contexts carry facts, not policy.
- **Authority-complete invariant**: do not make a persisted fact authoritative unless the same slice covers its constructors, validation, restart round trip, and every destructive or security-sensitive consumer that relies on it.
- **Transitional-seam budget**: list every duplicate representation, generic mutation path, temporary adapter, or double-open lifetime left after the slice. Explain why the intermediate state is coherent and identify the exact blocking slice that removes it. A slice may not widen a transitional seam.
- **Artifact classification**: apply the shared classification and blocking policy, then record each artifact and any approved maintained-aid exception in the plan.
- **Behavior-preservation evidence**: distinguish unchanged behavior from intended architectural change and name the gate that detects each relevant regression. Keep mutations and harness obligations within the shared evidence and non-recursion budgets.

Apply the shared [contract-closure policy](../_shared/CONTRACT-CLOSURE.md) without restating or strengthening its triggers, representation gate, semantic-family rules, or evidence budgets. Record its required contract fields and any triggered semantic matrix using the plan template.

Apply the shared representation gate to every universal acceptance criterion. A plan routed to `stop-for-decision` is not dispatchable.

Record any approved exception to the shared mutation or operational evidence budgets with its contract basis.

Treat a genuinely wide mechanical refactor as expand–migrate–contract instead of forcing it into a tracer bullet. The expand step must be behaviorally inert and must not grant authority to the new form. Migrate in independently green batches sized by blast radius. Block contract/deletion on every migration batch. Use an integration branch only when no batch can remain green alone, and make the final integrate-and-verify slice explicit.

If a slice cannot satisfy these rules without moving a non-goal, leaving two mutation owners, or depending on untraced future behavior, stop and return to grilling. That is an approach-level failure, not permission to make the slice larger.

Before committing docs, write the proposed slice graph and audit each numbered slice with:

- Title.
- Blocked by.
- Caller, traced path, missing links and standalone demonstration.
- Single owner after merge.
- Temporary seams introduced or retained, and their removal slice.
- Blast radius and untraced effects.
- Artifact classes and any explicitly approved maintained verification aid.
- Representation domain, owner, guarantee level, and terminating evidence budget.
- Evidence that the full implementation and review cycle fits one fresh context.
- Existing-work disposition when applicable: retain, rework, split, replace, or close.
- The strongest independently green split and strongest adjacent merge. Compare the decisions and failure modes each isolates against the added preparation, review, certification and integration work. If the split is unsafe, name the exact atomic transition or obligation it would strand.
- For a contained design, the owner's design and its comparison or rejection record, per the shared design-cost reference.
- Evidence for each blocking edge and any separate integration concerns.

Judge the graph yourself. Prefer the smaller independently green slice. Split when context fit, ownership, authority completeness, or blast-radius tracing is doubtful. Merge only when neither candidate delivers a coherent behavior alone and the combined work still fits one fresh context. Record rejected alternatives briefly with reasons and a revisit trigger or `none: rejected on merit`.

Do not ask the user to judge technical granularity, ownership seams, or dependency edges. Escalate only when the audit exposes an unresolved product choice, requires authority for an irreversible external action, or proves an accepted architectural decision cannot work. Otherwise make the best decision and proceed.

### Legacy-program rebaseline

When a scoped run updates a program created under older proof-oriented rules, execute the [shared legacy-program rebaseline](../_shared/CONTRACT-CLOSURE.md#keep-contracts-and-tracking-bounded) before designing new slices. Applying it to that program requires the user's scoped handoff request; do not silently rebaseline unrelated tracks.

## Step 3 — Finalize, publish, and merge repo docs

Finalize one current plan per track plus the program overview using [TEMPLATES.md](TEMPLATES.md). Keep the overview stable. Record track identities, plan pointers, cross-track blocking edges, parallel-safe scopes, sizes, outcomes closed with no code and binding rules. Keep the live frontier, assignments and progress counts on the GitHub tracker in Step 4. Keep substantive contracts in the plans and audit history behind links.

Check whether two independent slices could land in either order without rewriting the same status text. Where committed completion is required, put each marker in the owning slice section, away from adjacent status rows. Avoid shared completion lists and rolling summaries. Preserve existing obligations until an authorized plan change replaces them.

Audit the docs, then commit and push them on a dedicated branch. Publish and merge that branch through the repository's authorized docs path before creating or updating issues and task-manager mirrors. Use the repository's validation facts and authorized route. The shared [review loop](../_shared/REVIEW-LOOP.md) and [merge path](../_shared/MERGE-PATH.md#merge-path) govern review, certification, hosted checks and merge subject to applicable merged exceptions. Before updating dependent issues, readiness or OmniFocus, verify the [closure receipt](../_shared/MERGE-PATH.md#closure-receipt) and the authoritative content below. An open branch, green checks alone or an unverified merge cannot establish publication.

After the merge, fetch the default branch and identify the exact 40-character commit whose tree contains the accepted plan. Verify that the commit is reachable from the current remote default branch and that the plan and program-index contents there match the audited contract. For a squash merge, record the resulting default-branch squash commit rather than the unreachable source-branch commit. For a merge or rebase strategy, still verify reachability instead of assuming it. This verified default-branch commit is the plan commit used by child issues and dispatch reporting.

Use `pending` for issue-link fields that cannot exist before publication; do not create another authoritative plan commit solely to backfill those links because the issues and program tracker own the live mapping. If the docs cannot be merged or the accepted contract cannot be verified on the default branch, stop before synchronizing issue pointers, readiness labels, or OmniFocus state and report that the handoff is not dispatchable.

## Step 4 — Publish GitHub issues

Create one thin **parent track issue** per track. It points to the plan doc as source of truth and records stable identity, current state, track-level dependencies, the program index, and child pointers. Do not copy the contract or audit history into it, and do not dispatch the parent issue for implementation.

Create or update exactly one **child issue per audited slice** using [TEMPLATES.md](TEMPLATES.md). Re-auditing existing work updates its existing child unless the audited disposition explicitly replaces or splits that contract:

- Start with the stable `<!-- architecture-handoff-slice:v1 -->` marker, name `$implement-architecture-slice` as the dispatch skill, and record the exact 40-character default-branch commit from Step 3 containing the accepted plan. Never record an unmerged source-branch commit.
- Link the parent track issue and source plan.
- Record stable slice identity and current state; keep the end-to-end delivery, acceptance criteria, representation contract, artifact classification, evidence budget, and stop conditions in the exact plan slice.
- Record blocking child issues using native relationships when available, otherwise explicit links.
- Check live closure evidence, assignments and applicable holds. Only open, unclaimed children with satisfied dependencies, permission to start and a verified Step 3 plan reference belong on the dispatchable frontier. Reconcile agent-ready labels accordingly, respecting frozen records. Keep active and held work separate on the tracker with owners, release conditions and any expressly permitted preparation. A hold limits only the actions it covers and adds no dependency edge.

Then create or update one tracking issue for the program. It contains stable parent identities, blocked markers, the current frontier, active assignments and a program-index pointer. Link it from each in-scope parent issue and verify the child → parent → tracker path without changing the accepted plan commit. Child contracts and audit narratives remain in the plan and linked history.

## Step 5 — Mirror OmniFocus

Use the omnifocus-cli skill under the user's parent task:

- Create one task per track and one subtask per child slice/intended PR. Include the child issue URL in each slice task.
- Use `set-group-type --sequential` only for a genuinely linear track. Preserve parallel-safe work; do not invent ordering that is absent from the slice graph.
- Prefix blocked slice titles with `BLOCKED by ...`; notes contain stable identity, current state, blockers, child and parent issue pointers, the dispatch skill, and the normative plan pointer. Do not copy the contract, audit narrative, or exact plan SHA into task-manager mirrors.
- Track notes contain the parent issue and plan pointers, current state, dependency warnings, and slice count.
- Mirror the dispatchable frontier separately from active work and holds. Include the program index, tracker and per-slice sequence of review, merge, dev-journal completion account and task completion.

## Step 6 — Report; do not dispatch

This run's terminal action is the report below. Do not launch `$implement-architecture-slice` or any implementation agent for any child, including a verified frontier child. Every sentence in this step that mentions dispatching is text you deliver to the operator, not an action you take.

Immediately before reporting, determine provisional eligibility from live dependencies, assignments and holds. Before publishing any readiness changes, fetch the remote default branch again. For each candidate confirm its recorded plan commit is reachable from that branch and contains the exact accepted slice, still current at the tip. Exclude any unverified child and report the discrepancy. Use the same verified frontier for agent-ready labels, tracker, OmniFocus and the report. Preserve frozen records and flag any mismatch.

Deliver: the merged default-branch plan commit, docs PR and merge receipt, tracking issue, all parent/child issue links, OmniFocus mapping, current frontier, parallel-safe work, and these standing instructions for the operator to use when they choose to dispatch:

> At assignment, recheck live dependencies, holds and ownership. Dispatch only an eligible, unclaimed frontier child to a fresh agent with `$implement-architecture-slice`. Coordinate competing edits and allocations at assignment. That skill checks the caller path and context fit before implementation. A scoped re-audit records a receipt when the accepted contract still covers the repair and publishes any authorized contract revision before resuming. Stop for a decision or request `$architecture-handoff` for changes to representation, topology, adjacent scope, product intent, irreversible authority or the one-PR boundary. Clear context between child issues.

## Final audit

Before finishing, verify:

- Every grilled decision appears in a plan merged to the current remote default branch.
- Each original scenario has one named acceptance destination or evidenced landed result.
- Every audited slice maps exactly once to a plan contract, child issue, intended PR, and OmniFocus task.
- Every child issue carries the stable marker, dispatch skill, and exact default-branch plan commit required by `$implement-architecture-slice`; that commit is reachable from the current remote default branch and contains the accepted slice contract.
- Every material artifact is classified, and no verification aid blocks shipped behavior without explicit maintained-deliverable approval, payoff, domain, owner, and retirement policy.
- Every universal criterion declares its supported domain, representation owner, guarantee level, and finite terminating evidence.
- Every triggered contract-closure matrix maps its precise invariant, representation and enforcement owners, behaviorally distinct semantic classes, dispositions, and budgeted evidence into the committed plan.
- Every repeated-root conclusion includes the shared side-by-side precise-root comparison; no conclusion relies only on a common module, table, helper, lifecycle, or broad architectural topic.
- Every unmerged existing slice was re-evaluated against the current gates; none was silently treated as an established dependency.
- Every durable fact and transition has one named mutation owner after each slice.
- Every newly authoritative persisted fact has constructor, validation, restart, and destructive-consumer coverage in the same slice.
- Every transitional seam has a coherent intermediate contract and a blocking removal slice.
- Every dispatchable slice traces a real caller through its owner, demonstrates a coherent intermediate state and accounts for likely repairs and verification in its context budget. Audit history stays behind links.
- All blocking edges are genuine, all frontier labels are correct, and no blocked, start-held or assigned work is presented as ready for new dispatch.
- Parent issues, program trackers, and OmniFocus notes contain current state and pointers rather than mirrored substantive contracts, and exact code-head certification is not conflated with administrative plan or mirror state.
- No untraced blast-radius effect is silently accepted.
- Every rejected alternative records its reason and a revisit trigger or `none: rejected on merit`, and every contained design records the owner's design and its outcome.
- This run launched no implementation or dispatch agent; the frontier is reported as dispatchable, not dispatched.

If any check fails, return to the slice-design gate before publishing or dispatching work.
