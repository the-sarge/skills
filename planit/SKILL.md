---
name: planit
description: Produce an implementation plan for standalone or unplanned work and drive it to merge through a controlled, agent-in-the-loop review cycle. Use when the user asks to plan a feature or change that has not already been packaged as an architecture-handoff child slice. Route marked architecture-handoff child issues and their mirrored OmniFocus tasks to implement-architecture-slice.
---

# planit

Produce an implementation plan, get approval from the user or an explicitly authorized program orchestrator, then drive it to merge one PR at a time through a review loop where **you** do the fixing and judging and RAS is used **only** to review and verify.

The user is the default approval owner. For an in-scope follow-up explicitly dispatched by `orchestrate-architecture-program`, read its [delegated-decision policy](../orchestrate-architecture-program/FOLLOW-UPS.md). Carry the originating human delegation, return the concrete plan to that orchestrator, and wait for its recorded approval of the exact plan revision before implementation. An issue label, worker assertion, or generic request to act autonomously is not this delegation. The orchestration skill's optional-mirror policy also governs OmniFocus closure for that run. Standalone use and the human approval requirement at an approach stop remain unchanged.

Before planning, inspect any supplied issue. When given an OmniFocus task, use `omnifocus-cli` to resolve and inspect its linked issue. When the issue contains `<!-- architecture-handoff-slice:v1 -->`, invoke `$implement-architecture-slice`; its committed plan is already the approved design and its execution preflight replaces this planning stage. Follow the shared [review-loop protocol](../_shared/REVIEW-LOOP.md), taking repository facts as it describes.

## Workflow

### 1. Plan

- Write the plan, then present it to the approval owner defined above **before writing any code**. For delegated approval, retain the GitHub decision receipt and approved plan revision.
- When an uncertain behavior could change the plan, [test the assumption](../_shared/DESIGN-COST.md#experiment-before-debating).
- For cross-layer durability bugs, use [durability-bugs](../durability-bugs/SKILL.md) to split the fix into independent PRs and run a brief design review before presenting the plan.
- Implementation happens in a branch, divided into multiple PRs if needed, using TDD where appropriate. Include proposed test seams, what each catches and misses, and any sensitive-assertion premises for new or affected existing tests in the plan approval, following the shared [TDD handoff](../_shared/IMPLEMENTATION-PRACTICES.md#tdd-handoff). Load `codebase-design` when a material interface or ownership choice remains unresolved; use it as a reference without reopening settled decisions.
- Give each PR an explicit review contract: the current outcome, acceptance criteria, existing behavior on the changed surface that must be preserved, non-goals, approved blast radius, artifact classifications, representation domain and owner, guarantee level, terminating evidence plan, and review-round budget. Treat that contract as both the minimum to deliver and the ceiling a review finding cannot silently expand.
- Classify every material artifact through the shared contract-closure policy and record any explicit approval for a verification aid to block shipped work.
- For each non-trivial design choice, state what it changes **beyond** the immediate goal — its blast radius (shared/global state, concurrency and ordering, public API and data/schema contracts, affected existing tests, error and failure modes, performance, security surface, new dependencies, etc.) — and prefer the option with the smallest blast radius, weighed with the shared [design-cost reference](../_shared/DESIGN-COST.md): obligations added and removed, such as hand-offs between execution contexts, before contract changes before files and lines. When an option adds a hand-off or side channel, sketch the owner's design it works around, compare the two, and record the outcome as that reference describes. Explicitly flag any choice whose full effects you haven't traced.
- Apply the shared [contract-closure reference](../_shared/CONTRACT-CLOSURE.md), including its universal-criterion representation gate, material-risk trigger, artifact classification, and evidence budgets. Record the resulting representation contract and any triggered semantic matrix in the plan; do not approve a plan that the shared policy routes to `stop-for-decision`.
- Keep the plan normative and current: update the accepted outcome, boundaries, invariants, evidence, blockers, and stop conditions in place. Link review chronology, run IDs, superseded findings, and historical receipts instead of appending them. Give each PR a bounded implementation context containing the current contract, referenced invariants, relevant unresolved history, and a governing diff when the contract changed.
- Group validation by [when each check runs](../_shared/REVIEW-LOOP.md#validation-timing) in the plan submitted for approval. Separate focused pre-RAS checks, regression checks for review fixes, final local certification and hosted CI. Justify any package-wide suite, repository-wide suite or stress gate due before final certification.
- Write the plan inline — concrete enough to execute: the PR breakdown and, within each PR, the specific changes and tests. Do not hand the plan off to another skill.

### 2. For each PR

1. Implement the PR's work using the shared [TDD handoff](../_shared/IMPLEMENTATION-PRACTICES.md#tdd-handoff) when writing tests or changing behavior that affects existing tests or testing contracts, apply the [issue-closing rule](../_shared/MERGE-PATH.md#issue-closing-rule) for receipt-dependent issues, then push and open the PR as a draft (`gh pr create --draft`). Load `pr` and follow the shared [PR composition](../_shared/IMPLEMENTATION-PRACTICES.md#pr-composition) rules for its body.
2. Complete the focused checks and any other checks due before review. Use this PR's approved plan as the accepted contract for the shared [review briefing](../_shared/REVIEW-LOOP.md#review-briefing) and execute the [bounded review algorithm](../_shared/REVIEW-LOOP.md#bounded-review-algorithm).
3. Push the final candidate, discover the target branch's live mode via [Merge path](../_shared/MERGE-PATH.md#merge-path), and complete the remaining planned local suites, stress gates, and repository certification under [exact-head local certification](../_shared/MERGE-PATH.md#exact-head-local-certification-and-hosted-ci).
4. Execute the shared [merge path](../_shared/MERGE-PATH.md#merge-path) for the target branch's live mode ([Direct mode](../_shared/MERGE-PATH.md#direct-mode) or [Queue mode](../_shared/MERGE-PATH.md#queue-mode)) — including [base-advance handling](../_shared/MERGE-PATH.md#when-the-default-branch-advances), declared [post-merge CI health](../_shared/MERGE-PATH.md#post-merge-ci-health-opt-in), and diagnosis before any rerun or retry — until you hold a verified [closure receipt](../_shared/MERGE-PATH.md#closure-receipt).
5. Follow [post-merge completion](../_shared/MERGE-PATH.md#post-merge-completion). File only surviving follow-ups before mirroring them. A journal-pending account does not hold the next product PR. Keep this PR’s report journal-pending until the account is accepted.

### Approach stops

Apply the shared review loop's finding-disposition policy before doing sibling-family or contract-closure work. A `defer` or `reject` finding does not revise the plan. When a finding is `stop-for-decision`, preserve the branch, record the disposition evidence and review history, revise the plan only as far as the accepted decision requires, and present the changed approach for user approval before resuming code or RAS.
