# Merge queue Phase 0 probe

Status: run complete 2026-12-11 (UTC 02:54–05:28, 35 PRs). Matrix approved by Josh 2026-12-10 as drafted (D1: no organization ruleset); Josh approved about 50 more runner-minutes for Q11 and Q13 after the overrun below. Traces: `merge-queue-probe/`. Implements Task 0 of `docs/superpowers/plans/2026-12-10-merge-queue.md`. Results and "Decisions for `mq`" are added to this file after the run.

## Summary for Josh

- **What it does:** creates one private scratch repository, `GridCastIO/merge-queue-probe`, and runs about 40 small pull requests through GitHub's merge queue to record how GitHub behaves in the cases `mq` must handle. Nothing touches GridCast, its settings or the GARM runners.
- **Cost:** about 250 GitHub-hosted Linux runner-minutes (estimate below, 30 % margin included). GridCastIO is on the Enterprise plan, so these come out of its included Actions minutes; at list price the whole run would be under $3. Elapsed time: about one working session (5–7 hours, mostly waiting on runs).
- **What you do:** (1) say yes to this matrix; (2) grant the `delete_repo` scope before clean-up and revoke it after; (3) click "Merge when ready" three times and cancel one of those requests, when the agent asks (Q11, Q13); (4) decide one question below (recommendation given).
- **What the agent does with your yes:** create the repository and apply the scratch settings listed under "Scratch settings writes", reading each back; run the cases; publish the results here through a reviewed docs PR; delete the repository.

## Facts read before drafting (2026-12-10)

| Fact | Value | Consequence |
| --- | --- | --- |
| GridCastIO plan | Enterprise | Merge queue is available on private repositories (confirmed by the trial) |
| Organization rulesets | none | Nothing is inherited by the probe; see decision D1 |
| Organization Actions secrets | 0 | The probe can see no organization secret |
| Organization Actions variables | none | No organization `MERGE_QUEUE` can interfere |
| Organization runner groups | two `Default` groups, 0 runners each | The probe cannot reach a self-hosted runner; it uses `ubuntu-latest` only |
| Organization Actions permissions | all repositories, all actions | The probe's workflows run without extra settings |
| Credential on this host | `gh` login `the-sarge`, scopes include `repo`, `workflow`, `admin:org`; no `delete_repo` | Repository creation and settings writes work; deletion needs your scope grant |

## Decision for Josh

- **D1. Inherited-ruleset case (Q8):** GridCastIO has no organization rulesets, so the inherited-bypass path cannot be observed without creating one. **Recommendation: do not create one.** `mq mode` already reads with `includes_parents=true`, and its fixtures cover inherited rules and hidden bypass fields; if you add an organization ruleset later, the CI-standard audit's live mode reads it. Choosing "create one" adds an organization ruleset targeting only `merge-queue-probe`, about 10 minutes of your time, and no runner minutes.

## Pre-run cross-check

Each question was checked against the plan decision it feeds. Three captures were added to every snapshot so those decisions have their inputs: `node(id:)` reads of every saved entry ID (attribution after an entry ends), the `gh-readonly-queue/*` ref list (run and ref fate), and per-attempt run records with each lane's `PROBE` log lines (credited attempt and group base). Q15 runs as a job in Step 0's token-probe workflow instead of its own PR (saves about 3 minutes).

## Repository and isolation checks

The agent creates `GridCastIO/merge-queue-probe` as **private**, with Actions enabled only after these checks pass. Each is read back with `gh api` before the first push; any difference stops the run.

| Check | Required value |
| --- | --- |
| Full name and owner | exactly `GridCastIO/merge-queue-probe` |
| Visibility | `private` |
| Collaborators and teams | only `the-sarge`; no teams |
| Organization secrets visible to the repository | 0 |
| Runner groups that include the repository | none with runners |
| `allow_forking` | `false` |
| `allow_auto_merge` | `false` |
| Workflow `runs-on` values in every pushed commit | only `ubuntu-latest` |

