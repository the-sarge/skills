# Merge Queue Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Each PR below also follows `planit`'s review loop (`_shared/REVIEW-LOOP.md`) before it merges; this plan is its approved plan.

**Goal:** Replace GridCast's harness-specific merge-turn coordination (Marge) with GitHub's native merge queue as the authoritative repository-wide merge coordinator, driven by a shared `mq` helper that any local agent across Codex, Claude Code, Antigravity, and future harnesses can use without inter-session messaging or human message relay, with a switch Josh controls and a qualified, canary-gated cutover.

**Architecture:** A bash helper (`_shared/scripts/mq`) owns workflow shape checking, mode discovery, admission, attempt tracking and run evidence; the canonical in-run CI scripts live beside it in `_shared/ci-queue/`. The review loop and the skills that restate it branch on `mq mode`. GridCast's `ci.yml` gains a `merge_group` path and placeholder PR checks; inside every queue run `ci-required` runs GridCast's Go workflow validator and a live-policy check as pinned steps. GridCast installs the variant dormant (policy stored as `.github/merge-queue.pending.json`) and activates it by renaming that file inside the cutover hold. Rollout: GitHub-behaviour probe, five PRs, GARM qualification, then Josh's cutover with one canary.

**Tech Stack:** bash 3.2+ with `gh`, `jq`, `git` (and mikefarah `yq` v4 on the variant path only); GitHub GraphQL and REST; GitHub Actions; Go (GridCast's `scripts/ci-workflow-contract`).

**Spec:** `docs/superpowers/specs/2026-12-10-merge-queue-design.md` (approved by Josh 2026-12-10). Review dispositions: `docs/superpowers/specs/2026-12-10-merge-queue-review-dispositions.md` (same branch): design items F1–F19, plan items P1–P28, verification items V1–V12 and replacement-review items R1–R24.

## Global Constraints

- Repositories: `the-sarge/skills`, `the-sarge/dotfiles`, `GridCastIO/gridcast`. One feature branch and worktree per PR under `/Volumes/worktrees/<slug>/<repo>`; never commit to `main`.
- This plan, the design and the dispositions merge first, as one docs PR (`claude/merge-queue-design`), after this plan's review loop. Phase 0 and Phase 6 results each land as their own docs PR before the first task that consumes them.
- Required check names (exact): originally the seven pre-merge jobs (`ci-required`, `ci-native-linux-arm64`, `ci-native-macos-arm64`, `ci-native-windows`, `ci-desktop-web`, `ci-desktop-macos`, `ci-desktop-windows`, with `ci-required` running `task ci` and every other job running `task <job-name>`); following GridCast's 2026-12-14 Phase 4 cutover (GridCast PR #2826), GridCast's required pre-merge check is `ci-required` (`task ci` → `task check-fast`) while comprehensive seven-lane validation runs asynchronously post-merge in `main-ci.yml` (see [Phase 6 Architectural Objective & Cross-Harness Acceptance Criteria](#phase-6-architectural-objective--cross-harness-acceptance-criteria-2026-12-14)).
- Placeholder predicate (verbatim everywhere): `github.event_name == 'pull_request' && github.event.pull_request.base.ref == github.event.repository.default_branch && vars.MERGE_QUEUE == 'on'`.
- Queue rule values: squash, `ALLGREEN`, `max_entries_to_build` 1, `min_entries_to_merge` 1, `max_entries_to_merge` 1, `min_entries_to_merge_wait_minutes` 0, `check_response_timeout_minutes` 180. Actions source: integration ID `15368`.
- Watcher interval 120 seconds; error backoff capped at 600 seconds; 30 minutes without a successful read ends a wait as `indeterminate`.
- Production settings (GridCast's ruleset, variables, repository settings, GARM pools) are written only by Josh. Scratch-repository settings are written by the agent only as listed, one by one with their readback, in a run matrix Josh approved (Owner actions).
- Repository auto-merge stays off; `gh pr merge` and `--admin` are never used in queue mode.
- Scripts run on macOS bash 3.2 and Linux; tests use the sequenced fake `gh` and fake clock (Task 1), no network, no wall-clock waits.
- Markdown: one physical line per paragraph. Skill text follows the `writing-for-agents` skill.
- No new approval gates; no verifier gate before the queue (Josh, 2026-12-10).

## Phase 6 Architectural Objective & Cross-Harness Acceptance Criteria (2026-12-14)

Clarified by Josh on 2026-12-14 after GridCast's Phase 4 fast-gate cutover (GridCast PR #2824, PR #2826, and `the-sarge/skills` PR #79): Marge's primary limitation is that its coordination channel is harness-specific. Independent agents operating in Codex, Claude Code, Antigravity, and future harnesses must be able to land changes in the same repository without communicating with each other or requiring Josh to relay merge requests.

Native GitHub merge queue adoption and Marge retirement are therefore **architectural objectives independent of observed Phase 5 throughput**. Phase 5 observations (fast-gate duration, coalescing, `minimax` runner contention, red-trunk recovery, and merge turnaround/throughput) inform queue configuration, integration concurrency, runner capacity, and red-trunk recovery policy rather than whether to adopt the queue.

**Interaction with GridCast's two-tier CI architecture:** Under GridCast's Phase 4 split, pre-merge `ci.yml` runs only the fast `ci-required` gate (~3 minutes) while `.github/workflows/main-ci.yml` runs the seven comprehensive lanes (`main-race`, three native platform lanes, and three desktop lanes) asynchronously after merge with coalescing and `./scripts/main-ci-health.sh`. Phase 6 adopts the version-1 merge-queue variant for GridCast's fast `merge_group` gate (`ci-required`), keeping initial activation strictly sequential (`max_entries_to_build: 1`, `min_entries_to_merge: 1`, `max_entries_to_merge: 1` per the version-1 schema in `_shared/ci-queue/policy.sh`). Phase 5 observations inform runner capacity and red-trunk recovery decisions now and may motivate a separate, later coordinated change to the schema, validator, policy, ruleset, and qualification if speculative integration is ever pursued. Asynchronous post-merge `main-ci.yml` remains separate from pre-merge evidence, and red-trunk recovery is enforced for already-enqueued entries and authorized fixes or reverts (per `_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in`).

**Mandatory Phase 6 cross-harness acceptance criteria:**

1. **GitHub is the authoritative repository-wide merge coordinator.**
2. **No harness-local coordinator or inter-session messaging is required for normal queue admission, observation, or completion.**
3. **Standalone workers and orchestrator-managed workers use the same merge protocol.**
4. **Verify that Codex, Claude Code, and Antigravity actually load the appropriate shared instructions and skills.**
5. **Demonstrate concurrent submissions from independent harnesses, including successful landing and reconciliation without human message relay.**
6. **Preserve the existing direct-mode fallback for rollback.**

**Authorization boundary:** Incorporating this objective and acceptance criteria into the plan governs future Phase 6 execution (PRs 3–5, qualification, and cutover) without authorizing Phase 6 implementation or production activation, which remain separately authorized.

## Owner actions

Each action needs Josh's explicit yes at the time, with the cost stated.

| Action | Task | Actor | Readback |
| --- | --- | --- | --- |
| Approve the probe run matrix (cases, scratch settings writes, job-minutes on `ubuntu-latest`) | 0 | Josh | approved matrix saved in the results branch |
| Create `GridCastIO/merge-queue-probe` (private), and before any push verify its identity, `private` visibility, collaborator and team access, inherited organization secrets visible to it, runner-group access and forking setting against the approved matrix; apply each scratch ruleset, variable and setting change listed in the matrix | 0 | agent | `gh api` read of each item before the first push and after each write; any difference stops the task |
| If no active GridCastIO org ruleset already targets the probe repo, decide whether to create a scratch-targeted one for the inherited-rule case | 0 | Josh | org ruleset read |
| Grant `delete_repo` to `gh`, then revoke after clean-up | 0, 12 | Josh | `gh auth status` scopes |
| Approve the qualification matrix, including per-pool windows (xlarge, container, macOS, Windows), agreed with the WB-G3 token holder | 12 | Josh | token holder confirms no production run waits |
| Create `GridCastIO/merge-queue-qual` (private) with Actions disabled; run the same pre-upload isolation checks as the probe; import the tree; list which copied workflows could run and disable all except `ci.yml` and any owner-approved sanitized post-merge health fixture (with explicit isolation checks, zero production secrets, and stated job-minutes in the qualification matrix); enable Actions only then. Josh adds the repo to the policy-declared GARM pool(s) if pools are repository-scoped, and removes it afterwards | 12 | agent (repo, scratch settings), Josh (pools) | isolation reads before import and before enabling Actions; `pools.json` on m4mini; GARM instance list shows no scratch runner |
| Decide the fork-origin case: approve an isolated org-owned fork and its settings (fork PR workflows enabled for the scratch repo only, restored afterwards), or accept it as not run before cutover | 12 | Josh | settings read before and after |
| Cancel any scratch run that exceeds 15 minutes past its expected end | 0, 12 | agent | run conclusion `cancelled`; runner released |
| Merge the policy-activation PR; apply the queue ruleset; cancel armed requests; set or delete `MERGE_QUEUE`; approve a jump (promotion) or a withdrawal | 14, 15, any time | Josh (merge by token holder) | `mq mode` line after each step |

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

- [ ] **Step 0: Job-token reads first:** Q8's `GITHUB_TOKEN` rows are answered (in the first probe run) before anything else, because Task 2's scripts depend on them.
- [ ] **Step 1: Write the run matrix:** for each question, the PRs, the `ctl.json` settings, every scratch settings write with its readback, expected runs and job-minutes; total estimate; get Josh's yes.
- [ ] **Step 2: Create the repository** with `ci.yml` (`pull_request` + `merge_group`, jobs `a` and `b`, placeholder steps using the Global Constraints predicate), `dup.yml` (job `b`, disabled until Q7), and the probe ruleset requiring `a` and `b` from `15368` with the Global Constraints queue rule. Every job reads `ctl.json` from the checkout: `{"pr":{"a":{"exit":0,"sleep":30},"b":{...}},"group":{"a":{...},"b":{...}},"placeholder":{"exit":0},"dup":{"b":{"exit":0,"sleep":30}}}`, so exit and sleep are independent per event, lane, placeholder and duplicate job.
- [ ] **Step 3: For each question, capture the precondition first** (the observation proving the intended state, such as a green PR run before a group failure, exactly one pending lane, or green placeholders before a rule change), then act, then save: PR GraphQL (`headRefOid isDraft baseRefName closingIssuesReferences autoMergeRequest mergeCommit mergeQueueEntry { id headCommit baseCommit enqueuedAt state position }` and all timeline items of types `ADDED_TO_MERGE_QUEUE_EVENT, REMOVED_FROM_MERGE_QUEUE_EVENT, MERGED_EVENT, HEAD_REF_FORCE_PUSHED_EVENT, PULL_REQUEST_COMMIT, READY_FOR_REVIEW_EVENT, CONVERT_TO_DRAFT_EVENT, BASE_REF_CHANGED_EVENT, CLOSED_EVENT` with every field, all pages); a `node(id:)` read of each saved entry ID before and after the entry ends; mutation responses; each run's record (`head_branch`, `head_sha`, `run_attempt`, `pull_requests`) and attempt jobs with step conclusions.
  - Q1 entry-ID stability across a rebuild after a jump ahead and after a failure ahead.
  - Q2 `MergeQueueEntry.headCommit` versus `PullRequest.headRefOid` while waiting and building.
  - Q3 event fields and `reason` for: user dequeue, failed group check, status-check timeout (timeout 1 minute for this case only), push to a queued PR, conflict, ruleset change, PR close, convert to draft; with enqueue, build-start and removal timestamps.
  - Q4 `jump: true` on an already-waiting entry: position, entry ID, queued and running runs.
  - Q5 after dequeue, close, convert-to-draft and head push during a running group: is the run cancelled, and is the `gh-readonly-queue/…` ref deleted?
  - Q6 with `a` green and `b` pending in a building group (precondition captured), remove `b` from the ruleset; separately, change the queue parameters at the same point. Record the queue decision, jobs and target SHA.
  - Q7 with `dup.yml` enabled: does its green `b` satisfy the rule while `ci.yml`'s `b` is pending, and while it fails? Separately, a commit status named `b` posted from Josh's token (another integration): does it satisfy the rule?
  - Q8 for each credential in use (Josh's `gh` login on each participating host and any other account a Claude, Codex or Grok session uses; `GITHUB_TOKEN` with `contents: read` in `pull_request` and in `merge_group`): readability of contents and git trees at a pinned SHA, effective branch rules with `ruleset_id`, required-check `integration_id` and queue parameter fields, ruleset details with `includes_parents=true` and `bypass_actors` (including an inherited contributing org ruleset where one exists), repository settings, repository and organization variables (all pages).
  - Q9 queue rule removed with one entry building and one waiting.
  - Q10 queue rule removed after a ready PR's placeholders went green: is it directly mergeable (strict on, up to date)? After a variable change, does re-running the same PR run (`gh run rerun`) execute placeholders or real steps, and does re-readying start a full run?
  - Q11 a "Merge when ready" request with repository auto-merge off: visible as `autoMergeRequest`? How does Josh cancel it, and does the cancellation read back?
  - Q12 same-head attempts: admit A, remove it, admit B on the identical head, let B merge; then, from a second host with no local state after both entries are gone, record what still identifies A's removal and B's merge (entry nodes, events, group run `head_branch`, merge commit).
  - Q13 lost response: an enqueue issued while the native button also admits the PR; then a duplicate `enqueuePullRequest` for an already-queued PR, and one with a stale `expectedHeadOid`; record the responses and what distinguishes the actors.
  - Q14 ready-cycle binding: ready, convert to draft, retarget and re-ready; record which run and attempt each placeholder success belongs to and whether the run record shows the base SHA.
  - Q15 a step with `continue-on-error: true` that fails: the step and job conclusions recorded by the jobs API.
  - Q16 group base: for an initial group and for a rebuild after a failure ahead, the `merge_group.base_sha` reported to the job (echoed into its log), the entry's `baseCommit`, the group SHA and its ordered parents.
  - Q17 a group run re-run after its entry merged, and a group run whose first attempt failed and was re-run before merge: from a receipt-free observer, the merge time, each attempt's `run_started_at` and conclusion, and which attempt GitHub's merge decision used.
  - Q18 a PR pushed while ready (`synchronize` without a new ready event): does its new run count as the current ready cycle?
  - Q19 `jump: true` and `dequeuePullRequest` with each Josh-authorized credential class.
- [ ] **Step 4: Write "Decisions for `mq`":** the attribution rule (from Q1, Q2, Q12, Q13); the reason table (reason → `removed`, `withdrawn` or `indeterminate`; retry effect; actor) for every Q3 reason, with unknown reasons mapped to `indeterminate`; obsolescence evidence for cancelling a run (Q4, Q5); the ready-cycle rule (Q14); the credential matrix (Q8) — any field unreadable by a participating credential goes to Josh before Task 3; the run fields `mq evidence` uses (Q14, Q15); the credited-attempt rule and the historical group-base source (Q16, Q17: credit only an attempt that completed before the merge time and on which the merge decision rests, else `indeterminate` while reads are incomplete and `merged-unverified` once complete); the ready-cycle treatment of `synchronize` (Q18); and each behaviour that differs from the spec, which goes to Josh before Task 2.
- [ ] **Step 5: Delete the repository** after Josh's scope refresh; confirm 404; ask Josh to revoke the scope.
- [ ] **Step 6: Image tools:** check from the GARM image definitions on m4mini (read-only) that `gh`, `jq` and `git` are on the container and xlarge images; a missing tool is reported to Josh, who owns image changes.
- [ ] **Step 7: Commit,** open the docs PR, run its review loop, merge it before PR 1 starts.

---

## PR 1 (skills): the `mq` helper and canonical CI scripts

Branch `claude/mq-helper`. Consumes the merged Phase 0 results.

**Exit-code contract** — every caller relies on this table:

| Command | Exits |
| --- | --- |
| `mq shape` | 0 conforms; 15 deviations (one line each); 2 usage, invalid policy or unsupported parser |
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
- Create: `_shared/ci-queue/placeholder.sh`, `_shared/ci-queue/policy.sh`, `_shared/ci-queue/test-ci-queue.sh`, `_shared/scripts/testdata/mq/policy.example.json`, `_shared/scripts/testdata/mq/shape/canonical.yml` and the mutation corpus (`_shared/scripts/testdata/mq/shape/mutations/spec.tsv` and `_shared/scripts/testdata/mq/shape/materialize.sh`)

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
  "placeholder_sha256": "<sha256 of the vendored placeholder script at this revision>",
  "job_env": {"<name>": "<value exactly as written in the workflow, e.g. ${{ secrets.X }}>"},
  "lanes": {"<job-id>": {"runs_on": "<label>", "timeout_minutes": 60, "setup": "unix|windows", "env": {"<optional lane-only name>": "<value>"}}},
  "merge_queue": {"merge_method": "SQUASH", "grouping_strategy": "ALLGREEN", "max_entries_to_build": 1, "min_entries_to_merge": 1, "max_entries_to_merge": 1, "min_entries_to_merge_wait_minutes": 0, "check_response_timeout_minutes": 180},
  "queue_mode": {"strict_required_status_checks_policy": false},
  "direct_mode": {"strict_required_status_checks_policy": true},
  "pull_request": {"allowed_merge_methods": ["squash"]},
  "protections": ["deletion", "non_fast_forward", "pull_request"],
  "bypass_actors": [],
  "repository": {"allow_auto_merge": false, "allow_forking": false},
  "dormant_baseline": {"required_checks": [{"context": "<name>", "integration_id": 15368}], "strict_required_status_checks_policy": true, "protections": ["…"], "bypass_actors": ["<the legacy bypass as read live>"], "repository": {"allow_auto_merge": false, "allow_forking": false}}
}
```

- Normalization of effective rules (shared by `mq mode`, `policy.sh` and the wizard): required checks are the union across contributing `required_status_checks` rules and must equal `required_checks` exactly, each with `integration_id` 15368; more than one `merge_queue` rule is a mismatch; every contributing `pull_request` rule must allow only squash; strictness is true if any contributing rule sets it; each name in `protections` must be contributed by at least one active rule.
- `_shared/ci-queue/policy.sh group`: requires `GH_TOKEN`, `MQ_BASE_SHA` (40-hex, must resolve), `MQ_BASE_REF` (`refs/heads/` stripped, URL-encoded); reads the base policy with `git show "$MQ_BASE_SHA":.github/merge-queue.json`, requires the candidate at `HEAD` to carry exactly `.github/merge-queue.json` (no pending file) passing the full version-1 schema, reads the live rules for the base branch, and prints one line per mismatch; any missing input, unreadable source or mismatch exits 1. `placeholder.sh` (the placeholder step body, run before checkout) reads the policy at the PR base via the contents API and the live rules, and also fails without a `merge_queue` rule.
- `mq shape <workflow-file> --policy <policy-file> [--others <dir>]`: requires `yq` v4; a capability probe on a fixture with an `on:` key returns 2 "unsupported parser" if it mis-parses. Canonical job shape, steps in this order, each with exactly this guard:
  1. `name: Placeholder` — `if: ${{ <predicate> }}`; `env: {GH_TOKEN: ${{ github.token }}}`; `run:` whose SHA-256 equals the policy's `placeholder_sha256`, where the digest is over the canonical inline bytes: the vendored script with its first line (shebang) removed and exactly one trailing newline (both validators and `ci-queue-policy_test.sh` compute it this way, from the same vendored-script and workflow pair) (so verdicts depend only on the pinned repository revision, never on the installed skills; the CI-standard audit reports drift from the shared template separately).
  2. `actions/checkout` — `if: ${{ !(<predicate>) }}`; only `fetch-depth: 0`.
  3. Setup steps exactly as in the canonical fixture for the lane's `setup` kind — `unix`: `actions/setup-go` (`go-version` and `cache: false`), `setup-task` (`version`, `repo-token`); `windows`: the same setup-go, then `name: Set up Task` running `./scripts/ci-setup-windows-task.ps1` with `shell: powershell`, then `name: Set up Git for Windows` as GridCast has it today — each `if: ${{ !(<predicate>) }}`; no other steps.
  4. `name: Report tool versions` — `if: ${{ !(<predicate>) }}`, `shell: bash`, today's body.
  5. `ci-required` only: `name: Workflow contract` — `if: ${{ github.event_name == 'merge_group' }}`, `run:` the policy's `workflow_contract_run`; then `name: Queue policy` — `if: ${{ github.event_name == 'merge_group' }}`, `run: ./scripts/ci-queue-policy.sh group`, `env: {GH_TOKEN: ${{ github.token }}, MQ_BASE_SHA: ${{ github.event.merge_group.base_sha }}, MQ_BASE_REF: ${{ github.event.merge_group.base_ref }}}`.
  6. `name: Task` — `if: ${{ !(<predicate>) }}`, `run:` the mapped task, no `shell`, no `env`.
  - Shells: only the steps above that name a `shell` may have one, and only that value; no other step has `shell`.
  - Job: `if: ${{ github.event_name == 'merge_group' || (!github.event.pull_request.draft && github.event.pull_request.head.repo.full_name == github.repository) }}`; `runs-on: ${{ (<predicate>) && '<placeholder_label>' || '<lanes.<id>.runs_on>' }}`; `timeout-minutes` equal to `lanes.<id>.timeout_minutes`; job `env` exactly `{CI_BASE_SHA: ${{ github.event.merge_group.base_sha }}}` plus `job_env` plus `lanes.<id>.env` (no overlapping keys; values compared literally); no job `permissions`; no `continue-on-error`, `defaults`, `working-directory`, `container`, `services`, `strategy`, `needs`, array `runs-on`, job `name` other than the job ID, or second checkout.
  - Workflow: triggers exactly `pull_request` (types `opened, synchronize, reopened, ready_for_review`) and `merge_group`; concurrency `ci-${{ github.event.pull_request.number || github.event.merge_group.head_sha }}`, cancel-in-progress; permissions exactly `contents: read`; no `defaults`.
  - With `--others`: no other `.yml`/`.yaml` file has a `merge_group` trigger or a job ID or `name` equal to a required check.
- [ ] **Step 1: Write failing tests.** `test-ci-queue.sh` runs both scripts with a fake `gh` in an empty working directory (placeholder) and a fixture checkout (group), with distinct base and candidate policies: match passes; four checks, wrong integration, wrong queue params, missing rule, two queue rules, missing `deletion`, missing `non_fast_forward`, missing `pull_request` rule, missing token, empty or unknown base SHA, missing base policy, missing or invalid candidate policy, unreadable rules, unreadable policy each fail; the rules endpoint path is asserted for `MQ_BASE_REF=refs/heads/main`. `test-mq.sh`: `shape_canonical_ok`, and one rejection each for job guard altered, PR-only guard, runner expression altered, placeholder not first, placeholder body differs from `placeholder.sh`, placeholder guard altered, standard step guard altered, group step guard altered, `Workflow contract` missing or not equal to `workflow_contract_run`, `Queue policy` env missing, task step renamed, task substituted, `ci-required` mapped away from `task ci`, `continue-on-error` (step, job), `defaults.run.shell` (workflow, job), `working-directory`, checkout `ref`/`repository`/`path`, second checkout, `container`, `services`, matrix, `needs`, array `runs-on`, job `name` differing from ID, concurrency key, extra trigger, `CI_BASE_SHA` missing, other workflow with `merge_group`, other workflow job ID `ci-required`, other workflow job `name: ci-native-windows`, `shell` on Placeholder, Workflow contract, Queue policy or Task, `env` on Task, an extra setup step, wrong Windows setup shell, extra job `env` key, job `permissions`, wrong timeout, wrong lane label, placeholder digest mismatch, `yq_misparses_on_key` (2). Shared mutation corpus: each rejection is a row of `testdata/mq/shape/mutations/spec.tsv` (a yq edit of the canonical workflow or the example policy, or a standalone file beside it where an edit cannot express the case) that `testdata/mq/shape/materialize.sh <outdir>` writes out; Task 10 runs the materializer in GridCast's validator tests, so both validators see identical inputs.
- [ ] **Step 2: Run** both test scripts; FAIL. **Step 3: Implement.** **Step 4: Run**; PASS.
- [ ] **Step 5: Commit** `feat(mq): policy contract, canonical CI scripts and shape check`.

### Task 3: `mq mode`

**Files:** Modify `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`; add scenarios.

**Interfaces:**
- Consumes: `mq shape`, the normalization rules and policy schema (Task 2).
- Produces: `mq mode [--repo R] [--base B]`. Step 1 for every repository (REST only): pin the target tip SHA and read the root tree at it, then `.github/` and `.github/workflows/` if present, then the text of each workflow file. Absence is proven only by a successful, untruncated parent-tree read; any failed or truncated read is `hold: indeterminate`. The target is **plain** when there is no active or pending policy, no workflow text containing `merge_group` anywhere and no backslash escape inside a quoted scalar (either sends the target to variant discovery, so scalar, quoted, flow-style and escaped triggers all count; plain repositories never need `yq` or GraphQL), and the effective rules for the target have no `merge_queue` rule; plain → `direct` without reading variables or ruleset details. The minimal plain path cannot see a variable-only signal, which is harmless because without a workflow placeholder the variable does nothing. `select-ci-asset.sh` uses the same discovery.
- Every other target is a **variant**; it needs `yq`, reads the policy at the pinned SHA (unreadable with a readable tree → indeterminate), effective rules with `ruleset_id`, details (`includes_parents=true`) and `bypass_actors` of contributing active rulesets only (field missing → indeterminate), repository settings (field missing → indeterminate), repository and organization variables (all pages), and runs `mq shape ci.yml --others .github/workflows` at the pinned SHA. Results:
  - workflow with `merge_group`, rule, or variable present but no active and no pending policy → `hold: policy` (adopted repository that lost its policy);
  - both policy files present → `hold: policy`;
  - pending policy only, no rule, variable absent, shape conforms, and the live ruleset equals the policy's `dormant_baseline` (recorded from live readback when PR 5 is written: the four contexts with their observed source pins, strict on, protections, the permitted legacy bypass, repository settings) → `direct variant` (dormant); pending policy with a rule or a variable → `hold: policy`;
  - active policy, rule present, variable exactly `on`, no org variable, everything matching → `queue`;
  - active policy, no rule, no variable, full direct policy reads back (strict on, seven checks from `15368`, protections, no bypass) → `direct variant`;
  - non-default target: rules and policy at that target; the placeholder predicate never fires there, so the variable is ignored; queue rule present → as for the default branch; no applicable rules at all → `direct` (the design keeps such targets direct); otherwise `direct variant` when the full direct policy reads back;
  - active policy, rule present and otherwise conforming (every contributing ruleset's `bypass_actors` readable and empty, settings matching), variable absent → `hold: transition` (the only forward readback the wizard accepts before setting the variable); a rule without variable that fails any of those → `hold: policy`; variable `on` without rule → `hold: unsafe`; any readable mismatch → `hold: policy`; wrong-case value or org variable → `hold: value`; any unreadable input → `hold: indeterminate`.
- Precedence when several rows apply: unreadable input (`indeterminate`) before any readable mismatch (`policy`), before `value`, before `unsafe`, before `transition`.
- [ ] **Step 1: Write failing tests:** `mode_plain_direct_minimal_reads` (asserts no variable, ruleset-detail, GraphQL or `yq` use), `mode_plain_no_github_dir`, `mode_plain_no_workflows_dir`, `mode_trigger_spellings_variant` (scalar `on: merge_group`, quoted, flow `on: [pull_request, merge_group]`), `mode_both_policy_files_policy`, `mode_pending_with_rule_policy`, `mode_pending_with_variable_policy`, `mode_dormant_baseline_mismatch_policy` (strictness, one context, bypass scope, ruleset absent: each), `mode_transition_with_bypass_policy`, `mode_transition_hidden_bypass_indeterminate`, `mode_transition_missing_active_file_policy`, `mode_non_default_target_with_variable_on`, `mode_precedence_unreadable_over_mismatch`, `mode_plain_masked_404_holds`, `mode_tree_truncated_holds`, `mode_policy_unreadable_tree_ok_holds`, `mode_adopted_policy_lost_policy` (workflow has `merge_group`, no policy, no rule, no variable → `hold: policy`), `mode_dormant_direct_variant`, `mode_queue_ok`, `mode_transition`, `mode_unsafe`, `mode_direct_variant_ok`, `mode_direct_variant_strict_off_policy`, `mode_direct_variant_four_checks_policy`, `mode_direct_variant_bypass_policy`, `mode_queue_four_checks_policy`, `mode_wrong_integration_policy`, `mode_queue_params_policy`, `mode_queue_strict_on_policy`, `mode_missing_deletion_policy`, `mode_missing_non_fast_forward_policy`, `mode_missing_pull_request_rule_policy`, `mode_two_queue_rules_policy`, `mode_forking_policy`, `mode_auto_merge_policy`, `mode_squash_only_policy`, `mode_inherited_bypass_policy`, `mode_inherited_bypass_hidden_indeterminate`, `mode_unrelated_bypass_ignored`, `mode_inherited_rule_later_page`, `mode_variable_later_page`, `mode_org_variable_later_page_value`, `mode_value_uppercase`, `mode_shape_drift_policy` (guard changed, lane removed, task substituted, validator step removed: each → policy), `mode_yq_missing_variant_indeterminate`, `mode_settings_field_missing_indeterminate`, `mode_rules_500_indeterminate`, `mode_non_default_target_direct`.
- [ ] **Step 2: Run**; FAIL. **Step 3: Implement** `mode_resolve`. **Step 4: Run**; PASS.
- [ ] **Step 5: Commit** `feat(mq): mode discovery against the approved policy`.

### Task 4: `mq evidence`

**Files:** Modify `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`; add scenarios from captured Phase 0 payloads.

**Interfaces:**
- Produces: `mq evidence <run-id> --attempt N --expect-sha SHA --expect-event pull_request|merge_group [--pr N --base-ref REF] [--repo R] [--policy FILE]` (`--pr` and `--base-ref` required for `pull_request`). The caller names the credited attempt; the command never picks the latest. Reads the run record and `/actions/runs/{id}/attempts/{N}/jobs`.
- Revision binding: for `merge_group`, the executed revision is the run's `head_sha` (the group commit) and the group base comes from the Q16 source. For `pull_request`, the run must belong to PR `--pr` targeting `--base-ref` in the current ready cycle (Q14, Q18 rule; never `pull_requests[0]` alone); its base SHA from that binding must be an ancestor of `head_sha` (head up to date, so the merge tree equals the head tree; the direct ruleset is strict). Policy sources: for `merge_group`, only the active file is accepted at both the group base and the executed revision (a pending-only group base → 15); for `pull_request`, required checks and rule comparison use the policy at the base (exactly one of active or pending; neither or both → 15 when proven, 20 when unreadable); workflow shape uses the policy at the executed revision, so a reviewed shape change verifies against its own candidate policy (the accepted `ci-required` residual). `--policy FILE` is allowed only when the base is proven to contain neither policy file (the PR 5 installation proof).
- Checks: the workflow at the executed revision passes `mq shape`; for each required check exactly one job, `success`, with exactly one step `Task` concluded `success` and step `Placeholder` concluded `skipped`; for `ci-required` on `merge_group`, steps `Workflow contract` and `Queue policy` concluded `success`. Failed or partial reads → 20; a complete mismatch → 15.
- [ ] **Step 1: Write failing tests:** `evidence_group_ok`, `evidence_direct_ok`, `evidence_dormant_change_no_override_ok`, `evidence_activation_rename_ok`, `evidence_group_pending_only_base_15`, `evidence_policy_override_refused_when_base_has_policy`, `evidence_shape_change_uses_candidate_policy`, `evidence_other_pr_same_head_15`, `evidence_former_target_15`, `evidence_prior_ready_cycle_15`, `evidence_incomplete_original_then_green_rerun_not_0`, `evidence_green_original_then_failed_rerun_0_for_credited`, `evidence_direct_head_behind_base_15`, `evidence_dormant_policy_override_ok`, `evidence_placeholder_only_15`, `evidence_skipped_job_15`, `evidence_task_missing_15`, `evidence_duplicate_task_15`, `evidence_masked_failure_15` (Q15 payload), `evidence_substituted_command_same_name_15`, `evidence_workflow_contract_missing_15`, `evidence_wrong_workflow_15`, `evidence_wrong_event_15`, `evidence_wrong_sha_15`, `evidence_credited_attempt_1_kept_after_attempt_2_fails`, `evidence_historical_policy_unchanged_by_later_edit`, `evidence_jobs_read_fails_20`, `evidence_jobs_not_yet_published_20`, `evidence_jobs_later_page`.
- [ ] **Step 2: Run**; FAIL. **Step 3: Implement.** **Step 4: Run**; PASS.
- [ ] **Step 5: Commit** `feat(mq): attempt-bound run evidence`.

### Task 5: `mq enqueue`, `mq wait`, `mq status`

**Files:** Modify `_shared/scripts/mq`, `_shared/scripts/test-mq.sh`; add scenarios (many from Phase 0 traces).

**Interfaces:**
- Consumes: Phase 0 "Decisions for `mq`"; `mode_resolve`; `mq evidence`.
- Handle: `mq1.` followed by unpadded base64url of compact JSON `{"v":1,"repo":"o/r","base":"main","pr":N,"head":"<sha>","entry":"<id>","enqueued_at":"<iso>","op":"<uuid>"}`.
- Input validation before any path or remote call: handle version and schema, `pr` a positive integer, `head` 40-hex, `op` a lowercase UUID; otherwise exit 2 with no state writes and no API calls.
- State: `${XDG_STATE_HOME:-$HOME/.local/state}/mq/v1/<sha256(repo)>/<pr>/<head>/` holding `intent-<op>.json` (immutable request inputs plus state `prepared` → `claimed` → `sending` → `accepted` | `failed:<exit>`, each written by temp file and `mv`), `claim-<op>/` (created with `mkdir`, atomic on both platforms; only its creator may write `sending`), the persisted pre-jump run snapshot, and `receipt-<sha256(handle)>.json`.
- Result file (`--result FILE`): `{"v":1,"command","op","exit","outcome","recovery","handle","position","detail","host","pid","at"}`, written by temp file and `mv` before exit. `recovery` is one of `none`, `resume` (transient read trouble: re-run the same command with the existing pacing), `escalate` (stable ambiguity: report once to Josh or the owning orchestrator with the evidence and wait for its recorded decision), `new-op` (definitive 12, 14 or 15: resolve the precondition, then use a fresh op ID).
- Status and receipt JSON (exact keys; source in brackets): `v`, `handle`, `op` [handle], `recovery` [as above], `pr`, `certified_head`, `entry`, `enqueued_at` [handle], `assessed_base` [intent, else null], `position`, `state` [GitHub, live entries], `group_base`, `group_sha`, `run_id`, `run_attempt`, `run_url`, `lanes` (`{name: conclusion}`), `landed_sha`, `outcome` [GitHub], `unavailable` (array of keys that are null because their source was not observable). Ancestry uses `gh api repos/{r}/compare/{landed}...{base}` (status `ahead` or `identical`), not the local checkout.
- `mq enqueue <pr> --op UUID --head SHA --assessed-base SHA --result FILE [--repo R] [--jump] [--retry-of HANDLE --infra-retry TEXT] [--readmit] [--resume]`. The caller generates the op ID and records it before launch (Task 8).
  1. Existing intent for this op: arguments differing from its recorded inputs → exit 2; `accepted` → rewrite the result and exit 0; `sending` → reconcile (step 8); `failed:<exit>` → that exit with `recovery: new-op`. No local intent with `--resume` (the op was launched elsewhere): read-only reconciliation (step 8); it never sends, because a missing intent cannot prove the op was unsent. Otherwise create `prepared` exclusively (`mkdir intent-<op>.lock` first; a process that loses that race re-reads the winner's intent and follows it); every later state write is made only by the holder of `claim-<op>/` and never moves a state backwards.
  2. Eligibility before any wait: PR open, same-repository head, base ref equal to the target, mode `queue`; otherwise 15 (or 20 for unreadable) with no sleeps. A completed full run on this head with `Placeholder` skipped → 15 with detail `re-ready` (the caller converts to draft and readies again).
  3. Wait (fake-clock aware) for the post-ready run of the current ready cycle on `--head` for the current target, per the Phase 0 ready-cycle rule, with all seven `Placeholder` steps `success`. Draft or no ready event for this head → 15; failed or cancelled → 15; still pending after 180 minutes → 20 with the run URL.
  4. Check the retry rule from fully paginated history since the head became current, in timeline order: first admission; `--readmit` after a `withdrawn` removal only; `--retry-of` + `--infra-retry` after exactly one failure-class removal with nothing admitted since; refuse a withdrawn retry and any second failure (15); any `indeterminate`-class or unattributable removal, or a failed history page → 20.
  5. With `--jump` (Josh-authorized only), snapshot the queue's running runs into the intent.
  6. Final reads, immediately before the claim: PR (head, draft, base ref, ready cycle), `mq mode`, target tip. Head changed → 12; draft or retargeted → 15; `hold: indeterminate` → 20; any other non-`queue` mode → 15; tip ≠ `--assessed-base` → 14 printing `base-moved <sha>`. All with zero mutations; 12, 14 and 15 are persisted as `failed:<exit>`, while 20 leaves the intent `prepared` so the same op can resume.
  7. `mkdir claim-<op>`; if it exists, exit 20 with `recovery: escalate` (another sender). Write `claimed`, then `sending`, then call `enqueuePullRequest(expectedHeadOid: --head, jump)` once. Definitive GraphQL refusals observed in Q13 (stale head → 12; not mergeable or policy → 15) are persisted as `failed:<exit>`.
  8. Response lost, or reconciling: accept the live entry only if the Phase 0 attribution rule ties it to this op; otherwise exit 20 leaving `sending`, with `recovery: resume` while reads fail and `escalate` once reads are complete but attribution is impossible. Never a second call.
  9. Write `accepted` and the result; with `--jump`, cancel only snapshot runs that meet the obsolescence evidence, retrying for at most 30 minutes, then record the remaining run IDs in the result `detail` for the owner; admission success does not depend on cleanup; exit 0.
- `mq wait <handle> [--result FILE]`: one watcher per entry: it creates `wait-<sha256(entry)>/` with `mkdir` holding host and PID, and exits 20 `escalate` if a live watcher already holds it (a dead PID on the same host is replaced); this guards one host only, so a second host starts a watcher for the entry only after the coordinator records the transfer of watcher ownership by entry ID from the first; it polls every 120 s with the Global Constraints backoff and cutoff; never blocks in `gh run watch`; reads all pages of runs and timeline. Within one live entry, a replacement group run makes the earlier run obsolete: cancel that exact run ID once the obsolescence evidence holds, logging cleanup failure on its own stderr line. The credited attempt comes only from the Q17 attribution rule, using attempt-scoped metadata (`/attempts/{n}` run record and jobs), never from the order in which the watcher observed completions. Outcomes: removal reasons map by the reason table (`removed` 10, `withdrawn` 16, unknown 20); closed 11; head pushed 12; `merged` (0) only when the merge is attributed to this entry, the credited run's `head_sha` equals the group SHA equals the PR's `mergeCommit.oid`, `mq evidence <run> --attempt <credited> --expect-sha <group sha> --expect-event merge_group` is 0, and the landed SHA is reachable from the target branch; the credited attempt follows the Q17 rule; evidence 20 keeps polling until the cutoff (20, `recovery: resume`); evidence 15, group SHA ≠ landed SHA, or a merge unattributable after complete reads → 13; an unknown removal reason → 20 `escalate`; a local tooling failure → 2. On 10, 16, 11, 12, cancel surviving runs only where Phase 0 shows GitHub leaves them running.
- `mq status [--repo R] [--attempt HANDLE]`: queue table plus active `merge_group` runs not matched to a live entry by run and entry (not by ref state); with `--attempt`, the status JSON above.
- [ ] **Step 1: Write failing tests:** `handle_malformed_2_no_calls` (bad version, schema, PR, head, op: each), `enqueue_ineligible_no_sleep` (closed, cross-repo, wrong target, non-queue: each), `enqueue_full_run_without_placeholders_re_ready_15`, `enqueue_synchronize_while_ready_per_q18`, `enqueue_two_senders_one_mutation` (both platforms; the loser is delayed after its absence read and replay still returns the winner's handle), `enqueue_claim_exists_escalate`, `enqueue_14_persisted_new_op_required`, `enqueue_replay_changed_assessed_base_2`, `enqueue_stale_head_refusal_12_persisted`, `enqueue_policy_refusal_15_persisted`, `enqueue_resume_second_host_never_sends`, `enqueue_jump_cleanup_bounded`, `enqueue_jump_cleanup_interrupted_resumes_from_snapshot`, `wait_group_sha_differs_from_landed_13`, `wait_second_watcher_refused`, `wait_dead_watcher_replaced`, `wait_outage_recovery_resume`, `wait_unattributable_after_complete_reads_escalate`, `wait_tooling_failure_2`, `enqueue_waits_post_ready`, `enqueue_old_green_from_previous_cycle_ignored`, `enqueue_no_ready_event_15`, `enqueue_convert_to_draft_during_wait_15`, `enqueue_retarget_during_wait_15`, `enqueue_head_push_during_wait_12`, `enqueue_target_change_during_history_read_15`, `enqueue_ready_change_during_jump_snapshot_15`, `enqueue_base_move_during_final_read_14_zero_mutations`, `enqueue_base_move_after_green_14_zero_mutations`, `enqueue_mode_indeterminate_20_zero_mutations`, `enqueue_mode_policy_15`, `enqueue_placeholder_failed_15`, `enqueue_placeholder_cancelled_15`, `enqueue_pending_180_min_20`, `enqueue_cross_repo_15`, `enqueue_expected_head_oid_sent`, `enqueue_result_file_written`, `enqueue_lost_response_attributable_0`, `enqueue_lost_response_competing_20_one_mutation`, `enqueue_killed_after_prepared_resume_same_host_one_mutation`, `enqueue_killed_after_sending_accepted_remotely_resume_second_host_one_mutation` (0 when attributable, else 20), `enqueue_killed_after_result_resume_returns_handle`, `retry_after_failure_ok`, `retry_second_failure_15_empty_state`, `retry_withdrawn_retry_15`, `retry_readmit_after_withdrawal`, `retry_unknown_reason_20`, `retry_history_later_page`, `retry_history_page_fails_20`, `retry_backdated_commit_uses_timeline_order`, `jump_cancels_only_proven_obsolete`, `wait_merged_verified`, `wait_A_removed_B_merged_same_head` (A → 10 or 16, B → 0), `wait_receipt_free_second_host`, `wait_merged_evidence_outage_then_recovers` (20, then 0 on resume), `wait_credited_attempt_kept_after_rerun`, `wait_merged_placeholder_only_13`, `wait_merged_wrong_sha_13`, `wait_withdrawn_16`, `wait_unknown_reason_20`, `wait_closed_11_cancels_surviving`, `wait_head_pushed_12`, `wait_mode_change_keeps_following`, `wait_live_rebuild_cancels_old_run`, `wait_cancel_failure_keeps_outcome`, `wait_run_later_page`, `wait_run_page_fails_20_no_cancel`, `wait_backoff_caps_600`, `wait_outage_30_min_20`, `wait_result_file_written`, `wait_resolved_returns_recorded`, `handle_roundtrip_opaque_ids`, `status_empty_state_live_removed_merged_ambiguous`, `status_live_entry_later_page`, `status_ancestry_from_unrelated_dir`, `status_unavailable_fields_listed`.
- [ ] **Step 2: Run**; FAIL. **Step 3: Implement.** **Step 4: Run**; PASS on both platforms; `bash -n` and `shellcheck` clean on `mq`, `test-mq.sh` and `_shared/ci-queue/*.sh`.
- [ ] **Step 5: Commit** `feat(mq): enqueue, wait and status with resumable operations`.

### Task 6: Install path and README

**Files:** Modify `scripts/test-install-skills.sh`, `README.md`.

- [ ] **Step 1: Write the failing check:** the installer test copies the tracked `_shared/scripts/mq` with its git mode into the temporary source tree, asserts `git ls-tree HEAD -- _shared/scripts/mq` shows `100755`, and invokes `mq --help` through `~/.agents/skills/_shared/scripts/mq` and `~/.claude/skills/_shared/scripts/mq`; with the executable bit removed the test fails.
- [ ] **Step 2: Run** `bash scripts/test-install-skills.sh`; FAIL; make it pass; PASS.
- [ ] **Step 3: Update README:** layout lines for `_shared/scripts/` and `_shared/ci-queue/`; shared helpers are called as `<skill-base-dir>/../_shared/scripts/<name>`; `test-mq.sh` and `test-ci-queue.sh` under "Tests" (manual, macOS bash 3.2 and Linux).
- [ ] **Step 4: Commit** `docs: shared mq helper install and tests`.

### PR 1 implementation rulings

Rulings made while implementing PR 1 that change an interface this plan states, or that `mq`'s comments cite as `R#`. Where a ruling and the text above differ, the ruling holds.

- R1: the canonical concurrency group is `ci-${{ github.event.pull_request.number || github.event.merge_group.head_sha }}` with `cancel-in-progress: true` (decision 7); a `github.ref` key is a shape deviation.
- R3: ready cycle. Candidate post-ready runs are `ci.yml` `pull_request` runs on the certified head, from the PR's head ref in this repository, created after a `ReadyForReviewEvent` that follows the latest `BaseRefChangedEvent`, the latest `ConvertToDraftEvent` and the event that made the head current, in timeline order. No such ready event → 15; more than one candidate run, or another open PR with the same head ref and SHA → 20 `escalate`. The runs API `pull_requests` field is never used.
- R4: for `--expect-event pull_request`, the PR binding is R3's rule applied to `--pr`; the base SHA is the merged PR's `mergeCommit` single parent, else the live tip of `--base-ref`, and it must be an ancestor of the run's `head_sha` (compare `ahead` or `identical`); any unreadable piece → 20.
- R5: a lost or unrecognised enqueue response is never adopted by entry head or time; the only proof of ownership is the successful response, persisted in the intent before `accepted`; whichever process resumes the op completes a persisted response.
- R6: `mq enqueue` reads `autoMergeRequest` at eligibility and in the final reads: armed → 15 `armed`; unreadable → 20.
- R11: every command treats a 403 as unreadable (20 or `hold: indeterminate`), never as an answer.
- R14: policy version 1 has `job_env` (name → value exactly as written in the workflow) and optional `lanes.<id>.env`; a lane's job `env` must equal `{CI_BASE_SHA}` plus `job_env` plus `lanes.<id>.env`, no overlapping keys, values compared literally.
- R15: Windows setup steps use `shell: powershell`; `pwsh` is the "wrong Windows setup shell" deviation.
- R16: the mutation corpus is `testdata/mq/shape/mutations/spec.tsv` (one row per mutation: name, kind, yq expression, expected deviation prefix) plus standalone files only where an expression cannot express the case; `testdata/mq/shape/materialize.sh <outdir>` writes the files at test time, and Task 10 runs it. Rows of kind `invalid-policy` and `invalid-pair` write `<name>.invalid.policy.json` (a pair also writes `<name>.yml`, checked with it), which both validators must reject as an invalid version-1 policy (mq shape exit 2).
- R17: the Placeholder bootstrap (fetch the base SHA's vendored `scripts/ci-queue-policy.sh`, run `placeholder`) is ratified; the vendored copy's bytes are owned by Task 7's audit and Task 10's validator.
- R18: the version-1 schema pins the global-constraint constants (squash, `ALLGREEN`, the queue numbers, `check_integration_id` 15368, `allowed_merge_methods` exactly `["squash"]`).
- R23: no hand-written YAML scanner: a workflow file holding a literal `merge_group` is a variant; otherwise a file with any backslash is parsed with yq and its parsed `on` is checked; without yq that is `hold: indeterminate`.
- R24: the schema pins top-level `bypass_actors` to `[]`; `dormant_baseline.bypass_actors` may record the legacy bypass.
- R25: an absent `integration_id` on a live required check means "no source pin" (readable) everywhere; a present one that is neither null nor a number is unreadable.
- R26: the schema also pins `queue_mode` strict false, `direct_mode` strict true, and `protections` ⊇ `deletion`, `non_fast_forward`, `pull_request`.
- R27: ready-cycle ordering is timeline order; a backdated `PullRequestCommit` is an accepted risk.
- R28: there is no "unexpected job → 15" rule in evidence: a lane a policy change adds is verified by shape against the executed revision's policy, and the required checks against the base policy.
- R31: evidence keeps the run-level `conclusion: success` check; a lane-adding policy entry whose added lane fails yields 13 in `mq wait`.
- R32: the receipt is `mq`'s private per-attempt state; the exact-key document is the status JSON.
- R33: for `pull_request` evidence, rule comparison is `mq mode`'s direct-mode check, which the caller runs before a direct merge; evidence does not read rules.
- R34: a prior attempt removed by a close stays 20 `escalate`; the owner readmits a reopened PR natively.
- R35: candidate post-ready runs accept `created_at` equal to the ready event's second (one-second timestamps).
- R36: decision 1 governs attempt identity after an owner promotion: the old handle's `mq wait` returns 16 only if a poll falls between the dequeue and the readmission, otherwise 20 `escalate` (PR 3, Task 8: stop the old watcher or expect it).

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
- The audit's self-hosted cache rule classifies both literal alternatives of the canonical runner expression; if either selects a self-hosted label, the cache rule applies.
- `references/migration.md` is the authoritative owner procedure, implemented by the reviewed wizard `scripts/queue-switch-wizard.sh` (Task 11):
  - **Forward (first activation):** on the production target, prerequisites met (qualification report merged, participants confirmed; on a scratch target, Josh's approved matrix replaces them); token holder stops granting turns, confirms the last turn, its post-ready CI and its merge have drained, then records the hold-start SHA; policy activation PR merges; queue ruleset applied (readback `hold: transition`); armed requests cancelled (readback); `MERGE_QUEUE=on` (readback `queue`); immediately before admitting the canary, re-read armed requests, queue entries and their history, group runs and `main` since the hold-start SHA, and route anything unexpected to Josh with the hold kept; canary. **Reactivation after a rollback:** the active file is already present, so the same flow without the activation PR, with a new hold-start SHA, and only the canary commit allowed. **Abort** before the forward ruleset write (activation merged, rule not applied): Josh either continues forward or reverts the activation by a direct-mode PR that renames the file back; readback `direct variant` (dormant).
  - **Rollback:** Josh announces the direct-turn owner and the request channel (a message to that owner's session; an agent that cannot reach it asks Josh, who relays), deletes the variable (readback `hold: transition`); while the queue rule stays, dequeue every entry, cancel every active `merge_group` run found by run and entry, cancel PR runs started while the variable was on, cancel each armed request with the Q11 method and read it back, and write the durable inventory (PR, head, base, author session, placeholder results, armed request) to the wizard's inventory file; return each listed ready head to draft; immediately before rule removal, re-read armed requests, entries, active group runs, placeholder-capable PR runs and ready heads, and stop with the rule and hold in place on any incomplete or non-empty read; one ruleset write removes the queue rule and restores strict checking, the seven pinned checks and no bypass, read back as `direct variant`; the turn owner then grants turns one at a time, and each PR's own session reassesses its base, certifies and re-readies in its turn.
  - **Unexpected rule loss (`hold: unsafe`):** hold admissions; restore the approved queue rule; inspect `main` from the last known-good SHA for direct merges; placeholders that started after the loss failed, but placeholder results that went green before it survive and can satisfy a direct merge, so list every open ready head with green placeholder results and return it to draft as in rollback.
  - **Policy change** (rules-only or workflow-shape; a shape change updates `workflow_contract_run`, `placeholder_sha256` or `lanes` together with the workflow): hold and drain; land the policy change as the sole queue entry (the group's base policy and the live rules are still the old ones, so it passes); Josh applies the matching ruleset; the entry's receipt verifies shape against its own candidate policy and checks against the old base policy (Task 4), so it reaches `merged`; release after `mq mode` reads `queue`. A change the old required checks cannot pass goes through rollback to direct, the change, then forward.
- [ ] **Step 1: Write failing fixtures** in `test-skill.sh`: cache rule — removing only `cache: false` from setup-go, and separately adding a cache action, in the variant asset each give exit 3 with `CI-CACHE`; the variant asset passes `mq shape` with a filled-in policy; the template policy's placeholder `workflow_contract_run` fails the audit; a vendored `ci-queue-policy.sh` that differs from `policy.sh` fails; `select-ci-asset.sh` picks the variant for active policy, pending policy and `merge_group` workflow, and `ci.yml` otherwise; each Task 2 rejection through the audit; audit of checkout B from checkout A, live (fake `gh`) and fixture modes, for strict-on direct, strict-off queue, policy disagreement (exit 3), indeterminate live read (exit 2) and missing `mq` (exit 2); direct fixtures unchanged; classifier with non-`main` default, with and without symbolic remote HEAD, and with `CI_BASE_SHA`.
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
  - Run `<skill-base-dir>/../_shared/scripts/mq mode --base <target>` before certifying, before readying, and (direct paths) again immediately before the merge command, applying the evidence rule of the mode read last.
  - Initial assessed base, before queue certification: pin the live target tip, compare it with the base the review covered, record `git merge-tree --write-tree <pinned live tip> <head>` and the contract decision for the commits between the reviewed base and the tip; when the merge is clean and no intervening commit changes the contract, keep the head and use the pinned tip as `--assessed-base`; otherwise follow the existing base-update and review path. `queue` → queue path; `direct` → today's direct path; `direct variant` → direct path, and before merging, `mq evidence <post-ready run> --attempt <the attempt whose success the agent observed> --expect-sha <head> --expect-event pull_request --pr <pr> --base-ref <target>` must exit 0 (15 → treat as a failed run; 20 → re-read after the next watcher wake); `hold` → stop and report the line; exit 2 or `mq` missing → stop and report (no fallback to the old text).
  - Choosing the PR body: when creating a PR whose issue closure depends on a receipt (architecture slice children; any issue a caller closes only after verification), use `Refs #N` in queue and `direct variant` modes. Before `mq enqueue`, read `closingIssuesReferences`; for each such issue edit the body to `Refs #N` and re-read until the list no longer contains it.
  - Before launching `mq enqueue`, generate an op ID and record owner, PR, head, op ID, host and result-file path in coordinator state (or the thread for a standalone session). Launch it as the single background command `echo $$ > <file>.pid; mq enqueue <pr> --op <id> … --result <file> > /dev/null 2>&1; rc=$?; echo "mq enqueue finished, exit $rc"; exit $rc` (the same wrapper for `mq wait`); a watcher that ends without a result file is resumed by the same op or handle once `<file>.pid` names a process that is gone. Exact admission arguments: first admission `--op --head --assessed-base --result`; infrastructure retry adds `--retry-of <handle> --infra-retry "<diagnosis>"`; readmission after a withdrawal adds `--readmit` and only when Josh asked for it; `--jump` only when Josh asked for it. On wake read the result file (missing or stale: check that the recorded PID is gone before re-running with the same op) and act on `recovery`: 0 → record the handle and start the one `mq wait` watcher the same way; 12 → head assessment and certification; 14 → base assessment (pinned conflict check, review decision, new `--assessed-base`); 15 → report the refused precondition (`re-ready` detail: convert to draft and ready again), then a fresh op; 20 → `resume`: re-run with the same `--op` (adding `--resume` on another host), `escalate`: report once and wait for the recorded decision; 2 → stop and report.
  - `mq wait` outcomes: 0 → closure receipt; 10 → diagnose (product failure returns to draft and review; one infrastructure retry with `--retry-of`; conflict or group-base failure → certification-phase base update); 16 → wait for Josh; 11 → attempt ends, no merge closure; 12 → certification for the new head; 13 → stop, child issues and frontiers untouched, report; 20 → `resume`: read `mq status --attempt` and restart one watcher; `escalate`: report once and wait; 2 → stop and report.
  - Direct-mode merge turns: in GridCast direct operation (and existing coordinator-managed arrangements) merges stay one at a time under the turn owner Josh names, requested through the channel in his rollback announcement; a standalone repository without a coordinator needs no turn.
  - Closure receipt: queue mode `merged` status JSON (handle, landed SHA, run URL); direct mode today's evidence plus, for `direct variant`, the `mq evidence` result. Journal, deferred-finding revalidation, child closure, frontier advancement and tracker updates require it.
- Skill edits: `planit` steps 3–6 and `loop-review-merge` steps 3–4 point to `#merge-path`; `implement-architecture-slice` Step 3 chooses the body by the rule above, Step 4 re-checks the frontier prediction immediately before enqueue and separates certified head from landed SHA, Step 5 cites the receipt; `architecture-handoff` line 34 names "the review loop's merge path for the repository's mode"; orchestrator: in queue mode workers ready, enqueue and wait themselves; the coordinator sequences dependent and frontier-coupled slices, records each worker's op ID, result locator and handle as soon as known, never starts a second waiter for one op, reads `mq status --attempt` (or the result file) before redispatch, keeps serializing journal, tracker and shared-status writes, and keeps the serialized turn in direct mode.
- [ ] **Step 1: Write the execution traces** as a checklist in the PR description: (a) queue-mode slice from Step 3 to Step 5 with distinct feature and landed SHAs; (b) the same slice killed after `mq enqueue` wrote `sending`, resumed by another worker on another host from coordinator state; (c) standalone `planit` PR in a personal repository (plain direct, no turn, no `yq`); (d) GridCast fallback merge in `direct variant` by a worker that cannot reach the turn owner directly; (e) a slice whose draft was opened under the old direct-mode template with `Closes #child`, converted before enqueue, ending in `mq wait` 13 with the child still open; (f) two workers completing at once, with serialized tracker writes; (g) `mq mode` exit 2 and `hold: indeterminate` during enqueue; (h) a clean intervening merge and a conflicting one before queue certification; (i) a valid infrastructure retry and a Josh-requested readmission with their exact arguments; (j) a watcher that outlived its parent session; (k) mode flips to `queue` after valid direct CI: zero merge commands. For each, every instruction followed is reachable by a positive link from the entry skill.
- [ ] **Step 2: Edit** the files to the content above.
- [ ] **Step 3: Walk each trace** against the edited text and record the path taken; run `bash standardize-github-ci/scripts/test-skill.sh` and `git diff --check`.
- [ ] **Step 4: Commit** `docs(review-loop): queue and direct merge paths with one caller contract` so every participating host can fetch and pin the exact candidate SHA.
- [ ] **Step 5: Host readiness before merge:** on each participating host, first verify the published helper baseline by pulling the skills checkout at PR 1's merge, running `scripts/install-skills.sh --check`, running `mq mode --repo the-sarge/skills` (must print `direct`), running the `yq` capability probe, and running `mq shape` plus the variant reads of `mq mode` against a pinned GridCast candidate tree (PR 5's head) with that host's own credentials. Separately, for pre-merge candidate readiness, install from a durable checkout pinned to the committed Task 8 candidate SHA (Step 4) into an isolated target and exercise a merge-capable skill in Codex, Claude Code, and Antigravity on each participating host, recording each harness's actual skill root, candidate SHA (must match the revision being verified), loaded `_shared/REVIEW-LOOP.md#merge-path` instructions, and resolved `_shared/scripts/mq` helper (repeating readiness if relevant candidate content changes, and retaining the subsequent published-installation checks in Tasks 9 and 13 after PR 3 merges). A host or harness that fails is fixed first; PR 3 merges only after every participating host and harness passes, and before PR 5 merges.

PR 3 ends here.

---

## PR 4 (dotfiles): watcher rule

Branch `claude/mq-watcher-rule` in `the-sarge/dotfiles`. Depends on PR 3 merged (it links the published `#merge-path` anchor).

### Task 9: Mode-aware watcher rule

**Files:** Modify `agents/.agents/AGENTS.md` line 32 (the Claude and Codex paths are symlinks to it).

Required content: in queue mode the background commands are the review loop's `mq enqueue` and `mq wait` procedures (link `#merge-path`), with their status-preserving wrappers; PR-check inspection, the base-stability condition and the merge command apply to direct mode only; "merge only when the review loop's conditions hold" stays; auto-merge is never authorized.

- [ ] **Step 1: Edit.** **Step 2:** on each participating host record the resolved instruction file, installed skills root, and effective GitHub account each harness (Codex, Claude Code, Antigravity, and any other active harness such as Grok) actually loads, compare them against the watcher rule and Phase 0 credential coverage (correcting instruction routing only if the rule is missing and repeating relevant readability checks only for any uncovered identity), confirm each resolves to the edited rule and shared skills, and follow the `#merge-path` link to the published installed skills text. **Step 3: Commit** `agents: mode-aware CI watcher rule`.

PR 4 ends here.

---

## PR 5 (gridcast): dormant workflow variant and validator

Branch `claude/merge-queue-variant` in `GridCastIO/gridcast`. Merges in direct mode under today's token protocol. It installs the policy only as `.github/merge-queue.pending.json`, so `mq mode` reports `direct variant` (dormant) and today's ruleset stays valid. Reconcile `required_checks`, `lanes`, and `dormant_baseline` against GridCast's Phase 4 fast `ci-required` pre-merge gate (`GridCastIO/gridcast#2826`) and Phase 5 observations, preserve asynchronous post-merge `main-ci.yml`, and integrate red-trunk health handling for already-enqueued entries and authorized fixes or reverts (`_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in`). ADR 0051: no Transfer-path effect.

### Task 10: Variant workflow, validator, vendored scripts and pending policy, in one commit

**Files:**
- Modify: `.github/workflows/ci.yml` (canonical shape, Task 2)
- Modify: `scripts/ci-workflow-contract/main.go` (`validateCI`, `requireStandardSteps`, `requireToolchainBaseline`, an all-workflow scan of `.github/workflows/*.y{a,}ml` for `merge_group` and reserved check identities; add `Defaults`, `Container`, `Services` to `job`, `Defaults` to `workflow`, `WorkingDirectory` to `step`)
- Test: `scripts/ci-workflow-contract/main_test.go` (`TestMergeQueueVariantShape`; new cases in `TestContractRejectsStructuralRegressions`)
- Create: `scripts/ci-queue-policy.sh` (verbatim `_shared/ci-queue/policy.sh`), `scripts/ci-queue-placeholder.sh` (verbatim `placeholder.sh`, the source the inline step body must equal), `scripts/ci-queue-policy_test.sh` (the Task 2 `test-ci-queue.sh` cases, ported), `.github/merge-queue.pending.json` (GridCast values; `workflow_contract_run` exactly `go -C scripts/ci-workflow-contract run . "$GITHUB_WORKSPACE"`; `dormant_baseline` copied from a live ruleset readback taken when the PR is written)
- Modify: `Taskfile.yml` (`workflow-check` runs `ci-queue-policy_test.sh`), `docs/LOCAL-VALIDATION.md` "Hosted CI"

**Interfaces:**
- Validator constants mirror Task 2: `placeholderPredicate`, `placeholderLabel`, `placeholderRun` (equal to `scripts/ci-queue-placeholder.sh` minus shebang; a test compares them), `workflowContractRun`, `groupPolicyRun = "./scripts/ci-queue-policy.sh group"`. `requireToolchainBaseline` accepts the version step with the canonical guard and keeps its checks for other workflows. Existing `contents: read`, shell, `continue-on-error`, strategy and `needs` checks are reused. The validator also requires exactly one of `.github/merge-queue.json` and `.github/merge-queue.pending.json`, each parsing as version 1.
- The legacy shape is rejected from this commit on.
- [ ] **Step 1: Write failing tests:** variant accepted; each file of the shared mutation corpus (materialized by `materialize.sh` from the skills repository at a pinned SHA) rejected; a fifth workflow with `merge_group`, a reserved job ID and a reserved display name each rejected; `requireToolchainBaseline` with an unguarded or wrongly guarded version step rejected; no policy file, both policy files, invalid policy each rejected; inline placeholder body equals `ci-queue-placeholder.sh`; `ci-queue-policy_test.sh` includes the placeholder run in an empty directory.
- [ ] **Step 2: Run** `./scripts/ci-workflow-contract_test.sh`; FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `./scripts/ci-workflow-contract_test.sh`, `bash scripts/ci-queue-policy_test.sh`, `task workflow-check`, `env -u MERGE_QUEUE task ci`; PASS. Cross-check from the skills checkout: `mq shape .github/workflows/ci.yml --policy .github/merge-queue.pending.json --others .github/workflows` exits 0; `cmp scripts/ci-queue-policy.sh <skills>/_shared/ci-queue/policy.sh`; run the literal `workflow_contract_run` with `GITHUB_WORKSPACE` set to a clean copy (exit 0) and to a copy with one lane's guard altered (exit non-zero with that lane named).
- [ ] **Step 5: Commit** `ci: dormant merge-queue workflow variant with validator and policy checks`.

PR 5 ends here. Its post-ready run must pass `mq evidence <run> --attempt <observed> --expect-sha <head> --expect-event pull_request --pr <PR 5 number> --base-ref main --policy .github/merge-queue.pending.json` with `MERGE_QUEUE` unset, proving a real `ci-required` `Task` step (derived from the reconciled policy; asynchronous post-merge `main-ci.yml` results remain separate and never substitute for pre-merge evidence). After merge, `mq mode --repo GridCastIO/gridcast` must print `direct variant`.

---

## Phase 6: GARM qualification

### Task 11: Build the owner wizard

**Files:** Create `standardize-github-ci/scripts/queue-switch-wizard.sh` with the `wizard` skill on branch `claude/mq-switch-wizard` (own skills PR, reviewed and merged before Task 12), implementing `references/migration.md`; it prints its own skills revision on start. Inventories are posted as JSON comments on a GridCast issue titled "Merge queue switch log" (private, durable, readable from any host); each inventory comment records repository, target, switch operation ID, hold-start SHA and wizard revision; the wizard resumes only from the comment matching the operation ID it is given, after re-reading live state.

- [ ] **Step 1: Generate** the forward, rollback, rule-loss and policy-change flows from `migration.md`, each step followed by its `mq mode`/`mq status` readback; resumable from the last completed step on any host that has the inventory file.
- [ ] **Step 2: Dry-run** against recorded Phase 0 payloads and GridCast-shaped fixtures; interrupt after inventory capture and resume on a second host from the issue log, checking the wizard revision, inventory identity and live readback before the next owner write; a newer unrelated inventory comment must be ignored.
- [ ] **Step 3: Review and merge** the wizard PR. Qualification and production use the merged revision.

### Task 12: Qualify on a scratch copy of GridCast

**Files:** Create (branch `claude/mq-qualification-results`, own docs PR) `docs/superpowers/specs/2026-12-10-merge-queue-qualification.md` plus redacted traces.

- [ ] **Step 1: Owner actions** for the scratch repository, pool windows, xlarge coordination and the fork case; job-minute estimate from the matrix.
- [ ] **Step 2: Build the scratch tree** as a full copy of GridCast's `main` at the commit that merged PR 5 (every workflow, script, Taskfile and file the validator reads), left dormant (pending policy) so the rehearsals start from the same checkpoint as production; replace only the body of the policy-declared pre-merge Taskfile target (`ci-required` / `task ci`, derived from `.github/merge-queue.pending.json`) with an inert script that prints `git rev-parse HEAD` and exits or sleeps per `ctl.json`, and install the owner-approved controlled post-merge health fixture (or sanitized `main-ci.yml`) per the approved qualification matrix with its isolation checks and budgeted job-minutes. No production secrets copied. Record the commit.
- [ ] **Step 3: Green baseline:** run the wizard's first forward activation on the scratch target, then one code PR through the queue; `ci-required`'s printed SHA equals the group SHA and the landed SHA; mandatory `Workflow contract` and `Queue policy` steps succeed; `mq wait` → 0 (asynchronous post-merge results remain separate and never substitute for pre-merge evidence).
- [ ] **Step 4: Negative matrix,** each with its expected failing mechanism (validator diagnostic, policy line, ruleset block, or `mq` evidence/mode check) recorded and `main` unchanged: docs-only group with a malformed lane (the `Workflow contract` step fails with the validator's message); skipped lane; removed task; masked failure; shell override; renamed task step; same-name check from a second workflow; same-name commit status from another integration; queue ruleset with both switches on (`merge_queue` rule and `MERGE_QUEUE=on`) and a drifted required-check set (such as an unexpected extra required check), via `mq` (expected: helper policy hold) and via native admission (expected: placeholder or `Queue policy` group failure); single-gate ruleset drift (a) before `Queue policy` runs in `ci-required` (expected detection: `Queue policy` step fails the group run) and (b) after `Queue policy` passes while `ci-required`'s `Task` step is still running via `ctl.json` sleep (recording GitHub's merge decision and `mq evidence` / `mq mode` detection); candidate deleting the policy file; placeholder-only head at each step of both switch procedures including an interrupted step; armed "Merge when ready" on a full-check head with no live entry; retarget; fork-origin fixture per Josh's decision.
- [ ] **Step 5: Behaviour, capacity, and cross-harness concurrency:** jump on new and waiting entries; withdrawal before and during a run, including a run held pending for at most 15 minutes then cancelled; live-ref orphan; `mq wait` resumed from a handle on a second host with no state; an enqueue killed after `sending` and resumed on a second host; **mandatory pre-cutover concurrent submissions from independent harnesses (at least two of Codex, Claude Code, and Antigravity, covering both standalone and orchestrator-managed worker protocols) admitted, serialized by GitHub, landed, and reconciled without any harness-local coordinator, inter-session messaging, or human message relay** (while Criterion 4 independently requires actual loading evidence in all three named harnesses); **red-trunk recovery rehearsal using the owner-approved controlled post-merge health fixture** transitioning trunk health to `red` and to `unknown` while unrelated entries are already queued, proving unrelated queued work cannot land during `red` or `unknown` health, an authorized repair or revert proceeds under `_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in`, ordinary queue processing resumes once health permits, and the qualification report records each health transition and entry outcome; ready-to-last-placeholder latency with real lanes busy on the container pool; `gh` and `jq` on the container and xlarge images; label-to-pool mapping and runner start time per pool.
- [ ] **Step 6: Rehearse the wizard** live: forward with the hold-start SHA, the activation commit and a canary (and a second case where one extra commit lands, which must stop release); an abort after activation and before the forward ruleset write; a forward–rollback–reactivation cycle with an extra commit injected in each forward case; rollback with a conflicting ready head, an empty queue with a live-ref run, an armed request without a live entry, an interrupted inventory read, and two drafts returned to direct one at a time through the turn owner; rule loss with a previously green head and a newly run placeholder; a policy change interrupted between the policy merge and the ruleset write, resumed from another host. Rollback starts zero replacement full runs.
- [ ] **Step 7: Report** pass/fail per case to Josh. Any observed safety consequence of late ruleset drift goes to Josh before cutover. Delete the scratch repository, remove temporary pool access, and confirm the GARM instance list shows no scratch runner.
- [ ] **Step 8: Commit** the report and redacted traces, open the docs PR, run its review loop, merge it. Every mandatory case passing (and the fork case run or accepted by Josh) and the merged report are prerequisites for Task 14.

---

## Phase 7: Cutover

### Task 13: Refresh participants

- [ ] **Step 1:** on each participating host: update the skills checkout, `scripts/install-skills.sh --apply`, then `--check --expect-ref <skills sha>`; pull dotfiles; verify that Codex, Claude Code, and Antigravity each load the updated shared instructions, watcher rule, and `_shared/scripts/mq` helper.
- [ ] **Step 2:** rewrite or retire the Claude memory notes listed in the design.
- [ ] **Step 3:** list open PRs targeting GridCast `main` whose `closingIssuesReferences` include receipt-dependent issues; convert each to `Refs #N` and re-read.
- [ ] **Step 4:** each active orchestrator, worker and one-off session confirms in its own thread that it has the queue path; the WB-G3 token holder keeps the list. All confirmations are a prerequisite for Task 14.

### Task 14: Policy activation PR (inside the hold)

- [ ] **Step 1:** after Tasks 12 and 13 are complete, the token holder stops granting turns, confirms the last turn has drained (post-ready CI finished, merge done or abandoned) and records the hold-start SHA; then open a PR that only renames `.github/merge-queue.pending.json` to `.github/merge-queue.json`; run its loop; the token holder merges it in direct mode. `mq mode` then reports `hold: policy` (the old ruleset fails the direct-variant readback), expected inside the hold.

### Task 15: Switch, canary and release

- [ ] **Step 1: Josh runs the wizard's forward flow:** queue ruleset (readback `hold: transition`); armed-request check and cancellation; `MERGE_QUEUE=on` (readback `queue`).
- [ ] **Step 2: Canary:** immediately before admission, the wizard's pre-canary read (armed requests, entries and their history, group runs, `main` since the hold-start SHA) must be clean; then one representative code PR through the queue path (preserving the single-canary hold and release sequence in `standardize-github-ci/references/migration.md`). Release requires `mq wait` 0 with a real `ci-required` `Task` step plus successful `Workflow contract` and `Queue policy` steps on the landed group SHA (keeping asynchronous post-merge `main-ci.yml` validation separate), and `main` since the hold-start SHA containing exactly the activation commit and then the canary commit, with no other entry or group run; anything else is a cutover exception for Josh.
- [ ] **Step 3: Release and cross-harness verification:** the token holder announces the end of merge turns and retires Marge's merge-turn responsibilities; trackers #2593 and #2489 retire the token protocol (and their OmniFocus mirrors are updated); parked workers proceed through GitHub's queue under the unified merge protocol (for both standalone and orchestrator-managed workers). Confirm live concurrent submissions from independent harnesses (Codex, Claude Code, Antigravity) land and reconcile through GitHub with zero inter-session messaging or human message relay, while keeping the direct-mode rollback path intact.
- [ ] **Step 4: Cutover failure and post-release recovery:** if the canary fails for infrastructure or workflow reasons, Josh runs the wizard's rollback and the token holder resumes serialized direct merges. If the single canary succeeds and releases but live cross-harness admission, landing, or reconciliation subsequently fails, immediately initiate an admissions hold, capture the live queue, run, and reconciliation evidence, and escalate to Josh for a recovery or wizard rollback decision (restoring strict `direct variant` operation with fresh exact-head evidence and resuming serialized direct merge turns if rolled back).
- [ ] **Step 5: After release:** close the Change A plan as superseded; create an OmniFocus task, due two weeks after release, for this session's owner to measure rebases, reruns and fleet overlap against the design's success criteria and report to Josh.

---

## Self-review notes

- Spec coverage: switch → 3, 11, 15; policy → 2, 3, 7, 14; path → 5, 8; lanes really run → 2, 4, 7, 10; base changes → 5, 8; outages and priority → 5, 7, 11; workflow → 2, 10; ruleset → 7, 15; trusted origin → 3, 5, 12; switch procedures → 7, 11, 12; `mq` → 1–6; files → 6–10; rollout → 0, 11–15.
- Findings: every F, P, V and R item is listed with its task in the dispositions file. Falsification tests for the design findings: F1 `evidence_placeholder_only_15`; F2 Task 12 rollback rehearsal (armed request without entry, live-ref orphan, incomplete inventory, zero replacement runs); F3 `mode_direct_variant_*` and the single-write restoration readback; F4 Task 2 shell, working-directory, env and `task ci` mutations; F5 `wait_A_removed_B_merged_same_head`, `evidence_incomplete_original_then_green_rerun_not_0`; F6 shared mutation corpus in both validators; F7 `evidence_shape_change_uses_candidate_policy` and the Task 12 policy-change rehearsal; F8 Task 12 rule-loss rehearsal; F9 `--others` rejections and the alternate-integration case; F10 `enqueue_lost_response_competing_20_one_mutation`; F11 interrupted-inventory rehearsal; F12 trace (e); F13 `enqueue_base_move_*_14_zero_mutations` and trace (h); F14 `retry_*`; F15 `mode_*_indeterminate`, `mode_plain_masked_404_holds`; F16 `enqueue_two_senders_one_mutation`, `enqueue_killed_*`, trace (b); F17 `select-ci-asset.sh` and audit fixtures; F18 trace (d); F19 `wait_closed_11_cancels_surviving`, `jump_cancels_only_proven_obsolete`.
- Deviations from the spec, for review: (1) the in-run shape check is GridCast's Go validator, invoked directly as a pinned `merge_group` step, with `mq shape` as the independent check that `mq mode` and the audit use; (2) GridCast installs the variant dormant (pending policy file) and activates it with a rename inside the cutover hold.
