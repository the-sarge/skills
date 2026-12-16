# CI Migration Checklist

Migrate one repository at a time to the [portfolio CI standard](ci-policy.md). Every step below is either read-only, a change on the migration branch, or an explicitly authorized external mutation.

## 1. Inventory (read-only)

1. Run `scripts/audit-ci.sh <repo>` and, when `gh` can read the repository, `CI_AUDIT_RULESET=live scripts/audit-ci.sh <repo>`. Keep the deviation list; it is the work list.
2. List every workflow and every job's Taskfile target(s). For each lane decide: merge-blocking today **and** needing its own runner or timeout → its own `ci-<lane>` job; merge-blocking on the same runner as `check` → fold into `task check`; not merge-blocking → a non-required workflow on `schedule`, `push: tags`, `workflow_dispatch`, or — strictly for repository-declared post-merge validation on the default branch — `push: branches: [<default-branch>]`. A lane the current workflow ran only for certain paths stays conditional by being path-gated inside its `ci-<lane>` target (`CI_MATCH_GLOBS`, see ci-policy.md Taskfile contract) — do not write that per-path selection is lost. Use the [runner allocation rules](ci-policy.md#runners) when estimating cost. Independent static jobs start even on docs-only changes. For a routed lane, count Ubuntu alone on a successful docs-only route, the native runner on fallback, and no downstream allocation if the prerequisite fails. A lane that must consume an artifact produced on a different runner in the same run (a cross-runner exchange) becomes origin `ci-*` jobs plus destination `ci-<lane>` jobs (never `ci-required`) that `needs:` them — under the conditions in [ci-policy.md](ci-policy.md#required-jobs); record the graph in the plan.
3. Record the current required check names and whether the default branch uses a ruleset or legacy branch protection (`gh api repos/<o>/<r>/rules/branches/<default>`, `gh api repos/<o>/<r>/branches/<default>/protection`).
4. Record which jobs run on self-hosted labels; those labels move to `runs-on` of the corresponding `ci-*` job.
5. Grep every workflow, script, Taskfile, and doc for every caller of a Taskfile target that the migration renames or redefines (`task ci` becomes the fast PR gate; `check`/`docs-check` may absorb old lanes). Decide each caller explicitly. Every tag-push release workflow calls `task release-gate` (define it from `assets/Taskfile.ci.yml`: `check` plus the deep checks the PR gate skips); scheduled workflows call `nightly` or another descriptive name; none call `task ci` or `task ci-<lane>`: those classify against a PR merge base that does not exist on a tag or schedule and are deliberately the narrow gate, so a release that keeps calling `task ci` silently validates less than before (the audit reports this as `WF-TASK-CI`).

### Validation timing

