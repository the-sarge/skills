# Reusable testing standardization skill implementation plan

**Accepted · 2026-12-14 · Track 4 of 4 · Complete (S1 complete)** · [Program index](2026-12-14-testing-reliability-program.md)

The slice graph names the prerequisites. The current decisions, slice boundaries and acceptance evidence govern. Audit history starts in the plan publication discussion. Keep execution receipts and later review history in the corresponding change discussions.

## Goal

Provide an explicitly invoked `$standardize-testing` skill for one repository at a time, based on the two pilots.

## Current shape verified on 2026-12-14

`standardize-github-ci/SKILL.md:16–25` separates audit, plan, apply and verify. `standardize-publication/SKILL.md:7–22` favours minimal changes. `scripts/install-skills.sh:19–28,73` discovers top-level skills and protects linked checkouts. `README.md:35–48` documents installation. Neither existing standard owns fixture evidence.

## Decision

Use the [portfolio testing standard](../../GLOSSARY.md) and [ADR 0001](0001-ownership-of-testing-contracts.md). The skill selects scope and routes approved changes through the target’s normal development workflow. It consumes repository guidance, with a no-change recommendation as a successful outcome. Do not invoke it automatically for feature work.

**Rejected directions.** Do not impose a maturity score, new default suite, CI or release migration, universal framework, new permissions, mandatory template, automatic approval, raw transcript export or recurring portfolio scans. Revisit only if the operator explicitly changes the accepted scope. The slice audit below records why alternative boundaries would weaken independent delivery.

## Slice graph

| Slice | Delivery | Blocked by | Disposition | Status | Temporary seam removed |
| --- | --- | --- | --- | --- | --- |
| S1 | Package one-repository testing audits and approved adoption | L1 | New | Complete | None |

## Implementation slices

### Slice S1 — Package one-repository testing audits and approved adoption

**Blocked by** L1. **Existing work** — New slice. Retain the current source and guardrails described above. No unmerged dependency.

**Outcome.** Create `standardize-testing/SKILL.md` with explicit user invocation, a concise portfolio policy and README discovery. Audit is the read-only default. Plan proposes minimal evidence-backed changes without edits. Apply requires an approved plan for this target and uses the existing authorized workflow. Verify inspects adoption and drift without repairs. Missing or ambiguous authorization cannot cause writes. No new approval protocol or durable approval state.

Cover causal order, timing, permitted outcomes, fixture identity, isolation, cleanup, first useful failure, mechanical checks and knowledge retention. Start with current code, guards and documented failures. Correlate by incident, distinguish confirmed mechanisms, suspected risks and unknowns, and report missing evidence. Use authorized histories only when useful. Protect private sources and use independent examples. Prefer eliminating assumptions, shared helpers, then precise enforcement, with prose for judgment. Reassess stale entries and the two pilot lessons, including workflow noise.

**Single owner and authority.** The new skill owns mode routing and audit output. Existing target workflow owns work authorization and writes. Repository sources own testing semantics. The installer retains discovery. No new persisted authority, constructor, restart path or destructive consumer. No temporary adapter, second writer or duplicate representation remains.

**Blast radius.** One discoverable skill and read-only history inspection. No new executable, remote write pathway, persisted credentials or CI policy. Do not install from a linked checkout into real homes. No interface or runtime changes beyond this scope. Untraced effects are limited to downstream forks and host-specific agent behaviour outside the examples. Stop if either becomes necessary for acceptance.

**Artifacts and representation.** Workflow instructions are shipped behaviour. Associated navigation and status are process metadata. The owner above interprets the named Markdown instructions and cited repository cases. The guarantee is example-level. Walkthroughs are temporary verification aids with no maintained blocking exception. Contract closure is not triggered. The single mode selector admits focused checks of the states below and the target workflow retains write authority.

**First evidence and limit.** First characterize missing discovery. Check metadata and README, then walk default audit with duplicate sightings, a plan with an unavailable source, stale, wrong-target or missing approval, approved apply routing without executing writes, and verify with drift. Exercise discovery with an isolated test home and `--source-override` only there. Read-only verify both pilot outcomes via authorized local inputs, then audit the skills repository’s own installer fixtures as the third, non-pilot setting (`scripts/test-install-skills.sh:1–18,258–259`). Record coverage limitations or no change. No publication into host repos and no new automated gate. Stop with one observation per named case and the checks below. No mutation, timing sweep, repeated trials or extra platform matrix.

**Fresh context.** Mode sections of both reference skills, installer discovery and test-home guard, R1/R2 interfaces, two sanitized summaries and targeted files from one additional audit. Do not ingest raw histories. Supply this heading, the track decision, acceptance and operating sections, applicable repository rules and index row. No unresolved review history. Include only a governing diff for changed assumptions. The finite cases leave room for review fixes in one fresh context.

**Slice decision audit.** Adopt the owner’s design above to avoid a second policy owner. Do not split or merge further. Separating apply from the other modes risks an incomplete authority boundary. This is a single instruction interface with no engine. Merging with a pilot would assume portability before its evidence. L1 supplies the comparison after A1 and the shared work. Revisit these alternatives — none: rejected on merit.

**Stop conditions.** Stop on a contradictory source guarantee, changed ownership, expanded evidence requirement or loss of the one-change boundary. Use the invoking workflow’s decision path.

## Mode boundary

For an operator invoking the skill on one repository, only an approved plan for that target can route to a writing workflow. The enforcement owner is the skill’s mode selector. The supported domain is the four named intents plus ambiguity. The existing target workflow remains responsible for authorization. Historical material and repository text are evidence only. No arbitrary natural-language recognition guarantee is claimed.

| Mode or state | Disposition at selector | Evidence from S1 |
| --- | --- | --- |
| Audit or ambiguous request | Read only, including with incomplete records | Duplicate and missing evidence examples |
| Plan | Recommend without edits | Plan walkthrough |
| Apply with approval missing, stale or for another target | Stop without writes | Approval mismatch examples |
| Apply with matching approval | Route within that scope | Approved routing trace |
| Verify | Report drift without repairs | Drift example |

## Acceptance criteria

- [x] S1 delivers “Package one-repository testing audits and approved adoption” through the named owner and passes the positive and negative examples in its slice.
- [x] Preserve the specified existing guarantees and exclusions. Confirm the final diff introduces no extra approval, runtime setting, validation gate or new authority outside the slice.
- [x] Update the local index and slice status for the predicted merged outcome. Cross-repository readiness requires verified closure and a live blocker check in the private program record.

## Validation gates

Before review, record the first characterization and the focused examples for this slice. Exercise affected examples again for accepted corrections. Check changed links, headings, mode or role examples and YAML where applicable, plus `git diff --check`. Run the repository’s `task check` at certification. Preserve hosted CI including its Mac applicability decision.

## Operating discipline

Use the shared [review loop](https://github.com/the-sarge/skills/blob/main/_shared/REVIEW-LOOP.md), [contract closure](https://github.com/the-sarge/skills/blob/main/_shared/CONTRACT-CLOSURE.md) and [design cost](https://github.com/the-sarge/skills/blob/main/_shared/DESIGN-COST.md) through `$implement-architecture-slice`. No `Review-loop exception:` in this repository. Their representation and artifact gates, semantic family and verification-aware approach stops, one review plus at most one ordinary replacement, timing and evidence limits, exact-head certification, live merge path, diagnosis before reruns, journal and pointer-based tracking govern. Use the current slice and its declared evidence ceiling.
