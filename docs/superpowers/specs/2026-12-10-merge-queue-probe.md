# Merge queue Phase 0 probe

Status: run matrix drafted 2026-12-10 for Josh's approval; no repository created and nothing run yet. Implements Task 0 of `docs/superpowers/plans/2026-12-10-merge-queue.md`. Results and "Decisions for `mq`" are added to this file after the run.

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

## Results

Not yet run.

## Decisions for `mq`

Not yet written.