After selecting affected checks, compare the remaining pre-merge delay with the cost of discovering a regression on the default branch. Follow [asynchronous CI](async-ci.md) for an existing split or a proposed move. Record a separate adoption or retention decision for each expensive suite. Preserve existing blocking checks through scratch qualification and the initial parallel run. Apply the [staged cutover and rollback](async-ci.md#qualify-before-cutover) independently of §9.

### Queue eligibility

Report live mode separately from adoption readiness. The live audit uses repository metadata and effective rules to recommend the next step. The recommendation is advisory. Use the installed `mq mode` for merge dispatch. Preserve an active queue even if discovery is incomplete. For a direct repository, evaluate these cases in order.

- [GitHub merge queue availability](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/configuring-pull-request-merges/managing-a-merge-queue) depends on ownership, visibility and plan. Keep personal repositories direct. GitHub supports public organization queues, but public forks conflict with this standard’s same-repository guard and §9 prerequisites. Retain direct mode there.
- For a private organization repository, verify Enterprise Cloud coverage and the organization’s private fork policy. Verify the repository settings in §9 and identify any changes requiring separate approval. Report unknowns explicitly. An unavailable entitlement or missing setting cannot authorize cutover.
- Recommend qualification for every eligible repository, independently of runner routing or asynchronous CI. Prove the same required contexts on both events, real Task execution, terminal health when declared, verified landing and rollback in scratch. Follow §9 for approval, activation and the production canary.

## 2. Plan (no edits)

For independent checks on the same runner, include the [affected-check mapping and verification cases](affected-checks.md) when selection is justified. Keep the ordinary Taskfile asset for a single suite. For each costly platform lane, compare parallel execution with [runner routing](runner-routing.md). Record runner wait, execution, time blocked by dependencies and the observed or estimated change in total latency.

Produce, per repository: the mapping from old jobs to `ci-required` / `ci-<lane>` / non-required workflows; the `runs-on` per job; the `task check` and `task docs-check` bodies (existing lanes renamed, not rewritten); any `CI_DOCS_GLOBS` extension; the ruleset diff including any `ci-<lane>` contexts to add; and the bootstrap note below; and, for every caller found in §1.5, the purpose-named target it will call (`release-gate` for tag-push workflows — `check` plus the repository's deep checks; `nightly` or a descriptive name for scheduled ones); and, for every path-gated `ci-<lane>`, the glob variable name and value it will use (for example `CI_CODEC_GLOBS: 'codec/* internal/codec/*'`) and the body of that target.

Enabling GitHub's native merge queue ([ci-policy.md Merge-queue option](ci-policy.md#merge-queue-option)) is a separate, owner-authorized cutover for an eligible repository. When planned, include the `merge_group:` workflow additions in §3, keep the direct-standard ruleset (`assets/ruleset.json`) through §6–§8 so the workflow lands on the default branch first, and perform §9 to apply [`assets/ruleset.merge-queue.json`](../assets/ruleset.merge-queue.json) only after §8 merges and qualification is approved.

## 3. Apply (on a feature branch, after approval)

1. Copy `assets/ci.yml` to `.github/workflows/ci.yml`. Set `runs-on`; swap the toolchain setup step (`actions/setup-go` in the asset) for the repository's own SHA-pinned toolchain setup, or delete it when the repository has no toolchain to install; add `ci-<lane>` jobs by duplicating `ci-required` and changing only the job name, `runs-on`, `timeout-minutes`, the `task ci-<lane>` step, and any job-level `env:`/`services:` the lane needs. When enabling GitHub's native merge queue, add the `merge_group:` trigger, `ci-${{ github.event.pull_request.number || github.event.merge_group.head_sha }}` concurrency group, `github.event_name == 'merge_group' || (...)` job guard, and `CI_BASE_SHA: ${{ github.event.merge_group.base_sha }}` env var (plus the terminal `ci-health` job, which is required whenever an active merge queue is combined with an executable `scripts/main-ci-health.sh`, using the fail-closed dual-event checkout `id` + `outputs.commit` `MQ_BASE_SHA` binding in [ci-policy.md](ci-policy.md#required-jobs)). **First-time health bootstrap and migration sequencing:** because `ci-health` checks out the trusted default branch (`refs/heads/<default_branch>` on `pull_request`, `github.event.merge_group.base_sha` on `merge_group` after pre-checkout `Validate trusted base`), when the default branch does not yet contain executable `scripts/main-ci-health.sh` and its runtime dependencies: (a) in **direct mode** (no active `merge_queue` rule), land and verify those prerequisites on the default branch in a first PR before a second PR adds and requires `ci-health` (when the default branch already provides executable `scripts/main-ci-health.sh`, adding `ci-health` in the same PR works directly; direct-only repositories already using bare legacy `pull_request.base.sha` remain conformant until they add `merge_group:`, while the old `merge_group.base_sha || pull_request.base.sha` fallback in either operand order is retired and direct-only repositories adopting output-based `ci-health` must update their `actions/checkout` pin to the output-capable pin in `assets/ci.yml`); (b) in an **already-active queue**, do not land an executable `scripts/main-ci-health.sh` without `ci-health` (the live audit intentionally reports `CI-HEALTH-MISSING` as a real deviation) — instead perform the separately authorized §9 rollback to direct mode, bootstrap the trusted-base health prerequisites and terminal `ci-health` job in direct mode, then requalify and restore queue mode under §9. **Upgrading an existing `ci-health` workflow and open PRs:** a repository whose default branch already provides executable `scripts/main-ci-health.sh` can upgrade `ci-health` from legacy `merge_group.base_sha || pull_request.base.sha` to the fail-closed pre-checkout validator + dual-event `id` + `outputs.commit` contract directly in one PR (after landing the updated `skills` audit) without requiring a §9 rollback; because GitHub loads `.github/workflows/ci.yml` for `pull_request` runs from each PR's synthetic merge ref (`refs/pull/<N>/merge`), any PR opened or pushed before a `ci.yml` update lands on the default branch retains its prior workflow definition until GitHub regenerates its synthetic merge ref (guaranteed on a new push/`synchronize`), whereas all PRs opened or pushed after the update inherit the corrected workflow automatically. For a cross-runner exchange, add `needs:` on the destination `ci-<lane>` jobs only, listing origin `ci-*` jobs by name, and move artifacts with SHA-pinned `actions/upload-artifact` / `actions/download-artifact` steps; never read `needs.<job>.result` or `toJSON(needs)`.
2. Copy `assets/ci-classify.sh` to `scripts/ci-classify.sh` unchanged and make it executable.
3. Merge `assets/Taskfile.ci.yml` into `Taskfile.yml`: add `ci`, `docs-check`, `check`, and one `ci-<lane>` per extra job; point `check` and `docs-check` at the repository's existing commands; for each path-gated lane, declare its glob variable under `vars:` and pass it as `CI_MATCH_GLOBS` as in `ci-platform`. For approved affected checks, use [the affected Taskfile example](affected-checks.md#map-inputs-to-suites) for the selected targets and their groups instead.
   - For approved runner selection, merge the [routing overlay](runner-routing.md#apply-the-optional-route) into the existing jobs and implement the corresponding Task targets. Keep the event guards, group base binding and terminal health dependencies intact.
4. Remove `pull_request`, `pull_request_target` and `merge_group` from every other workflow; delete workflows that only existed to certify PRs (dispatch/label/status-bridge workflows). Keep deep, security, fuzz, cross-platform, and release workflows on their non-PR triggers, pinned and with timeouts.
5. Define the purpose-named targets planned in §2 in `Taskfile.yml` and repoint every caller from §1.5 (`task ci` / `task ci-<lane>` in release or scheduled workflows, scripts, docs) to them; rename steps whose names no longer describe what runs.
6. Exercise `task ci` against isolated committed fixture ranges for documentation, affected and full paths as applicable; run `scripts/audit-ci.sh .` and expect `- None. Repository conforms to the standard.`; then run `CI_AUDIT_RULESET=live scripts/audit-ci.sh .` and expect only `RULES-*` deviations before the ruleset is applied and none after.
7. Commit. Do not open the PR yet.

## 4. Bootstrap warning

Opening the migration PR may start one last automatic run of an old workflow, but only from a trigger the branch cannot switch off. For `pull_request` GitHub reads the workflow definition from the PR's merge ref, so an old `pull_request` workflow the branch deletes does not run; what can still start is a base-branch `push` or `pull_request_target` workflow, or an old `pull_request` workflow the branch keeps. Tell the operator before pushing and obtain an OK either to let it finish or to cancel it. Never silently spend or cancel Actions minutes.

## 5. Open the migration PR as a draft

```sh
git push -u origin <branch>
gh pr create --draft --title "ci: adopt portfolio CI standard" --body "<summary of the mapping>"
```

While the PR is a draft, `ci.yml` runs but every `ci-*` job is skipped by the draft guard (the check shows `skipped`; a draft cannot be merged regardless). The old default-branch workflow may still run, see §4.

## 6. Apply the ruleset (external mutation, needs explicit authorization)

For repositories starting in **direct mode** (no active `merge_queue` rule), apply the direct-standard ruleset (`assets/ruleset.json`) for the bootstrap migration through §8 (queue activation happens separately in §9 after `ci.yml` with `merge_group:` has landed on the default branch and qualification is complete):

1. Edit a copy of `assets/ruleset.json` to list every `ci-*` job as a required check.
2. Create it: `gh api --method POST repos/<o>/<r>/rulesets --input <copy>.json`. If a direct-mode ruleset for the default branch already exists, `gh api repos/<o>/<r>/rulesets` to find its id and `--method PUT repos/<o>/<r>/rulesets/<id>` instead.
3. Remove legacy branch protection when present: `gh api --method DELETE repos/<o>/<r>/branches/<default>/protection`.
4. Re-run `CI_AUDIT_RULESET=live scripts/audit-ci.sh .` and expect no `RULES-*` deviations.

For repositories already running in **queue mode** (an active `merge_queue` rule is present), preserve the active queue ruleset during ordinary standardization and never replace it with `assets/ruleset.json` (any intentional removal of `merge_queue` must follow the separately authorized §9 rollback procedure, which quiesces admissions and reconciles armed requests and queue entries first):

1. Read the live ruleset (`gh api repos/<o>/<r>/rulesets/<id>`) and update only `required_status_checks` contexts if the `ci-*` job list changed, preserving the `merge_queue` rule (`SQUASH`, `ALLGREEN`, `max_entries_to_build: 1`), `strict_required_status_checks_policy: false`, and all unrelated rules.
2. Apply with `--method PUT repos/<o>/<r>/rulesets/<id>`, confirm `mq mode` still prints `queue`, and re-run `CI_AUDIT_RULESET=live scripts/audit-ci.sh .` expecting zero `RULES-*` deviations.

Until the migration PR merges, the *old* required check names may still be referenced by open PRs; that is expected and resolves as they update.

## 7. Verify on the migration PR (this is the live test of GitHub behavior)

1. Draft: `gh pr view --json isDraft,mergeable` shows draft; `gh run list --workflow ci.yml --branch <branch> --json event,conclusion` shows the run(s) with every `ci-*` job skipped (`gh run view <id> --json jobs`), and the PR cannot be merged.
2. `gh pr ready`. Expect a new `ci` run on the live head (both runs show `event: pull_request`; the new one has a later `createdAt`) whose head SHA equals `gh pr view --json headRefOid` and in which every `ci-*` job reports `success` in `gh run view <id> --json jobs`, not `skipped`.
3. Compare the entire PR diff with the observed commands in the ready run. A later documentation commit still includes earlier workflow and Taskfile edits in the comparison. Expect the full fallback for shared inputs.
4. Verify each shortcut against a dedicated committed range containing only its intended inputs. Record local fixture evidence separately from any hosted observations. Do not push unrelated changes to manufacture a particular route. For routed jobs, record [runner labels and timing evidence](runner-routing.md#qualify-and-roll-back) and test a plan mismatch before cutover.
5. In direct mode, if possible, land an unrelated change on the default branch and confirm `gh pr view --json mergeStateStatus` becomes `BEHIND` and the merge button is blocked until `gh pr update-branch` (or a rebase) re-runs CI.
6. Confirm the merge is blocked while any `ci-*` check is pending or failed.
7. Confirm the merge rule end to end: immediately after `gh pr ready` and before the new run completes, `gh pr checks` may still show the draft-phase `skipped` check — record that this is not accepted as merge evidence; merge only after the latest post-ready `ci` run on the live head reports `success` for every `ci-*` job.

Record head SHAs, run ids, and check names for each observation in the PR description.

## 8. Merge

Follow the shared review loop's [Merge path](../../_shared/REVIEW-LOOP.md#merge-path). When `mq mode` reads `direct`: check any declared [post-merge CI health](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in), then `gh pr merge --squash --match-head-commit <live-head-sha>`. When it reads `queue`, follow [Queue mode](../../_shared/REVIEW-LOOP.md#queue-mode) (see also [ci-policy.md Agent convention](ci-policy.md#agent-convention)); on a `hold:` line or error, merge nothing and report to the owner. Then run the repository's usual post-merge steps (journal, tracking) once you hold a verified [closure receipt](../../_shared/REVIEW-LOOP.md#closure-receipt).

## 9. Enabling or disabling GitHub's native merge queue

Because every required `ci-*` job runs for real on both ready `pull_request` and `merge_group` events (no placeholder checks), enabling or disabling the merge queue is an atomic GitHub ruleset update performed only by the repository owner.

### Enable queue mode

1. Prerequisites: the bootstrap PR (§3–§8) has already merged so `ci.yml` on the default branch includes `merge_group:`, the combined concurrency key and job guard, `CI_BASE_SHA`, and any optional terminal `ci-health` job; repository settings have squash-only merges (`allow_squash_merge: true`, `allow_merge_commit: false`, `allow_rebase_merge: false`), `allow_auto_merge: false`, and `allow_forking: false`; scratch qualification is complete and explicitly approved for cutover.
2. Drain any active direct-mode merge turn, confirm no armed native `autoMergeRequest` entries exist across open PRs, and check any declared post-merge CI health.
3. The owner applies [`assets/ruleset.merge-queue.json`](../assets/ruleset.merge-queue.json) (listing every required `ci-*` job on `ci.yml`). Confirm `mq mode` prints `queue` and `CI_AUDIT_RULESET=live scripts/audit-ci.sh .` reports zero deviations.
4. Land one canary PR through `mq enqueue` + `mq wait` and verify its closure receipt before ending direct-mode turn serialization.

### Roll back to direct mode

1. **Quiesce admissions first:** the owner pauses helper (`mq enqueue`) and native GitHub UI/API queue admissions and announces the direct-mode turn owner (when applicable).
2. **Reconcile armed requests and drain entries:** inspect open PRs for any armed native `autoMergeRequest` (which can remain armed even when repository `allow_auto_merge` is false) and inspect live queue entries (`mq status`). Disarm or reconcile any armed native requests, and either let every outstanding queue entry finish or explicitly dequeue it (`dequeuePullRequest` / GitHub UI), reconciling each admitted head (`mq status <pr> --head <sha>` / `mq wait`).
3. **Confirm empty inventory before ruleset change:** immediately before mutating the ruleset, re-run `mq status` and confirm zero live queue entries and zero armed native requests (removing the `merge_queue` rule while entries remain can erase them without removal events). Because ready PRs ran real `ci-*` checks (never placeholders), ready PRs do not carry unsafe placeholder passes.
4. **Update ruleset atomically:** the owner updates the ruleset back to [`assets/ruleset.json`](../assets/ruleset.json) (removing `merge_queue` and restoring `strict_required_status_checks_policy: true`, keeping the exact same required `ci-*` check list including `ci-health` when present). Confirm `mq mode` prints `direct`.
5. **Reconcile before resuming:** verify no admitted head disappeared across the ruleset transition (reconcile or escalate any unaccounted head before resuming), then resume direct-mode merges; GitHub's strict up-to-date check ensures any ready PR whose base advanced updates and re-runs real CI before merging.

## Rollback

Restore the previous workflow files and required-check names from the pre-migration commit; rulesets can be updated with `--method PUT` to the previous check list. Never weaken or remove the required check merely to unblock a merge.
