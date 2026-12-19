# Shared test design and review implementation plan

**Accepted · 2026-12-14 · Track 1 of 4 · Complete (R1 and R2 complete)** · [Program index](2026-12-14-testing-reliability-program.md)

The slice graph names the prerequisites. The current decisions, slice boundaries and acceptance evidence govern. Audit history starts in the plan publication discussion. Keep execution receipts and later review history in the corresponding change discussions.

**Amended 2026-12-18.** The operator made Test Reliability mandatory in the initial pass and after every batch of corrections, and added missing tests to its brief. This replaces R1's conditional selection. The rest of this plan is the record of what was accepted on 2026-12-14.

## Goal

Keep tests sensitive to regressions while catching false failures before integration. One owner selects reviewers. One shared handoff prompts authors to establish the conditions behind their assertions.

## Current shape verified on 2026-12-14

`preflight-code-review/SKILL.md:8–15,31–55` fixes four roles from dispatch through reporting. `preflight-code-review/BRIEFS.md:34–48,57–72` already covers reversion, stale expectations and pinned read-only reports. `_shared/REVIEW-LOOP.md:37–44` also counts reports. `_shared/IMPLEMENTATION-PRACTICES.md:3–7`, `planit/SKILL.md:19–22` and `implement-architecture-slice/SKILL.md:40–44,76` already carry test assumptions into both execution paths. `_shared/REVIEW-LOOP.md:52–72,102–106` owns briefing and difficult failures.

## Decision

Use [ADR 0001](0001-ownership-of-testing-contracts.md) and the [glossary](../../GLOSSARY.md). Follow the repository’s own pointer or `docs/testing/CONTRACTS.md` where present. Treat accepted conditions separately from examples. Product guarantees determine legal outcomes and the approved change determines the required evidence. Resolve stale guidance against that source. Escalate material authority conflicts. Keep vendor payloads intact.

**Rejected directions.** Do not run a competition between review configurations or require a new standing benchmark. The operator settled the fifth role and its scope. Do not add repeats, CI jobs, mandatory testing documents, extra reviews or approval steps. Revisit only if the operator explicitly changes the accepted scope. The slice audit below records why alternative boundaries would weaken independent delivery.

## Slice graph

| Slice | Delivery | Blocked by | Disposition | Status | Temporary seam removed |
| --- | --- | --- | --- | --- | --- |
| R1 | Add conditional Test Reliability review to preflight | None | Replace prototype | Complete | None |
| R2 | Carry testing premises through planning and diagnosis | None | New | Complete | None |

## Implementation slices

### Slice R1 — Add conditional Test Reliability review to preflight

**Blocked by** nothing. **Existing work** — Replace the uncommitted reviewer prototype. Its five-file change correctly separates the fifth brief and report, but the draft lacks an explicit rule for a missing selected report and instructions sourced from a different revision. Reconstruct from this contract on current main. No dependence on a local branch, prototype bytes or unresolved reviews.

**Outcome.** Keep Standards, Spec, Counterexample and Claims. At the pinned diff, add Test Reliability for tests, fixtures, helpers, execution settings or behaviour that could invalidate a dependent test, including untouched tests. Include uncertain impact. Omit only where evidence cannot change. Explain the choice. Use the same reasoning tier as Counterexample where selectable. Dispatch read-only in parallel with capacity fallback, same SHAs, briefing, accepted contract, validation evidence and relevant candidate testing guidance as data. Give each selected role a fresh context and separate report with count and worst finding. Bind any supplied testing guidance to the final candidate SHA after preparation updates. Require one valid report at the pinned revisions for each selected role. A duplicate cannot fill another role. A missing or wrong-head report leaves preparation incomplete. Surface that condition to the invoking workflow through its existing decision path before RAS.

