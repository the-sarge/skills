# Asynchronous CI

Keep fast, meaningful checks on every ready PR and, when enabled, on the merge group. Consider moving slower checks to the default branch only after [measuring affected work](affected-checks.md#measure-first). Decide independently of merge mode. An eligible queue does not imply that validation should move.

| Evidence | Recommendation |
| --- | --- |
| A check is inexpensive, detects common errors, or must prevent a bad merge | Keep it required. |
| A costly suite can safely detect regressions after landing, fast checks catch likely breakage, and an owner can repair or revert quickly | Consider coalesced validation. Name the owner, signal and repair path in the plan. |
| Feedback is periodic or specific to publication | Prefer scheduled validation or the release gate. |
| Failure would trigger an irreversible deployment, evidence is missing, or no one can respond | Retain the pre-merge check until those risks are addressed. |

Record the before/after path for representative changes, including time waiting for runners, execution, the terminal health check, and time to a comprehensive result. Count ready PR and merge-group checks separately. Report the additional risk of several commits sharing one failure. Do not promise a result per commit.

## Prepare the reusable bundle

The example targets GitHub.com repositories whose default branch is `main`. Use a single comprehensive `task main-full` on a hosted Ubuntu runner. It must run the real repository-owned suites unconditionally, propagate failure, and include their build prerequisites. A missing target fails the job. For a multi-platform repository with an established split, preserve the qualified lane set and audit its evidence. Do not replace it with this example or rename a branch to fit.

The [offline exporter](../scripts/export-async.py) reads only five reviewed Git blobs from an authorized local reference checkout. Obtain the checkout path and full upstream commit from the portfolio maintainer. The SHA-256 pins in the exporter identify the accepted inputs. It exports the Go command, bounded shell wrapper, [profile tests](../assets/async/contract_test.go) and three workflows into a new staging directory. It omits the upstream operator, project lane names and documentation shortcuts. No upstream checkout or network fetch of the helper is needed at runtime. The managed skill contains no upstream payload. Confirm source redistribution rights for the intended repository visibility before copying any output.

From the skill directory, with `SOURCE` and `REVISION` set to the authorized checkout and commit, use Python 3, Git and Go 1.27.5. Keep staging outside the target worktree.

```bash
set -e
stage="$(mktemp -d)/bundle"
scripts/export-async.py "$SOURCE" "$REVISION" "$stage"
(
  cd "$stage"
  GOWORK=off GOTOOLCHAIN=local GOPROXY=off go -C scripts/main-ci test ./...
  bash -n scripts/main-ci-health.sh
  actionlint .github/workflows/*.yml
)
```

Before installing or refreshing, verify exclusive ownership of `ci/green` and the `ci:main-red` label. The reporter can close matching open incidents. Check existing `main-ci.yml` history for compatible evidence, including the suites behind `main-full`. A successful build-only job with that name on the requested SHA could otherwise qualify a release. Stop on conflicting or unverifiable history or ownership. Resolve it with the owner before enabling reporting or accepting release evidence.

Inspect the staged diff before adoption. Record the source revision, skill revision and repository adaptations in the migration PR. If the source is unavailable or a digest changes, leave existing checks in place. To refresh, review the upstream changes, run its regression suite, review the export mappings against each changed file before updating any pin, regenerate into a fresh directory and compare against the installed copy. Reapply local changes deliberately and qualify the update. Never fetch the latest implementation during a merge.

## What runs

- [Admission](../assets/async/main-ci.yml) sends new main pushes straight to the authoritative [concurrency group](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax#concurrency). A manual comprehensive run must match the live tip at admission. Both writers and the nested reporter accept only the first attempt. GitHub can [retain earlier job outputs on selective reruns](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs). To retry authoritative work, request a fresh authorized dispatch on current `main` with no release input. Do not rerun an old workflow or job. Keep `cancel-in-progress: false` and the default single pending slot. New pending work can replace older pending work. Confirm the latest tip is covered after a burst or cancellation.
- [Validation](../assets/async/main-ci-validate.yml) checks out the selected immutable SHA. Keep the workflow file, run titles and job IDs stable because the helper uses them as evidence. All pushes take the comprehensive path in this profile, including documentation changes. Do not reuse a PR merge-base shortcut here.
- [Reporting](../assets/async/main-ci-authoritative.yml) runs after validation, including failures. The reporter alone needs write access to advance `ci/green` by fast-forward, open or update a `ci:main-red` incident, close it on verified recovery and request replacement work for a displaced tip. Enable Issues, provision the label and verify permissions and ref protection in scratch. Never force a checkpoint, manually seed it or use an unverified tip as a fallback.
- A feature-branch dispatch and an exact-release dispatch call read-only validation. They cannot authorize a recovery or change trunk health. A manual main dispatch **without** a release SHA is authoritative.

## Qualify before cutover

1. Keep the old required checks. In an authorized scratch repository with representative protections, install the staged Go module and three workflows, add a real `main-full` target and configure pinned tool setup. Validate with a successful main push, overlapping pushes, an intentional failure, a targeted repair, a stale dispatch and a read-only diagnostic. With a newer push pending, exercise full and selective reruns of an earlier push and manual run, including the nested reporter. Verify they cannot displace pending work or write results. Verify a fresh dispatch on current `main` succeeds. Record actual Task execution, the ref before and after, the incident lifecycle and run URLs. Verify failed, skipped or cancelled validation cannot advance the ref. Separately exercise a reporting failure after successful validation advances the checkpoint, such as a failed incident closure. Confirm the failure remains visible and blocks admission until reconciled. Confirm a displaced tip is covered or escalation occurs.
2. Follow the [health contract](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in) in direct pre-merge, queue admission and both hosted contexts where applicable. Declare the query, checkpoint, label, incident owner and recovery procedure in repository instructions. Install the executable `scripts/main-ci-health.sh` only after an initial comprehensive pass establishes `ci/green`. Test from an archive without Git metadata. The script owns the deadline and diagnostics. For organizations set the approved `MQ_HEALTH_AUTH_LOGIN` in the trusted wrapper before building the command so local and hosted checks use the same operator. Personal repositories default to their owner. Do not take the authorizer from a candidate.
3. In direct mode check the trusted target tip before merging. For dual-event CI merge the [health overlay](../assets/async/ci-health.yml) into `ci.yml` after the script lands. List every other required job in `needs` and retain the trusted checkout and base binding. Verify real PR and scratch integration checks, including recovery on a red branch, before requiring the job. For first-time opt-in on an active queue, follow the [existing bootstrap procedure](migration.md#3-apply-on-a-feature-branch-after-approval) and separately authorized §9 rollback. Never silently flip merge modes.
4. Repeat the qualified sequence in the target repository in reviewed stages. Run comprehensive CI alongside the old blocking suites first. Move only approved work once the checkpoint, reporting, admission, [release proof at the actual publisher](#release-proof) and rollback have all been demonstrated. Keep required contexts and rules synchronized. Record who can authorize each ruleset or workflow mutation. Confirm live behavior with the [CI audit](../scripts/audit-ci.sh) and actual runs. Static inspection cannot establish hosted permissions or incident behavior.

### Admission and recovery

Green and genuine pending allow progress at the assessed tip. The trusted helper can return pending while a new tip awaits run registration within its bounded grace period, based on a verified commit timestamp. Without a run or other proof, missing, future or expired timing evidence yields unknown. Unknown or contradictory evidence holds ordinary merges. Red holds unrelated work. Use the incident and the range from `ci/green` to the failing SHA to identify the offending change. Follow the shared recovery procedure for an explicitly authorized repair or revert. Check the unedited authorization against the operator, PR, head, open incident and failing run. A changed binding invalidates it. Follow the [operator-only authorization rule](../../_shared/REVIEW-LOOP.md#post-merge-ci-health-opt-in) before creating any recovery comment. A qualifying login alone grants no agent permission to post. Recheck after the wait and after integration. Leave incident closure to the reporter.

### Release proof

Before cutover and before tagging a release, verify both conditions below. Hold publication if either is uncertain.

- **Suite coverage.** Inspect `task main-full`, its dependencies and setup at the requested SHA. Confirm the run exercised the approved comprehensive suite. Even a fresh verification can pass an older revision's build-only target.
- **Publisher enforcement.** Identify every path that can publish that commit. A tag push can [select the workflow from the tagged revision](https://docs.github.com/en/actions/concepts/workflows-and-actions/workflows#workflow-triggers). Do not create a tag that could invoke a legacy publisher without exact proof. If using a separate trusted publisher, verify it enforces the checks below and prevents independent publication by the legacy path.

In authorized scratch, use a harmless publication marker. With no prior workflow history, request fresh verification of an ancestor with a build-only target. Confirm a passing job cannot authorize publication. Separately test an older tag with a legacy publisher and confirm missing proof prevents the marker. Use a qualified commit and trusted publisher as a positive control. Record the requested SHA, suites executed, publisher and outcome.

Keep `task release-gate` mandatory before publication. In addition, use the trusted helper from the default branch with a validated, full, immutable release SHA. Supply the repository identity and read-only GitHub API access, and run the command from the trusted checkout. Keep the tagged source in a separate workspace. Check both command success and the exact result. Use the same commit for the publication checkout.

```bash
set -euo pipefail
[[ "$release_sha" =~ ^[0-9a-f]{40}$ ]] || exit 1
./scripts/main-ci-health.sh --exact "$release_sha" |
  jq -e --arg sha "$release_sha" '.qualified == true and .target_sha == $sha'
```

If the commit was coalesced away, request a separately authorized `main-ci.yml` dispatch on `main` with `release_commit` set to that SHA. Wait for the full pass and repeat the exact query. Test that another green commit, the checkpoint alone, skipped work and diagnostics cannot qualify a release. Missing proof blocks publication even while merges may continue.

### Rollback

Pause admissions and drain in-flight work under the current mode. Rehearse rollback with unknown health in both applicable modes. If health blocks restoration, keep admissions paused, report the evidence and escalate to the owner. A red-incident authorization cannot override unknown health. Resume restoration only after health recovers or a separately approved transition satisfies the shared contract and required checks. Hold publication whenever exact proof is unavailable.

Restore the displaced pre-merge suites and demonstrate their required checks before retiring asynchronous coverage. Preserve unresolved incidents and release evidence. Coordinate any ruleset changes separately. For an active queue, use the [queue rollback procedure](migration.md#roll-back-to-direct-mode) when needed to remove health safely. Keep the exact release query and read-only verification dispatch working until an approved replacement has demonstrated equivalent proof for the requested commit. Remove the terminal job before its trusted-base script, and retire the reporter last. Preserve the checkpoint for diagnosis. Resume only after the owner confirms the restored protections and merge mode.
