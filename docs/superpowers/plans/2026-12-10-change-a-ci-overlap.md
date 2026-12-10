# Change A, revised: run hosted CI alongside the replacement review?

Status: **declined** by Josh on 2026-12-10 ("Decline, fix watcher"): Change A is not adopted, and the CI-watcher wording fix below goes ahead as the-sarge/dotfiles PR #31, with his uncommitted "Development journal" section folded in. Revisit only under "What would change this". This replaces the Change A half of the 2026-12-09 draft at `/Volumes/worktrees/.dotfiles/review-loop-overlap-d398a6/plans/2026-12-09-review-loop-ci-overlap.md`, which predates #49 and #52. That draft's Change B shipped in #49 in a different form (phases and a three-step review decision instead of a file-overlap test), so it is dropped here.

Pinned sources: `the-sarge/skills` main `cf778ab`; `the-sarge/dotfiles` main `a04f2c0`; `GridCastIO/gridcast` main `0599c94e6`. Timing data: PRs merged 2026-10-26 to 2026-12-10, at most 40 per repository; RAS runs from this Mac's store (`~/.ras/data/ras.sqlite`). Raw data: `/private/tmp/claude-501/s/936956948055/scratchpad/change-a-data/per_pr.csv` (scratch, not durable).

## Summary for Josh

Change A was meant to save time on PRs that get a second RAS review (the replacement review). Instead of waiting for that review to finish before starting GitHub's tests, the agent would start the tests and run the review at the same time.

The new numbers say it isn't worth it:

- **GridCast, where the saving would be biggest, already gets it another way.** GridCast PRs wait for the merge token before they may run hosted CI. The shared rules already tell a queued PR to run its replacement review while it waits (`_shared/REVIEW-LOOP.md:176`). So the review is usually finished by the time the PR gets its turn. Overlapping inside the turn saves only the part of the review still running when the turn arrives, which is nothing when the queue is busy. And when the review does find fixes, the PR has burned a 40-minute run on the single `ci-required` runner while holding the token.
- **Everywhere else, CI is short, so there is little to overlap.** The saving can't exceed the CI time. Median CI is 1.5–15 minutes in most repositories (table below). In dev-journal, the one repository with enough data, the overlap would have saved about 5 minutes on each of 6 PRs in 45 days. The other 9 of its 15 replacement-reviewed PRs changed after the review, so their early CI run would have been thrown away.
- **The risk doesn't shrink with the saving.** Running CI and review together means green checks would no longer mean "ready to merge". Every skill that merges, and your CI-watcher rule, would need wording and guards so no agent merges on green CI while a review is still open.

**Recommendation:** don't adopt Change A. Close plan step 8 as "declined, with data", and revisit only if GridCast drops the merge token or its replacement-review numbers turn out very different (see "What would change this"). Separately, make one small wording fix to the CI-watcher rule that is worth doing anyway (below).

**What you decide:**

1. Change A: decline (recommended), adopt it only for repositories without merge turns, or gather the other hosts' RAS data first.
2. The CI-watcher wording fix: do it now (recommended), or leave the rule as it is.
3. If you approve the watcher fix: land your uncommitted edit to `agents/.agents/AGENTS.md` first, or fold it into the same PR.

## What changed since the 2026-12-09 draft

- **Change B is delivered.** #49 replaced "repeat every review when the base advances" with two update phases and a three-step review decision. Nothing of the draft's Change B remains to do.
- **Merge turns are now a shared rule.** `_shared/REVIEW-LOOP.md:176`: "Where a coordinator grants merge turns, finish review, fixes, verification, and any owed replacement review while queued; update the branch and start local certification only once you hold the turn." The draft's risk table mentioned GridCast's single runner but not the merge token.
- **GridCast's CI critical path moved.** After #2678, `ci-required` takes about 22–24 minutes (it used to take 36–39). `ci-native-macos-arm64` is now the long pole at 38–42 minutes, so a code PR's wall time is still about 40 minutes.
- **The CI-watcher rule has one copy.** `claude/.claude/CLAUDE.md` is now a symlink to `agents/.agents/AGENTS.md`, so the rule is at `agents/.agents/AGENTS.md:32` only.

## How Change A meets merge turns

GridCast PRs may run hosted CI or certify only while they hold the cross-orchestrator main merge token. One hosted run happens at a time, and workers park at review-complete. `ci-required` runs on one runner (`docs/adr/2026-12-09-merge-time-plan.md:10`: "`max_runners: 1`"). The token itself isn't written in the GridCast repository; it comes from the GridCast orchestrators (as relayed by the GridCast CI-help session).

The two options the GridCast session asked about:

| Option | What happens | Saving | Cost |
| --- | --- | --- | --- |
| Merge-turn repositories keep the sequential order | Today's rule: the replacement review runs while queued; certification and CI start on the turn | None beyond today's queue overlap | None |
| Overlap only inside the merge turn | A PR that gets its turn before its replacement review ends marks ready and runs CI while the review finishes | The review time still left when the turn arrives: 0 when the queue wait covers the review, at most about 11–15 minutes when the queue is empty | On the share of replacement reviews that find fixes (59% in dev-journal's data, counting low-severity items; GridCast's rate is unknown), a wasted ~40-minute run on the single runner while the token is held, then a fix, recertification and a second full run in the same turn |

The second option trades a saving that only appears when nobody is waiting for a cost that falls on everybody who is waiting. If Change A were adopted at all, merge-turn repositories should keep the sequential order. The shared text would need only a condition, not an exception entry, because line 176 already scopes merge turns to "where a coordinator grants" them.

