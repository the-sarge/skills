# Templates

Use these shapes after the slice graph passes the agent's evidence audit. Keep plan docs evidence-rich; keep issues concise and link back to the plan.

## Implementation-plan doc skeleton

```markdown
# {Track Name} Implementation Plan

**Date:** {YYYY-MM-DD}
**Plan decision:** Accepted
**Track:** {n} of {N} in the {date} architecture deepening program
**Depends on:** {track/slice, or "none"}
**Related:** {settled ADRs and plans}
**Normative scope:** Current outcome, boundaries, invariants, acceptance evidence, blockers, and stop conditions
**Audit history:** {Links to review chronology, receipts, and superseded findings, or "none"}

## Goal

{What module becomes deeper, where its interface seam lives, and what leverage/locality results.}

## Current Shape (verified {date})

{Verified current facts with file:line anchors. Link historical corrections through the Audit history field instead of appending chronology here.}

## Decision

{Grilled interface, ownership, invariants, ordering, failure modes, and reasoning.}

**Rejected alternative (do not do this):** {Likely wrong turn and why.} **Revisit if:** {Observable event that reopens it, or `none: rejected on merit`.}

**Owner's design:** {When the decision is a contained design: the owner's design, whether it was adopted, and if not, the obligations the chosen design adds relative to it, per the shared design-cost reference. Otherwise "n/a".}

**Non-goals:** {Explicit exclusions.}

## Slice Graph

| Slice | Existing-work disposition | Delivers | Blocked by | Removes temporary seam |
|---|---|---|---|---|
| 1 | {new/retain/rework/split/replace/close} | {end-to-end behavior} | None | {seam or n/a} |

{Map each original scenario once to its accepting slice or evidence of a landed result. Identify who demonstrates cross-slice behavior even when several slices contribute checks.}

## Implementation Slices

### Slice 1 — {Title}

**What it delivers:** {Smallest real caller and observable result if no successor lands. Include the required terminal outcome and recovery for a mutation.}

**Caller path:** {Trace to the decision owner and back. Cite Current Shape or file:line for existing links and name the supplying slice for gaps. Include material access or platform differences. Identify the source of changing allocations and the actual constraint.}

**Existing-work disposition:** {For open PRs/branches: retain, rework, split, replace, or close, with unresolved-review and diff evidence. Otherwise "new slice."}

**Blocked by:** {Slice and what fails without it, or none.}

**Integration:** {Competing edits or allocations to coordinate independently of blockers, if any.}

{Only when committed completion is required, locate this slice's own marker here. Keep live readiness and assignments on the tracking issue.}

**Single owner after merge:** {Owner for every durable fact/transition touched.}

**Authority completeness:** {Constructors, validation, restart round trip, and destructive/security-sensitive consumers covered for newly authoritative facts.}

**Transitional-seam budget:** {Duplicate representations, generic mutations, adapters, or double opens retained; why coherent; exact removal slice. State "none" when none.}

**Blast radius:** {Obligations added and removed, per the shared design-cost reference; shared state, concurrency/ordering, interfaces/schema, failures, performance, security, dependencies. Explicitly flag untraced effects.}

**Artifact classification:** {Classify each material artifact as shipped behavior, required safety enforcement, verification aid, or process/traceability metadata. For any verification aid approved as a blocking maintained deliverable, state payoff, supported domain, owner, and retirement policy.}

**Representation contract:** {Supported input domain; authoritative parser/validator or enforced canonical subset; representation owner; universal/canonical-subset/example-level guarantee.}

**Contract closure:** {If material consequence and multiple independently reachable paths/states both trigger closure: invariant, enforcement owner, behaviorally distinct semantic equivalence classes, dispositions, and terminating evidence. Otherwise "not triggered" with evidence.}

**Evidence budget:** {Representative positive and materially distinct negative cases, justified guard mutations and operational evidence, explicit terminating rule and approved exceptions. Reference the shared review budget.}

**TDD and preservation evidence:** {First failing example at the owner or characterization test, caller demonstration, what each seam catches and misses, and focused checks protecting preserved behavior.}

**Dispatch context budget:** {Current slice, referenced invariants, linked unresolved history, settled evidence needed for briefing or repeated-root comparison and bounded governing diff if needed. Justify fit through implementation, tests, likely repair and verification from the traced work and a comparable landed slice if available. Explain what affected the estimate, separating holds from implementation and review work.}

**Slice decision audit:** {Strongest viable split and adjacent merge. Weigh isolated failure modes against extra review and integration cycles. Name any obligation a cut strands. Record reasons and revisit triggers for rejected options and the owner's design outcome for a contained design.}

**Stop conditions:** {Facts that would invalidate the approach or context fit. Distinguish scoped re-audit from decisions reserved to the operator under `$implement-architecture-slice`.}

## Acceptance Criteria

- [ ] {Checkable behavioral outcome.}
- [ ] {Negative criterion showing an old seam or authority is absent where promised.}

For every criterion containing a universal quantifier, record its supported domain, representation owner, guarantee level, and finite terminating evidence.

## Validation Gates

{Link the repository's current validation instructions where available. Specify the slice's required scenarios, checks, platforms and timing within its evidence budget. Leave routine commands and merge rules at their source.}

## Operating Discipline

Follow the shared review-loop and contract-closure protocols supplied by `$implement-architecture-slice` for every slice/PR. {Repository `Review-loop exception:` entries from `AGENTS.md`, or none.} Weigh any replacement design in a scoped re-audit with the shared design-cost reference. {Track-specific approach stop conditions and vocabulary reminders.}
```

