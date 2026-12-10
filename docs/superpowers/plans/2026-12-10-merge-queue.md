# Merge Queue Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Each PR below also follows `planit`'s review loop (`_shared/REVIEW-LOOP.md`) before it merges; this plan is its approved plan.

**Goal:** Replace GridCast's merge-turn token with GitHub's merge queue, driven by a shared `mq` helper that any local agent can use, with a switch Josh controls and a qualified, canary-gated cutover.

**Architecture:** A bash helper (`_shared/scripts/mq`) owns mode discovery, workflow shape checking, admission, attempt tracking and run evidence. The review loop and the skills that restate it branch on `mq mode`. GridCast's `ci.yml` gains a `merge_group` path and placeholder PR checks; inside every queue run `ci-required` runs GridCast's Go workflow validator and a live-policy check as pinned steps. Rollout: GitHub-behaviour probe, five PRs, GARM qualification, then Josh's cutover with one canary. GridCast's policy file lands only inside the cutover hold, so GridCast stays in plain direct mode until then.

**Tech Stack:** bash 3.2+ with `gh`, `jq`, `git` (and `yq` on the variant path only); GitHub GraphQL and REST; GitHub Actions; Go (GridCast's `scripts/ci-workflow-contract`).

**Spec:** `docs/superpowers/specs/2026-12-10-merge-queue-design.md` (approved by Josh 2026-12-10). Review dispositions: `docs/superpowers/specs/2026-12-10-merge-queue-review-dispositions.md` (same branch): design items F1–F19 and plan items P1–P28.

## Global Constraints

- Repositories: `the-sarge/skills`, `the-sarge/dotfiles`, `GridCastIO/gridcast`. One feature branch and worktree per PR under `/Volumes/worktrees/<slug>/<repo>`; never commit to `main`.
- This plan, the design and the dispositions merge first, as one docs PR (`claude/merge-queue-design`), after this plan's review loop. Phase 0 and Phase 6 results each land as their own docs PR before the first task that consumes them (P27).
- Required check names (exact): `ci-required`, `ci-native-linux-arm64`, `ci-native-macos-arm64`, `ci-native-windows`, `ci-desktop-web`, `ci-desktop-macos`, `ci-desktop-windows`. Task mapping: `ci-required` runs `task ci`; every other job runs `task <job-name>`.
- Placeholder predicate (verbatim everywhere): `github.event_name == 'pull_request' && github.event.pull_request.base.ref == github.event.repository.default_branch && vars.MERGE_QUEUE == 'on'`.
- Queue rule values: squash, `ALLGREEN`, `max_entries_to_build` 1, `min_entries_to_merge` 1, `max_entries_to_merge` 1, `min_entries_to_merge_wait_minutes` 0, `check_response_timeout_minutes` 180. Actions source: integration ID `15368`.
- Watcher interval 120 seconds; error backoff capped at 600 seconds; 30 minutes without a successful read ends a wait as `indeterminate`.
- Only Josh writes the ruleset, the variable, repository settings and pools, and only Josh approves scratch repositories, paid runner use and infra changes (see Owner actions).
- Repository auto-merge stays off; `gh pr merge` and `--admin` are never used in queue mode.
- Scripts run on macOS bash 3.2 and Linux; tests use the sequenced fake `gh` and fake clock (Task 1), no network, no wall-clock waits.
- Markdown: one physical line per paragraph. Skill text follows the `writing-for-agents` skill.
- No new approval gates; no verifier gate before the queue (Josh, 2026-12-10).

## Owner actions

Every action below needs Josh's explicit yes at the time, with the cost stated; the actor performs it only after that, and reads back the result.

| Action | When | Actor | Readback |
| --- | --- | --- | --- |
| Create `GridCastIO/merge-queue-probe` (private) and its ruleset; run Phase 0 on `ubuntu-latest` (estimate from the Task 0 matrix before asking) | Task 0 | agent, with Josh's yes | `gh api repos/…/rulesets` matches the probe ruleset |
| Grant `delete_repo` to `gh` for scratch clean-up, then revoke | Tasks 0, 13 | Josh | `gh auth status` scopes |
| Create `GridCastIO/merge-queue-qual`; if GARM pools are repository-scoped, add it to the seven lanes' pools and remove it afterwards | Task 13 | Josh (infra), agent (repo contents) | `pools.json` on m4mini; no scratch jobs left |
| Use the real `ci-required` xlarge pool during qualification | Task 13 | Josh coordinates with the WB-G3 token holder | token holder confirms no production run waiting |
| Cancel a stuck scratch run | Tasks 0, 13 | agent | run conclusion `cancelled` |
| Merge the policy-file PR, apply the queue ruleset, set or delete `MERGE_QUEUE`, cancel deferred requests | Task 15 | Josh (merge by token holder) | `mq mode` line after each step |

## Review Focus

- **A queue outcome credited to the wrong attempt** (same head removed then re-admitted, second host, no receipt): `mq wait` returns `removed`/`withdrawn` for the given attempt or `indeterminate`, never `merged` for another attempt. Pinned in Tasks 0 and 5.
- **A lane that "passes" without running its task** (docs-only group, skipped job, masked failure, renamed step, placeholder run reused in direct mode): the shape checks reject it and `mq evidence` refuses the run. Pinned in Tasks 3, 4, 11 and 12.
- **Placeholder results merging directly** (half-flipped switch, rollback, rule loss): `mq mode` holds until the full direct policy reads back; rollback removes the rule only after a fresh clean inventory. Pinned in Tasks 2, 14 and 15.
- **API trouble mistaken for an answer** (masked 404, later page, outage, unreadable evidence after a merge): `hold: indeterminate` or exit 20, never `direct`, `removed`, "no retry used" or `merged-unverified`. Pinned in Tasks 2, 4 and 5.
- **A worker interrupted between enqueue and wait:** coordinator state and the result file let one replacement session resume the same attempt with at most one enqueue mutation. Pinned in Tasks 5 and 8.

---

## Phase 0: GitHub behaviour probe

### Task 0: Probe queue identity and edge behaviour

**Files:**
- Create (branch `claude/mq-probe-results`, own docs PR): `docs/superpowers/specs/2026-12-10-merge-queue-probe.md` and `docs/superpowers/specs/merge-queue-probe/` (redacted JSON traces, one file per question)
- Scratch: `GridCastIO/merge-queue-probe`, deleted at the end

- [ ] **Step 1: Write the run matrix** (question, PRs, expected runs, job-minutes) and the cost estimate; get Josh's yes (Owner actions).
- [ ] **Step 2: Create the repository** with: `ci.yml` (`pull_request` + `merge_group`, jobs `a` and `b`, each reading `ctl.json` from the checkout: `{"pr":{"a":0,"b":0},"group":{"a":0,"b":0},"sleep":{"a":60,"b":60}}` so exit codes and sleeps are independent per event and lane), placeholder steps using the Global Constraints predicate against a repository variable, `dup.yml` (job `b`, disabled until Q7), and a ruleset with the Global Constraints queue rule requiring `a` and `b` from source `15368`.
- [ ] **Step 3: For each question, capture the precondition first** (save the observation proving the intended state exists, such as a green PR run before a group failure, a single pending lane, or green placeholders before a rule change), then act, then save GraphQL `PullRequest { headRefOid isDraft baseRefName autoMergeRequest { enabledAt } mergeQueueEntry { id headCommit { oid } baseCommit { oid } enqueuedAt state position } timelineItems(first: 100, itemTypes: [ADDED_TO_MERGE_QUEUE_EVENT, REMOVED_FROM_MERGE_QUEUE_EVENT, MERGED_EVENT, HEAD_REF_FORCE_PUSHED_EVENT, PULL_REQUEST_COMMIT, READY_FOR_REVIEW_EVENT, CONVERT_TO_DRAFT_EVENT, BASE_REF_CHANGED_EVENT, CLOSED_EVENT]) }` (all fields the schema offers, paginated), the mutation responses, and run and attempt-jobs JSON.
  - Q1 entry-ID stability across a rebuild after a jump ahead and after a failure ahead.
  - Q2 `MergeQueueEntry.headCommit` versus `PullRequest.headRefOid` while waiting and building.
  - Q3 event fields and `reason` values for: user dequeue, failed group check, status-check timeout (timeout set to 1 minute for this case only), push to a queued PR, conflict, and a ruleset change; with enqueue, build-start and removal timestamps.
  - Q4 `jump: true` on an already-waiting entry: position, entry ID, fate of queued and running runs.
  - Q5 after dequeue, close, convert-to-draft and head push during a running group: is the group run cancelled, and is the `gh-readonly-queue/…` ref deleted?
  - Q6 a required check removed from the ruleset while a group builds with one lane pending: lands, rebuilds or removed?
  - Q7 `dup.yml` enabled: does its green `b` satisfy the rule while `ci.yml`'s `b` is pending, and while it is failing?
  - Q8 for each credential class (Josh's `gh` login as used by Claude, Codex and Grok sessions; `GITHUB_TOKEN` with `contents: read` in `pull_request` and in `merge_group`): which of these are readable — contents and git trees at a pinned SHA, effective branch rules with `ruleset_id`, ruleset details with `includes_parents=true` and `bypass_actors`, repository settings (`allow_forking`, `allow_auto_merge`), repository variables (paginated), organization variables (paginated)?
  - Q9 queue rule removed with one entry building and one waiting: entries, runs and `main`.
  - Q10 queue rule removed after a ready PR's placeholders went green: is it directly mergeable (strict on, up to date)? And after the variable changes, does re-readying start a full run?
  - Q11 a "Merge when ready" request with repository auto-merge off: is it visible as `autoMergeRequest`, how does Josh cancel it, and does the cancellation read back?
  - Q12 same-head attempts: admit A, remove it, admit B on the identical head, let B merge; then, from a second host with no local state after both entries are gone, record everything still observable about A and B.
  - Q13 lost response: issue an enqueue while a second actor (same account, native button) also admits the PR; record what distinguishes the two.
  - Q14 ready-cycle binding: ready, convert to draft, retarget and re-ready; record which run and attempt each placeholder success belongs to.
- [ ] **Step 4: Write "Decisions for `mq`"** in the results file: the attribution rule (fields that tie an add, a removal, a run and a merge to one entry, from Q1, Q2, Q12, Q13); the reason table (reason → outcome `removed`/`withdrawn`, retry effect, actor) covering conflict, group-base failure, infrastructure failure, administrative withdrawal, policy change and unknown (Q3); obsolescence evidence for cancelling a run (Q4, Q5); the ready-cycle rule (Q14); the credential matrix (Q8); and each behaviour that differs from the spec. A difference that changes the spec goes to Josh before Task 2.
- [ ] **Step 5: Delete the repository** after Josh's scope refresh; confirm 404; ask Josh to revoke the scope.
- [ ] **Step 6: Commit** the results, open the docs PR, run its review loop, merge it before PR 1 starts.

---

## PR 1 (skills): the `mq` helper

Branch `claude/mq-helper`. Consumes the merged Phase 0 results.

**Exit-code contract (P24)** — every caller relies on this table:

| Command | Exits |
| --- | --- |
| `mq mode` | 0 `queue` / `direct` / `direct variant`; 3 `hold: <reason> <detail>`; 2 usage |
| `mq shape` | 0 conforms; 15 deviations (one line each); 2 usage or unsupported parser |
| `mq evidence` | 0 verified; 15 complete mismatch; 20 pending or unreadable; 2 usage |
| `mq enqueue` | 0 admitted; 12 head changed; 14 base moved; 15 refused; 20 indeterminate; 2 usage |
| `mq wait` | 0 merged; 10 removed; 16 withdrawn; 11 closed; 12 superseded; 13 merged-unverified; 20 indeterminate; 2 usage |
| `mq status` | 0 report printed; 20 unreadable; 2 usage |

### Task 1: Skeleton, transport and the sequenced fake `gh`

**Files:**
- Create: `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`, `_shared/scripts/testdata/mq/fake-gh`, `_shared/scripts/testdata/mq/<scenario>/` (one directory per scenario)

**Interfaces:**
- Produces: `gh_call <out-var> <args…>` returning a typed status in `MQ_ERR` (`ok`, `not_found`, `forbidden`, `server`, `transport`) without exiting; each subcommand maps it (P24). `gh_paginate` that fails as `transport` if any page fails (P21).
- Produces: fake `gh` driven by `testdata/mq/<scenario>/calls`, an ordered list of `<argv-glob> <response-file|status>` lines; repeated reads consume the next matching line; an unexpected call or an unconsumed required line fails the test; every call is appended to `$MQ_TEST_CALLS`. `MQ_TEST_NOW` and `MQ_SLEEP=fake` make `sleep` advance a fake clock (P19).
- Produces: `run_scenario <name> <exit> <stdout-regex> -- <mq args>` and `assert_calls <name> <regex> <count>`.

- [ ] **Step 1: Write failing tests** `usage_unknown_subcommand` (2), `requires_core_tools` (no `jq` on PATH → 2, stderr names it), `yq_not_required_for_plain_repo`, `repo_defaults_to_checkout`, `fake_gh_rejects_unexpected_call`, `fake_gh_rejects_unconsumed_line`, `fake_clock_advances_without_waiting`.
- [ ] **Step 2: Run** `bash _shared/scripts/test-mq.sh`; expected FAIL.
- [ ] **Step 3: Implement** parsing, `require_tools gh jq git`, `resolve_repo`, `gh_call`, `gh_paginate`, and the fake.
- [ ] **Step 4: Run**; expected PASS on macOS bash 3.2 and Linux.
- [ ] **Step 5: Commit** `feat(mq): skeleton, typed transport and sequenced fake gh`.

### Task 2: Policy contract and `mq mode`

**Files:** Modify `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`; Create `_shared/scripts/testdata/mq/policy.example.json`.

**Interfaces:**
- Policy file `.github/merge-queue.json`, version 1 (P9):

```json
{
  "version": 1,
  "required_checks": ["ci-required", "ci-native-linux-arm64", "ci-native-macos-arm64", "ci-native-windows", "ci-desktop-web", "ci-desktop-macos", "ci-desktop-windows"],
  "task_map": {"ci-required": "task ci"},
  "check_integration_id": 15368,
  "placeholder_label": "gridcast-garm-linux-container",
  "merge_queue": {"merge_method": "SQUASH", "grouping_strategy": "ALLGREEN", "max_entries_to_build": 1, "min_entries_to_merge": 1, "max_entries_to_merge": 1, "min_entries_to_merge_wait_minutes": 0, "check_response_timeout_minutes": 180},
  "queue_mode": {"strict_required_status_checks_policy": false},
  "direct_mode": {"strict_required_status_checks_policy": true},
  "pull_request": {"allowed_merge_methods": ["squash"]},
  "protections": ["deletion", "non_fast_forward", "pull_request"],
  "bypass_actors": [],
  "repository": {"allow_auto_merge": false, "allow_forking": false}
}
```

- Produces: `mq mode [--repo R] [--base B]` (exits per the contract). Reads only what it needs (P15, P25): branch rules and a git-tree listing of `.github/` at the pinned target SHA first; plain `direct` only when the tree read succeeds, the file is absent, no `merge_queue` rule exists and no `MERGE_QUEUE` variable exists. Missing policy with a queue rule or a `MERGE_QUEUE` variable is `hold: policy` (P6). A variant repository reads the rest: the policy at the pinned SHA, effective rules with their `ruleset_id`, details (`includes_parents=true`) and `bypass_actors` of contributing active rulesets only, repository settings, paginated repository and organization variables, and `mq shape` of `ci.yml` at the pinned SHA (P3). Variant results: `queue`; `direct variant` (no rule, no variable, full direct policy reads back: strict on, seven checks from `15368`, no bypass, P3/F3); `hold: transition|unsafe|policy|value|indeterminate`.
- [ ] **Step 1: Write failing tests:** `mode_plain_direct_minimal_reads` (asserts no variable or ruleset-detail calls), `mode_plain_masked_404_holds` (tree read forbidden → indeterminate), `mode_tree_truncated_holds`, `mode_queue_ok`, `mode_transition`, `mode_unsafe`, `mode_direct_variant_ok`, `mode_direct_variant_strict_off_policy`, `mode_direct_variant_four_checks_policy`, `mode_direct_variant_bypass_policy`, `mode_queue_four_checks_policy`, `mode_wrong_integration_policy`, `mode_queue_params_policy`, `mode_queue_strict_on_policy`, `mode_forking_policy`, `mode_auto_merge_policy`, `mode_squash_only_policy`, `mode_inherited_bypass_policy` (contributing org ruleset with a bypass), `mode_unrelated_bypass_ignored`, `mode_inherited_rule_later_page`, `mode_variable_later_page`, `mode_org_variable_later_page_value`, `mode_value_uppercase`, `mode_rule_without_policy_policy`, `mode_variable_without_policy_policy`, `mode_shape_drift_policy` (guard changed, lane removed, task substituted, validator step removed: each → policy), `mode_yq_missing_variant_indeterminate`, `mode_settings_field_missing_indeterminate`, `mode_rules_500_indeterminate`, `mode_non_default_target_direct`.
- [ ] **Step 2: Run**; expected FAIL. **Step 3: Implement** `mode_resolve`. **Step 4: Run**; expected PASS.
- [ ] **Step 5: Commit** `feat(mq): policy contract and mode discovery`.

### Task 3: `mq shape`

**Files:** Modify `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`; Create `_shared/scripts/testdata/mq/shape/canonical.yml` (the canonical fixture below, with GridCast's seven jobs) and one mutation file per rejection.

**Interfaces:**
- Produces: `mq shape <workflow-file> --policy <policy-file> [--others <dir>]`. Requires `yq` (mikefarah v4); a capability probe on a fixture with an `on:` key returns 2 "unsupported parser" if it mis-parses (P25). Used by `mq mode`, by the CI-standard audit (Task 10) and in qualification.
- Canonical job shape (P7), steps in this order, each with exactly this guard:
  1. `name: Placeholder` — `if: ${{ <predicate> }}`; `env: {GH_TOKEN: ${{ github.token }}}`; `run:` the exact body of the CI standard's placeholder asset (Task 10).
  2. `actions/checkout` — `if: ${{ !(<predicate>) }}`; only `fetch-depth: 0`.
  3. Setup steps as today (setup-go, setup-task or the Windows setup scripts) — each `if: ${{ !(<predicate>) }}`.
  4. `name: Report tool versions` — `if: ${{ !(<predicate>) }}`, `shell: bash`, today's body.
  5. `ci-required` only: `name: Workflow contract` — `if: ${{ github.event_name == 'merge_group' }}`, `run: ./scripts/ci-workflow-contract_test.sh` (P2); then `name: Queue policy` — `if: ${{ github.event_name == 'merge_group' }}`, `run: ./scripts/ci-queue-policy.sh group`, `env: {GH_TOKEN: ${{ github.token }}, MQ_BASE_SHA: ${{ github.event.merge_group.base_sha }}, MQ_BASE_REF: ${{ github.event.merge_group.base_ref }}}` (P8).
  6. `name: Task` — `if: ${{ !(<predicate>) }}`, `run:` the mapped task, no `shell`.
  - Job: `if: ${{ github.event_name == 'merge_group' || (!github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository) }}`; `runs-on: ${{ (<predicate>) && '<placeholder_label>' || '<lane label>' }}`; `env.CI_BASE_SHA: ${{ github.event.merge_group.base_sha }}` (empty on PR events; reaches every step, P8); no `continue-on-error`, `defaults`, `working-directory`, `container`, `services`, `strategy`, `needs`, array `runs-on`, job `name` other than the job ID, or second checkout.
  - Workflow: triggers exactly `pull_request` (types `opened, synchronize, reopened, ready_for_review`) and `merge_group`; concurrency `ci-${{ github.event.pull_request.number || github.ref }}`, cancel-in-progress; permissions exactly `contents: read`; no `defaults`.
  - With `--others`: every other `.yml`/`.yaml` file has no `merge_group` trigger and no job ID or `name` equal to a required check (P9/F9).
- [ ] **Step 1: Write failing tests:** `shape_canonical_ok`, and one rejection each for: job guard altered, PR-only guard, runner expression altered, placeholder not first, placeholder guard altered, standard step guard altered, group step guard altered, `Workflow contract` step missing, `Queue policy` env missing, task step renamed, task substituted, `ci-required` mapped away from `task ci`, `continue-on-error` (step, job), `defaults.run.shell` (workflow, job), `working-directory`, checkout `ref`/`repository`/`path`, second checkout, `container`, `services`, matrix, `needs`, array `runs-on`, job `name` differing from ID, concurrency key, extra trigger, `CI_BASE_SHA` missing, other workflow with `merge_group`, other workflow job ID `ci-required`, other workflow job `name: ci-native-windows`, `yq_misparses_on_key` (2).
- [ ] **Step 2: Run**; FAIL. **Step 3: Implement.** **Step 4: Run**; PASS.
- [ ] **Step 5: Commit** `feat(mq): workflow shape check`.

### Task 4: `mq evidence`

**Files:** Modify `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`; add scenarios from captured Phase 0 payloads.

**Interfaces:**
- Produces: `mq evidence <run-id> [--repo R] --expect-sha SHA --expect-event pull_request|merge_group`. Reads the run record (workflow path, event, `head_sha`, `run_attempt`), the jobs of that attempt (`/actions/runs/{id}/attempts/{n}/jobs`), the workflow file at `head_sha` and the policy (for `merge_group`: at `merge_group.base_sha` from the run's event; for `pull_request`: at the PR base SHA recorded with the run) (P4). The YAML must pass `mq shape`; then for each required check exactly one job, `success`, with exactly one step named `Task` concluded `success`, a step named `Placeholder` concluded `skipped`, and for `ci-required` in `merge_group` steps `Workflow contract` and `Queue policy` concluded `success`. A failed or partial read is 20; a complete mismatch is 15 (P13).
- [ ] **Step 1: Write failing tests:** `evidence_group_ok`, `evidence_direct_ok`, `evidence_placeholder_only_15` (F1), `evidence_skipped_job_15`, `evidence_task_missing_15`, `evidence_duplicate_task_15`, `evidence_substituted_command_same_name_15` (YAML at `head_sha` fails shape), `evidence_wrong_workflow_15`, `evidence_wrong_event_15`, `evidence_wrong_sha_15`, `evidence_rerun_uses_credited_attempt`, `evidence_historical_policy_unchanged_by_later_edit`, `evidence_jobs_read_fails_20`, `evidence_jobs_not_yet_published_20`.
- [ ] **Step 2: Run**; FAIL. **Step 3: Implement.** **Step 4: Run**; PASS.
- [ ] **Step 5: Commit** `feat(mq): attempt-bound run evidence`.

### Task 5: `mq enqueue`, `mq wait`, `mq status`

**Files:** Modify `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`; add scenarios (many from Phase 0 traces).

**Interfaces:**
- Consumes: Phase 0 "Decisions for `mq`" (attribution rule, reason table, obsolescence evidence, ready-cycle rule).
- Handle (P20): `mq1.` followed by unpadded base64url of compact JSON `{"v":1,"repo":"o/r","base":"main","pr":N,"head":"<sha>","entry":"<id>","enqueued_at":"<iso>","op":"<uuid>"}`.
- State (P20): `${XDG_STATE_HOME:-$HOME/.local/state}/mq/v1/<sha256(repo)>/<pr>/<head>/` holding `intent-<op>.json`, `receipt-<sha256(handle)>.json`; names never contain `/` from inputs.
- Result file (`--result FILE`, P16): JSON `{"v":1,"command","exit","outcome","handle","position","detail","host","at"}`, written by temp file and `mv` before exit.
- Status and receipt fields (P20): handle, PR, certified head, assessed base, entry, position, group base, group SHA, run ID, run attempt, run URL, lane conclusions, landed SHA, outcome; each field `null` with `"unavailable": [...]` when not observable. Ancestry is checked with `gh api repos/{r}/compare/{landed}...{base-ref}` (status `ahead` or `identical`), not the local checkout.
- `mq enqueue <pr> --head SHA --assessed-base SHA [--repo R] [--jump] [--retry-of HANDLE --infra-retry TEXT] [--readmit] --result FILE`:
  1. Write the intent (op ID, host, PR, head, assessed base, time).
  2. Wait (fake-clock aware) for the post-ready run of the current ready cycle on `--head` for the current target, per the Phase 0 ready-cycle rule, with all seven `Placeholder` steps `success` (P12). Failed or cancelled → 15; a run still pending after 180 minutes → 20 with the run URL.
  3. Re-read the PR, `mq mode` and the target tip: head changed → 12; mode not `queue` → 15; tip ≠ `--assessed-base` → 14 printing `base-moved <sha>` (zero mutations, P12/F13).
  4. Check the retry rule from fully paginated history since the head became current, in timeline order (P21): first admission; `--readmit` after a `withdrawn` removal only; `--retry-of` + `--infra-retry` after exactly one failure-class removal with nothing admitted since; refuse a withdrawn retry and any second failure (15); any unattributable removal → 20.
  5. Call `enqueuePullRequest(expectedHeadOid: --head, jump)`. On a lost response, attribute only under the Phase 0 rule, else 20 leaving the intent; never a second call.
  6. With `--jump`, cancel only runs from the pre-jump snapshot that meet the Phase 0 obsolescence evidence.
  7. Write the result (handle, position) and exit 0.
- `mq wait <handle> [--result FILE]`: polls every 120 s; never blocks in `gh run watch`. Within the same live entry, a replacement group run makes the earlier run obsolete: cancel that exact run ID once the obsolescence evidence holds, logging cleanup failure separately (P22). Outcomes per the contract; `removed` vs `withdrawn` from the reason table; `merged` only when the merge is attributed to this entry and `mq evidence <run> --expect-sha <merge-commit> --expect-event merge_group` is 0; evidence 20 keeps polling until the outage cutoff (exit 20, resumable); evidence 15 or unattributable merge → 13 (P13). On `removed`, `withdrawn`, `closed`, `superseded`, cancel surviving runs only where Phase 0 shows GitHub leaves them running.
- `mq status [--repo R] [--attempt HANDLE]`: queue table plus active `merge_group` runs not matched to a live entry by run and entry (not ref state, P2); with `--attempt`, the status fields above from GitHub plus any local receipt.
- [ ] **Step 1: Write failing tests:** `enqueue_waits_post_ready`, `enqueue_old_green_from_previous_cycle_ignored`, `enqueue_convert_to_draft_during_wait_15`, `enqueue_retarget_during_wait_15`, `enqueue_mode_change_during_wait_15`, `enqueue_head_push_during_wait_12`, `enqueue_base_move_after_green_14_zero_mutations`, `enqueue_placeholder_failed_15`, `enqueue_placeholder_cancelled_15`, `enqueue_pending_180_min_20`, `enqueue_cross_repo_15`, `enqueue_expected_head_oid_sent`, `enqueue_lost_response_attributable_0`, `enqueue_lost_response_competing_20_one_mutation`, `retry_after_failure_ok`, `retry_second_failure_15_empty_state`, `retry_withdrawn_retry_15`, `retry_readmit_after_withdrawal`, `retry_unknown_reason_20`, `retry_history_later_page`, `retry_history_page_fails_20`, `retry_backdated_commit_uses_timeline_order`, `jump_cancels_only_proven_obsolete`, `wait_merged_verified`, `wait_A_removed_B_merged_same_head` (A → 10 or 16, B → 0), `wait_receipt_free_second_host`, `wait_merged_evidence_outage_then_recovers` (20, then 0 on resume), `wait_merged_placeholder_only_13`, `wait_merged_wrong_sha_13`, `wait_withdrawn_16`, `wait_closed_11_cancels_surviving`, `wait_head_pushed_12`, `wait_mode_change_keeps_following`, `wait_live_rebuild_cancels_old_run`, `wait_cancel_failure_keeps_outcome`, `wait_backoff_caps_600`, `wait_outage_30_min_20`, `wait_result_file_written`, `wait_resolved_returns_recorded`, `handle_roundtrip_opaque_ids`, `status_empty_state_live_removed_merged_ambiguous`, `status_ancestry_from_unrelated_dir`.
- [ ] **Step 2: Run**; FAIL. **Step 3: Implement.** **Step 4: Run**; PASS on both platforms; `bash -n` and `shellcheck` clean on `mq` and `test-mq.sh`.
- [ ] **Step 5: Commit** `feat(mq): enqueue, wait and status with portable attempt handles`.

### Task 6: Install path and README

**Files:** Modify `scripts/test-install-skills.sh`, `README.md`.

- [ ] **Step 1: Write the failing check** (P28): the installer test copies the tracked `_shared/scripts/mq` with its git mode into the temporary source tree, asserts `git ls-tree HEAD -- _shared/scripts/mq` shows `100755`, and invokes `mq --help` through `~/.agents/skills/_shared/scripts/mq` and `~/.claude/skills/_shared/scripts/mq`; with the executable bit removed the test fails.
- [ ] **Step 2: Run** `bash scripts/test-install-skills.sh`; FAIL; make it pass; run again; PASS.
- [ ] **Step 3: Update README:** layout line for `_shared/scripts/`; shared helpers are called as `<skill-base-dir>/../_shared/scripts/<name>`; `bash _shared/scripts/test-mq.sh` under "Tests" (manual, macOS bash 3.2 and Linux).
- [ ] **Step 4: Commit** `docs: shared mq helper install and tests`.

PR 1 ends here: review loop, certify, merge in direct mode.

---

## PR 2 (skills): CI-standard merge-queue variant

Branch `claude/ci-standard-queue-variant`. Depends on PR 1 (the audit calls `mq shape` and `mq mode`).

### Task 7: Variant assets, audit and procedures

**Files:**
- Create: `standardize-github-ci/assets/ci.merge-queue.yml` (canonical shape, Task 3), `assets/ruleset.merge-queue.json`, `assets/ruleset.direct-variant.json` (seven checks, strict on, no bypass), `assets/merge-queue.json` (policy template), `assets/ci-queue-policy.sh` (modes `placeholder` and `group`), `assets/ci-queue-placeholder.sh` (the exact placeholder body, kept as a file so tests execute it)
- Modify: `standardize-github-ci/scripts/audit-ci.sh`, `scripts/test-skill.sh` (including the wording assertion at line 908 and any review-loop wording assertions, P26)
- Modify: `SKILL.md` (lines 8, 12, 55, 62), `references/ci-policy.md` (Merge-queue variant section; lines 78, 84, 92; forbids-exception), `references/migration.md`, `agents/openai.yaml`

**Interfaces:**
- `audit-ci.sh [repository-path]` keeps `CI_AUDIT_RULESET_JSON` and `CI_AUDIT_RULESET=live` (P26). It detects the variant by `.github/merge-queue.json`; for the variant it runs `mq shape ci.yml --policy … --others .github/workflows`, and with `CI_AUDIT_RULESET=live` runs `mq mode --repo <owner/name of the audited path> --base <its default branch>`; strictness is checked per mode (on for direct, off for queue). Missing `mq` or `yq` on the variant path is a usage error (2) naming the tool.
- `ci-queue-policy.sh group`: requires `GH_TOKEN`, `MQ_BASE_SHA` (40-hex, must exist), `MQ_BASE_REF` (`refs/heads/` stripped, URL-encoded); reads the policy with `git show "$MQ_BASE_SHA":.github/merge-queue.json`, live rules for the base, and fails with one line per mismatch; any missing input or unreadable source fails (P8). `ci-queue-policy.sh placeholder` does the same against the PR base via the contents API and also fails without a `merge_queue` rule.
- `references/migration.md` becomes the authoritative owner procedure (P23): forward switch, rollback (inventory fields and order from Task 15), unexpected rule loss (hold, restore rule, inspect `main` from the last known-good SHA, reconcile both previously green heads and newly run placeholders), and the policy-change sequence (hold and drain; land the policy change as the sole queue entry under the old base policy and old rules, staging any change the old required contexts cannot pass through the direct-mode switch; apply the matching live ruleset; release after `mq mode` reads back `queue`). The launcher's default prompt audits whichever shape applies and never switches mode without the owner.
- [ ] **Step 1: Write failing fixtures** in `test-skill.sh`: variant asset passes `mq shape`; each Task 3 rejection through the audit; `ci-queue-policy.sh` matrix with a fake `gh` and distinct base and candidate policies — match passes; four checks, wrong integration, wrong queue params, missing rule, missing token, empty or unknown base SHA, missing base policy, unreadable rules each fail; the rules endpoint path is asserted for `MQ_BASE_REF=refs/heads/main`; the placeholder asset executed with a fake `gh` (P8); audit of checkout B from checkout A, live and fixture modes, for strict-on direct, strict-off queue, policy disagreement and missing `mq`; direct fixtures unchanged; classifier with non-`main` default, with and without symbolic remote HEAD, and with `CI_BASE_SHA`.
- [ ] **Step 2: Run** `bash standardize-github-ci/scripts/test-skill.sh`; FAIL.
- [ ] **Step 3: Implement** assets, audit and text.
- [ ] **Step 4: Run**; PASS. Walk the installed skill's default launcher on a direct fixture repository and on a queue fixture repository: each audit selects its shape; re-standardizing the queue fixture keeps the group gates.
- [ ] **Step 5: Commit** `feat(ci-standard): merge-queue variant, policy assets and owner procedures`.

PR 2 ends here.

---

## PR 3 (skills): review loop and skill text

Branch `claude/mq-review-loop`. Depends on PR 1. Use `writing-for-agents` for every edit.

### Task 8: Two-path review loop and its callers

**Files:**
- Modify: `_shared/REVIEW-LOOP.md` (Structure; For each PR steps 4–8; Exact-head certification and hosted CI; When the default branch advances)
- Modify: `planit/SKILL.md` (steps 3–6), `implement-architecture-slice/SKILL.md` (Step 3 line 78, Step 4 lines 92–106, Step 5), `loop-review-merge/SKILL.md` (steps 3–4, completion), `architecture-handoff/SKILL.md` (line 34), `orchestrate-architecture-program/SKILL.md` (lines 26, 48, 54, 76), `WORKERS.md` (lines 25, 37, 46), `FOLLOW-UPS.md` (line 41)
- Modify: any `test-skill.sh` or other assertion that pins the edited wording, in the same commit (P26)

**Interfaces:**
- Produces anchors `#merge-path`, `#queue-mode`, `#direct-mode`, `#closure-receipt` in `REVIEW-LOOP.md`.
- Caller contract (P24), stated once in `#queue-mode` and linked everywhere:
  - `mq mode`: `queue` → queue path; `direct` → today's direct path; `direct variant` → direct path plus `mq evidence <post-ready-run> --expect-sha <head> --expect-event pull_request` (F1); `hold` → stop and report the line; plain direct mode never needs `yq` (P25).
  - Before launching `mq enqueue`, record in coordinator state (or the thread for a standalone session) the owner, PR, head, host and result-file path (P11). Launch it as the single background command `mq enqueue … --result <file> > /dev/null 2>&1; rc=$?; echo "mq enqueue finished, exit $rc"; exit $rc`. On wake read the result file: 0 → record the handle and start the one `mq wait` watcher the same way; 12 → back to head assessment and certification; 14 → back to base assessment (re-run the pinned conflict check, decide review, then enqueue with the new `--assessed-base`); 15 → report the refused precondition; 20 → reconcile: re-run `mq enqueue` with the same arguments only if the intent shows no mutation was sent, otherwise read `mq status` and wait for an attributable handle or report.
  - `mq wait` outcomes: 0 → closure receipt; 10 → diagnose (product failure returns to draft and review; one infrastructure retry; conflict or group-base failure → certification-phase base update); 16 → wait for Josh; 11 → attempt ends, no merge closure; 12 → back to certification for the new head; 13 → stop, child issues and frontiers untouched, report; 20 → restart one watcher after reading `mq status --attempt`.
  - Direct-mode merge turns: in GridCast direct operation (and existing coordinator-managed arrangements) merges stay one at a time under the turn owner Josh names; a standalone repository without a coordinator needs no turn (P25).
  - Closure receipt: queue mode `merged` with handle, landed SHA and run URL; direct mode today's evidence. Journal, deferred-finding revalidation, child closure, frontier advancement and tracker updates require it.
- Skill edits: `planit` steps 3–6 and `loop-review-merge` steps 3–4 point to `#merge-path`; `implement-architecture-slice` Step 3 uses `Refs #<child>` in queue mode and closes the child after a closure receipt (F12/P17), Step 4 re-checks the frontier prediction immediately before enqueue and separates certified head from landed SHA, Step 5 cites the receipt; `architecture-handoff` line 34 names "the review loop's merge path for the repository's mode"; orchestrator: workers ready, enqueue and wait themselves in queue mode; the coordinator sequences dependent and frontier-coupled slices, records each worker's enqueue owner, result locator and handle as soon as known, never starts a second waiter, reads `mq status --attempt` before redispatch, keeps serializing journal, tracker and shared-status writes, and keeps the serialized turn in direct mode.
- [ ] **Step 1: Write the execution traces** as a checklist in the PR description: (a) queue-mode slice from Step 3 to Step 5 with distinct feature and landed SHAs; (b) the same slice interrupted after `mq enqueue` was sent, resumed by another worker on another host; (c) standalone `planit` PR in a personal repository (plain direct, no turn, no `yq`); (d) GridCast fallback merge in `direct variant` with a named turn owner; (e) a slice ending in `mq wait` 13; (f) two workers completing at once, with serialized tracker writes. For each, every instruction followed must be reachable by a positive link from the entry skill.
- [ ] **Step 2: Edit** the files to the content above.
- [ ] **Step 3: Walk each trace** against the edited text and record the path taken; run `bash standardize-github-ci/scripts/test-skill.sh` and `git diff --check`.
- [ ] **Step 4: Commit** `docs(review-loop): queue and direct merge paths with one caller contract`.

PR 3 ends here.

---

## PR 4 (dotfiles): watcher rule

Branch `claude/mq-watcher-rule` in `the-sarge/dotfiles`.

### Task 9: Mode-aware watcher rule

**Files:** Modify `agents/.agents/AGENTS.md` line 32 (the Claude and Codex paths are symlinks to it).

Required content: in queue mode the background commands are the review loop's `mq enqueue` and `mq wait` wake-up procedures (link to `#queue-mode`), with their status-preserving wrappers; PR-check inspection, the base-stability condition and the merge command apply to direct mode only; "merge only when the review loop's conditions hold" stays; auto-merge is never authorized.

- [ ] **Step 1: Edit.** **Step 2:** on each participating host confirm both harness paths resolve to the edited file. **Step 3: Commit** `agents: mode-aware CI watcher rule`.

PR 4 ends here.

---

## PR 5 (gridcast): workflow variant and validator

Branch `claude/merge-queue-variant` in `GridCastIO/gridcast`. Merges in plain direct mode under today's token protocol: it adds no policy file, so `mq mode` keeps reporting `direct` (P1). ADR 0051: no Transfer-path effect.

### Task 10: Variant workflow, validator and vendored policy scripts, in one commit

**Files:**
- Modify: `.github/workflows/ci.yml` (canonical shape, Task 3)
- Modify: `scripts/ci-workflow-contract/main.go` (`validateCI`, `requireStandardSteps`, `requireToolchainBaseline`, an all-workflow scan of `.github/workflows/*.y{a,}ml` for `merge_group` and reserved check identities; add `Defaults`, `Container`, `Services` to `job`, `Defaults` to `workflow`, `WorkingDirectory` to `step`)
- Test: `scripts/ci-workflow-contract/main_test.go` (`TestMergeQueueVariantShape`; new cases in `TestContractRejectsStructuralRegressions`)
- Create: `scripts/ci-queue-policy.sh`, `scripts/ci-queue-placeholder.sh` (vendored verbatim from PR 2's assets), `scripts/ci-queue-policy_test.sh`
- Modify: `Taskfile.yml` (`workflow-check` runs `ci-queue-policy_test.sh`)
- Modify: `docs/LOCAL-VALIDATION.md` "Hosted CI"

**Interfaces:**
- Validator constants mirror Task 3: `placeholderPredicate`, `placeholderLabel`, `placeholderRun` (inline body equal to `scripts/ci-queue-placeholder.sh`; the test compares them), `workflowContractRun = "./scripts/ci-workflow-contract_test.sh"`, `groupPolicyRun = "./scripts/ci-queue-policy.sh group"`. `requireToolchainBaseline` accepts the version step with the canonical guard and keeps its existing checks for other workflows (P7). Existing `contents: read`, shell, `continue-on-error`, strategy and `needs` checks are reused.
- The validator and workflow change in the same commit so every commit is green; the legacy shape is rejected from that commit on (P26).
- [ ] **Step 1: Write failing tests:** variant accepted; each Task 3 rejection; a fifth workflow with `merge_group`, a reserved job ID and a reserved display name each rejected; `requireToolchainBaseline` with an unguarded or wrongly guarded version step rejected; `ci-queue-policy_test.sh` cases as in Task 7; the inline placeholder body equals `ci-queue-placeholder.sh`.
- [ ] **Step 2: Run** `./scripts/ci-workflow-contract_test.sh`; FAIL.
- [ ] **Step 3: Implement** workflow, validator, scripts, Taskfile and doc.
- [ ] **Step 4: Run** `./scripts/ci-workflow-contract_test.sh`, `bash scripts/ci-queue-policy_test.sh`, `task workflow-check`, `env -u MERGE_QUEUE task ci`; PASS. Cross-check: `mq shape .github/workflows/ci.yml --policy <skills>/standardize-github-ci/assets/merge-queue.json --others .github/workflows` with GridCast values exits 0.
- [ ] **Step 5: Commit** `ci: merge-queue workflow variant with validator and policy checks`.

PR 5 ends here. Its post-ready run must pass `mq evidence <run> --expect-sha <head> --expect-event pull_request` with the variable unset: seven real `Task` steps.

---

## Phase 6: GARM qualification

### Task 11: Build the owner wizard

**Files:** Create `~/bench-merge-queue/switch-wizard.sh` with the `wizard` skill, pinning the reviewed `references/migration.md` revision it implements (P23); its inventories are written to `~/bench-merge-queue/inventory-<timestamp>.json` (PR, head, base, owner, draft state, placeholder results, armed requests).

- [ ] **Step 1: Generate** forward, rollback, rule-loss and policy-change flows, each step followed by its `mq mode`/`mq status` readback; resumable from the last completed step; rollback re-reads armed requests, entries, active group runs (matched by run and entry), placeholder-capable PR runs and ready heads immediately before rule removal, and stops with the rule and hold in place on any incomplete read (P5/F11).
- [ ] **Step 2: Dry-run** against recorded Phase 0 payloads.

### Task 12: Qualify on a scratch copy of GridCast's gates

**Files:** Create (branch `claude/mq-qualification-results`, own docs PR) `docs/superpowers/specs/2026-12-10-merge-queue-qualification.md` plus redacted traces.

- [ ] **Step 1: Owner actions** for the scratch repository, pools and xlarge use (table above); estimate job-minutes from the matrix.
- [ ] **Step 2: Build the scratch tree** from GridCast's merged `main` (PR 5): the real `ci.yml`, validator, classifier, Taskfile structure, policy scripts and a policy file; replace only heavyweight task bodies with inert scripts that print `git rev-parse HEAD` and exit per `ctl.json` (P15). No secrets copied.
- [ ] **Step 3: Green baseline:** one code PR through the queue; every lane's printed SHA equals the group SHA and the landed SHA; `mq wait` → 0.
- [ ] **Step 4: Negative matrix,** each with its expected failing mechanism recorded and `main` unchanged: docs-only group with a malformed lane (validator step fails, P2); skipped lane; removed task; masked failure; shell override; renamed task step; same-name check from a second workflow; four-check ruleset with both switches on, via `mq` and via native admission; policy drift mid-group; placeholder-only head at each step of both switch procedures including an interrupted step; armed "Merge when ready" on a full-check head with no live entry; retarget; fork-origin fixture in an isolated org-owned fork if Josh approves one, otherwise recorded as not run.
- [ ] **Step 5: Behaviour and capacity:** jump on new and waiting entries; withdrawal before and during a run, including a run that never finishes; live-ref orphan; `mq wait` resumed from a handle on a second host with no state; ready-to-last-placeholder latency with real lanes busy on the container pool; `gh` and `jq` on the container and xlarge images; label-to-pool mapping and runner start time.
- [ ] **Step 6: Rehearse the wizard** (Task 11) live: forward; rollback with a conflicting ready head, an empty queue with a live-ref run, an interrupted inventory read and two drafts returned to direct one at a time; rule loss with a previously green head and a newly run placeholder; a policy change interrupted between the policy landing and the ruleset write, resumed from another host. Rollback starts zero replacement full runs.
- [ ] **Step 7: Report** pass/fail per case to Josh. Every mandatory case passing is a prerequisite for Task 15. Delete the scratch repository and remove temporary pool access (Owner actions); confirm no scratch jobs remain.

---

## Phase 7: Cutover

### Task 13: Refresh participants

- [ ] **Step 1:** on each participating host: update the skills checkout, `scripts/install-skills.sh --apply`, then `--check --expect-ref <skills sha>`; pull dotfiles; confirm the watcher rule resolves.
- [ ] **Step 2:** rewrite or retire the Claude memory notes listed in the design.
- [ ] **Step 3:** inventory open slice PRs and parked drafts for `Closes`/`Fixes`/`Resolves` links to child issues; convert receipt-dependent ones to `Refs #N` (P17).
- [ ] **Step 4:** each active orchestrator, worker and one-off session confirms in its own thread that it has the queue path; the WB-G3 token holder keeps the list. All confirmations are a prerequisite for Task 15.

### Task 14: Policy-file PR (inside the hold)

**Files:** Create `.github/merge-queue.json` in GridCast (Task 2 schema, GridCast values).

- [ ] **Step 1:** after the token holder starts the admission hold, open the PR, run its loop, and have the token holder merge it in plain direct mode. `mq mode` now reports `hold: policy` (direct-variant readback fails against the old ruleset), which is expected inside the hold.

### Task 15: Switch, canary and release

- [ ] **Step 1: Josh runs the wizard's forward flow:** queue ruleset (readback `hold: transition`); armed-request check and cancellation; `MERGE_QUEUE=on` (readback `queue`).
- [ ] **Step 2: Canary:** one representative code PR through the queue path; prerequisite for release: `mq wait` 0 with seven `Task` steps on the landed SHA, and no other entry, group run or `main` commit since the hold (otherwise a cutover exception for Josh).
- [ ] **Step 3: Release:** the token holder announces the end of merge turns; trackers #2593 and #2489 retire the token protocol (and their OmniFocus mirrors are updated); parked workers proceed in their orchestrator's order.
- [ ] **Step 4: If the canary fails** for infrastructure or workflow reasons, Josh runs the wizard's rollback; the token holder resumes serialized direct merges.
- [ ] **Step 5: After release:** close the Change A plan as superseded (P15); create an OmniFocus task, due two weeks after release, for this session's owner to measure rebases, reruns and fleet overlap against the design's success criteria and report to Josh.

---

## Self-review notes

- Spec coverage: switch → 2, 11, 15; policy → 2, 7, 14; path → 5, 8; lanes really run → 3, 4, 7, 10; base changes → 5, 8; outages and priority → 5, 7, 11; workflow → 3, 10; ruleset → 7, 15; trusted origin → 2, 5, 12; switch procedures → 7, 11, 12; `mq` → 1–6; files → 6–10; rollout → 0, 11–15.
- Findings: F1 → 4, 8; F2 → 5, 11, 12; F3 → 2, 11; F4 → 3, 4; F5 → 0, 5; F6 → 10; F7 → 7, 12; F8 → 0, 7, 12; F9 → 0, 3, 10; F10 → 0, 5; F11 → 0, 11; F12 → 8, 13; F13 → 5, 8; F14 → 0, 5; F15 → 0, 2; F16 → 5, 8; F17 → 7; F18 → 8, 11; F19 → 0, 5. P1–P28 are listed with their tasks in the dispositions file and are tagged inline above.
- Deviations from the spec, for review: (1) the in-run shape check is GridCast's existing Go validator, run as a pinned `merge_group` step, with `mq shape` as the independent check `mq mode` and the audit use; (2) the policy file lands inside the cutover hold, not in PR 5, so GridCast stays plain direct until cutover.