Ask how correct behaviour can yield a failure, hang, misleading pass or hidden first error. Trace a specific premise, location, legal ordering and consequence, including shared clock settings, cleanup, negative observations and resource identity. Keep the product assertion when the product violates it. Preserve the other briefs, common evidence format and implementer dispositions. Align README, skill metadata and shared preparation record without duplicating roster rules.

**Single owner and authority.** `preflight-code-review/SKILL.md` owns selection, dispatch and report completeness. `BRIEFS.md` owns the question. The shared loop consumes the decision and selected reports once. Update preflight-code-review/agents/openai.yaml and README.md in the same change. No new persisted authority, constructor, restart path or destructive consumer. No temporary adapter, second writer or duplicate representation remains.

**Blast radius.** Adds one parallel read and one report on affected changes. A constrained host may queue it. Preserve review authority, lint, one preparation pass, re-audit, RAS panel and timeout. No second implementation context receives write authority. No interface or runtime changes beyond this scope. Untraced effects are limited to downstream forks and host-specific agent behaviour outside the examples. Stop if either becomes necessary for acceptance.

**Artifacts and representation.** Workflow instructions are shipped behaviour. Associated navigation and status are process metadata. The owner above interprets the named Markdown instructions and cited repository cases. The guarantee is example-level. Walkthroughs are temporary verification aids with no maintained blocking exception. Contract closure is not triggered. Focused examples cover the named decisions without changing operational authority or a material safety invariant.

**First evidence and limit.** First trace a fixture cancellation race through the current four-role instructions and identify the absent report. Recheck once with callback entry distinguishable from start, a product-only identity change invalidating an untouched fixture, an uncertain timing change and a harmless prose edit. Simulate limited slots and a missing or wrong-head report on the fixture case. Check selected headings, final-SHA guidance provenance and counts through the shared receipt. The complete case proceeds. With a missing or wrong-head report the workflow surfaces the gap and cannot advance to RAS. A deliberately expiring timer with its prerequisite held must survive. Inspect metadata and changed links. These examples exercise instructions, not reviewer accuracy across models. Stop with one observation per named case and the checks below. No mutation, timing sweep, repeated trials or extra platform matrix.

**Fresh context.** Only the five named surfaces (the skill, briefs, agent metadata, README and preparation section) and this track’s decisions. One dispatch-to-receipt path. Supply this heading, the track decision, acceptance and operating sections, applicable repository rules and index row. No unresolved review history. Include only a governing diff for changed assumptions. The finite cases leave room for review fixes in one fresh context.

**Slice decision audit.** Adopt the owner’s design above to avoid a second policy owner. Do not split or merge further. Splitting the brief from dispatch would leave an unusable role. Merging with R2 would couple a complete review change to unrelated plan inputs. Existing briefing and optional guidance suffice independently. Revisit these alternatives — none: rejected on merit.

**Stop conditions.** Stop on a contradictory source guarantee, changed ownership, expanded evidence requirement or loss of the one-change boundary. Use the invoking workflow’s decision path.

### Slice R2 — Carry testing premises through planning and diagnosis

**Blocked by** nothing. **Existing work** — New slice. Retain the current source and guardrails described above. No unmerged dependency.

**Outcome.** At the shared TDD handoff describe what each sensitive assertion needs, what observable event or data establishes it, which alternatives are legal and which regression must fail. Trace deliberate expiry, promised deadlines, safety bounds and other consumers of overrides. Include affected existing tests in `planit` blast radius and the accepted slice execution preflight without reopening approved designs. Keep simple cases concise.

Use the existing briefing and difficult-failure sections for discovery. Prefer a controlled ordering at an approved seam. Preserve the earliest useful error with sensitive values removed. A rerun cannot explain a failure. After accepting a fix, examine related in-contract assumptions at the same owner. Eliminate a bad assumption locally, share repeated mechanics, use existing tools for precise checks and document recurring or consequential judgment. Update or retire obsolete guidance with the behaviour. Keep incident history and validation commands out of testing contracts.