## Probe repository contents

- `ci.yml`: triggers `pull_request` (types `opened, synchronize, reopened, ready_for_review`) and `merge_group`; jobs `a` and `b` on `ubuntu-latest`; each job's first step is a placeholder guarded by the plan's predicate, and each echoes `github.event.merge_group.base_sha`, `github.sha`, `github.run_attempt` and its checkout `HEAD`, then sleeps and exits as `ctl.json` says for its event and lane.
- `token-probe.yml`: one job on `pull_request` and `merge_group` (first PR only, then removed) that records which reads `GITHUB_TOKEN` with `contents: read` can make (Q8 rows for the workflow token).
- `dup.yml`: a job named `b`, disabled (`if: false`) until Q7.
- `ctl.json`: `{"pr":{"a":{"exit":0,"sleep":30},"b":{"exit":0,"sleep":30}},"group":{"a":{"exit":0,"sleep":30},"b":{"exit":0,"sleep":30}},"placeholder":{"exit":0},"dup":{"b":{"exit":0,"sleep":30}}}`. Each case's PR edits only this file (or a docs file) to set its behaviour.
- Branches: `main`; `alt` (retarget target for Q14).

## Scratch settings writes

Each write is made by the agent through `gh api` and read back immediately. All are on the scratch repository only.

| # | Write | Used by | Restored by |
| --- | --- | --- | --- |
| W1 | Create repository (private), set `allow_forking=false`, `allow_auto_merge=false`, squash-only merges | setup | deletion |
| W2 | Create ruleset: required checks `a`, `b` from integration 15368, strict off, the plan's queue rule (timeout 180), deletion and non-fast-forward protection, pull request rule (squash only), **empty bypass list** | setup | deletion |
| W3 | Ruleset: queue `check_response_timeout_minutes` 180 → 1 | Q3 timeout case | W4 |
| W4 | Ruleset: timeout 1 → 180 | Q3 | — |
| W5 | Ruleset: remove required check `b` | Q6 | W6 |
| W6 | Ruleset: restore `b` | Q6 | — |
| W7 | Ruleset: queue `max_entries_to_build` 1 → 2 | Q6 parameter case | W8 |
| W8 | Ruleset: restore 1 | Q6 | — |
| W9 | Ruleset: remove the `merge_queue` rule (and set strict on) | Q9, Q10 | W10 |
| W10 | Ruleset: restore the queue rule (and strict off) | Q9, Q10 | — |
| W11 | Repository variable `MERGE_QUEUE=on` | Q10, Q14 | W12 |
| W12 | Delete `MERGE_QUEUE` | Q10, Q14 | — |
| W13 | Commit status `b` = success on a PR head, posted with your `gh` token (another integration) | Q7 | none needed (scratch) |

## Run matrix

Billed minutes count each GitHub-hosted job rounded up to a whole minute. "PR runs" are `pull_request` runs; "group runs" are `merge_group` runs.

