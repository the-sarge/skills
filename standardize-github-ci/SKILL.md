---
name: standardize-github-ci
description: Bring one repository onto the portfolio CI standard — a draft-gated pull_request workflow with independent ci-* required jobs that each run one Taskfile target, a docs-only shortcut inside task ci, and one squash-only default-branch ruleset — and its merge-queue variant (a merge_group trigger, a per-repository policy file, direct or queue merge mode), through read-only audit, approval-gated planning and implementation, and verification. Use for CI audits, workflow or Taskfile refactors, ruleset standardization, adopting or auditing GitHub's merge queue, or when PR merging behaves differently across repositories.
---

# Standardize GitHub CI

Converge one repository at a time onto the standard in [references/ci-policy.md](references/ci-policy.md). The standard is a fixed shape, not a menu: identical `ci.yml`, identical ruleset, repository-owned Taskfile bodies. Do not adapt the shape to repository evidence; adapt the repository to the shape and record any genuinely impossible case as a documented exception for the operator to decide.

The standard has one [merge-queue variant](references/ci-policy.md#merge-queue-variant), equally fixed, whose per-repository values live in a policy file. It applies only to an organization-owned repository with a trusted origin (`allow_forking` false and the organization's private-fork policy checked) whose merge traffic is heavy enough for reruns to matter, and only when the repository owner authorizes adoption; the plan records that decision. Once a repository carries the variant's signal (a policy file, or a workflow that mentions `merge_group`), `scripts/select-ci-asset.sh <repository-path>` picks its workflow asset. The merge-queue helper is `<skill-base-dir>/../_shared/scripts/mq`, written `mq` below.

## Trust and review boundary

GitHub carries no review-tool state. The agent opens PRs as drafts, reviews out of band, marks the PR ready (`gh pr ready`) when local certification passes, and waits for a `ci` run triggered after the PR was marked ready to succeed on the live head (a draft-phase `skipped` check is never merge evidence). The target's merge mode decides the merge. Direct (the standard, or `mq mode` reads `direct` or `direct variant`): merge that head with a squash, the shared review loop's sequence. Queue (`mq mode` reads `queue`): follow the queue path in [ci-policy.md Agent convention](references/ci-policy.md#agent-convention). On a `hold:` line, merge nothing and report the line. Draft status is the only signal and means "not ready for CI".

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

Report the audit output plus:

- every workflow's current triggers and which lanes it runs, the proposed destination of each lane (`ci-required`, `ci-<lane>`, or a non-required workflow), and every caller of a Taskfile target the migration renames or redefines (tag-push release workflows run `task release-gate`; scheduled workflows use `nightly` or a descriptive name; never `task ci` or `task ci-<lane>`);
- self-hosted runner labels in use, and every GitHub-hosted runner a proposed required job would use (hosted required jobs start on every PR run, docs-only included; call that out);
- which proposed `ci-<lane>` jobs are path-gated, with the glob variable each will use;
- the current required check names and whether enforcement is a ruleset or legacy protection;
- for the merge-queue variant: which policy file exists, the mode the live audit reports, and whether the workflow contract validator rejects the shared mutation corpus;
- anything the standard cannot express for this repository, stated as an exception with evidence.

Do not present self-hosted work as billed minutes. Include "no change needed" findings.

## Plan

Follow §1–§2 of [references/migration.md](references/migration.md). The plan lists the file-level changes, the `runs-on` per job, the Taskfile bodies (existing commands renamed into `check` / `docs-check`, not rewritten), the ruleset diff, the bootstrap warning, and the verification observations that will be recorded on the migration PR. When the repository owner has authorized the merge-queue variant for an eligible repository, the plan records that decision and follows migration §9 Adopt, with no ruleset diff.

## Apply

Proceed only when the user explicitly asks to implement or has approved the plan. Follow §3–§8 of [references/migration.md](references/migration.md) in order. In particular:

- work in an isolated worktree and feature branch;
- for a repository the plan adopts onto the merge-queue variant, follow migration §9 Adopt: its step 1 writes the pending policy, and [assets/ci.merge-queue.yml](assets/ci.merge-queue.yml) changes only where that policy ([assets/merge-queue.json](assets/merge-queue.json)) says;
- otherwise choose the workflow asset with `scripts/select-ci-asset.sh <repository-path>`: [assets/ci.yml](assets/ci.yml) for the standard, `ci.merge-queue.yml` once the repository carries the variant's signal;
- copy assets verbatim ([assets/ci-classify.sh](assets/ci-classify.sh), [assets/Taskfile.ci.yml](assets/Taskfile.ci.yml), [assets/ruleset.json](assets/ruleset.json) for the direct standard only, the chosen workflow); the variant's ruleset assets (`ruleset.direct-variant.json`, `ruleset.merge-queue.json`) are for the owner's switches in migration §9, never for apply; do not hand-edit the standard's workflow beyond `runs-on`, the toolchain setup step (replace with the repository's SHA-pinned toolchain setup — keeping `cache: false`, self-hosted jobs never use the GitHub Actions cache — or delete it when there is none), `ci-<lane>` jobs, job-level `env:`/`services:` a lane needs, and, for a cross-runner artifact exchange, `needs:` on destination `ci-<lane>` jobs plus SHA-pinned `actions/upload-artifact` / `actions/download-artifact` steps (the single `task` run step stays);
- keep the diff scoped to CI standardization;
- obtain explicit authorization before every external mutation (ruleset create/update, legacy protection removal, cancelling or rerunning a workflow, opening the PR);
- open the migration PR as a draft and warn about the bootstrap run first.

## Validate

1. Run `scripts/audit-ci.sh .` and expect `- None. Repository conforms to the standard.`; then run `CI_AUDIT_RULESET=live scripts/audit-ci.sh .` and expect only `RULES-*` deviations before the ruleset is applied and none after. For the merge-queue variant there is no ruleset step, and the live audit reports `mq mode`'s answer: before the adoption PR merges, expect a `RULES-MODE` deviation quoting `direct`, since the remote default branch is still on the direct standard; expect `direct variant` after adoption, and `queue` only after the owner's forward switch.
2. `actionlint .github/workflows/ci.yml` passes; every edited YAML parses.
3. `task ci` runs locally on a docs-only diff and on a source diff and takes the expected path.
4. The live-PR observations in migration §7 are performed and recorded in the PR description.
5. Run the migration PR through the shared review loop before marking it ready.

Do not claim minutes are saved merely because YAML parses; state which jobs no longer start on which events.

## Deliver

State: mode completed; files or settings changed; validation performed and unavailable validation; expected runner-minute effect (no `ci-*` job runs during the draft phase — the workflow starts and every job is skipped; docs-only PRs run `docs-check` only); required operator follow-up; remaining exceptions.
