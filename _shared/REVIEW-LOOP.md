# Review Loop Protocol

This shared protocol owns finding disposition, finding-family classification, precise-root history checks, evidence and review budgets, low/nit handling, the manual review/fix/verify loop, certification order, hosted CI, merge, and base updates. It is the only review-loop protocol: every repository follows its loop rules as written.

Repositories supply **facts**: the certification command (`task preflight` when present, otherwise the repository's documented local equivalents), CI workflow and required job names, any declared post-merge CI health query, verified base ref, and automated-incident OmniFocus exclusion, validation guides, and PR-body and journal conventions. Follow repository documents for those facts wherever they live, including an existing `docs/REVIEW-LOOP.md`. For loop rules (when to review, verify, certify, mark ready, merge, or re-review, and their budgets), this protocol governs. A repository changes a loop rule only through a `Review-loop exception:` entry in its `AGENTS.md` that names the shared rule it replaces (quote or link it) and why; an exception takes effect once merged and never waives the obligations of the change that adds it. A reference to a repository review-loop or contract-closure file that no longer exists means [this protocol](REVIEW-LOOP.md) and [contract closure](CONTRACT-CLOSURE.md).

## Structure

- Do the work in a branch, divided into multiple PRs if needed, using TDD where appropriate. Open every PR as a draft (`gh pr create --draft`); the required CI workflow skips drafts, so no `ci-*` job runs during the draft phase (the workflow starts and every job is skipped).
- Give each PR a declared representation domain, guarantee level, artifact classification, terminating evidence plan, and review-round budget before review begins.

## Validation timing

Assign each planned check to the stage where its result is needed. Follow explicit user, repository and approved contract requirements, including any required earlier timing. When timing is unspecified, use these defaults even if the plan lists all commands together under “Validation”.

- **Before RAS**, run the agreed characterization and focused behavior tests, including affected consumers, tags and concurrency paths. Complete required formatting, vet, lint and static checks during implementation and preparation.
- **During review**, run focused regressions for accepted fixes and any checks required for that review or verification. Carry checks scheduled for later stages forward as pending.
- **At final local certification**, run planned package-wide and repository-wide suites and stress gates on the final candidate. Count a suite covered by the certification command once. Reuse a separate earlier suite result only if it satisfies the same obligation on the identical head, base and configuration and no final rerun is required. Always run the repository's final certification and every planned final stress gate.
- **Hosted CI** runs at the stages defined by the repository. Distinguish required pre-merge checks from any post-merge validation.

Run a broad suite or stress gate earlier only when required or when focused checks cannot resolve a specific risk before the next decision. Record that requirement or risk in the plan or review history. An early run does not waive final certification. Preserve the approved scope, evidence budget and all required checks.

## For each PR

1. Run one fully briefed fresh review.
2. Independently disposition every substantive finding, and fix and verify only accepted `fix-now` findings. Decide whether a [replacement review](#bounded-review-algorithm) is owed once, for the whole accepted fix set from the initial review.
3. Finish review when the evidence due through review and the review budget are satisfied with no unresolved `stop-for-decision` finding. Do not make reviewer exhaustion a completion criterion.
4. Push the final candidate and complete [exact-head local certification](#exact-head-local-certification-and-hosted-ci), including the remaining planned local checks.
5. Mark the PR ready (`gh pr ready`) so the required `ci-*` jobs run on that same head, then wait until the latest `ci` run started after marking the PR ready (or by a later push) on the exact live head has completed with conclusion `success` and every `ci-*` job in it reports `success` rather than `skipped` (`gh run list --workflow ci.yml --commit <head> --json databaseId,createdAt,status,conclusion`, then `gh run view <id> --json jobs`); see [hosted CI](#exact-head-local-certification-and-hosted-ci).
6. If the repository declares a post-merge CI health query, check it per [post-merge CI health](#post-merge-ci-health-opt-in), then merge that exact head with `gh pr merge --squash --match-head-commit <head>`.
7. **Only after that merge is on the default branch**, record the completion account with the [`dev-journal`](../dev-journal/SKILL.md) skill without RAS. **NEVER draft or reserve the journal account before the main work has merged.** That skill defines journal completion and journal-pending.
8. Revalidate every pending `defer` against the merged head, then update OmniFocus: complete the relevant task and file the surviving follow-ups, honoring any declared [automated-incident OmniFocus exclusion](#post-merge-ci-health-opt-in). See [deferred-finding revalidation](#deferred-finding-revalidation).

## Code-review preparation pass

When the invoking workflow requires this pass, load and run the installed [`preflight-code-review`](../preflight-code-review/SKILL.md) skill once after the intended implementation and focused checks are complete, before the first RAS review. Its Standards, Spec, Counterexample, and Claims reviewers each read one pinned diff in parallel. This is a preparation pass, not another review loop. It neither replaces nor narrows the RAS panel, consumes a RAS fresh-review round, nor changes the existing RAS review, verification, certification, CI, or merge requirements. Workflows that do not request this pass keep their existing sequence. If the skill is unavailable, report the missing dependency instead of silently skipping the pass.

1. Commit the complete candidate, including any completion/frontier transitions required by the invoking workflow. Give the skill the exact accepted contract as its Spec authority: the approved per-PR plan for `planit`, or the exact normative plan slice and referenced invariants for `implement-architecture-slice`. Also give it the shared [review briefing](#review-briefing), preservation requirements, approved scope, the PR body, and the default branch as the base. A thin child issue, commit message, or neighboring slice is not a substitute. If the candidate does not contain the current default-branch tip, the skill's branch update is the preparation-phase update in [When the default branch advances](#when-the-default-branch-advances).
2. Once the skill has returned all four reports, keep them separate and attach a disposition to each substantive finding under [finding disposition](#finding-disposition) before editing. Documented requirements and code-smell heuristics remain distinct; a heuristic alone does not authorize a refactor. Translate each accepted `fix-now` through the finding-family policy below and fix every in-contract sibling site the report marks broken once you have confirmed it is broken, not only the reported instance. When a `reject` rests on judging the code safe, record the counterexample that was ruled out. Apply contract closure only to accepted `fix-now` findings, and apply the existing representation, precise-root, and boundary stops throughout. Route any stop to the invoking workflow's existing decision branch before starting RAS.
3. Fix only accepted in-contract findings and run their relevant tests and checks within the existing evidence budget, including the lint the skill ran. Resolve any resulting substantive failure through the same disposition and stop rules. Record the reviewed SHAs, contract revision, separate reports, dispositions, fixes, and validation in linked review history. Preserve useful deferred findings for post-merge revalidation; neither `defer` nor `reject` requires a fix to finish this pass.
4. Commit and push the resulting candidate. After any preparation base update or corrective commit, confirm that every check due before RAS still covers this candidate and base. Rerun invalidated checks and complete any missing ones before dispatch. Retain valid results and leave later checks pending. Then start the full existing RAS loop. Include the preparation receipt and relevant settled findings in its briefing. Carry preparation findings into the precise invariant-and-owner history comparison; starting RAS does not reset that history. Use a preparation receipt rather than inventing a RAS run ID for this pass.

The pass is complete when all four reports are recorded, lint and static checks pass on the resulting candidate, every substantive finding has a disposition, accepted fixes have passed their relevant checks, and no unresolved stop remains. Do not rerun this pass after its fixes, after RAS findings, or merely because the base advances; the existing RAS and exact-head rules govern subsequent review. After an authorized preparation-triggered re-audit, finish this pass against the revised contract and proceed to the initial RAS review; there is no source RAS run to verify. If the stop came before the four reviewers were dispatched, finishing the pass means running the skill again from its first step. An already-started RAS loop resumes under its existing rules without inserting this pass retroactively.

## Review loop

The implementing agent does all fixing and judging; RAS is used only to supply review and verification evidence. Never hand fixing to an auto-fixer. Do not use `ras review-fix` or `ras review-loop`.

RAS findings, severities, `Fix First` labels, required actions, and verification judgments are evidence, not instructions. The implementing agent must inspect the code and accepted work contract before any edit. Review completion means the [evidence due through review](#validation-timing) has been supplied, the allowed fresh-review budget is complete, and no independently dispositioned `stop-for-decision` finding remains. A `defer` or `reject` finding does not hold the loop open merely because RAS called it blocking or verification reports it still open.

## Review briefing

Brief every review of an engineering contract with:

- Acceptance criteria quoted verbatim from the normative source.
- The supported input domain, representation owner, and universal/canonical-subset/example-level guarantee.
- Material artifact classes.
- Contract ceilings and non-goals, including named regressions that discharge a criterion.
- The terminating evidence plan with [validation timing](#validation-timing) and its mutation, operational, platform, and review-round budgets.
- The [validation evidence and reviewer instructions](#validation-ownership) for this candidate.
- Whether the review is initial or replacement, plus settled findings and their linked run IDs and head SHAs.

Ask for contract-relevant behavioral failures inside the declared representation domain. Do not generically request alternate syntax spellings, concrete mutants, repeated hosted runs, platform cross-products, or recursive validation of verification aids unless the accepted contract owns and budgets that evidence.

### Validation ownership

The implementing agent owns routine validation, planned stress gates and final certification. In each preflight, initial, replacement and base-update review brief, give reviewers a concise record of the relevant commands, revisions tested and results. Identify checks still running, outstanding or delegated to CI. Distinguish pre-commit runs from results on the pinned candidate. Use the [validation schedule](#validation-timing) to identify when outstanding checks are due.

Preflight reviewers inspect the pinned diff and supplied evidence read-only. For every initial, replacement and base-update RAS review, put the following instructions in the operator prompt outside the quoted contract. Keep them in the source prompt because `ras verify` reuses it.

> During review and verification, the implementing agent owns the validation commands in the plan. Assess the evidence against the revision it covers. Leave routine checks to that agent, including checks still running or scheduled for a later stage. Independently trace suspected defects, construct counterexamples and run focused tests as needed. Run a full package suite, stress gate or repository-wide check only when a specific suspected defect requires it and narrower evidence cannot resolve it. Explain why and stay within the approved evidence budget.

## Automated-fixer safety policy

Independent finding disposition must occur before review output becomes builder authority. Until RAS core represents `fix-now`, `defer`, `reject`, and `stop-for-decision` as first-class execution-gate dispositions, do not use `ras review-fix`, `ras review-loop`, PR-backed `ras implement`, or any mode that automatically feeds review findings back to a builder. Use the manual review phase below; when using `ras implement`, use local-only mode with automated review disabled.

## Finding disposition

For every substantive review or verification finding, record the code evidence, the current-work obligation it serves, its artifact class, its scope and cost, and exactly one disposition:

- **`fix-now`**: the claim is technically valid and reachable; it is required by an acceptance criterion, declared invariant, or preservation of existing behavior on the changed surface; and the smallest complete fix and evidence fit the approved boundary, representation domain, guarantee level, and evidence budget.
- **`defer`**: the claim may be valid, but it is pre-existing, adjacent, outside the accepted representation domain or guarantee, beyond the review or evidence budget, or a worthwhile strengthening rather than a requirement, and leaving it unchanged does not prevent safe completion of the accepted outcome. Report a worthwhile follow-up without absorbing it into the current work. Do not create busywork for a marginal item. If an accepted obligation is too costly or broad to fix inside the approved boundary, use `stop-for-decision`, not `defer`.
- **`reject`**: the claim is technically wrong, unreachable through supported behavior, already handled, unsupported by evidence, an alternate encoding owned by an upstream parser or excluded canonicalization boundary, or based on an invented requirement or implausible edge case. Record the reason and do not mutate code or file a follow-up solely to satisfy the reviewer.
- **`stop-for-decision`**: the finding demonstrates that the accepted outcome cannot be completed safely inside the approved boundary, representation contract, evidence budget, or one-PR shape, or requires a product, architecture, authority, irreversible-action, maintained-verification-aid, or material blast-radius decision the current work does not authorize. Preserve the branch and return to the invoking skill's decision branch.

Severity affects urgency after validity and task relevance are established; it does not determine disposition. A critical adjacent defect is not silently folded into the PR, and a medium finding can be `fix-now` when it directly proves an acceptance criterion is unmet. If an adjacent safety or security defect makes merging the current change unsafe, use `stop-for-decision` rather than silently widening the patch.

Artifact class affects weight. Findings against shipped behavior and required safety enforcement are judged against their accepted contract. Findings against verification aids and process metadata are reviewed proportionately and cannot silently strengthen shipped behavior or put an unapproved aid on the product critical path.

Do not perform a complete sibling census, build a closure matrix, or design a fix merely to decide whether a finding belongs to the task. First establish enough code reality, reachability, representation ownership, and contract relevance to assign a disposition. An out-of-scope finding is normally `defer` or `reject`; it becomes `stop-for-decision` only when it prevents the accepted work from being completed safely within its boundary.

Low/nit policy:

- Apply the same four dispositions regardless of severity. A low/nit finding that proves an accepted obligation unmet is `fix-now`; a low/nit label neither excuses nor requires a fix.
- Do not add opportunistic low/nit work while fixing another item unless it independently qualifies as `fix-now`.
- If the only remaining findings are low/nit and none is `fix-now` or `stop-for-decision`, report worthwhile `defer` items, record `reject` items, and treat the review requirement as satisfied.
- When every accepted fix from a review, whatever the finding's severity, is docs-only polish (a cheap, high-confidence correction to wording, formatting or a link that does not change what any reader, person or agent, is told to do), apply the edits, skip another RAS review/verify cycle, run lightweight local docs checks, and report that the RAS rerun was skipped by policy; certify the final head as usual. A change to a rule, command or instruction is never polish, whatever the file type.

Finding-family policy: only after a finding is accepted as `fix-now`, translate it through `observed example → violated invariant → in-contract semantic sibling family → enforcement owner → regression evidence`. Sibling families are behaviorally distinct semantic cases, not alternate encodings accepted by an external parser. Apply the [contract-closure protocol](CONTRACT-CLOSURE.md) only when the accepted obligation has both a material failure consequence and multiple independently reachable paths or states that focused tests cannot reasonably cover. A fix is local only when the required semantic family fits the approved boundary and one central owner can enforce it. Do not strengthen the contract, enumerate syntax aliases, recursively impose closure on evidence aids, or absorb adjacent families merely because the reviewer suggested them.

## Difficult accepted failures

For a `fix-now` finding or an in-scope local/CI failure whose cause remains unclear after initial inspection, load the installed `diagnosing-bugs` skill and use its reproduce, minimise, hypothesise, instrument, fix, and cleanup process. Straightforward failures can be handled directly. Classify a CI failure first; an identified external infrastructure outage follows the existing rerun policy and does not require a product-code repro.

Keep diagnosis inside the accepted contract, artifact classification, and evidence budget. The skill's suggested repetitions, fuzzing, or harnesses are options, not additional obligations: select only evidence admitted by that budget. If a useful repro or fix requires another seam, maintained aid, scope expansion, or unresolved authority, use the existing disposition and decision path before proceeding. `defer` and `reject` findings do not trigger diagnosis work. Preserve the precise-root history and existing approach stops, remove temporary instrumentation, and return to the interrupted preparation, RAS verification, or certification phase; diagnosis adds no fresh review round or automatic rerun.

## Approach stops

Stop immediately when a finding shows a handwritten scanner attempting to claim broad coverage over an open external language, schema, or protocol without an authoritative parser, validator, or mechanically enforced canonical subset. This representation mismatch is `stop-for-decision`; do not patch the reported syntax family first.

Before fixing an accepted `fix-now` set or continuing verification, compare each precise invariant and enforcement owner with all prior review and verification evidence for the PR. Two behaviorally distinct semantic counterexamples at the same invariant and owner are sufficient to stop and reconsider the representation or enforcement seam, whether review or verification found them. Alternate syntax encodings of the same semantic case do not count as distinct counterexamples.

Do not declare a repeated root until the side-by-side precise-root comparison in [contract closure](CONTRACT-CLOSURE.md#close-an-accepted-review-finding-as-a-family) names the exact invariant, concrete central enforcement seam, both semantic classes, and why the earlier accepted family had to cover the later case. A shared package, table, transaction helper, lifecycle, or broad authority concern is insufficient. If the comparison does not establish identity, do not trigger the automatic repeated-root stop; disposition the new finding independently and return any resulting `stop-for-decision` to the invoking workflow's decision branch.

Also stop when a finding has the `stop-for-decision` disposition or when the accepted fixes collectively require widening the approved boundary. Preserve the branch, record dispositions, review and verification run IDs, representation contract, and causal pattern, and run no further fix/verify/review cycle. Return control to the invoking skill's decision branch; if none exists, check with the operator.

## Bounded review algorithm

Verification is scoped to the independently accepted findings from its source review. Independently disposition a new verification observation, but do not silently turn verification into a fresh review or expand the accepted evidence plan. A new observation that creates the second behaviorally distinct counterexample at the same invariant and owner triggers the approach stop immediately.

Decide the replacement review once, after disposing of the initial review, for its whole accepted `fix-now` set:

- No accepted `fix-now` findings: no replacement review.
- Every accepted fix is docs-only polish: apply the docs-only polish rule in the low/nit policy; no RAS verification or replacement review.
- Otherwise: fix, verify the accepted findings at the exact pushed head, then run one fully briefed replacement review. The size of the fixes does not change this.

The replacement review is the last ordinary review round. If that replacement finds a later new non-critical root, normally use `defer` or `stop-for-decision` rather than beginning another fix/verify/review cycle. Only a directly in-scope critical safety defect may override the review-round budget, and that override must be recorded explicitly. A [base-update review](#when-the-default-branch-advances) sits outside this budget.

When the invoking workflow requires review and verification wrapper skills, those skills are mandatory. The operation names in the pseudocode below are conceptual, not permission to invoke the RAS CLI directly. If a required wrapper skill is unavailable, stop and report the missing dependency rather than falling back to `ras review` or `ras verify`.

```text
bounded review:
  obtain a fresh review through the invoking workflow's required review skill
  independently disposition every substantive finding
  if any finding is stop-for-decision:
    STOP, preserve the branch, and return to the invoking skill's decision branch
  if there are no fix-now findings:
    report defer/reject findings and apply the low/nit policy
    done

  for each fix-now finding:
    derive the precise invariant, in-contract semantic sibling family, and enforcement owner
    apply contract closure only when both material-risk triggers are present
  compare the findings with all prior review and verification evidence
  if a representation mismatch, repeated semantic root, or boundary expansion appears:
    STOP, preserve the branch, and report the evidence
  if every fix-now finding is docs-only polish:
    apply the docs-only polish rule
    done

  inner fix loop:
    fix only the accepted in-contract semantic family at its enforcement owner
    run focused regressions for the fixes and any other checks due at this stage
    push the branch update
    verify the source review through the invoking workflow's required verification skill at the exact pushed head
    independently disposition unresolved and new verification observations
    if a stop condition or repeated semantic root appears:
      STOP
    remain in the inner loop only for unresolved fix-now findings from the source review

  if this was the initial review:
    run one fully briefed replacement review
    disposition later new roots under the review-round budget
  else:
    done
```

Verification may continue to list `defer` or `reject` findings as open because no code was changed for them. That is expected. Do not hide those results or reclassify an item merely to advance the loop; carry forward the recorded disposition and rationale, and reconsider it only when new code or contract evidence changes the judgment. Fixes landed later in the same PR are exactly that kind of new code evidence: before a deferred finding becomes a tracked follow-up, revalidate it against the merged head per [deferred-finding revalidation](#deferred-finding-revalidation).

## Deferred-finding revalidation

A `defer` is dispositioned mid-loop but filed after merge. Fixes for other findings land in between, so a deferred finding can be silently resolved by the very PR that deferred it. A squash merge also makes the review head unreachable from the merged history, so a follow-up that cites only that head cannot be checked later.

Before filing any deferred finding as a tracked follow-up:

- Re-check the claim against the **merged** commit, not the head that produced it. Read the code at the cited location.
- Drop it silently if the merge already resolved it. This is not reclassifying to advance the loop — the loop is over.
- Record the merged SHA it was validated against and the current `file:line`. Never cite only the review run ID or the review head.
- If the cited symbol, file, or seam no longer exists, say so in the follow-up instead of restating the original finding text.

This applies to every deferred finding, including ones a verification run still lists as open, and to findings produced by an exact-head verification that later commits superseded.

## Exact-head local certification and hosted CI

After bounded review, push the final candidate and verify the worktree is clean. On that exact head and base, complete all local evidence due under [validation timing](#validation-timing), including every planned stress gate. If the repository exposes `task preflight`, run it and retain its exact head/base receipt; otherwise run and record the repository's documented local equivalents against the exact pushed SHA. Any change to the candidate or its base invalidates that receipt: certify the new head before marking it ready or merging. A change to the PR's own content, in any file type, made outside the review loop's fix and verify steps also returns it to review first, except under the docs-only polish policy above; a base update follows [When the default branch advances](#when-the-default-branch-advances).

Mark the PR ready only when local certification passes and its head is still the live PR head. Under the portfolio CI standard the required workflow runs on `pull_request` and skips drafts, so `gh pr ready` is the request for hosted CI: it starts the required `ci-*` jobs on the exact live head. Wait until the latest `ci` run started after marking the PR ready (or by a later push) on the exact live head has completed with conclusion `success` and every `ci-*` job in it reports `success` rather than `skipped` (`gh run list --workflow ci.yml --commit <head> --json databaseId,createdAt,status,conclusion`, then `gh run view <id> --json jobs`). Confirm the head has not moved (`gh pr view --json headRefOid`), check any declared [post-merge CI health](#post-merge-ci-health-opt-in), and merge with `gh pr merge --squash --match-head-commit <head>`. A push after ready re-runs CI on the new head; that is expected, and the new head needs its own green checks and whatever review the candidate-change rule above requires. If the default branch advances, GitHub blocks the merge until the branch is updated, which re-runs CI. Hosted CI remains authoritative for clean-runner, operating-system, architecture, secret, and service boundaries that local execution cannot reproduce. A repository may split hosted CI into a fast pre-merge gate (`ci.yml`) and an asynchronous post-merge validation workflow on the default branch; pre-merge integration waits on `ci.yml`'s required `ci-*` jobs.

Diagnose failed CI before deciding what happens next. Product tests, static analysis, races, nondeterministic repository tests, and reproducible tool failures return the PR to implementation, review, and recertification. A same-head rerun is allowed only for a demonstrated external infrastructure failure.

### Post-merge CI health (opt-in)

When a repository declares a **post-merge CI health query** (returning verdict `green`, `pending`, `red`, or `unknown`, plus any verified commit SHA and linked incident when supported) and optionally a **verified base ref**, this contract applies independently of merge mode. Repositories that declare no post-merge CI health query skip it with no behavior change.

- **Verdicts:** `green` and `pending` allow unrelated work to proceed. `red` and `unknown` hold unrelated merges and new unrelated queue admissions; report the health output and linked incident if present. Only a targeted fix-forward or revert PR resolving that failure (or an explicit operator override) may land while health is `red` or `unknown`.
- **Direct mode:** run the health query immediately before merging, keeping existing serialized merge turns and exact-head recertification rules unchanged.
- **Queue mode:** follow the repository's approved merge-queue design for concurrent local certification, base assessment, queue admission, and integration validation; never introduce serialized local certification or recertification merely because another queued change landed first. Check post-merge health before queue admission to hold new unrelated admissions when health is `red` or `unknown`. Checking health before admission does not by itself govern changes already enqueued when the default branch turns red; queue-mode integration owns enforcing red-trunk behavior and recovery for already-enqueued entries and authorized fixes or reverts.
- **Verified base ref (optional):** discover any repository-declared verified base ref from repository documentation or documented health query output, and resolve its revision when available; never invent a fallback ref when none is declared or reported. During a `red` or `unknown` hold, unaffected new work may start from that verified base ref while in-flight work finishes in draft, then reconcile onto the recovered default branch before review and merge under the repository's existing preparation and mode-specific certification rules (starting from a verified base ref does not promise continuous isolation once preparation fetches the default branch tip).
- **Automated-incident OmniFocus exclusion:** when a repository declares an OmniFocus exclusion scoped narrowly to automatically managed CI incident issues, omit those automated incident issues from OmniFocus mirroring (both orchestrated and standalone); ordinary follow-up issues created from them retain normal OmniFocus updates.

### When the default branch advances

Update the branch (rebase or merge, as the repository does) only in one of two phases:

- **Preparation:** at the start of the [code-review preparation pass](#code-review-preparation-pass), before it pins the candidate. This update may happen while you are queued for a merge turn. Push it, using `--force-with-lease` when it rewrote history, and rerun the focused checks. No base-update review is owed, even when the update needed conflict resolution, because the preparation pass and then the initial RAS review both review the updated head.
- **Certification:** when you are about to certify and merge. Where a coordinator grants merge turns, finish review, fixes, verification, and any owed replacement review while queued; update the branch and start local certification only once you hold the turn.

After a certification-phase update, decide review once, in this order:

1. If the update needed conflict resolution, or any edit to the PR's own content to work with the new base, run one review of the updated head.
2. Otherwise, if the new base changes an interface or contract the PR relies on, or you have another specific reason a reviewer must judge the new base against this PR, record the reason and run one review of the updated head.
3. Otherwise, run no review. The review and verification evidence carries forward. Touching the same files is not by itself a reason.

When a base-update review is owed, include the [standard review briefing](#review-briefing) plus the base change, the conflict resolution or recorded reason, and the PR's review history. This review sits outside the ordinary review budget and does not restart the initial-plus-replacement sequence: disposition its findings, fix accepted `fix-now` findings and verify them at the exact pushed head unless every one is docs-only polish, run no further review, and apply stops as usual. If, after rule 3 carried the evidence forward, you find the PR's own content needs an edit to work with the new base, rule 1 applies; any other later edit is a candidate change.

After a certification-phase update, certify the updated head locally and require a successful post-ready `ci` run on it before merging with `--match-head-commit`. Record every base update in the PR's review history: old and new base SHAs, reviewed and updated heads, conflicts (none, or the files), the phase, and the review decision with its reason.