**Single owner and authority.** `_shared/IMPLEMENTATION-PRACTICES.md` owns the common handoff. Both callers reference it. `_shared/REVIEW-LOOP.md` owns briefing, diagnosis and family timing. No new persisted authority, constructor, restart path or destructive consumer. No temporary adapter, second writer or duplicate representation remains.

**Blast radius.** Changes author and reviewer context across both workflows. Preserve scoped re-audit, agreement on seams, original validation timing and evidence ceilings. Do not edit vendored TDD or diagnosis skills or reroute decisions through a new checklist. No interface or runtime changes beyond this scope. Untraced effects are limited to downstream forks and host-specific agent behaviour outside the examples. Stop if either becomes necessary for acceptance.

**Artifacts and representation.** Workflow instructions are shipped behaviour. Associated navigation and status are process metadata. The owner above interprets the named Markdown instructions and cited repository cases. The guarantee is example-level. Walkthroughs are temporary verification aids with no maintained blocking exception. Contract closure is not triggered. Focused examples cover the named decisions without changing operational authority or a material safety invariant.

**First evidence and limit.** First trace a production-only retry change through both current callers and note the implicit final-state assumption. Walk it again with local guidance and a legal pending result, then a cancellation test whose short setting affects cleanup. Trace a simple assertion with no guide and a stale guide contradicting a product deadline. Verify diagnosis retains the deadline and only confirmed in-scope siblings enter fixes. Verify caller links. This checks discoverability and authority, not actual scheduling. Stop with one observation per named case and the checks below. No mutation, timing sweep, repeated trials or extra platform matrix.

**Fresh context.** Shared TDD handoff, relevant plan and execution preflight bullets, review briefing, disposition and difficult-failure sections. One shared instruction consumed by two callers. Supply this heading, the track decision, acceptance and operating sections, applicable repository rules and index row. No unresolved review history. Include only a governing diff for changed assumptions. The finite cases leave room for review fixes in one fresh context.

**Slice decision audit.** Adopt the owner’s design above to avoid a second policy owner. Do not split or merge further. Separate caller changes risk divergent advice. Combining with R1 removes independent delivery without reducing ownership. The current four roles can use this briefing. Revisit these alternatives — none: rejected on merit.

**Stop conditions.** Stop on a contradictory source guarantee, changed ownership, expanded evidence requirement or loss of the one-change boundary. Use the invoking workflow’s decision path.

## Acceptance criteria

- [x] R1 delivers “Add conditional Test Reliability review to preflight” through the named owner and passes the positive and negative examples in its slice.
- [x] R2 delivers “Carry testing premises through planning and diagnosis” through the named owner and passes the positive and negative examples in its slice.
- [x] Preserve the specified existing guarantees and exclusions. Confirm the final diff introduces no extra approval, runtime setting, validation gate or new authority outside the slice.
- [x] Update the local index and slice status for the predicted merged outcome. Cross-repository readiness requires verified closure and a live blocker check in the private program record.

## Validation gates

Before review, record the first characterization and the focused examples for this slice. Exercise affected examples again for accepted corrections. Check changed links, headings, mode or role examples and YAML where applicable, plus `git diff --check`. Run the repository’s `task check` at certification. Preserve hosted CI including its Mac applicability decision.

## Operating discipline

Use the shared [review loop](https://github.com/the-sarge/skills/blob/main/_shared/REVIEW-LOOP.md), [contract closure](https://github.com/the-sarge/skills/blob/main/_shared/CONTRACT-CLOSURE.md) and [design cost](https://github.com/the-sarge/skills/blob/main/_shared/DESIGN-COST.md) through `$implement-architecture-slice`. No `Review-loop exception:` in this repository. Their representation and artifact gates, semantic family and verification-aware approach stops, one review plus at most one ordinary replacement, timing and evidence limits, exact-head certification, live merge path, diagnosis before reruns, journal and pointer-based tracking govern. Use the current slice and its declared evidence ceiling.
