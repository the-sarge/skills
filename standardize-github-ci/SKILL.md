---
name: standardize-github-ci
description: Audit GitHub Actions conformance and slow CI, route affected tests before allocating runners, generate fast pre-merge and optional coalesced post-merge workflows, or migrate one repository to the portfolio CI standard. Use for runner waits, redundant tests, Taskfile validation, required checks, squash-only rulesets and GitHub merge queues.
---

# Standardize GitHub CI

Standardize one repository at a time. Keep the [workflow, required checks and failure behavior](references/ci-policy.md) predictable. Use [measured validation cost](references/validation.md) to choose the work inside those checks. Keep a simple complete gate when it serves the repository. Use affected tests or an approved split between pre-merge and post-merge coverage where they solve a demonstrated problem.

The [merge-queue variant](references/ci-policy.md#merge-queue-variant) has a fixed workflow with per-repository values in a policy file. It applies only to an organization-owned repository with a trusted origin (`allow_forking` false and the organization's private-fork policy checked) regardless of merge volume, and only when the repository owner authorizes adoption; the plan records that decision. Once a repository carries the variant's signal (a policy file, or a workflow that mentions `merge_group`), `scripts/select-ci-asset.sh <repository-path>` picks its workflow asset. The merge-queue helper is `<skill-base-dir>/../_shared/scripts/mq`, written `mq` below.

## Decide three things for every target

1. Run `scripts/queue-eligibility.sh OWNER/REPO`. Prefer the native queue wherever GitHub support and the managed fork policy both allow adoption. Verify trust, live rules, owner authorization and qualification separately. Use direct delivery for ineligible repositories. Record unresolved evidence and retain the current mode until qualified.
2. Map changed inputs to affected checks. Where a scarce runner would do nothing on a proved subset, route its job to a lightweight runner before allocation. Require every check to report real success.
3. Keep a complete fast gate by default. Recommend asynchronous coverage for expensive regression tests when failures can be recovered safely after merge. State why each suite must block, can move or needs further evidence.

For a routed or split pipeline, use the [managed workflow contract and runbook](references/pipeline.md) from planning through verification. The renderer supplies the workflows and helpers. For a split, use its [Go health and reporting helper](assets/scripts/main-ci/) with the repository’s branch and lane profile. Check Go availability on every health-check host and preserve existing coverage through shadow validation. The repository owns test commands, applicability and release obligations.

## Trust and review boundary

GitHub carries no review-tool state. The agent opens PRs as drafts, reviews out of band, marks the PR ready (`gh pr ready`) when local certification passes, and waits for a `ci` run triggered after the PR was marked ready to succeed on the live head (a draft-phase `skipped` check is never merge evidence). The target's merge mode decides the merge. Direct (the standard, or `mq mode` reads `direct` or `direct variant`): merge that head with a squash, the shared review loop's sequence. Queue (`mq mode` reads `queue`): follow the queue path in [ci-policy.md Agent convention](references/ci-policy.md#agent-convention). On a `hold:` line, merge nothing and report the line. Draft status is the only signal and means "not ready for CI".

## Choose the mode

Infer the narrowest authorized mode. Default to `audit` when the request is ambiguous.

- `audit` runs the read-only conformance and efficiency assessment. Report unavailable evidence.
- `plan`: produce the per-repository mapping and checklist from [references/migration.md](references/migration.md); no edits.
- `apply`: implement an approved plan on a feature branch or worktree and validate it.
- `verify`: re-run the audit (including live rules) against a migrated repository and confirm the live-PR observations were recorded; do not expand into unrelated fixes.

Never treat an audit or plan request as authorization to edit files, change GitHub settings, open a PR, push, cancel or rerun workflows.

## Load policy and instructions

1. Read repository `AGENTS.md` / `CLAUDE.md` files that govern the target paths.
2. Read [references/ci-policy.md](references/ci-policy.md) and [references/validation.md](references/validation.md) in every mode. Keep structural findings and measured costs separate.
3. Read [references/migration.md](references/migration.md) completely in `plan`, `apply`, and `verify` modes.
4. Read the shared [review-loop](../_shared/REVIEW-LOOP.md) baseline in `apply` and `verify` modes; the migration PR goes through it like any other PR.
5. Run `scripts/audit-ci.sh <repository-path>` (add `CI_AUDIT_RULESET=live` when `gh` can read the repository). Treat the deviation list as the work list.
6. Treat the current GitHub default branch as authoritative when the checkout may be stale; use read-only `gh` queries rather than fetching into or modifying a user worktree.

## Audit

Run [the cost assessment](references/validation.md#measure-the-current-path) with `scripts/ci-timing.sh` on representative attempts when available. Use read-only evidence during audit. Never execute a target repository's Taskfile or scripts to discover what they do. Give a recommendation for each observed delay, including cases where all required jobs conform.

Include the audit output and these findings.

- every workflow's current triggers and which lanes it runs, the proposed destination of each lane (`ci-required`, `ci-<lane>`, or a non-required workflow), and every caller of a Taskfile target the migration renames or redefines (tag-push release workflows run `task release-gate`; scheduled workflows use `nightly` or a descriptive name; never `task ci` or `task ci-<lane>`);
- self-hosted runner labels in use, and every GitHub-hosted runner a proposed required job would use (include runner starts for prose-only changes and distinguish queue placeholders);
- which proposed `ci-<lane>` jobs are path-gated, with the glob variable each will use, the shared inputs that widen coverage and the runners that still start on a no-op path;
- the current required check names and whether enforcement is a ruleset or legacy protection;
- for the merge-queue variant: which policy file exists, the mode the live audit reports, and whether the workflow contract validator rejects the shared mutation corpus;
- anything the standard cannot express for this repository, stated as an exception with evidence.

Do not present self-hosted work as billed minutes. Include "no change needed" findings.

## Plan

Follow §1–§2 of [references/migration.md](references/migration.md). List the current and proposed checks, their inputs and stages, runner allocation, evidence, failure handling, file-level changes, ruleset diff, rollback and bootstrap warning. Preserve blocking coverage until the owner approves a change. Record the live observations due on the migration PR. Authorized queue adoption follows migration §9 Adopt, with no ruleset diff.

## Apply

Proceed only when the user explicitly asks to implement or has approved the plan. Follow §3–§8 of [references/migration.md](references/migration.md) in order.

- work in an isolated worktree and feature branch;
- for a repository the plan adopts onto the merge-queue variant, follow migration §9 Adopt: its step 1 writes the pending policy, and [assets/ci.merge-queue.yml](assets/ci.merge-queue.yml) changes only where that policy ([assets/merge-queue.json](assets/merge-queue.json)) says;
- for managed files use `scripts/render-pipeline.py` per the runbook, including on approved queue adoption after the pending policy exists. For hand-maintained files choose the workflow asset with `scripts/select-ci-asset.sh <repository-path>`: [assets/ci.yml](assets/ci.yml) for the standard, `ci.merge-queue.yml` once the repository carries the variant's signal;
- merge the approved [base tasks](assets/Taskfile.ci.yml) and optional [affected checks](assets/Taskfile.affected.yml) with repository-owned commands and paths. For hand-maintained workflows copy the remaining assets verbatim ([assets/ci-classify.sh](assets/ci-classify.sh), [assets/ruleset.json](assets/ruleset.json) for the direct standard only, the chosen workflow); the variant's ruleset assets (`ruleset.direct-variant.json`, `ruleset.merge-queue.json`) are for the owner's switches in migration §9, never for apply; do not hand-edit the standard's workflow beyond `runs-on`, the toolchain setup step (replace with the repository's SHA-pinned toolchain setup — keeping `cache: false`, self-hosted jobs never use the GitHub Actions cache — or delete it when there is none), `ci-<lane>` jobs, job-level `env:`/`services:` a lane needs, and, for a cross-runner artifact exchange, `needs:` on destination `ci-<lane>` jobs plus SHA-pinned `actions/upload-artifact` / `actions/download-artifact` steps (the single `task` run step stays);
- keep the diff scoped to CI standardization;
- obtain explicit authorization before every external mutation (ruleset create/update, legacy protection removal, cancelling or rerunning a workflow, opening the PR);
- open the migration PR as a draft and warn about the bootstrap run first.

## Validate

1. Run `scripts/audit-ci.sh .` and expect `- None. Repository conforms to the standard.`; then run `CI_AUDIT_RULESET=live scripts/audit-ci.sh .` and expect only `RULES-*` deviations before the ruleset is applied and none after. For the merge-queue variant there is no ruleset step, and the live audit reports `mq mode`'s answer: before the adoption PR merges, expect a `RULES-MODE` deviation quoting `direct`, since the remote default branch is still on the direct standard; expect `direct variant` after adoption, and `queue` only after the owner's forward switch.
2. Run `actionlint` on every generated or changed workflow. Verify generated files against the renderer and exercise all applicable [pipeline tests](references/pipeline.md#qualification-and-rollback).
3. Verify actual selection and failure propagation using the [validation cases](references/validation.md#verify-the-recommendation).
4. The live-PR observations in migration §7 are performed and recorded in the PR description.
5. Run the migration PR through the shared review loop before marking it ready.

Report runner allocation and work performed separately. Claim measured savings only with comparable before and after attempts.

## Deliver

Give queue eligibility and actual mode, runner choices, placement of every moved check, the mode completed, files or settings changed, validation results and gaps, required operator follow-up and remaining exceptions. Separate structural conformance, observed cost and proposed changes. Distinguish required pre-merge success from asynchronous verification and exact release qualification.