| Step | Question | PRs | Runs (PR / group) | Billed minutes | Your action |
| --- | --- | --- | --- | --- | --- |
| 0 | Q8 workflow-token reads (`pull_request` and `merge_group`) | 1 | 1 / 1, plus token job | 6 | — |
| 1 | Q1, Q2, Q16 entry identity, head fields and group base across a jump ahead and a failure ahead | 4 | 4 / 5 | 18 | — |
| 2 | Q3, Q5 removal reasons and run fate: dequeue, failed check, timeout (W3/W4), head push, conflict, ruleset change, close, convert to draft | 8 | 8 / 8 partial | 32 | — |
| 3 | Q4, Q19 jump on a waiting entry; dequeue and jump with your credential | 3 | 3 / 4 (group sleep 120 s) | 30 | — |
| 4 | Q6 ruleset drift with `a` green and `b` pending (W5/W6), and a parameter change (W7/W8) | 2 | 2 / 2 (lane `b` sleep 300 s) | 18 | — |
| 5 | Q7 duplicate check from `dup.yml` (pending and failing `ci.yml` `b`); commit status from another integration (W13) | 3 | 3 (+ dup) / 3 | 30 | — |
| 6 | Q8 your credential's reads (contents, trees, rules, ruleset details with `bypass_actors`, settings, variables, all pages) | 0 | 0 / 0 | 0 | — |
| 7 | Q9 queue rule removed with one entry building and one waiting (W9/W10) | 2 | 2 / 2 (sleep 300 s) | 11 | — |
| 8 | Q10 rule removed after green placeholders; rerun across a variable change; re-ready (W9–W12) | 1 | 4 / 0 | 8 | — |
| 9 | Q11 "Merge when ready" with repository auto-merge off: visibility, your cancellation, readback | 2 | 2 / 1 | 6 | click twice, cancel one |
| 10 | Q12 same-head attempts A removed, B merged; receipt-free read from an empty state directory (and from a second host if you name one) | 1 | 1 / 2 | 6 | — |
| 11 | Q13 lost response with a competing native admission; duplicate enqueue; stale `expectedHeadOid` | 2 | 2 / 2 | 8 | click once |
| 12 | Q14, Q18 ready-cycle binding: ready, draft, retarget to `alt`, re-ready (W11/W12); push while ready | 2 | 6 / 0 | 10 | — |
| 13 | Q15 failing step with `continue-on-error` | 1 | 1 / 0 | 3 | — |
| 14 | Q17 group run re-run after merge; failed first attempt re-run before merge | 2 | 2 / 4 | 12 | — |
| | **Subtotal** | **34** | | **198** | |
| | **With 30 % margin for setup runs, reruns and slow starts** | **~40** | | **~250** | |

Image tools (plan Task 0 Step 6) are read from the GARM image definitions on m4mini, read-only, at no runner cost.

## Clean-up

1. Cancel any scratch run more than 15 minutes past its expected end.
2. After the results are committed here, ask you to run `gh auth refresh -h github.com -s delete_repo`.
3. Delete `GridCastIO/merge-queue-probe`; confirm `gh api repos/GridCastIO/merge-queue-probe` returns 404.
4. Ask you to run `gh auth refresh -h github.com -r delete_repo`.

## Run record

- **Cost:** about 549 billed runner-minutes (203 minutes of actual job time) against the ~250 estimated. Billing rounds every job up to a whole minute, and most probe jobs ran 10–40 s. The harness also roughly doubled PR runs (a second push per PR to add its control file), and the `token-probe` and `dup` workflows stayed on the probe's `main` after Steps 0 and 5, so they ran on every later PR and group. Josh approved the overrun before Q11 and Q13.
- **Harness defects:** (1) Step 1 predicted PR numbers for control files; two PRs wrote the same file and PR 4 was removed for `merge_conflict` instead of failing. With build concurrency 1 a failure ahead causes no rebuild, so nothing was lost. (2) The "still queued?" helper used in Steps 2–14 had a malformed query, so those waits returned at once. Every outcome was re-read live afterwards; only the 1-minute timeout case was invalid (the timeout was restored after 28 s) and it was re-run (PRs 31, 32).
- **Probe `main` drift:** PR 20 enabled `dup.yml` and PR 32 made job `b` skip in queue runs, both on the probe's `main`. Neither affected a later case's question; each is noted where it matters.
- **Image tools (Task 0 Step 6):** infra `origin/main` 466f2c70 (read-only on m4mini). Every GridCast Linux pool (`gridcast-garm-linux-container`, `-arm64-xlarge`, `-amd64-xlarge`) uses `infra-garm-runner-linux-{arm64,amd64}:v0`, whose Dockerfile installs `git` and `jq` and whose tool manifest (`config/ci/linux-tools.json`) installs `gh`. Nothing missing.

## Results

PR numbers are in `GridCastIO/merge-queue-probe` (deleted after the run); every row is backed by `merge-queue-probe/pr-timelines.json` and `runs.tsv`.

