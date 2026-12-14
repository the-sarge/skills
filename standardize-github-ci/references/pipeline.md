# Managed CI pipelines

Use this runbook for runner routing, a split pipeline, or both. The [migration checklist](migration.md) owns approvals and live transitions. The [validation guide](validation.md) owns the cost comparison. Keep existing protections while qualifying new behavior.

## Eligibility

Run `scripts/queue-eligibility.sh OWNER/REPO` from the installed skill. [GitHub supports queues](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/configuring-pull-request-merges/managing-a-merge-queue) for public organization repositories and private organization repositories on Enterprise Cloud. The `platform` field describes GitHub availability. The `recommendation` also checks the managed trust requirement. [Public repositories allow forks](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-repository-settings/setting-repository-visibility), so retain their current delivery mode. On private repositories require confirmed fork restrictions before recommending the queue. Prefer queues wherever both conditions hold, including quiet repositories used by independent agents. A personal repository uses direct merges. An unreadable plan or unsupported visibility needs verification. Preserve the existing mode while resolving uncertainty.

A recommendation cannot switch modes. Require owner authorization, a trusted origin, organization private-fork policy verification, squash-only settings, qualified clients and the full [adoption precheck](migration.md#adopt-the-variant). Keep fork-enabled repositories on their existing safe path until those requirements are met. Never transfer a repository or disable forks to satisfy this skill. Treat a required owner action as an explicit migration dependency. Never infer current mode from eligibility or file presence. Use `mq mode`.

## Generation

In an approved dedicated worktree, place one profile at `.github/ci-pipeline.json`. Use Python 3.10+, jq, mikefarah yq v4, Git, actionlint, Task and the installed skill alongside `_shared`. Verify that `_shared/ci-queue/routing.jq` is present on every client before adopting either queue extension. Use `gh` for live reads and reporting. Do not copy a profile until the lane list, runner labels and dependencies match the repository.

| Field | Contract |
|---|---|
| `branch` | Exact default branch name |
| `go` | Optional pinned Go patch version. Required by the existing queue setup. |
| `required` | Direct mapping of job ID to `runs_on` and `timeout_minutes`, with optional `independent` on extra lanes, or the string `policy` for a queue-capable deployment. Omit to add asynchronous validation to an unchanged direct workflow. |
| `shadow` | Set to `true` only while establishing the first verified checkpoint on an existing managed queue. Keep all existing required work and omit `post_merge_health` during this stage. |
| `async` | Optional mapping of `main-<lane>` to runner and timeout. Omit for a single tier. Every entry runs the matching Task target. |
| `async_docs` | Optional list of reviewed documentation globs for asynchronous checks. Omit to run the full matrix on every retained push. As in shell `case`, `*` spans directory separators. |
| `redispatch` | Optional boolean, default `false`. Enable only with approval for the reporter to use `actions: write` to request replacement coverage for a displaced tip. |

Start with [direct routing](../assets/ci-pipeline.json) or [queue and split](../assets/ci-pipeline.split.json). Combine the direct `required` mapping with `async` for a direct split. For a single-tier queue, use `required: "policy"` without `async`. A queue deployment uses exactly one [pending or active policy](../assets/merge-queue.json). Fill its existing workflow validator, labels, required checks, task map and rules first. Add `post_merge_health: true` to the policy only for an active managed split after bootstrap. Omit that key otherwise. The shared schema, route definitions, workflow validator and all clients must be upgraded before rolling out either extension. The vendored policy script has changed. Audit existing deployments for `MQ-VENDOR` and follow [re-standardization](migration.md#re-standardize-a-variant-repository) even if the new fields are unused.

From the skill directory run the following. The default comparison is read-only. `--write` replaces managed files only after approval. Inspect differences before and after writing. Remove obsolete generated files explicitly in the reviewed migration, preserving any previous custom obligations.

```sh
python3 scripts/render-pipeline.py "$REPO" --write
python3 scripts/render-pipeline.py "$REPO"
scripts/audit-ci.sh "$REPO"
CI_AUDIT_RULESET=live scripts/audit-ci.sh "$REPO"
```

With `required` the renderer owns `ci.yml`, the classifier, the route helper when used and the vendored queue policy script for queue deployments. With `async` it owns `main-ci.yml`, `verify-ci.yml` and the [Go helper](../assets/scripts/main-ci/) under `scripts/main-ci/` with its [health command](../assets/scripts/main-ci-health.sh) at `scripts/main-ci-health.sh`. The regression tests stay in the skill. Review any existing implementation before replacing it. Retire the earlier `scripts/ci-main.py` and update all callers together. It never writes settings, the policy JSON, a Taskfile, release workflow or owner rules. A profile mismatch is `CI-PIPELINE`. Missing lane targets are deviations. The audit cannot prove the meaning of a Task body.

Merge the [base tasks](../assets/Taskfile.ci.yml) and useful [affected checks](../assets/Taskfile.affected.yml) into the repository's Taskfile. Replace every sample body. Keep unconditional checks in `task ci` or outside any conditional shortcuts. Each routed `ci-<lane>` must actually run its native checks when invoked. Remove redundant exclusions inside those targets. Keep deep checks in purpose-named targets, with the approved subset in `main-*`. A scheduled or release workflow must remain independent of PR classification.

## Runner selection

Keep `ci-required` on a readily available Unix runner with only common mandatory work and any bounded primary checks. A single required job already on a scarce host must first move to a light runner and split out its native obligations under separately approved required names. Account for that ruleset change before queue adoption. An additional lane can declare a space-separated set of reviewed paths proven independent of it. For example, a queue policy can contain the following lane alongside `ci-required`.

```json
"ci-macos": {
  "setup": "unix",
  "runs_on": "macos-latest",
  "timeout_minutes": 30,
  "independent": "README.md docs/guides/*.md LICENSE"
}
```

Every generated required Task uses the event base and the checked-out integration SHA. Reserve `CI_HEAD_SHA` and `CI_BASE_SHA` for those values. The common job classifies the integration range and emits one decision per routed lane. The [runner expression](https://docs.github.com/en/actions/reference/workflows-and-actions/contexts#context-availability) uses literal labels from the profile. Only an exact light decision selects the common runner. The required consumer checks out the same integrated commit and rechecks the whole range, including both sides of renames. A light result omits native setup and the native Task body. The job still executes and proves independence. Missing or stale output, a mismatched checkout or contradictory evidence fails the gate. A same-head infrastructure retry must rerun the entire workflow so all decisions share an attempt. Failed common checks block merging. No skipped job supplies evidence.

In queue mode every lane still validates its placeholder on ready PRs. Selection runs on the actual merge group with its own base and head. The same workflow in dormant direct mode selects on the PR merge commit. Keep routes independent of plan order, paths out of commands and runner labels, environment-specific values off routed jobs, and shared inputs outside every shortcut. The planner adds a dependency on the common job. Measure that cost on source changes too.

Generated routing covers independent lanes using the standard setup. Preserve specialized service, artifact exchange, custom setup or privileged lanes in their qualified workflow until their exact requirements have a supported equivalent. Never delete a dependency, grant extra permissions or silently turn a required lane into a post-merge check to fit this template. A repository can keep Task-level selection without changing its workflow.

## Async operation

Use a split only when meaningful checks materially delay integration, their failure can safely be recovered after merge, the owner approves the move and exact release protection is available. Keep complete fast suites together. The following steps are required for a split.

1. Confirm that the repository permits the reporter to fast-forward `ci/green` and manage issues. Reserve the `ci:main-red` label for one automated incident. Ensure writes are limited to the trusted default-branch reporter. Supply Go 1.23+, Bash, Git and authenticated `gh` on health-check hosts, including lightweight and native queue runners before their first guard. Use a github.com `origin`. The classifier and reporter set up Go even for projects in other languages. The helper uses only the standard library. Local and queue checks read the profile at the live default-branch tip. Workflow jobs use the profile at their exact checkout. Keep the reporter on a trusted ephemeral runner. Validate any self-hosted toolchain support before applying.
2. Shadow the proposed `main-*` targets and compare coverage with the previous gates. Establish the first green run before enabling dependent health checks or moving blocking work. On an existing managed queue, first add `async` and `shadow: true` to the profile with `required: "policy"`. Keep the queue policy and the entire required workflow unchanged. Check that diff before landing. Keep admission on the existing procedure until the default branch has a successful authoritative run and verified ref. In a separately approved policy change remove `shadow` and enable `post_merge_health: true` together. Verify group evidence before moving any blocking work. A managed queue split requires health steps on both sides of each group lane, including the lightweight path. Existing repositories with custom health semantics must reconcile those with their own validator before adoption.
3. Declare `./scripts/main-ci-health.sh` in the target's agent instructions and integration procedure, along with `refs/heads/ci/green`, incident ownership and any scoped tracker exception. Follow the [shared health contract](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in) before direct merge and queue admission. Retain any required check after admission waits. Recheck the group at start and end. A post-check change of health can still race the actual merge.
4. Each default-branch push enters one [coalescing group](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency). Active validation finishes and newer pending work replaces older pending work. By default every comprehensive lane runs on each retained checkpoint. The optional `async_docs` shortcut considers the entire change since `ci/green`, including displaced pushes. A successful docs-only run can clear health without advancing the ref or qualifying a release. Advancing the ref requires all configured lanes to pass on the same attempt with matching checkout and Task evidence. Only the reporter can advance the verified ref, using a [fast-forward update](https://docs.github.com/en/rest/git/refs#update-a-reference). It opens or updates the incident on failure and closes it after covering recovery. A run superseded by a later verified commit cannot move the pointer backward.
5. A healthy tip returns `green`. Genuine active validation with verified history can return `pending`, including a two-minute registration grace period for new commits. Both exit 0. An unresolved validation failure or open incident can return `red` (exit 1). A failed reporter, incomplete coverage or unreadable evidence can return `unknown` (exit 2). A newer pending run cannot clear an earlier failure, even if incident creation failed. Hold unrelated merges on either. Read the incident and compare the verified revision with the failed revision. If the newest tip lacks authoritative coverage, request an approved `main-ci.yml` dispatch against the live default branch. Confirm full coverage and readback before releasing the hold.
6. During a hold allow only a reviewed fix-forward, revert or explicit owner exception. On a queue deployment the owner may authorize the exact integrated tree via the repository variable `CI_MAIN_RECOVERY`. Its value is `<group-base-sha>:<recovery_key>:<approved-tree-sha>`. Copy `recovery_key` from the current health response. It identifies the failed revision or an explicitly recoverable `unknown`. If absent, keep the hold. Compute the tree with `git merge-tree --write-tree <base> <approved-head>` after confirming a clean merge. Hold unrelated admissions, verify the exact entry and remove the authorization immediately afterward. Incomplete API reads still stop integration. Treat a failed health step as a hold, investigate mixed failures and use only the approved recovery path. Never count a hold as a product pass or grant a retry automatically.

### Diagnostics and release

For a focused native diagnostic use `verify-ci.yml` on the default branch with the full reachable `revision` and one `lane`. It has read-only permissions and separate execution. It never changes trunk health. Keep extended stress work in scheduled or explicit deep workflows.

Before publication run `task release-gate` and require `./scripts/main-ci-health.sh --exact "$RELEASE_SHA"` to exit 0 for the exact release commit. A later verified descendant cannot qualify it. When coalescing omitted the commit, request an authorized `verify-ci.yml` dispatch with that exact revision and `lane=all`. Require `./scripts/main-ci-health.sh --exact "$RELEASE_SHA" --run "$RUN_ID"` to exit 0. Retain the revision, run and attempt with the release evidence. Never publish on an incomplete response, skipped lane, single diagnostic or stale receipt.

## Qualification and rollback

From the skill directory run `GOWORK=off go -C assets/scripts/main-ci test -count=1 .`, `bash assets/scripts/main-ci-health_test.sh` and `python3 -B scripts/test-pipeline.py`. The latter runs the generated classifier and reporter against a simulated GitHub API, then checks queue admission and exact release qualification. In the target, verify the [selection matrix](validation.md#verify-the-recommendation), compare generated files, lint all workflows and test every Task body. Add repository validator mutations for changed runner labels, missing planner dependencies, wrong route outputs, removed pre/post health checks, skipped native tasks and permission drift. Retain every shared queue mutation. Test draft, ready, direct, placeholder, group, applicable and independent paths on the approved scratch target. Include real runner labels, receipt mismatches, cancellations, full reruns, overlapping pushes, stale completion, incident deduplication, red-to-green recovery, displaced-tip recovery and exact release rejection and acceptance.

Record live run IDs and revisions. Do not claim activation, time savings or merge safety based on fixtures alone. Restore the previous workflow, targets, helpers and matching required contexts together if coverage or performance regresses. For an active queue follow the [owner rollback](migration.md#rollback-to-direct-mode) or drain and apply the [policy-change procedure](migration.md#policy-change). Never weaken rules to work around rollout drift.