## Estimated saving per repository

The overlap saves at most min(replacement-review time, CI time) on a PR that gets a replacement review, and only when that review finds nothing to fix. If it finds fixes, CI has to run again on the fixed head anyway. Replacement reviews measured here take a median 9.7–11.4 minutes; the draft's 11–15 minutes came from GridCast.

| Repository | Median CI (min, measured) | PRs with a replacement review (measured) | Saving per such PR (inferred) |
| --- | --- | --- | --- |
| GridCastIO/gridcast | 39.9 for code PRs; 4–8 for docs-only | No RAS data on this Mac | 0 with a busy queue; at most ~11–15 with an empty one |
| the-sarge/dev-journal | 4.6 | 41 of 68 (60%) | Measured: 5.0 on 6 of 15 PRs; the other 9 changed after the review |
| GrainBin/offload | 1.6 | 9 of 26 (35%) | Measured: 3.8 on 1 of 5 PRs |
| GridSwarm/wiremux | 9.4 | 0 of 9 | None observed |
| GrainBin/wellspring | 21.9 | No RAS data on this Mac | Up to ~10, frequency unknown |
| the-sarge/infra | 14.6 | No RAS data on this Mac | Up to ~10, frequency unknown |
| the-sarge/acgo | 13.4 | No RAS data on this Mac | Up to ~10, frequency unknown |
| SwarmCast/swarmcast | 11.6 | No RAS data on this Mac | Up to ~10, frequency unknown |
| the-sarge/ras | 7.1 | No RAS data on this Mac | Up to ~7 |
| GridSwarm/codemux, SwarmCast/tapmux, the-sarge/ai-cli | 1.2–1.9 | No RAS data on this Mac | Under 2 |
| GrainBin/archive-simulator | 10.4 (n = 2) | No RAS data on this Mac | Too little data |
| GridCastIO/quicquic-go, the-sarge/quic-go-fast | No `ci.yml` | — | Out of scope (counted multipath runs; sequential either way) |

Gaps: this Mac's RAS store covers only dev-journal, offload and wiremux. GridCast, infra, acgo, swarmcast, wellspring and ras were reviewed on other hosts. A fuller estimate needs those hosts' stores (`data_dir` in each host's `~/.config/ras/config.yaml`).

## What would change this

Adopting Change A makes sense only if both are true for some repository: CI takes well over 10 minutes, and replacement reviews there usually come back clean. The medium-CI repositories (infra, acgo, swarmcast, wellspring) are the only candidates. If you want to check, read the other hosts' RAS stores the same way, read-only, and compute for those four: replacement-review rate, clean rate, and min(review, CI). Expect at most about 10 minutes on each clean replacement-reviewed PR.

## The CI-watcher wording, re-checked

`agents/.agents/AGENTS.md:32` (dotfiles `a04f2c0`): "When a PR is waiting only on hosted checks, start a silent background watcher … if they succeeded, confirm the base branch has not moved before merging; … This does not authorize GitHub auto-merge or bypass review, validation, or required checks."

- **Under today's order (Change A declined), this is almost right.** A PR is marked ready only after its review loop is done, so "waiting only on hosted checks" normally means nothing else is owed.
- **There is already one gap.** A ready PR whose base advanced is updated in the certification phase. The push re-runs CI at once, while `_shared/REVIEW-LOOP.md:180–181` may still owe a base-update review. Then "if they succeeded, confirm the base branch has not moved before merging" can read as permission to merge on green checks while that review is open. The closing "does not … bypass review" sentence covers it only by implication.
- **Proposed fix, needed with or without Change A:** change "if they succeeded, confirm the base branch has not moved before merging" to "if they succeeded, merge only when the review loop's merge conditions also hold (no owed review open, the head certified) and the base branch has not moved".

This is a dotfiles PR. Your uncommitted edit adds a "Development journal" section right after line 32 of the same file, so decide whether it lands first or rides along.

If Change A were adopted instead, the watcher's first clause would also need to cover a PR waiting on CI and a review together. Every merging skill (`planit` steps 3–5, `implement-architecture-slice:96`, `loop-review-merge` steps 3–4, `standardize-github-ci/SKILL.md:12`, `references/ci-policy.md:92`) would need the two-condition merge gate. `test-skill.sh` would need guards for "necessary, not sufficient". That surface is the main cost of Change A.

## If you choose "adopt only where there are no merge turns"

Scope for a later `planit` PR in this repository (not written yet):

- `_shared/REVIEW-LOOP.md`: define the ready point (initial review's fixes verified at the pushed head, evidence plan met, no open stop). At it, certify and mark ready, then run any owed replacement review while CI runs. Keep today's order where a coordinator grants merge turns or the repository's facts say hosted runs are rationed. Merge only when CI is green and every owed review is dispositioned with no open `fix-now`. Replacement-review fixes are pushed once, recertified, and need a new green run.
- The five merging skills above: point at the merge gate and repeat its two conditions at the merge step.
- `test-skill.sh`: guards for the merge gate, the merge-turn condition and "necessary, not sufficient".
- dotfiles: the watcher rule's first clause as well as the fix above.
- Evidence: tabletop the cases (clean replacement review, replacement review with fixes, CI fails mid-review, base update during the review, merge-turn repository). None may allow a merge on green CI alone. Then measure ten PRs in one medium-CI repository.
