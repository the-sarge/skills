# Merge queue design

Date: 2026-12-10
Status: draft for approval

## Summary for Josh

**What:** replace GridCast's merge turns (a token passed between orchestrator sessions) with GitHub's built-in merge queue. An agent that has finished review and local certification marks its PR ready, puts it in the queue with one command, and waits with a second command. GitHub tests each PR on top of the current `main`, one at a time, and merges it if every required lane passes.

**Why:** today every merge to `main` makes every other certified PR out of date, so it must rebase, recertify and rerun about 40 minutes of hosted CI. The merge-turn protocol exists only to schedule around that. It lives mostly in Claude memory, needs an orchestrator session to hold the token, and Codex or Grok sessions cannot take part. The queue removes the cause: nobody rebases because another PR merged, and any agent that can run `gh` takes part.

**What you decide:**

1. Adopt the queue for `GridCastIO/gridcast` as a "merge-queue variant" of the portfolio CI standard (recommended). GitHub offers merge queues only on organization-owned repositories, so your personal-account repositories (`acgo`, `sctp`, `ras` and the rest) keep today's flow. That part of the decision is made for you.
2. Remove the admin bypass from gridcast's ruleset (recommended). Every agent runs as your admin account, and the trial showed `gh pr merge --admin` merges straight past the queue. In an emergency, or if GitHub's queue breaks, you flip the [queue switch](#the-queue-switch) back to today's flow instead.
3. When to switch: between programs, or during WB-G3 and Block-dedup with the coordinated cutover in [Rollout](#rollout). Recommended: during the programs, because the switch removes the reruns those programs pay for today, and the cutover is one moment with no double-CI window.

## Intent

Josh runs several program orchestrators, `/planit` sessions and one-off sessions against gridcast at once, with Claude, Codex and Grok agents. He first asked for "Marge", a dedicated merge-coordinator session that every session would ask for a merge turn. Looking for prior art turned up GitHub's merge queue, which removes the need for turns instead of managing them. A trial on 2026-12-10 (below) confirmed it works for gridcast's flow and found five gaps; this design closes them.

## Goals

- Any local agent session (Claude, Codex, Grok) merges a gridcast PR safely by following skill text alone: no protocol to learn, no session to message.
- At most one full hosted gridcast run used for merging is in flight at a time, as today.
- No PR is rebased, recertified or rerun because a different PR merged first.
- Josh can still move a PR to the front.
- The merge rules live in the skills, the CI standard and the repository, not in any agent's memory.

## Non-goals

- Queues for personal-account repositories (GitHub does not offer them) or for `GridCastIO/quicquic-go` (not on the CI standard; Josh excluded it from the review-loop work).
- Changing the review loop beyond its certification and merge steps. RAS, finding disposition, review budgets and journaling are untouched.
- Merging several PRs in one queue group, or speculative parallel builds. Both are later tuning knobs.
- Changing the deep-CI, diagnostics or release workflows.
- Merging from cloud sessions. Claude's hosted GitHub proxy rejects GraphQL-backed `gh pr` commands (skills README), so cloud sessions cannot merge gridcast PRs today either, and `mq` uses GraphQL too.

## Anti-goals

The change fails, even if the queue works, when:

- a PR merges without every required lane having run on exactly the commit that becomes `main`;
- an agent treats a PR thrown out of the queue as merged (the trial showed the PR still looks green from the outside);
- GitHub auto-merge is turned on;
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

Run on 2026-12-10 in a private scratch repository, `GridCastIO/merge-queue-trial` (since deleted). It used a ruleset shaped like gridcast's and gridcast's own `scripts/ci-classify.sh`: 11 PRs, about 16 runner-minutes.

| Question | Result |
| --- | --- |
| Allowed on a private repository under the Enterprise plan? | Yes, as a `merge_queue` rule in a repository ruleset |
| Can a draft PR be queued? | No |
| Is a wrong expected head refused? | Yes, both by `gh pr merge --match-head-commit` and by the API's `expectedHeadOid` |
| One build at a time? | Yes with build concurrency 1. The second PR was tested on the first one's merged commit with no rebase, and the tested commit became `main` exactly |
| Squash commit title | PR title plus `(#N)`, as today |
| Secrets in queue runs | Present |
| Docs-only classifier in queue runs | Correct for docs and code PRs, though `GITHUB_BASE_REF` is unset (it falls back to `origin/main`) |
| Failing queue run | PR removed with reason `failed_checks`; the PR behind it is rebuilt without it |
| **Gap 1:** `gh pr merge` | Always goes through auto-merge, which is off in gridcast, so it fails. The GraphQL `enqueuePullRequest` call works with auto-merge off |
| **Gap 2:** admin bypass | `gh pr merge --admin` merged directly, with no queue run |
| **Gap 3:** detecting removal | The PR stays "clean" with green PR-level checks; `gh event listen` fired nothing in six minutes; `gh pr checks --watch` exited with success after 2 seconds |
| **Gap 4:** rerunning a failed lane | The rerun starts on the abandoned queue commit and passes, but the PR is not put back in the queue |
| **Gap 5:** jump | The jumped PR goes first and the others are rebuilt. The displaced run is not cancelled: it runs alongside the jumper and its result is discarded |

## Design

### The queue switch

Gridcast is in one of two modes, and both the workflow and the skills read the mode from GitHub, not from a document. A document can lag behind, and an agent that follows a stale one would merge on placeholder checks.

- **Queue mode:** the ruleset has the `merge_queue` rule *and* the repository variable `MERGE_QUEUE` is `on`. PR-level checks are placeholders, and the full gate runs in the queue.
- **Direct mode:** neither is set. Behaviour is exactly today's: full PR-level runs on ready, strict up-to-date checking, and the existing review-loop path.
- **Inconsistent:** one is set without the other. In particular, the variable `on` without the queue rule would let a PR merge on placeholders alone. Agents stop and report to Josh.

`mq mode` prints `queue`, `direct` or `inconsistent` from the live ruleset (`GET repos/{owner}/{repo}/rules/branches/{default}`) and the variable. The shared review loop picks its path from `mq mode`. Josh changes both settings together, and only Josh changes them. Switching back to direct mode is the fallback for a GitHub queue outage and for an emergency merge, so no admin bypass is needed.

### The path of one PR

1. **Review** on a draft PR, unchanged.
2. **Base check.** If `main` has advanced since the review base, apply today's base-update decision without updating the branch. A conflict, or a recorded reason that the new base changes a contract the PR relies on, means: update the branch, then run the base-update review as today. Otherwise carry the evidence forward. The queue run tests the PR on the current `main` either way.
3. **Local certification** of the PR head, recorded against the base it was reviewed and assessed on. It needs no turn. Another PR merging no longer invalidates the receipt; a change to the candidate or an update of its branch still does.
4. **`gh pr ready`.** Placeholder PR-level checks report under every required name within about a minute. They exist only because GitHub requires the checks to pass on the PR before it can be queued; they are never merge evidence.
5. **Enqueue** with `mq enqueue <pr> --head <certified-sha>`. It refuses a draft, a PR whose placeholder checks have not passed, or a head that differs from the certified one.
6. **Wait** with `mq wait <pr>`, run as the background watcher. Exit 0 means merged. Non-zero means the PR left the queue; the command prints the reason and the queue run's URL.
7. **Merged:** journal, deferred-finding revalidation and OmniFocus, unchanged.
8. **Removed:** diagnose the queue run's log as today. A product, test, lint or race failure returns the PR to implementation and review. A demonstrated infrastructure failure allows one re-enqueue of the same head, replacing today's one same-head rerun. Never `gh run rerun` a queue run (gap 4). A removal for conflicts means updating the branch, which is a certification-phase base update as today.

### Ordering and priority

- The queue is first come, first served.
- A program orchestrator keeps deciding when each of its workers enqueues, so a slice that builds on another waits for that one to merge. It no longer grants turns or coordinates with other orchestrators.
- A jump happens only when Josh asks for it, and any session may carry it out: `mq enqueue <pr> --head <sha> --jump`. That command also cancels the queue run it displaces (gap 5).
- The rule that program PRs go ahead of docs PRs is retired. A docs-only PR ahead of yours now costs its own short run, about six minutes, instead of a 40-minute rerun of yours.

### CI workflow (gridcast `ci.yml`, merge-queue variant)

- **Triggers:** `pull_request` (types unchanged) and `merge_group`.
- **Job condition:** `github.event_name == 'merge_group' || (!github.event.pull_request.draft && <same-repository check>)`. Without the first clause every lane would be skipped in the queue, silently.
- **Placeholder condition:** `github.event_name == 'pull_request' && vars.MERGE_QUEUE == 'on'`. This is the variant's only event-dependent mechanism.
- **Runner:** an expression that uses `gridcast-garm-linux-container` when the placeholder condition holds and the lane's real runner otherwise, so placeholder checks never boot a macOS or Windows VM.
- **Steps:** when the placeholder condition holds, each job runs one step that prints that the full gate runs in the merge queue, and exits 0. Otherwise (a `merge_group` run, or any run in direct mode) the job runs exactly today's steps and its one `task ci-*` target.
- **Concurrency key:** `ci-${{ github.event.pull_request.number || github.ref }}`. Each queue group has its own ref, so queue runs never cancel each other.
- **Taskfile and classifier:** unchanged; the trial showed the classifier's fallback base is correct in queue runs.

### Gridcast ruleset

- Keep: deletion and force-push protection, pull request required, squash-only merges.
- **Required checks: all seven `ci-*` jobs.** Today the ruleset requires four and the review loop makes agents check the other three. The queue waits only for required checks, so the three desktop lanes must become required or the queue would merge without them.
- **Strict up-to-date checking: off.** The queue replaces it.
- **Merge queue rule:** squash; all entries must pass (`ALLGREEN`); build concurrency 1; group size 1 (minimum and maximum); wait 0 minutes; status-check timeout 180 minutes. The timeout is my call: lanes run up to about 82 minutes and GARM can queue jobs, and 180 still frees the queue from a dead runner within a working session.
- **Bypass:** removed (decision 2).
- Repository auto-merge stays off.

### The `mq` command

The command is shared in the skills repository so every agent and skill uses the same implementation. It is a small bash script over `gh`, at `_shared/scripts/mq`. `install-skills.sh` already links `_shared` into `~/.agents/skills` and `~/.claude/skills`, so callers (the skills and the dotfiles watcher rule) use the full path `~/.agents/skills/_shared/scripts/mq`. Installing it on PATH is not needed. The README's layout table gains a line for it.

- `mq mode [<repo>]`: prints `queue`, `direct` or `inconsistent` (see [the queue switch](#the-queue-switch)) and exits non-zero for `inconsistent`.
- `mq enqueue <pr> --head <sha> [--jump]`
  1. Check: `mq mode` is `queue`, the PR is open and not a draft, the live head equals `--head`, and the PR-level checks for every required context have passed.
  2. Call GraphQL `enqueuePullRequest` with `expectedHeadOid` (and `jump`).
  3. With `--jump`, cancel any in-progress `merge_group` run whose PR has been displaced.
  4. Print the queue position.
- `mq wait <pr>`: loop until the PR resolves.
  - Find the newest `merge_group` run for the PR (branch `gh-readonly-queue/<base>/pr-<N>-*`) created after the PR's latest enqueue, and `gh run watch` it.
  - After it ends: MERGED → exit 0. Still in the queue (rebuilt after a jump or a failure ahead) → keep waiting. Open and out of the queue → print the latest `RemovedFromMergeQueueEvent` reason and the run URL, and exit 1.
  - While no run exists yet (waiting its turn), check every 120 seconds, the same interval as today's watcher.
- `mq status [<repo>]`: queue entries with position, state, PR and estimated time to merge, for orchestrators and Josh.

`mq wait` is the one watcher per PR. It replaces `gh pr checks --watch` for repositories with a queue.

## Files that change

**`the-sarge/skills`**

- `_shared/REVIEW-LOOP.md`
  - Give "For each PR" steps 4–6, "Exact-head local certification and hosted CI" and "When the default branch advances" two paths: queue mode (the path above) and direct mode (today's text).
  - Remove the merge-turn sentences: lines 175–176 today.
  - An agent learns the path from `mq mode` for repositories on the merge-queue variant, checked before it certifies and again before it enqueues or merges. Repositories not on the variant are always direct.
- `planit/SKILL.md` (steps 3–4), `implement-architecture-slice/SKILL.md` (line 96 today), `loop-review-merge/SKILL.md` (steps 3–4): replace the restated ready, CI and merge sequence with a pointer to the shared section. The restatement is why this change touches three skills; the next protocol change then edits one file.
- `orchestrate-architecture-program/SKILL.md` (line 48), `WORKERS.md` (line 25), `FOLLOW-UPS.md` (line 41):
  - where the repository uses a merge queue, workers enqueue and merge themselves, and the coordinator controls only when dependent slices enqueue;
  - serialization of tracker and shared-status writes stays with the coordinator;
  - the "obtain the coordinator's serialized merge turn" wording goes.
- `standardize-github-ci`:
  - `references/ci-policy.md` gains a "Merge-queue variant" section: when it applies (an organization-owned repository with merge traffic heavy enough for reruns to matter), the workflow and ruleset differences above, and the agent convention.
  - "What the standard forbids" is amended to allow the variant's one placeholder condition (event plus `MERGE_QUEUE` variable), used only for the placeholder step and runner expression, and nothing else event-dependent.
  - Add variant assets for `ci.yml` and for the queue-mode `ruleset.json`; `scripts/audit-ci.sh` accepts either workflow shape and, with the live-ruleset option, reports an inconsistent mode.
- `_shared/scripts/mq` and the README.
- `docs/superpowers/plans/2026-12-10-change-a-ci-overlap.md`: record that the queue meets its "revisit if GridCast drops the merge token" trigger. Under the queue, hosted CI runs only after review, so Change A has nothing left to overlap; close it as superseded.

**`the-sarge/dotfiles`**

- `agents/.agents/AGENTS.md`, the CI-watcher rule: for repositories with a merge queue, the background watcher is `mq wait <pr>`, because `gh pr checks --watch` does not see queue runs. The "merge only when the review loop's conditions hold" wording from PR #31 stays.

**`GridCastIO/gridcast`**

- `.github/workflows/ci.yml`: the merge-queue variant.
- `docs/LOCAL-VALIDATION.md`, "Hosted CI": describe both modes and the seven lanes in each, and say that `mq mode` decides which applies.
- The ruleset and the `MERGE_QUEUE` variable, changed together by Josh (or through the API with his authorization).
- Program trackers' Coordination sections (WB-G3 #2593, Block-dedup #2489): retire the token protocol at cutover.

**Claude memory** (after cutover): retire or rewrite the notes that encode merge turns:

- `cross-orchestrator-merge-token`
- `merge-queue-program-priority`
- `one-hosted-run-at-a-time`
- `certify-only-within-merge-turn`
- `yield-to-in-flight-prs`
- `orchestrator-manages-pr-traffic`
- `checks-watch-exits-on-skipped-draft`

## Rollout

Everything merges in direct mode first and changes nothing until Josh flips the switch, so no PR can merge on placeholder checks alone and the cutover is a single moment.

1. **Skills PR.** Adds `mq`, the two-path review loop, the CI-standard variant, and the skill and orchestrator pointer changes. A repository not on the variant is always direct, so this changes nothing on merge. Planned and reviewed under `planit` with a RAS pass, as plan and skill changes are today.
2. **Dotfiles PR:** the watcher rule.
3. **Gridcast PR:** the variant `ci.yml` and the `LOCAL-VALIDATION.md` update. With `MERGE_QUEUE` unset the workflow behaves exactly as today, so this PR merges under today's token protocol.
4. **Cutover**, at a moment Josh picks:
   - The token holder confirms that no PR is in post-ready CI or merging.
   - Josh applies the queue-mode ruleset (queue rule, all seven required checks, strict checking off, bypass removed) and sets `MERGE_QUEUE` to `on`. `mq mode` now reports `queue`.
   - The token holder announces the end of merge turns to the orchestrators and waiting sessions, and the trackers' Coordination sections are updated.
   - Parked workers proceed in their orchestrator's order: base check, certify, ready, enqueue, wait.
   - The first queue run proves that GARM starts runners for `merge_group` jobs and that the gate passes on real lanes. If it does not, Josh flips back to direct mode and nothing is lost.
5. **Cleanup.** Retire the Claude memory notes; close the Change A plan as superseded.

## Risks

| Risk | Mitigation |
| --- | --- |
| A stalled GARM runner holds the queue | The 180-minute timeout removes the PR; `mq wait` reports it; existing GARM stall diagnosis applies |
| Busy days mean long waits (one code PR about every 40 minutes) | Same throughput as merge turns today, minus the reruns. `mq status` shows the line. Speculative builds (`max_entries_to_build` 2) are a later knob that trades fleet load for speed |
| A flake throws a PR out and the re-enqueue reruns every lane | Same cost as today's same-head rerun; one re-enqueue only, after diagnosis |
| An agent uses `--admin` or `gh pr merge` | Bypass removed; with auto-merge off, `gh pr merge` fails instead of doing something unexpected; the skills name `mq enqueue` |
| GitHub queue outage, or an emergency merge | Josh flips to direct mode (queue-rule removal and strict checking back together with `MERGE_QUEUE` off). PR-level runs become full again and the skills take the direct path |
| Half-flipped switch: placeholders with no queue rule | `mq mode` reports `inconsistent`, and the skills stop instead of merging; `audit-ci.sh` reports it too |

## Builder's calls

- The exact YAML of the variant (runner expression, placeholder step) within the shape above.
- `mq`'s implementation details, output format and tests (bash with the existing script-test style).
- Wording of the two-path review loop and the CI-standard variant, following the `writing-for-agents` skill.

## Calls made in this draft

These are my calls, not Josh's decisions; each can be overturned.

- The queue switch: a repository variable plus the ruleset, read live by `mq mode`, instead of a statement in a document. Added after the builder check, because a document can lag and an agent following a stale one would merge on placeholders.
- A single cutover with no double-CI window. This replaces an earlier two-step rollout in which every PR would have run the full gate twice for a while, competing for the one `ci-required` runner.
- The status-check timeout of 180 minutes.
- `mq` at `_shared/scripts/mq`, called by its full installed path rather than put on PATH.
- The base check before certification (step 2 of the PR path), which keeps today's rule for judging a moved base without forcing a branch update.
- All seven `ci-*` lanes become required checks.

## Done and success

- A Codex session with no Claude memory can merge a gridcast PR by following the skills: `mq mode`, certify, ready, `mq enqueue`, `mq wait`.
- No PR merges on placeholder checks alone: every merge in queue mode has a successful queue run of all seven lanes on the commit that became `main`.
- No skill or repository document mentions merge turns or a merge token.
- Over the first two weeks, no gridcast PR is rebased or rerun because another PR merged, and at most one queue run uses the fleet at a time, apart from the brief overlap a jump leaves before its cancel lands.
- A jump Josh requests takes one command, and the displaced run is cancelled.
