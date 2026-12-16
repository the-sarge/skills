---
name: standardize-github-ci
description: Bring one repository onto the portfolio CI standard — a draft-gated pull_request workflow with individually required ci-* jobs that each run one Taskfile target, a docs-only shortcut inside task ci, and one squash-only default-branch ruleset — with optional GitHub native merge-queue support (merge_group trigger, optional terminal ci-health job, and merge-queue ruleset), through read-only audit, approval-gated planning and implementation, and verification. Use for CI audits, workflow or Taskfile refactors, ruleset standardization, adopting or auditing GitHub's merge queue, when CI allocates expensive runners or runs unrelated suites, when considering asynchronous post-merge checks, or when PR merging behaves differently across repositories.
---

# Standardize GitHub CI

Converge one repository at a time onto the standard in [references/ci-policy.md](references/ci-policy.md). The standard is a fixed shape, not a menu: identical `ci.yml`, identical ruleset, repository-owned Taskfile bodies. Do not adapt the shape to repository evidence; adapt the repository to the shape and record any genuinely impossible case as a documented exception for the operator to decide.

Repositories using GitHub's native merge queue follow the same standard with optional `merge_group` support on `ci.yml`, an optional terminal `ci-health` job for repositories with post-merge CI health, and [`assets/ruleset.merge-queue.json`](assets/ruleset.merge-queue.json) (see [references/ci-policy.md Merge-queue option](references/ci-policy.md#merge-queue-option)). The merge-queue helper is `<skill-base-dir>/../_shared/scripts/mq`, written `mq` below.

## Trust and review boundary

GitHub carries no review-tool state. The agent opens PRs as drafts, reviews out of band, marks the PR ready (`gh pr ready`) when local certification passes, and waits for a `ci` run triggered after the PR was marked ready to succeed on the live head (a draft-phase `skipped` check is never merge evidence). The target's merge mode (`mq mode`) decides the merge. Direct (`mq mode` reads `direct`): merge that head with a squash per the shared review loop. Queue (`mq mode` reads `queue`): follow the queue path in [ci-policy.md Agent convention](references/ci-policy.md#agent-convention). On a `hold:` line or error, merge nothing and report to the owner. Draft status is the only signal and means "not ready for CI".

## Choose the mode

Infer the narrowest authorized mode. Default to `audit` when the request is ambiguous.

- `audit`: run the conformance audit and report deviations; no edits.
- `plan`: produce the per-repository mapping and checklist from [references/migration.md](references/migration.md); no edits.
- `apply`: implement an approved plan on a feature branch or worktree and validate it.
- `verify`: re-run the audit (including live rules) against a migrated repository and confirm the live-PR observations were recorded; do not expand into unrelated fixes.

Never treat an audit or plan request as authorization to edit files, change GitHub settings, open a PR, push, cancel or rerun workflows.

## Load policy and instructions

1. Read repository `AGENTS.md` / `CLAUDE.md` files that govern the target paths.
2. Read [references/ci-policy.md](references/ci-policy.md) completely in every mode.
3. Read [references/migration.md](references/migration.md) completely in `plan`, `apply`, and `verify` modes.
4. Read the shared [review-loop](../_shared/REVIEW-LOOP.md) baseline in `apply` and `verify` modes; the migration PR goes through it like any other PR.
5. Run `scripts/audit-ci.sh <repository-path>` (add `CI_AUDIT_RULESET=live` when `gh` can read the repository). Treat the deviation list as the work list.
6. Treat the current GitHub default branch as authoritative when the checkout may be stale; use read-only `gh` queries rather than fetching into or modifying a user worktree.

## Audit

