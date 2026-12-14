# Merge queue design

Date: 2026-12-10
Status: draft for approval; Josh's decisions recorded 2026-12-10; revised after RAS consideration `20261210T154351-96689b3d954c6f9bf6f95912`; final consideration `20261210T221025-e0f52445d9baaf0750f9fd1a` findings (19, none critical) are carried into the implementation plan; amended 2026-12-14 in `docs/superpowers/plans/2026-12-10-merge-queue.md` with the clarified GridCast program Phase 6 cross-harness architectural objective (Codex, Claude Code, Antigravity, and future harnesses), six cross-harness acceptance criteria, and integration with GridCast's Phase 4 fast pre-merge gate (`ci-required`) and post-merge `main-ci.yml`. Where this historical 2026-12-10 design body conflicts with the 2026-12-14 amended implementation plan on GridCast pre-merge receipt requirements (`ci-required` only, keeping asynchronous `main-ci.yml` evidence separate) or cross-harness acceptance criteria, the amended implementation plan governs.

## Summary for Josh

**What:** replace GridCast's merge turns (a token passed between orchestrator sessions) with GitHub's built-in merge queue. An agent that has finished review and local certification marks its PR ready, puts it in the queue with one command, and waits with a second command. GitHub tests each PR on top of the current `main`, one at a time, and merges it if every required lane passes.

**Why:** today every merge to `main` makes every other certified PR out of date, so it must rebase, recertify and rerun about 40 minutes of hosted CI. The merge-turn protocol exists only to schedule around that. It lives mostly in Claude memory, needs an orchestrator session to hold the token, and Codex or Grok sessions cannot take part. The queue removes the cause: once a PR has been prepared for review, nobody rebases it because another PR merged, and any agent that can run `gh` takes part.

**Decided by Josh (2026-12-10), taking the recommendations:**

