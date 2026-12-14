# CI Migration Checklist

Migrate one repository at a time to the [portfolio CI standard](ci-policy.md). Every step below is either read-only, a change on the migration branch, or an explicitly authorized external mutation.

## 1. Inventory (read-only)

1. Run `scripts/audit-ci.sh <repo>` and, when `gh` can read the repository, `CI_AUDIT_RULESET=live scripts/audit-ci.sh <repo>`. Keep the deviation list; it is the work list.
2. List every workflow and every job's Taskfile target(s). For each lane decide: merge-blocking today **and** needing its own runner or timeout → its own `ci-<lane>` job; merge-blocking on the same runner as `check` → fold into `task check`; not merge-blocking → a non-required workflow on `schedule`, `push: tags`, `workflow_dispatch`, or — strictly for repository-declared post-merge validation on the default branch — `push: branches: [<default-branch>]`. Preserve conditional lanes using a complete dependency map or a reviewed list of independent paths. Inventory [managed routing](pipeline.md#runner-selection) separately from artifact transfers, including both possible runner labels. Count GitHub-hosted runners (especially macOS and Windows) separately: a Task-only shortcut still starts the runner for a ready same-repository PR. Managed routing can move a proved independent job to a lightweight runner, and queue placeholders have their own label, so prefer self-hosted labels for required lanes and move hosted platform matrices to the release gate or a scheduled workflow unless they are genuinely merge-blocking. A lane that must consume an artifact produced on a different runner in the same run (a cross-runner exchange) becomes origin `ci-*` jobs plus destination `ci-<lane>` jobs (never `ci-required`) that `needs:` them — under the conditions in [ci-policy.md](ci-policy.md#required-jobs); record the graph in the plan.
3. Record the current required check names and whether the default branch uses a ruleset or legacy branch protection (`gh api repos/<o>/<r>/rules/branches/<default>`, `gh api repos/<o>/<r>/branches/<default>/protection`).
4. Record which jobs run on self-hosted labels; those labels move to `runs-on` of the corresponding `ci-*` job.
5. Grep every workflow, script, Taskfile, and doc for every caller of a Taskfile target that the migration renames or redefines (`task ci` becomes the fast PR gate; `check`/`docs-check` may absorb old lanes). Decide each caller explicitly. Every tag-push release workflow calls `task release-gate` (define it from `assets/Taskfile.ci.yml`: `check` plus the deep checks the PR gate skips); scheduled workflows call `nightly` or another descriptive name; none call `task ci` or `task ci-<lane>`: those classify against a PR merge base that does not exist on a tag or schedule and are deliberately the narrow gate, so a release that keeps calling `task ci` silently validates less than before (the audit reports this as `WF-TASK-CI`).
6. Complete the [cost assessment](validation.md#measure-the-current-path). For each expensive lane distinguish runner wait, setup, selected work, repeated coverage and inapplicable executions. Record the existing protection and its consumers before proposing any change.

## 2. Plan (no edits)

Choose [coverage and timing](validation.md#choose-coverage-and-timing-independently-of-merge-mode). Map the union of affected checks, the unknown-input fallback and any obligations that change stage. Include before and after evidence, verification cases and rollback. Select [managed generation](pipeline.md) for pre-allocation routing or a split pipeline. Record a fallback for unsupported setup or dependency graphs. Record a separate owner decision and the recovery and release evidence required before any blocking work moves after merge.

Produce, per repository: the mapping from old jobs to `ci-required` / `ci-<lane>` / non-required workflows; the `runs-on` per job; the `task check` and `task docs-check` bodies (existing lanes renamed, not rewritten); any `CI_DOCS_GLOBS` extension; the ruleset diff including any `ci-<lane>` contexts to add; and the bootstrap note below; and, for every caller found in §1.5, the purpose-named target it will call (`release-gate` for tag-push workflows — `check` plus the repository's deep checks; `nightly` or a descriptive name for scheduled ones); and, for every path-gated `ci-<lane>`, the glob variable name and value it will use (for example `CI_CODEC_GLOBS: 'codec/* internal/codec/*'`) and the body of that target.

Adopting the [merge-queue variant](ci-policy.md#merge-queue-variant) is the repository owner's decision for an eligible repository. When the owner has authorized it, the plan records that decision, the result of the read-only §9 Adopt step 0 precheck, and follows §9 Adopt, with no ruleset diff.

## 3. Apply (on a feature branch, after approval)

Review `CLASSIFY-DRIFT` on every migration, including hand-maintained and async-only deployments. Reconcile local differences with the current classifier before trusting path selection or an empty documentation list.

For managed files, follow [generation](pipeline.md#generation) in place of hand-copying or editing the workflow and helper files in steps 1–2 and §9. Complete all eligibility, pending policy, validator, Taskfile, authorization and live verification steps. Keep existing blocking checks until their replacements are proven. Establish authoritative post-merge evidence before enabling health checks that depend on it.

1. For a repository the plan adopts onto the merge-queue variant, follow §9 Adopt instead of this step; its step 1 writes the pending policy, after which `scripts/select-ci-asset.sh <repo>` prints `ci.merge-queue.yml`. Otherwise copy the workflow asset `scripts/select-ci-asset.sh <repo>` names to `.github/workflows/ci.yml` (`assets/ci.yml` for a repository without the variant's signal; a repository that already has it follows §9 Re-standardize). For `assets/ci.yml`, set `runs-on`; swap the toolchain setup step (`actions/setup-go` in the asset) for the repository's own SHA-pinned toolchain setup, or delete it when the repository has no toolchain to install; add `ci-<lane>` jobs by duplicating `ci-required` and changing only the job name, `runs-on`, `timeout-minutes`, the `task ci-<lane>` step, and any job-level `env:`/`services:` the lane needs. For a cross-runner exchange, add `needs:` on the destination `ci-<lane>` jobs only, listing origin `ci-*` jobs by name, and move artifacts with SHA-pinned `actions/upload-artifact` / `actions/download-artifact` steps; never read `needs.<job>.result` or `toJSON(needs)`.
2. Copy `assets/ci-classify.sh` to `scripts/ci-classify.sh` unchanged and make it executable.
3. Merge `assets/Taskfile.ci.yml` into `Taskfile.yml`. For affected selection overlay [`assets/Taskfile.affected.yml`](../assets/Taskfile.affected.yml). Supply the approved glob variables and real check bodies. Keep `ci`, `docs-check`, the full pre-merge fallback `check` and one `ci-<lane>` per extra job. Replace example paths, remove unused examples and test that shared inputs trigger every relevant lane.
4. Remove `pull_request`, `pull_request_target` and `merge_group` from every other workflow; delete workflows that only existed to certify PRs (dispatch/label/status-bridge workflows). Keep deep, security, fuzz, cross-platform, and release workflows on their non-PR triggers, pinned and with timeouts.
5. Define the purpose-named targets planned in §2 in `Taskfile.yml` and repoint every caller from §1.5 (`task ci` / `task ci-<lane>` in release or scheduled workflows, scripts, docs) to them; rename steps whose names no longer describe what runs.
6. Run the [selection and failure cases](validation.md#verify-the-recommendation) with the approved Taskfile. Run `scripts/audit-ci.sh .` and expect `- None. Repository conforms to the standard.`; then run `CI_AUDIT_RULESET=live scripts/audit-ci.sh .` and expect only `RULES-*` deviations before the ruleset is applied and none after. On a branch that adopts the merge-queue variant, expect instead the live audit's `RULES-MODE` deviation quoting `direct` (§9 Adopt step 4).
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

This step is for the direct standard. Adopting the merge-queue variant skips it (§9 Adopt).

1. Edit a copy of `assets/ruleset.json` to list every `ci-*` job as a required check.
2. Create it: `gh api --method POST repos/<o>/<r>/rulesets --input <copy>.json`. If a ruleset for the default branch already exists, `gh api repos/<o>/<r>/rulesets` to find its id and `--method PUT repos/<o>/<r>/rulesets/<id>` instead.
3. Remove legacy branch protection when present: `gh api --method DELETE repos/<o>/<r>/branches/<default>/protection`.
4. Re-run `CI_AUDIT_RULESET=live scripts/audit-ci.sh .` and expect no `RULES-*` deviations.

Until the migration PR merges, the *old* required check names may still be referenced by open PRs; that is expected and resolves as they update.

## 7. Verify on the migration PR (this is the live test of GitHub behavior)

1. Draft: `gh pr view --json isDraft,mergeable` shows draft; `gh run list --workflow ci.yml --branch <branch> --json event,conclusion` shows the run(s) with every `ci-*` job skipped (`gh run view <id> --json jobs`), and the PR cannot be merged.
2. `gh pr ready`. Expect a new `ci` run on the live head (both runs show `event: pull_request`; the new one has a later `createdAt`) whose head SHA equals `gh pr view --json headRefOid` and in which every `ci-*` job reports `success` in `gh run view <id> --json jobs`, not `skipped`.
3. Use an authorized prose change. Verify every check required by the approved path map. Expect only `docs-check` when the map proves the entire change independent of other checks. Where prose shortcuts are disabled, expect the full gate. Record the start and work of each additional runner even on an inapplicable path.
4. Verify a source change and any narrower approved paths against the plan. Compare job timings with the baseline. On a queue target validate actual execution on the group commit. A successful placeholder alone proves no test selection. Use approved observations or scratch runs for additional cases. Do not push synthetic commits or rerun CI without permission. Re-review and recertify changed candidates under the shared review loop.
5. If possible, land an unrelated change on the default branch and confirm `gh pr view --json mergeStateStatus` becomes `BEHIND` and the merge button is blocked until `gh pr update-branch` (or a rebase) re-runs CI.
6. Confirm the merge is blocked while any `ci-*` check is pending or failed.
7. Confirm the merge rule end to end: immediately after `gh pr ready` and before the new run completes, `gh pr checks` may still show the draft-phase `skipped` check — record that this is not accepted as merge evidence; merge only after the latest post-ready `ci` run on the live head reports `success` for every `ci-*` job.

Record head SHAs, run ids, and check names for each observation in the PR description.

## 8. Merge

Follow the shared review loop's [Merge path](../../_shared/REVIEW-LOOP.md#merge-path). When `mq mode` (§9) reads `direct` or `direct variant`: check any declared [post-merge CI health](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in), then `gh pr merge --squash --match-head-commit <live-head-sha>` (after `mq evidence` in `direct variant`). When it reads `queue`, follow [Queue mode](../../_shared/REVIEW-LOOP.md#queue-mode) (see also [ci-policy.md Agent convention](ci-policy.md#agent-convention)); on a `hold:` line, merge nothing and report the line to the owner. Then run the repository's usual post-merge steps (journal, tracking) once you hold a verified [closure receipt](../../_shared/REVIEW-LOOP.md#closure-receipt).

## 9. Merge-queue variant

[ci-policy.md](ci-policy.md#merge-queue-variant) defines the variant. Here the **owner** is the person who alone writes the target's rulesets, variables and repository settings, and the **merge-token holder** is the agent that grants merge turns on the target. `mq` is the merge-queue helper `<skill-base-dir>/../_shared/scripts/mq`. A readback is `mq mode` on the target unless the step names another read. These procedures are authoritative.

### Adopt the variant

Adoption lands in direct mode. It skips §6: the live rules stay as they are and are recorded in `dormant_baseline`, so there is no ruleset write and no legacy-protection delete. These steps replace §3.1; §3.2–§3.7, §4, §5, §7 and §8 apply as for the standard.

0. Precheck, read-only. The repository is organization-owned (`gh api repos/<o>/<r> --jq .owner.type` reads `Organization`); its origin is trusted: `allow_forking` is false and the organization's private-fork policy has been checked; [platform eligibility](pipeline.md#eligibility) has been verified independently of traffic; and the repository owner has authorized adoption. Read the merge-button settings `mq mode` compares in every mode: `allow_squash_merge` true and `allow_merge_commit`, `allow_rebase_merge`, `allow_auto_merge` and `allow_forking` false. Any of these that is not already so is an owner settings change, made before adoption.
   - No Actions variable named `MERGE_QUEUE`, matched case-insensitively, exists at repository scope or at organization scope visible to the repository. Read every page of both: `gh api --paginate repos/<o>/<r>/actions/variables` and `gh api --paginate repos/<o>/<r>/actions/organization-variables`. A match or an incomplete read stops adoption, and a present variable goes to the owner, because after adoption a variable at either scope reads `hold: policy pending-with-variable`, and `on` would switch on the placeholder before the vendored script is on the base.
   - The target's effective rules must already be a ruleset that `dormant_baseline` can record and that the shared comparator (`_shared/ci-queue/policy.sh`) accepts in dormant kind: required checks with their source pins (`integration_id`), strict up-to-date checking, and the `deletion`, `non_fast_forward` and `pull_request` protections. Read them with `gh api --paginate repos/<o>/<r>/rules/branches/<default>`. A legacy-only or unconfigured target first needs separately authorized direct-standard remediation (§6) and stops here until then. Supported dormant differences stay allowed, including ruleset bypass actors that `dormant_baseline` records.
   - Map every check context the live rules require to a job in the proposed variant workflow that still produces it, from a source that matches its pin. Additional lanes may still run. A required context with no producer needs a check rename, which is separate direct-standard work before adoption.
1. Record `dormant_baseline` before any ruleset change: today's live rules, bypass actors, and in `repository` the live `allow_auto_merge` and `allow_forking`. Copy `assets/ci.merge-queue.yml` to `.github/workflows/ci.yml` and `assets/merge-queue.json` to `.github/merge-queue.pending.json`, and fill in the policy: one `required_checks` name and `lanes` entry per `ci-*` job, `job_env`, the two runner labels, and that `dormant_baseline`. Change the workflow only where the policy says.
2. Vendor `_shared/ci-queue/policy.sh` as `scripts/ci-queue-policy.sh`, unchanged and executable.
3. For routing or integration health, qualify the [additional mutations](pipeline.md#qualification-and-rollback). Add the in-repository workflow contract validator, and set `workflow_contract_run` and the `Workflow contract` step to its exact invocation. Qualify it: run it on every file `_shared/scripts/testdata/mq/shape/materialize.sh <dir>` writes and record each row's specific failure. A row it accepts blocks adoption.
4. Expect `scripts/audit-ci.sh .` to report no deviations and, after the merge, `CI_AUDIT_RULESET=live scripts/audit-ci.sh .` to report `direct variant`. Before the adoption PR merges, the live audit reports a `RULES-MODE` deviation quoting `direct`, because the remote default branch is still on the direct standard.

### Re-standardize a variant repository

Re-standardizing brings an adopted repository back to the current shared definition: the current `assets/ci.merge-queue.yml` where the policy allows, a fresh copy of `_shared/ci-queue/policy.sh` as `scripts/ci-queue-policy.sh`, the `Placeholder` step body and `placeholder_sha256` from the current `_shared/ci-queue/placeholder.sh`, and current action pins. `scripts/select-ci-asset.sh` picks `ci.merge-queue.yml` for it, and the audit lists the work (`MQ-VENDOR`, `MQ-PLACEHOLDER-DIGEST`, `CI-SHAPE`, `CI-PIN`). The merge path follows the target's mode:

- `direct variant`, dormant included: an ordinary direct-mode PR through §3–§5, §7 and §8, with the variant asset; §6 does not apply, as in Adopt.
- `queue`: the [Policy change](#policy-change) procedure (hold and drain, the change as the sole queue entry), because a placeholder, vendored-script or pin change alters the shape or the policy.
- a `hold:` line: nothing merges; report the line to the owner.

### Forward: first activation

1. Prerequisites. On the production target: the qualification report is merged and every participant has confirmed. On a scratch target, the owner's approved run matrix replaces both.
2. The merge-token holder stops granting turns, confirms that the last turn, its post-ready CI run and its merge have drained, and records the **hold-start SHA**: the default branch's tip.
3. Check any declared [post-merge CI health](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in) (holding on `red` or `unknown` unless a targeted recovery or explicit operator override applies), then merge the policy activation PR, which renames `.github/merge-queue.pending.json` to `.github/merge-queue.json`.
4. The owner applies the queue ruleset (`assets/ruleset.merge-queue.json` with the target's checks). Readback: `hold: transition`.
5. Cancel every armed "Merge when ready" request: disable auto-merge on the PR (GraphQL `disablePullRequestAutoMerge`), then read back `autoMergeRequest: null`.
6. The owner sets the repository variable `MERGE_QUEUE` to `on`. Readback: `queue`.
7. Immediately before admitting the canary, re-read the armed requests, the queue entries and their history, the `merge_group` runs, and the default branch since the hold-start SHA. Route anything unexpected to the owner and keep the hold.
8. Check any declared [post-merge CI health](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in) (holding on `red` or `unknown` unless a targeted recovery or explicit operator override applies), then admit the canary PR with `mq enqueue` and follow it with `mq wait` to `merged`.
9. Release, only when every read is complete and all of these hold: `mq wait` exited 0 for the canary, with every lane's `Task` step on the landed SHA; the default branch since the hold-start SHA contains exactly the activation commit and then the canary commit; and the queue-entry history and the `merge_group` runs since the hold-start SHA show no entry or group run other than the canary's, including one that appeared and left. An incomplete read or anything else keeps the hold and goes to the owner as a cutover exception. Then the merge-token holder ends merge turns.

### Reactivation after a rollback

The active policy file is already present. Run Forward without step 3, with a new hold-start SHA; nothing but the canary reaches the default branch until it merges. In step 9 the default branch since the hold-start SHA contains only the canary commit.

### Abort before the forward ruleset write

When the activation PR has merged and the queue rule is not applied, the owner chooses: continue Forward from step 4, or revert the activation with a PR that renames `.github/merge-queue.json` back to `.github/merge-queue.pending.json`. The owner merges that PR, because `mq mode` can read a `hold:` line at this point and agents merge nothing on one. Readback: `direct variant` (dormant).

### Rollback to direct mode

1. The owner announces the direct-turn owner and the request channel: a message to that owner's session. An agent that cannot reach it asks the owner, who relays.
2. The owner deletes the `MERGE_QUEUE` variable. Readback: `hold: transition`.
3. While the queue rule stays:
   - dequeue every entry;
   - cancel every active `merge_group` run, found by run and by entry (`mq status`);
   - cancel the PR runs started while the variable was on;
   - cancel each armed "Merge when ready" request as in Forward step 5 and read it back;
   - write the owner's durable inventory: per PR, its head, base, author session, placeholder results and armed request;
   - return each listed ready head to draft (`gh pr ready --undo`).
4. Immediately before removing the rule, re-read the armed requests, queue entries, active `merge_group` runs, placeholder-capable PR runs and ready heads. On any incomplete or non-empty read, stop with the rule and the hold in place.
5. The owner removes the queue rule with one ruleset write that restores strict checking, the required checks and no bypass (`assets/ruleset.direct-variant.json`). Readback: `direct variant`.
6. The direct-turn owner grants turns one at a time. In its turn, each PR's own session reassesses its base, certifies and marks the PR ready again.

### Unexpected rule loss

The procedure starts when a target that was in `queue` reads either line:

- `hold: unsafe`: `MERGE_QUEUE` is on without the queue rule, and the remaining rules match the direct policy.
- `hold: policy` while `MERGE_QUEUE` is on and the default-branch rules have no `merge_queue` rule. `policy` outranks `unsafe`, because the remaining rules also differ from the direct policy.

To tell a rule loss from another `hold: policy`, the owner reads every page of the rules (`gh api --paginate repos/<o>/<r>/rules/branches/<default>`: no rule of type `merge_queue` on any page) and the variable (`gh api repos/<o>/<r>/actions/variables/MERGE_QUEUE`: value `on`). Recovery starts only after both reads complete and succeed. If any page or the variable cannot be read, keep admissions held, leave the ruleset untouched, and go to the owner.

1. Hold admissions.
2. The owner restores the approved queue rule.
3. Inspect the default branch from the last known-good SHA for direct merges.
4. Placeholders that started after the loss failed, but placeholder results that went green before it survive and can satisfy a direct merge. List every open ready head with green placeholder results and return it to draft as in Rollback step 3.

### Policy change

A rules-only or workflow-shape change to the active policy. A shape change updates `workflow_contract_run`, `placeholder_sha256` or `lanes` together with the workflow, in the same PR.

1. Hold and drain the queue. The owner announces the admission hold to every session that enqueues and names one coordinating session. Each session confirms in its own thread that it has stopped `mq enqueue`; the coordinator keeps the confirmations, as at cutover, and a session that has not confirmed does not enqueue. The owner also holds native admissions (the merge queue's own button and any armed "Merge when ready" request, cancelled as in Forward step 5). Attempts already in the queue are allowed to finish or leave. Then complete reads (`mq status`, the queue entries and the `merge_group` runs) must show that the queue has no entries and no `merge_group` run is active. An incomplete read keeps the hold.
2. Check any declared [post-merge CI health](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in) (holding on `red` or `unknown` unless a targeted recovery or explicit operator override applies). The coordinator admits the policy PR as the sole entry with `mq enqueue`, and follows it with `mq wait`. It passes: the group's base policy and the live rules are still the old ones.
3. Only after `mq wait` ends `merged` for that PR, the owner applies the matching ruleset. Any other outcome keeps the hold, skips the ruleset write and goes to the owner.
4. The entry's receipt verifies the shape against its own candidate policy and the checks against the old base policy, so `mq wait` reaches `merged`.
5. The owner announces the release once `mq mode` reads `queue`.

A change the old required checks cannot pass goes through Rollback to direct mode, then the change, then Forward.

## Rollback

Restore the previous workflow files and required-check names from the pre-migration commit; rulesets can be updated with `--method PUT` to the previous check list. Never weaken or remove the required check merely to unblock a merge.