When suites share a runner or CI latency is in scope, follow [Selecting affected checks](references/affected-checks.md) to measure completed attempts, map inputs to suites and verify any proposed shortcut. Include those findings in the plan. When a platform runner starts only to report an inapplicable lane, assess [runner routing](references/runner-routing.md) against the cost of waiting for the primary check. Always report the [queue recommendation](references/migration.md#queue-eligibility) separately from the live mode.

Decide validation timing separately from merge mode. If broad checks still dominate the measured path, or post-merge validation already exists, follow [asynchronous CI](references/async-ci.md). Report what must remain blocking, which work can move, who responds to failures and how releases stay tied to the exact commit. Default to keeping checks in place when ownership or coverage is unclear.

Report the audit output plus:

- every workflow's current triggers and which lanes it runs, the proposed destination of each lane (`ci-required`, `ci-<lane>`, or a non-required workflow), and every caller of a Taskfile target the migration renames or redefines (tag-push release workflows run `task release-gate`; scheduled workflows use `nightly` or a descriptive name; never `task ci` or `task ci-<lane>`);
- self-hosted runner labels in use, and every GitHub-hosted runner a proposed required job would use (include both possible labels for routed jobs and identify which one starts on a docs-only change);
- which proposed `ci-<lane>` jobs are path-gated, with the glob variable each will use;
- the current required check names and whether enforcement is a ruleset or legacy protection;
- whether `ci.yml` includes `merge_group:` and/or a terminal `ci-health` job, and the merge mode (`direct` or `queue`) shown by the live rules;
- anything the standard cannot express for this repository, stated as an exception with evidence.

Do not present self-hosted work as billed minutes. Include "no change needed" findings.

## Plan

Follow §1–§2 of [references/migration.md](references/migration.md). The plan lists the file-level changes, the `runs-on` per job, the Taskfile bodies (existing commands renamed into `check` / `docs-check`, not rewritten), the ruleset diff, the bootstrap warning, and the verification observations that will be recorded on the migration PR. When enabling GitHub's native merge queue, include the `merge_group:` additions and migration §9.

## Apply

Proceed only when the user explicitly asks to implement or has approved the plan. Follow §3–§8 of [references/migration.md](references/migration.md) in order. For repositories starting in direct mode (no active `merge_queue` rule), keep the direct-standard ruleset (`assets/ruleset.json`) through §8 so the standardized workflow lands on the default branch first, and treat §9 (enabling GitHub's native merge queue) as a separately authorized cutover after §8 merges and qualification completes. For repositories already running in queue mode, preserve the active `merge_queue` ruleset during ordinary standardization and never remove it outside the separately authorized §9 rollback procedure. In particular:

- work in an isolated worktree and feature branch;
- merge [the Taskfile tasks](assets/Taskfile.ci.yml) with repository checks. For approved selective execution, apply [the affected-check example](references/affected-checks.md#map-inputs-to-suites) in the same step. Copy the other assets ([assets/ci.yml](assets/ci.yml), [assets/ci-classify.sh](assets/ci-classify.sh), and [assets/ruleset.json](assets/ruleset.json) or [assets/ruleset.merge-queue.json](assets/ruleset.merge-queue.json) for owner-authorized ruleset updates); customize `ci.yml` only within the allowances in [references/ci-policy.md](references/ci-policy.md) (`runs-on`, the toolchain setup step keeping `cache: false` on self-hosted runners, `ci-<lane>` jobs, optional `merge_group:` / terminal `ci-health`, approved [runner routing](references/runner-routing.md), and cross-runner `needs:` with `actions/upload-artifact` / `actions/download-artifact`);
- keep the diff scoped to CI standardization;
- obtain explicit authorization before every external mutation (ruleset create/update, legacy protection removal, cancelling or rerunning a workflow, opening the PR);
- open the migration PR as a draft and warn about the bootstrap run first.

## Validate

1. Run `scripts/audit-ci.sh .` and expect `- None. Repository conforms to the standard.`; then run `CI_AUDIT_RULESET=live scripts/audit-ci.sh .` and expect only `RULES-*` deviations before the ruleset is applied and none after.
2. `actionlint .github/workflows/ci.yml` passes; every edited YAML parses.
3. `task ci` runs locally on a docs-only diff and on a source diff and takes the expected path. For affected-check selection, verify mixed changes and the full fallback too. For routed lanes, also verify a forced wrong-runner failure and real validation on each approved runner.
4. For an approved asynchronous rollout, record the [scratch qualification and rollback evidence](references/async-ci.md#qualify-before-cutover) before moving a required check.
5. The live-PR observations in migration §7 are performed and recorded in the PR description.
6. Run the migration PR through the shared review loop before marking it ready.

Do not claim minutes are saved merely because YAML parses; report which runners start and which checks execute on each event, including the added dependency delay.

## Deliver

State: mode completed; files or settings changed; validation performed and unavailable validation; expected runner-minute effect (no `ci-*` job runs during the draft phase — the workflow starts and every job is skipped; list the suites executed for docs-only and mixed changes, including any terminal health job); required operator follow-up; remaining exceptions.
