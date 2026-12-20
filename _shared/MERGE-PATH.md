# Certification and Merge Path

This file is the second half of the shared [review-loop protocol](REVIEW-LOOP.md). It owns exact-head local certification, hosted CI, merge-mode dispatch, direct and queue merges, background watchers, interrupted queue submissions, closure receipts, post-merge CI health, and base updates. The review loop owns finding disposition, review and verification, validation timing, and how repositories supply facts and `Review-loop exception:` entries; those exceptions apply to the rules here too.

Consult the [issue-closing rule](#issue-closing-rule) at PR creation and [Go package coverage](#go-package-coverage) when planning applicable tests. For a preparation base update, follow [When the default branch advances](#when-the-default-branch-advances). Enter at [exact-head local certification](#exact-head-local-certification-and-hosted-ci) once bounded review is complete, at [When the default branch advances](#when-the-default-branch-advances) when the base moves after preparation, or at [Outstanding queue submissions](#outstanding-queue-submissions) when resuming a PR that may already be queued.

## Issue-closing rule

When opening a PR whose issue closure depends on a verified [closure receipt](#closure-receipt) (such as an architecture slice child or any issue a caller closes only after verification), use `Refs #N` rather than auto-closing keywords in `queue` mode. Before launching `mq enqueue`, read the PR's `closingIssuesReferences`; if any such issue appears, edit the PR body to `Refs #N` and re-read until it no longer appears.

## Exact-head local certification and hosted CI

Before certifying, confirm a valid [Test Reliability](REVIEW-LOOP.md#repeat-test-reliability) report covers the exact candidate, directly or through a base update that carries review evidence forward. If not, return to the review phase that owes it.

After bounded review, push the final candidate and verify the worktree is clean. Discover the target branch's live mode via [Merge path](#merge-path) before certifying; in `queue` mode, perform the pinned base assessment in [Queue mode](#queue-mode) first. Certify the exact pushed head and base under [validation timing](REVIEW-LOOP.md#validation-timing). Run `task preflight` when available or the repository's documented local equivalents and retain the receipt. Only when rule 3 preserves review after resolving [administrative documentation conflicts](#administrative-documentation-conflicts), use the focused certification below instead.

Before signing the receipt, [reconcile Go package coverage](#go-package-coverage) when required pre-merge CI skips Go tests. Apply the existing reuse rules for qualifying administrative documentation conflicts.

A changed candidate always requires a new receipt before readiness, admission or merge. In `direct` mode, a base advance also invalidates the old receipt. In `queue` mode, another PR landing on the target branch does not invalidate a certified receipt unless the PR branch itself is updated. A change to the PR's own content, in any file type, made outside the review loop's fix and verify steps also returns it to review first, except under the [docs-only polish policy](REVIEW-LOOP.md#finding-disposition); a base update follows [When the default branch advances](#when-the-default-branch-advances).

Hosted CI remains authoritative for clean-runner, operating-system, architecture, secret, and service boundaries that local execution cannot reproduce. A repository may split hosted CI into a fast pre-merge gate (`ci.yml`, such as `ci-required` plus an optional terminal `ci-health` job) and an asynchronous post-merge validation workflow on the default branch (such as `main-ci.yml`). Wait for all pre-merge checks required by the [live merge mode](#merge-path) and repository. Keep asynchronous post-merge validation separate from pre-merge evidence and [closure receipts](#closure-receipt). Diagnose failed CI before deciding what happens next. Product tests, static analysis, races, nondeterministic repository tests, and reproducible tool failures requiring an in-scope change follow [CI repair](#ci-repair). A same-head rerun (direct mode) is allowed only for a demonstrated external infrastructure failure; in queue mode, diagnose failures and escalate exceptional retries or ambiguous outcomes to the owner.

After certification, follow the [live merge path](#merge-path) through a verified [closure receipt](#closure-receipt), checking any declared [post-merge CI health](#post-merge-ci-health-opt-in) as that path requires.

### Go package coverage

When required pre-merge CI skips Go tests, assess impact from the full candidate diff against the assessed base. Include every touched Go package and every affected consumer package, including those with unchanged tests. Trace changes to defaults, zero values and configuration structs through callers that omit the changed setting. Reassess coverage after corrections. Account for every reviewer-reported omission, even in a report with no findings. For each flagged package outside the diff, include it or record why it is unaffected.

At ordinary final certification, follow repository test-selection guidance and apply these minimums per package. Where the repository is silent, use the same rules.

- When you can identify all effects and no full suite is required below, select named tests covering the changed behavior and affected consumers. An isolated read with known callers can be certified with named tests. Run with `-count=1` and verify that each selected test ran. Missing or skipped tests supply no evidence.
- Require complete suites for packages affected by changed defaults, zero-value behavior or shared contracts, including callers that inherit a changed default. Also require complete suites when impact is uncertain or named tests leave gaps, or when the repository or plan requires them. For these packages, run `go test -count=1 <packages...>` without test filters or `-race`.

Count equivalent evidence under [validation timing](REVIEW-LOOP.md#validation-timing). Keep repository requirements for tags, platforms, targeted race tests and stress runs. Record packages, selection rationale, commands and results in the receipt. Resolve coverage gaps and investigate failures before certifying.

### CI repair

After ordinary review, diagnose required hosted failures in either mode. Only one CI-repair review is allowed per PR across pushes and mode changes. Check the PR's review history first. If another product failure requires a second CI-repair review, stop before another repair. Preserve the branch and report the failure evidence, prior review and recommendation through the invoking workflow's decision path. Keep infrastructure, health, conflicts and uncertain submissions on their mode-specific paths.

Before starting a repair and again immediately before pushing it, confirm the live PR head and target still match the failed run's certified head and target. If either changed, preserve any local work and leave the stale repair unpublished. Reassess under the [live mode](#merge-path) changed-candidate or [retargeting rules](#direct-mode) without consuming the CI-repair review. Stop for a decision if the pins cannot be established.

For an authorized product repair, follow [live mode dispatch](#merge-path) to return to draft, fix and test the cause and complete [repeat Test Reliability](REVIEW-LOOP.md#repeat-test-reliability) through all accepted corrections. Push the final candidate. Record the failure, cause, repair, tested head and intended target branch in review history. Confirm the live PR head and target match those pins before dispatch.

Run one fully briefed full-panel `ras-review` of the repaired head even after replacement. Record its use at dispatch. Before disposition, match the returned RAS context (`head_sha`, `base_ref`) to those pins. On missing or mismatched evidence at either check, preserve the branch and stop for a decision without automatically granting another review. This review is outside the ordinary allowance and never restarts initial or replacement review. Enter the [bounded algorithm](REVIEW-LOOP.md#bounded-review-algorithm) at disposition of this review's findings, applying its stops, correction rules and exact-head verification limits. After completion, recertify locally, mark ready and require successful hosted checks for the repaired head and certified base under the live mode’s [direct](#direct-mode) or [queue](#queue-mode) rules.

## Merge path

Every caller uses this single mode-dispatch contract; resolve the shared helper relative to the installed skill root as `<skill-base-dir>/../_shared/scripts/mq` (written `mq` below; requires only `gh`, `jq`, and `git`).

**Target explicitly:** Pass `--repo <owner>/<repo>`, naming the PR's own repository, to every `mq`, `gh pr`, and `gh run` command this file or the [review loop](REVIEW-LOOP.md) calls for. In commands that act on one PR, also name the PR. Examples may omit either for brevity; the commands you run include them, even inside the PR's checkout, because the tools choose different defaults: `mq` reads the checkout's `origin`, while `gh` honors `GH_REPO`.

**Reconcile an outstanding submission first:** A submission is outstanding when the PR was, or may have been, submitted to the queue and its final outcome has not been observed. Admission is not a final outcome. Before dispatching on mode, and whatever the live mode reads, follow [Outstanding queue submissions](#outstanding-queue-submissions).

Run `mq mode --base <target>`, where `<target>` is the PR's live `baseRefName` re-read for that check (omit `--base` only when it is the repository's default branch), before local certification, before every readiness change (`gh pr ready` or `gh pr ready --undo`), and in direct mode again as the final check immediately before `gh pr merge`, always applying the mode read last. That includes readiness changes called for by the exit-code, recovery, and base-update rules below: when the mode stops you, leave the PR's draft status unchanged. If the mode flips to `queue` after valid direct CI completed, issue zero `gh pr merge` commands and switch to [Queue mode](#queue-mode).

- `direct` (exit `0`) → follow [Direct mode](#direct-mode).
- `queue` (exit `0`) → follow [Queue mode](#queue-mode), strictly when `<target>` is the repository's default branch (`mq mode` reports `hold:` for `merge_queue` on a non-default target).
- `hold: <reason>` (exit `3`) → stop immediately with zero ready, enqueue, or merge mutations and report the exact line.
- Exit `20` (unreadable), exit `2` (usage/tooling), unreadable output, or missing `mq` → stop immediately and report; never fall back to legacy merge commands.

## Background watchers

When a ready PR waits only on hosted checks or the merge queue, start a background command that wakes the session when it exits, rather than asking the user to nudge the session. [Direct mode](#direct-mode) watches with `gh pr checks`; [Queue mode](#queue-mode) runs `mq enqueue`, then `mq wait`. This section is procedure, not authority: when an app or harness instruction forbids polling CI, start one only if the user's own instructions authorize it; otherwise report what the PR is waiting on and hand back.

- Keep at most one active watcher per PR head, across workers and coordinator.
- Let the watcher's completion wake you, in place of sleep loops, repeated manual `gh` reads, harness monitor tools (such as Monitor), scheduled wakeups (such as ScheduleWakeup), or cron.
- Where the harness lets you set a background command's lifetime, cover the helper's polling window, or use the longest supported lifetime. `mq enqueue` polls for up to 180 minutes; `mq wait` has no overall limit, so a lifetime that ends first leaves an [outstanding queue submission](#outstanding-queue-submissions). Leave RAS timeouts unchanged.
- Preserve the completion notification, and preserve or print the exit status. `mq` is quiet while polling and reports its result on stdout and stderr, so leave both unredirected.

## Direct mode

Applies when `mq mode` reads `direct`. Mark the PR ready (`gh pr ready`) only after local certification, with the certified head and base still live. Readiness remains mandatory even if CI already passed.

**Required check evidence.** Identify every required check from the repository's validation contract and live target protection, including its expected workflow or provider. Use trusted repository policy and workflow definitions to establish what must run. Decide timing separately for each check, including in mixed workflows.

- **Runs on drafts.** If the check runs the same required validation on drafts and readiness neither requires nor triggers fresh validation, accept a successful result from the draft. Confirm the validation requirements and execution context have not changed. Do not dispatch CI just to obtain a later timestamp.
- **Gated on readiness.** If the check skips drafts or does less work on drafts, or if readiness requires or triggers a fresh run, require a successful run for the current ready cycle. It must start with the latest ready transition or a later qualifying event, such as a push or reopening the ready PR. For portfolio CI, inspect the post-ready `ci.yml` run and every required `ci-*` job (`gh run list --workflow ci.yml --commit <head>`, then `gh run view <id> --json jobs`).

For both paths, identify the current ready cycle and last retarget from the PR timeline. Verify the latest applicable run and attempt from the expected source for this PR, certified head, target branch and certified base SHA. Inspect the run metadata and job steps. Every required check and its underlying validation must succeed. If a workflow can mask a required failure (for example, with `continue-on-error`), verify the underlying result independently or stop. Skips, placeholders, neutral results and older successes superseded by pending or failed runs never qualify. A matching check name or a manual dispatch on the same SHA alone cannot establish coverage. If you cannot establish coverage and no qualifying run is pending or expected, stop and report the gap.

Portfolio CI also requires a successful workflow run. Preserve that requirement wherever repository policy mandates it. Elsewhere, diagnose any failed run before relying on passing required jobs. Accept them only if policy permits and the failure is confined to independent, optional work. Stop if coverage or independence is uncertain.

**Watching hosted checks.** Once the PR is ready, evaluate the evidence immediately. While waiting only on hosted checks, start the [background watcher](#background-watchers).

```bash
gh pr checks <pr> --repo <owner>/<repo> --watch --interval 120 > /dev/null 2>&1; echo "checks watcher finished, exit $?"
```

The watcher's exit is a wake-up, not evidence. On each exit, re-read the PR's live state, draft status, head, target and target tip, then `mq mode --base <target>`. Redispatch on drift. While still open and ready in direct mode, apply the required check evidence above.

- Pending or awaiting registration of an expected run — start a replacement watcher. Earlier checks can end a watch before a required post-ready run registers.
- Required checks failed — diagnose the failure.
- Required checks succeeded — merge only when every review, verification, and validation obligation in the [review loop](REVIEW-LOOP.md) and this file is complete, including the recorded review decision for any base update, the certified base is still the live target tip, and the pre-merge checks below pass.

Check any declared [post-merge CI health](#post-merge-ci-health-opt-in). After health evaluation, confirm the PR is still open, ready and `MERGEABLE` (wait out a transient `UNKNOWN` after a push). Recheck the required evidence against the latest readiness and retarget events. If either changed, withhold merge and reassess under the per-check timing and retargeting rules. Stop and report unreadable or ambiguous history.

Immediately before merging, perform the final dispatch check: re-read live `headRefOid`, `baseRefName`, and `mq mode --base <target>`. Include the live target branch tip from GitHub and read mode last.

On a changed head, target or mode, issue no merge command and [redispatch](#merge-path). A new head needs its own certification and CI. Stop on an unreadable tip. If the tip differs from the certified base, issue no merge command and follow [When the default branch advances](#when-the-default-branch-advances). With a matching tip, only when head, target, and `direct` mode remain unchanged, merge with `gh pr merge --squash --match-head-commit <head>`. The final tip comparison detects drift up to that read. `--match-head-commit` guards only the PR head.

Retargeting a PR invalidates prior hosted CI evidence in every mode, even if the PR returns to its original target. Return an already-ready PR to draft under [live mode dispatch](#merge-path), reassess and certify for the new target, then mark ready and require fresh evidence under that mode after the last retarget. Confirm the new target received the required checks even when changing readiness triggers no workflow.

**Direct-mode merge turns:** In repositories with an active direct-mode merge coordinator (such as GridCast direct operation or an owner-announced rollback turn owner), merges stay serialized one at a time under the turn owner the repository owner names, requested through the channel named in that coordination or rollback announcement; an agent that cannot reach the turn owner directly asks the repository owner to relay the request. Standalone repositories without a merge coordinator need no merge turn.

## Queue mode

Applies when `mq mode` reads `queue` on the repository's default branch. GitHub is the sole authoritative repository-wide merge coordinator and state store: standalone and orchestrator-managed workers across Codex, Claude Code, Antigravity, and future harnesses execute this identical protocol independently against GitHub. Guiding principle: automate the normal path, make failures observable, escalate exceptional ambiguity. Never run `gh pr merge`, `--admin`, or `gh run rerun` on a queue run, and keep repository auto-merge off.

**Initial base assessment (before queue certification):** Pin the live target tip, compare it with the base the review covered, run `git merge-tree --write-tree <pinned-live-tip> <head>`, and apply the contract decision in [When the default branch advances](#when-the-default-branch-advances) for the commits between the reviewed base and the pinned tip. When the merge tree is clean and no intervening commit changes an interface or contract the PR relies on, keep the head without rebasing, complete local certification against that pinned tip, and pass that pinned tip as `--assessed-base` to `mq enqueue`; otherwise update the branch and follow the base-update review and certification path.

**Ready, PR-body check, and admission with `mq enqueue`:** After local certification passes, re-run `mq mode --base <target>`, confirm `closingIssuesReferences` contains no receipt-dependent issue (rewriting to `Refs #N` and re-reading until absent per [issue-closing rule](#issue-closing-rule)), mark the PR ready (`gh pr ready`), and run `mq enqueue <pr> --head <certified-sha> --assessed-base <pinned-sha>` as a [background command](#background-watchers) (adding `--checkout <dir>` if outside the checkout). `mq enqueue` waits for real post-ready `pull_request` required checks on `<certified-sha>`, evaluates any repository-declared trusted-base `scripts/main-ci-health.sh` at `--assessed-base`, reconfirms the live target tip and PR head, and calls `enqueuePullRequest(expectedHeadOid: <certified-sha>)` at most once. Act on `mq enqueue`'s exit code:

- `0` (`admitted`): immediately start the single background `mq wait <pr> --head <certified-sha>` watcher.
- `12` (`head-changed`): convert the PR to draft (`gh pr ready --undo`), assess and certify the new head, mark ready (`gh pr ready`), and run `mq enqueue` again.
- `14` (`base-moved <tip>`): run `git merge-tree --write-tree` and the base-update contract decision against the reported tip; if clean with no contract change, re-run `mq enqueue` with the new `--assessed-base`; otherwise convert to draft (`gh pr ready --undo`), update the branch per [When the default branch advances](#when-the-default-branch-advances), recertify, and mark ready.
- `15` (`refused`): inspect the printed reason: on `mode direct`, switch to [Direct mode](#direct-mode); on `not-ready-on-head`, cycle `gh pr ready --undo` then `gh pr ready` on the certified head; on `pr-checks-failed`, diagnose the PR run; on health refusal, hold admission and report the health output and linked incident per [Post-merge CI health](#post-merge-ci-health-opt-in); on `already-queued` or any other refusal, report the precondition and escalate rather than retrying blindly.
- `20` (`uncertain` or unreadable): **never automatically resubmit** merely because a later read shows the PR unqueued; stop and report the live GitHub state to the owner.
- `2` (usage or local tooling failure): stop and report.

**Observing with `mq wait`:** Allow at most one active watcher per `(repo, pr, head)` (`mq wait` enforces a local atomic PID lock and exits `20` without polling if another local watcher is alive). Never publish local paths, PIDs, raw session IDs, or review-tool state in GitHub PR comments. Act on `mq wait`'s exit code:

- `0` (`merged`): closure evidence is verified on GitHub (`landed` SHA, `run`, `url`); proceed to post-merge closure per [Closure receipt](#closure-receipt).
- `10` (`removed`): inspect the printed `reason` (`failed_checks` or `merge_conflict`) and `url`: a product, test, lint, race, or nondeterministic repository test failure follows [CI repair](#ci-repair); a `merge_conflict` converts to draft for a certification-phase base update; a `ci-health` red-trunk ejection or suspected infrastructure flake stops and reports the run URL to the owner rather than re-enqueueing automatically.
- `16` (`withdrawn`): human dequeue — stop and wait for the owner's direction.
- `11` (`closed`): the PR closed without merging; stop with no merge closure.
- `12` (`head-changed`): convert to draft (`gh pr ready --undo`), assess and certify the new head, and mark ready.
- `13` (`merged-unverified`): stop immediately, leave child issues, live labels, tracker, journal, OmniFocus, and successor dispatch untouched (any committed frontier prediction that landed remains provisional only), and report the evidence to the owner.
- `20` (`indeterminate` or active-watcher lock refusal) or `2` (usage/tooling): stop, withhold closure, and report to the owner.

### Outstanding queue submissions

This applies in every merge mode and to whichever session now owns the PR, including an explicit replacement session. How the result was lost does not matter: a killed or timed-out command (such as exit `130` or `143`), a session that ended during or between `mq enqueue` and `mq wait`, or a rollback to `direct` mode. An explicit exit `20` is different: follow its stop-and-report rule above.

Reconciling only observes; it never changes the PR or submits it. Preserve a watcher that is still active. Otherwise confirm the prior operation has stopped, then run `mq status <pr> --head <certified-sha>` once and act on its `state`:

- `queued` or `merged` at the exact certified head: run `mq wait <pr> --head <certified-sha>` to resume watching or verify closure.
- `closed`: stop with no merge closure.
- `head-changed` with a non-null `landed_sha`: the PR landed at a different head. Handle it as `13` (`merged-unverified`) with the mismatch evidence, and do not convert to draft.
- `head-changed` with a null `landed_sha`: once the PR is confirmed open, the old submission is no longer outstanding. Return to [Merge path](#merge-path) with the new head as a changed candidate. Unless the live mode stops you, convert the PR to draft (`gh pr ready --undo`), complete the review and certification that mode requires, then mark it ready again.
- `open-unqueued` (including after an interrupted `enqueue`, removal, or withdrawal), or ambiguous or unreadable state: **do not auto-resubmit** — report live GitHub state and escalate to the owner.

## Closure receipt

Journal accounts, deferred-finding revalidation, explicit child issue closure (when `Refs #N` was used), effective successor readiness/frontier activation, and tracker or OmniFocus updates require a verified closure receipt; none may run on `merged-unverified`, `indeterminate`, or a `hold:` line.

- **Queue mode:** `mq wait <pr> --head <certified-sha>` exit `0` (`merged`), confirming directly from live GitHub state: exact certified `headRefOid`, expected target branch, landed `mergeCommit.oid` ancestry (`compare/<landed>...<target>` is `identical` or `ahead`, allowing subsequent merges on the target), exactly one matching `.github/workflows/ci.yml` `merge_group` run on the landed commit, attempt 1 `completed`/`success` with every required `ci-*` job (and its required task/health step, never `skipped` or `Placeholder`) completing at or before `mergedAt`, and no pre-merge rerun (`attempt >= 2` started after `mergedAt` is ignored and cannot retroactively rescue a failed or missing attempt 1; any pre-merge rerun escalates as `merged-unverified`). Asynchronous post-merge validation (such as `main-ci.yml`) remains separate and never substitutes for pre-merge evidence.
- **Direct mode** — exact-head local certification receipt, [required check evidence](#direct-mode) for the certified head and base (record the applicable runs and results, including any reused draft checks), pre-merge health verdict when declared, and the PR’s landed squash commit reachable from the target branch. Verify that commit’s sole parent equals the certified base, even if the branch has since advanced. If the parent differs or cannot be established, withhold closure and dependent actions. Report the landed SHA, certified base and any observed parents.

With a verified receipt, follow [post-merge completion](#post-merge-completion) for work owed and authorized by the invoking workflow. Preserve its ordering and prerequisites. Observation alone grants no authority to make changes.

## Post-merge CI health (opt-in)

When a repository declares a **post-merge CI health query** (conventionally executable `scripts/main-ci-health.sh` at the trusted base revision, returning JSON with `state` in `green`, `pending`, `red`, or `unknown`, `main_sha`, `authoritative_run_id`, optional `incident.number`, and optional `authorized_recovery: true`, exiting `0` on `green`/`pending` or authorized recovery, `1` on unauthorized `red`, `2` on unauthorized `unknown`) and optionally a **verified base ref**, this contract applies consistently across direct-mode pre-merge, queue admission, and terminal `ci-health` verification. Repositories without `ci-health` or `scripts/main-ci-health.sh` skip it with no behavior change.

- **Verdicts:** `green` and `pending` allow unrelated work to proceed. `red` and `unknown` hold unrelated merges and new unrelated queue admissions; report the health output and linked incident if present. Only a targeted fix-forward or revert PR resolving that failure (or an explicit owner-authorized override) may land while health is `red` or `unknown`.
- **Recovery authorization (operator-only):** Because repository agents authenticate as the repository owner (`the-sarge`), **agents are strictly prohibited from creating recovery authorization comments (`<!-- mq-health-recovery:v1 ... -->`) without Josh's specific authorization for that exact recovery.** When Josh authorizes a recovery PR for a `red` trunk, the authorization is an **unedited GraphQL PR comment** (`lastEditedAt == null`, `author.__typename == "User"`, `author.login` matching the repository owner or explicitly configured `MQ_HEALTH_AUTH_LOGIN`) using the single canonical marker `<!-- mq-health-recovery:v1 pr=<N> head=<40-hex> incident=<N> run=<id> -->` bound to the recovery PR, exact certified head SHA, open incident issue number, and failing authoritative run ID. Any edit to the comment, new push to the PR, different incident, or newer failing authoritative run under the same incident invalidates it automatically. Every eligible verdict (`green`, `pending`, and authorized `red`) must report a 40-hex `main_sha` matching the assessed and confirmed target tip; `unknown` states escalate to the operator and are never admitted automatically unless a separately approved base-binding recovery contract is defined.
- **Health invocation interface (all four contexts):** Repository health code (`scripts/main-ci-health.sh`) owns comment evaluation, its own execution deadline, and safe diagnostic generation (emitting actionable diagnostics outside raw sensitive output / in structured `reason`); the shared `mq` helper consumes the documented JSON result and surfaces actionable diagnostics without imposing an arbitrary extra timeout. Repository health code applies identical recovery-binding semantics across all four execution contexts without relying on `.git` metadata or candidate files: (1) **queue admission (`mq enqueue`)** extracts `--assessed-base` with `git --no-replace-objects archive` into a temporary directory (no `.git`) and invokes `./scripts/main-ci-health.sh` with `GITHUB_REPOSITORY`, `MQ_PR`, `MQ_HEAD_SHA`, and `MQ_BASE_SHA`; (2) **direct-mode pre-merge** extracts the confirmed target tip the same way (`git --no-replace-objects archive <base> | tar -x -C <tmp>`) and runs `./scripts/main-ci-health.sh` with the same four environment variables immediately before `gh pr merge` (keeping existing serialized merge turns and exact-head recertification rules unchanged); (3) **GitHub Actions `pull_request` `ci-health`** checks out the branch-qualified trusted default branch (`refs/heads/<default_branch>` via the supported output-capable `actions/checkout` pin and a unique non-reserved step `id`, emitting that single resolved commit SHA in `steps.<id>.outputs.commit`, or legacy `github.event.pull_request.base.sha` in direct-only workflows) and reads `github.repository`, `github.event.pull_request.number`, `github.event.pull_request.head.sha`, and that resolved immutable SHA as `MQ_BASE_SHA`; and (4) **GitHub Actions `merge_group` `ci-health`** validates `github.event.merge_group.base_sha` as an exact 40-hex SHA in a pre-checkout `Validate trusted base` step before checking out `github.event.merge_group.base_sha` (failing closed via a git-illegal sentinel if missing, never falling back to `pull_request` or empty `ref`), passes that same `github.event.merge_group.base_sha` as `MQ_BASE_SHA`, and resolves PR `#N` and `headRefOid` from live `mergeQueueEntry.headCommit.oid == github.event.merge_group.head_sha`.
- **Queue mode:** `mq enqueue` preflights local checkout and trusted-base object availability before polling, runs the repository's trusted-base `scripts/main-ci-health.sh` from `--assessed-base` after post-ready `pull_request` checks pass (callers cannot omit or substitute another command), and unconditionally reconfirms the live target tip, health `main_sha`, PR head, open-PR uniqueness, and ready cycle immediately before calling `enqueuePullRequest`. Inside `merge_group`, a separate terminal `ci-health` job (`needs:` all other required `ci-*` jobs, checking out the trusted base SHA on its own clean runner) runs after integration checks succeed to catch any trunk failure that occurred while queued or during integration. If `ci-health` fails and ejects an unrelated queued PR, `mq wait` exits `10` with the run URL and the agent escalates to the owner rather than re-enqueueing automatically. Because GitHub Actions has no synchronous pre-merge webhook, any `green`/`pending` → `red`/`unknown` transition in the residual platform window between `ci-health` completing and `MergedEvent` is mitigated post-merge by coalesced validation and incident reporting.
- **Verified base ref (optional):** discover any repository-declared verified base ref from repository documentation or documented health query output, and resolve its revision when available; never invent a fallback ref when none is declared or reported. During a `red` or `unknown` hold, unaffected new work may start from that verified base ref while in-flight work finishes in draft, then reconcile onto the recovered default branch before review and merge under the repository's existing preparation and mode-specific certification rules (starting from a verified base ref does not promise continuous isolation once preparation fetches the default branch tip).
- **Automated-incident OmniFocus exclusion:** when a repository declares an OmniFocus exclusion scoped narrowly to automatically managed CI incident issues, omit those automated incident issues from OmniFocus mirroring (both orchestrated and standalone); ordinary follow-up issues created from them retain normal OmniFocus updates.

## When the default branch advances

In either mode, convert an already-ready PR to draft before pushing a base update (`gh pr ready --undo` under [live mode dispatch](#merge-path)). For a clean queue advance requiring neither update nor review, record the new assessed base and retain the certified head and ready state.

Update the branch (rebase or merge, as the repository does) only in one of two phases:

- **Preparation:** before the [code-review preparation pass](REVIEW-LOOP.md#code-review-preparation-pass) pins the candidate, under the update rules in its first step. No base-update review is owed.
- **Certification:** when you are about to certify and integrate. In direct mode where a coordinator grants merge turns, finish review, fixes, verification, and any owed replacement review while queued; update the branch and start local certification only once you hold the turn. In `queue` mode, assess intervening commits with `git merge-tree --write-tree` per [Queue mode](#queue-mode) without rebasing unless a conflict, PR-content edit, or contract change requires a branch update; a clean, non-contract advance records the new `--assessed-base` and carries the reviewed head forward without rebasing.

For both the initial queue assessment and an `mq enqueue` exit 14, check whether intervening changes preserve test assumptions before carrying coverage forward. When required pre-merge CI skips Go tests, reassess [Go package coverage](#go-package-coverage) against the prospective merge tree, including new callers or tests in previously covered packages. If the head cannot exercise the required tests or a receipt being reused no longer covers them, treat that gap as a testing contract change and follow the branch-update and recertification path below. For example, a clean merge can still omit a test from discovery. Treat invalidated assumptions as a change to the testing contract under rule 2 and follow the existing branch-update path. If impact cannot be established, use the existing decision path. Keep coverage for unrelated advances without dispatching a same-head comparison.

After a certification-phase update (or when assessing an intervening base advance in `queue` mode), decide review once, in this order:

1. If the update needed conflict resolution or edits to the PR, run one review of the updated head unless the only edits resolved [administrative documentation conflicts](#administrative-documentation-conflicts). For a qualifying resolution, continue to rule 2.
2. Otherwise, if the new base changes an interface or contract the PR relies on, or you have another specific reason a reviewer must judge the new base against this PR, record the reason and run one review of the updated head.
3. Otherwise, run no review. The review and verification evidence carries forward. Touching the same files is not by itself a reason.

When a base-update review is owed, include the [standard review briefing](REVIEW-LOOP.md#review-briefing) plus the base change, the conflict resolution or recorded reason, and the PR's review history. This review sits outside the ordinary review budget and does not restart the initial-plus-replacement sequence: disposition its findings, fix accepted `fix-now` findings and verify them at the exact pushed head unless every one is docs-only polish, run no further review, and apply stops as usual. If, after rule 3 carried the evidence forward, you discover another required edit, reassess the entire update from rule 1. Any unrelated edit is a candidate change.

After a certification-phase branch update, mark ready again only after local certification. In [Direct mode](#direct-mode), apply the required check evidence rules to the updated head and base. In [Queue mode](#queue-mode), certify the updated head locally and require a successful post-ready `ci` run on it before admission with `mq enqueue`. Record every base update in the PR's review history (and every queue base assessment): old and new base SHAs, reviewed and updated heads, conflicts (none, or the files), the phase, and the review decision with its reason.

## Administrative documentation conflicts

For an actual conflict during a certification-phase update on the same target, compare the reviewed and updated PR diffs against their respective bases. Inspect incoming commits, each conflict and the final resolution, including cleanly merged changes. Confirm that every edit beyond clean integration only reconciles existing administrative facts, such as progress markers, tracker links or release entries. Preserve both sides' applicable facts and the reviewed implementation. A Markdown extension alone proves nothing. Resolutions that change behavior, requirements, acceptance criteria, instructions, tests, executable inputs or validation obligations never qualify. If the resolution is mixed or uncertain, use ordinary review and certification.

Use focused certification only if rule 3 carries review forward for such a resolution. Otherwise follow the ordinary certification rules.

- Run the documentation checks on the new head (at least `git diff --check` against the new base) and confirm the reconciled facts. Record the resolution and why the incoming changes leave the reviewed work valid.
- Reuse only completed, passing results for the same obligation and configuration whose inputs and coverage are demonstrably unchanged from the actual tested revision. Include incoming code, dependencies, test fixtures and affected consumers in that assessment. Run every affected, missing, failed, interrupted or uncertain check and any check explicitly required on the new head. Honor explicit fresh-run requirements, including mandatory whole-suite commands. Resolve any failures before certifying.
- Record a new receipt for the exact updated head and base, listing fresh checks and linking each reused result to its original head, base, command, configuration and reason it still applies. Never carry forward hosted checks. Follow the usual ready, CI, health and merge rules.

## Post-merge completion

With a verified [closure receipt](#closure-receipt), complete these steps in order.

1. **Only for a merge to the default branch**, record the completion account with the [`dev-journal`](../dev-journal/SKILL.md) skill without RAS. **NEVER draft or reserve the journal account before the main work has merged.** That skill defines journal completion and journal-pending. Continue after acceptance or a journal-pending report.
2. [Revalidate every pending `defer`](#deferred-finding-revalidation) against the landed commit. File surviving follow-ups as required by the caller even when mirroring is disabled.
3. Use [omnifocus-cli](../omnifocus-cli/SKILL.md) to complete the relevant task and add the surviving follow-ups, honoring any declared [automated-incident OmniFocus exclusion](#post-merge-ci-health-opt-in) and the caller’s mirror policy.

### Deferred-finding revalidation

A `defer` is dispositioned mid-loop but filed after merge. Fixes for other findings land in between, so a deferred finding can be silently resolved by the very PR that deferred it. A squash merge also makes the review head unreachable from the merged history, so a follow-up that cites only that head cannot be checked later.

Before filing any deferred finding as a tracked follow-up:

- Re-check the claim against the **merged** commit, not the head that produced it. Read the code at the cited location.
- Drop it silently if the merge already resolved it. This is not reclassifying to advance the loop — the loop is over.
- Record the merged SHA it was validated against and the current `file:line`. Never cite only the review run ID or the review head.
- If the cited symbol, file, or seam no longer exists, say so in the follow-up instead of restating the original finding text.

This applies to every deferred finding, including ones a verification run still lists as open, and to findings produced by an exact-head verification that later commits superseded.