| Q | Observation | PRs |
| --- | --- | --- |
| Q1 | A queue entry keeps its ID across a rebuild (PR 3 was displaced by a jump and rebuilt on a new base with the same ID). Every enqueue creates a new ID. | 3, 26 |
| Q2 | `MergeQueueEntry.headCommit` is the queue (group) commit, not the PR head; `headCommit` and `baseCommit` are null until the entry is built. `headRefOid` is the PR head. The PR's `mergeCommit` equals the group commit that was tested. | 1, 3, 5, 6 |
| Q2 | `node(id:)` of an entry returns null once the entry has ended (merged or removed). Entry IDs cannot be read afterwards. | 3–6, 26 |
| Q3 | Removal reasons seen: `merged`; `failed_checks`; `merge_conflict`; `manual` for both `dequeuePullRequest` and closing the PR (the close adds a `ClosedEvent` in the same second). The removal actor is `github-merge-queue` for `merged` and the PR's enqueuer for the others. | 7, 8, 11, 14, 21, 30 |
| Q3 | Pushing to a queued PR's branch is refused (`GH006: Protected branch update failed`); the PR merged with its queued head. A head change cannot remove an entry. | 10 |
| Q3 | Converting a queued PR to draft does not remove it: PR 12 merged while still a draft. | 12 |
| Q3 | Status-check timeout set to 1 minute: a required check that started and ran 200 s did not cause removal; the PR merged. The timeout covers a required check reporting, not finishing. | 31 |
| Q3, Q9 | Removing the `merge_queue` rule with one entry building and one waiting: both entries vanished with **no** `RemovedFromMergeQueueEvent`; both PRs stayed open; nothing merged; restoring the rule did not re-queue them. | 23, 24 |
| Q4 | `enqueuePullRequest(jump: true)` on a PR already queued fails "Pull request is already in the queue"; the waiting entry keeps its place. Jump works only at enqueue time: the jumper is built first on `main` and merges, and the displaced building entry is rebuilt on the jumper's merge commit. | 6, 17 |
| Q5 | Removal never cancels the running queue run (dequeue, close and rule loss all ran to success, results ignored). The displaced run after a jump also ran to success. The `gh-readonly-queue/main/pr-N-<base>` ref is deleted on merge, dequeue, close and jump displacement, but **not** on rule loss: PR 23's ref was still present at the end of the run. | 3, 7, 11, 23 |
| Q5 | Re-enqueueing the same head on the same base reuses the ref name `pr-N-<base sha>`. With `ci.yml` concurrency keyed on `github.ref`, entry B's run cancelled entry A's run. | 26 |
| Q6 | Dropping required check `b` from the ruleset while `b` was running did not make the entry merge early; it merged after `b` finished. Raising `max_entries_to_build` mid-build removed nothing. Merges land about 10–30 s after the last required check completes. | 18, 19 |
| Q7 | A second job named `b` from another workflow of the same app, green early, did not satisfy `b`: the queue waited for `ci.yml`'s `b`; when `ci.yml`'s `b` failed the entry was removed `failed_checks` despite the green duplicate. A commit status `b` posted with Josh's token on the queue commit changed nothing. | 20, 21, 22 |
| Q7 | A required job skipped in the queue run (`if:` false for `merge_group`) counts as passing: PR 32 merged without `b` running. | 32 |
| Q8 | `GITHUB_TOKEN` with `contents: read` (both events) can read contents, trees, branch rules (with `ruleset_id`, required checks with `integration_id`, queue parameters), rulesets with `includes_parents`, ruleset details and GraphQL `mergeQueue`. It cannot read variables (403), the ruleset's `bypass_actors` (field absent) or the repository's merge settings (null). Josh's `gh` login reads all of these; a missing variable is 404. Other agent accounts: none exist; every participant uses Josh's `gh` login (Task 13 confirms per host). | 1 |
| Q10 | With `MERGE_QUEUE=on` the PR's checks pass via the placeholder, and `mergeStateStatus` is `CLEAN` with and without the queue rule: after rule loss a placeholder-green PR is directly mergeable. Re-running that run after deleting the variable re-read it (attempt 2 ran the real task). Re-ready with the variable set started a new placeholder run. | 25 |
| Q11 | With repository auto-merge **off**, "Merge when ready" on a PR with pending checks armed an `autoMergeRequest` (`enabledBy` the-sarge, `mergeMethod` `MERGE`, timeline `AutoMergeEnabledEvent`). When the checks went green GitHub queued it by itself and it merged as a squash. "Disable auto-merge" cancels it (`AutoMergeDisabledEvent`, reason "Manually disabled by user"; `autoMergeRequest` null). | 33, 34 |
| Q12 | Same head, entry A dequeued, entry B merged. A host with no receipts sees only the timeline: Added, Removed `manual`, Added, Merged, Removed `merged`. Both entry IDs read null afterwards. | 26 |
| Q13 | Duplicate enqueue: error "Pull request is already in the queue", no second entry. Stale `expectedHeadOid` (bogus or previous head): "expected head oid does not match the current head oid". Josh's native click and an API enqueue by his login are indistinguishable afterwards (same enqueuer and actor); the API call after the click got "already in the queue". | 27, 35 |
| Q14, Q18 | Draft PR: lane jobs skipped. Ready: new run (placeholder). Push while ready: new `synchronize` run on the new head (placeholder). Draft, retarget to `alt`, ready: real task (predicate false off the default branch). Back to `main`, ready: placeholder. The runs API `pull_requests` field was empty for these runs. | 28 |
| Q15 | A failing step with `continue-on-error: true` reports step conclusion `success`; the job is `success`. The API cannot see the masked failure. | 1 |
| Q16 | The queue run's commit has one parent, `merge_group.base_sha`, which is also the `pr-N-<base sha>` suffix of its ref: `main`'s tip for an initial build, the jumper's merge commit for a rebuild after a jump. | 1, 3, 5, 6 |
| Q17 | Re-running a merged PR's queue run after the merge is allowed and succeeds (attempt 2 on the same commit) with no queue effect. Re-running a failed attempt after `failed_checks` removal succeeds on the abandoned commit and does not re-queue the PR. | 29, 30 |
| Q19 | Josh's credential can enqueue with and without jump, and dequeue. | 6, 7, 26 |

