# Merge Queue Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Each PR below also follows `planit`'s review loop (`_shared/REVIEW-LOOP.md`) before it merges; this plan is its approved plan.

**Goal:** Replace GridCast's merge-turn token with GitHub's merge queue, driven by a shared `mq` helper that any local agent can use, with a switch Josh controls and a qualified, canary-gated cutover.

**Architecture:** A bash helper (`_shared/scripts/mq`) owns mode discovery, admission, attempt tracking and run evidence. The review loop and the skills that restate it branch on `mq mode`. GridCast's `ci.yml` gains a `merge_group` path and placeholder PR checks, enforced by gridcast's existing Go workflow validator (which already runs inside `ci-required`) and a live-policy check. Rollout is: GitHub-behaviour probe, five PRs, GARM qualification, then Josh's cutover with one canary.

**Tech Stack:** bash 3.2+ with `gh`, `jq`, `git`, `yq`; GitHub GraphQL and REST; GitHub Actions; Go (gridcast's `scripts/ci-workflow-contract`).

**Spec:** `docs/superpowers/specs/2026-12-10-merge-queue-design.md` (approved by Josh 2026-12-10, commit `b8f1e19`). Review dispositions carried in: `/Volumes/worktrees/merge-queue-design/review-dispositions.md`, round 3 table, items 1–19 (cited below as **F1**…**F19**).

## Global Constraints

- Repositories: `the-sarge/skills`, `the-sarge/dotfiles`, `GridCastIO/gridcast`. One feature branch and worktree per PR under `/Volumes/worktrees/<slug>/<repo>`; never commit to `main`.
- Required check names (exact): `ci-required`, `ci-native-linux-arm64`, `ci-native-macos-arm64`, `ci-native-windows`, `ci-desktop-web`, `ci-desktop-macos`, `ci-desktop-windows`. Task mapping: `ci-required` runs `task ci`; every other job runs `task <job-name>` (F4).
- Queue rule: squash, `ALLGREEN`, `max_entries_to_build` 1, `min_entries_to_merge` 1, `max_entries_to_merge` 1, `min_entries_to_merge_wait_minutes` 0, `check_response_timeout_minutes` 180.
- Variable: repository variable `MERGE_QUEUE`, queue mode only when exactly `on`; no organization variable of that name may exist.
- Placeholder predicate (verbatim everywhere it appears): `github.event_name == 'pull_request' && github.event.pull_request.base.ref == github.event.repository.default_branch && vars.MERGE_QUEUE == 'on'`.
- Watcher interval 120 seconds; status-check timeout 180 minutes.
- Agents never edit the ruleset, the variable, repository auto-merge or bypass actors; only Josh does, through the switch procedures.
- Repository auto-merge stays off; `gh pr merge` and `--admin` are never used in queue mode.
- Scripts run on macOS bash 3.2 and Linux; tests use fake `gh` and temporary directories, no network.
- Markdown: one physical line per paragraph; no hard wrapping. Skill text follows the `writing-for-agents` skill.
- No new approval gates; no verifier gate before the queue (Josh, 2026-12-10).

## Review Focus

- **A queue outcome credited to the wrong attempt** (same head removed then re-admitted, second host, no receipt): `mq wait` must return `removed` for the attempt it was given, or `merged-unverified`/`indeterminate`, never `merged` for another attempt. Pinned in Task 4.
- **A lane that "passes" without running its task** (skipped job, masked failure, shell override, retarget, placeholder run reused in direct mode): the validator rejects the shape and `mq evidence` refuses the run. Pinned in Tasks 3 and 9.
- **A rollback or half-flipped switch that lets placeholder results merge directly:** `mq mode` holds until the full direct policy reads back, and the placeholder fails without the rule. Pinned in Tasks 2 and 9; rehearsed in Task 13.
- **API trouble mistaken for an answer** (masked 404, later page, outage): every unreadable input is `hold: indeterminate` or exit 20, never `direct`, `removed` or "no retry used". Pinned in Tasks 2 and 4.
- **A worker interrupted between enqueue and wait:** the result file and coordinator record let another session resume the same attempt. Pinned in Tasks 4 and 7.

---

## Phase 0: GitHub behaviour probe (owner-approved, before `mq` is written)

The design leaves attempt attribution, retry history and several rollback steps to observed GitHub behaviour (F5, F7, F8, F9, F10, F11, F14, F19). This phase records it.

### Task 0: Probe queue identity and edge behaviour in a scratch repository

**Files:**
- Create: `docs/superpowers/specs/2026-12-10-merge-queue-probe.md` (results; skills repo, this branch)
- Create (scratch, deleted after): private repository `GridCastIO/merge-queue-probe`

- [ ] **Step 1: Ask Josh to approve the probe.** It creates a private repository in `GridCastIO`, uses about 30 minutes of GitHub-hosted `ubuntu-latest` (paid minutes; own runners are not reachable from a new repository), and needs `gh auth refresh -h github.com -s delete_repo` for clean-up, which he removes afterwards. Do nothing until he says yes.
- [ ] **Step 2: Create the repository** with a two-job `ci.yml` (`pull_request` + `merge_group`, jobs `a` and `b`, each `sleep 120` then `exit ${FAIL:-0}` read from a file in the PR), a ruleset with the Global Constraints queue rule requiring `a` and `b`, and a second workflow `dup.yml` that can emit a job named `b` (disabled until Q8).
- [ ] **Step 3: Answer each question and record the raw evidence** (GraphQL responses, timeline events, run JSON) in the results file under its heading. Use GraphQL for `PullRequest { headRefOid mergeQueueEntry { id headCommit { oid } baseCommit { oid } enqueuedAt state position } timelineItems(itemTypes: [ADDED_TO_MERGE_QUEUE_EVENT, REMOVED_FROM_MERGE_QUEUE_EVENT, MERGED_EVENT, HEAD_REF_FORCE_PUSHED_EVENT, PULL_REQUEST_COMMIT]) }` with every field the schema offers on each event type.
  - Q1: Is `MergeQueueEntry.id` unchanged when its group is rebuilt after a jump ahead of it, and after a failure ahead of it?
  - Q2: What do `MergeQueueEntry.headCommit` and `PullRequest.headRefOid` hold while waiting and while building?
  - Q3: Which fields do `AddedToMergeQueueEvent` and `RemovedFromMergeQueueEvent` expose, and which `reason` values appear for a user dequeue, a failed check, a status-check timeout (set the timeout to 1 minute for this case only), a push to a queued PR, and a conflict?
  - Q4: Does `enqueuePullRequest(jump: true)` on an already-waiting entry move it, keep its entry ID, and what happens to queued and running runs?
  - Q5: After a dequeue, a PR close and a head push during a running group, is the group's run cancelled by GitHub or left running?
  - Q6: If a required check is removed from the ruleset while a group is building with one check pending, does the group land, rebuild or get removed?
  - Q7: With `dup.yml` enabled, does a green `b` from it satisfy the rule while `ci.yml`'s `b` is pending, and while it is failing?
  - Q8: Can a workflow read `GET repos/{o}/{r}/rules/branches/main` with `GITHUB_TOKEN` and `contents: read`? Can Josh's token list repository and organization Actions variables (paginated)?
  - Q9: With one entry building and one waiting, what happens to entries, runs and `main` when the queue rule is removed?
  - Q10: With the queue rule removed after a ready PR's placeholder checks went green, is the PR mergeable directly (strict on, up to date)?
  - Q11: Does a deferred "Merge when ready" request set `PullRequest.autoMergeRequest` with repository auto-merge off?
- [ ] **Step 4: Write the "Decisions for `mq`" section** of the results file: the attribution rule (which fields tie an add, a removal, a run and a merge to one entry), the reason values that count as failure (`failed_checks`, timeout) versus administrative, and every rollback or check behaviour that differs from the spec. A behaviour that contradicts the spec goes to Josh before Task 2 starts.
- [ ] **Step 5: Delete the repository** after Josh refreshes the scope; confirm `gh api repos/GridCastIO/merge-queue-probe` returns 404; remind Josh to run `gh auth refresh -h github.com -r delete_repo`.
- [ ] **Step 6: Commit** `docs: record merge-queue probe results` on `claude/merge-queue-design`.

---

## PR 1 (skills): the `mq` helper

Branch `claude/mq-helper`. Worktree `/Volumes/worktrees/mq-helper/skills`.

### Task 1: Command skeleton, shared plumbing and test harness

**Files:**
- Create: `_shared/scripts/mq`
- Create: `_shared/scripts/test-mq.sh`
- Create: `_shared/scripts/testdata/mq/` (one directory per scenario: canned `gh` responses)

**Interfaces:**
- Produces: `mq <subcommand> [--repo OWNER/NAME] ...`; subcommands `mode`, `enqueue`, `wait`, `status`, `evidence`; unknown subcommand exits 2. Exit codes used across tasks: 0 ok, 2 usage, 3 hold, 10 removed, 11 closed, 12 superseded, 13 merged-unverified, 14 base-moved, 15 refused, 16 withdrawn, 20 indeterminate.
- Produces: test harness function `run_scenario <name> <expected-exit> <expected-stdout-regex> -- <mq args>`; fake `gh` at `testdata/mq/fake-gh` that answers each `gh api`/`gh api graphql` call from `testdata/mq/<scenario>/<sha1-of-args>.json` (or `.status` for an HTTP error) and appends the call to `$MQ_TEST_CALLS`.

- [ ] **Step 1: Write failing tests** `usage_unknown_subcommand` (exit 2), `requires_tools` (with `jq` removed from PATH: exit 2, stderr names `jq`), `repo_defaults_to_checkout` (records a `gh repo view --json nameWithOwner` call).
- [ ] **Step 2: Run** `bash _shared/scripts/test-mq.sh`; expected: FAIL (no `mq`).
- [ ] **Step 3: Implement** argument parsing, `require_tools gh jq git yq`, `resolve_repo`, and `gh_json <args…>` that returns the body or exits 20 with the HTTP status on stderr; no retries in this layer.
- [ ] **Step 4: Run** the tests; expected: PASS on macOS bash 3.2 and Linux bash.
- [ ] **Step 5: Commit** `feat(mq): command skeleton and fake-gh test harness`.

### Task 2: `mq mode`

**Files:**
- Modify: `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`; add scenarios.

**Interfaces:**
- Produces: `mq mode [--repo R] [--base B]` → one stdout line `queue`, `direct` or `hold: <reason> <detail>`; exit 0 for `queue`/`direct`, 3 for hold. Reasons: `transition`, `unsafe`, `policy`, `value`, `indeterminate`.
- Consumes: approved policy file `.github/merge-queue.json` (schema below; Task 12 writes gridcast's copy).

Policy file schema (pinned):

```json
{
  "version": 1,
  "required_checks": ["ci-required", "ci-native-linux-arm64", "ci-native-macos-arm64", "ci-native-windows", "ci-desktop-web", "ci-desktop-macos", "ci-desktop-windows"],
  "check_source": "github-actions",
  "merge_queue": {"merge_method": "SQUASH", "grouping_strategy": "ALLGREEN", "max_entries_to_build": 1, "min_entries_to_merge": 1, "max_entries_to_merge": 1, "min_entries_to_merge_wait_minutes": 0, "check_response_timeout_minutes": 180},
  "direct": {"strict_required_status_checks_policy": true}
}
```

- [ ] **Step 1: Write failing tests**, one scenario each:
  - `mode_plain_repo_direct`: no policy file (contents 404), branch rules without `merge_queue` → `direct`, and no variable or ruleset-detail calls were made (F15 minimum reads).
  - `mode_queue_ok`: policy present, effective rules match, bypass list empty, variable `on`, no org variable, `allow_forking` false, `allow_auto_merge` false, workflow at tip has `merge_group` → `queue`.
  - `mode_transition`: queue rule present, variable absent → `hold: transition`.
  - `mode_unsafe`: variable `on`, default branch without queue rule → `hold: unsafe`.
  - `mode_policy_four_checks`: queue rule with the old four checks → `hold: policy`.
  - `mode_policy_wrong_source`, `mode_policy_queue_params`, `mode_policy_forking`, `mode_policy_bypass_present`, `mode_policy_direct_only_workflow` (no `merge_group` trigger at tip) → `hold: policy`.
  - `mode_value_uppercase` (`ON`) and `mode_value_org_variable` → `hold: value`.
  - `mode_variable_on_later_page`: variable on page 2 of the list → found (F15).
  - `mode_masked_404_bypass`, `mode_variables_403`, `mode_rules_500` → `hold: indeterminate`.
  - `mode_direct_after_rollback_strict_off`: policy file present, no queue rule, variable absent, strict off → `hold: policy` (F3).
  - `mode_direct_after_rollback_ok`: policy present, no queue rule, variable absent, strict on, seven required checks from the Actions app, no bypass → `direct` (F3).
  - `mode_non_default_target`: `--base release/x` with variable `on` and no rule on that branch → `direct`.
- [ ] **Step 2: Run** the tests; expected: FAIL.
- [ ] **Step 3: Implement** `mode_resolve(repo, base)`: read the policy file at the target tip (404 → non-variant: rules-only path); for variant repos read effective branch rules, rulesets with `includes_parents=true` and each ruleset's detail (missing `bypass_actors` field → indeterminate), repository settings, repository variables (paginated list; 404 of a single variable is never used as evidence) and organization variables, and the workflow at the tip via `yq '.on | has("merge_group")'`.
- [ ] **Step 4: Run** the tests; expected: PASS.
- [ ] **Step 5: Commit** `feat(mq): mode discovery against the approved policy`.

### Task 3: `mq evidence`

**Files:** Modify `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`; add scenarios.

**Interfaces:**
- Produces: `mq evidence <run-id> [--repo R] [--expect-sha SHA] [--expect-event pull_request|merge_group]` → exit 0 only when the run is `.github/workflows/ci.yml`, event and `head_sha` match the expectations, and for each policy check the job concluded `success` and its task step (`run` equal to the mapped task, F4) concluded `success` while any placeholder step was `skipped`; otherwise exit 15 with one line per failing job. Used by `mq wait` (Task 4) and by the direct path for variant repositories (Task 6, F1).

- [ ] **Step 1: Write failing tests** `evidence_full_run_ok`, `evidence_placeholder_run_refused` (all jobs green, task steps skipped, F1), `evidence_skipped_job_refused`, `evidence_task_step_missing_refused`, `evidence_wrong_workflow_refused`, `evidence_wrong_sha_refused`, `evidence_ci_required_maps_to_task_ci`.
- [ ] **Step 2: Run**; expected FAIL. **Step 3: Implement** from `gh api repos/{r}/actions/runs/{id}` and `gh run view {id} --json jobs`. **Step 4: Run**; expected PASS.
- [ ] **Step 5: Commit** `feat(mq): run evidence for queue and direct runs`.

### Task 4: `mq enqueue`, `mq wait` and `mq status`

**Files:** Modify `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`; add scenarios.

**Interfaces:**
- Consumes: Task 0 "Decisions for `mq`" (attribution rule and reason classes); `mode_resolve`; `mq evidence`.
- Produces:
  - Handle string `mq1:<owner>/<repo>:<base>:<pr>:<head-sha>:<entry-id>:<enqueued-at>` (F5).
  - `mq enqueue <pr> --head SHA --assessed-base SHA [--repo R] [--jump] [--retry-of HANDLE --infra-retry TEXT] [--readmit] [--result FILE]`. Exits: 0 (stdout and result file: handle, position), 12 (head changed while waiting for the post-ready run), 14 (main moved from `--assessed-base`; stdout `base-moved <new-sha>`, no mutation, F13), 15 (precondition refused; reason line), 20 (indeterminate; no second mutation).
  - `mq wait <handle> [--result FILE]`. Exits 0 merged, 10 removed (failure class), 16 withdrawn (administrative class), 11 closed, 12 superseded, 13 merged-unverified, 20 indeterminate.
  - `mq status [--repo R] [--attempt HANDLE]`: queue table plus active `merge_group` runs not tied to a live entry, identified by run and entry, not by ref state (F2); with `--attempt`, that attempt's state and recorded outcome, once.
  - Result file: JSON `{"command","exit","outcome","handle","detail","at"}`, written atomically (temp file and `mv`) before exit, so a caller whose terminal output is lost can read it (F16).
  - Local receipts under `${XDG_STATE_HOME:-$HOME/.local/state}/mq/<sha1(handle)>.json`; intent files `<repo>-<pr>-<head>.intent.json` before the mutation.
- Rules (from the spec and F10, F13, F14, F19, finalized against Task 0):
  - Identity of the certified head is `PullRequest.headRefOid`, never `MergeQueueEntry.headCommit` (F10).
  - Lost enqueue response: accept the live entry only if it is uniquely attributable to this intent under the Task 0 rule; otherwise exit 20 and leave the intent (F10).
  - Retry eligibility comes from the PR timeline since the head became current: failure-class removals F, administrative removals A. First admission or `--readmit` after an administrative removal (Josh's request) when F = 0; `--retry-of` plus `--infra-retry` when F = 1 and nothing was admitted after that failure; refuse when F ≥ 2; exit 20 when any removal's class or head cannot be attributed (F14). Local receipts are never the only evidence.
  - `mq wait` polls every 120 s (backing off on errors to at most 600 s, then exit 20 after 30 minutes without a successful read). It never blocks in `gh run watch`.
  - On `removed`, `withdrawn`, `closed` and `superseded`, cancel only runs of this attempt that Task 0 shows GitHub leaves running and that are positively obsolete; report cleanup failures on a separate stderr line without changing the outcome (F19).
  - `merged` requires attribution of the merge to this entry and `mq evidence <run> --expect-sha <merge-commit> --expect-event merge_group` exit 0 and the merge commit reachable from the fetched base; otherwise 13.
- [ ] **Step 1: Write failing tests**, one scenario each: `enqueue_waits_for_post_ready_run`, `enqueue_head_changed_superseded`, `enqueue_base_moved_no_mutation` (asserts zero GraphQL mutations in `$MQ_TEST_CALLS`), `enqueue_conflict_refused`, `enqueue_draft_refused`, `enqueue_cross_repo_refused`, `enqueue_not_queue_mode_refused`, `enqueue_retarget_needs_new_run`, `enqueue_lost_response_attributable`, `enqueue_lost_response_ambiguous_indeterminate`, `retry_first_after_failure_ok`, `retry_second_refused_from_empty_state` (both earlier handles refused, F14), `retry_after_withdrawal_needs_readmit`, `retry_unknown_reason_indeterminate`, `jump_cancels_only_proven_obsolete`, `wait_merged_verified`, `wait_a_removed_b_merged_same_head` (A's handle → 10, B's → 0, F5), `wait_merged_unattributable` (13), `wait_merged_placeholder_only_evidence` (13), `wait_withdrawn` (16), `wait_closed_cancels_run` (11), `wait_head_pushed_superseded` (12), `wait_mode_change_keeps_following`, `wait_api_outage_indeterminate`, `wait_result_file_written`, `wait_resolved_returns_recorded`, `status_lists_live_ref_orphan`.
- [ ] **Step 2: Run**; expected FAIL.
- [ ] **Step 3: Implement** the three subcommands to the rules above.
- [ ] **Step 4: Run**; expected PASS on both platforms; `bash -n _shared/scripts/mq`; `shellcheck _shared/scripts/mq _shared/scripts/test-mq.sh` clean.
- [ ] **Step 5: Commit** `feat(mq): enqueue, wait and status with attempt handles`.

### Task 5: Install path, README and CI wiring for `mq`

**Files:**
- Modify: `scripts/test-install-skills.sh` (assert `~/.agents/skills/_shared/scripts/mq` and `~/.claude/skills/_shared/scripts/mq` resolve to the managed file and are executable)
- Modify: `README.md` (layout table line for `_shared/scripts/`, "Scripts" note that skills call shared helpers as `<skill-base-dir>/../_shared/scripts/<name>`, and `_shared/scripts/test-mq.sh` in "Tests")

- [ ] **Step 1: Write the failing install assertion**; run `bash scripts/test-install-skills.sh`; expected FAIL.
- [ ] **Step 2: Make it pass** (the installer already links `_shared`; adjust only if the assertion shows otherwise); run again; expected PASS.
- [ ] **Step 3: Update README**; run `git diff --check`.
- [ ] **Step 4: Commit** `docs: document the shared mq helper and its tests`.

PR 1 ends here: run the review loop, certify, merge in direct mode as today.

---

## PR 2 (skills): review loop and skill text

Branch `claude/mq-review-loop`. Depends on PR 1 merged. Use the `writing-for-agents` skill for every edit.

### Task 6: Two-path review loop

**Files:**
- Modify: `_shared/REVIEW-LOOP.md` ("Structure"; "For each PR" steps 4–8; "Exact-head local certification and hosted CI"; "When the default branch advances")

**Interfaces:**
- Produces: anchors other skills link to: `#merge-path` (the mode switch), `#queue-mode`, `#direct-mode`, `#closure-receipt`.

Required content (each a checkable statement in the text):
- Before certifying, and again before readying, enqueueing or merging, run `<skill-base-dir>/../_shared/scripts/mq mode --base <target>`; proceed only on `queue` or `direct`; on `hold` stop and report the line.
- Queue mode: steps 2–9 of the spec's "path of one PR", with the commands and exit codes from Task 4: `mq enqueue … --assessed-base <sha> --result <file>` run as a background watcher, handle recorded in the thread and completion report; `mq wait <handle> --result <file>` with the wrapper `…; rc=$?; echo "mq wait finished, exit $rc"; exit $rc`; on wake read `mq status --attempt <handle>`; exit 14 returns to the base assessment; 10 diagnose (one infra retry); 16 wait for Josh; 13 and 20 stop and report; no merge command; never `gh run rerun` a queue run.
- Direct mode: today's text, plus: for a repository on the merge-queue variant, the post-ready run must also pass `mq evidence <run> --expect-sha <head> --expect-event pull_request` (F1); merges stay one at a time per repository, granted by the session Josh names (the merge-turn sentences stay here, F18).
- No-rebase promise starts after the preparation pass.
- Closure receipt: queue mode `merged` outcome plus handle, landed SHA and run URL; direct mode today's evidence. Journal, deferred-finding revalidation and tracker closure cite it.

- [ ] **Step 1: Write the checks** as a shell snippet in the PR description and run it before editing (expected: failures): `rg -n 'mq mode' _shared/REVIEW-LOOP.md` ≥ 2 hits; `rg -n 'mq evidence' _shared/REVIEW-LOOP.md` ≥ 1; `rg -n 'gh pr merge' _shared/REVIEW-LOOP.md` only inside the direct-mode section; `rg -n 'merge turn' _shared/REVIEW-LOOP.md` only inside the direct-mode section.
- [ ] **Step 2: Edit** the file to the required content.
- [ ] **Step 3: Run** the checks; expected PASS; `git diff --check`.
- [ ] **Step 4: Commit** `docs(review-loop): queue-mode and direct-mode merge paths`.

### Task 7: Skills that restate the merge path

**Files:**
- Modify: `planit/SKILL.md` (steps 3–6: replace the ready/CI/merge sequence with a link to `#merge-path`; journal after the closure receipt)
- Modify: `implement-architecture-slice/SKILL.md` (Step 3 line 78: in queue mode the PR body uses `Refs #<child>` and the worker closes the child after a `merged` receipt, F12; Step 4 lines 92–106: link to `#merge-path`, re-check the frontier prediction immediately before enqueue, separate certified head from landed SHA; Step 5: closure and report cite the receipt)
- Modify: `loop-review-merge/SKILL.md` (steps 3–4 and completion condition → `#merge-path` and `#closure-receipt`)
- Modify: `architecture-handoff/SKILL.md` (line 34: "the review loop's merge path for the repository's mode" replaces "same-head hosted CI, merge")
- Modify: `orchestrate-architecture-program/SKILL.md` (lines 26, 48, 54, 76), `WORKERS.md` (lines 25, 37, 46), `FOLLOW-UPS.md` (line 41): queue mode workers ready, enqueue and wait themselves; coordinator controls when dependent and frontier-coupled slices enqueue; the coordinator's durable state records each worker's handle as soon as reported, and interrupted and completed worker receipts include it (F16); one `mq wait` owner per handle; resume reads `mq status --attempt` before redispatch; direct mode keeps the serialized turn.

- [ ] **Step 1: Write the coverage check** and run it (expected: hits): `rg -n 'gh pr merge|same-head hosted CI|hosted-verified head|closes the child' planit implement-architecture-slice loop-review-merge architecture-handoff orchestrate-architecture-program`. Every remaining hit after the edit must sit in direct-mode text.
- [ ] **Step 2: Edit** the files.
- [ ] **Step 3: Run** the check and `git diff --check`; trace by reading: a queue-mode slice from Step 3 to Step 5 with distinct feature and landed SHAs, and a direct-mode `planit` PR; both end at a closure receipt.
- [ ] **Step 4: Commit** `docs(skills): point merge steps at the shared merge path`.

### Task 8: Close the Change A plan

**Files:** Modify `docs/superpowers/plans/2026-12-10-change-a-ci-overlap.md` (record that the queue met its revisit trigger and close it as superseded).

- [ ] **Step 1: Edit**; **Step 2:** `git diff --check`; **Step 3: Commit** `docs: close Change A as superseded by the merge queue`.

PR 2 ends here: review loop, certify, merge in direct mode.

---

## PR 3 (skills): CI-standard merge-queue variant

Branch `claude/ci-standard-queue-variant`. Independent of PRs 1–2 except the policy schema in Task 2.

### Task 9: Variant assets, audit and tests

**Files:**
- Create: `standardize-github-ci/assets/ci.merge-queue.yml`, `assets/ruleset.merge-queue.json`, `assets/merge-queue.json`
- Modify: `standardize-github-ci/scripts/audit-ci.sh`, `scripts/test-skill.sh` (including the wording assertion at line 908)
- Modify: `standardize-github-ci/SKILL.md` (lines 8, 12, 55, 62), `references/ci-policy.md` (new "Merge-queue variant" section; lines 78, 84, 92; "What the standard forbids" exception), `references/migration.md` (adopt, re-standardize, roll back), `agents/openai.yaml` (default prompt audits the applicable variant and preserves owner authorization for a mode switch) (F17)

**Interfaces:**
- Produces: `audit-ci.sh` accepts either shape; for the variant it checks: triggers exactly `pull_request` (types unchanged) and `merge_group`; concurrency `ci-${{ github.event.pull_request.number || github.ref }}`; the complete canonical job guard (exact string, F4); `runs-on` exactly `${{ (<predicate>) && '<placeholder-label>' || '<lane-label>' }}`; placeholder step first with `if: ${{ <predicate> }}`; every other step `if: ${{ !(<predicate>) }}`; exactly one task step equal to the mapped task; no `continue-on-error`, `defaults`, `shell` on the task step or `working-directory` at any scope; checkout without `ref`, `repository` or `path`; no array `runs-on`, matrix, `container` or `services`; `CI_BASE_SHA` passed from `github.event.merge_group.base_sha`; no other workflow in `.github/workflows/` with a `merge_group` trigger or a job id or `name` equal to a required check (F9); the cache rule applies to expression-selected self-hosted labels. `--live` reuses `mq mode`'s checks by calling `mq mode` when it is installed and reporting its line.
- [ ] **Step 1: Write failing fixtures** in `test-skill.sh`: the variant asset passes; rejections for PR-only guard, altered guard, colliding concurrency key, conditional or missing task step, `continue-on-error` (step and job), `defaults.run.shell`, `working-directory`, checkout `ref`, `ci-required` remapped away from `task ci`, cache on an expression-selected self-hosted label, a second workflow with `merge_group`, a second workflow job named `ci-required`; direct fixtures unchanged and passing; classifier with a non-`main` default, with and without symbolic remote HEAD, and with `CI_BASE_SHA`.
- [ ] **Step 2: Run** `bash standardize-github-ci/scripts/test-skill.sh`; expected FAIL.
- [ ] **Step 3: Implement** the assets and audit; edit the skill, references and launcher.
- [ ] **Step 4: Run** the test script; expected PASS; run the installed skill's default launcher against a direct fixture repository and a queue fixture repository and confirm each audit selects its own shape and a re-standardization keeps queue mode.
- [ ] **Step 5: Commit** `feat(ci-standard): merge-queue variant with assets, audit and fixtures`.

PR 3 ends here.

---

## PR 4 (dotfiles): watcher rule

Branch `claude/mq-watcher-rule` in `the-sarge/dotfiles`.

### Task 10: Mode-aware CI-watcher rule

**Files:** Modify `agents/.agents/AGENTS.md` line 32 (the Claude and Codex paths are symlinks to it).

Required content: in queue mode the background watcher is the review loop's `mq wait <handle>` with the status-preserving wrapper, and on wake the agent reads `mq status --attempt <handle>`; PR-check inspection, the base-stability condition and the merge command apply to direct mode only; "merge only when the review loop's conditions hold" stays; auto-merge is still never authorized.

- [ ] **Step 1: Edit**; **Step 2:** on mbp128 confirm `readlink` of both harness paths resolves to the edited file; **Step 3: Commit** `agents: mode-aware CI watcher rule`.

PR 4 ends here.

---

## PR 5 (gridcast): workflow variant, validator and policy

Branch `claude/merge-queue-variant` in `GridCastIO/gridcast`. Merges in direct mode under today's token protocol; with `MERGE_QUEUE` unset its behaviour is unchanged. Material-change check (ADR 0051): no Transfer-path effect.

### Task 11: Validator accepts exactly the variant

**Files:**
- Modify: `scripts/ci-workflow-contract/main.go` (`validateCI`, `requireStandardSteps`, `requireNonRequiredWorkflow`; add `Defaults` to `job` and `workflow`, `WorkingDirectory` to `step`)
- Test: `scripts/ci-workflow-contract/main_test.go` (`TestContractRejectsStructuralRegressions` cases; new `TestMergeQueueVariantShape`)

**Interfaces:**
- Produces: constants `placeholderPredicate` (the Global Constraints string), `placeholderLabel = "gridcast-garm-linux-container"`, `placeholderRun` (the exact placeholder step script, Task 12), `groupPolicyRun = "./scripts/ci-queue-policy.sh group"`.
- Shape enforced (F4, F6, F9): triggers `pull_request` (types unchanged) and `merge_group` (no keys); concurrency group `ci-${{ github.event.pull_request.number || github.ref }}`, cancel-in-progress; job `if` exactly `${{ github.event_name == 'merge_group' || (!github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository) }}`; `runs-on` exactly `${{ (<predicate>) && 'gridcast-garm-linux-container' || '<lane runner>' }}`; step 1 is the placeholder (`name: Placeholder`, `if: ${{ <predicate> }}`, `run: <placeholderRun>`, `env.GH_TOKEN: ${{ github.token }}`); every later step has `if: ${{ !(<predicate>) }}`; `ci-required` has, after checkout, `name: Queue policy`, `if: ${{ github.event_name == 'merge_group' }}`, `run: ./scripts/ci-queue-policy.sh group`; then today's standard steps and task target; no `continue-on-error`, `defaults`, `working-directory`, task-step `shell`, checkout `ref`/`repository`/`path`; the classifier step or Taskfile receives `CI_BASE_SHA` from `github.event.merge_group.base_sha` in queue runs; no other workflow has a `merge_group` trigger (already pinned by `requireTriggerSet`) or a job id or `name` equal to a required check.
- [ ] **Step 1: Write failing tests** for the accepted variant fixture and each rejection above.
- [ ] **Step 2: Run** `./scripts/ci-workflow-contract_test.sh`; expected FAIL.
- [ ] **Step 3: Implement** the validator changes. The legacy direct-only shape stops being accepted once Task 12 lands in the same PR.
- [ ] **Step 4: Run**; expected PASS.
- [ ] **Step 5: Commit** `ci: validate the merge-queue workflow variant`.

### Task 12: Workflow, policy file and policy check

**Files:**
- Modify: `.github/workflows/ci.yml` (the variant, matching Task 11)
- Create: `.github/merge-queue.json` (Task 2 schema, gridcast values)
- Create: `scripts/ci-queue-policy.sh`, `scripts/ci-queue-policy_test.sh`
- Modify: `Taskfile.yml` (`workflow-check` runs `ci-queue-policy_test.sh`); `scripts/ci-classify.sh` callers pass `CI_BASE_SHA` in queue runs
- Modify: `docs/LOCAL-VALIDATION.md` "Hosted CI" (both modes, seven lanes in each, `mq mode` decides; the variant's placeholder and policy steps)

**Interfaces:**
- Produces: `scripts/ci-queue-policy.sh group` — reads `.github/merge-queue.json` from `git show "$MERGE_GROUP_BASE_SHA":.github/merge-queue.json` (F7) and the live rules for the target via `gh api`, exits 1 with a diff line on any mismatch of required checks, check source or queue parameters, 0 otherwise. The placeholder step's inline script does the same against the PR base (policy via the contents API at the base ref) and also fails when no `merge_queue` rule is present.
- [ ] **Step 1: Write failing tests** in `ci-queue-policy_test.sh` with a fake `gh`: match → 0; four checks → 1; wrong timeout → 1; missing queue rule → 1; unreadable rules → 1.
- [ ] **Step 2: Run**; expected FAIL. **Step 3: Implement** script, workflow, policy file, Taskfile and doc. **Step 4: Run** `./scripts/ci-workflow-contract_test.sh`, `task workflow-check` and `task ci` with `MERGE_QUEUE` unset; expected PASS (F6).
- [ ] **Step 5: Commit** `ci: merge-queue variant workflow and live policy check`.

PR 5 ends here: review loop, certify, merge under today's token protocol. Its post-ready run is the direct-mode proof that the variant runs every real lane when the variable is unset.

---

## Phase 6: GARM qualification (no production setting changes)

### Task 13: Qualify the real variant on GARM

**Files:** Create `docs/superpowers/specs/2026-12-10-merge-queue-qualification.md` (skills repo) with evidence per case.

- [ ] **Step 1: Ask Josh** for a scratch repository `GridCastIO/merge-queue-qual` and, if GARM pools are repository-scoped (check `pools.json` on m4mini, read-only), for the infra change that adds it to the seven lanes' pools; nothing proceeds without his yes.
- [ ] **Step 2: Copy** gridcast's merged `ci.yml`, `ci-queue-policy.sh`, policy file and validator into the scratch repository with each task replaced by an inert script that prints its lane and exits with a value read from the PR (real secrets not copied).
- [ ] **Step 3: Run the spec's Rollout step 4 matrix and record each result:** GARM starts every lane's runner for `merge_group` (label-to-pool mapping, capacity, start time); the negative cases leave `main` unchanged (skipped lane, removed task, masked failure via `continue-on-error`, shell override, same-name status from another source and from a second workflow, four-check ruleset with both switches on and with native admission, placeholder-only head at each step of both switch procedures including an interrupted step, deferred "Merge when ready", retargeting, fork-origin fixture); the positive case (`mq evidence` and `mq wait` agree on checkout, group and landed SHA); jump on new and waiting entries; withdrawal before and during a run, including a run that never finishes; `mq wait` resumed from a handle on a second host with no receipt; ready-to-last-placeholder latency with real lanes busy on the container pool; `gh` and `jq` present on the container and xlarge images.
- [ ] **Step 4: Rehearse rollback** with the procedure from Task 14 against the scratch repository, including a conflicting ready head and an empty queue with a live-ref run (F2), and confirm rollback starts zero replacement full runs.
- [ ] **Step 5: Report** to Josh: pass/fail per case, any behaviour that changes Task 14, and the measured placeholder latency. Delete the scratch repository after his approval (scope refresh as in Task 0).

---

## Phase 7: Cutover

### Task 14: Switch procedures and cutover wizard

**Files:**
- Create: an owner wizard generated with the `wizard` skill, kept outside the repositories at `~/bench-merge-queue/switch-wizard.sh`, that walks Josh through each step click by click and runs the `mq mode`/`mq status` check after each one.

Procedure content (from the spec, plus F2, F3, F8, F11, F18):
- Forward: (1) token holder holds admissions; confirm no PR in post-ready CI or merging. (2) Josh applies the queue-mode ruleset; check `hold: transition`. (3) check every open PR targeting `main` has no `autoMergeRequest`; cancel any. (4) set `MERGE_QUEUE` to `on`; check `queue`. (5) canary only; any other entry, group run or `main` commit is a cutover exception for Josh.
- Rollback: (1) Josh names the direct-turn owner and the request channel (message to that session, or through Josh for agents that cannot reach it), deletes the variable; check `hold: transition`. (2) while the queue rule stays: dequeue every entry, cancel every active `merge_group` run found by run and entry (not ref state), cancel in-flight PR runs started while the variable was on, and list every open PR targeting `main` whose head carries placeholder results or could still publish them; return each to draft. Check: empty queue, zero active `merge_group` runs, list empty of ready heads. If dequeue or status reads fail, stop here with the rule and the hold in place and retry later (F11). (3) one ruleset update removes the queue rule and restores strict checking, seven pinned checks, no bypass; check `mq mode` reports `direct` (F3). (4) the direct-turn owner re-readies drafts one at a time (F2).
- Unexpected rule loss (`hold: unsafe`): hold admissions, restore the approved queue rule, inspect `main` since the last known-good point for direct merges, reconcile affected heads as in rollback step 2 (F8).
- [ ] **Step 1: Build the wizard**; dry-run it against the scratch results from Task 13.
- [ ] **Step 2: Refresh participants:** on each host `scripts/install-skills.sh --apply` then `--check --expect-ref <skills sha>`; pull dotfiles; rewrite the Claude memory notes listed in the spec; each active orchestrator, worker and one-off session confirms in its own thread; the token holder keeps the list.
- [ ] **Step 3: Josh runs the forward procedure.** Canary: one representative code PR through the queue path; its `mq wait` result must be `merged` with seven real task steps on the landed SHA.
- [ ] **Step 4: Release:** the token holder announces the end of merge turns; trackers #2593 and #2489 retire the token protocol; parked workers proceed in their orchestrator's order.
- [ ] **Step 5: If the canary fails** for infrastructure or workflow reasons, Josh runs the rollback procedure and the token holder resumes serialized direct merges.

---

## Self-review notes

- Spec coverage: every spec section maps to a task (switch → 2, 14; policy → 2, 12; path → 4, 6; lanes really run → 3, 9, 11, 12; base changes → 4, 6, 7; outages and priority → 4, 14; workflow → 11, 12; ruleset → 14; trusted origin → 2, 4, 13; switch procedures → 14; `mq` → 1–5; files → 5–12; rollout → 0, 13, 14).
- Deferred findings: F1 → 3, 6; F2 → 4, 13, 14; F3 → 2, 14; F4 → 3, 9, 11; F5 → 0, 4; F6 → 11, 12; F7 → 0, 12; F8 → 0, 14; F9 → 0, 9, 11; F10 → 0, 4; F11 → 0, 14; F12 → 7; F13 → 4, 6; F14 → 0, 4; F15 → 0, 2; F16 → 4, 7; F17 → 9; F18 → 6, 14; F19 → 0, 4.
- Deviation from the spec, for review: `mq mode` checks only that the workflow at the target tip has a `merge_group` trigger; the full shape is enforced by the validator in every run that reached `main`. Also, the in-run shape check is gridcast's existing Go validator (it already runs in `ci-required` through `task ci` → `workflow-check`) rather than a script vendored from the CI standard. This removes a second, drifting copy of the shape rules (F6). The CI-standard audit stays the portfolio audit for other repositories.