1. Adopt the queue for `GridCastIO/gridcast` as a "merge-queue variant" of the portfolio CI standard. GitHub offers merge queues only on organization-owned repositories, so personal-account repositories (`acgo`, `sctp`, `ras` and the rest) keep today's flow.
2. Remove the admin bypass from gridcast's ruleset. The three outage cases are in [Outages and priority](#outages-and-priority).
3. Cut over during WB-G3 and Block-dedup, with the qualification and canary steps in [Rollout](#rollout).
4. **Lanes really ran:** every lane runs in every queue run, with no event-based skip, and `ci-required` checks the workflow's shape inside each queue run. The remaining gap, a PR that breaks `ci-required`'s own setup, is accepted (see [Every lane really runs](#every-lane-really-runs)).
5. **Base changes after enqueue:** hosted CI is the check for a contract change that merges ahead of a queued PR without a text conflict. Agents still assess the base right before enqueueing, and orchestrators still hold a slice until the slices it depends on have merged (see [Base changes](#base-changes)).

## Intent

Josh runs several program orchestrators, `/planit` sessions and one-off sessions against gridcast at once, with Claude, Codex and Grok agents. He first asked for "Marge", a dedicated merge-coordinator session that every session would ask for a merge turn. Looking for prior art turned up GitHub's merge queue, which removes the need for turns instead of managing them. A trial on 2026-12-10 (below) confirmed it works for gridcast's flow and found five gaps; this design closes them.

## Goals

- Any local agent session (Claude, Codex, Grok) merges a gridcast PR safely by following skill text alone: no protocol to learn, no session to message.
- At most one full hosted gridcast run used for merging is in flight at a time, as today, apart from the brief overlap a jump or removal leaves before the obsolete run is cancelled.
- After the preparation pass pins a candidate, it is not rebased, recertified or rerun because a different PR merged first. The preparation pass itself still updates a draft whose base is behind, as today; that update causes no rerun cascade.
- Josh can still move a PR to the front.
- The merge rules live in the skills, the CI standard and the repository, not in any agent's memory.

## Non-goals

- Queues for personal-account repositories (GitHub does not offer them) or for `GridCastIO/quicquic-go` (not on the CI standard; Josh excluded it from the review-loop work).
- Changing the review loop beyond its certification, merge and closure-receipt steps. RAS, finding disposition, review budgets and journaling are untouched.
- Merging several PRs in one queue group, or speculative parallel builds. Both are later tuning knobs.
- Changing the deep-CI, diagnostics or release workflows.
- Merging from cloud sessions. Claude's hosted GitHub proxy rejects GraphQL-backed `gh pr` commands (skills README), so cloud sessions cannot merge gridcast PRs today either, and `mq` uses GraphQL too.
- New `mq` subcommands for withdrawal or history. Withdrawal uses GitHub's own interface, and receipts hold the history.

## Anti-goals

The change fails, even if the queue works, when:

- in queue mode, a PR merges without every required lane having run on exactly the commit that becomes `main`, beyond the residual case accepted in decision 4 (in direct mode, including a fallback, today's evidence standard applies: full PR-level runs on the exact head plus strict up-to-date checking, with GitHub's squash creating the landed commit);
- placeholder results satisfy a direct merge, during cutover, rollback or at any other time, beyond the window direct mode already has between a PR being marked ready and its post-ready run registering (see [Switch procedures](#switch-procedures));
- an agent treats a PR thrown out of the queue as merged (the trial showed the PR still looks green from the outside);
- repository auto-merge is turned on (GitHub's "Merge when ready" button can still arm a native queue request; only Josh uses it, see [Outages and priority](#outages-and-priority));
- the change adds a new approval gate;
- a merge goes around the queue through the admin bypass.

## Approaches considered

| Approach | Trade-offs | Outcome |
| --- | --- | --- |
| **Marge**: a standing coordinator session per repository with a written ledger; every session messages her for a turn | Works with today's CI unchanged. Every agent must learn and follow a messaging protocol; Codex and Grok cannot reliably reach a Claude session; one session is a single point of failure; reruns remain whenever something merges outside her | Rejected in favour of removing the cause |
| **PR labels as the queue** (request and grant labels) | Any agent with `gh` can take part | Rejected: the CI standard forbids certification labels and out-of-band review state in GitHub |
| **GitHub's built-in merge queue** | Removes the rebase-and-rerun cascade; every agent takes part through `gh`; needs CI-standard, review-loop and workflow changes | **Picked** (Josh chose the trial and then this design, 2026-12-10) |
| **Third-party queues** (Mergify, Graphite, Aviator, Trunk) | Priority lanes and batching | Rejected: they need access to the private repository and add nothing gridcast needs |

## Trial evidence

Run on 2026-12-10 in a private scratch repository, `GridCastIO/merge-queue-trial` (since deleted). It used a ruleset shaped like gridcast's and gridcast's own `scripts/ci-classify.sh`: 11 PRs, about 16 runner-minutes. It used GitHub-hosted runners, so it did not qualify GARM routing or gridcast's real workflow; [Rollout](#rollout) step 4 does.

| Question | Result |
| --- | --- |
| Allowed on a private repository under the Enterprise plan? | Yes, as a `merge_queue` rule in a repository ruleset |
| Can a draft PR be queued? | No |
| Is a wrong expected head refused? | Yes, both by `gh pr merge --match-head-commit` and by the API's `expectedHeadOid` |
| One build at a time? | Yes with build concurrency 1. The second PR was tested on the first one's merged commit with no rebase, and the tested commit became `main` exactly |
| Squash commit title | PR title plus `(#N)`, as today |
| Secrets in queue runs | Present |
| Docs-only classifier in queue runs | Correct for docs and code PRs, though `GITHUB_BASE_REF` is unset; the classifier then tries the remote's symbolic HEAD before `main` |
| Failing queue run | PR removed with reason `failed_checks`; the PR behind it is rebuilt without it |
| **Gap 1:** `gh pr merge` | Always goes through auto-merge, which is off in gridcast, so it fails. The GraphQL `enqueuePullRequest` call works with auto-merge off |
| **Gap 2:** admin bypass | `gh pr merge --admin` merged directly, with no queue run |
| **Gap 3:** detecting removal | The PR stays "clean" with green PR-level checks; `gh event listen` fired nothing in six minutes; `gh pr checks --watch` exited with success after 2 seconds |
| **Gap 4:** rerunning a failed lane | The rerun starts on the abandoned queue commit and passes, but the PR is not put back in the queue |
| **Gap 5:** jump | The jumped PR goes first and the others are rebuilt. The displaced run is not cancelled: it runs alongside the jumper and its result is discarded |

## Design

### The queue switch

Gridcast is in one of two settled modes. The workflow and the skills read the mode from GitHub, not from a document, because a document can lag and an agent following a stale one would merge on placeholder checks.

- **Queue mode:** the ruleset for `main` has the `merge_queue` rule and matches the [approved policy](#the-approved-policy), and the repository variable `MERGE_QUEUE` is exactly `on`. PR-level checks are placeholders, and the full gate runs in the queue.
- **Direct mode:** no `merge_queue` rule for the target, and either `MERGE_QUEUE` is absent or the target is not the default branch (placeholders never run for other targets). Behaviour is exactly today's: full PR-level runs on ready, strict up-to-date checking, and the existing review-loop path, including one merge at a time per repository (see [Outages and priority](#outages-and-priority)).
- **Hold:** anything else. Agents neither ready, enqueue nor merge, and report the reason to Josh. The reasons are:
  - `transition`: the queue rule is present and `MERGE_QUEUE` is not `on`. This is the safe middle state of both switch procedures: GitHub blocks direct merges, and PR-level runs are full.
  - `unsafe`: `MERGE_QUEUE` is `on` and the default branch has no queue rule. Placeholder jobs that start after the rule is lost fail, because each checks for the queue rule (see [CI workflow](#ci-workflow-gridcast-ciyml-merge-queue-variant)); placeholder results that went green before the loss survive and can satisfy a direct merge, so recovery reconciles those heads (see the owner procedures in the CI standard's `migration.md`).
  - `policy`: the queue rule is present but the effective settings or the workflow differ from the approved policy, or the repository allows forking.
  - `value`: `MERGE_QUEUE` has any value other than `on` (Actions compares strings case-insensitively, so `ON` would turn placeholders on), or an organization-level variable of the same name exists.
  - `indeterminate`: a setting could not be read, including an API error or a permission-masked `404`. This uses up no retry.

`mq mode [--repo <owner/name>] [--base <branch>]` prints `queue`, `direct` or `hold: <reason>`, for the PR's actual target (default: the repository's default branch), and exits 0 only for `queue` or `direct`. The shared review loop picks its path from it. Once a PR is in the queue, a later change of mode does not end its attempt: `mq wait` keeps following the entry until it merges or is removed. Only Josh changes the ruleset and the variable, using the [switch procedures](#switch-procedures). Agents never edit either; holding Josh's admin credentials does not change that.

### The approved policy

`mq mode` compares the live settings to an approved policy that does not come from the live workflow or ruleset, so dropping a lane from both at once cannot redefine the gate. The policy is a committed file in gridcast, `.github/merge-queue.json`, read from the tip of the target branch. It lists:

- the seven required check names (`ci-required`, `ci-native-linux-arm64`, `ci-native-macos-arm64`, `ci-native-windows`, `ci-desktop-web`, `ci-desktop-macos`, `ci-desktop-windows`, the job names in today's `ci.yml`) and their expected source, the GitHub Actions app;
- the queue parameters (below);
- strict checking off, squash-only merges, pull requests required, force-push and deletion protection, no bypass actors, repository auto-merge off, and forking disallowed.

`mq mode` checks each of these against the effective rules for the target (including rules inherited from the organization), the ruleset's bypass list, and the repository's auto-merge setting. It also runs the [shape check](#every-lane-really-runs) on the workflow at the target tip, so a direct-only workflow that merely has the seven job names fails. A missing or unreadable bypass list is `indeterminate`, not "no bypass". Changing the policy file is a reviewed code change, and Josh changes the ruleset to match.

### The path of one PR

1. **Review** on a draft PR, unchanged. The preparation pass may update the draft's base as today.
2. **Base check.** If `main` has advanced since the review base, apply today's base-update decision with a pinned conflict check (`git merge-tree --write-tree <certified-or-candidate-head> <fetched main>`), without updating the branch. A conflict, or a recorded reason that the new base changes a contract the PR relies on, means: update the branch, then run the base-update review as today. Otherwise carry the evidence forward and record the assessed base.
3. **Local certification** of the PR head, recorded against the base it was reviewed and assessed on. It needs no turn. Another PR merging no longer invalidates the receipt; a change to the candidate or an update of its branch still does.
4. **`gh pr ready`.** The agent that certified the head owns every step from here. `mq enqueue` (step 5) waits for the post-ready run itself: the `ci.yml` run for the `pull_request` event on the certified head, for the PR's current target, created after the PR's latest ready-for-review timeline event. It requires every placeholder job in that run to succeed. A PR retargeted after that run needs `gh pr ready --undo` and `gh pr ready` to get a run for its new target. Placeholders exist only because GitHub requires the checks to pass on the PR before it can be queued; they are never merge evidence. A draft-phase `skipped` result is not that run.
5. **Re-check the base** as in step 2 if `main` moved since certification, then **enqueue** with `mq enqueue <pr> --head <certified-sha>`, run as a background watcher because it may wait for the post-ready run. After that wait, and immediately before the enqueue call, `mq` fetches `main` again: if it moved since the assessed base, `mq` runs the pinned conflict check and refuses on a conflict, and the agent repeats step 2 for a recorded contract reason. Decision 5 covers any change that merges after this last read. On success `mq` prints an attempt handle (see [The `mq` command](#the-mq-command)). It refuses unless all hold: `mq mode` is `queue`; the PR is open, not a draft, targets the default branch, and comes from the same repository; the live head equals `--head`; and the identified post-ready run succeeded on that head.
6. **Wait** with `mq wait <handle>`, run as the background watcher. The agent records the handle in its thread and in any completion report, so another session can resume it. Its outcomes are listed under [The `mq` command](#the-mq-command).
7. **Merged and verified:** journal, deferred-finding revalidation, tracker and OmniFocus, unchanged, citing the receipt's landed SHA and queue run.
8. **Removed:** diagnose the queue run's log as today, against the group base recorded in the receipt.
   - A product, test, lint or race failure returns the PR to draft (`gh pr ready --undo`), then through implementation, review and certification.
   - A demonstrated infrastructure failure allows one re-enqueue of the same head, replacing today's one same-head rerun: `mq enqueue <pr> --head <sha> --retry-of <handle> --infra-retry "<diagnosis>"`, where the handle's outcome is `removed`. `mq` refuses a same-head enqueue after any removal without those, and refuses to retry a retry.
   - Never `gh run rerun` a queue run (gap 4).
   - A removal for conflicts, or a failure the diagnosis traces to the group base rather than the PR, means updating the branch: a certification-phase base update as today, then recertification and enqueue of the new head.
9. **Anything else** (`merged-unverified`, `superseded`, `indeterminate`): see the outcome list. No closure step runs on an unverified merge.

The direct path stays today's text, including the skipped-draft safeguard.

### Every lane really runs

GitHub treats a `skipped` or `neutral` required check as passing, and the queue merges before any agent looks. So queue-mode protection comes from three layers, as Josh decided (decision 4):

1. **One audited job shape.** Every lane job uses the one canonical placeholder predicate (see [CI workflow](#ci-workflow-gridcast-ciyml-merge-queue-variant)), written from the `github` and `vars` contexts because `runs-on` cannot read `env`. The predicate is false for every `merge_group` event because it requires `github.event_name == 'pull_request'`. The job's condition is true for every `merge_group` event. The runner expression uses the predicate; the placeholder step's condition is exactly the predicate; every real step carries exactly its negation and no other condition. Exactly one real step is the task step, `run: task ci-<lane>` with nothing else, and no step or job sets `continue-on-error`, so a failing task fails the job. `actions/checkout` has no `ref`, `repository` or `path` input, there is no second checkout and no `working-directory`, so each lane tests the run's commit. In a queue run every real step therefore runs.
2. **Shape check inside the queue run.** In a `merge_group` run, `ci-required` first runs the shape check against the workflow at the group commit and the approved policy. It fails if any of the seven jobs is missing or departs from that shape (the shape check compares the predicate text in each place with the canonical text), and it rejects forms the variant does not support (array or matrix `runs-on`, job containers, services). A PR that breaks another lane's setup therefore fails its own queue run. The shape check is a script vendored into gridcast from the CI standard, as `ci-classify.sh` is today, with no network fetch and only tools the xlarge runner already provides; qualification runs it on a clean GARM runner.
3. **Source pinning.** The ruleset requires each check from the GitHub Actions app, so a same-name status from another integration cannot satisfy it.
4. **Policy check inside every run.** The placeholder step and, in a queue run, `ci-required` read the effective branch rules for the target and compare the required checks and queue parameters with the approved policy, failing on any difference. A ruleset that drifted (for example back to four required checks) therefore blocks both helper and native admission, and fails any queue run, instead of letting a group land on fewer lanes. The residual case is drift that removes `ci-required` itself from the required list.

`mq wait` then confirms after the fact, from the run's job and step records, that in each of the seven jobs the `task ci-*` step concluded `success` and the placeholder step was skipped, and that the run's commit is the landed commit (see [The `mq` command](#the-mq-command)).

**Accepted residual risk:** a PR that changes `ci-required`'s own job or the vendored shape check can disable the shape check for its own queue run. That takes a specific edit to `ci.yml` or the audit, every such PR still goes through RAS review, and `mq wait`'s after-the-fact check reports a skipped lane as `merged-unverified`. A stronger control (an organization-level required workflow kept in another repository) was considered and not chosen.

### Base changes

As Josh decided (decision 5), hosted CI is the check for an unforeseen contract change that merges ahead of a queued PR without a text conflict. What stays with agents and orchestrators:

- The base check with a pinned conflict check before certification, and again right before enqueue when `main` has moved (steps 2 and 5).
- A program orchestrator enqueues a slice only after every slice it depends on has merged. Two slices whose changes together unlock a common successor are sequenced: the second enqueues only after the first has merged and the second's committed frontier prediction has been revalidated against that merge. If the prediction changed, the product PR is corrected and goes through the gates for its new head.
- The receipt records the assessed base and the actual group base, so a failure that appears only on the group base is diagnosed against that base.

### Outages and priority

- The queue is first come, first served.
- **Jump:** only when Josh asks for it, and any session may carry it out with `mq enqueue <pr> --head <sha> --jump`. Healthy CI is assumed. `mq` cancels only runs it can prove obsolete (see [The `mq` command](#the-mq-command)). How a jump treats a PR already waiting in the queue is qualified in the scratch rehearsal before the skills describe it.
- **Withdrawal:** GitHub's own "Remove from queue" control (or the GraphQL `dequeuePullRequest` mutation), by Josh or at his request. No new `mq` subcommand.
- **Queue-only outage** (GitHub's queue is broken, CI is healthy): Josh runs the [rollback procedure](#switch-procedures). Direct mode uses today's evidence standard, which Josh accepted for this case: full PR-level runs on the exact head and strict up-to-date checking. Under ordinary squash, the landed commit is a new commit created after PR CI, as today.
- **Direct-mode serialization:** whenever gridcast is in direct mode, merges stay one at a time, as today. The shared review loop's direct path keeps that rule, and the session Josh names in rollback step 1 grants the turns until the queue returns.
- **Required-CI outage** (GARM or a lane is down): merging is blocked. Any exception is Josh's separate decision, made by editing the ruleset himself; agents never do it.
- **GitHub's "Merge when ready" button** adds a PR to the queue natively even with repository auto-merge off. It bypasses `mq`'s head assertion and creates no receipt, though the queue run still tests the PR. Certified-head admission is therefore an agent convention (agents use only `mq enqueue`), not a GitHub-enforced rule. Removing the bypass enforces the queue against ordinary bypass merges; an admin account can still edit the ruleset, which is why only Josh may.

### CI workflow (gridcast `ci.yml`, merge-queue variant)

- **Triggers:** `pull_request` (types unchanged) and `merge_group`.
- **Job condition:** `github.event_name == 'merge_group' || (!github.event.pull_request.draft && <same-repository check>)`. Without the first clause every lane would be skipped in the queue.
- **Placeholder predicate:** `github.event_name == 'pull_request' && github.event.pull_request.base.ref == github.event.repository.default_branch && vars.MERGE_QUEUE == 'on'`, repeated verbatim in the runner expression and the step conditions (the shape check enforces the verbatim text). This is the variant's only event-dependent mechanism. PRs to any other branch get full runs. Retargeting a PR starts no run (the `edited` type is not a trigger), so `mq enqueue` requires a post-ready run for the current target (step 4 of the path); a PR retargeted away from `main` lands on a branch with no required checks, as today.
- **Runner:** `runs-on: ${{ (<predicate>) && 'gridcast-garm-linux-container' || '<lane runner>' }}`, which uses the container label when the predicate holds and the lane's real runner otherwise, so placeholder checks never boot a macOS or Windows VM. The container pool also serves two real lanes; [Rollout](#rollout) step 4 measures whether seven placeholder jobs queue behind them.
- **Placeholder step:** reads the branch rules for the PR's base (`GET repos/{owner}/{repo}/rules/branches/{base}` with the job's token) and fails unless a `merge_queue` rule is present and the required checks and queue parameters match the approved policy at the base tip; otherwise prints that the full gate runs in the merge queue and exits 0. A failing placeholder blocks both enqueue and any direct merge, so a half-flipped switch fails closed at GitHub.
- **Real steps:** in a `merge_group` run or any direct-mode run, the job runs exactly today's steps and its one `task ci-*` target, each with the canonical non-placeholder condition. In a `merge_group` run, `ci-required` runs the shape and policy checks first.
- **Classifier base:** in a `merge_group` run, the workflow passes `CI_BASE_SHA=${{ github.event.merge_group.base_sha }}` to `scripts/ci-classify.sh`, so the docs-only decision uses the group's actual base instead of a fallback.
- **Concurrency key:** `ci-${{ github.event.pull_request.number || github.ref }}`. Each queue group has its own ref, so queue runs never cancel each other or a PR-level run.
- **Taskfile:** unchanged.

### Gridcast ruleset

- Keep: deletion and force-push protection, pull request required, squash-only merges.
- **Required checks: all seven `ci-*` jobs**, each pinned to the GitHub Actions app. Today the ruleset requires four and the review loop makes agents check the other three. The queue waits only for required checks, so the three desktop lanes must become required or the queue would merge without them.
- **Strict up-to-date checking: off.** The queue replaces it.
- **Merge queue rule:** squash; all entries must pass (`ALLGREEN`); build concurrency 1; group size 1 (minimum and maximum); wait 0 minutes; status-check timeout 180 minutes. The timeout is my call: lanes run up to about 82 minutes and GARM can queue jobs, and 180 still frees the queue from a dead runner within a working session.
- **Bypass:** removed (decision 2).
- Repository auto-merge stays off.

### Trusted origin

The variant applies only to a repository where no code from outside the repository can reach the queue. For gridcast, forking is off (`allow_forking` false, and the organization disallows forking private repositories) and none of its last 400 PRs came from another repository. The PR-level job condition keeps its same-repository check; `mq enqueue` refuses a cross-repository head; and `mq mode` reports `hold: policy` if the repository starts allowing forks, so losing the condition stops admissions. Whether native admission could queue a fork's head is checked in the scratch rehearsal with an inert fixture. The CI standard's variant section makes trusted origin an eligibility condition, demonstrated at adoption by the repository's `allow_forking` setting and the organization's private-fork policy.

### Switch procedures

Each procedure is a short ordered list Josh runs, with `mq mode` read after every write. Every step can be repeated and has a completion check, so an interrupted procedure is resumed from the first step whose check does not yet pass. The queue rule is always added first and removed last: while it is present, GitHub refuses every direct merge, so placeholder results can never satisfy one.

**Forward (direct to queue):**

1. Admission hold: the current token holder stops granting turns and confirms that no PR is in post-ready CI or merging.
2. Josh applies the queue-mode ruleset (queue rule, seven pinned required checks, strict off, bypass removed). `mq mode` reports `hold: transition`. PR-level runs are still full.
3. Before the variable: check that no open PR has an armed "Merge when ready" request (`autoMergeRequest` is empty on every open PR targeting `main`), and cancel any that does.
4. Josh sets `MERGE_QUEUE` to `on`. Check: `mq mode` reports `queue`. Admission stays held for the canary ([Rollout](#rollout) step 5): agents wait, and Josh adds nothing through GitHub's interface. If any entry other than the canary appears, or any `merge_group` run or commit on `main` appears that the canary did not cause, that is a cutover exception: the canary waits, and Josh reviews the queue runs and `main` history since step 2 before deciding whether to continue or roll back.

**Rollback (queue to direct):**

1. Admission hold: Josh announces it, names the session that serializes direct merges from now on, and deletes the `MERGE_QUEUE` variable. Check: `mq mode` reports `hold: transition`, so `mq enqueue` refuses, and new PR-level runs are full. The queue rule stays.
2. Reconcile the queue: let a running entry finish if CI is healthy; otherwise remove it too. Remove waiting entries and any pending "Merge when ready" requests through GitHub's interface. Each agent waiting on a removed entry gets `removed` from `mq wait`, which cancels that entry's run, and returns its PR to draft. Josh, as rollback owner, cancels any run `mq status` still lists as an orphan (for example, one whose watcher is gone). Check: `mq status` shows an empty queue and no in-progress or queued `merge_group` run.
3. Refresh evidence: for every open non-draft PR targeting `main` whose head carries placeholder results, run `gh pr ready --undo` and then `gh pr ready`, which starts a full run on the same head. This happens while the queue rule still blocks direct merges, so the old placeholder results never count. Check: every such head has a full run that has registered all seven checks.
4. Josh removes the queue rule and turns strict checking back on. Check: `mq mode` reports `direct`.

A draft PR whose head still carries placeholder results from before the rollback gets a full run when it is next marked ready. Until that run registers, its latest results are the placeholders. This is the same exposure direct mode has today, because a draft's skipped results also count as passing until the post-ready run registers, and the same safeguard covers it: the direct path requires the agent to identify the post-ready run and never treat earlier results as evidence. Closing that window at GitHub would be a new guarantee for direct mode, outside this change.

### The `mq` command

The command is shared in the skills repository so every agent and skill uses the same implementation. It is a small bash script over `gh`, at `_shared/scripts/mq`. Skills resolve it relative to their own installed base directory (`<skill-base-dir>/../_shared/scripts/mq`), as the README requires for helpers; no absolute path is hardcoded. The dotfiles watcher rule names the command and defers to the review loop for how to find it.

**Attempt handles.** `mq enqueue` returns a handle that names one attempt: repository, target branch, PR, certified head and the queue entry's ID (GraphQL `MergeQueueEntry.id`). The handle is a plain string, so it travels in the agent's thread, a worker's completion report or an orchestrator's resume notes; every later `mq wait` and `mq status --attempt` call requires it. With it, `mq` decides from GitHub alone:

- while the PR's current queue entry has the handle's ID, the attempt is live;
- if the PR merged while the last observed entry had that ID and the head equals the handle's, the merge belongs to the attempt;
- otherwise the attempt has ended unmerged, and its reason comes from a `RemovedFromMergeQueueEvent` when one can be matched to it (after the entry's enqueue time, before any later entry); a reason that cannot be matched is reported as unknown;
- anything `mq` cannot settle, including a lost handle, is `indeterminate`, which blocks both closure and a retry until Josh or the owning orchestrator resolves it.

A local receipt under `${XDG_STATE_HOME:-$HOME/.local/state}/mq/`, keyed by the handle, caches the rest: the assessed base, any infra-retry diagnosis, and, once known, the group base, group SHA, run ID and URL, each lane's task-step result, the landed SHA and the outcome. Before the enqueue call `mq` writes an intent (repository, target, PR, head, time); if the response is lost, it reads the PR's current entry and accepts it only when that entry's head commit is the certified head and its enqueue time is after the intent, and otherwise reports `indeterminate` rather than calling again.

Every subcommand takes `--repo <owner/name>` (default: the current checkout's repository), so recovery does not depend on the original checkout.

- `mq mode`: see [The queue switch](#the-queue-switch).
- `mq enqueue <pr> --head <sha> [--jump] [--retry-of <handle> --infra-retry "<diagnosis>"]`
  1. Wait for the post-ready run ([step 4 of the path](#the-path-of-one-pr)), checking every 120 seconds; return `superseded` if the head changes meanwhile.
  2. Check the preconditions in step 5, including the fresh base read. Retry rule: if the PR's timeline shows any removal since its head last changed (counting a removal with an empty `beforeCommit` as same-head), require `--retry-of` naming a handle whose outcome is `removed` and that is not itself a retry, plus a diagnosis.
  3. With `--jump`, snapshot the queue's entries and their `merge_group` runs in any state (queued, waiting or in progress) first.
  4. Write the intent, then call GraphQL `enqueuePullRequest` with `expectedHeadOid` (and `jump`).
  5. With `--jump`, cancel a run from the snapshot only when there is positive evidence it is obsolete: its `gh-readonly-queue/...` ref has been deleted, or its group's entry is absent from two queue reads taken at least 30 seconds apart. Never cancel a run that started after the jump. Report admission and cleanup outcomes separately; a failed cancel is reported, not retried in a loop.
  6. Print the handle, queue position and receipt path.
- `mq wait <handle>`: follow the attempt until it resolves.
  - Every 120 seconds, the same interval as today's watcher, read the PR, its queue entry, the timeline and the attempt's runs, backing off on API errors. It polls run status rather than blocking in `gh run watch`, so a removal or closure is seen within one interval even while a run is stuck.
  - A rebuilt group (after a jump or a failure ahead) belongs to the same attempt while the entry ID is unchanged. When a rebuild replaces a run of this attempt whose group ref has been deleted, `mq wait` cancels that obsolete run, so each attempt's watcher cleans up after its own attempt.
  - Outcomes, each written to the receipt and printed with its exit code:
    - `merged` (0): the merge belongs to the attempt; the attempt's `merge_group` run is from `.github/workflows/ci.yml`, its `head_sha` equals the PR's merge commit, each of the seven jobs ran its `task ci-*` step to `success` with the placeholder step skipped, and that commit is reachable from the fetched target branch.
    - `removed` (10): the attempt ended unmerged with the PR still open. Prints the reason (or "unknown") and the run URL when there is one, and cancels any still-running run of the attempt.
    - `closed` (11): the PR closed without merging.
    - `superseded` (12): the PR's head changed. A change of mode is not supersession; the entry is followed until it merges or is removed.
    - `merged-unverified` (13): the PR merged but the attribution or run evidence is missing or does not match. No closure step runs; the agent reports to Josh.
    - `indeterminate` (20): state could not be established. Rerunning `mq wait` resumes; this uses up no retry, and nothing closes or retries on it.
  - Rerunning `mq wait` on a resolved attempt returns its recorded outcome at once.
- `mq status [--attempt <handle>]`: without `--attempt`, queue entries with position, state, PR and estimated time to merge, plus any `merge_group` run still going whose group ref has been deleted (an orphan, for example from a native admission with no watcher, for Josh to cancel). With `--attempt`, that attempt's state and recorded outcome, read once without waiting.

`mq wait` is the one watcher per attempt, owned by the agent that enqueued. It replaces `gh pr checks --watch` for repositories in queue mode. The watcher wrapper keeps the child's status: `mq wait <handle> > /dev/null 2>&1; rc=$?; echo "mq wait finished, exit $rc"; exit $rc`. On waking, the agent reads the outcome with `mq status --attempt <handle>`; if the attempt has no outcome (the watcher was killed), it starts one new watcher. In queue mode the agent never inspects PR-level checks for merge evidence and never issues a merge command.

## Files that change

**`the-sarge/skills`**

- `_shared/REVIEW-LOOP.md`
  - Give "For each PR" steps 4–6, "Exact-head local certification and hosted CI" and "When the default branch advances" two paths: queue mode (the path above) and direct mode (today's text, including the skipped-draft safeguard).
  - Define the closure receipt for each mode: in queue mode, `mq wait`'s `merged` outcome and receipt; in direct mode, today's evidence. Journal, deferred-finding revalidation and tracker closure cite it.
  - Keep the merge-turn sentences (lines 175–176 today) as direct-mode text: one merge at a time per repository, granted by the session Josh names. Queue mode has no turns.
  - Discovery: an agent runs `mq mode` for every repository before it certifies and again before it readies, enqueues or merges. `direct` covers repositories not on the variant, so no agent needs to know in advance.
  - Scope the no-rebase promise to after the preparation pass.
- `planit/SKILL.md` (steps 3–6), `implement-architecture-slice/SKILL.md` (Step 4 lines 92–106: separate the certified head from the landed SHA; revalidate the frontier before enqueue; Step 5 closure and reporting cite the receipt), `loop-review-merge/SKILL.md` (steps 3–4 and its completion condition): replace the restated ready, CI and merge sequence with a pointer to the shared section. The restatement is why this change touches three skills; the next protocol change then edits one file.
- `architecture-handoff/SKILL.md` (line 34): generated plans' Operating Discipline names "the review loop's merge path for the repository's mode" instead of "same-head hosted CI, merge".
- `orchestrate-architecture-program/SKILL.md` (lines 48, 54, 76), `WORKERS.md` (lines 25, 37), `FOLLOW-UPS.md` (line 41):
  - in queue mode, workers ready, enqueue and wait themselves, and the coordinator controls only when dependent and frontier-coupled slices enqueue;
  - one `mq wait` owner per attempt; on resume, the coordinator reads receipts and live state before redispatching;
  - the completion receipt carries the certified head, assessed and group bases, queue run and landed SHA;
  - serialization of journal, tracker and shared-status writes stays with the coordinator, and direct mode keeps today's serialized merge turn;
  - the "obtain the coordinator's serialized merge turn" wording becomes direct-mode only.
- `standardize-github-ci`:
  - `SKILL.md`: the variant as an entry point, with when it applies (organization-owned, trusted origin, merge traffic heavy enough for reruns to matter), and who authorizes it (the repository owner).
  - `references/ci-policy.md`: a "Merge-queue variant" section with the workflow, ruleset and policy-file differences, the switch procedures, and the agent convention. "What the standard forbids" allows the variant's one placeholder condition, used only for the placeholder step and runner expression.
  - `references/migration.md`: adopting the variant, re-standardizing an already-conforming queue repository, and rolling back.
  - `assets/`: variant `ci.yml`, queue-mode `ruleset.json` and a `merge-queue.json` policy template.
  - `scripts/audit-ci.sh`: accept either workflow shape; for the variant, check the event and target guards, the canonical predicate repeated verbatim in `runs-on` and the step conditions, the exact task step with no `continue-on-error`, the checkout without `ref`, `repository` or `path` and no second checkout or `working-directory`, the group-ref concurrency key, the unsupported forms (array or matrix `runs-on`, job containers, services), supported runner routing (including expression-selected self-hosted runners under the cache rule), and the `CI_BASE_SHA` input; a workflow-only mode, which is the shape check gridcast vendors; and a live-policy mode that shares `mq mode`'s checks.
  - `scripts/test-skill.sh`: keep the direct fixtures; add negative fixtures for a PR-only guard, a colliding concurrency key, an omitted or conditional task step, cache on an expression-selected self-hosted runner, and workflow/ruleset/policy disagreement; exercise the classifier with a non-`main` default, with and without a symbolic remote HEAD, and with `CI_BASE_SHA`.
- `_shared/scripts/mq`, its fixture tests (fake `gh` responses for each outcome, lost responses, delayed publication, a killed watcher, a same-head retry, a session without the original receipt), the README's layout table and test instructions, and `scripts/test-install-skills.sh` (the helper resolves from each supported skills root).
- `docs/superpowers/plans/2026-12-10-change-a-ci-overlap.md`: record that the queue meets its "revisit if GridCast drops the merge token" trigger. Under the queue, hosted CI runs only after review, so Change A has nothing left to overlap; close it as superseded.

**`the-sarge/dotfiles`**

- `agents/.agents/AGENTS.md`, the CI-watcher rule: in queue mode the background watcher is the review loop's `mq wait`, because `gh pr checks --watch` does not see queue runs; on waking, the agent reads `mq wait`'s outcome instead of PR checks. Checking PR checks after the watcher exits, the base-stability condition and the merge command apply to direct mode only. The "merge only when the review loop's conditions hold" wording from PR #31 stays.

**`GridCastIO/gridcast`**

- `.github/workflows/ci.yml`: the merge-queue variant.
- `.github/merge-queue.json`: the approved policy.
- `scripts/ci-shape-check.sh` (vendored from the CI standard's audit) and the `ci-required` step that runs it in `merge_group` runs.
- `docs/LOCAL-VALIDATION.md`, "Hosted CI": describe both modes and the seven lanes in each, and say that `mq mode` decides which applies.
- The ruleset and the `MERGE_QUEUE` variable, changed by Josh through the switch procedures.
- Program trackers' Coordination sections (WB-G3 #2593, Block-dedup #2489): retire the token protocol after the canary.

**Claude memory:** retire or rewrite the notes that encode merge turns:

- `cross-orchestrator-merge-token`
- `merge-queue-program-priority`
- `one-hosted-run-at-a-time`
- `certify-only-within-merge-turn`
- `yield-to-in-flight-prs`
- `orchestrator-manages-pr-traffic`
- `checks-watch-exits-on-skipped-draft` (rewrite: still true in direct mode)

These are rewritten before parked workers are released (Rollout step 5), not after.

## Rollout

Everything merges in direct mode first and changes nothing until Josh flips the switch.

1. **Skills PR.** Adds `mq`, the two-path review loop, the CI-standard variant, and the skill and orchestrator changes. Every repository reports `direct` until its settings change, so this changes nothing on merge. Planned and reviewed under `planit` with a RAS pass, as plan and skill changes are today.
2. **Dotfiles PR:** the watcher rule.
3. **Gridcast PR:** the variant `ci.yml`, the policy file and the `LOCAL-VALIDATION.md` update. With `MERGE_QUEUE` unset the workflow behaves exactly as today, so this PR merges under today's token protocol.
4. **Isolated qualification**, in a scratch repository in `GridCastIO` using gridcast's actual variant workflow and its GARM labels, before any production setting changes:
   - GARM starts runners for `merge_group` jobs on every lane's label; record label-to-pool mapping and runner start time.
   - The negative cases from the RAS consideration leave the protected branch unchanged: a skipped lane, a green job with its task removed, a same-name status from another source, the four-check ruleset with both switches on, a placeholder-only head during each step of both switch procedures (including an interrupted step), a deferred "Merge when ready" request, retargeting, a fork-origin fixture, a lane whose task failure is masked with `continue-on-error`, and a ruleset drifted to four checks with a native admission.
   - The positive case: each lane's checkout SHA, the group SHA and the landed SHA agree, and the receipt records them.
   - Jump behaviour for a new and an already-waiting entry (the skills describe promotion of a waiting entry only as this step observes it), withdrawal before and during a run including a run that never finishes, cancellation of only obsolete runs, and `mq wait` resuming from a handle on a second host.
   - Ready-to-last-placeholder latency under a burst with real lanes active on the container pool.
5. **Cutover and canary**, at a moment Josh picks during the programs:
   - The WB-G3 orchestrator, as current token holder, holds admissions and owns the fallback until step 6.
   - Refresh first. On each participating host, update the skills checkout and run `scripts/install-skills.sh --apply`, then `scripts/install-skills.sh --check --expect-ref <skills sha>` must pass; pull the dotfiles change the same way. Rewrite the Claude memory notes listed above. Then each active orchestrator, parked worker and one-off session re-reads the review loop and its worker brief and confirms in its own thread that it has the queue path; orchestrators re-brief their workers. The token holder keeps the list of sessions and their confirmations, and a session that has not confirmed does not ready or merge.
   - Josh runs the forward switch procedure.
   - One representative code PR (the canary) goes through the full queue path. Its receipt must show seven real lanes on the landed SHA.
   - If the canary fails for an infrastructure or workflow reason, Josh runs the rollback procedure and the token holder resumes serialized direct merges.
6. **Release.** After the canary verifies and every session on the list has confirmed, the token holder announces the end of merge turns, parked workers proceed in their orchestrator's order (base check, certify, ready, enqueue, wait), and the trackers' Coordination sections (#2593, #2489) are updated.
7. **Cleanup.** Close the Change A plan as superseded. For any later direct-mode period, the rollback procedure names who serializes merges.

**Cost of cutting over during the programs:** steps 4 and 5 hold parked workers for the qualification and one canary run, roughly a working session plus one 40-minute run. A failed canary costs a rollback and resuming the token protocol, with nothing merged on placeholders.

## Risks

| Risk | Mitigation |
| --- | --- |
| Placeholder results satisfy a direct merge | The queue rule is added first and removed last; placeholders fail without the rule; rollback refreshes ready PRs' evidence while the rule still blocks direct merges |
| A lane is skipped or hollow in the queue | No event-based skip in the queue, the shape check in `ci-required`, source-pinned checks, and `mq wait`'s run check; residual accepted in decision 4 |
| A stalled GARM runner holds the queue | The 180-minute timeout removes the PR; `mq wait` reports it; existing GARM stall diagnosis applies |
| Placeholders queue behind real lanes on the container pool | Measured in qualification; if needed, a separate small label for placeholders |
| Busy days mean long waits (one code PR about every 40 minutes) | Same throughput as merge turns today, minus the reruns. `mq status` shows the line. Speculative builds (`max_entries_to_build` 2) are a later knob that trades fleet load for speed |
| A flake throws a PR out and the re-enqueue reruns every lane | Same cost as today's same-head rerun; one re-enqueue only, with a recorded diagnosis |
| An agent uses `--admin`, `gh pr merge` or the UI button | Bypass removed; with auto-merge off, `gh pr merge` fails; the skills name only `mq enqueue`; the UI path still gets a full queue run |
| A contract change merges ahead of a queued PR without conflict | Accepted in decision 5: hosted CI covers it; orchestrators sequence known dependencies |
| A stale host or session follows old instructions | Refresh before the canary; `mq mode` is read live, so a stale session in queue mode is refused at enqueue |

## Builder's calls

- The exact YAML of the variant (runner expression, placeholder step, shape-check step) within the shape above.
- `mq`'s implementation details, output format, receipt format and tests (bash with the existing script-test style).
- Wording of the two-path review loop and the CI-standard variant, following the `writing-for-agents` skill.
- The obsolescence evidence for cancelling a run, chosen from what qualification shows is reliable.

## Calls made in this draft

These are my calls, not Josh's decisions; each can be overturned.

- The queue switch: a repository variable plus the ruleset, read live by `mq mode`, with a single `hold` state carrying a reason, instead of a statement in a document.
- The approved policy as a committed file in gridcast, read from the target tip.
- The switch procedures' order: the queue rule is always added first and removed last.
- A single cutover with no double-CI window, after isolated qualification and one canary.
- The status-check timeout of 180 minutes.
- `mq` at `_shared/scripts/mq`, resolved relative to the installed skills.
- A required attempt handle carrying the queue entry ID, with local receipts as a cache; `--retry-of`, `--infra-retry`, `--repo` and `status --attempt` as the only additions to the command shape.
- The vendored shape and policy checks, and the canonical job shape with the predicate repeated verbatim.
- The base check before certification and again before enqueue.
- All seven `ci-*` lanes become required checks, pinned to the GitHub Actions app.

## Done and success

- A Codex session with no Claude memory can merge a gridcast PR by following the skills: `mq mode`, certify, ready, `mq enqueue`, `mq wait`.
- Every qualification case in Rollout step 4 behaved as specified, and the canary's receipt shows seven real lanes on the landed SHA.
- No PR merges on placeholder checks alone: every `merged` receipt in queue mode has a successful run of all seven lanes on the commit that became `main`, and any `merged-unverified` outcome was reported to Josh.
- No operative skill or gridcast document tells an agent to take a merge turn or hold a merge token in queue mode; direct-mode text, including the one-merge-at-a-time rule, stays.
- Over the first two weeks, no gridcast PR is rebased or rerun after its preparation pass because another PR merged, and at most one queue run uses the fleet at a time, apart from the brief overlap a jump leaves before its cancel lands.
- A jump Josh requests takes one command, and only the displaced run is cancelled.
