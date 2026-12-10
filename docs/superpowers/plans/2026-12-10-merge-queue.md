# Merge Queue Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Each PR below also follows `planit`'s review loop (`_shared/REVIEW-LOOP.md`) before it merges; this plan is its approved plan.

**Goal:** Replace GridCast's merge-turn token with GitHub's merge queue, driven by a shared `mq` helper that any local agent can use, with a switch Josh controls and a qualified, canary-gated cutover.

**Architecture:** A bash helper (`_shared/scripts/mq`) owns workflow shape checking, mode discovery, admission, attempt tracking and run evidence; the canonical in-run CI scripts live beside it in `_shared/ci-queue/`. The review loop and the skills that restate it branch on `mq mode`. GridCast's `ci.yml` gains a `merge_group` path and placeholder PR checks; inside every queue run `ci-required` runs GridCast's Go workflow validator and a live-policy check as pinned steps. GridCast installs the variant dormant (policy stored as `.github/merge-queue.pending.json`) and activates it by renaming that file inside the cutover hold. Rollout: GitHub-behaviour probe, five PRs, GARM qualification, then Josh's cutover with one canary.

**Tech Stack:** bash 3.2+ with `gh`, `jq`, `git` (and mikefarah `yq` v4 on the variant path only); GitHub GraphQL and REST; GitHub Actions; Go (GridCast's `scripts/ci-workflow-contract`).

**Spec:** `docs/superpowers/specs/2026-12-10-merge-queue-design.md` (approved by Josh 2026-12-10). Review dispositions: `docs/superpowers/specs/2026-12-10-merge-queue-review-dispositions.md` (same branch): design items F1–F19, plan items P1–P28 and verification items V1–V12.

## Global Constraints

- Repositories: `the-sarge/skills`, `the-sarge/dotfiles`, `GridCastIO/gridcast`. One feature branch and worktree per PR under `/Volumes/worktrees/<slug>/<repo>`; never commit to `main`.
- This plan, the design and the dispositions merge first, as one docs PR (`claude/merge-queue-design`), after this plan's review loop. Phase 0 and Phase 6 results each land as their own docs PR before the first task that consumes them.
- Required check names (exact): `ci-required`, `ci-native-linux-arm64`, `ci-native-macos-arm64`, `ci-native-windows`, `ci-desktop-web`, `ci-desktop-macos`, `ci-desktop-windows`. Task mapping: `ci-required` runs `task ci`; every other job runs `task <job-name>`.
- Placeholder predicate (verbatim everywhere): `github.event_name == 'pull_request' && github.event.pull_request.base.ref == github.event.repository.default_branch && vars.MERGE_QUEUE == 'on'`.
- Queue rule values: squash, `ALLGREEN`, `max_entries_to_build` 1, `min_entries_to_merge` 1, `max_entries_to_merge` 1, `min_entries_to_merge_wait_minutes` 0, `check_response_timeout_minutes` 180. Actions source: integration ID `15368`.
- Watcher interval 120 seconds; error backoff capped at 600 seconds; 30 minutes without a successful read ends a wait as `indeterminate`.
- Production settings (GridCast's ruleset, variables, repository settings, GARM pools) are written only by Josh. Scratch-repository settings are written by the agent only as listed, one by one with their readback, in a run matrix Josh approved (Owner actions).
- Repository auto-merge stays off; `gh pr merge` and `--admin` are never used in queue mode.
- Scripts run on macOS bash 3.2 and Linux; tests use the sequenced fake `gh` and fake clock (Task 1), no network, no wall-clock waits.
- Markdown: one physical line per paragraph. Skill text follows the `writing-for-agents` skill.
- No new approval gates; no verifier gate before the queue (Josh, 2026-12-10).

## Owner actions

Each action needs Josh's explicit yes at the time, with the cost stated.

| Action | Task | Actor | Readback |
| --- | --- | --- | --- |
| Approve the probe run matrix (cases, scratch settings writes, job-minutes on `ubuntu-latest`) | 0 | Josh | approved matrix saved in the results branch |
| Create `GridCastIO/merge-queue-probe`; apply each scratch ruleset, variable and setting change listed in the matrix | 0 | agent | `gh api` read of that setting after each write |
| If no active GridCastIO org ruleset already targets the probe repo, decide whether to create a scratch-targeted one for the inherited-rule case | 0 | Josh | org ruleset read |
| Grant `delete_repo` to `gh`, then revoke after clean-up | 0, 12 | Josh | `gh auth status` scopes |
| Approve the qualification matrix, including per-pool windows (xlarge, container, macOS, Windows), agreed with the WB-G3 token holder | 12 | Josh | token holder confirms no production run waits |
| Create `GridCastIO/merge-queue-qual`; add it to the seven lanes' GARM pools if pools are repository-scoped, and remove it afterwards | 12 | Josh (pools), agent (repo contents and scratch settings) | `pools.json` on m4mini; GARM instance list shows no scratch runner |
| Decide the fork-origin case: approve an isolated org-owned fork and its settings (fork PR workflows enabled for the scratch repo only, restored afterwards), or accept it as not run before cutover | 12 | Josh | settings read before and after |
| Cancel any scratch run that exceeds 15 minutes past its expected end | 0, 12 | agent | run conclusion `cancelled`; runner released |
| Merge the policy-activation PR; apply the queue ruleset; cancel armed requests; set or delete `MERGE_QUEUE` | 14, 15 | Josh (merge by token holder) | `mq mode` line after each step |

## Review Focus

- **A queue outcome credited to the wrong attempt** (same head removed then re-admitted, second host, no receipt, rerun attempt): `mq wait` returns the given attempt's own outcome or `indeterminate`, never another attempt's `merged`. Pinned in Tasks 0, 4 and 5.
- **A lane that "passes" without running its task** (docs-only group, skipped job, masked failure, renamed step, placeholder run reused in direct mode, wrapper that skips validation): the shape checks reject it and `mq evidence` refuses the run. Pinned in Tasks 2, 4, 10 and 12.
- **Placeholder results merging directly** (half-flipped switch, rollback, rule loss, adopted repository whose policy disappears): `mq mode` holds until the full direct policy reads back; rollback removes the rule only after a fresh clean inventory. Pinned in Tasks 3, 11 and 12.
- **API trouble mistaken for an answer** (masked 404, later page, outage, unreadable evidence after a merge): `hold: indeterminate` or exit 20 with zero further mutations. Pinned in Tasks 3, 4 and 5.
- **A worker interrupted around enqueue:** the caller-supplied operation ID, intent states and coordinator record let one replacement session on any host resume with at most one enqueue mutation. Pinned in Tasks 5 and 8.

---

## Phase 0: GitHub behaviour probe

### Task 0: Probe queue identity and edge behaviour

**Files:**
- Create (branch `claude/mq-probe-results`, own docs PR): `docs/superpowers/specs/2026-12-10-merge-queue-probe.md` and `docs/superpowers/specs/merge-queue-probe/` (redacted JSON traces, one directory per question)
- Scratch: `GridCastIO/merge-queue-probe`, deleted at the end

- [ ] **Step 1: Write the run matrix:** for each question, the PRs, the `ctl.json` settings, every scratch settings write with its readback, expected runs and job-minutes; total estimate; get Josh's yes.
- [ ] **Step 2: Create the repository** with `ci.yml` (`pull_request` + `merge_group`, jobs `a` and `b`, placeholder steps using the Global Constraints predicate), `dup.yml` (job `b`, disabled until Q7), and the probe ruleset requiring `a` and `b` from `15368` with the Global Constraints queue rule. Every job reads `ctl.json` from the checkout: `{"pr":{"a":{"exit":0,"sleep":30},"b":{...}},"group":{"a":{...},"b":{...}},"placeholder":{"exit":0},"dup":{"b":{"exit":0,"sleep":30}}}`, so exit and sleep are independent per event, lane, placeholder and duplicate job.
- [ ] **Step 3: For each question, capture the precondition first** (the observation proving the intended state, such as a green PR run before a group failure, exactly one pending lane, or green placeholders before a rule change), then act, then save: PR GraphQL (`headRefOid isDraft baseRefName closingIssuesReferences autoMergeRequest mergeCommit mergeQueueEntry { id headCommit baseCommit enqueuedAt state position }` and all timeline items of types `ADDED_TO_MERGE_QUEUE_EVENT, REMOVED_FROM_MERGE_QUEUE_EVENT, MERGED_EVENT, HEAD_REF_FORCE_PUSHED_EVENT, PULL_REQUEST_COMMIT, READY_FOR_REVIEW_EVENT, CONVERT_TO_DRAFT_EVENT, BASE_REF_CHANGED_EVENT, CLOSED_EVENT` with every field, all pages); a `node(id:)` read of each saved entry ID before and after the entry ends; mutation responses; each run's record (`head_branch`, `head_sha`, `run_attempt`, `pull_requests`) and attempt jobs with step conclusions.
  - Q1 entry-ID stability across a rebuild after a jump ahead and after a failure ahead.
  - Q2 `MergeQueueEntry.headCommit` versus `PullRequest.headRefOid` while waiting and building.
  - Q3 event fields and `reason` for: user dequeue, failed group check, status-check timeout (timeout 1 minute for this case only), push to a queued PR, conflict, ruleset change, PR close, convert to draft; with enqueue, build-start and removal timestamps.
  - Q4 `jump: true` on an already-waiting entry: position, entry ID, queued and running runs.
  - Q5 after dequeue, close, convert-to-draft and head push during a running group: is the run cancelled, and is the `gh-readonly-queue/…` ref deleted?
  - Q6 a required check removed from the ruleset while a group builds with one lane pending.
  - Q7 with `dup.yml` enabled: does its green `b` satisfy the rule while `ci.yml`'s `b` is pending, and while it fails? Separately, a commit status named `b` posted from Josh's token (another integration): does it satisfy the rule?
  - Q8 for each credential in use (Josh's `gh` login on each participating host and any other account a Claude, Codex or Grok session uses; `GITHUB_TOKEN` with `contents: read` in `pull_request` and in `merge_group`): readability of contents and git trees at a pinned SHA, effective branch rules with `ruleset_id`, required-check `integration_id` and queue parameter fields, ruleset details with `includes_parents=true` and `bypass_actors` (including an inherited contributing org ruleset where one exists), repository settings, repository and organization variables (all pages).
  - Q9 queue rule removed with one entry building and one waiting.
  - Q10 queue rule removed after a ready PR's placeholders went green: is it directly mergeable (strict on, up to date)? After a variable change, does re-running the same PR run (`gh run rerun`) execute placeholders or real steps, and does re-readying start a full run?
  - Q11 a "Merge when ready" request with repository auto-merge off: visible as `autoMergeRequest`? How does Josh cancel it, and does the cancellation read back?
  - Q12 same-head attempts: admit A, remove it, admit B on the identical head, let B merge; then, from a second host with no local state after both entries are gone, record what still identifies A's removal and B's merge (entry nodes, events, group run `head_branch`, merge commit).
  - Q13 lost response: an enqueue issued while the native button also admits the PR; then a duplicate `enqueuePullRequest` for an already-queued PR, and one with a stale `expectedHeadOid`; record the responses and what distinguishes the actors.
  - Q14 ready-cycle binding: ready, convert to draft, retarget and re-ready; record which run and attempt each placeholder success belongs to and whether the run record shows the base SHA.
  - Q15 a step with `continue-on-error: true` that fails: the step and job conclusions recorded by the jobs API.
- [ ] **Step 4: Write "Decisions for `mq`":** the attribution rule (from Q1, Q2, Q12, Q13); the reason table (reason → `removed`, `withdrawn` or `indeterminate`; retry effect; actor) for every Q3 reason, with unknown reasons mapped to `indeterminate`; obsolescence evidence for cancelling a run (Q4, Q5); the ready-cycle rule (Q14); the credential matrix (Q8) — any field unreadable by a participating credential goes to Josh before Task 3; the run fields `mq evidence` uses (Q14, Q15); and each behaviour that differs from the spec, which goes to Josh before Task 2.
- [ ] **Step 5: Delete the repository** after Josh's scope refresh; confirm 404; ask Josh to revoke the scope.
- [ ] **Step 6: Commit,** open the docs PR, run its review loop, merge it before PR 1 starts.

---

## PR 1 (skills): the `mq` helper and canonical CI scripts

Branch `claude/mq-helper`. Consumes the merged Phase 0 results.

**Exit-code contract** — every caller relies on this table:

| Command | Exits |
| --- | --- |
| `mq shape` | 0 conforms; 15 deviations (one line each); 2 usage or unsupported parser |
| `mq mode` | 0 `queue` / `direct` / `direct variant`; 3 `hold: <reason> <detail>`; 2 usage |
| `mq evidence` | 0 verified; 15 complete mismatch; 20 pending or unreadable; 2 usage |
| `mq enqueue` | 0 admitted; 12 head changed; 14 base moved; 15 refused; 20 indeterminate; 2 usage |
| `mq wait` | 0 merged; 10 removed; 16 withdrawn; 11 closed; 12 superseded; 13 merged-unverified; 20 indeterminate; 2 usage |
| `mq status` | 0 report printed; 20 unreadable; 2 usage |

### Task 1: Skeleton, transport and the sequenced fake `gh`

**Files:**
- Create: `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`, `_shared/scripts/testdata/mq/fake-gh`, `_shared/scripts/testdata/mq/<scenario>/`

**Interfaces:**
- Produces: `gh_call <out-var> <args…>` setting `MQ_ERR` to `ok`, `not_found`, `forbidden`, `server` or `transport` without exiting; each subcommand maps it. `gh_paginate` fails as `transport` if any page fails.
- Produces: fake `gh` driven by `testdata/mq/<scenario>/calls`, an ordered list of `<argv-glob> <response-file|http-status>` lines; repeated reads consume the next matching line; an unexpected call or an unconsumed line fails the test; every call is appended to `$MQ_TEST_CALLS`. `MQ_TEST_NOW` plus `MQ_SLEEP=fake` advance a fake clock instead of sleeping.
- Produces: `run_scenario <name> <exit> <stdout-regex> -- <mq args>` and `assert_calls <name> <regex> <count>`.

- [ ] **Step 1: Write failing tests** `usage_unknown_subcommand` (2), `requires_core_tools` (no `jq` → 2 naming it), `repo_defaults_to_checkout`, `fake_gh_rejects_unexpected_call`, `fake_gh_rejects_unconsumed_line`, `fake_clock_advances_without_waiting`.
- [ ] **Step 2: Run** `bash _shared/scripts/test-mq.sh`; expected FAIL.
- [ ] **Step 3: Implement** parsing, `require_tools gh jq git`, `resolve_repo`, `gh_call`, `gh_paginate`, the fake.
- [ ] **Step 4: Run**; PASS on macOS bash 3.2 and Linux.
- [ ] **Step 5: Commit** `feat(mq): skeleton, typed transport and sequenced fake gh`.

### Task 2: Policy contract, canonical CI scripts and `mq shape`

**Files:**
- Modify: `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`
- Create: `_shared/ci-queue/placeholder.sh`, `_shared/ci-queue/policy.sh`, `_shared/ci-queue/test-ci-queue.sh`, `_shared/scripts/testdata/mq/policy.example.json`, `_shared/scripts/testdata/mq/shape/canonical.yml` and one mutation file per rejection

**Interfaces:**
- Policy file, version 1 (active name `.github/merge-queue.json`; dormant name `.github/merge-queue.pending.json`):

```json
{
  "version": 1,
  "required_checks": ["ci-required", "ci-native-linux-arm64", "ci-native-macos-arm64", "ci-native-windows", "ci-desktop-web", "ci-desktop-macos", "ci-desktop-windows"],
  "task_map": {"ci-required": "task ci"},
  "check_integration_id": 15368,
  "placeholder_label": "gridcast-garm-linux-container",
  "workflow_contract_run": "go -C scripts/ci-workflow-contract run . \"$GITHUB_WORKSPACE\"",
  "merge_queue": {"merge_method": "SQUASH", "grouping_strategy": "ALLGREEN", "max_entries_to_build": 1, "min_entries_to_merge": 1, "max_entries_to_merge": 1, "min_entries_to_merge_wait_minutes": 0, "check_response_timeout_minutes": 180},
  "queue_mode": {"strict_required_status_checks_policy": false},
  "direct_mode": {"strict_required_status_checks_policy": true},
  "pull_request": {"allowed_merge_methods": ["squash"]},
  "protections": ["deletion", "non_fast_forward", "pull_request"],
  "bypass_actors": [],
  "repository": {"allow_auto_merge": false, "allow_forking": false}
}
```

- Normalization of effective rules (shared by `mq mode`, `policy.sh` and the wizard): required checks are the union across contributing `required_status_checks` rules and must equal `required_checks` exactly, each with `integration_id` 15368; more than one `merge_queue` rule is a mismatch; every contributing `pull_request` rule must allow only squash; strictness is true if any contributing rule sets it; each name in `protections` must be contributed by at least one active rule.
- `_shared/ci-queue/policy.sh group`: requires `GH_TOKEN`, `MQ_BASE_SHA` (40-hex, must resolve), `MQ_BASE_REF` (`refs/heads/` stripped, URL-encoded); reads the base policy with `git show "$MQ_BASE_SHA":.github/merge-queue.json`, requires a candidate policy at `HEAD` that parses as version 1, reads the live rules for the base branch, and prints one line per mismatch; any missing input, unreadable source or mismatch exits 1. `placeholder.sh` (the placeholder step body, run before checkout) reads the policy at the PR base via the contents API and the live rules, and also fails without a `merge_queue` rule.
- `mq shape <workflow-file> --policy <policy-file> [--others <dir>]`: requires `yq` v4; a capability probe on a fixture with an `on:` key returns 2 "unsupported parser" if it mis-parses. Canonical job shape, steps in this order, each with exactly this guard:
  1. `name: Placeholder` — `if: ${{ <predicate> }}`; `env: {GH_TOKEN: ${{ github.token }}}`; `run:` byte-equal to `_shared/ci-queue/placeholder.sh` minus its shebang.
  2. `actions/checkout` — `if: ${{ !(<predicate>) }}`; only `fetch-depth: 0`.
  3. Setup steps as today (setup-go, setup-task or the Windows setup scripts) — each `if: ${{ !(<predicate>) }}`.
  4. `name: Report tool versions` — `if: ${{ !(<predicate>) }}`, `shell: bash`, today's body.
  5. `ci-required` only: `name: Workflow contract` — `if: ${{ github.event_name == 'merge_group' }}`, `run:` the policy's `workflow_contract_run`; then `name: Queue policy` — `if: ${{ github.event_name == 'merge_group' }}`, `run: ./scripts/ci-queue-policy.sh group`, `env: {GH_TOKEN: ${{ github.token }}, MQ_BASE_SHA: ${{ github.event.merge_group.base_sha }}, MQ_BASE_REF: ${{ github.event.merge_group.base_ref }}}`.
  6. `name: Task` — `if: ${{ !(<predicate>) }}`, `run:` the mapped task, no `shell`.
  - Job: `if: ${{ github.event_name == 'merge_group' || (!github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository) }}`; `runs-on: ${{ (<predicate>) && '<placeholder_label>' || '<lane label>' }}`; `env.CI_BASE_SHA: ${{ github.event.merge_group.base_sha }}`; no `continue-on-error`, `defaults`, `working-directory`, `container`, `services`, `strategy`, `needs`, array `runs-on`, job `name` other than the job ID, or second checkout.
  - Workflow: triggers exactly `pull_request` (types `opened, synchronize, reopened, ready_for_review`) and `merge_group`; concurrency `ci-${{ github.event.pull_request.number || github.ref }}`, cancel-in-progress; permissions exactly `contents: read`; no `defaults`.
  - With `--others`: no other `.yml`/`.yaml` file has a `merge_group` trigger or a job ID or `name` equal to a required check.
- [ ] **Step 1: Write failing tests.** `test-ci-queue.sh` runs both scripts with a fake `gh` in an empty working directory (placeholder) and a fixture checkout (group), with distinct base and candidate policies: match passes; four checks, wrong integration, wrong queue params, missing rule, two queue rules, missing `deletion`, missing `non_fast_forward`, missing `pull_request` rule, missing token, empty or unknown base SHA, missing base policy, missing or invalid candidate policy, unreadable rules, unreadable policy each fail; the rules endpoint path is asserted for `MQ_BASE_REF=refs/heads/main`. `test-mq.sh`: `shape_canonical_ok`, and one rejection each for job guard altered, PR-only guard, runner expression altered, placeholder not first, placeholder body differs from `placeholder.sh`, placeholder guard altered, standard step guard altered, group step guard altered, `Workflow contract` missing or not equal to `workflow_contract_run`, `Queue policy` env missing, task step renamed, task substituted, `ci-required` mapped away from `task ci`, `continue-on-error` (step, job), `defaults.run.shell` (workflow, job), `working-directory`, checkout `ref`/`repository`/`path`, second checkout, `container`, `services`, matrix, `needs`, array `runs-on`, job `name` differing from ID, concurrency key, extra trigger, `CI_BASE_SHA` missing, other workflow with `merge_group`, other workflow job ID `ci-required`, other workflow job `name: ci-native-windows`, `yq_misparses_on_key` (2).
- [ ] **Step 2: Run** both test scripts; FAIL. **Step 3: Implement.** **Step 4: Run**; PASS.
- [ ] **Step 5: Commit** `feat(mq): policy contract, canonical CI scripts and shape check`.

### Task 3: `mq mode`

**Files:** Modify `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`; add scenarios.

**Interfaces:**
- Consumes: `mq shape`, the normalization rules and policy schema (Task 2).
- Produces: `mq mode [--repo R] [--base B]`. Step 1 for every repository: pin the target tip SHA, read the git tree of `.github/` at it and the text of each workflow file. A failed or truncated tree read is `hold: indeterminate`. The target is **plain** when there is no active or pending policy, no workflow text matching `^\s*merge_group:` (a grep, so plain repositories never need `yq`), and the effective rules have no `merge_queue` rule; plain → `direct` without reading variables or ruleset details.
- Every other target is a **variant**; it needs `yq`, reads the policy at the pinned SHA (unreadable with a readable tree → indeterminate), effective rules with `ruleset_id`, details (`includes_parents=true`) and `bypass_actors` of contributing active rulesets only (field missing → indeterminate), repository settings (field missing → indeterminate), repository and organization variables (all pages), and runs `mq shape ci.yml --others .github/workflows` at the pinned SHA. Results:
  - workflow with `merge_group`, rule, or variable present but no active and no pending policy → `hold: policy` (adopted repository that lost its policy);
  - pending policy only, no rule, no variable, shape conforms → `direct variant` (dormant install; ruleset compared only to today's direct requirements);
  - active policy, rule present, variable exactly `on`, no org variable, everything matching → `queue`;
  - active policy, no rule, no variable, full direct policy reads back (strict on, seven checks from `15368`, protections, no bypass) → `direct variant`;
  - rule without variable → `hold: transition`; variable `on` without rule → `hold: unsafe`; any readable mismatch → `hold: policy`; wrong-case value or org variable → `hold: value`; any unreadable input → `hold: indeterminate`.
- [ ] **Step 1: Write failing tests:** `mode_plain_direct_minimal_reads` (asserts no variable, ruleset-detail or `yq` use), `mode_plain_masked_404_holds`, `mode_tree_truncated_holds`, `mode_policy_unreadable_tree_ok_holds`, `mode_adopted_policy_lost_policy` (workflow has `merge_group`, no policy, no rule, no variable → `hold: policy`), `mode_dormant_direct_variant`, `mode_queue_ok`, `mode_transition`, `mode_unsafe`, `mode_direct_variant_ok`, `mode_direct_variant_strict_off_policy`, `mode_direct_variant_four_checks_policy`, `mode_direct_variant_bypass_policy`, `mode_queue_four_checks_policy`, `mode_wrong_integration_policy`, `mode_queue_params_policy`, `mode_queue_strict_on_policy`, `mode_missing_deletion_policy`, `mode_missing_non_fast_forward_policy`, `mode_missing_pull_request_rule_policy`, `mode_two_queue_rules_policy`, `mode_forking_policy`, `mode_auto_merge_policy`, `mode_squash_only_policy`, `mode_inherited_bypass_policy`, `mode_inherited_bypass_hidden_indeterminate`, `mode_unrelated_bypass_ignored`, `mode_inherited_rule_later_page`, `mode_variable_later_page`, `mode_org_variable_later_page_value`, `mode_value_uppercase`, `mode_shape_drift_policy` (guard changed, lane removed, task substituted, validator step removed: each → policy), `mode_yq_missing_variant_indeterminate`, `mode_settings_field_missing_indeterminate`, `mode_rules_500_indeterminate`, `mode_non_default_target_direct`.
- [ ] **Step 2: Run**; FAIL. **Step 3: Implement** `mode_resolve`. **Step 4: Run**; PASS.
- [ ] **Step 5: Commit** `feat(mq): mode discovery against the approved policy`.

### Task 4: `mq evidence`

**Files:** Modify `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`; add scenarios from captured Phase 0 payloads.

**Interfaces:**
- Produces: `mq evidence <run-id> --attempt N --expect-sha SHA --expect-event pull_request|merge_group [--repo R] [--policy FILE]`. The caller names the credited attempt; the command never picks the latest. Reads the run record and `/actions/runs/{id}/attempts/{N}/jobs`.
- Revision binding (Phase 0 Q14 confirms the fields): for `merge_group`, the executed revision is the run's `head_sha` (the group commit) and the policy is read at that commit's first parent (the group base, group size 1). For `pull_request`, the executed revision is the merge of the PR head with its base; evidence requires the run record's `pull_requests[0].base.sha` to be an ancestor of `head_sha` (head up to date, so the merge tree equals the head tree; the direct ruleset is strict) and reads the workflow at `head_sha` and the policy at that base SHA. `--policy FILE` replaces the policy read for the dormant-install proof only (PR 5).
- Checks: the workflow at the executed revision passes `mq shape`; for each required check exactly one job, `success`, with exactly one step `Task` concluded `success` and step `Placeholder` concluded `skipped`; for `ci-required` on `merge_group`, steps `Workflow contract` and `Queue policy` concluded `success`. Failed or partial reads → 20; a complete mismatch → 15.
- [ ] **Step 1: Write failing tests:** `evidence_group_ok`, `evidence_direct_ok`, `evidence_direct_head_behind_base_15`, `evidence_dormant_policy_override_ok`, `evidence_placeholder_only_15`, `evidence_skipped_job_15`, `evidence_task_missing_15`, `evidence_duplicate_task_15`, `evidence_masked_failure_15` (Q15 payload), `evidence_substituted_command_same_name_15`, `evidence_workflow_contract_missing_15`, `evidence_wrong_workflow_15`, `evidence_wrong_event_15`, `evidence_wrong_sha_15`, `evidence_credited_attempt_1_kept_after_attempt_2_fails`, `evidence_historical_policy_unchanged_by_later_edit`, `evidence_jobs_read_fails_20`, `evidence_jobs_not_yet_published_20`, `evidence_jobs_later_page`.
- [ ] **Step 2: Run**; FAIL. **Step 3: Implement.** **Step 4: Run**; PASS.
- [ ] **Step 5: Commit** `feat(mq): attempt-bound run evidence`.

### Task 5: `mq enqueue`, `mq wait`, `mq status`

**Files:** Modify `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`; add scenarios (many from Phase 0 traces).

**Interfaces:**
- Consumes: Phase 0 "Decisions for `mq`"; `mode_resolve`; `mq evidence`.
- Handle: `mq1.` followed by unpadded base64url of compact JSON `{"v":1,"repo":"o/r","base":"main","pr":N,"head":"<sha>","entry":"<id>","enqueued_at":"<iso>","op":"<uuid>"}`.
- State: `${XDG_STATE_HOME:-$HOME/.local/state}/mq/v1/<sha256(repo)>/<pr>/<head>/` holding `intent-<op>.json` (states `prepared` → `sending` → `accepted` | `failed`, each written by temp file and `mv` before the next action) and `receipt-<sha256(handle)>.json`.
- Result file (`--result FILE`): `{"v":1,"command","op","exit","outcome","handle","position","detail","host","at"}`, written by temp file and `mv` before exit.
- Status and receipt JSON (exact keys; source in brackets): `v`, `handle`, `op` [handle], `pr`, `certified_head`, `entry`, `enqueued_at` [handle], `assessed_base` [intent, else null], `position`, `state` [GitHub, live entries], `group_base`, `group_sha`, `run_id`, `run_attempt`, `run_url`, `lanes` (`{name: conclusion}`), `landed_sha`, `outcome` [GitHub], `unavailable` (array of keys that are null because their source was not observable). Ancestry uses `gh api repos/{r}/compare/{landed}...{base}` (status `ahead` or `identical`), not the local checkout.
- `mq enqueue <pr> --op UUID --head SHA --assessed-base SHA --result FILE [--repo R] [--jump] [--retry-of HANDLE --infra-retry TEXT] [--readmit] [--resume]`. The caller generates the op ID and records it before launch (Task 8).
  1. Existing intent for this op: `accepted` → rewrite the result and exit 0; `sending` → reconcile (step 7); `failed` → exit with the recorded code. No local intent with `--resume` (the op was launched elsewhere) → reconcile from GitHub (step 7). Otherwise write `prepared`.
  2. Wait (fake-clock aware) for the post-ready run of the current ready cycle on `--head` for the current target, per the Phase 0 ready-cycle rule, with all seven `Placeholder` steps `success`. Draft or no ready event for this head → 15; failed or cancelled → 15; still pending after 180 minutes → 20 with the run URL.
  3. Check the retry rule from fully paginated history since the head became current, in timeline order: first admission; `--readmit` after a `withdrawn` removal only; `--retry-of` + `--infra-retry` after exactly one failure-class removal with nothing admitted since; refuse a withdrawn retry and any second failure (15); any `indeterminate`-class or unattributable removal, or a failed history page → 20.
  4. With `--jump`, snapshot the queue's running runs.
  5. Final reads, immediately before the mutation: PR (head, draft, base ref, ready cycle), `mq mode`, target tip. Head changed → 12; draft or retargeted → 15; `hold: indeterminate` → 20; any other non-`queue` mode → 15; tip ≠ `--assessed-base` → 14 printing `base-moved <sha>`. All with zero mutations.
  6. Write `sending`, then call `enqueuePullRequest(expectedHeadOid: --head, jump)` once.
  7. Response lost, or reconciling: accept the live entry only if the Phase 0 attribution rule ties it to this op; otherwise exit 20 leaving `sending`. Never a second call.
  8. Write `accepted` and the result; with `--jump`, cancel only snapshot runs that meet the obsolescence evidence; exit 0.
- `mq wait <handle> [--result FILE]`: polls every 120 s with the Global Constraints backoff and cutoff; never blocks in `gh run watch`; reads all pages of runs and timeline. Within one live entry, a replacement group run makes the earlier run obsolete: cancel that exact run ID once the obsolescence evidence holds, logging cleanup failure on its own stderr line. It records the credited attempt when it first sees the group run complete. Outcomes: removal reasons map by the reason table (`removed` 10, `withdrawn` 16, unknown 20); closed 11; head pushed 12; `merged` (0) only when the merge is attributed to this entry and `mq evidence <run> --attempt <credited> --expect-sha <group sha> --expect-event merge_group` is 0 and the landed SHA is reachable from the base; evidence 20 keeps polling until the cutoff (20, resumable); evidence 15 or unattributable merge → 13. On 10, 16, 11, 12, cancel surviving runs only where Phase 0 shows GitHub leaves them running.
- `mq status [--repo R] [--attempt HANDLE]`: queue table plus active `merge_group` runs not matched to a live entry by run and entry (not by ref state); with `--attempt`, the status JSON above.
- [ ] **Step 1: Write failing tests:** `enqueue_waits_post_ready`, `enqueue_old_green_from_previous_cycle_ignored`, `enqueue_no_ready_event_15`, `enqueue_convert_to_draft_during_wait_15`, `enqueue_retarget_during_wait_15`, `enqueue_head_push_during_wait_12`, `enqueue_target_change_during_history_read_15`, `enqueue_ready_change_during_jump_snapshot_15`, `enqueue_base_move_during_final_read_14_zero_mutations`, `enqueue_base_move_after_green_14_zero_mutations`, `enqueue_mode_indeterminate_20_zero_mutations`, `enqueue_mode_policy_15`, `enqueue_placeholder_failed_15`, `enqueue_placeholder_cancelled_15`, `enqueue_pending_180_min_20`, `enqueue_cross_repo_15`, `enqueue_expected_head_oid_sent`, `enqueue_result_file_written`, `enqueue_lost_response_attributable_0`, `enqueue_lost_response_competing_20_one_mutation`, `enqueue_killed_after_prepared_resume_same_host_one_mutation`, `enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation` (0 when attributable, else 20), `enqueue_killed_after_result_resume_returns_handle`, `retry_after_failure_ok`, `retry_second_failure_15_empty_state`, `retry_withdrawn_retry_15`, `retry_readmit_after_withdrawal`, `retry_unknown_reason_20`, `retry_history_later_page`, `retry_history_page_fails_20`, `retry_backdated_commit_uses_timeline_order`, `jump_cancels_only_proven_obsolete`, `wait_merged_verified`, `wait_A_removed_B_merged_same_head` (A → 10 or 16, B → 0), `wait_receipt_free_second_host`, `wait_merged_evidence_outage_then_recovers` (20, then 0 on resume), `wait_credited_attempt_kept_after_rerun`, `wait_merged_placeholder_only_13`, `wait_merged_wrong_sha_13`, `wait_withdrawn_16`, `wait_unknown_reason_20`, `wait_closed_11_cancels_surviving`, `wait_head_pushed_12`, `wait_mode_change_keeps_following`, `wait_live_rebuild_cancels_old_run`, `wait_cancel_failure_keeps_outcome`, `wait_run_later_page`, `wait_run_page_fails_20_no_cancel`, `wait_backoff_caps_600`, `wait_outage_30_min_20`, `wait_result_file_written`, `wait_resolved_returns_recorded`, `handle_roundtrip_opaque_ids`, `status_empty_state_live_removed_merged_ambiguous`, `status_live_entry_later_page`, `status_ancestry_from_unrelated_dir`, `status_unavailable_fields_listed`.
- [ ] **Step 2: Run**; FAIL. **Step 3: Implement.** **Step 4: Run**; PASS on both platforms; `bash -n` and `shellcheck` clean on `mq`, `test-mq.sh` and `_shared/ci-queue/*.sh`.
- [ ] **Step 5: Commit** `feat(mq): enqueue, wait and status with resumable operations`.

### Task 6: Install path and README

**Files:** Modify `scripts/test-install-skills.sh`, `README.md`.

- [ ] **Step 1: Write the failing check:** the installer test copies the tracked `_shared/scripts/mq` with its git mode into the temporary source tree, asserts `git ls-tree HEAD -- _shared/scripts/mq` shows `100755`, and invokes `mq --help` through `~/.agents/skills/_shared/scripts/mq` and `~/.claude/skills/_shared/scripts/mq`; with the executable bit removed the test fails.
- [ ] **Step 2: Run** `bash scripts/test-install-skills.sh`; FAIL; make it pass; PASS.
- [ ] **Step 3: Update README:** layout lines for `_shared/scripts/` and `_shared/ci-queue/`; shared helpers are called as `<skill-base-dir>/../_shared/scripts/<name>`; `test-mq.sh` and `test-ci-queue.sh` under "Tests" (manual, macOS bash 3.2 and Linux).
- [ ] **Step 4: Commit** `docs: shared mq helper install and tests`.

PR 1 ends here: review loop, certify, merge in direct mode.

---

## PR 2 (skills): CI-standard merge-queue variant

Branch `claude/ci-standard-queue-variant`. Depends on PR 1.

### Task 7: Variant assets, audit and owner procedures

**Files:**
- Create: `standardize-github-ci/assets/ci.merge-queue.yml` (canonical shape), `assets/ruleset.merge-queue.json`, `assets/ruleset.direct-variant.json` (seven checks, strict on, no bypass), `assets/merge-queue.json` (policy template; `workflow_contract_run` left as a required placeholder value the adopter must replace), `scripts/select-ci-asset.sh`
- Modify: `standardize-github-ci/scripts/audit-ci.sh`, `scripts/test-skill.sh` (including line 908 and any review-loop wording assertions)
- Modify: `SKILL.md` (lines 8, 12, 55, 62), `references/ci-policy.md` (Merge-queue variant section; lines 78, 84, 92; forbids-exception), `references/migration.md`, `agents/openai.yaml`

**Interfaces:**
- The variant uses `_shared/ci-queue/placeholder.sh` and `policy.sh` from PR 1; adopters vendor `policy.sh` as `scripts/ci-queue-policy.sh` and inline `placeholder.sh` as the placeholder step body. Adopting the variant requires an in-repository validator that rejects the Task 2 mutations; its exact invocation is the policy's `workflow_contract_run`, and qualification must show its specific failure.
- `select-ci-asset.sh <repo-path>` prints `ci.merge-queue.yml` when the repository has an active or pending policy or a workflow with `merge_group`, else `ci.yml`; the skill's apply and re-standardize steps use it.
- `audit-ci.sh [repository-path]` keeps `CI_AUDIT_RULESET_JSON` and `CI_AUDIT_RULESET=live`. For a variant it runs `mq shape ci.yml --policy … --others .github/workflows` and checks that the vendored `ci-queue-policy.sh` equals the shared `policy.sh` and that `workflow_contract_run` is not the template placeholder; with `CI_AUDIT_RULESET=live` it runs `mq mode --repo <owner/name of the audited path> --base <its default branch>`: `queue` or `direct variant` → conformant on that axis; `hold: policy|value|unsafe|transition` → a deviation (exit 3) quoting the line; `hold: indeterminate` → exit 2 quoting the line. Strictness is checked per mode (on for direct, off for queue). Missing `mq` or `yq` on the variant path → exit 2 naming it.
- `references/migration.md` is the authoritative owner procedure, pinned by revision in the wizard (Task 11):
  - **Forward:** token holder holds admissions and records the hold-start SHA; policy activation PR merges; queue ruleset applied (readback `hold: transition`); armed requests cancelled (readback); `MERGE_QUEUE=on` (readback `queue`); canary.
  - **Rollback:** Josh announces the direct-turn owner and the request channel (a message to that owner's session; an agent that cannot reach it asks Josh, who relays), deletes the variable (readback `hold: transition`); while the queue rule stays, dequeue every entry, cancel every active `merge_group` run found by run and entry, cancel PR runs started while the variable was on, and write the durable inventory (PR, head, base, author session, placeholder results, armed request) to the wizard's inventory file; return each listed ready head to draft; immediately before rule removal, re-read armed requests, entries, active group runs, placeholder-capable PR runs and ready heads, and stop with the rule and hold in place on any incomplete or non-empty read; one ruleset write removes the queue rule and restores strict checking, the seven pinned checks and no bypass, read back as `direct variant`; the turn owner then grants turns one at a time, and each PR's own session reassesses its base, certifies and re-readies in its turn.
  - **Unexpected rule loss (`hold: unsafe`):** hold admissions; restore the approved queue rule; inspect `main` from the last known-good SHA for direct merges; placeholders that started after the loss failed, but placeholder results that went green before it survive and can satisfy a direct merge, so list every open ready head with green placeholder results and return it to draft as in rollback.
  - **Policy change:** hold and drain; land the policy change as the sole queue entry (the group's base policy and the live rules are still the old ones, so it passes); Josh applies the matching ruleset; release after `mq mode` reads `queue`. A change the old required checks cannot pass goes through rollback to direct, the change, then forward.
- [ ] **Step 1: Write failing fixtures** in `test-skill.sh`: the variant asset passes `mq shape` with a filled-in policy; the template policy's placeholder `workflow_contract_run` fails the audit; a vendored `ci-queue-policy.sh` that differs from `policy.sh` fails; `select-ci-asset.sh` picks the variant for active policy, pending policy and `merge_group` workflow, and `ci.yml` otherwise; each Task 2 rejection through the audit; audit of checkout B from checkout A, live (fake `gh`) and fixture modes, for strict-on direct, strict-off queue, policy disagreement (exit 3), indeterminate live read (exit 2) and missing `mq` (exit 2); direct fixtures unchanged; classifier with non-`main` default, with and without symbolic remote HEAD, and with `CI_BASE_SHA`.
- [ ] **Step 2: Run** `bash standardize-github-ci/scripts/test-skill.sh`; FAIL.
- [ ] **Step 3: Implement** assets, script, audit and text.
- [ ] **Step 4: Run**; PASS.
- [ ] **Step 5: Commit** `feat(ci-standard): merge-queue variant, audit and owner procedures`.

PR 2 ends here.

---

## PR 3 (skills): review loop and skill text

Branch `claude/mq-review-loop`. Depends on PR 1. Use `writing-for-agents` for every edit.

### Task 8: Two-path review loop and its callers

**Files:**
- Modify: `_shared/REVIEW-LOOP.md` (Structure; For each PR steps 4–8; Exact-head certification and hosted CI; When the default branch advances)
- Modify: `planit/SKILL.md` (steps 3–6), `implement-architecture-slice/SKILL.md` (Step 3 line 78, Step 4 lines 92–106, Step 5), `loop-review-merge/SKILL.md` (steps 3–4, completion), `architecture-handoff/SKILL.md` (line 34), `orchestrate-architecture-program/SKILL.md` (lines 26, 48, 54, 76), `WORKERS.md` (lines 25, 37, 46), `FOLLOW-UPS.md` (line 41)
- Modify: any assertion that pins the edited wording, in the same commit

**Interfaces:**
- Anchors `#merge-path`, `#queue-mode`, `#direct-mode`, `#closure-receipt` in `REVIEW-LOOP.md`.
- Caller contract, stated once in `#merge-path` and linked everywhere:
  - Run `<skill-base-dir>/../_shared/scripts/mq mode --base <target>` before certifying and again before readying. `queue` → queue path; `direct` → today's direct path; `direct variant` → direct path, and before merging, `mq evidence <post-ready run> --attempt <the attempt whose success the agent observed> --expect-sha <head> --expect-event pull_request` must exit 0 (15 → treat as a failed run; 20 → re-read after the next watcher wake); `hold` → stop and report the line; exit 2 or `mq` missing → stop and report (no fallback to the old text).
  - Choosing the PR body: when creating a PR whose issue closure depends on a receipt (architecture slice children; any issue a caller closes only after verification), use `Refs #N` in queue and `direct variant` modes. Before `mq enqueue`, read `closingIssuesReferences`; for each such issue edit the body to `Refs #N` and re-read until the list no longer contains it.
  - Before launching `mq enqueue`, generate an op ID and record owner, PR, head, op ID, host and result-file path in coordinator state (or the thread for a standalone session). Launch it as the single background command `mq enqueue <pr> --op <id> … --result <file> > /dev/null 2>&1; rc=$?; echo "mq enqueue finished, exit $rc"; exit $rc`. On wake read the result file: 0 → record the handle and start the one `mq wait` watcher the same way; 12 → head assessment and certification; 14 → base assessment (pinned conflict check, review decision, new `--assessed-base`); 15 → report the refused precondition; 20 → re-run with the same `--op` (adding `--resume` on another host); 2 → stop and report.
  - `mq wait` outcomes: 0 → closure receipt; 10 → diagnose (product failure returns to draft and review; one infrastructure retry with `--retry-of`; conflict or group-base failure → certification-phase base update); 16 → wait for Josh; 11 → attempt ends, no merge closure; 12 → certification for the new head; 13 → stop, child issues and frontiers untouched, report; 20 → read `mq status --attempt`, restart one watcher; 2 → stop and report.
  - Direct-mode merge turns: in GridCast direct operation (and existing coordinator-managed arrangements) merges stay one at a time under the turn owner Josh names, requested through the channel in his rollback announcement; a standalone repository without a coordinator needs no turn.
  - Closure receipt: queue mode `merged` status JSON (handle, landed SHA, run URL); direct mode today's evidence plus, for `direct variant`, the `mq evidence` result. Journal, deferred-finding revalidation, child closure, frontier advancement and tracker updates require it.
- Skill edits: `planit` steps 3–6 and `loop-review-merge` steps 3–4 point to `#merge-path`; `implement-architecture-slice` Step 3 chooses the body by the rule above, Step 4 re-checks the frontier prediction immediately before enqueue and separates certified head from landed SHA, Step 5 cites the receipt; `architecture-handoff` line 34 names "the review loop's merge path for the repository's mode"; orchestrator: in queue mode workers ready, enqueue and wait themselves; the coordinator sequences dependent and frontier-coupled slices, records each worker's op ID, result locator and handle as soon as known, never starts a second waiter for one op, reads `mq status --attempt` (or the result file) before redispatch, keeps serializing journal, tracker and shared-status writes, and keeps the serialized turn in direct mode.
- [ ] **Step 1: Write the execution traces** as a checklist in the PR description: (a) queue-mode slice from Step 3 to Step 5 with distinct feature and landed SHAs; (b) the same slice killed after `mq enqueue` wrote `sending`, resumed by another worker on another host from coordinator state; (c) standalone `planit` PR in a personal repository (plain direct, no turn, no `yq`); (d) GridCast fallback merge in `direct variant` by a worker that cannot reach the turn owner directly; (e) a slice whose draft was opened under the old direct-mode template with `Closes #child`, converted before enqueue, ending in `mq wait` 13 with the child still open; (f) two workers completing at once, with serialized tracker writes; (g) `mq mode` exit 2 and `hold: indeterminate` during enqueue. For each, every instruction followed is reachable by a positive link from the entry skill.
- [ ] **Step 2: Edit** the files to the content above.
- [ ] **Step 3: Walk each trace** against the edited text and record the path taken; run `bash standardize-github-ci/scripts/test-skill.sh` and `git diff --check`.
- [ ] **Step 4: Host readiness before merge:** on each participating host, pull the skills checkout at PR 1's merge, run `scripts/install-skills.sh --check`, `mq mode --repo the-sarge/skills` and `mq mode --repo GridCastIO/gridcast`; the first must print `direct` and the second `direct` (before PR 5) or `direct variant` (after). A host that fails is fixed first; PR 3 merges only after every host passes.
- [ ] **Step 5: Commit** `docs(review-loop): queue and direct merge paths with one caller contract`.

PR 3 ends here.

---

## PR 4 (dotfiles): watcher rule

Branch `claude/mq-watcher-rule` in `the-sarge/dotfiles`.

### Task 9: Mode-aware watcher rule

**Files:** Modify `agents/.agents/AGENTS.md` line 32 (the Claude and Codex paths are symlinks to it).

Required content: in queue mode the background commands are the review loop's `mq enqueue` and `mq wait` procedures (link `#merge-path`), with their status-preserving wrappers; PR-check inspection, the base-stability condition and the merge command apply to direct mode only; "merge only when the review loop's conditions hold" stays; auto-merge is never authorized.

- [ ] **Step 1: Edit.** **Step 2:** on each participating host confirm both harness paths resolve to the edited file. **Step 3: Commit** `agents: mode-aware CI watcher rule`.

PR 4 ends here.

---

## PR 5 (gridcast): dormant workflow variant and validator

Branch `claude/merge-queue-variant` in `GridCastIO/gridcast`. Merges in direct mode under today's token protocol. It installs the policy only as `.github/merge-queue.pending.json`, so `mq mode` reports `direct variant` (dormant) and today's ruleset stays valid. ADR 0051: no Transfer-path effect.

### Task 10: Variant workflow, validator, vendored scripts and pending policy, in one commit

**Files:**
- Modify: `.github/workflows/ci.yml` (canonical shape, Task 2)
- Modify: `scripts/ci-workflow-contract/main.go` (`validateCI`, `requireStandardSteps`, `requireToolchainBaseline`, an all-workflow scan of `.github/workflows/*.y{a,}ml` for `merge_group` and reserved check identities; add `Defaults`, `Container`, `Services` to `job`, `Defaults` to `workflow`, `WorkingDirectory` to `step`)
- Test: `scripts/ci-workflow-contract/main_test.go` (`TestMergeQueueVariantShape`; new cases in `TestContractRejectsStructuralRegressions`)
- Create: `scripts/ci-queue-policy.sh` (verbatim `_shared/ci-queue/policy.sh`), `scripts/ci-queue-placeholder.sh` (verbatim `placeholder.sh`, the source the inline step body must equal), `scripts/ci-queue-policy_test.sh` (the Task 2 `test-ci-queue.sh` cases, ported), `.github/merge-queue.pending.json` (GridCast values; `workflow_contract_run` exactly `go -C scripts/ci-workflow-contract run . "$GITHUB_WORKSPACE"`)
- Modify: `Taskfile.yml` (`workflow-check` runs `ci-queue-policy_test.sh`), `docs/LOCAL-VALIDATION.md` "Hosted CI"

**Interfaces:**
- Validator constants mirror Task 2: `placeholderPredicate`, `placeholderLabel`, `placeholderRun` (equal to `scripts/ci-queue-placeholder.sh` minus shebang; a test compares them), `workflowContractRun`, `groupPolicyRun = "./scripts/ci-queue-policy.sh group"`. `requireToolchainBaseline` accepts the version step with the canonical guard and keeps its checks for other workflows. Existing `contents: read`, shell, `continue-on-error`, strategy and `needs` checks are reused. The validator also requires exactly one of `.github/merge-queue.json` and `.github/merge-queue.pending.json`, each parsing as version 1.
- The legacy shape is rejected from this commit on.
- [ ] **Step 1: Write failing tests:** variant accepted; each Task 2 rejection; a fifth workflow with `merge_group`, a reserved job ID and a reserved display name each rejected; `requireToolchainBaseline` with an unguarded or wrongly guarded version step rejected; no policy file, both policy files, invalid policy each rejected; inline placeholder body equals `ci-queue-placeholder.sh`; `ci-queue-policy_test.sh` includes the placeholder run in an empty directory.
- [ ] **Step 2: Run** `./scripts/ci-workflow-contract_test.sh`; FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `./scripts/ci-workflow-contract_test.sh`, `bash scripts/ci-queue-policy_test.sh`, `task workflow-check`, `env -u MERGE_QUEUE task ci`; PASS. Cross-check from the skills checkout: `mq shape .github/workflows/ci.yml --policy .github/merge-queue.pending.json --others .github/workflows` exits 0; `cmp scripts/ci-queue-policy.sh <skills>/_shared/ci-queue/policy.sh`.
- [ ] **Step 5: Commit** `ci: dormant merge-queue workflow variant with validator and policy checks`.

PR 5 ends here. Its post-ready run must pass `mq evidence <run> --attempt <observed> --expect-sha <head> --expect-event pull_request --policy .github/merge-queue.pending.json` with the variable unset: seven real `Task` steps. After merge, `mq mode --repo GridCastIO/gridcast` must print `direct variant`.

---

## Phase 6: GARM qualification

### Task 11: Build the owner wizard

**Files:** Create `~/bench-merge-queue/switch-wizard.sh` with the `wizard` skill, implementing `references/migration.md` at a pinned skills revision printed on start; inventories go to `~/bench-merge-queue/inventory-<timestamp>.json`.

- [ ] **Step 1: Generate** the forward, rollback, rule-loss and policy-change flows from `migration.md`, each step followed by its `mq mode`/`mq status` readback; resumable from the last completed step on any host that has the inventory file.
- [ ] **Step 2: Dry-run** against recorded Phase 0 payloads.

### Task 12: Qualify on a scratch copy of GridCast

**Files:** Create (branch `claude/mq-qualification-results`, own docs PR) `docs/superpowers/specs/2026-12-10-merge-queue-qualification.md` plus redacted traces.

- [ ] **Step 1: Owner actions** for the scratch repository, pool windows, xlarge coordination and the fork case; job-minute estimate from the matrix.
- [ ] **Step 2: Build the scratch tree** as a full copy of GridCast's `main` at the commit that merged PR 5 (every workflow, script, Taskfile and file the validator reads), with the pending policy renamed to active; then replace only the bodies of the seven Taskfile targets with an inert script that prints `git rev-parse HEAD` and exits per `ctl.json`. No secrets copied. Record the commit.
- [ ] **Step 3: Green baseline:** one code PR through the queue; every lane's printed SHA equals the group SHA and the landed SHA; `Workflow contract` and `Queue policy` succeed; `mq wait` → 0.
- [ ] **Step 4: Negative matrix,** each with its expected failing mechanism (validator diagnostic, policy line, ruleset block) recorded and `main` unchanged: docs-only group with a malformed lane (the `Workflow contract` step fails with the validator's message); skipped lane; removed task; masked failure; shell override; renamed task step; same-name check from a second workflow; same-name commit status from another integration; four-check ruleset with both switches on, via `mq` and via native admission; policy drift mid-group; candidate deleting the policy file; placeholder-only head at each step of both switch procedures including an interrupted step; armed "Merge when ready" on a full-check head with no live entry; retarget; fork-origin fixture per Josh's decision.
- [ ] **Step 5: Behaviour and capacity:** jump on new and waiting entries; withdrawal before and during a run, including a run held pending for at most 15 minutes then cancelled; live-ref orphan; `mq wait` resumed from a handle on a second host with no state; an enqueue killed after `sending` and resumed on a second host; ready-to-last-placeholder latency with real lanes busy on the container pool; `gh` and `jq` on the container and xlarge images; label-to-pool mapping and runner start time per pool.
- [ ] **Step 6: Rehearse the wizard** live: forward with the hold-start SHA, the activation commit and a canary (and a second case where one extra commit lands, which must stop release); rollback with a conflicting ready head, an empty queue with a live-ref run, an armed request, an interrupted inventory read, and two drafts returned to direct one at a time through the turn owner; rule loss with a previously green head and a newly run placeholder; a policy change interrupted between the policy merge and the ruleset write, resumed from another host. Rollback starts zero replacement full runs.
- [ ] **Step 7: Report** pass/fail per case to Josh. Every mandatory case passing (and the fork case run or accepted by Josh) is a prerequisite for Task 15. Delete the scratch repository, remove temporary pool access, and confirm the GARM instance list shows no scratch runner.

---

## Phase 7: Cutover

### Task 13: Refresh participants

- [ ] **Step 1:** on each participating host: update the skills checkout, `scripts/install-skills.sh --apply`, then `--check --expect-ref <skills sha>`; pull dotfiles; confirm the watcher rule resolves.
- [ ] **Step 2:** rewrite or retire the Claude memory notes listed in the design.
- [ ] **Step 3:** list open PRs targeting GridCast `main` whose `closingIssuesReferences` include receipt-dependent issues; convert each to `Refs #N` and re-read.
- [ ] **Step 4:** each active orchestrator, worker and one-off session confirms in its own thread that it has the queue path; the WB-G3 token holder keeps the list. All confirmations are a prerequisite for Task 15.

### Task 14: Policy activation PR (inside the hold)

- [ ] **Step 1:** after the token holder starts the admission hold and records the hold-start SHA, open a PR that only renames `.github/merge-queue.pending.json` to `.github/merge-queue.json`; run its loop; the token holder merges it in direct mode. `mq mode` then reports `hold: policy` (the old ruleset fails the direct-variant readback), expected inside the hold.

### Task 15: Switch, canary and release

- [ ] **Step 1: Josh runs the wizard's forward flow:** queue ruleset (readback `hold: transition`); armed-request check and cancellation; `MERGE_QUEUE=on` (readback `queue`).
- [ ] **Step 2: Canary:** one representative code PR through the queue path. Release requires `mq wait` 0 with seven `Task` steps on the landed SHA, and `main` since the hold-start SHA containing exactly the activation commit and then the canary commit, with no other entry or group run; anything else is a cutover exception for Josh.
- [ ] **Step 3: Release:** the token holder announces the end of merge turns; trackers #2593 and #2489 retire the token protocol (and their OmniFocus mirrors are updated); parked workers proceed in their orchestrator's order.
- [ ] **Step 4: If the canary fails** for infrastructure or workflow reasons, Josh runs the wizard's rollback; the token holder resumes serialized direct merges.
- [ ] **Step 5: After release:** close the Change A plan as superseded; create an OmniFocus task, due two weeks after release, for this session's owner to measure rebases, reruns and fleet overlap against the design's success criteria and report to Josh.

---

## Self-review notes

- Spec coverage: switch → 3, 11, 15; policy → 2, 3, 7, 14; path → 5, 8; lanes really run → 2, 4, 7, 10; base changes → 5, 8; outages and priority → 5, 7, 11; workflow → 2, 10; ruleset → 7, 15; trusted origin → 3, 5, 12; switch procedures → 7, 11, 12; `mq` → 1–6; files → 6–10; rollout → 0, 11–15.
- Findings: every F, P and V item is listed with its task in the dispositions file.
- Deviations from the spec, for review: (1) the in-run shape check is GridCast's Go validator, invoked directly as a pinned `merge_group` step, with `mq shape` as the independent check that `mq mode` and the audit use; (2) GridCast installs the variant dormant (pending policy file) and activates it with a rename inside the cutover hold.