## Decisions for `mq`

Where a decision changes or narrows the design, it is marked **(design change)** and goes to Josh before Task 2, as the plan's Step 4 requires.

1. **Attribution.** An entry ID identifies an attempt only while the entry exists. After it ends, `mq wait` and `mq status` attribute from the PR's timeline: the attempt is the `AddedToMergeQueueEvent` whose `createdAt` matches the handle's `enqueued_at` (to the second), and its end is the first `RemovedFromMergeQueueEvent` after it with no later `AddedToMergeQueueEvent` in between. `merged` belongs to the attempt only if `Removed merged` follows that `Added` directly and the PR's `mergeCommit` is the commit of a `merge_group` run created after `enqueued_at`. Enqueuer and actor logins are never evidence of who sent an admission (Q13).
2. **Lost enqueue response.** A lost response is resolved by reading: if the PR has a live entry for the expected head whose `enqueuedAt` falls between the intent's `sending` time and the read, `mq` adopts it as `accepted` and records that it was adopted; otherwise `escalate`. Josh's native click inside that window would be adopted too; the queue tests the same head either way.
3. **Reason table.**

| Timeline evidence for the attempt | `mq wait` outcome | Retry |
| --- | --- | --- |
| `Removed merged` + `Merged`, run checks pass | `merged` (0) | — |
| `Removed merged`, run checks incomplete or failing | `merged-unverified` (13) | — |
| `Removed failed_checks` | `removed` (10) | `--retry-of` (+ `--infra-retry` for an infrastructure cause) |
| `Removed merge_conflict` | `removed` (10) | new op after rebase and recertification |
| `Removed manual` with a `ClosedEvent` in the same second | `closed` (11) | — |
| `Removed manual`, PR open | `withdrawn` (16) | `--readmit` |
| Entry gone, no `Removed` event, PR open | `indeterminate` (20), with `mq mode` in the detail (rule loss reads `hold: transition`) | after Josh restores the mode |
| Any other or new reason string | `indeterminate` (20) | Josh |

