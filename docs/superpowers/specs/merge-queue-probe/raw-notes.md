# Probe notes (raw, for the results section)

## Step 0 (PR 1) + Step 6
- GITHUB_TOKEN (contents: read), both pull_request and merge_group: 200 for contents/.github, git tree, rules/branches/main (includes ruleset_id, required checks with integration_id, merge_queue parameters), rulesets?includes_parents, ruleset detail; GraphQL mergeQueue 200. Ruleset detail has NO bypass_actors field (has("bypass_actors")=false). Repo settings allow_auto_merge / allow_squash_merge = null (hidden). Variables (repo list, repo MERGE_QUEUE, org list): 403.
- Josh credential (admin): all 200; ruleset detail has bypass_actors and current_user_can_bypass="never"; settings visible; missing variable = 404; GraphQL MergeQueueConfiguration readable (checkResponseTimeout in seconds: 10800).
- merge_group run: github.sha = group head = final merge commit (e6296a1 == PR 1 mergeCommit); its single parent = merge_group.base_sha = main tip; base_ref = refs/heads/main; head_ref = refs/heads/gh-readonly-queue/main/pr-1-<base sha>.
- Q15: continue-on-error failing step reports step conclusion "success" in the jobs API; job success. A masked failure is invisible to the API.
- Timeline on merge: RemovedFromMergeQueueEvent reason "merged" and MergedEvent in the same second, order varies (PR 1: Removed then Merged; PRs 5, 6: Merged then Removed).

## Step 1 (PRs 2 setup, 3, 4, 5, 6)
- Q1: entry ID stable across a rebuild (PR 3 kept MQE_…zgTLETE when displaced by the jump and rebuilt on a new base). New ID per enqueue.
- Q2: MergeQueueEntry.headCommit = the group (merge_group) commit, not the PR head; null while QUEUED (not yet built); baseCommit = group base, null while QUEUED. headRefOid = PR head. On merge, PR mergeCommit = the group commit that was tested.
- node(id:) of an entry returns null once the entry has ended (merged or removed): IDs are not readable afterwards.
- Q16: initial group base = main tip; rebuild after a jump = the jumper's merged commit (the new main tip). Group ref name encodes the base sha: pr-N-<base sha>.
- Jump (enqueue with jump:true at enqueue time) while PR 3 was building: jumper went first (built on main), merged in ~50 s; PR 3 dropped to position 2 then rebuilt. PR 3's displaced run (48702582780) ran to success and was ignored (Gap 5 confirmed). Snapshot right after the jump showed jumper still at position 4 with jump=true (position updates lag a few seconds).
- PR 4: removed with reason "merge_conflict" when PR 3 merged (harness collision on ctl.d file; a real conflict observation). Failure-ahead rebuild not observed: with max_entries_to_build 1 nothing is built behind a building entry, so a failure ahead causes no rebuild.

## Steps 2–14 (chain 03:08–04:45 UTC)
Harness defect: in_queue() query was malformed, so waits on "left the queue" returned at once. Final states were re-read live afterwards; only the W3 timeout case was invalidated (restored after 28 s) and is re-run in s15.

