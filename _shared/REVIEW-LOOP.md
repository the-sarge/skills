# Review Loop Protocol

This shared protocol owns finding disposition, finding-family classification, precise-root history checks, evidence and review budgets, low/nit handling, and the manual review/fix/verify loop. It is the only review-loop protocol: every repository follows its loop rules as written. Its second half, [certification and merge](MERGE-PATH.md), owns local certification, hosted CI, merge modes, base updates, post-merge CI health and closure. Read that file before a preparation base update, when you reach certification, when the base advances after preparation, or when a queue submission may be outstanding. A review-only workflow that meets none of those conditions finishes without it.

Repositories supply **facts**: the certification command (`task preflight` when present, otherwise the repository's documented local equivalents), CI workflow and required job names, any declared post-merge CI health query, verified base ref, and automated-incident OmniFocus exclusion, validation guides, and PR-body and journal conventions. Follow repository documents for those facts wherever they live, including an existing `docs/REVIEW-LOOP.md`. For loop rules (when to review, verify, certify, mark ready, merge, or re-review, and their budgets), this protocol and its merge half govern. A repository changes a loop rule only through a `Review-loop exception:` entry in its `AGENTS.md` that names the shared rule it replaces (quote or link it) and why; an exception takes effect once merged and never waives the obligations of the change that adds it. A reference to a repository review-loop or contract-closure file that no longer exists means [this protocol](REVIEW-LOOP.md) and [contract closure](CONTRACT-CLOSURE.md).

## Structure

- **Target GitHub explicitly:** pass `--repo <owner>/<repo>`, naming the PR's own repository, to every `gh pr` and `gh run` command, and name the PR in commands that act on one, even inside its checkout, because `gh` honors `GH_REPO`. Examples may omit either for brevity. [Merge path](MERGE-PATH.md#merge-path) extends the same rule to `mq`.
- Do the work in a branch, divided into multiple PRs if needed, using TDD where appropriate. Open every PR as a draft (`gh pr create --draft`); the required CI workflow skips drafts, so no `ci-*` job runs during the draft phase (the workflow starts and every job is skipped).
- Give each PR a declared representation domain, guarantee level, artifact classification, terminating evidence plan, and review-round budget before review begins.
- When opening a PR whose issue closure depends on a verified [closure receipt](MERGE-PATH.md#closure-receipt) (such as an architecture slice child or any issue a caller closes only after verification), use `Refs #N` rather than auto-closing keywords in `queue` mode. Before launching `mq enqueue`, read the PR's `closingIssuesReferences`; if any such issue appears, edit the PR body to `Refs #N` and re-read until it no longer appears.

## Validation timing

Assign each planned check to the stage where its result is needed. Follow explicit user, repository and approved contract requirements, including any required earlier timing. When timing is unspecified, use these defaults even if the plan lists all commands together under “Validation”.

- **Before RAS**, run the agreed characterization and focused behavior tests, including affected consumers, tags and concurrency paths. Complete required formatting, vet, lint and static checks during implementation and preparation.
- **During review**, run focused regressions for accepted fixes and any checks required for that review or verification. Carry checks scheduled for later stages forward as pending.
- **At final local certification**, follow the focused certification rules for qualifying [administrative documentation conflicts](MERGE-PATH.md#administrative-documentation-conflicts), including when to reuse results from a previous head. For all other candidates, run planned package-wide and repository-wide suites and stress gates on the final candidate. Count a suite covered by the certification command once. Reuse a separate earlier suite result only if it satisfies the same obligation on the identical head, base and configuration and no final rerun is required. On this ordinary path, always run the repository's final certification and every planned final stress gate.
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
4. Push the final candidate, discover the target branch's live mode via [Merge path](MERGE-PATH.md#merge-path), and complete [exact-head local certification](MERGE-PATH.md#exact-head-local-certification-and-hosted-ci), including the remaining planned local checks.
5. Follow the mode-specific path in [Merge path](MERGE-PATH.md#merge-path) ([Direct mode](MERGE-PATH.md#direct-mode) or [Queue mode](MERGE-PATH.md#queue-mode)), verifying required pre-merge `ci-*` checks and checking any declared [post-merge CI health](MERGE-PATH.md#post-merge-ci-health-opt-in) as that path requires.
6. Complete integration only through that path — merging the exact live head in [Direct mode](MERGE-PATH.md#direct-mode) or following `mq wait` to `merged` in [Queue mode](MERGE-PATH.md#queue-mode) — until you hold a verified [closure receipt](MERGE-PATH.md#closure-receipt).
7. **Only after that merge is on the default branch and backed by a verified [closure receipt](MERGE-PATH.md#closure-receipt)**, record the completion account with the [`dev-journal`](../dev-journal/SKILL.md) skill without RAS. **NEVER draft or reserve the journal account before the main work has merged.** That skill defines journal completion and journal-pending.
8. Revalidate every pending `defer` against the merged head, then update OmniFocus: complete the relevant task and file the surviving follow-ups, honoring any declared [automated-incident OmniFocus exclusion](MERGE-PATH.md#post-merge-ci-health-opt-in). See [deferred-finding revalidation](#deferred-finding-revalidation).

## Code-review preparation pass

Complete one preparation pass with the installed [`preflight-code-review`](../preflight-code-review/SKILL.md) skill after the intended implementation and focused checks are complete, before the first RAS review. Its reviewers each read one pinned diff in parallel, with the skill owning dispatch and report completeness. Preparation consumes no RAS review round. Keep the full RAS panel and all review, verification, certification, CI, and merge requirements unchanged. If the skill is unavailable, stop before RAS and report the missing dependency.

1. Confirm the complete candidate is committed, including any required completion/frontier transitions. At entry, before any preparation update, reviewer dispatch or push, read the PR's live `headRefOid` and `baseRefName` together and require the local starting commit to equal that head. On mismatch or missing evidence, preserve the checkout, report both revisions and stop through the invoking workflow's decision path.
   - **Inputs.** Use the exact accepted contract behind the [review briefing](#review-briefing) as the Spec authority. A thin child issue, commit message, or neighboring slice is not a substitute. Supply the contract, briefing, preservation requirements, approved scope, PR body and live target branch. Record the target name alongside the pinned base SHA.
   - **Updates.** If the candidate lacks the fetched target tip, update the branch (rebase or merge, as the repository does) before pinning it. This update may happen while you are queued for a direct-mode merge turn. Choose an update method allowed by the repository and the invoking workflow. If it requires an unauthorized force-push, stop before rewriting history. Before pushing, check live readiness and apply the [base-update draft rule](MERGE-PATH.md#when-the-default-branch-advances), even in review-only runs. Stop if the necessary readiness change is unauthorized or unconfirmed. Push the update using `--force-with-lease` for authorized rewrites and rerun the focused checks. No base-update review is owed, even when the update needed conflict resolution, because this pass and then the initial RAS review both review the updated head. Record the update in the PR's review history: old and new base SHAs, reviewed and updated heads, conflicts (none, or the files), the phase, and the review decision with its reason. Respect the caller's edit and push permissions. Publish only authorized base updates and accepted fixes derived from the confirmed starting head. Before each push, require the original target and the last confirmed remote head (initially the starting head, then the last push from this pass). Stop and report any drift or missing evidence.
2. If the skill reports an incomplete preparation pass (such as a missing, duplicate, or wrong-head report for any role), stop before RAS and route that condition to the invoking workflow's existing decision branch. Once the skill has returned one valid report at the pinned revisions for each role, keep them separate and attach a disposition to each substantive finding under [finding disposition](#finding-disposition) before editing. Documented requirements and code-smell heuristics remain distinct; a heuristic alone does not authorize a refactor. Translate each accepted `fix-now` through the finding-family policy below and fix every in-contract sibling site the report marks broken once you have confirmed it is broken, not only the reported instance. When a `reject` rests on judging the code safe, record the counterexample that was ruled out. Apply contract closure only to accepted `fix-now` findings, and apply the existing representation, precise-root, and boundary stops throughout. Route any stop to the invoking workflow's existing decision branch before starting RAS.
3. Fix only accepted in-contract findings. As implementer, compare the corrections with the reviewer-pinned candidate. For each behaviour change, trace newly affected consumers, fixtures and assumptions, including unchanged tests. For example, an extra clock read can exhaust a scripted sequence. Identify which earlier results still apply and run the relevant tests and checks within the existing evidence budget and validation schedule, including the lint the skill ran. Resolve any resulting substantive failure through the same disposition and stop rules. Record the reviewed SHAs, contract revision, the plan review selection, any supplied testing-guidance provenance at the final pinned candidate SHA, each report with its finding count and worst finding, dispositions, fixes, and validation in linked review history. Distinguish findings on the original candidate from failures introduced by corrections. Preserve useful deferred findings for post-merge revalidation. Neither `defer` nor `reject` requires a fix to finish this pass.
4. Commit accepted preparation fixes and [run Test Reliability on them](#repeat-test-reliability) before publishing the resulting candidate. Push under step 1. With no changes, confirm the head remains live without pushing. Record the resulting local commit SHA in the preparation receipt alongside the original reviewer-pinned SHA. After any preparation base update or corrective commit, confirm that every check due before RAS still covers this candidate and base. Rerun invalidated checks and complete any missing ones before dispatch. Retain valid results and leave later checks pending. Include the preparation receipt and relevant settled findings in the initial RAS briefing. Carry preparation findings into the precise invariant-and-owner history comparison; starting RAS does not reset that history. Use a preparation receipt rather than inventing a RAS run ID for this pass.

The pass is complete when one valid report at the pinned revisions is recorded for every role alongside the plan review selection and any final-SHA testing-guidance provenance, lint and static checks pass on the resulting candidate, every substantive finding has a disposition, accepted fixes have passed their relevant checks, and no unresolved stop remains. Do not rerun this pass after its fixes, after RAS findings, or merely because the base advances; the existing RAS and exact-head rules govern subsequent review. After an authorized preparation-triggered re-audit with valid reports, check coverage against the verified revision without repeating dispatch, then finish this pass against the revised contract and proceed to the initial RAS review; there is no source RAS run to verify. If the stop came before the reviewers were dispatched, finishing the pass means running the skill again from its first step. An already-started RAS loop resumes under its existing rules without inserting this pass retroactively.

## Repeat Test Reliability

In a full PR loop, run Test Reliability on the whole PR diff after every committed batch of corrections, including preparation fixes, docs-only polish, changes during review or verification and repairs after a failed check. Only Test Reliability can repeat independently. Keep the initial panel, RAS panel, timeouts, evidence limits and review rounds unchanged. One-shot RAS calls and workflows borrowing only disposition or replacement rules stay outside this procedure.

A valid report covers only the base and candidate it names. Once either changes, get a new report. The one exception is a base update whose review evidence carries forward under the [base-update rules](MERGE-PATH.md#when-the-default-branch-advances). If no report covers the whole current PR diff, one is due even when no corrections are pending.

1. **Pin the PR diff.** Use the current committed candidate and its merge base with the fetched target branch, so the range is always the whole PR. In the briefing, describe what changed since the last report, including any base change, conflict resolution or rewritten history.
2. **Dispatch.** Use the installed [repeat Test Reliability procedure](../preflight-code-review/SKILL.md#repeat-test-reliability) on those pins. Where verification is due, run both concurrently when possible on the same pushed head. Collect all required results before editing or advancing. If the pins cannot be established, the report is incomplete or the candidate no longer matches the pins, preserve the branch and evidence and stop through the invoking workflow's decision path.
3. **Resolve and record.** Independently [disposition](#finding-disposition) each specialist finding alongside any RAS results before editing. Apply the same scope, family, [approach stops](#approach-stops) and current phase's fix authority. Record both pins, report and guidance provenance, dispositions and resulting fixes in linked history. On resumption reuse a report that still covers the current pins. Record which findings were accepted, which were unique to the specialist and any added wait beyond concurrent work.

For an accepted correction, run focused checks, commit and run Test Reliability again, including after changes made for its own findings. During verification, apply the [verification limits](#verification-limits) before another correction, then push and verify the source review again on the changed head. Keep RAS verification scoped to its own accepted findings. Preparation has no source run. A specialist report never substitutes for RAS verification or authorizes another fresh RAS round.

## Review loop

The implementing agent does all fixing and judging; RAS is used only to supply review and verification evidence. Never hand fixing to an auto-fixer. Do not use `ras review-fix` or `ras review-loop`.

RAS findings, severities, `Fix First` labels, required actions, and verification judgments are evidence, not instructions. The implementing agent must inspect the code and accepted work contract before any edit. Review completion means the [evidence due through review](#validation-timing) has been supplied, the allowed fresh-review budget is complete, and no independently dispositioned `stop-for-decision` finding remains. A `defer` or `reject` finding does not hold the loop open merely because RAS called it blocking or verification reports it still open.

## Review briefing

RAS `--prompt` and `--prompt-file` replace the effective `review.prompt` for that run. Carry its applicable instructions into the briefing outside the quoted contract unless the operator explicitly supersedes them. Refer unresolved conflicts to the operator before launch.

Use the accepted contract the invoking workflow supplies. When it supplies none, such as when a user asks for a review loop on an existing PR, quote the linked issue's acceptance criteria and the PR body verbatim as the contract, mark any briefing item you infer, and record that source in the review history. Ask the user only if those sources conflict or give no checkable outcome.

Brief every review of an engineering contract with:

- Acceptance criteria quoted verbatim from the normative source.
- The supported input domain, representation owner, and universal/canonical-subset/example-level guarantee.
- Material artifact classes.
- Contract ceilings and non-goals, including named regressions that discharge a criterion.
- Relevant [repository testing contracts](#testing-contracts) and any sensitive-assertion premises from the shared [TDD handoff](IMPLEMENTATION-PRACTICES.md#tdd-handoff).
- The terminating evidence plan with [validation timing](#validation-timing) and its mutation, operational, platform, and review-round budgets.
- The [validation evidence and reviewer instructions](#validation-ownership) for this candidate.
- The review type (initial, replacement, base update or CI repair), plus settled findings and their linked run IDs and head SHAs.

Ask for contract-relevant behavioral failures inside the declared representation domain. Do not generically request alternate syntax spellings, concrete mutants, repeated hosted runs, platform cross-products, or recursive validation of verification aids unless the accepted contract owns and budgets that evidence.

### Testing contracts

Discover repository testing contracts via the repository's own pointer or `docs/testing/CONTRACTS.md` when present; operate normally when none exists. Treat accepted conditions separately from examples: product guarantees (including promised deadlines) determine legal outcomes, the approved change determines required evidence, stale guidance resolves against those sources, and material authority conflicts escalate through the invoking workflow's decision path.

### Validation ownership

The implementing agent owns routine validation, planned stress gates and final certification. In each preflight, initial, replacement, CI-repair and base-update review brief, give reviewers a concise record of the relevant commands, revisions tested and results. Identify checks still running, outstanding or delegated to CI. Distinguish pre-commit runs from results on the pinned candidate. Use the [validation schedule](#validation-timing) to identify when outstanding checks are due.

Preflight reviewers inspect the pinned diff and supplied evidence read-only. For every initial, replacement, CI-repair and base-update RAS review, put the following instructions in the operator prompt outside the quoted contract. Keep them in the source prompt because `ras verify` reuses it.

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

The two initial checks below apply only to loops that ran preparation. Compare the resulting head SHA and target branch name from the preparation receipt. An advance on the same target follows the [base-update rules](MERGE-PATH.md#when-the-default-branch-advances). If either check fails or cannot be confirmed, stop and report the expected and observed head and target through the invoking workflow's decision path. Preserve the branch and review history without automatically repeating preparation or adding a review round.

Verification is scoped to the independently accepted findings from its source review. Independently disposition a new verification observation, but do not silently turn verification into a fresh review or expand the accepted evidence plan. A new observation that creates the second behaviorally distinct counterexample at the same invariant and owner triggers the approach stop immediately.

Decide the replacement review once, after disposing of the initial review, for its whole accepted `fix-now` set:

- No accepted `fix-now` findings: no replacement review.
- Every accepted fix is docs-only polish: apply the docs-only polish rule in the low/nit policy; no RAS verification or replacement review. The skip covers RAS only; [repeat Test Reliability](#repeat-test-reliability) still applies.
- Otherwise: fix, verify the accepted findings at the exact pushed head, then run one fully briefed replacement review. The size of the fixes does not change this.

The replacement review is the last ordinary review round. Disposition its findings as usual. Fix its accepted `fix-now` findings, verify them at the exact pushed head unless every one is docs-only polish, then finish without a third review. A valid new root outside the accepted contract is `defer` or `stop-for-decision`. Only a directly in-scope critical safety defect may override the review-round budget, and that override must be recorded explicitly. A [base-update review](MERGE-PATH.md#when-the-default-branch-advances) sits outside this budget.

Run every RAS review through [`ras-review`](../ras-review/SKILL.md) and every RAS verification through [`ras-verify`](../ras-verify/SKILL.md), whichever workflow runs this loop. The operation names in the pseudocode below are conceptual, not permission to bypass those skills. If either is unavailable, stop and report the missing dependency rather than falling back to the RAS CLI.

A timed-out, terminated, failed or no-synthesis RAS review or verification is not clean. Stop, preserve the branch and report it. Never advance on partial output.

### Verification limits

Allow at most three verification rounds per source review, including replacement, base-update and CI-repair reviews. Count each `ras-verify` dispatch against its source, shared across all findings, including reverification after Test Reliability corrections. Record usage, run IDs, pushed heads and unresolved obligations in review history. Restore that history across pushes, mode changes, resumption and authorized redesign. Never reset the count or extend it automatically.

After each completed round, independently compare the remaining accepted source obligations with the previous set, starting with the accepted fixes. Compare behavior, ignoring changes to IDs, wording or commits. A strict subset shows progress. Stop on regression or reopening. Supported rejections and deferrals do not keep verification open. Finish when nothing remains and Test Reliability is satisfied.

If the first correction leaves a problem unresolved, diagnose it. Before trying one materially different in-scope alternative for that problem, record the cause, how the alternative differs, why it should work and the test that would show it. Stop if the same failure persists after that alternative, no justified correction remains, or the approach, scope or evidence limits must change. Earlier safety stops take precedence. On any stop, preserve the branch and evidence, report a recommendation and use the invoking workflow's decision path before further edits or RAS.

### Review procedure

```text
RAS review after preparation:
  before initial dispatch, require the live PR head and target to match the preparation receipt
  obtain a fully briefed fresh review through `ras-review`
  before accepting the initial review, require its recorded head_sha and base_ref in the RAS context to match that same receipt
  independently disposition every substantive finding
  if any finding is stop-for-decision:
    STOP, preserve the branch, and return to the invoking skill's decision branch
  if there are no fix-now findings:
    report defer/reject findings and apply the low/nit policy
    finish

  for each fix-now finding:
    derive the precise invariant, in-contract semantic sibling family, and enforcement owner
    apply contract closure only when both material-risk triggers are present
  compare the findings with all prior review and verification evidence
  if a representation mismatch, repeated semantic root, or boundary expansion appears:
    STOP, preserve the branch, and report the evidence
  if every fix-now finding is docs-only polish:
    apply the docs-only polish rule
    finish

  inner fix loop:
    check remaining verification allowance for this source before editing or dispatching
    batch all currently authorized corrections before verification, fixing each accepted in-contract semantic family at its enforcement owner
    run focused regressions for the fixes and any other checks due at this stage
    push the branch update
    verify the source review through `ras-verify` at the exact pushed head
    run repeat Test Reliability alongside source verification at the exact pushed head
    collect all required results before editing or advancing
    independently disposition unresolved and new observations from each
    if a stop condition or repeated semantic root appears:
      STOP
    if a required observation has no authorized correction path, STOP for a decision
    apply verification limits, including progress and alternative checks
    if required corrections remain after round three, STOP even with progress
    continue only for unresolved fix-now findings from the source review or accepted in-scope fix-now findings from repeat Test Reliability

  if this was the initial review:
    run one fully briefed replacement review and repeat from its dispositions
  else:
    finish

finish:
  complete repeat Test Reliability through the current head and resolve its findings
  push any accepted fix not yet on the PR
  confirm the live PR head and target branch are the ones that report covers, or STOP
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

## Merge path

Certification, hosted CI, merge, base-update and closure rules live in [MERGE-PATH.md](MERGE-PATH.md#merge-path). Continue there when one of the conditions at the top of this file applies, or when you came to this heading for merge, hosted-check or background-watcher instructions.
