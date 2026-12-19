# Review Loop Protocol

This shared protocol owns finding disposition, finding-family classification, precise-root history checks, evidence and review budgets, low/nit handling, the manual review/fix/verify loop, certification order, hosted CI, merge, and base updates. It is the only review-loop protocol: every repository follows its loop rules as written.

Repositories supply **facts**: the certification command (`task preflight` when present, otherwise the repository's documented local equivalents), CI workflow and required job names, any declared post-merge CI health query, verified base ref, and automated-incident OmniFocus exclusion, validation guides, and PR-body and journal conventions. Follow repository documents for those facts wherever they live, including an existing `docs/REVIEW-LOOP.md`. For loop rules (when to review, verify, certify, mark ready, merge, or re-review, and their budgets), this protocol governs. A repository changes a loop rule only through a `Review-loop exception:` entry in its `AGENTS.md` that names the shared rule it replaces (quote or link it) and why; an exception takes effect once merged and never waives the obligations of the change that adds it. A reference to a repository review-loop or contract-closure file that no longer exists means [this protocol](REVIEW-LOOP.md) and [contract closure](CONTRACT-CLOSURE.md).

## Structure

- Do the work in a branch, divided into multiple PRs if needed, using TDD where appropriate. Open every PR as a draft (`gh pr create --draft`); the required CI workflow skips drafts, so no `ci-*` job runs during the draft phase (the workflow starts and every job is skipped).
- Give each PR a declared representation domain, guarantee level, artifact classification, terminating evidence plan, and review-round budget before review begins.
- When opening a PR whose issue closure depends on a verified [closure receipt](#closure-receipt) (such as an architecture slice child or any issue a caller closes only after verification), use `Refs #N` rather than auto-closing keywords in `queue` mode. Before launching `mq enqueue`, read the PR's `closingIssuesReferences`; if any such issue appears, edit the PR body to `Refs #N` and re-read until it no longer appears.

## Validation timing

Assign each planned check to the stage where its result is needed. Follow explicit user, repository and approved contract requirements, including any required earlier timing. When timing is unspecified, use these defaults even if the plan lists all commands together under “Validation”.

- **Before RAS**, run the agreed characterization and focused behavior tests, including affected consumers, tags and concurrency paths. Complete required formatting, vet, lint and static checks during implementation and preparation.
- **During review**, run focused regressions for accepted fixes and any checks required for that review or verification. Carry checks scheduled for later stages forward as pending.
- **At final local certification**, follow the focused certification rules for qualifying [administrative documentation conflicts](#administrative-documentation-conflicts), including when to reuse results from a previous head. For all other candidates, run planned package-wide and repository-wide suites and stress gates on the final candidate. Count a suite covered by the certification command once. Reuse a separate earlier suite result only if it satisfies the same obligation on the identical head, base and configuration and no final rerun is required. On this ordinary path, always run the repository's final certification and every planned final stress gate.
- **Hosted CI** runs at the stages defined by the repository. Distinguish required pre-merge checks from any post-merge validation. When required pre-merge CI skips Go tests, [plan Go package coverage](#go-package-coverage) for final local certification.

Run a broad suite or stress gate earlier only when required or when focused checks cannot resolve a specific risk before the next decision. Record that requirement or risk in the plan or review history. An early run does not waive final certification. Preserve the approved scope, evidence budget and all required checks.

### Go package coverage

When required pre-merge CI skips Go tests, assess impact from the full candidate diff against the assessed base. Include every touched Go package and every affected consumer package, including those with unchanged tests. Trace changes to defaults, zero values and configuration structs through callers that omit the changed setting. Reassess coverage after corrections. Account for every reviewer-reported omission, even in a report with no findings. For each flagged package outside the diff, include it or record why it is unaffected.

At ordinary final certification, follow repository test-selection guidance and apply these minimums per package. Where the repository is silent, use the same rules.

- When you can identify all effects and no full suite is required below, select named tests covering the changed behavior and affected consumers. An isolated read with known callers can be certified with named tests. Run with `-count=1` and verify that each selected test ran. Missing or skipped tests supply no evidence.
- Require complete suites for packages affected by changed defaults, zero-value behavior or shared contracts, including callers that inherit a changed default. Also require complete suites when impact is uncertain or named tests leave gaps, or when the repository or plan requires them. For these packages, run `go test -count=1 <packages...>` without test filters or `-race`.

Count equivalent evidence under [validation timing](#validation-timing). Keep repository requirements for tags, platforms, targeted race tests and stress runs. Record packages, selection rationale, commands and results in the receipt. Resolve coverage gaps and investigate failures before certifying.

## For each PR

1. Enter the [bounded review algorithm](#bounded-review-algorithm) with the accepted contract and [review briefing](#review-briefing).
2. Independently disposition every substantive finding, and fix and verify only accepted `fix-now` findings. Decide whether a [replacement review](#bounded-review-algorithm) is owed once, for the whole accepted fix set from the initial review.
3. Finish review when the evidence due through review and the review budget are satisfied with no unresolved `stop-for-decision` finding. Do not make reviewer exhaustion a completion criterion.
4. Push the final candidate, discover the target branch's live mode via [Merge path](#merge-path), and complete [exact-head local certification](#exact-head-local-certification-and-hosted-ci), including the remaining planned local checks.
5. Follow the mode-specific path in [Merge path](#merge-path) ([Direct mode](#direct-mode) or [Queue mode](#queue-mode)), verifying required pre-merge `ci-*` checks and checking any declared [post-merge CI health](#post-merge-ci-health-opt-in) as that path requires.
6. Complete integration only through that path — merging the exact live head in [Direct mode](#direct-mode) or following `mq wait` to `merged` in [Queue mode](#queue-mode) — until you hold a verified [closure receipt](#closure-receipt).
7. **Only after that merge is on the default branch and backed by a verified [closure receipt](#closure-receipt)**, record the completion account with the [`dev-journal`](../dev-journal/SKILL.md) skill without RAS. **NEVER draft or reserve the journal account before the main work has merged.** That skill defines journal completion and journal-pending.
8. Revalidate every pending `defer` against the merged head, then update OmniFocus: complete the relevant task and file the surviving follow-ups, honoring any declared [automated-incident OmniFocus exclusion](#post-merge-ci-health-opt-in). See [deferred-finding revalidation](#deferred-finding-revalidation).

## Code-review preparation pass

Complete one preparation pass with the installed [`preflight-code-review`](../preflight-code-review/SKILL.md) skill after the intended implementation and focused checks are complete, before the first RAS review. Its reviewers each read one pinned diff in parallel, with the skill owning dispatch and report completeness. Preparation consumes no RAS review round. Keep the full RAS panel and all review, verification, certification, CI, and merge requirements unchanged. If the skill is unavailable, stop before RAS and report the missing dependency.

1. Confirm the complete candidate is committed, including any required completion/frontier transitions. At entry, before any preparation update, reviewer dispatch or push, read the PR's live `headRefOid` and `baseRefName` together and require the local starting commit to equal that head. On mismatch or missing evidence, preserve the checkout, report both revisions and stop through the invoking workflow's decision path.
   - **Inputs.** Use the exact accepted contract behind the [review briefing](#review-briefing) as the Spec authority. A thin child issue, commit message, or neighboring slice is not a substitute. Supply the contract, briefing, preservation requirements, approved scope, PR body and live target branch. Record the target name alongside the pinned base SHA.
   - **Updates.** Follow the [preparation update rules](#when-the-default-branch-advances) if the candidate lacks the fetched target tip. Respect the caller's edit and push permissions. Publish only authorized base updates and accepted fixes derived from the confirmed starting head. Before each push, require the original target and the last confirmed remote head (initially the starting head, then the last push from this pass). Stop and report any drift or missing evidence.
2. If the skill reports an incomplete preparation pass (such as a missing, duplicate, or wrong-head report for any role), stop before RAS and route that condition to the invoking workflow's existing decision branch. Once the skill has returned one valid report at the pinned revisions for each role, keep them separate and attach a disposition to each substantive finding under [finding disposition](#finding-disposition) before editing. Documented requirements and code-smell heuristics remain distinct; a heuristic alone does not authorize a refactor. Translate each accepted `fix-now` through the finding-family policy below and fix every in-contract sibling site the report marks broken once you have confirmed it is broken, not only the reported instance. When a `reject` rests on judging the code safe, record the counterexample that was ruled out. Apply contract closure only to accepted `fix-now` findings, and apply the existing representation, precise-root, and boundary stops throughout. Route any stop to the invoking workflow's existing decision branch before starting RAS.
3. Fix only accepted in-contract findings. As implementer, compare the corrections with the reviewer-pinned candidate. For each behaviour change, trace newly affected consumers, fixtures and assumptions, including unchanged tests. For example, an extra clock read can exhaust a scripted sequence. Identify which earlier results still apply and run the relevant tests and checks within the existing evidence budget and validation schedule, including the lint the skill ran. Resolve any resulting substantive failure through the same disposition and stop rules. Record the reviewed SHAs, contract revision, the plan review selection, any supplied testing-guidance provenance at the final pinned candidate SHA, each report with its finding count and worst finding, dispositions, fixes, and validation in linked review history. Distinguish findings on the original candidate from failures introduced by corrections. Preserve useful deferred findings for post-merge revalidation. Neither `defer` nor `reject` requires a fix to finish this pass.
4. Commit accepted preparation fixes and [run Test Reliability on them](#repeat-test-reliability) before publishing the resulting candidate. Push under step 1. With no changes, confirm the head remains live without pushing. Record the resulting local commit SHA in the preparation receipt alongside the original reviewer-pinned SHA. After any preparation base update or corrective commit, confirm that every check due before RAS still covers this candidate and base. Rerun invalidated checks and complete any missing ones before dispatch. Retain valid results and leave later checks pending. Include the preparation receipt and relevant settled findings in the initial RAS briefing. Carry preparation findings into the precise invariant-and-owner history comparison; starting RAS does not reset that history. Use a preparation receipt rather than inventing a RAS run ID for this pass.

The pass is complete when one valid report at the pinned revisions is recorded for every role alongside the plan review selection and any final-SHA testing-guidance provenance, lint and static checks pass on the resulting candidate, every substantive finding has a disposition, accepted fixes have passed their relevant checks, and no unresolved stop remains. Do not rerun this pass after its fixes, after RAS findings, or merely because the base advances; the existing RAS and exact-head rules govern subsequent review. After an authorized preparation-triggered re-audit, finish this pass against the revised contract and proceed to the initial RAS review; there is no source RAS run to verify. If the stop came before the reviewers were dispatched, finishing the pass means running the skill again from its first step. An already-started RAS loop resumes under its existing rules without inserting this pass retroactively.

## Repeat Test Reliability

In a full PR loop, run Test Reliability on the whole PR diff after every committed batch of corrections, including preparation fixes, docs-only polish, changes during review or verification and repairs after a failed check. Only Test Reliability can repeat independently. Keep the initial panel, RAS panel, timeouts, evidence limits and review rounds unchanged. One-shot RAS calls and workflows borrowing only disposition or replacement rules stay outside this procedure.

A valid report covers only the base and candidate it names. Once either changes, get a new report. The one exception is a base update whose review evidence carries forward under the [base-update rules](#when-the-default-branch-advances). If no report covers the whole current PR diff, one is due even when no corrections are pending.

1. **Pin the PR diff.** Use the current committed candidate and its merge base with the fetched target branch, so the range is always the whole PR. In the briefing, describe what changed since the last report, including any base change, conflict resolution or rewritten history.
2. **Dispatch.** Use the installed [repeat Test Reliability procedure](../preflight-code-review/SKILL.md#repeat-test-reliability) on those pins. Where verification is due, run both concurrently when possible on the same pushed head. Collect all required results before editing or advancing. If the pins cannot be established, the report is incomplete or the candidate no longer matches the pins, preserve the branch and evidence and stop through the invoking workflow's decision path.
3. **Resolve and record.** Independently [disposition](#finding-disposition) each specialist finding alongside any RAS results before editing. Apply the same scope, family, [approach stops](#approach-stops) and current phase's fix authority. Record both pins, report and guidance provenance, dispositions and resulting fixes in linked history. On resumption reuse a report that still covers the current pins. Record which findings were accepted, which were unique to the specialist and any added wait beyond concurrent work.

For an accepted correction, run focused checks, commit and run Test Reliability again, including after changes made for its own findings. During verification, push under the existing rules and verify the source review again on the changed head. Keep RAS verification scoped to its own accepted findings. Preparation has no source run. A specialist report never substitutes for RAS verification or authorizes another fresh RAS round.

## Review loop

The implementing agent does all fixing and judging; RAS is used only to supply review and verification evidence. Never hand fixing to an auto-fixer. Do not use `ras review-fix` or `ras review-loop`.

RAS findings, severities, `Fix First` labels, required actions, and verification judgments are evidence, not instructions. The implementing agent must inspect the code and accepted work contract before any edit. Review completion means the [evidence due through review](#validation-timing) has been supplied, the allowed fresh-review budget is complete, and no independently dispositioned `stop-for-decision` finding remains. A `defer` or `reject` finding does not hold the loop open merely because RAS called it blocking or verification reports it still open.

## Review briefing

RAS `--prompt` and `--prompt-file` replace the effective `review.prompt` for that run. Carry its applicable instructions into the briefing outside the quoted contract unless the operator explicitly supersedes them. Refer unresolved conflicts to the operator before launch.

Brief every review of an engineering contract with:

- Acceptance criteria quoted verbatim from the normative source.
- The supported input domain, representation owner, and universal/canonical-subset/example-level guarantee.
- Material artifact classes.
- Contract ceilings and non-goals, including named regressions that discharge a criterion.
- Relevant [repository testing contracts](#testing-contracts) and any sensitive-assertion premises from the shared [TDD handoff](IMPLEMENTATION-PRACTICES.md#tdd-handoff).
- The terminating evidence plan with [validation timing](#validation-timing) and its mutation, operational, platform, and review-round budgets.
- The [validation evidence and reviewer instructions](#validation-ownership) for this candidate.
- Whether the review is initial or replacement, plus settled findings and their linked run IDs and head SHAs.

Ask for contract-relevant behavioral failures inside the declared representation domain. Do not generically request alternate syntax spellings, concrete mutants, repeated hosted runs, platform cross-products, or recursive validation of verification aids unless the accepted contract owns and budgets that evidence.

### Testing contracts

Discover repository testing contracts via the repository's own pointer or `docs/testing/CONTRACTS.md` when present; operate normally when none exists. Treat accepted conditions separately from examples: product guarantees (including promised deadlines) determine legal outcomes, the approved change determines required evidence, stale guidance resolves against those sources, and material authority conflicts escalate through the invoking workflow's decision path.

### Validation ownership

The implementing agent owns routine validation, planned stress gates and final certification. In each preflight, initial, replacement and base-update review brief, give reviewers a concise record of the relevant commands, revisions tested and results. Identify checks still running, outstanding or delegated to CI. Distinguish pre-commit runs from results on the pinned candidate. Use the [validation schedule](#validation-timing) to identify when outstanding checks are due.

Preflight reviewers inspect the pinned diff and supplied evidence read-only. For every initial, replacement and base-update RAS review, put the following instructions in the operator prompt outside the quoted contract. Keep them in the source prompt because `ras verify` reuses it.

> During review and verification, the implementing agent owns the validation commands in the plan. Assess the evidence against the revision it covers. Leave routine checks to that agent, including checks still running or scheduled for a later stage. Independently trace suspected defects, construct counterexamples and run focused tests as needed. Run a full package suite, stress gate or repository-wide check only when a specific suspected defect requires it and narrower evidence cannot resolve it. Explain why and stay within the approved evidence budget.

### Findings and remedies

Include this guidance outside the quoted contract in engineering review and consideration prompts.

> For each proposed correction, identify the existing obligation, the reachable failure and its consequence. Separate optional improvements from violations. Flag complexity the candidate could remove while preserving its guarantees. When suggesting a remedy, consider simplification, reuse or a safe, visible refusal where the contract permits it. During verification, judge whether the accepted obligation is satisfied even if the implementation differs from the suggested remedy.

## Automated-fixer safety policy

Independent finding disposition must occur before review output becomes builder authority. Until RAS core represents `fix-now`, `defer`, `reject`, and `stop-for-decision` as first-class execution-gate dispositions, do not use `ras review-fix`, `ras review-loop`, PR-backed `ras implement`, or any mode that automatically feeds review findings back to a builder. Use the manual review phase below; when using `ras implement`, use local-only mode with automated review disabled.

## Finding disposition

Judge the observation and the proposed remedy separately. Before choosing `fix-now`, name what would remain broken without a change. Trace that obligation to the accepted contract, an applicable rule or existing behavior on the changed surface. A reviewer's proposed remedy cannot create an obligation.

Choose the simplest correction that fully satisfies that obligation. Consider removing unnecessary behavior, reusing an authoritative mechanism or enforcing the supported boundary. Automate the normal path. Make failures observable. Escalate exceptional ambiguity. For example, if a submission result is lost and the obligation is to avoid duplicates, stop and report the uncertainty. If automatic recovery is also required, stopping alone is insufficient.

Before editing, weigh the [design cost](DESIGN-COST.md#weigh-obligations-before-footprint) of the fixes together, including earlier rounds. Would you choose this design today for the original request? If the fixes collectively add state, retries or coordination, look for a simpler way to meet the same guarantees. Use `defer` for worthwhile optional improvements, `reject` for invented requirements and `stop-for-decision` when a required correction exceeds the approved boundary.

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

Finding-family policy: only after a finding is accepted as `fix-now`, translate it through `observed example → violated invariant → in-contract semantic sibling family → enforcement owner → regression evidence`. Sibling families are behaviorally distinct semantic cases, not alternate encodings accepted by an external parser. Apply the [contract-closure protocol](CONTRACT-CLOSURE.md) only when the accepted obligation has both a material failure consequence and multiple independently reachable paths or states that focused tests cannot reasonably cover. A fix is local only when the required semantic family fits the approved boundary and one central owner can enforce it. For accepted test-assumption fixes (a `fix-now` finding or an accepted in-scope failure fix), apply this same timing — examine related in-contract assumptions at the same owner only after accepting the fix, fix only confirmed in-scope broken siblings, and follow the remediation and testing-contract maintenance rules in [TDD handoff](IMPLEMENTATION-PRACTICES.md#tdd-handoff). Do not strengthen the contract, enumerate syntax aliases, recursively impose closure on evidence aids, or absorb adjacent families merely because the reviewer suggested them.

## Difficult accepted failures

For a `fix-now` finding or an in-scope local/CI failure whose cause remains unclear after initial inspection, load the installed `diagnosing-bugs` skill and use its reproduce, minimise, hypothesise, instrument, fix, and cleanup process. Straightforward failures can be handled directly. A rerun cannot explain a failure. Classify a CI failure first; an identified external infrastructure outage follows the existing rerun policy and does not require a product-code repro.

Apply the [testing-contract discovery and authority rule](#testing-contracts) so stale guidance never weakens a product guarantee or promised deadline. Prefer a controlled ordering at an approved seam over timing guesswork, and preserve the earliest useful error with sensitive values removed. After accepting a fix, follow the test-assumption sibling rule in [finding disposition](#finding-disposition).

Keep diagnosis inside the accepted contract, artifact classification, and evidence budget. The skill's suggested repetitions, fuzzing, or harnesses are options, not additional obligations: select only evidence admitted by that budget. If a useful repro or fix requires another seam, maintained aid, scope expansion, or unresolved authority, use the existing disposition and decision path before proceeding. `defer` and `reject` findings do not trigger diagnosis work. Preserve the precise-root history and existing approach stops, remove temporary instrumentation, and return to the interrupted preparation, RAS verification, or certification phase; diagnosis adds no fresh review round or automatic rerun.

## Approach stops

Stop immediately when a finding shows a handwritten scanner attempting to claim broad coverage over an open external language, schema, or protocol without an authoritative parser, validator, or mechanically enforced canonical subset. This representation mismatch is `stop-for-decision`; do not patch the reported syntax family first.

Before fixing an accepted `fix-now` set or continuing verification, compare each precise invariant and enforcement owner with all prior review and verification evidence for the PR. Two behaviorally distinct semantic counterexamples at the same invariant and owner are sufficient to stop and reconsider the representation or enforcement seam, whether review or verification found them. Alternate syntax encodings of the same semantic case do not count as distinct counterexamples.

Do not declare a repeated root until the side-by-side precise-root comparison in [contract closure](CONTRACT-CLOSURE.md#close-an-accepted-review-finding-as-a-family) names the exact invariant, concrete central enforcement seam, both semantic classes, and why the earlier accepted family had to cover the later case. A shared package, table, transaction helper, lifecycle, or broad authority concern is insufficient. If the comparison does not establish identity, do not trigger the automatic repeated-root stop; disposition the new finding independently and return any resulting `stop-for-decision` to the invoking workflow's decision branch.

Also stop when a finding has the `stop-for-decision` disposition or when the accepted fixes collectively require widening the approved boundary. Preserve the branch, record dispositions, review and verification run IDs, representation contract, and causal pattern, and run no further fix/verify/review cycle. Return control to the invoking skill's decision branch; if none exists, check with the operator.

## Bounded review algorithm

Every full PR review loop starts with the [code-review preparation pass](#code-review-preparation-pass). Complete it once before requesting the initial RAS review. On resumption, use the recorded preparation and review history to continue from the interrupted phase. Skip this entry step for one-shot `ras-review` or `ras-verify` requests and for workflows that reuse only the disposition or replacement rules.

The two initial checks below apply only to loops that ran preparation. Compare the resulting head SHA and target branch name from the preparation receipt. An advance on the same target follows the [base-update rules](#when-the-default-branch-advances). If either check fails or cannot be confirmed, stop and report the expected and observed head and target through the invoking workflow's decision path. Preserve the branch and review history without automatically repeating preparation or adding a review round.

Verification is scoped to the independently accepted findings from its source review. Independently disposition a new verification observation, but do not silently turn verification into a fresh review or expand the accepted evidence plan. A new observation that creates the second behaviorally distinct counterexample at the same invariant and owner triggers the approach stop immediately.

Decide the replacement review once, after disposing of the initial review, for its whole accepted `fix-now` set:

- No accepted `fix-now` findings: no replacement review.
- Every accepted fix is docs-only polish: apply the docs-only polish rule in the low/nit policy; no RAS verification or replacement review.
- Otherwise: fix, verify the accepted findings at the exact pushed head, then run one fully briefed replacement review. The size of the fixes does not change this.

The replacement review is the last ordinary review round. If that replacement finds a later new non-critical root, normally use `defer` or `stop-for-decision` rather than beginning another fix/verify/review cycle. Only a directly in-scope critical safety defect may override the review-round budget, and that override must be recorded explicitly. A [base-update review](#when-the-default-branch-advances) sits outside this budget.

When the invoking workflow requires review and verification wrapper skills, those skills are mandatory. The operation names in the pseudocode below are conceptual, not permission to invoke the RAS CLI directly. If a required wrapper skill is unavailable, stop and report the missing dependency rather than falling back to `ras review` or `ras verify`.

```text
RAS review after preparation:
  before initial dispatch, require the live PR head and target to match the preparation receipt
  obtain a fully briefed fresh review through the invoking workflow's required review skill
  before accepting the initial review, require its recorded head_sha and base_ref in the RAS context to match that same receipt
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
    run repeat Test Reliability alongside source verification at the exact pushed head
    collect all required results before editing or advancing
    independently disposition unresolved and new observations from each
    if a stop condition or repeated semantic root appears:
      STOP
    continue only for unresolved fix-now findings from the source review or accepted in-scope fix-now findings from repeat Test Reliability

  if this was the initial review:
    run one fully briefed replacement review
    disposition later new roots under the review-round budget
  else:
    done
```

Before replacement review or review completion, complete [repeat Test Reliability](#repeat-test-reliability) through the current head, including when no verification was due. Resolve uncovered changes in their originating phase. Keep the replacement decision tied to the initial RAS fix set.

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

Before certifying, confirm a valid [Test Reliability](#repeat-test-reliability) report covers the exact candidate, directly or through a base update that carries review evidence forward. If not, return to the review phase that owes it.

After bounded review, push the final candidate and verify the worktree is clean. Discover the target branch's live mode via [Merge path](#merge-path) before certifying; in `queue` mode, perform the pinned base assessment in [Queue mode](#queue-mode) first. Certify the exact pushed head and base under [validation timing](#validation-timing). Run `task preflight` when available or the repository's documented local equivalents and retain the receipt. Only when rule 3 preserves review after resolving [administrative documentation conflicts](#administrative-documentation-conflicts), use the focused certification below instead.

Before signing the receipt, [reconcile Go package coverage](#go-package-coverage) when required pre-merge CI skips Go tests. Apply the existing reuse rules for qualifying administrative documentation conflicts.

A changed candidate always requires a new receipt before readiness, admission or merge. In `direct` mode, a base advance also invalidates the old receipt. In `queue` mode, another PR landing on the target branch does not invalidate a certified receipt unless the PR branch itself is updated. A change to the PR's own content, in any file type, made outside the review loop's fix and verify steps also returns it to review first, except under the docs-only polish policy above; a base update follows [When the default branch advances](#when-the-default-branch-advances).

Hosted CI remains authoritative for clean-runner, operating-system, architecture, secret, and service boundaries that local execution cannot reproduce. A repository may split hosted CI into a fast pre-merge gate (`ci.yml`, such as `ci-required` plus an optional terminal `ci-health` job) and an asynchronous post-merge validation workflow on the default branch (such as `main-ci.yml`); pre-merge integration waits only on the required `ci-*` jobs declared for `ci.yml`, keeping asynchronous post-merge validation separate from pre-merge evidence and [closure receipts](#closure-receipt). Diagnose failed CI before deciding what happens next. Product tests, static analysis, races, nondeterministic repository tests, and reproducible tool failures return the PR to draft, implementation, review, and recertification. A same-head rerun (direct mode) is allowed only for a demonstrated external infrastructure failure; in queue mode, diagnose failures and escalate exceptional retries or ambiguous outcomes to the owner.

### Merge path

Every caller uses this single mode-dispatch contract; resolve the shared helper relative to the installed skill root as `<skill-base-dir>/../_shared/scripts/mq` (written `mq` below; requires only `gh`, `jq`, and `git`).

**Target explicitly:** Pass `--repo <owner>/<repo>`, naming the PR's own repository, to every `mq`, `gh pr`, and `gh run` command this protocol calls for. In commands that act on one PR, also name the PR. Examples may omit either for brevity; the commands you run include them, even inside the PR's checkout, because the tools choose different defaults: `mq` reads the checkout's `origin`, while `gh` honors `GH_REPO`.

**Reconcile an outstanding submission first:** A submission is outstanding when the PR was, or may have been, submitted to the queue and its final outcome has not been observed. Admission is not a final outcome. Before dispatching on mode, and whatever the live mode reads, follow [Outstanding queue submissions](#outstanding-queue-submissions).

Run `mq mode --base <target>`, where `<target>` is the PR's live `baseRefName` re-read for that check (omit `--base` only when it is the repository's default branch), before local certification, before every readiness change (`gh pr ready` or `gh pr ready --undo`), and in direct mode again as the final check immediately before `gh pr merge`, always applying the mode read last. That includes readiness changes called for by the exit-code, recovery, and base-update rules below: when the mode stops you, leave the PR's draft status unchanged. If the mode flips to `queue` after valid direct CI completed, issue zero `gh pr merge` commands and switch to [Queue mode](#queue-mode).

- `direct` (exit `0`) → follow [Direct mode](#direct-mode).
- `queue` (exit `0`) → follow [Queue mode](#queue-mode), strictly when `<target>` is the repository's default branch (`mq mode` reports `hold:` for `merge_queue` on a non-default target).
- `hold: <reason>` (exit `3`) → stop immediately with zero ready, enqueue, or merge mutations and report the exact line.
- Exit `20` (unreadable), exit `2` (usage/tooling), unreadable output, or missing `mq` → stop immediately and report; never fall back to legacy merge commands.

### Background watchers

When a ready PR waits only on hosted checks or the merge queue, start a background command that wakes the session when it exits, rather than asking the user to nudge the session. [Direct mode](#direct-mode) watches with `gh pr checks`; [Queue mode](#queue-mode) runs `mq enqueue`, then `mq wait`. This section is procedure, not authority: when an app or harness instruction forbids polling CI, start one only if the user's own instructions authorize it; otherwise report what the PR is waiting on and hand back.

- Keep at most one active watcher per PR head, across workers and coordinator.
- Let the watcher's completion wake you, in place of sleep loops, repeated manual `gh` reads, harness monitor tools (such as Monitor), scheduled wakeups (such as ScheduleWakeup), or cron.
- Where the harness lets you set a background command's lifetime, cover the helper's polling window, or use the longest supported lifetime. `mq enqueue` polls for up to 180 minutes; `mq wait` has no overall limit, so a lifetime that ends first leaves an [outstanding queue submission](#outstanding-queue-submissions). Leave RAS timeouts unchanged.
- Preserve the completion notification, and preserve or print the exit status. `mq` is quiet while polling and reports its result on stdout and stderr, so leave both unredirected.

### Direct mode

Applies when `mq mode` reads `direct`. Mark the PR ready (`gh pr ready`) only when local certification passes and its head is still the live PR head. Under the portfolio CI standard the required workflow runs on `pull_request` and skips drafts, so `gh pr ready` is the request for hosted CI: it starts the required `ci-*` jobs on the exact live head. Wait until the latest `ci` run started after marking the PR ready (or by a later push) on the exact live head has completed with conclusion `success` and every required `ci-*` job in it reports `success` rather than `skipped` (`gh run list --workflow ci.yml --commit <head> --json databaseId,createdAt,status,conclusion`, then `gh run view <id> --json jobs`). A draft-phase `skipped` check is never merge evidence.

**Watching hosted checks:** Once the PR is ready and waits only on hosted checks, run this as its [background watcher](#background-watchers):

```bash
gh pr checks <pr> --repo <owner>/<repo> --watch --interval 120 > /dev/null 2>&1; echo "checks watcher finished, exit $?"
```

The watcher's exit is a wake-up, not evidence. On each exit, re-read the PR's live state, draft status, head, and target, then `mq mode --base <target>`, and redispatch if the mode is no longer `direct`. Still in `direct` mode, read the check state once for the exact live head:

- Required checks pending or not yet observed: start a replacement watcher while the PR is still open and ready. Draft-phase skipped checks can end a watch before the post-ready run registers.
- Required checks failed: diagnose the failure.
- Required checks succeeded: merge only when every review, verification, and validation obligation in this protocol is complete, including the recorded review decision for any base update, the certified base is still the live target tip, and the pre-merge checks below pass.

Confirm the head has not moved (`gh pr view --json headRefOid,baseRefName,mergeable`), wait for `mergeable: MERGEABLE` if GitHub reports `UNKNOWN` right after a push, and check any declared [post-merge CI health](#post-merge-ci-health-opt-in). Immediately before merging, perform the final dispatch check: re-read live `headRefOid`, `baseRefName`, and `mq mode --base <target>`. If the head, target, or mode changed, redispatch under the mode read last (issuing zero `gh pr merge` commands on `queue`, `hold:`, or error); only when head, target, and `direct` mode remain unchanged, merge with `gh pr merge --squash --match-head-commit <head>`. Retargeting a PR invalidates prior hosted CI evidence in every mode (retargeting starts no new workflow run): convert an already-ready PR to draft (`gh pr ready --undo`), reassess against the new target, complete applicable certification, and run a fresh ready cycle (`gh pr ready`) so full CI succeeds on the new target before merging. If the default branch advances, GitHub blocks the merge until the branch is updated per [When the default branch advances](#when-the-default-branch-advances), which re-certifies and re-runs CI.

**Direct-mode merge turns:** In repositories with an active direct-mode merge coordinator (such as GridCast direct operation or an owner-announced rollback turn owner), merges stay serialized one at a time under the turn owner the repository owner names, requested through the channel named in that coordination or rollback announcement; an agent that cannot reach the turn owner directly asks the repository owner to relay the request. Standalone repositories without a merge coordinator need no merge turn.

### Queue mode

Applies when `mq mode` reads `queue` on the repository's default branch. GitHub is the sole authoritative repository-wide merge coordinator and state store: standalone and orchestrator-managed workers across Codex, Claude Code, Antigravity, and future harnesses execute this identical protocol independently against GitHub. Guiding principle: automate the normal path, make failures observable, escalate exceptional ambiguity. Never run `gh pr merge`, `--admin`, or `gh run rerun` on a queue run, and keep repository auto-merge off.

**Initial base assessment (before queue certification):** Pin the live target tip, compare it with the base the review covered, run `git merge-tree --write-tree <pinned-live-tip> <head>`, and apply the contract decision in [When the default branch advances](#when-the-default-branch-advances) for the commits between the reviewed base and the pinned tip. When the merge tree is clean and no intervening commit changes an interface or contract the PR relies on, keep the head without rebasing, complete local certification against that pinned tip, and pass that pinned tip as `--assessed-base` to `mq enqueue`; otherwise update the branch and follow the base-update review and certification path.

**Ready, PR-body check, and admission with `mq enqueue`:** After local certification passes, re-run `mq mode --base <target>`, confirm `closingIssuesReferences` contains no receipt-dependent issue (rewriting to `Refs #N` and re-reading until absent per [Structure](#structure)), mark the PR ready (`gh pr ready`), and run `mq enqueue <pr> --head <certified-sha> --assessed-base <pinned-sha>` as a [background command](#background-watchers) (adding `--checkout <dir>` if outside the checkout). `mq enqueue` waits for real post-ready `pull_request` required checks on `<certified-sha>`, evaluates any repository-declared trusted-base `scripts/main-ci-health.sh` at `--assessed-base`, reconfirms the live target tip and PR head, and calls `enqueuePullRequest(expectedHeadOid: <certified-sha>)` at most once. Act on `mq enqueue`'s exit code:

- `0` (`admitted`): immediately start the single background `mq wait <pr> --head <certified-sha>` watcher.
- `12` (`head-changed`): convert the PR to draft (`gh pr ready --undo`), assess and certify the new head, mark ready (`gh pr ready`), and run `mq enqueue` again.
- `14` (`base-moved <tip>`): run `git merge-tree --write-tree` and the base-update contract decision against the reported tip; if clean with no contract change, re-run `mq enqueue` with the new `--assessed-base`; otherwise convert to draft (`gh pr ready --undo`), update the branch per [When the default branch advances](#when-the-default-branch-advances), recertify, and mark ready.
- `15` (`refused`): inspect the printed reason: on `mode direct`, switch to [Direct mode](#direct-mode); on `not-ready-on-head`, cycle `gh pr ready --undo` then `gh pr ready` on the certified head; on `pr-checks-failed`, diagnose the PR run; on health refusal, hold admission and report the health output and linked incident per [Post-merge CI health](#post-merge-ci-health-opt-in); on `already-queued` or any other refusal, report the precondition and escalate rather than retrying blindly.
- `20` (`uncertain` or unreadable): **never automatically resubmit** merely because a later read shows the PR unqueued; stop and report the live GitHub state to the owner.
- `2` (usage or local tooling failure): stop and report.

**Observing with `mq wait`:** Allow at most one active watcher per `(repo, pr, head)` (`mq wait` enforces a local atomic PID lock and exits `20` without polling if another local watcher is alive). Never publish local paths, PIDs, raw session IDs, or review-tool state in GitHub PR comments. Act on `mq wait`'s exit code:

- `0` (`merged`): closure evidence is verified on GitHub (`landed` SHA, `run`, `url`); proceed to post-merge closure per [Closure receipt](#closure-receipt).
- `10` (`removed`): inspect the printed `reason` (`failed_checks` or `merge_conflict`) and `url`: a product, test, lint, race, or nondeterministic repository test failure returns the PR to draft (`gh pr ready --undo`), then through implementation, review, and recertification; a `merge_conflict` converts to draft for a certification-phase base update; a `ci-health` red-trunk ejection or suspected infrastructure flake stops and reports the run URL to the owner rather than re-enqueueing automatically.
- `16` (`withdrawn`): human dequeue — stop and wait for the owner's direction.
- `11` (`closed`): the PR closed without merging; stop with no merge closure.
- `12` (`head-changed`): convert to draft (`gh pr ready --undo`), assess and certify the new head, and mark ready.
- `13` (`merged-unverified`): stop immediately, leave child issues, live labels, tracker, journal, OmniFocus, and successor dispatch untouched (any committed frontier prediction that landed remains provisional only), and report the evidence to the owner.
- `20` (`indeterminate` or active-watcher lock refusal) or `2` (usage/tooling): stop, withhold closure, and report to the owner.

#### Outstanding queue submissions

This applies in every merge mode and to whichever session now owns the PR, including an explicit replacement session. How the result was lost does not matter: a killed or timed-out command (such as exit `130` or `143`), a session that ended during or between `mq enqueue` and `mq wait`, or a rollback to `direct` mode. An explicit exit `20` is different: follow its stop-and-report rule above.

Reconciling only observes; it never changes the PR or submits it. Preserve a watcher that is still active. Otherwise confirm the prior operation has stopped, then run `mq status <pr> --head <certified-sha>` once and act on its `state`:

- `queued` or `merged` at the exact certified head: run `mq wait <pr> --head <certified-sha>` to resume watching or verify closure.
- `closed`: stop with no merge closure.
- `head-changed` with a non-null `landed_sha`: the PR landed at a different head. Handle it as `13` (`merged-unverified`) with the mismatch evidence, and do not convert to draft.
- `head-changed` with a null `landed_sha`: once the PR is confirmed open, the old submission is no longer outstanding. Return to [Merge path](#merge-path) with the new head as a changed candidate. Unless the live mode stops you, convert the PR to draft (`gh pr ready --undo`), complete the review and certification that mode requires, then mark it ready again.
- `open-unqueued` (including after an interrupted `enqueue`, removal, or withdrawal), or ambiguous or unreadable state: **do not auto-resubmit** — report live GitHub state and escalate to the owner.

### Closure receipt

Journal accounts, deferred-finding revalidation, explicit child issue closure (when `Refs #N` was used), effective successor readiness/frontier activation, and tracker or OmniFocus updates require a verified closure receipt; none may run on `merged-unverified`, `indeterminate`, or a `hold:` line.

- **Queue mode:** `mq wait <pr> --head <certified-sha>` exit `0` (`merged`), confirming directly from live GitHub state: exact certified `headRefOid`, expected target branch, landed `mergeCommit.oid` ancestry (`compare/<landed>...<target>` is `identical` or `ahead`, allowing subsequent merges on the target), exactly one matching `.github/workflows/ci.yml` `merge_group` run on the landed commit, attempt 1 `completed`/`success` with every required `ci-*` job (and its required task/health step, never `skipped` or `Placeholder`) completing at or before `mergedAt`, and no pre-merge rerun (`attempt >= 2` started after `mergedAt` is ignored and cannot retroactively rescue a failed or missing attempt 1; any pre-merge rerun escalates as `merged-unverified`). Asynchronous post-merge validation (such as `main-ci.yml`) remains separate and never substitutes for pre-merge evidence.
- **Direct mode:** exact-head local certification receipt, post-ready `ci.yml` run with `success` on every required `ci-*` job (never `skipped`), pre-merge post-merge-CI health verdict (when declared), and squash-merge landed commit reachable from the target branch.

### Post-merge CI health (opt-in)

When a repository declares a **post-merge CI health query** (conventionally executable `scripts/main-ci-health.sh` at the trusted base revision, returning JSON with `state` in `green`, `pending`, `red`, or `unknown`, `main_sha`, `authoritative_run_id`, optional `incident.number`, and optional `authorized_recovery: true`, exiting `0` on `green`/`pending` or authorized recovery, `1` on unauthorized `red`, `2` on unauthorized `unknown`) and optionally a **verified base ref**, this contract applies consistently across direct-mode pre-merge, queue admission, and terminal `ci-health` verification. Repositories without `ci-health` or `scripts/main-ci-health.sh` skip it with no behavior change.

- **Verdicts:** `green` and `pending` allow unrelated work to proceed. `red` and `unknown` hold unrelated merges and new unrelated queue admissions; report the health output and linked incident if present. Only a targeted fix-forward or revert PR resolving that failure (or an explicit owner-authorized override) may land while health is `red` or `unknown`.
- **Recovery authorization (operator-only):** Because repository agents authenticate as the repository owner (`the-sarge`), **agents are strictly prohibited from creating recovery authorization comments (`<!-- mq-health-recovery:v1 ... -->`) without Josh's specific authorization for that exact recovery.** When Josh authorizes a recovery PR for a `red` trunk, the authorization is an **unedited GraphQL PR comment** (`lastEditedAt == null`, `author.__typename == "User"`, `author.login` matching the repository owner or explicitly configured `MQ_HEALTH_AUTH_LOGIN`) using the single canonical marker `<!-- mq-health-recovery:v1 pr=<N> head=<40-hex> incident=<N> run=<id> -->` bound to the recovery PR, exact certified head SHA, open incident issue number, and failing authoritative run ID. Any edit to the comment, new push to the PR, different incident, or newer failing authoritative run under the same incident invalidates it automatically. Every eligible verdict (`green`, `pending`, and authorized `red`) must report a 40-hex `main_sha` matching the assessed and confirmed target tip; `unknown` states escalate to the operator and are never admitted automatically unless a separately approved base-binding recovery contract is defined.
- **Health invocation interface (all four contexts):** Repository health code (`scripts/main-ci-health.sh`) owns comment evaluation, its own execution deadline, and safe diagnostic generation (emitting actionable diagnostics outside raw sensitive output / in structured `reason`); the shared `mq` helper consumes the documented JSON result and surfaces actionable diagnostics without imposing an arbitrary extra timeout. Repository health code applies identical recovery-binding semantics across all four execution contexts without relying on `.git` metadata or candidate files: (1) **queue admission (`mq enqueue`)** extracts `--assessed-base` with `git --no-replace-objects archive` into a temporary directory (no `.git`) and invokes `./scripts/main-ci-health.sh` with `GITHUB_REPOSITORY`, `MQ_PR`, `MQ_HEAD_SHA`, and `MQ_BASE_SHA`; (2) **direct-mode pre-merge** extracts the confirmed target tip the same way (`git --no-replace-objects archive <base> | tar -x -C <tmp>`) and runs `./scripts/main-ci-health.sh` with the same four environment variables immediately before `gh pr merge` (keeping existing serialized merge turns and exact-head recertification rules unchanged); (3) **GitHub Actions `pull_request` `ci-health`** checks out the branch-qualified trusted default branch (`refs/heads/<default_branch>` via the supported output-capable `actions/checkout` pin and a unique non-reserved step `id`, emitting that single resolved commit SHA in `steps.<id>.outputs.commit`, or legacy `github.event.pull_request.base.sha` in direct-only workflows) and reads `github.repository`, `github.event.pull_request.number`, `github.event.pull_request.head.sha`, and that resolved immutable SHA as `MQ_BASE_SHA`; and (4) **GitHub Actions `merge_group` `ci-health`** validates `github.event.merge_group.base_sha` as an exact 40-hex SHA in a pre-checkout `Validate trusted base` step before checking out `github.event.merge_group.base_sha` (failing closed via a git-illegal sentinel if missing, never falling back to `pull_request` or empty `ref`), passes that same `github.event.merge_group.base_sha` as `MQ_BASE_SHA`, and resolves PR `#N` and `headRefOid` from live `mergeQueueEntry.headCommit.oid == github.event.merge_group.head_sha`.
- **Queue mode:** `mq enqueue` preflights local checkout and trusted-base object availability before polling, runs the repository's trusted-base `scripts/main-ci-health.sh` from `--assessed-base` after post-ready `pull_request` checks pass (callers cannot omit or substitute another command), and unconditionally reconfirms the live target tip, health `main_sha`, PR head, open-PR uniqueness, and ready cycle immediately before calling `enqueuePullRequest`. Inside `merge_group`, a separate terminal `ci-health` job (`needs:` all other required `ci-*` jobs, checking out the trusted base SHA on its own clean runner) runs after integration checks succeed to catch any trunk failure that occurred while queued or during integration. If `ci-health` fails and ejects an unrelated queued PR, `mq wait` exits `10` with the run URL and the agent escalates to the owner rather than re-enqueueing automatically. Because GitHub Actions has no synchronous pre-merge webhook, any `green`/`pending` → `red`/`unknown` transition in the residual platform window between `ci-health` completing and `MergedEvent` is mitigated post-merge by coalesced validation and incident reporting.
- **Verified base ref (optional):** discover any repository-declared verified base ref from repository documentation or documented health query output, and resolve its revision when available; never invent a fallback ref when none is declared or reported. During a `red` or `unknown` hold, unaffected new work may start from that verified base ref while in-flight work finishes in draft, then reconcile onto the recovered default branch before review and merge under the repository's existing preparation and mode-specific certification rules (starting from a verified base ref does not promise continuous isolation once preparation fetches the default branch tip).
- **Automated-incident OmniFocus exclusion:** when a repository declares an OmniFocus exclusion scoped narrowly to automatically managed CI incident issues, omit those automated incident issues from OmniFocus mirroring (both orchestrated and standalone); ordinary follow-up issues created from them retain normal OmniFocus updates.

### When the default branch advances

Update the branch (rebase or merge, as the repository does) only in one of two phases:

- **Preparation:** at the start of the [code-review preparation pass](#code-review-preparation-pass), before it pins the candidate. This update may happen while you are queued for a direct-mode merge turn. Choose an update method allowed by the repository and the invoking workflow. If it requires an unauthorized force-push, stop before rewriting history. Push the update using `--force-with-lease` for authorized rewrites and rerun the focused checks. No base-update review is owed, even when the update needed conflict resolution, because the preparation pass and then the initial RAS review both review the updated head.
- **Certification:** when you are about to certify and integrate. In direct mode where a coordinator grants merge turns, finish review, fixes, verification, and any owed replacement review while queued; update the branch and start local certification only once you hold the turn. In `queue` mode, assess intervening commits with `git merge-tree --write-tree` per [Queue mode](#queue-mode) without rebasing unless a conflict, PR-content edit, or contract change requires a branch update; a clean, non-contract advance records the new `--assessed-base` and carries the reviewed head forward without rebasing.

For both the initial queue assessment and an `mq enqueue` exit 14, check whether intervening changes preserve test assumptions before carrying coverage forward. When required pre-merge CI skips Go tests, reassess [Go package coverage](#go-package-coverage) against the prospective merge tree, including new callers or tests in previously covered packages. If the head cannot exercise the required tests or a receipt being reused no longer covers them, treat that gap as a testing contract change and follow the branch-update and recertification path below. For example, a clean merge can still omit a test from discovery. Treat invalidated assumptions as a change to the testing contract under rule 2 and follow the existing branch-update path. If impact cannot be established, use the existing decision path. Keep coverage for unrelated advances without dispatching a same-head comparison.

After a certification-phase update (or when assessing an intervening base advance in `queue` mode), decide review once, in this order:

1. If the update needed conflict resolution or edits to the PR, run one review of the updated head unless the only edits resolved [administrative documentation conflicts](#administrative-documentation-conflicts). For a qualifying resolution, continue to rule 2.
2. Otherwise, if the new base changes an interface or contract the PR relies on, or you have another specific reason a reviewer must judge the new base against this PR, record the reason and run one review of the updated head.
3. Otherwise, run no review. The review and verification evidence carries forward. Touching the same files is not by itself a reason.

When a base-update review is owed, include the [standard review briefing](#review-briefing) plus the base change, the conflict resolution or recorded reason, and the PR's review history. This review sits outside the ordinary review budget and does not restart the initial-plus-replacement sequence: disposition its findings, fix accepted `fix-now` findings and verify them at the exact pushed head unless every one is docs-only polish, run no further review, and apply stops as usual. If, after rule 3 carried the evidence forward, you discover another required edit, reassess the entire update from rule 1. Any unrelated edit is a candidate change.

After a certification-phase branch update (converting an already-ready PR to draft via `gh pr ready --undo` before pushing in `queue` mode so a fresh `ReadyForReviewEvent` follows the new head), certify the updated head locally and require a successful post-ready `ci` run on it before merging with `--match-head-commit` (in [Direct mode](#direct-mode)) or admitting the new head with `mq enqueue` (in [Queue mode](#queue-mode)). Record every base update in the PR's review history (and every queue base assessment): old and new base SHAs, reviewed and updated heads, conflicts (none, or the files), the phase, and the review decision with its reason.

### Administrative documentation conflicts

For an actual conflict during a certification-phase update on the same target, compare the reviewed and updated PR diffs against their respective bases. Inspect incoming commits, each conflict and the final resolution, including cleanly merged changes. Confirm that every edit beyond clean integration only reconciles existing administrative facts, such as progress markers, tracker links or release entries. Preserve both sides' applicable facts and the reviewed implementation. A Markdown extension alone proves nothing. Resolutions that change behavior, requirements, acceptance criteria, instructions, tests, executable inputs or validation obligations never qualify. If the resolution is mixed or uncertain, use ordinary review and certification.

Use focused certification only if rule 3 carries review forward for such a resolution. Otherwise follow the ordinary certification rules.

- Run the documentation checks on the new head (at least `git diff --check` against the new base) and confirm the reconciled facts. Record the resolution and why the incoming changes leave the reviewed work valid.
- Reuse only completed, passing results for the same obligation and configuration whose inputs and coverage are demonstrably unchanged from the actual tested revision. Include incoming code, dependencies, test fixtures and affected consumers in that assessment. Run every affected, missing, failed, interrupted or uncertain check and any check explicitly required on the new head. Honor explicit fresh-run requirements, including mandatory whole-suite commands. Resolve any failures before certifying.
- Record a new receipt for the exact updated head and base, listing fresh checks and linking each reused result to its original head, base, command, configuration and reason it still applies. Never carry forward hosted checks. Follow the usual ready, CI, health and merge rules.
