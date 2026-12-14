# Portfolio GitHub CI Standard

## Contents

- [Purpose](#purpose)
- [Responsibility boundary](#responsibility-boundary)
- [Required workflow](#required-workflow)
- [Required jobs](#required-jobs)
- [Taskfile contract](#taskfile-contract)
- [Default-branch ruleset](#default-branch-ruleset)
- [Non-required workflows](#non-required-workflows)
- [Runners](#runners)
- [Merge-queue variant](#merge-queue-variant)
- [Review-tool agnosticism](#review-tool-agnosticism)
- [Agent convention](#agent-convention)
- [What the standard forbids](#what-the-standard-forbids)

## Purpose

Every repository has draft-gated, individually required checks with stable names and a squash-only default-branch ruleset. The direct workflow tests ready PRs. The [merge-queue variant](#merge-queue-variant) also handles integration on `merge_group`. Both keep the same obligations for a given change. Select the [validation model](validation.md#choose-coverage-and-timing-independently-of-merge-mode) independently of merge mode. Keep the whole gate when it is fast, select affected tests when inputs are known, and move comprehensive coverage after merge only with explicit approval and tested recovery.

The structural audit checks the workflow contract. Its advisory section lists declared selection inputs. Assess efficiency separately using [representative attempts](validation.md#measure-the-current-path). A clean structural audit establishes neither suitable coverage nor efficient execution.

## Responsibility boundary

| Layer | Owns |
|---|---|
| `.github/workflows/ci.yml` | Trigger, draft and same-repo guards, concurrency, permissions, timeouts, runner per job, pinned setup steps, one `task` call per job |
| Taskfile and `scripts/ci-classify.sh` | Select the union of applicable checks in `ci` and `ci-<lane>`. Keep mandatory checks on every path and a complete pre-merge fallback in `check`. |
| Default-branch ruleset | Require PR, required `ci-*` checks, strict up-to-date (the variant: per merge mode, see [Merge-queue variant](#merge-queue-variant)), no force-push or deletion, squash-only |
| Agent and review loop | Open PRs as drafts, review out of band, mark ready when locally certified; the shared [review loop](../../_shared/REVIEW-LOOP.md#merge-path) owns both direct and queue merge execution, and [Agent convention](#agent-convention) summarizes the CI-layer constraints (queue admission follows the [Agent convention](#agent-convention) and [Queue mode](../../_shared/REVIEW-LOOP.md#queue-mode)) |

## Required workflow

[Managed workflows](pipeline.md) add two supported extensions to the base contracts below. A producer can publish per-lane decisions and an individually required consumer can depend on that producer to choose between two fixed labels. A split queue can check default-branch health around integration. Only the exact generated shapes, including the [routing transform](../../_shared/ci-queue/routing.jq), qualify for these exceptions.

Every repository has `.github/workflows/ci.yml` copied from [`assets/ci.yml`](../assets/ci.yml). The hand-maintained direct workflow is byte-identical across repositories except `runs-on`, any additional `ci-<lane>` jobs, and the **toolchain setup step**: the asset ships `actions/setup-go` because most of the portfolio is Go, but that one step is the language slot — a repository with a different toolchain replaces it with its own SHA-pinned setup step(s) — keeping `cache: false` (see [Runners](#runners)) — and a repository with no toolchain to install (for example a pure-shell repository) deletes it. Checkout with `fetch-depth: 0`, the pinned `setup-task` step, the guard, timeout, permissions, concurrency, and the single `task` call are fixed. A repository on the [merge-queue variant](#merge-queue-variant) copies `assets/ci.merge-queue.yml` instead.

- Trigger: exactly `pull_request` with `types: [opened, synchronize, reopened, ready_for_review]`. No `push`, `workflow_dispatch`, `pull_request_target`, `paths`, `paths-ignore`, or `branches` filters.
- Concurrency: `group: ci-${{ github.event.pull_request.number }}`, `cancel-in-progress: true`.
- Permissions: `contents: read` at workflow level and nothing else unless a Taskfile target demonstrably needs more.
- Every job: `if: ${{ !github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository }}`, `timeout-minutes`, third-party actions pinned to full commit SHAs, `actions/checkout` with `fetch-depth: 0` so `scripts/ci-classify.sh` can compute a merge base.

Why drafts are safe, and what they are not: the job-level `if` skips the job on draft PRs, but GitHub still publishes a `ci-required` check run with conclusion `skipped` and counts `skipped` as passing for required checks. That is harmless while the PR is a draft, because GitHub refuses to merge drafts regardless of checks. The moment the PR is marked ready, the run started by marking it ready executes on the live head and its check run supersedes the skipped one; every later push starts another. The agent convention therefore never treats a `skipped` conclusion as evidence: it merges only after the latest `ci` workflow run started after the PR was marked ready (or, in plain direct mode, by a later push; `direct variant` requires a fresh ready event after a push per [Direct mode](../../_shared/REVIEW-LOOP.md#direct-mode)) on the exact live head has completed with conclusion `success` and every `ci-*` job in that run reports `success` — see [Agent convention](#agent-convention).

## Required jobs

The workflow contains one or more required jobs, each a required check in its own right:

- `ci-required` (always present) runs `task ci`.
- `ci-<lane>` (optional, e.g. `ci-race`) runs `task ci-<lane>`. Use one when a lane must block merging *and* needs its own runner or timeout. Each `ci-<lane>` job repeats the guard, timeout, and pinned setup steps, sets its own `runs-on`, and appears in the ruleset's required checks.
- A job may add a job-level `env:` mapping repository secrets or variables the Taskfile target consumes (for example a private-module token), and a `ci-<lane>` job may declare `services:` or `container:` when the lane needs them; the Taskfile still owns what runs. Apart from the cross-runner exchange below, nothing else varies.
- No job uses `strategy.matrix`, and no job aggregates or summarizes other jobs (no step or expression reads `needs.<job>.result`). Every `ci-*` job is individually required, so the merge is blocked unless each one reports a real success: a missing check blocks, a failed origin blocks through its own red check, and a downstream job skipped after an origin failure is harmless because the origin already blocks. That is the fail-closed guarantee, and it needs no aggregation script.
- Outside [generated routing](pipeline.md#runner-selection), `needs:` is permitted only for a **cross-runner artifact exchange**: a destination `ci-<lane>` job (never `ci-required`) that must consume an artifact produced on a different runner in the same run (for example, bundles created natively on Linux, macOS, and Windows, each verified on every other OS). Conditions: every `needs` target is a `ci-*` job in the same `ci.yml` (so it is itself a required check and a failed upstream blocks the merge through its own check, not through a skipped downstream); the downstream job keeps the standard guard and calls no status function at all — `always()`, `failure()`, or `cancelled()` would run it after an upstream failure, and `!success()` or `success() == false` would skip it after a green upstream, where a skipped required check counts as passing; artifacts move with SHA-pinned `actions/upload-artifact` / `actions/download-artifact` steps inside the run (the job still has exactly one `task` run step); no job in the graph uses the `needs` context in any expression for anything other than an outputs access (`needs.<job>.outputs.<name>` and bracket equivalents are fine; `.result`, `.conclusion`, `needs.*`, `toJSON(needs)`, and any other use are aggregation and are rejected); and the job graph is recorded in the repository's migration notes. Write each OS job out explicitly rather than using a matrix so check names stay stable. Committing representative fixtures is a backward-compatibility test, not a substitute for the same-run exchange, and belongs in a non-required workflow.

Choice rule, three ways: a lane that is merge-blocking today **and** needs its own runner or timeout becomes a `ci-<lane>` job; a lane that is merge-blocking on the same runner as `check` does not get a job — fold into `task check`; a lane that is not merge-blocking moves to a [non-required workflow](#non-required-workflows). A lane that only matters for some paths stays conditional by being path-gated inside its target (see the Taskfile contract), not by becoming several jobs.

## Taskfile contract

Merge [the base tasks](../assets/Taskfile.ci.yml) into `Taskfile.yml`. Optionally overlay [affected checks](../assets/Taskfile.affected.yml) after mapping the [inputs and fallback](validation.md#affected-checks). Copy [the classifier](../assets/ci-classify.sh) to `scripts/ci-classify.sh` unchanged. Every required job still starts on its designated runner before Task selection during a full gate.

- `ci` uses the classifier. The default runs `docs-check` on reviewed prose and `check` otherwise. Affected selection adds narrower paths only after `--only` proves that the entire diff is covered. Run the union of affected checks. Empty or uncertain comparisons run the complete gate or fail.
- `docs-check`: repository-owned documentation checks.
- `check` runs all ordinary pre-merge checks for the primary lane, including the checks used on narrower paths. A repository may retain comprehensive validation here or follow the [approved split](validation.md#splitting-pre-merge-and-post-merge-validation).
- `ci-<lane>` runs its body unless the entire diff is proved independent. See `ci-platform` in the base tasks. `CI_MATCH_GLOBS='<globs>' scripts/ci-classify.sh` tests whether any input matches and reports `matches=true` on uncertainty. Use that positive test for the union within a covered set. An inapplicable body logs the decision and the required job still reports a real success. Select tests inside the Taskfile. Managed workflows can prove a lane independent before allocating its native runner.
- `release-gate` (when the repository publishes releases): the validation a tag-push release workflow runs before publishing; repository-owned, typically `check` plus the deep checks the PR gate deliberately skips.
- `CI_DOCS_GLOBS` declares reviewed prose paths. Set it explicitly. The classifier retains its historical default when unset. An explicitly empty list disables the prose shortcut. Audit Markdown, embedded resources, fixtures and instructions for consumers before including them. Use `--only` for a complete allowlist and `CI_MATCH_GLOBS` for membership in each independent group.

`task ci` behaves identically on a laptop and in CI, so a wrong classification is reproducible locally without pushing.

## Default-branch ruleset

Apply [`assets/ruleset.json`](../assets/ruleset.json) to every direct-standard repository's default branch, replacing legacy branch protection where present. A repository on the [merge-queue variant](#merge-queue-variant) has the rules its merge mode names, which only the owner writes. Ruleset changes are external mutations and require explicit operator authorization.

- Require a pull request before merging.
- Required status checks: every `ci-*` job in `ci.yml`, sourced from the GitHub Actions integration (`integration_id` 15368). Add `ci-<lane>` contexts to the asset's list per repository.
- Strict required status checks (branch must be up to date with the default branch): GitHub, not the agent, blocks a merge when the default branch has advanced since CI ran; updating the branch re-runs CI. The merge-queue variant keeps strict on in direct mode and turns it off in queue mode, where the queue tests every entry on the latest base.
- Block force pushes and deletion.
- Allowed merge methods: squash only.

## Non-required workflows

Deep tests, fuzzing, security scans, cross-platform builds, and release publication keep their own workflows and names. They may use `schedule`, `push: tags`, `workflow_dispatch`, or — strictly for repository-declared post-merge validation on the default branch — `push: branches: [<default-branch>]`. They may not use `pull_request`, `pull_request_target`, or `merge_group`, and they are never required checks. For non-required branch-push workflows (leaving tag-only `push: tags` workflows to `WF-RELEASE-GATE`), the audit reports `WF-PUSH-BRANCH` on unfiltered `push`, `branches-ignore`, multi-branch or glob `push.branches`, and — whenever an authoritative default branch is available from `CI_AUDIT_RULESET=live` or `refs/remotes/origin/HEAD` — any single branch that does not match it. Offline audits without an authoritative default branch do not guess `main`; verifying that a single-branch push workflow is repository-declared post-merge validation (and matches the default branch when no authoritative default branch is available) remains manual. Every job in them still sets `timeout-minutes` and pins actions (a job that only calls a reusable workflow via `uses:` cannot carry `timeout-minutes`; the called workflow's jobs own theirs). They call purpose-named Taskfile targets, never `task ci` or `task ci-<lane>`. The names are fixed where it matters: every tag-push release workflow runs `task release-gate` (repository-owned; recommended `check` + deep checks such as race, vulnerability scan, and SAST, with bounded fuzzing left to the nightly when it is slow or flaky) before publishing, and the audit reports `WF-RELEASE-GATE` / `TASK-RELEASE-GATE-MISSING` when it does not; scheduled workflows should use `nightly` (or a descriptive name when a repository has several). Never `task ci`: those are the PR merge gate — deliberately the fast path, classified against a PR merge base that does not exist on a tag or schedule — so a release workflow that calls `task ci` validates less than it appears to.

## Runners

For a private repository, prefer a self-hosted runner label when one exists; otherwise `ubuntu-latest`. Route by job (`ci-<lane>` with its own `runs-on`), never by matrix inside a required job. Count GitHub-hosted runners in required jobs separately: a required job starts its runner on every non-draft same-repository PR run — docs-only changes included, because checkout and setup precede the classifier and only then can the target exit early — so distinguish hosted usage from self-hosted occupancy. Managed routing changes which machine starts before that job begins. Its cheap path still consumes a runner. Keep required lanes on self-hosted labels; hosted platform matrices belong in `release-gate` or a scheduled workflow unless they are genuinely merge-blocking. `actions/setup-go@v7` and `arduino/setup-task@v3` are Node 24 actions; a self-hosted runner image must be recent enough to run Node 24 or the setup steps fail before `task ci` starts.

No job on a self-hosted runner label uses the GitHub Actions cache — in `ci.yml` or any other workflow. `actions/setup-go` steps in such a job set `cache: false` because that action's cache input defaults to true (the asset ships it; a replacement toolchain setup keeps it); setup actions whose cache input is off by default (`actions/setup-node`, `-python`, `-java`, …) leave it unset — `cache: false` is not a valid value for their string-typed package-manager inputs, and enabling the cache is the deviation — and no `actions/cache` step appears. The direct standard triggers CI only on `pull_request`, so every cache entry is scoped to `refs/pull/N/merge` and is never restored by a later run; the variant's `merge_group` runs are scoped to their temporary `gh-readonly-queue/…` branch, which no later run reads either: the cache is write-only upload cost per job that also fills GitHub's 10-GB per-repository quota, and on a warm self-hosted substrate it re-uploads state the runner already holds locally. Cache locality for self-hosted lanes belongs to the runner substrate (the infra repository's decision 0017), never to GitHub's cache. Hosted-runner jobs may keep the action default. The audit reports `CI-CACHE` / `WF-CACHE` for every job it can classify: a job is self-hosted when any literal `runs-on` label is not a hosted one, even beside expression labels; a job whose only runner evidence is an expression (for example `runs-on: ${{ matrix.runner }}`) cannot be classified at audit time, so the audited guarantee is that canonical subset, not universal. The managed audit also inventories each routed job’s path patterns, lightweight runner and native runner. The base merge-queue variant's runner expression names two literal labels, the placeholder's and the lane's; the audit classifies both literal labels, and the job is self-hosted when either is.

## Merge-queue variant

A repository that merges through GitHub's merge queue uses this variant of the standard. It is for an organization-owned repository with a trusted origin, demonstrated at adoption by `allow_forking` false and a check of the organization's private-fork policy, regardless of merge volume. Prefer this variant on every [eligible repository](pipeline.md#eligibility) that meets the trust requirements. The repository owner authorizes adoption, and the plan records that decision ([migration §9](migration.md#adopt-the-variant)). Adoption also needs the merge-button settings `mq mode` compares in every mode: squash only (`allow_merge_commit` and `allow_rebase_merge` false), with `allow_auto_merge` and `allow_forking` false.

Once a repository carries the variant's signal, `scripts/select-ci-asset.sh <repository-path>` picks its asset: `ci.merge-queue.yml` when `.github/merge-queue.json` (the active policy) or `.github/merge-queue.pending.json` (the pending policy) exists or any workflow mentions `merge_group` (the literal text counts, comments included), and `ci.yml` otherwise. Apply, the [re-standardize procedure](migration.md#re-standardize-a-variant-repository) and the audit all use its answer. Every audit, direct or variant, asks it first, so its refusals stop the audit of either standard with exit 2: a dot-prefixed `*.yml` or `*.yaml` workflow, an unreadable workflow, or a workflow with a backslash that mikefarah yq v4 is unavailable to read or cannot parse.

The variant is as fixed as the standard. Its definition is code in the skills repository's `_shared`. The merge-queue helper `mq` runs as `<skill-base-dir>/../_shared/scripts/mq <command>`, the shared-helper convention in the skills repository's README; `mq shape` checks `ci.yml` against the repository's policy, and `_shared/ci-queue/policy.sh` holds the version-1 policy schema and the comparison of live rules with a policy. What a repository varies lives in its policy:

| File | Content |
|---|---|
| `.github/workflows/ci.yml` | `assets/ci.merge-queue.yml`, changed only where the policy says |
| `.github/merge-queue.pending.json`, renamed `.github/merge-queue.json` at activation | the policy, from `assets/merge-queue.json`: `required_checks`, `lanes` (`runs_on`, `timeout_minutes`, `setup` `unix` or `windows`, optional `env`), `job_env`, `placeholder_label`, `workflow_contract_run`, `placeholder_sha256`, the queue and direct rules, and `dormant_baseline` (the rules while the policy is pending) |
| `scripts/ci-queue-policy.sh` | an unchanged, executable copy of `_shared/ci-queue/policy.sh` |
| the workflow contract validator | the repository's own check of `ci.yml` against its policy; `workflow_contract_run` is its exact invocation |

The optional policy fields `lanes.<additional-check>.independent` and `post_merge_health: true` select [generated routing and integration health](pipeline.md). Only the health extension grants `actions: read` and `issues: read` alongside `contents: read`. Every participating helper and repository validator must recognize the exact selected shape.

The base shape, which `mq shape` checks line by line:

- Triggers: `pull_request` with the standard's types, plus `merge_group`. Concurrency group `ci-${{ github.event.pull_request.number || github.event.merge_group.head_sha }}`, `cancel-in-progress: true`.
- Job guard: `github.event_name == 'merge_group'`, or the standard's draft and same-repository guard.
- Runner: `${{ (<placeholder predicate>) && '<placeholder_label>' || '<lanes.<job>.runs_on>' }}`, where the **placeholder predicate** is `github.event_name == 'pull_request' && github.event.pull_request.base.ref == github.event.repository.default_branch && vars.MERGE_QUEUE == 'on'`.
- Steps: `Placeholder` first, before checkout, only when the predicate holds; its body is `_shared/ci-queue/placeholder.sh` without the first line, pinned by `placeholder_sha256`, and it passes only while the live rules match the active policy at the PR's base. Then checkout, `actions/setup-go` with `cache: false` (the variant has no toolchain slot), the Task setup (`arduino/setup-task`; on a `windows` lane `./scripts/ci-setup-windows-task.ps1` and `./scripts/ci-setup-windows-git.ps1` under `shell: powershell`), `Report tool versions` and `Task`, each only when the predicate does not hold. `ci-required` also runs `Workflow contract` (`workflow_contract_run`) and `Queue policy` (`./scripts/ci-queue-policy.sh group`) on `merge_group`.
- Job `env`: `CI_BASE_SHA: ${{ github.event.merge_group.base_sha }}` plus `job_env` and the lane's `env`. A `merge_group` run has no `GITHUB_BASE_REF`, so `scripts/ci-classify.sh` diffs against `CI_BASE_SHA`.

In queue mode a ready PR's run is only the placeholder, and the full gate runs once, in the queue, on the group commit. In direct mode the predicate is false and every run is the full gate, as in the standard.

Add a lane as the standard does: a sibling `ci-<lane>` job without the `Workflow contract` and `Queue policy` steps whose `Task` step runs `task ci-<lane>`, its `required_checks` name and `lanes` entry in the policy, its context in both rulesets, and its Taskfile target. No job in another workflow has an ID or `name:` equal to a required check.

Adopting the variant needs the in-repository workflow contract validator. It rejects every row of the shared mutation corpus (`_shared/scripts/testdata/mq/shape/mutations/spec.tsv`, written out by `materialize.sh`), and qualification records its specific failure for each row. The template's `workflow_contract_run` is a placeholder that fails, and the audit reports it until replaced.

`mq mode` reads the default branch's live rules, rulesets, variables and settings and prints the merge mode:

| `mq mode` | Rules | `MERGE_QUEUE` | Merge path |
|---|---|---|---|
| `direct variant`, pending policy (dormant) | the policy's `dormant_baseline` | absent | direct |
| `direct variant`, active policy | `assets/ruleset.direct-variant.json`: the required checks, strict on, no bypass | absent | direct |
| `queue` | `assets/ruleset.merge-queue.json`: the `merge_queue` rule (squash, `ALLGREEN`, one entry at a time, 180-minute check timeout), the required checks, strict off, no bypass | `on` | queue |
| `hold: <reason> <detail>` | anything else | | none |

Repository auto-merge is off in every mode: the adoption prerequisite sets `allow_auto_merge` false, the dormant baseline records it, and the policy pins it false in queue and direct mode. Only the owner moves a repository between modes, by the [owner procedures](migration.md#9-merge-queue-variant).

For a variant the audit runs `mq shape ci.yml --policy <policy> --others .github/workflows` in place of the standard's structural checks (`CI-SHAPE`, one per line) and keeps the pin, cache, Taskfile, classifier and other-workflow checks. It also reports `MQ-POLICY-FILE` (both policy files, or a workflow that mentions `merge_group` with neither), `MQ-VENDOR` (`scripts/ci-queue-policy.sh` missing, edited or not executable), `MQ-CONTRACT-RUN` (the template's `workflow_contract_run`) and `MQ-PLACEHOLDER-DIGEST` (`placeholder_sha256` differs from the shared placeholder). An invalid policy is exit 2. Rules from a fixture are compared with the policy in the mode the fixture shows (`RULES-POLICY`); live rules are `mq mode`'s answer: `queue` and `direct variant` conform; `direct` (the remote default branch is still on the direct standard, as before the adoption PR merges) is `RULES-MODE`; `hold: indeterminate` and any `mq` failure are exit 2; any other hold is `RULES-MODE`. The audit finds `mq` and `policy.sh` in `_shared` beside the installed skill.

## Review-tool agnosticism

GitHub carries no review-tool state. There are no labels, inputs, statuses, comments, environments, or conditions that mention RAS or its verdicts. Draft status is the only signal and means "not ready for CI", nothing more.

## Agent convention

The shared [review loop](../../_shared/REVIEW-LOOP.md#merge-path) is the canonical source for merge execution in every mode; the target's `mq mode` selects the path. Direct (the standard, or `mq mode` reads `direct` or `direct variant`) follows [Direct mode](../../_shared/REVIEW-LOOP.md#direct-mode): open the PR as a draft; review and certify locally; `gh pr ready`; wait for the post-ready run described below; check any declared [post-merge CI health](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in); `gh pr merge --squash --match-head-commit <head>` (after `mq evidence` in `direct variant`). Queue (`mq mode` reads `queue`) follows [Queue mode](../../_shared/REVIEW-LOOP.md#queue-mode): the same steps through the post-ready run, whose `Placeholder` steps must succeed; check any declared [post-merge CI health](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in) before admission; then admit the certified head with `mq enqueue` and follow it with `mq wait` until GitHub ends the attempt: never `gh pr merge`, and repository auto-merge stays off. On a `hold:` line the agent merges nothing and reports the line.

A workflow run's `event` field is the trigger name, not the activity type, so both the draft-phase run and the post-ready run report `event: pull_request`; `ready_for_review` and `synchronize` appear only in the payload. Identify the post-ready run as the latest `ci` run on the live head created after `gh pr ready` (`gh run list --workflow ci.yml --commit <head> --json databaseId,createdAt,status,conclusion`), and require that in that run every `ci-*` job reports `success` — not `skipped` — via `gh run view <id> --json jobs` (or `gh pr checks <n> --json name,state`). A `skipped` conclusion left over from the draft phase is never merge evidence.

## What the standard forbids

These restrictions govern the required merge workflow. The separate post-merge reporter can read the results of its validation dependencies.

Dispatch inputs carrying PR head or base SHAs to satisfy merge requirements, commit statuses published to bridge a dispatched run into the ruleset, certification labels, `ready_for_review` used as a certification trigger, `needs:` edges outside a cross-runner artifact exchange or generated routing, any use of the `needs` context other than `needs.<job>.outputs.<name>` even inside a valid exchange, workflow-level change classification outside the managed routing contract or path filters on the required workflow, and any encoding of out-of-band review state in GitHub. Do not reintroduce them under other names. The merge-queue variant's `merge_group` trigger, placeholder predicate, runner expression and `MERGE_QUEUE` variable are its fixed shape, not an exception: they select the merge mode, never review state or the change's classification.
