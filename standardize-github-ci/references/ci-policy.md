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
- [Merge-queue option](#merge-queue-option)
- [Review-tool agnosticism](#review-tool-agnosticism)
- [Agent convention](#agent-convention)
- [What the standard forbids](#what-the-standard-forbids)

## Purpose

One CI shape for every repository: a `pull_request`-triggered workflow that skips draft PRs, one or more individually required jobs that each run one Taskfile target, and one identical default-branch ruleset. A repository using GitHub's native merge queue adds the `merge_group` trigger to that same `ci.yml` workflow and applies the [merge-queue ruleset](../assets/ruleset.merge-queue.json) (see [Merge-queue option](#merge-queue-option)); repositories with opt-in post-merge CI health may also add a single terminal `ci-health` job. The shape is identical across repositories so that any workflow, ruleset, or merge problem is the same problem everywhere. Cost control comes from drafts (no CI during review) and from a docs-only shortcut inside `task ci`, not from placeholder jobs or orchestration cleverness in YAML.

## Responsibility boundary

| Layer | Owns |
|---|---|
| `.github/workflows/ci.yml` | Trigger, draft and same-repo guards, concurrency, permissions, timeouts, runner per job, pinned setup steps, one `task` call per job |
| Taskfile and `scripts/ci-classify.sh` | What CI checks: `ci` decides docs-only vs. full, `docs-check` and `check` hold the repository's real commands, `ci-<lane>` holds any additional required lane |
| Default-branch ruleset | Require PR, required `ci-*` checks, strict up-to-date in direct mode (or `merge_queue` with `strict: false` in queue mode, see [Merge-queue option](#merge-queue-option)), no force-push or deletion, squash-only |
| Agent and review loop | Open PRs as drafts, review out of band, mark ready when locally certified; the shared [review loop](../../_shared/REVIEW-LOOP.md#merge-path) owns both direct and queue merge execution, and [Agent convention](#agent-convention) summarizes the CI-layer constraints (queue admission follows the [Agent convention](#agent-convention) and [Queue mode](../../_shared/REVIEW-LOOP.md#queue-mode)) |

## Required workflow

Every repository has `.github/workflows/ci.yml` copied from [`assets/ci.yml`](../assets/ci.yml). It is byte-identical across repositories except `runs-on`, any additional `ci-<lane>` jobs, an optional terminal `ci-health` job, the optional `merge_group` trigger/guard/concurrency additions ([Merge-queue option](#merge-queue-option)), and the **toolchain setup step**: the asset ships `actions/setup-go` because most of the portfolio is Go, but that one step is the language slot — a repository with a different toolchain replaces it with its own SHA-pinned setup step(s) — keeping `cache: false` (see [Runners](#runners)) — and a repository with no toolchain to install (for example a pure-shell repository) deletes it. Checkout with `fetch-depth: 0`, the pinned `setup-task` step, the guard, timeout, permissions, concurrency, and the single `task` call are fixed.

- Trigger: `pull_request` with `types: [opened, synchronize, reopened, ready_for_review]`, plus optional unfiltered `merge_group` when using GitHub's native merge queue. No `push`, `workflow_dispatch`, `pull_request_target`, `paths`, `paths-ignore`, or `branches` filters.
- Concurrency: `group: ci-${{ github.event.pull_request.number }}` (or `ci-${{ github.event.pull_request.number || github.event.merge_group.head_sha }}` when `merge_group` is enabled), `cancel-in-progress: true`.
- Permissions: `contents: read` at workflow level and nothing else unless a Taskfile target demonstrably needs more (a terminal `ci-health` job may declare job-level read-only `contents`, `actions`, `issues`, and `pull-requests` permissions).
- Every job: `if: ${{ !github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository }}` (prefixed with `github.event_name == 'merge_group' || (...)` when `merge_group` is enabled), `timeout-minutes`, third-party actions pinned to full commit SHAs, `actions/checkout` with `fetch-depth: 0` so `scripts/ci-classify.sh` can compute a merge base (except `ci-health`, which checks out the trusted base SHA at `fetch-depth: 1` or `0`).

Why drafts are safe, and what they are not: the job-level `if` skips the job on draft PRs, but GitHub still publishes a `ci-required` check run with conclusion `skipped` and counts `skipped` as passing for required checks. That is harmless while the PR is a draft, because GitHub refuses to merge or enqueue drafts regardless of checks. The moment the PR is marked ready, the run started by marking it ready executes on the live head and its check run supersedes the skipped one; every later push starts another. The agent convention therefore never treats a `skipped` conclusion as evidence: it merges or enqueues only after the latest `ci` workflow run started after the PR was marked ready on the exact live head has completed with conclusion `success` and every `ci-*` job in that run reports `success` — see [Agent convention](#agent-convention).

## Required jobs

The workflow contains one or more required jobs, each a required check in its own right:

- `ci-required` (always present) runs `task ci` (leave the `run:` step unnamed or name it `Task` so `mq` and `audit-ci.sh` identify it reliably).
- `ci-<lane>` (optional, e.g. `ci-race`) runs `task ci-<lane>` (unnamed or named `Task`). Use one when a lane must block merging *and* needs its own runner or timeout. Each `ci-<lane>` job repeats the guard, timeout, and pinned setup steps, sets its own `runs-on`, and appears in the ruleset's required checks.
- A job may add a job-level `env:` mapping repository secrets or variables the Taskfile target consumes (for example a private-module token), and a `ci-<lane>` job may declare `services:` or `container:` when the lane needs them; the Taskfile still owns what runs. Apart from the cross-runner exchange below, nothing else varies.
- No job uses `strategy.matrix`, and no job aggregates or summarizes other jobs (no step or expression reads `needs.<job>.result`). Every `ci-*` job is individually required, so the merge is blocked unless each one reports a real success: a missing check blocks, a failed origin blocks through its own red check, and a downstream job skipped after an origin failure is harmless because the origin already blocks. That is the fail-closed guarantee, and it needs no aggregation script.
- `ci-health` (optional, only for repositories with opt-in [post-merge CI health](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in)): a single terminal required job whose `needs:` lists every other required `ci-*` job in `ci.yml` (so it runs only after integration checks succeed, with no `always()`, `failure()`, `cancelled()`, or `success()` status functions and no `needs.<job>.result` reads). It runs on its own clean runner checking out the trusted base SHA (`ref: ${{ github.event.merge_group.base_sha || github.event.pull_request.base.sha }}`, `fetch-depth: 1` or `0`), carries read-only job-level permissions (`contents`, `actions`, `issues`, `pull-requests`), and runs `./scripts/main-ci-health.sh` (or `task ci-health`, leaving the `run:` step unnamed or naming it `Health gate` / `Health`) so candidate code never shares execution state with trunk-health evaluation.
- `needs:` is permitted only for (1) a **cross-runner artifact exchange** (a destination `ci-<lane>` job, never `ci-required` and never targeting `ci-health`, consuming artifacts produced on a different runner in the same run) or (2) the optional terminal `ci-health` job above. Conditions: every `needs` target is a `ci-*` job in the same `ci.yml` (so a failed upstream blocks through its own check, not through a skipped downstream); the downstream job keeps the standard guard and calls no status function at all — `always()`, `failure()`, or `cancelled()` would run it after an upstream failure, and `!success()` or `success() == false` would skip it after a green upstream, where a skipped required check counts as passing; artifacts in a cross-runner exchange move with SHA-pinned `actions/upload-artifact` / `actions/download-artifact` steps inside the run (the job still has exactly one `task` run step); no job in the graph uses the `needs` context in any expression for anything other than an outputs access (`needs.<job>.outputs.<name>` and bracket equivalents are fine; `.result`, `.conclusion`, `needs.*`, `toJSON(needs)`, and any other use are aggregation and are rejected); and any cross-runner graph is recorded in the repository's migration notes. Write each OS job out explicitly rather than using a matrix so check names stay stable. Committing representative fixtures is a backward-compatibility test, not a substitute for the same-run exchange, and belongs in a non-required workflow.

Choice rule, three ways: a lane that is merge-blocking today **and** needs its own runner or timeout becomes a `ci-<lane>` job; a lane that is merge-blocking on the same runner as `check` does not get a job — fold into `task check`; a lane that is not merge-blocking moves to a [non-required workflow](#non-required-workflows). A lane that only matters for some paths stays conditional by being path-gated inside its target (see the Taskfile contract), not by becoming several jobs.

## Taskfile contract

Copy [`assets/Taskfile.ci.yml`](../assets/Taskfile.ci.yml) into the repository `Taskfile.yml` and [`assets/ci-classify.sh`](../assets/ci-classify.sh) to `scripts/ci-classify.sh` unchanged.

- `ci`: runs `scripts/ci-classify.sh`; on `docs_only=true` runs `docs-check`, otherwise runs `check`. Empty diffs, an unknown base, and unknown file types classify as not docs-only.
- `docs-check`: repository-owned documentation checks.
- `check`: repository-owned ordinary merge gate (format, vet, lint, unit tests, build smoke).
- `ci-<lane>`: runs the classifier, exits successfully with a message on docs-only changes, otherwise runs the lane. A lane that only matters for some paths is **path-gated** the same way: `CI_MATCH_GLOBS='<globs>' scripts/ci-classify.sh` prints `matches=true|false` (fails closed to `true`), and the target runs its body only on a match — see `ci-platform` in the asset. The job still starts and reports a real `success`, so the required check is honest; GitHub never sees the shortcut. This is how a repository keeps fine-grained per-path lane selection under the standard: in the Taskfile, never in workflow `paths:` filters or job conditions.
- `release-gate` (when the repository publishes releases): the validation a tag-push release workflow runs before publishing; repository-owned, typically `check` plus the deep checks the PR gate deliberately skips.
- `CI_DOCS_GLOBS` (Taskfile var): space-separated shell globs treated as documentation. Default `*.md docs/* DEV-JOURNAL.md LICENSE LICENSE.*`. Extend it per repository rather than editing the script. Path-gated lanes declare their own glob variable (for example `CI_PLATFORM_GLOBS`) and pass it as `CI_MATCH_GLOBS`.

`task ci` behaves identically on a laptop and in CI, so a wrong classification is reproducible locally without pushing.

## Default-branch ruleset

Apply [`assets/ruleset.json`](../assets/ruleset.json) to every direct-standard repository's default branch, replacing legacy branch protection where present. A repository using GitHub's native merge queue applies [`assets/ruleset.merge-queue.json`](../assets/ruleset.merge-queue.json) (see [Merge-queue option](#merge-queue-option)). Ruleset changes are external mutations and require explicit operator authorization.

- Require a pull request before merging.
- Required status checks: every `ci-*` job in `ci.yml`, sourced from the GitHub Actions integration (`integration_id` 15368). Add `ci-<lane>` and `ci-health` contexts to the asset's list per repository.
- Strict required status checks (branch must be up to date with the default branch): `true` in direct mode (GitHub blocks merging when the default branch advances until updated); `false` in queue mode (where the merge queue builds and tests every entry on the live base).
- Block force pushes and deletion.
- Allowed merge methods: squash only.

## Non-required workflows

Deep tests, fuzzing, security scans, cross-platform builds, and release publication keep their own workflows and names. They may use `schedule`, `push: tags`, `workflow_dispatch`, or — strictly for repository-declared post-merge validation on the default branch — `push: branches: [<default-branch>]`. They may not use `pull_request`, `pull_request_target`, or `merge_group`, and they are never required checks. For non-required branch-push workflows (leaving tag-only `push: tags` workflows to `WF-RELEASE-GATE`), the audit reports `WF-PUSH-BRANCH` on unfiltered `push`, `branches-ignore`, multi-branch or glob `push.branches`, and — whenever an authoritative default branch is available from `CI_AUDIT_RULESET=live` or `refs/remotes/origin/HEAD` — any single branch that does not match it. Offline audits without an authoritative default branch do not guess `main`; verifying that a single-branch push workflow is repository-declared post-merge validation (and matches the default branch when no authoritative default branch is available) remains manual. Every job in them still sets `timeout-minutes` and pins actions (a job that only calls a reusable workflow via `uses:` cannot carry `timeout-minutes`; the called workflow's jobs own theirs). They call purpose-named Taskfile targets, never `task ci` or `task ci-<lane>`. The names are fixed where it matters: every tag-push release workflow runs `task release-gate` (repository-owned; recommended `check` + deep checks such as race, vulnerability scan, and SAST, with bounded fuzzing left to the nightly when it is slow or flaky) before publishing, and the audit reports `WF-RELEASE-GATE` / `TASK-RELEASE-GATE-MISSING` when it does not; scheduled workflows should use `nightly` (or a descriptive name when a repository has several). Never `task ci`: those are the PR merge gate — deliberately the fast path, classified against a PR merge base that does not exist on a tag or schedule — so a release workflow that calls `task ci` validates less than it appears to.

## Runners

For a private repository, prefer a self-hosted runner label when one exists; otherwise `ubuntu-latest`. Route by job (`ci-<lane>` with its own `runs-on`), never by matrix inside a required job. Count GitHub-hosted runners in required jobs separately: a required job starts its runner on every non-draft same-repository PR run — docs-only changes included, because checkout and setup precede the classifier and only then does the target exit early — so a hosted runner (and especially macOS or Windows, at multiplied minutes) in the required set is billed on every PR regardless of path-gating. Keep required lanes on self-hosted labels; hosted platform matrices belong in `release-gate` or a scheduled workflow unless they are genuinely merge-blocking. `actions/setup-go@v7` and `arduino/setup-task@v3` are Node 24 actions; a self-hosted runner image must be recent enough to run Node 24 or the setup steps fail before `task ci` starts.

No job on a self-hosted runner label uses the GitHub Actions cache — in `ci.yml` or any other workflow. `actions/setup-go` steps in such a job set `cache: false` because that action's cache input defaults to true (the asset ships it; a replacement toolchain setup keeps it); setup actions whose cache input is off by default (`actions/setup-node`, `-python`, `-java`, …) leave it unset — `cache: false` is not a valid value for their string-typed package-manager inputs, and enabling the cache is the deviation — and no `actions/cache` step appears. Both `pull_request` runs (scoped to `refs/pull/N/merge`) and `merge_group` runs (scoped to temporary `gh-readonly-queue/…` refs) write caches that no later run reads: the cache is write-only upload cost per job that fills GitHub's 10-GB per-repository quota, and on a warm self-hosted substrate it re-uploads state the runner already holds locally. Cache locality for self-hosted lanes belongs to the runner substrate (the infra repository's decision 0017), never to GitHub's cache. Hosted-runner jobs may keep the action default. The audit reports `CI-CACHE` / `WF-CACHE` for every job it can classify: a job is self-hosted when any literal `runs-on` label is not a hosted one, even beside expression labels; a job whose only runner evidence is an expression (for example `runs-on: ${{ matrix.runner }}`) cannot be classified at audit time, so the audited guarantee is that canonical subset, not universal.

## Merge-queue option

A repository that wants GitHub's native merge queue as its repository-wide merge coordinator uses the same `ci.yml` standard with three small, placeholder-free additions:

- **Trigger:** add `merge_group:` beside `pull_request:` on `ci.yml` (never on any other workflow).
- **Concurrency and job guard:** set `concurrency.group` to `ci-${{ github.event.pull_request.number || github.event.merge_group.head_sha }}`, set every job's `if:` to `github.event_name == 'merge_group' || (!github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository)`, and set job `env: CI_BASE_SHA: ${{ github.event.merge_group.base_sha }}` so `scripts/ci-classify.sh` diffs against the group base on `merge_group` runs.
- **Ruleset:** apply [`assets/ruleset.merge-queue.json`](../assets/ruleset.merge-queue.json) (listing every required `ci-*` job including `ci-health` when declared, `strict_required_status_checks_policy: false`, squash-only, `ALLGREEN`, sequential `max_entries_to_build: 1`, `bypass_actors: []`). Keep repository auto-merge off.

Every required `ci-*` job runs for real on ready `pull_request` events and again on `merge_group` events (no placeholder checks). Adding or removing the `merge_queue` rule in the GitHub ruleset switches atomically between `queue` mode and `direct` mode. The shared merge-queue helper `<skill-base-dir>/../_shared/scripts/mq` (`mq mode`) discovers the live mode directly from GitHub's effective branch rules.

The conformance audit (`scripts/audit-ci.sh`) checks direct and merge-queue repositories with one unified pass: it verifies `ci.yml` triggers, concurrency, guards, pins, cache locality, optional terminal `ci-health`, Taskfile targets, and other workflows; when default-branch rules include a `merge_queue` rule, it verifies `ci.yml` carries `merge_group:`, validates `SQUASH` + `ALLGREEN` and `strict: false`, and checks exact `ci-*` required contexts.

## Review-tool agnosticism

GitHub carries no review-tool state. There are no labels, inputs, statuses, comments, environments, or conditions that mention RAS or its verdicts. Draft status is the only signal and means "not ready for CI", nothing more.

## Agent convention

The shared [review loop](../../_shared/REVIEW-LOOP.md#merge-path) is the canonical source for merge execution in every mode; the target's `mq mode` selects the path. Direct (`mq mode` reads `direct`) follows [Direct mode](../../_shared/REVIEW-LOOP.md#direct-mode): open the PR as a draft; review and certify locally; `gh pr ready`; wait for the post-ready run described below; check any declared [post-merge CI health](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in); `gh pr merge --squash --match-head-commit <head>`. Queue (`mq mode` reads `queue`) follows [Queue mode](../../_shared/REVIEW-LOOP.md#queue-mode): open as draft, review, certify, `gh pr ready`, then run `mq enqueue` (which waits for the real post-ready run, runs any declared trusted-base health check, and admits the certified head) and `mq wait` until GitHub completes or removes the entry: never `gh pr merge`, and repository auto-merge stays off. On a `hold:` line or error, merge nothing and report to the owner.

A workflow run's `event` field is the trigger name, not the activity type, so both the draft-phase run and the post-ready run report `event: pull_request`; `ready_for_review` and `synchronize` appear only in the payload. Identify the post-ready run as the latest `ci` run on the live head created after `gh pr ready` (`gh run list --workflow ci.yml --commit <head> --json databaseId,createdAt,status,conclusion`), and require that in that run every `ci-*` job reports `success` — not `skipped` — via `gh run view <id> --json jobs` (or `gh pr checks <n> --json name,state`). A `skipped` conclusion left over from the draft phase is never merge evidence.

## What the standard forbids

Dispatch inputs carrying head or base SHAs, commit statuses published to bridge a dispatched run into the ruleset, certification labels, `ready_for_review` used as a certification trigger, `needs:` edges outside a cross-runner artifact exchange or optional terminal `ci-health` job, any use of the `needs` context other than `needs.<job>.outputs.<name>` even inside a valid exchange, workflow-level change classification or path filters on the required workflow, placeholder jobs that pass required checks without running real validation, and any encoding of out-of-band review state in GitHub. Do not reintroduce them under other names. The optional `merge_group` trigger on `ci.yml` and terminal `ci-health` job select integration execution and trunk-health enforcement, never review state or change classification.