- Q3 reasons seen: `manual` (dequeuePullRequest, PR 7; and PR close, PR 11 — ClosedEvent same second), `failed_checks` (PR 8, 21, 30), `merge_conflict` (PR 14 after PR 13 merged; PR 4), `merged`. Close and dequeue both give `manual`.
- Head push while queued: REFUSED by GitHub ("GH006: Protected branch update failed for refs/heads/s2-push"); the PR head branch is locked while queued. PR 10 merged with its queued head. So a head change cannot remove an entry; it can only happen before enqueue or after removal.
- Convert to draft while queued: NOT removed. PR 12 merged at 03:30:16 while isDraft=true (ConvertToDraft 03:28:08).
- Q5 run fate: removal does not cancel the group run (PR 7 dequeued 03:16:22, run success 03:18:00; PR 11 closed 03:26:14, run success 03:27:54; PR 23 rule removed, run success 04:18:16). gh-readonly-queue refs: see snapshots.
- Re-enqueue of the same head on the same base reuses the group ref name `pr-N-<base sha>`; the ci workflow's concurrency group (keyed on github.ref) then cancelled entry A's still-running run when entry B's run started (PR 26: A run cancelled 04:30:29, B run success 04:32:05). Ref name alone cannot tell attempts apart; run created_at vs entry enqueuedAt can.
- Q4: enqueuePullRequest(jump:true) on a PR that is already queued fails "Pull request is already in the queue"; the waiting entry keeps its place (PR 17 merged last). Jump is only settable at enqueue time; jumping a waiting entry needs dequeue + re-enqueue (new entry ID).
- Q19 (Josh credential): enqueue with jump, dequeue, all succeeded with the-sarge's gh token.
- Q6: W5 (drop required `b`) at 03:41:42 while `b` was pending: queue still waited for `b` (b done 03:45:29, merged 03:45:37). W7 (max_entries_to_build 2) mid-build: no removal, PR 19 merged normally. Merge lands ~10–30 s after the last required check completes.
- Q7: dup.yml job `b` (same app 15368) green early while ci `b` pending: queue waited for ci `b` (PR 20). dup `b` green + ci `b` failed: removed failed_checks (PR 21). Commit status `b` from the-sarge's token (W13) on the group head: no early merge; merged after ci `b` (PR 22). NOTE: PR 20 merged its dup.yml enablement into main, so dup `b` ran on every later group run; it never changed an outcome.
- Q9: W9 (remove merge_queue rule) with PR 23 building and PR 24 waiting: both entries vanished with NO RemovedFromMergeQueueEvent; PRs stay open; PR 23's group run kept going to success; neither merged. After W10 the queue was empty; nothing re-queued.
- Q10: with MERGE_QUEUE=on, PR checks pass via placeholder; mergeStateStatus CLEAN both with the queue rule and without it (W9b) — so after rule loss a placeholder-green PR is directly mergeable. Rerun after deleting the variable re-evaluated vars: attempt 2 ran the real Task steps. Re-ready with the variable on: new run, placeholder.
- Q12: same head, entry A (MQE…Le3E) dequeued (`manual`), entry B (MQE…LfQ0) merged. Receipt-free read: timeline gives Added, Removed manual, Added, Merged, Removed merged; node(id:) of both entries null afterwards. Entry identity after the fact is only recoverable from timeline order + timestamps, not from entry IDs.
- Q13 (agent parts): duplicate enqueue → error "Pull request is already in the queue" (UNPROCESSABLE), no second entry; stale expectedHeadOid (bogus or previous head) → "Failed to add PR #27: expected head oid does not match the current head oid".
- Q14/Q18: draft → job-level if skipped a/b (run conclusion skipped); ready → placeholder; push while ready → synchronize run, placeholder; draft + retarget to alt + ready → real Task (predicate false on non-default base); back to main + ready → placeholder. Runs API pull_requests[] empty for these runs: the PR↔run binding must come from the run's head sha + event, not that field.
- Q17: rerun of a merged PR's group run after merge is allowed and ran (PR 29 run 48715086934 attempt 2 success) with no queue effect.
- Snapshot timing: right after a jump the entry list showed stale positions for a few seconds.

## s15 re-tests (04:49–04:58)
- Timeout (W3c, 1 min): PR 31 with `b` running 200 s merged normally. The response timeout covers a required check reporting, not finishing.
- PR 32: ci.yml made job `b` skip on merge_group → `b` conclusion skipped in the group run → counted as passing; PR 32 merged without `b` running. (This also put the skip into the probe's main.)
- Q17 before merge: PR 30 failed attempt 1 (failed_checks 04:44:02); rerun --failed → attempt 2 success on the same group sha bf4f18df; PR not re-queued.

## Q11 / Q13 with Josh's clicks (05:17–05:28)
- Q11: repo allow_auto_merge=false, yet "Merge when ready" on PR 33 (checks pending) created autoMergeRequest {enabledBy the-sarge, mergeMethod MERGE} + AutoMergeEnabledEvent. When checks went green it was auto-added to the queue (AddedToMergeQueue actor the-sarge 05:27:21) and merged as a squash (title "(#33)"). Armed requests are live even with auto-merge off.
- Cancel button text: "Disable auto-merge" → AutoMergeDisabledEvent reason "Manually disabled by user"; autoMergeRequest null.
- Q13: Josh's click on green PR 35 queued it at once (enqueuer the-sarge). Agent enqueue a minute later: "Pull request is already in the queue"; no change. Native and API admissions are indistinguishable afterwards (same enqueuer and actor login).
- RemovedFromMergeQueue(merged) actor = github-merge-queue; MergedEvent actor = the PR's enqueuer.