## Program-overview doc skeleton

```markdown
# Architecture Deepening Program — {date}

**Plan decision:** Accepted

## What this is

{Stable program identity and why plan docs are the normative source of truth. Audit history stays behind links.}

## Outcomes that require no implementation

{Rejected candidates, adopted guardrails, and settled ADRs.}

## Tracks and dependencies

| # | Track | Plan | Blocked by | Slices |
|---|---|---|---|---|
| 1 | {name} | {plan link} | None | {count} |

{Cross-track slice edges and parallel-safe scopes. Point to the GitHub tracking issue for live progress and assignments.}

## Rules that bind every track

{Behavior preservation; single-owner and authority-complete invariants; transitional-seam budget; review loop; settled ADRs; vocabulary; post-merge ritual.}
```

## Parent track issue body

```markdown
Implement only through the audited child slices in **`docs/adr/{date}-{track}-plan.md`**. The plan is the source of truth and contains the current grilled design. Do not dispatch this parent issue as one implementation task. If a plan assumption proves wrong, use the child skill's scoped re-audit only while the accepted representation, outcome, and one-PR boundary remain intact; otherwise stop for a decision or rebaseline.

**Summary:** {Track outcome.}

- Depends on: {parent/child issues or none}
- Size: {n} audited child slices/PRs
- Status: {current state}
- Process: shared review-loop protocol for every child PR
- Program index: `docs/adr/{date}-architecture-deepening-program.md`
- Program tracker: {tracking issue link, populated in Step 4}
- Normative plan: `docs/adr/{date}-{track}-plan.md`

## Audited slices

- [ ] #{child} — {slice title} — blocked by {children or none}
```

## Child slice issue body

```markdown
<!-- architecture-handoff-slice:v1 -->

**Dispatch:** `$implement-architecture-slice`
**Plan commit:** `{exact 40-character default-branch commit SHA containing the accepted plan}`

## Parent and source of truth

- Parent: #{track issue}
- Plan: `docs/adr/{date}-{track}-plan.md` — {slice heading}
- Status: {ready/blocked/held/in progress/done, with any hold scope and release condition}

The exact plan slice is the normative contract for outcome, acceptance criteria, ownership, representation, artifact classes, evidence and context budgets, preservation obligations, and stop conditions. Do not mirror those fields here.

{If resuming work, link the current audit evidence and name any unresolved decision and resume point. Keep superseded chronology behind that link.}

## Blocked by

- {Child issue links, or "None — check live holds and assignment"}

Current blocker/frontier state is administrative metadata, not exact code-head certification.
```

## Tracking issue body

```markdown
Program index: **`docs/adr/{date}-architecture-deepening-program.md`**.

## Current frontier

- [ ] #{child} — {eligible unclaimed slice}

## Active and held work

- #{child} — {assignment, branch, PR and head when known, last step, admission state, any blocker, hold scope, allowed preparation and release condition. Leave frozen entries untouched under the shared closure rules.}

## Tracks

- [ ] #{parent} — {track} ({slice count} slices; {status/blocker})

Already closed with no code: {stable identity and plan pointers}.

Binding rules: see the normative program index and track plans. This tracker contains current state and pointers only.
```

## OmniFocus note shapes

Track task note:

```text
GitHub parent: {URL}
Plan: docs/adr/{date}-{track}-plan.md
Status: {current state}
Dependencies: {warning or "Independent."}
Slices: {n}
```

Slice task note:

```text
GitHub child: {URL}
Parent: {URL}
Dispatch: $implement-architecture-slice
Plan: docs/adr/{date}-{track}-plan.md#{slice-anchor}
Status: {ready/blocked/held/in progress/done, with any hold scope and release condition}
Blocked by: {issues or none}
Per slice: review loop, merge, dev-journal completion account, complete this task.
```

Program-parent note:

```text
Program index: docs/adr/{date}-architecture-deepening-program.md
Tracking issue: {URL}
Current frontier: {eligible unclaimed child issues}
Active and held work: {tracker pointer, hold scope and release condition if applicable}
Recheck live eligibility and ownership before dispatching an unclaimed frontier child with $implement-architecture-slice.
```
