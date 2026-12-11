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
| W13 | Commit status `b` = success on a PR head, posted with your `gh` token (another integration). As run: posted on PR 22's group commit e1c3a8df (`script-output.txt`) | Q7 | none needed (scratch) |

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
- **Harness defects:** (1) Step 1 predicted PR numbers for control files; two PRs wrote the same file and PR 4 was removed for `merge_conflict` instead of failing. (2) The "still queued?" helper used in Steps 2–14 had a malformed query, so those waits returned at once. Every outcome was re-read afterwards; the 1-minute timeout case was invalid (restored after 28 s) and was re-run as PRs 31 and 32.
- **Probe `main` drift:** PR 20 enabled `dup.yml` (a second job named `b`) and PR 32 made `ci.yml`'s `b` skip in queue runs, both on the probe's `main`. The duplicate `b` ran on every later group and confounds PR 32 (Q7 below).
- **Image tools (Task 0 Step 6):** infra `origin/main` 466f2c70, read-only on m4mini. Every GridCast Linux pool (`gridcast-garm-linux-container`, `-arm64-xlarge`, `-amd64-xlarge`) uses `infra-garm-runner-linux-{arm64,amd64}:v0`, whose Dockerfile installs `git` and `jq` and whose tool manifest (`config/ci/linux-tools.json`) installs `gh`. Nothing missing.
- **Clean-up:** Josh deleted `GridCastIO/merge-queue-probe` through the website on 2026-12-11; `gh api repos/GridCastIO/merge-queue-probe` returns 404. No `delete_repo` scope was granted.
- **Traces** (`merge-queue-probe/`, no email addresses): `pr-timelines.json` (final queue, merge, close, draft, ready, retarget and auto-merge events per PR, with `reason`, actors and `beforeCommit`); `runs.tsv` (every run attempt with its jobs and the `Placeholder` and `Task` step conclusions; the `conclusion` and `created_at` columns are the run's latest values, repeated on every attempt row, so per-attempt results come from the jobs column only); `snapshots.jsonl` (93 timed reads of PR state, live entries, `node(id:)` reads of ended entries with their errors, and `gh-readonly-queue` refs); `lane-logs.txt` (each lane's `github.sha`, checkout parents and `merge_group` base and refs); `mutations.log`; `settings-writes.txt`; `credential-reads.txt`; `script-output.txt` (the refused push, the W13 status target, check runs on that commit); `raw-notes.md` (the operator's notes, for facts marked "notes" below).

## Results

Source column: **T** = in the traces named; **notes** = only in `raw-notes.md` or inferred. Status: answered, partial or unobserved.

| Q | Observation | PRs | Source | Status |
| --- | --- | --- | --- | --- |
| Q1 | An entry keeps its ID across a jump rebuild: PR 3 kept its ID while displaced and rebuilt on a new base (`headCommit` 7bcf4a0a, then null, then 94e9bda9). Every enqueue creates a new ID (PR 26: two IDs). A rebuild after a failure ahead was not produced: with build concurrency 1 nothing is built behind a building entry, and PR 9 after PR 8's failure was a first build. | 3, 26 | T: snapshots, mutations | partial (failure-ahead rebuild unobserved) |
| Q2 | `MergeQueueEntry.headCommit` is the group commit, `baseCommit` the group base; both null until built. `headRefOid` is the PR head. The PR's `mergeCommit` equals the tested group commit. `node(id:)` of an ended entry returns `NOT_FOUND`. | 1, 3, 5, 6, 26 | T: snapshots, timelines | answered |
| Q3 | Reasons and actors on `RemovedFromMergeQueueEvent`: `merged`, `failed_checks`, `merge_conflict` with actor `github-merge-queue`; `manual` from `dequeuePullRequest` with actor `the-sarge` (PRs 7, 26 A, 27); `manual` caused by closing the PR with actor `github-merge-queue` and a `ClosedEvent` in the same second (one sample, PR 11). `beforeCommit` is the attempt's last group commit, null when no group was built (PRs 4, 14, 27). Enqueue time: mutation response; removal time: the event. | 1, 7, 8, 11, 14, 21, 26, 27 | T: timelines, mutations | answered |
| Q3 | Status-check timeout set to 1 minute (W3c–W4c): PR 31's `b` ran about 205 s and the PR merged; no timeout removal occurred. Which condition the timeout measures, and its reason string, remain unobserved. | 31 | T: runs, timelines, settings | partial |
| Q3 | Pushing to a queued PR's branch was refused (`GH006: Protected branch update failed`, one attempt); PR 10 merged with its queued head. | 10 | T: script-output, timelines | answered (one sample) |
| Q3 | Converting a queued PR to draft did not remove it: PR 12 merged while a draft, and its group run continued. | 12 | T: timelines, runs | answered |
| Q3, Q9 | Removing the queue rule (W9, variable not set) with PR 23 building and PR 24 waiting: both entries disappeared from the queue with no `RemovedFromMergeQueueEvent`; both PRs stayed open and unmerged; PR 23's run finished; after W10 the queue was empty and nothing was re-queued. Readmission on the same base with the surviving ref was not tried. | 23, 24 | T: snapshots, timelines, runs | answered (readmission unobserved) |
| Q4 | Jump at enqueue time: the jumper is built first on `main` and merges; the building entry is rebuilt on the jumper's merge commit. `enqueuePullRequest(jump: true)` on a PR already queued fails "Pull request is already in the queue", and the entry keeps its ID and place. Dequeue-then-jump of a waiting entry was not run. | 6, 17 | T: snapshots, mutations, timelines | partial |
| Q5 | Removal did not cancel the running group run after dequeue (PR 7), close (PR 11), draft conversion (PR 12, which merged), rule loss (PR 23) or jump displacement (PR 3's first build). Refs: deleted after merge, dequeue, close and jump displacement; PR 23's ref survived rule loss to the end of the run. The effect of a head change could not be produced (push refused). | 3, 7, 11, 12, 23 | T: runs, snapshots | partial |
| Q5 | The same head readmitted on the same base reuses the ref name `pr-26-e1c3a8df…` with a different group commit (A bfbc05a7, B 04097b41). A's run was cancelled when B's run started; the probe's `ci.yml` keyed concurrency on `github.ref`. | 26 | T: runs, timelines | answered |
| Q6 | W5 dropped required `b` at 03:41:42 while PR 18's `b` was running; W6 restored it 79 s later, before `b` finished (03:45:29); PR 18 did not merge during that window and merged 9 s after `b` finished. Sustained drift is unobserved. W7 (`max_entries_to_build` 2) while PR 19 was the only entry and both of its lanes were running (the planned `a`-green, `b`-pending precondition was not met) removed nothing; the value written is in the input only, as the readbacks omit that field. Lag from the last canonical job's completion to `MergedEvent`: 3–34 s across the merges. | 18, 19 | T: settings, runs, timelines | partial |
| Q7 | A second `b` from `dup.yml` (same app), green early, did not let PR 20 merge before `ci.yml`'s `b`; with `ci.yml`'s `b` failing, PR 21 was removed `failed_checks` despite the green duplicate. A commit status `b` posted with Josh's token on PR 22's group commit e1c3a8df did not cause an early merge. | 20, 21, 22 | T: runs, timelines, script-output | answered |
| Q7 | PR 32: `ci.yml`'s `b` skipped in the group run while the duplicate `b` passed on the same commit; the PR merged. Which `b` satisfied the requirement is not isolated; the design already treats skipped as passing. | 32 | T: runs, timelines | partial |
| Q8 | `GITHUB_TOKEN` (`contents: read`, both events): 200 for contents at `GITHUB_SHA`, the git tree, branch rules (rule type, `ruleset_id`, required checks with `integration_id`, queue parameters), rulesets with `includes_parents`, ruleset detail, GraphQL `mergeQueue`; 403 for repository and organization variables; `bypass_actors` absent from the ruleset detail; repository merge settings null except `allow_forking`. Not projected or not exercised: the pull request rule's `allowed_merge_methods`, the strict-checks flag, truncated trees, pagination. Josh's login on this Mac read every field, including `bypass_actors`; a missing variable is 404. | 1 | T: credential-reads | partial |
| Q10 | With `MERGE_QUEUE=on` PR 25's lanes ran only the placeholder; `mergeStateStatus` read `CLEAN` with the queue rule and after W9b removed it. A direct merge was not attempted and strict/up-to-date behaviour was not examined. Rerunning that run after deleting the variable ran the real tasks (attempt 2); re-ready with the variable set ran placeholders. | 25 | T: snapshots, runs, settings | partial |
| Q11 | With repository auto-merge off, "Merge when ready" on PR 33 (checks pending) armed an `autoMergeRequest` (`enabledBy` the-sarge, `mergeMethod` `MERGE`); when checks went green GitHub queued and merged it (Added actor the-sarge; the squash title is in the notes only). "Disable auto-merge" on PR 34 recorded `AutoMergeDisabledEvent` ("Manually disabled by user") and `autoMergeRequest` became null. | 33, 34 | T: snapshots, timelines | answered |
| Q12 | Same head: entry A dequeued, entry B merged. The timeline gives Added, Removed `manual` (beforeCommit bfbc05a7), Added, Merged, Closed, Removed `merged` (beforeCommit 04097b41). Both entry IDs read `NOT_FOUND` afterwards. A second host was not used (none named). | 26 | T: timelines, snapshots | partial |
| Q13 | Duplicate enqueue: "Pull request is already in the queue" (`UNPROCESSABLE`), no second entry. Stale `expectedHeadOid` (a bogus OID, then the previous head after a push): "expected head oid does not match the current head oid". Josh's native click on PR 35, then an API enqueue a minute later: the API call was refused as already queued; enqueuer and actor were the-sarge for both paths. A lost successful response was not simulated. | 27, 35 | T: mutation responses, timelines; notes: the request inputs for the two stale-head calls and the one-minute gap | partial |
| Q14, Q18 | PR 28: draft → lanes skipped; ready → placeholder run; push while ready → new `synchronize` run on the new head (placeholder); draft, retarget to `alt` while draft, ready → real tasks; draft, back to `main`, ready → placeholder. The runs `pull_requests` field read empty (notes). | 28 | T: runs, timelines; notes | partial |
| Q15 | A failing step with `continue-on-error: true` recorded step conclusion `success` and job `success` in the jobs API. | 1 | T: runs | answered for recorded conclusions |
| Q16 | Each sampled group commit had one parent, equal to `merge_group.base_sha` and to the ref suffix: `main`'s tip for an initial build, the jumper's merge commit after a jump rebuild. Failure-ahead rebuilds: unobserved (see Q1). | 1, 3, 5, 6 | T: lane-logs, runs | partial |
| Q17 | A merged PR's group run re-run after the merge succeeded on the same commit (attempt 2) with no queue effect. A failed attempt re-run after `failed_checks` removal succeeded on the abandoned commit and did not re-queue the PR. A re-run of a live entry's attempt before its merge, and two creditable attempts before one merge: unobserved. | 29, 30 | T: runs, timelines | partial |
| Q19 | Josh's login on this Mac could enqueue with and without jump, and dequeue. Other credential classes: none in use; not tested. | 6, 7, 26 | T: mutations, timelines | answered for this credential |

## Decisions for `mq`

Scope: these decisions record what the observations allow and forbid. Where the probe could not settle a mechanism, the decision states the fail-closed default (`20`, no mutation) and names the plan task that settles it with its own tests and review; `mq` may not return success on that path until then. **(design change)** marks a difference from the design; the record at the end lists them, with the plan tasks they touch.

1. **Attempt identity (Q1, Q2, Q12, Q13).** While the entry lives, the attempt is its entry ID. Ended entries read `NOT_FOUND`, so `mq enqueue` also links the entry to its timeline admission. It persists the successful response (op, request inputs, entry ID) in the intent before any further read. It then reads the fully paginated timeline and the live entry together: if the live entry ID equals the response's, the attempt's admission is the **last** `AddedToMergeQueueEvent` (no later admission can exist while the entry is live), and its event ID becomes the handle's `added_event`; if the entry has already ended, the admission is identified only if exactly one `AddedToMergeQueueEvent` lies after the pre-send cursor, otherwise `20/escalate`. Incomplete reads are retried (`20/resume`) and the handle is printed only once the link is made. Ended attempts pair `added_event` with the first `RemovedFromMergeQueueEvent` after it and before the next `AddedToMergeQueueEvent`, in either order relative to `MergedEvent`. A merge belongs to the attempt only if `Removed merged.beforeCommit`, `MergedEvent.commit`, the PR's `mergeCommit` and the credited run's `head_sha` are one commit. Timestamps and logins are never identity. Replays of sequential admissions and of a delayed `Added` are Task 5 fixtures. **(design change: handle field.)**
2. **Enqueue responses (Q13).** Stale head → persisted `12`. "Already in the queue" → `15` detail `already-queued`; the existing entry is not adopted. Policy and not-mergeable refusal payloads were not observed: Task 5's fixtures for them are labelled synthetic, and any response not matching a recorded payload goes to read-only reconciliation. A lost or unrecognised response is never resent. The only proof that an admission is this operation's is the persisted successful response of decision 1; without it (including on a replacement host) complete reads give `20/escalate` and incomplete reads `20/resume`. Neither a time window nor a login is proof. **(design change: replaces the design's lost-response acceptance by entry head and enqueue time; agrees with the plan's F10 fixture.)**
3. **Outcome table (Q3, Q9, Q12).**

| Evidence for the attempt | Removal actor | `mq wait` | Next step |
| --- | --- | --- | --- |
| `Removed merged` + `Merged`, credited run verified (decision 10), landed commit on the target | `github-merge-queue` | `0` | — |
| merged, evidence reads incomplete | — | keep polling; `20/resume` at the read cutoff | — |
| merged, complete evidence fails or attribution fails | — | `13` | Josh |
| `Removed failed_checks` | `github-merge-queue` | `10` | repair, review, recertify; or one `--retry-of HANDLE --infra-retry DIAGNOSIS` with no admission in between |
| `Removed merge_conflict` | `github-merge-queue` | `10` | base reassessment and recertification |
| `Removed manual`, actor a user | user | `16` | `--readmit` |
| `Removed manual`, actor `github-merge-queue`, and the PR was closed when the attempt ended (a `ClosedEvent` at or before the removal, with no `ReopenedEvent` between them) | `github-merge-queue` | `11` | — |
| `Removed manual` otherwise | — | `20/escalate` | Josh |
| entry gone, no `Removed` event | — | keep polling; after 30 minutes of successful reads still showing neither, `20/escalate` | Josh |
| any other reason string | — | `20/escalate` | Josh |

The close rule rests on one sample (PR 11); Task 12 qualification repeats it. A result once established is kept when the PR is later closed, reopened or readmitted.

4. **Rule loss (Q9, Q10).** `mq mode` is reported as it reads: with the variable `on` and no queue rule it reads `hold: unsafe` under the mode rules. An attempt that vanished without an event ends in `20/escalate` (decision 3) and nothing is mutated automatically. Re-admission after rule loss is owner-only: Josh re-admits natively or instructs a `--readmit` recorded in the switch log; Task 5's refusal of unmatched history stays, and the infrastructure retry budget is not consumed. Same-base readmission with a surviving ref is a Task 12 case.
5. **Promotion of a waiting entry (Q4, Q19).** GitHub cannot jump an entry in place. Proposed procedure: Josh dequeues; the old handle's `mq wait` returns `16`; the owning agent, with Josh's authorisation, runs `mq enqueue --readmit --jump` with a fresh op and handle and one waiter. If that admission fails, the old attempt stays withdrawn and there is no successor; only the successor's `mq wait` exit `0` authorises closure steps. A native re-admission has no receipt and is followed with `mq status` only. Dequeue-then-jump was not run; Task 12 Step 5 rehearses success and refusal. **(design change.)**
6. **Run ownership and cancellation (Q1, Q2, Q5).** A run belongs to an attempt only through a group commit proven for that attempt: a non-null `headCommit` read from the attempt's live entry, or its `Removed.beforeCommit`; plus workflow path `.github/workflows/ci.yml`, event `merge_group`, the target and PR number in the ref. Ref names and time windows are not ownership. `mq wait` may cancel a still-running run only when (a) its attempt ended unmerged and the run's `head_sha` is that attempt's `beforeCommit` or an earlier proven `headCommit`, or (b) the live entry's `headCommit` was read as one non-null commit and later as a different non-null commit, and the run is on the earlier one. Until (b) holds, a displaced build is not cancelled (PR 3's finished first). A null commit, an incomplete read or rule loss grants nothing. `mq status` classifies an active run as **matched**, **orphan** (complete queue and run reads, and (a) or (b) holds for some attempt) or **unresolved** (anything else); only orphans are offered to Josh for cancellation. **(design change: the design keyed cancellation on ref deletion.)**
7. **Ref reuse and concurrency (Q5).** Queue refs are not unique per attempt: the same head readmitted on the same base reuses the name. A PR has at most one live entry, so the earlier attempt has ended when a readmission's run starts, and ref-keyed concurrency cancels only an obsolete run. The canonical workflow keeps concurrency keyed on `github.ref` for `merge_group`; Task 2's canonical-workflow fixture and validator wording say so, and decision 6 never infers ownership from the ref. **(design change: the design describes the queue ref as unique to an attempt.)**
8. **Status-check timeout (Q3).** Observed: a 1-minute timeout did not remove an entry whose required check started and ran about 205 s. The mechanism and reason string are unobserved; an unfamiliar reason goes to `20/escalate`. No new budget is added: lanes keep the explicit `timeout-minutes` Task 2 already requires, and Task 12 observes a runner-queued lane. **(design change: the risk table's "the 180-minute timeout removes the PR" for a stalled runner is unproven; it becomes "bounded by each lane's `timeout-minutes`; runner starvation is diagnosed as today".)**
9. **Ready cycle (Q14, Q18).** Candidate post-ready runs: `ci.yml` `pull_request` runs whose `head_sha` is the certified head, whose `head_branch` is the PR's head ref in this repository, created after a `ReadyForReviewEvent` that follows both the latest `BaseRefChangedEvent` or `ConvertToDraftEvent` and the event that made the head current. A push while ready therefore needs a new ready cycle after recertification, matching Task 5 Step 3. If another open PR has the same head ref and SHA, or more than one candidate run exists, `20/escalate`. `mq enqueue` records the run ID and attempt it used, and `mq evidence` checks exactly that attempt. Positive binding of a run to its PR number and event-time base SHA is not available from the runs API (its `pull_requests` field read empty); Task 4 settles the source, and until then any evidence path that needs the historical base returns `20`. The one push attempted against a queued PR was refused; the defensive `12` for a proven head change on an unresolved attempt stays.
10. **Credited attempt and group base (Q16, Q17).** GitHub does not record which attempt its merge decision used. `mq` therefore credits only when the choice is forced: on the `ci.yml` `merge_group` run whose `head_sha` is the merged group commit, read attempt by attempt, exactly one attempt has every required job completed before `MergedEvent` and satisfying decision 11. A job carried into a later attempt by a failed-jobs re-run counts only with the same job ID as in the earlier attempt. Zero or several such attempts give `13` once reads are complete (`20/resume` while incomplete). Attempts completed after the merge never change a receipt. The historical group base is the group commit's ordered parents from the commits API: exactly one parent, equal to the ref suffix, else `13` on complete reads. For a failed attempt `mq status` reports the same read on `beforeCommit`; an unreadable base does not erase a proven removal. Live pre-merge re-runs are a Task 12 case.
11. **Evidence predicate (Q7, Q15).** `mq evidence` applies Task 4's full predicate: canonical workflow path, event, executed commit and pinned policy, attempt-scoped run metadata, fully paginated jobs, exactly one job per required lane, `Task = success`, `Placeholder = skipped`, the `Workflow contract` and `Queue policy` steps successful in `ci-required` for groups, and job completion times. A skipped lane is a mismatch (`15`). Recorded conclusions show a masked failure as `success`, so masking is refused by shape validation at the executed revision.
12. **Credentials (Q8).** Josh's login read every field listed in Q8 on this Mac; other hosts are re-checked in Task 8 Step 4. `GITHUB_TOKEN` cannot read repository or organization variables, the ruleset's `bypass_actors`, or repository merge settings; these are reported to Josh before Task 3. `placeholder.sh` and `policy.sh group` take the variable from the `vars` context and do not read the other two. The pull request rule's merge methods and the strict flag were not projected in the token's reads: Task 2 fixtures fail closed on them, and Task 12 qualification must show a positive read of each before activation. GraphQL `checkResponseTimeout` is in seconds (10800), REST in minutes (180).
13. **Armed requests (Q11).** Armed requests are live with auto-merge off. The cutover scan stays as designed. `mq enqueue` also reads `autoMergeRequest` at its eligibility check and again in its final reads: non-null → `15` detail `armed` (Josh disables it, then a fresh op); unreadable → `20`. **(design change: new refusal.)**
14. **Drafts (Q3).** Draft conversion does not withdraw a queued PR. Withdrawal stays Josh's "Remove from queue" or `dequeuePullRequest`; no procedure relies on draft conversion.

### Design-change record

| # | Design text | Resolved behaviour | Plan tasks | Josh |
| --- | --- | --- | --- | --- |
| DC1 | Handle `{v, repo, base, pr, head, entry, enqueued_at, op}` | Adds `added_event`, linked as in decision 1 | 1, 5 | pending |
| DC2 | Lost response accepted from entry head and enqueue time | Only the persisted successful response proves ownership (decision 2) | 5 | pending |
| DC3 | Cancel an obsolete run once its group ref is deleted; status lists queue runs | Ownership through proven group commits; matched, orphan, unresolved (decision 6) | 5, 11 | pending |
| DC4 | Queue ref unique to an attempt | Ref reused on same-base readmission; ref-keyed concurrency kept (decision 7) | 2, 7, 10 | pending |
| DC5 | Risk table: the 180-minute timeout frees a stalled runner | Lane `timeout-minutes` bounds a hung lane; no new budget (decision 8) | design text, 12 | pending |
| DC6 | Waiting-entry promotion left to observation | Dequeue, `16`, then Josh-authorised `--readmit --jump` successor (decision 5) | 5, 12 | pending |
| DC7 | No per-PR armed check in `mq enqueue` | Refuse `armed` (`15`), unreadable `20` (decision 13) | 5 | pending |

Already carried by the plan, no new approval: `withdrawn` with `--readmit`, including the rollback text (a withdrawn watcher returns `16`, and Task 7's owner procedure inventories ready heads and returns them to draft); unknown reasons to `20`; the single history-based infrastructure retry.
