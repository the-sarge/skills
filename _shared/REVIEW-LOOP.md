# Review Loop Protocol

This shared protocol owns finding disposition, finding-family classification, precise-root history checks, evidence and review budgets, low/nit handling, the manual review/fix/verify loop, certification order, hosted CI, merge, and base updates. It is the only review-loop protocol: every repository follows its loop rules as written.

Repositories supply **facts**: the certification command (`task preflight` when present, otherwise the repository's documented local equivalents), CI workflow and required job names, any declared post-merge CI health query, verified base ref, and automated-incident OmniFocus exclusion, validation guides, and PR-body and journal conventions. Follow repository documents for those facts wherever they live, including an existing `docs/REVIEW-LOOP.md`. For loop rules (when to review, verify, certify, mark ready, merge, or re-review, and their budgets), this protocol governs. A repository changes a loop rule only through a `Review-loop exception:` entry in its `AGENTS.md` that names the shared rule it replaces (quote or link it) and why; an exception takes effect once merged and never waives the obligations of the change that adds it. A reference to a repository review-loop or contract-closure file that no longer exists means [this protocol](REVIEW-LOOP.md) and [contract closure](CONTRACT-CLOSURE.md).

## Structure

- Do the work in a branch, divided into multiple PRs if needed, using TDD where appropriate. Open every PR as a draft (`gh pr create --draft`); the required CI workflow skips drafts, so no `ci-*` job runs during the draft phase (the workflow starts and every job is skipped).
- Give each PR a declared representation domain, guarantee level, artifact classification, terminating evidence plan, and review-round budget before review begins.
- When opening a PR whose issue closure depends on a verified [closure receipt](#closure-receipt) (such as an architecture slice child or any issue a caller closes only after verification), use `Refs #N` rather than auto-closing keywords in `queue` and `direct variant` modes. Before launching `mq enqueue` (in `queue` mode) or `gh pr merge` (in `direct variant` mode), read the PR's `closingIssuesReferences`; if any such issue appears, edit the PR body to `Refs #N` and re-read until it no longer appears.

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
4. Push the final candidate, discover the target branch's live mode via [Merge path](#merge-path), and complete [exact-head local certification](#exact-head-local-certification-and-hosted-ci), including the remaining planned local checks.
5. Follow the mode-specific path in [Merge path](#merge-path) ([Direct mode](#direct-mode) or [Queue mode](#queue-mode)), verifying required pre-merge `ci-*` checks and checking any declared [post-merge CI health](#post-merge-ci-health-opt-in) as that path requires.
6. Complete integration only through that path — merging the exact live head in [Direct mode](#direct-mode) or following `mq wait` to `merged` in [Queue mode](#queue-mode) — until you hold a verified [closure receipt](#closure-receipt).
7. **Only after that merge is on the default branch and backed by a verified [closure receipt](#closure-receipt)**, record the completion account with the [`dev-journal`](../dev-journal/SKILL.md) skill without RAS. **NEVER draft or reserve the journal account before the main work has merged.** That skill defines journal completion and journal-pending.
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

After bounded review, push the final candidate and verify the worktree is clean. Discover the target branch's live mode via [Merge path](#merge-path) before certifying; in `queue` mode, perform the pinned base assessment in [Queue mode](#queue-mode) first. On that exact head and base, complete all local evidence due under [validation timing](#validation-timing), including every planned stress gate. If the repository exposes `task preflight`, run it and retain its exact head/base receipt; otherwise run and record the repository's documented local equivalents against the exact pushed SHA. Any change to the candidate invalidates that receipt: certify the new head before marking it ready, enqueueing, or merging. In direct modes (`direct` and `direct variant`), a base advance also invalidates that receipt; in `queue` mode, another PR landing on the target branch does not invalidate a certified receipt unless the PR branch itself is updated. A change to the PR's own content, in any file type, made outside the review loop's fix and verify steps also returns it to review first, except under the docs-only polish policy above; a base update follows [When the default branch advances](#when-the-default-branch-advances).

Hosted CI remains authoritative for clean-runner, operating-system, architecture, secret, and service boundaries that local execution cannot reproduce. A repository may split hosted CI into a fast pre-merge gate (`ci.yml`, such as a single required `ci-required` job) and an asynchronous post-merge validation workflow on the default branch (such as `main-ci.yml`); pre-merge integration waits only on the required `ci-*` jobs declared for `ci.yml`, keeping asynchronous post-merge validation separate from pre-merge evidence and [closure receipts](#closure-receipt). Diagnose failed CI before deciding what happens next. Product tests, static analysis, races, nondeterministic repository tests, and reproducible tool failures return the PR to draft, implementation, review, and recertification. A same-head rerun (direct mode) or single same-head infrastructure retry (queue mode) is allowed only for a demonstrated external infrastructure failure.

### Merge path

Every caller uses this single mode-dispatch contract; resolve the shared helper relative to the installed skill root as `<skill-base-dir>/../_shared/scripts/mq` (written `mq` below). Run `mq mode --base <target>` (omit `--base` when targeting the repository's default branch) before local certification, before marking the PR ready, and on direct paths again immediately before `gh pr merge`, always applying the evidence rule of the mode read last. If the mode flips to `queue` after valid direct CI completed, issue zero `gh pr merge` commands and switch to [Queue mode](#queue-mode).

- `direct` → follow [Direct mode](#direct-mode). Plain repositories with no merge-queue variant signal resolve here using REST only, requiring neither `yq` nor GraphQL.
- `direct variant` → follow [Direct mode](#direct-mode), and immediately before `gh pr merge` require `mq evidence <post-ready-run-id> --attempt <observed-attempt> --expect-sha <head> --expect-event pull_request --pr <pr> --base-ref <target>` to exit `0`. On exit `15` (mismatch), treat the run as failed and diagnose (for a push made while already ready with no subsequent ready event, cycle `gh pr ready --undo` then `gh pr ready` so a fresh ready cycle runs on the certified head). On exit `20`, inspect stdout: `escalate:` is a stable ambiguity — stop immediately and report to the owner without looping; `unreadable:` or `pending:` is transient — re-read with bounded backoff (capped at 600 s, stopping after 30 min as indeterminate). On exit `2`, stop and report.
- `queue` → follow [Queue mode](#queue-mode).
- `hold: <reason> <detail>` → stop immediately with zero ready, enqueue, or merge mutations and report the exact line.
- Exit `2`, unreadable output, or missing `mq` → stop immediately and report; never fall back to legacy merge commands.

### Direct mode

Applies when `mq mode` reads `direct` or `direct variant`. Mark the PR ready (`gh pr ready`) only when local certification passes and its head is still the live PR head. Under the portfolio CI standard the required workflow runs on `pull_request` and skips drafts, so `gh pr ready` is the request for hosted CI: it starts the required `ci-*` jobs on the exact live head. Wait until the latest `ci` run started after marking the PR ready (or, in plain `direct` mode, by a later push) on the exact live head has completed with conclusion `success` and every required `ci-*` job in it reports `success` rather than `skipped` (`gh run list --workflow ci.yml --commit <head> --json databaseId,createdAt,status,conclusion`, then `gh run view <id> --json jobs`). A draft-phase `skipped` check is never merge evidence.

Confirm the head has not moved (`gh pr view --json headRefOid`), wait for `mergeable: MERGEABLE` if GitHub reports `UNKNOWN` right after a push, re-run `mq mode --base <target>` (confirming `direct` or `direct variant`), and in `direct variant` verify `closingIssuesReferences` contains no receipt-dependent issue per [Structure](#structure) and require `mq evidence` above to exit `0`. Then check any declared [post-merge CI health](#post-merge-ci-health-opt-in), and merge with `gh pr merge --squash --match-head-commit <head>`. In plain `direct` mode, a push after ready re-runs CI on the new head and needs its own green checks and any review required by the candidate-change rule above; in `direct variant`, `mq evidence` requires a `ReadyForReviewEvent` strictly after the head became current, any retarget, and any draft conversion, so convert an already-ready PR to draft (`gh pr ready --undo`) before pushing a new head or base update and mark it ready again after certification. If the default branch advances, GitHub blocks the merge until the branch is updated per [When the default branch advances](#when-the-default-branch-advances), which re-certifies and re-runs CI.

**Direct-mode merge turns:** In repositories with an active direct-mode merge coordinator (such as GridCast direct operation or an owner-announced rollback turn owner), merges stay serialized one at a time under the turn owner the repository owner names, requested through the channel named in that coordination or rollback announcement; an agent that cannot reach the turn owner directly asks the repository owner to relay the request. Standalone repositories without a merge coordinator need no merge turn.

### Queue mode

Applies when `mq mode` reads `queue`. GitHub is the authoritative repository-wide merge coordinator: standalone and orchestrator-managed workers across Codex, Claude Code, Antigravity, and future harnesses execute this identical protocol independently against GitHub. Never run `gh pr merge`, `--admin`, or `gh run rerun` on a queue run, and keep repository auto-merge off.

**Initial base assessment (before queue certification):** Pin the live target tip, compare it with the base the review covered, run `git merge-tree --write-tree <pinned-live-tip> <head>`, and apply the contract decision in [When the default branch advances](#when-the-default-branch-advances) for the commits between the reviewed base and the pinned tip. When the merge tree is clean and no intervening commit changes an interface or contract the PR relies on, keep the head without rebasing, complete local certification against that pinned tip, and use the pinned tip as `--assessed-base`; otherwise update the branch and follow the base-update review and certification path.

**Ready, PR-body check, and pre-admission post-merge health:** After local certification passes, re-run `mq mode --base <target>`, confirm `closingIssuesReferences` contains no receipt-dependent issue (rewriting to `Refs #N` and re-reading until absent per [Structure](#structure)), mark the PR ready (`gh pr ready`), and immediately before launching `mq enqueue` apply any repository-declared [post-merge CI health](#post-merge-ci-health-opt-in) query (identical for standalone and orchestrator-managed workers; see that section for the placeholder-wait health re-check, already-queued `merge_group` enforcement, and health-only re-admission rules).

**Durable GitHub operation records (portable, append-only):** Before launching `mq enqueue`, generate a fresh lowercase UUID `--op <id>` and append one structured operational comment to the PR (`<!-- mq-op:v1 op=<uuid> -->`) containing only portable queue-operation fields: `op`, `pr`, `head` (40-hex certified SHA), `assessed_base` (40-hex SHA), `admission_kind` (`first`, `infra-retry`, `readmit`, `jump`, or `health-readmit`), portable replay arguments (`retry_of` handle and concise non-secret `infra_retry` diagnosis when applicable), and `actor_label` (a coarse harness/role label). Append separate event comments (`<!-- mq-op-event:v1 op=<uuid> event=<admitted|released|handoff|terminated_confirmed> -->`) for `entry_id`, `handle`, watcher ownership transitions, and (on `handoff` or `terminated_confirmed`) an opaque `designation_id` (a fresh per-handoff UUID or `successor_token_sha256` digest whose secret token is held privately by the single designated successor) so individual operation identities and attempt history stay intact across retries. Keep local filesystem paths (`--result` path, `.pid` path, `.err` path), raw hostnames, raw session IDs, PIDs, and local state strictly in private local host or coordinator state — never publish them in GitHub PR comments, and never publish review-tool or RAS state in GitHub.

**Exclusive watcher ownership and cross-host recovery:** At most one watcher may monitor a live operation (`op` UUID before admission; `entry_id` once admitted) at a time. On the same host, `mq wait` enforces local mutual exclusion via `wait-<sha256(entry)>/`; before re-running `mq enqueue` or `mq wait` after an interruption on the same host, confirm the local `<file>.pid` process is gone (if alive, refuse to start a duplicate watcher and stop/escalate). Across hosts, a mutable PR comment alone cannot establish exclusive ownership between competing uncoordinated replacements: a replacement worker may take ownership of an `op` or `entry_id` only when either (1) the outgoing watcher appended a positive-release handoff record (`event=handoff`) carrying an opaque designation (`designation_id` or `successor_token_sha256`) matching that single **designated successor** privately handed the token, or (2) an authorized owner or coordinator confirmed termination of the prior watcher (`event=terminated_confirmed`) and recorded one opaque designation for that single designated successor. If two independent replacement workers simultaneously observe a generic released or stale operation without a matching designation — or if prior termination or handoff exclusivity is uncertain — every undesignated or competing replacement fails closed (`escalate`) and starts zero watchers; lease expiry or silence alone is never proof of termination. Any mechanical cross-host lock/CAS support added to `mq` stays lightweight without building a distributed coordination service.

**Admitting with `mq enqueue`:** Launch `mq enqueue` as one background command with a fresh `<file>` path that records its local PID, captures stderr to a private local `<file>.err`, and preserves its exit status: `echo $$ > <file>.pid; <skill-base-dir>/../_shared/scripts/mq enqueue <pr> --op <id> --head <certified-sha> --assessed-base <pinned-sha> --result <file> [flags] > /dev/null 2> <file>.err; rc=$?; echo "mq enqueue finished, exit $rc"; exit $rc` (include `--repo <owner/name>` when running outside the checkout). Exact admission arguments: first admission passes `--op --head --assessed-base --result`; a single infrastructure retry after `mq wait` `10` adds `--retry-of <handle> --infra-retry "<diagnosis>"`; readmission after owner withdrawal (`mq wait` `16`) adds `--readmit` and is used only when the owner asks; `--jump` is used only when the owner asks; re-admission after a verified health-only removal uses the repository/helper health-hold re-admission path described in [Post-merge CI health](#post-merge-ci-health-opt-in) without consuming the single infrastructure retry allowance; cross-host recovery of an existing `--op` always passes `--resume` (read-only reconciliation that never sends a second `enqueuePullRequest` mutation). On wake, read `<file>` (if missing or stale, inspect `<file>.err`, confirm `<file>.pid` is dead on the same host or verify designated cross-host `op` ownership above before re-running the same `--op`, adding `--resume` on another host) and act on exit code and `recovery`:

- `0` (`admitted`): read `handle` from `<file>`, read `.entry` from `mq status --attempt <handle>` (or decode `handle`), append `entry_id`, `handle`, and active watcher ownership (`<!-- mq-op-event:v1 op=<uuid> event=admitted -->`) to the PR operation history, then start the single `mq wait` watcher with a fresh `<wait-file>` using the same status-preserving wrapper: `echo $$ > <wait-file>.pid; <skill-base-dir>/../_shared/scripts/mq wait <handle> --result <wait-file> > /dev/null 2> <wait-file>.err; rc=$?; echo "mq wait finished, exit $rc"; exit $rc`.
- `12` (`head-changed`): convert the PR to draft (`gh pr ready --undo`), assess and certify the new head, mark ready (`gh pr ready`), and use a fresh `--op`.
- `14` (`base-moved`): run the pinned `git merge-tree --write-tree` and base-update contract decision against the reported tip; if clean with no contract change, retry with the new `--assessed-base` and a fresh `--op`; otherwise convert to draft (`gh pr ready --undo`), update the branch, follow rules 1–2 in [When the default branch advances](#when-the-default-branch-advances), recertify, mark ready (`gh pr ready`), and use a fresh `--op`.
- `15` (`refused`): inspect `detail`: if `detail` starts with `mode hold:`, stop immediately with zero mutations per [Merge path](#merge-path); if `detail` starts with `mode direct`, switch to [Direct mode](#direct-mode) (convert any placeholder-only PR to draft, recertify against the live tip, and re-ready for full CI); if `detail` is `re-ready` or `not-ready`, convert to draft (`gh pr ready --undo`), mark ready (`gh pr ready`), and use a fresh `--op`; for any other refusal, report the precondition, resolve it, and use a fresh `--op`.
- `20` (`indeterminate`): `recovery: resume` → re-run with the same `--op` (adding `--resume` on another host); `recovery: escalate` → report once with evidence and wait for the recorded decision.
- `2` (`usage` or local tooling failure): inspect `<file>.err`, stop, and report.

**Observing with `mq wait`:** On wake, read `<wait-file>`. If `<wait-file>` is missing or stale (for example, `mq wait` exited `20` refusing a duplicate lock without writing `--result`, or crashed abruptly), inspect `<wait-file>.err`, **do not** append `event=released`, and fail closed (`escalate`) with zero duplicate watchers. Only the watcher that actually held ownership and wrote its own result file may append a positive-release event (`event=released`, or `event=handoff` with one opaque designation when transferring ownership) to the PR operation history on clean exit. Act on `mq wait`'s exit code and `recovery`:

- `0` (`merged`): verify and record the [closure receipt](#closure-receipt).
- `10` (`removed`): read `group_base` and `run_url` from `mq status --attempt <handle>` and diagnose the queue run logs against `group_base`: a product, test, lint, race, or nondeterministic repository test failure returns the PR to draft (`gh pr ready --undo`), then through implementation, review, and recertification; a demonstrated external infrastructure failure allows at most one same-head re-enqueue with `--retry-of <handle> --infra-retry "<diagnosis>"` and a fresh `--op`; a merge conflict or a failure traced to `group_base` converts the PR to draft (`gh pr ready --undo`), follows a certification-phase base update in [When the default branch advances](#when-the-default-branch-advances), recertifies, marks ready (`gh pr ready`), and uses a fresh `--op`; a verified health-only hold removal follows [Post-merge CI health](#post-merge-ci-health-opt-in) (keeps the unaffected head ready without consuming the single infrastructure retry allowance and re-admits once health returns to `green` or `pending`).
- `16` (`withdrawn`): wait for the owner's direction; readmit with `--readmit` only if the owner asks (after an owner promotion, stop the old watcher or expect `16` / `20 escalate`).
- `11` (`closed`): the attempt ends with no merge closure.
- `12` (`superseded`): the PR head changed; convert to draft (`gh pr ready --undo`), assess and certify the new head, mark ready (`gh pr ready`), and use a fresh `--op`.
- `13` (`merged-unverified`): stop immediately, leave child issues, frontiers, journal, and OmniFocus untouched, and report the receipt and evidence to the owner.
- `20` (`indeterminate`): only when `<wait-file>` was written by this watcher — `recovery: resume` → read `mq status --attempt <handle>` and restart one watcher after verifying exclusive ownership above; `recovery: escalate` → report once and wait for the recorded decision.
- `2` (`usage` or local tooling failure): inspect `<wait-file>.err`, stop, and report.

### Closure receipt

Journal accounts, deferred-finding revalidation, explicit child issue closure (when `Refs #N` was used), frontier advancement, and tracker or OmniFocus updates require a verified closure receipt; none may run on `merged-unverified`, `indeterminate`, or a `hold:` line.

- **Queue mode:** `mq wait` exit `0` (`merged`) together with `mq status --attempt <handle>` JSON confirming `outcome: "merged"` (which verifies step-level `Placeholder` skipped, `Task` `success`, `Workflow contract` and `Queue policy` passing on `ci-required`, and landed-SHA reachability), `handle`, `certified_head`, `group_base`, `group_sha`, `landed_sha`, `run_id`/`run_url`, and `lanes` `success` for every policy-required pre-merge check. Source `assessed_base` from `mq status --attempt <handle>` when locally present, or from the PR's portable `<!-- mq-op:v1 op=<uuid> -->` comment when `mq status --attempt` reports `assessed_base` as `null` (`unavailable`) on cross-host recovery. Asynchronous post-merge validation (such as `main-ci.yml`) remains separate and never substitutes for pre-merge evidence.
- **Direct mode:** exact-head local certification receipt, post-ready `ci.yml` run with `success` on every required `ci-*` job (never `skipped`), pre-merge post-merge-CI health verdict (when declared), squash-merge landed commit reachable from the target branch, and — in `direct variant` — `mq evidence` exit `0` for the observed post-ready attempt.

### Post-merge CI health (opt-in)

When a repository declares a **post-merge CI health query** (returning verdict `green`, `pending`, `red`, or `unknown`, plus any verified commit SHA and linked incident when supported) and optionally a **verified base ref**, this contract applies independently of merge mode. Repositories that declare no post-merge CI health query skip it with no behavior change.

- **Verdicts:** `green` and `pending` allow unrelated work to proceed. `red` and `unknown` hold unrelated merges and new unrelated queue admissions; report the health output and linked incident if present. Only a targeted fix-forward or revert PR resolving that failure (or an explicit operator override) may land while health is `red` or `unknown`.
- **Direct mode:** run the health query immediately before merging, keeping existing serialized merge turns and exact-head recertification rules unchanged.
- **Queue mode:** follow [Queue mode](#queue-mode) and the repository's approved merge-queue design for concurrent local certification, base assessment, queue admission, and integration validation; never introduce serialized local certification or recertification merely because another queued change landed first. Both standalone and orchestrator-managed workers check post-merge health immediately before launching `mq enqueue` to hold new unrelated admissions when health is `red` or `unknown`. Because `mq enqueue` can wait up to 180 minutes for placeholders while the same default-branch commit turns `red` or `unknown`, activating queue mode on a repository with a declared post-merge CI health query requires helper support to re-run that health query after placeholders pass and immediately before `enqueuePullRequest` (zero admission mutations on `red`/`unknown`, preserving targeted recovery and operator override exceptions). Checking health before admission does not by itself govern changes already enqueued when the default branch turns red; queue-mode integration owns enforcing red-trunk behavior and recovery for already-enqueued entries and authorized fixes or reverts (blocking waiting entries at `merge_group` build start and catching running entries before `task ci` exits `0`, allowing only failure-bound owner-authorized recovery or an explicit applicable operator override, and routing verified health-only removals to dedicated health-hold re-admission once health returns to `green` or `pending` without returning to draft or consuming the single infrastructure retry allowance). Because GitHub Actions has no synchronous pre-merge webhook, any `green`→`red`/`unknown` transition after the final `task ci` health observation falls inside the explicitly documented residual platform window before `MergedEvent` (mitigated post-merge by coalesced validation and incident reporting, not prevented pre-merge).
- **Verified base ref (optional):** discover any repository-declared verified base ref from repository documentation or documented health query output, and resolve its revision when available; never invent a fallback ref when none is declared or reported. During a `red` or `unknown` hold, unaffected new work may start from that verified base ref while in-flight work finishes in draft, then reconcile onto the recovered default branch before review and merge under the repository's existing preparation and mode-specific certification rules (starting from a verified base ref does not promise continuous isolation once preparation fetches the default branch tip).
- **Automated-incident OmniFocus exclusion:** when a repository declares an OmniFocus exclusion scoped narrowly to automatically managed CI incident issues, omit those automated incident issues from OmniFocus mirroring (both orchestrated and standalone); ordinary follow-up issues created from them retain normal OmniFocus updates.

### When the default branch advances

Update the branch (rebase or merge, as the repository does) only in one of two phases:

- **Preparation:** at the start of the [code-review preparation pass](#code-review-preparation-pass), before it pins the candidate. This update may happen while you are queued for a direct-mode merge turn. Push it, using `--force-with-lease` when it rewrote history, and rerun the focused checks. No base-update review is owed, even when the update needed conflict resolution, because the preparation pass and then the initial RAS review both review the updated head.
- **Certification:** when you are about to certify and integrate. In direct mode where a coordinator grants merge turns, finish review, fixes, verification, and any owed replacement review while queued; update the branch and start local certification only once you hold the turn. In `queue` mode, assess intervening commits with `git merge-tree --write-tree` per [Queue mode](#queue-mode) without rebasing unless a conflict, PR-content edit, or contract change requires a branch update; a clean, non-contract advance records the new `--assessed-base` and carries the reviewed head forward without rebasing.

After a certification-phase update (or when assessing an intervening base advance in `queue` mode), decide review once, in this order:

1. If the update needed conflict resolution, or any edit to the PR's own content to work with the new base, run one review of the updated head.
2. Otherwise, if the new base changes an interface or contract the PR relies on, or you have another specific reason a reviewer must judge the new base against this PR, record the reason and run one review of the updated head.
3. Otherwise, run no review. The review and verification evidence carries forward. Touching the same files is not by itself a reason.

When a base-update review is owed, include the [standard review briefing](#review-briefing) plus the base change, the conflict resolution or recorded reason, and the PR's review history. This review sits outside the ordinary review budget and does not restart the initial-plus-replacement sequence: disposition its findings, fix accepted `fix-now` findings and verify them at the exact pushed head unless every one is docs-only polish, run no further review, and apply stops as usual. If, after rule 3 carried the evidence forward, you find the PR's own content needs an edit to work with the new base, rule 1 applies; any other later edit is a candidate change.

After a certification-phase branch update (converting an already-ready PR to draft via `gh pr ready --undo` before pushing in `direct variant` or `queue` mode so a fresh `ReadyForReviewEvent` follows the new head), certify the updated head locally and require a successful post-ready `ci` run on it before merging with `--match-head-commit` (in [Direct mode](#direct-mode)) or admitting the new head with a fresh `--op` after the post-ready placeholder run (in [Queue mode](#queue-mode)). Record every base update in the PR's review history (and every queue base assessment): old and new base SHAs, reviewed and updated heads, conflicts (none, or the files), the phase, and the review decision with its reason.