4. **Promotion (jump of a waiting entry)** is a dequeue plus a fresh enqueue with `jump`. The waiting agent's `mq wait` sees `Removed manual` and exits `withdrawn` (16); Josh's re-admission is a native one with no receipt, and the agent follows it with `mq status` only. **(design change:** the design describes promotion as something `mq wait` follows within one attempt; GitHub cannot promote in place.)
5. **Cancelling obsolete runs.** A run belongs to an attempt when it is a `merge_group` run of `ci.yml` created after the attempt's `enqueued_at` and, if a later attempt exists, before that attempt's `enqueued_at`; the ref name alone is not enough (Q5, PR 26). `mq wait` cancels a still-running run of its own attempt once the attempt has ended unmerged, whether or not the ref was deleted (rule loss leaves the ref). **(design change:** the design keys cancellation on the ref having been deleted.)
6. **Queue timeout does not bound a hung lane.** The 180-minute status-check timeout only removes an entry whose required check never reports. A lane that started and hangs is bounded by the job's own `timeout-minutes` (GitHub's default is 360). **(design change:** the risk table says the 180-minute timeout removes a PR held by a stalled GARM runner. The shape check must require an explicit `timeout-minutes` on every lane job, at most the planned 180, and `mq wait` reports a run still queued for a runner after 30 minutes as `indeterminate` with GARM stall diagnosis, without cancelling it.)
7. **Ready cycle (Q14, Q18).** The post-ready run is the `ci.yml` `pull_request` run whose `head_sha` is the certified head and whose `created_at` is after the latest `ReadyForReviewEvent`; a `synchronize` while ready starts a new run on the new head, which supersedes (12) only before enqueue, since pushes to a queued PR are refused. The runs API `pull_requests` field is not used.
8. **Credentials (Q8).** `mq mode` and the cutover checks run with Josh's `gh` login, which reads every field they need. The in-workflow shape check uses only the `github` and `vars` contexts and the readable rule fields; it never reads variables, `bypass_actors` or merge settings through the API. No field needed by a participant is unreadable, so nothing goes to Josh before Task 3.
9. **Run fields for `mq evidence`.** Per lane job: job `conclusion == success`, the `Task` step `success`, the `Placeholder` step `skipped`; the run's `event`, `head_sha`, `head_branch` and `run_attempt`. A job skipped as a whole counts as passing to GitHub (Q7, PR 32), so a skipped lane job is a mismatch (15). `continue-on-error` is invisible in the API (Q15), so it is refused by the workflow shape check, never by evidence.
10. **Credited attempt and historical base (Q16, Q17).** The credited run is the `merge_group` run of `ci.yml` on the PR's `mergeCommit`, using the highest `run_attempt` whose jobs all completed before the `MergedEvent` time; attempts completed after the merge are ignored. The historical group base is the merge commit's single parent, cross-checked against the ref's `pr-N-<base sha>` suffix. While those reads are incomplete the outcome is `indeterminate`; once complete and failing it is `merged-unverified`.
11. **Armed requests (Q11).** Confirmed live with repository auto-merge off, and they merge through the queue as squash. The cutover check (no open PR with a non-null `autoMergeRequest`) stays as designed; `mq enqueue` also refuses (15, detail `armed`) a PR that carries one.
12. **Drafts.** Converting a queued PR to draft does not withdraw it (Q3, PR 12). Withdrawal stays Josh's "Remove from queue" or `dequeuePullRequest`, as designed; no procedure may rely on draft conversion to stop a queued PR.

Decisions 4, 5 and 6 change the design and need Josh's approval before Task 2.
